import SwiftUI
import Combine
import UserNotifications
import UniformTypeIdentifiers

// A plan uses only the OTE levels attached to this particular signal.
struct TradePlan {
    let entryPrice: Double
    let originPivotPrice: Double
    let waveExtremePrice: Double
    let stopLoss: Double
    let takeProfit: Double
    let riskDistance: Double
    let rewardDistance: Double
    let rrRatio: Double

    var riskPercent: Double { riskDistance / entryPrice * 100 }
    var rewardPercent: Double { rewardDistance / entryPrice * 100 }

    static func make(signal: OteSignal, entry: Double, ratio: Double,
                     waveBuffer: Double, priceBuffer: Double,
                     manualStop: Double? = nil) throws -> TradePlan {
        guard signal.direction == "bullish" || signal.direction == "bearish",
              let f618 = signal.fib618, let f786 = signal.fib786,
              f618.isFinite, f786.isFinite else { throw PlanError.missingData }
        guard entry.isFinite, entry > 0 else { throw PlanError.invalidEntry }
        guard ratio.isFinite, ratio > 0, waveBuffer.isFinite, waveBuffer >= 0,
              priceBuffer.isFinite, priceBuffer >= 0 else { throw PlanError.invalidSettings }
        let isBuy = signal.direction == "bullish"
        guard isBuy ? f618 > f786 : f786 > f618 else { throw PlanError.missingData }
        let span = abs(f618 - f786) / 0.168
        guard span.isFinite, span > 0 else { throw PlanError.missingData }
        let calculatedOrigin = isBuy ? f786 - 0.214 * span : f786 + 0.214 * span
        let origin = signal.waveStartPrice ?? calculatedOrigin
        let extreme = isBuy ? f618 + 0.618 * span : f618 - 0.618 * span
        guard origin.isFinite, origin > 0, extreme.isFinite, extreme > 0 else { throw PlanError.missingData }
        guard isBuy ? entry > origin : entry < origin else { throw PlanError.invalidated }
        let buffer = max(span * waveBuffer / 100, entry * priceBuffer / 100)
        let stop = manualStop ?? (isBuy ? origin - buffer : origin + buffer)
        let risk = abs(entry - stop)
        let reward = risk * ratio
        let target = isBuy ? entry + reward : entry - reward
        guard stop.isFinite, stop > 0, risk.isFinite, risk > 0,
              target.isFinite, target > 0,
              isBuy ? (stop < entry && entry < target) : (target < entry && entry < stop)
        else { throw PlanError.invalidStop }
        return TradePlan(entryPrice: entry, originPivotPrice: origin, waveExtremePrice: extreme,
                         stopLoss: stop, takeProfit: target, riskDistance: risk,
                         rewardDistance: reward, rrRatio: ratio)
    }

    enum PlanError: LocalizedError {
        case missingData, invalidated, invalidStop, invalidSettings, invalidEntry
        var errorDescription: String? {
            switch self {
            case .missingData: return "اطلاعات فیبوناچی این سیگنال از سرور کامل دریافت نشده است؛ فعلاً تأیید ممکن نیست."
            case .invalidEntry: return "قیمت ورود معتبر از سرور دریافت نشده است."
            case .invalidSettings: return "در قوانین معامله، نسبت سود به ریسک باید مثبت و بافرها نامنفی باشند."
            case .invalidated: return "پیوت مبدأ نقض شده است."
            case .invalidStop: return "حد ضرر یا تارگت معتبر نیست."
            }
        }
    }
}

enum PriceFormatterHelper {
    static func format(_ value: Double, reference: String?) -> String {
        let parts = reference?.components(separatedBy: ".") ?? []
        let referenceDecimals = parts.count == 2 ? parts[1].count : 0
        if reference != nil && referenceDecimals == 0 && abs(value) >= 100 {
            return value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.automatic).precision(.fractionLength(0)))
        }
        let significantDecimals = value != 0 && abs(value) < 1 ? Int(ceil(-log10(abs(value)))) + 3 : 4
        let decimals = min(referenceDecimals, 15)
        let extra = min(max(decimals + 3, significantDecimals, 4), 15)
        return value.formatted(.number.grouping(.never).precision(.fractionLength(decimals...extra)))
    }
}

enum TradeStatus: String, Codable {
    case open, target, stop
}

struct ConfirmedTrade: Identifiable, Codable, Equatable {
    var id: String { signalId }
    let signalId: String
    let symbol: String
    let ticker: String
    let timeframe: String
    let tfLabel: String
    let label: String
    let direction: String
    let entryPrice: Double
    let originPivotPrice: Double
    let stopLoss: Double
    let takeProfit: Double
    let rrRatio: Double
    let priceReference: String?
    let confirmedAt: Date
    var status: TradeStatus = .open
    var note: String? = nil
    var serverStatus: String? = nil
    var serverReason: String? = nil
    var serverCandleAt: Date? = nil

    var unresolvedExplanation: LocalizedStringResource {
        switch serverReason {
        case "confirmation_candle": "یکی از سطوح داخل کندل تأیید دیده شد. زمان برخورد نسبت به ورود مشخص نیست."
        case "both_levels": "حد ضرر و تارگت هر دو در یک کندل دیده شدند. ترتیب برخورد مشخص نیست."
        case "missing_candle": "تاریخچهٔ پنج‌دقیقه‌ای این معامله کامل نیست."
        default: "نتیجهٔ معامله نیاز به بررسی دارد."
        }
    }
    var serverUpdatedAt: Int64? = nil
}

@MainActor
final class TradeStore: ObservableObject {
    @Published private(set) var trades: [ConfirmedTrade] = []
    @Published private(set) var serverSyncError: String?
    @Published private(set) var lastServerSync: Date?
    private var journalRevision = 0

    func canRegister(signalID: String) -> Bool {
        lastServerSync != nil && !trades.contains { $0.signalId == signalID }
    }

    func register(signal: OteSignal, plan: TradePlan, note: String?, frozenAnalysis: SignalAnalysisResponse? = nil) async throws {
        let token = try accessToken()
        let trade = ConfirmedTrade(signalId: signal.id, symbol: signal.symbol, ticker: signal.ticker,
                                   timeframe: signal.timeframe, tfLabel: signal.tfLabel, label: signal.label,
                                   direction: signal.direction, entryPrice: plan.entryPrice,
                                   originPivotPrice: plan.originPivotPrice, stopLoss: plan.stopLoss,
                                   takeProfit: plan.takeProfit, rrRatio: plan.rrRatio,
                                   priceReference: signal.priceFormatted, confirmedAt: Date())
        let trimmedFrozen = frozenAnalysis?.trimmedForForwardSnapshot()
        let record: ForwardServerTrade
        do {
            record = try await ForwardServerClient.create(baseURL: ForwardServerAddress.cloud, token: token,
                                                          trade: trade, note: note, frozenAnalysis: trimmedFrozen)
        } catch {
            // A lost response may follow a successful write. Check the journal before allowing another attempt.
            journalRevision += 1
            lastServerSync = nil
            let refreshed = await refresh()
            if refreshed, let saved = trades.first(where: { $0.signalId == trade.signalId }),
               saved.symbol == trade.symbol, saved.timeframe == trade.timeframe,
               saved.direction == trade.direction, saved.entryPrice == trade.entryPrice,
               saved.stopLoss == trade.stopLoss, saved.takeProfit == trade.takeProfit,
               saved.rrRatio == trade.rrRatio {
                if let trimmedFrozen {
                    await SignalAnalysisService.storeFrozenInMemory(trimmedFrozen, signalID: signal.id)
                }
                return
            }
            throw error
        }
        let confirmed = try displayTrade(record)
        guard confirmed.signalId == signal.id else { throw ForwardServerClient.ServerError.invalidResponse }
        if let trimmedFrozen {
            await SignalAnalysisService.storeFrozenInMemory(trimmedFrozen, signalID: signal.id)
        }
        journalRevision += 1
        if let index = trades.firstIndex(where: { $0.signalId == confirmed.signalId }) {
            if (trades[index].serverUpdatedAt ?? 0) <= record.updatedAt { trades[index] = confirmed }
        } else {
            trades.insert(confirmed, at: 0)
        }
        serverSyncError = nil
    }

    func fetchFrozenAnalysis(signalID: String) async -> SignalAnalysisResponse? {
        guard let token = try? accessToken() else { return nil }
        return try? await ForwardServerClient.fetchFrozenAnalysis(signalID: signalID, token: token)
    }

    func delete(_ trade: ConfirmedTrade) async -> String? {
        journalRevision += 1
        do {
            try await ForwardServerClient.delete(signalID: trade.signalId, token: accessToken())
            journalRevision += 1
            trades.removeAll { $0.signalId == trade.signalId }
            serverSyncError = nil
            return nil
        } catch {
            journalRevision += 1
            serverSyncError = error.localizedDescription
            return error.localizedDescription
        }
    }

    func monitor() async {
        if (try? ForwardCredentials.read(for: ForwardServerAddress.cloud)) == nil {
            serverSyncError = ForwardCredentials.ConnectionError.missingToken.localizedDescription
            return
        }
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: .seconds(30)) }
            catch { return }
        }
    }

    @discardableResult
    func refresh() async -> Bool {
        let revision = journalRevision
        do {
            let report = try await ForwardServerClient.list(baseURL: ForwardServerAddress.cloud, token: accessToken())
            guard !Task.isCancelled else { return false }
            // A list requested before a confirmation cannot replace the newly registered trade.
            guard journalRevision == revision else { return false }
            var seen = Set<String>()
            let updated = try report.trades.map { record in
                guard seen.insert(record.signalId).inserted else { throw ForwardServerClient.ServerError.invalidResponse }
                return try displayTrade(record)
            }.sorted { $0.confirmedAt > $1.confirmedAt }
            journalRevision += 1
            if trades != updated { trades = updated }
            lastServerSync = Date()
            serverSyncError = nil
            return true
        } catch {
            if !Task.isCancelled { serverSyncError = error.localizedDescription }
            return false
        }
    }

    private func accessToken() throws -> String {
        guard let token = try ForwardCredentials.read(for: ForwardServerAddress.cloud) else {
            throw ForwardCredentials.ConnectionError.missingToken
        }
        return token
    }

    private func displayTrade(_ record: ForwardServerTrade) throws -> ConfirmedTrade {
        guard record.signalId == record.snapshot.signalId,
              ["open", "target", "stop", "unresolved"].contains(record.status) else {
            throw ForwardServerClient.ServerError.invalidResponse
        }
        var trade = record.snapshot.localTrade()
        trade.serverUpdatedAt = record.updatedAt
        trade.serverStatus = record.status
        trade.serverReason = record.reason
        trade.serverCandleAt = record.outcomeCandle.map { Date(timeIntervalSince1970: Double($0) / 1000) }
        trade.status = TradeStatus(rawValue: record.status) ?? .open
        return trade
    }
}

struct TradePositionLevels {
    let entry: Double
    let stop: Double
    let target: Double
    let ratio: Double

    init(plan: TradePlan) {
        entry = plan.entryPrice
        stop = plan.stopLoss
        target = plan.takeProfit
        ratio = plan.rrRatio
    }

    init(trade: ConfirmedTrade) {
        entry = trade.entryPrice
        stop = trade.stopLoss
        target = trade.takeProfit
        ratio = trade.rrRatio
    }

    var isLong: Bool { target > entry }
}

struct TradePositionLevelsView: View {
    let levels: TradePositionLevels
    let reference: String?
    var compact: Bool = false

    var body: some View {
        VStack(spacing: compact ? 3 : 6) {
            HStack {
                if levels.isLong {
                    Label("لانگ", systemImage: "arrow.up.right").foregroundStyle(ChartPalette.up)
                } else {
                    Label("شورت", systemImage: "arrow.down.right").foregroundStyle(ChartPalette.down)
                }
                Spacer()
                Text("R:R 1 : \(levels.ratio, format: .number.precision(.fractionLength(0...2)))")
                    .environment(\.layoutDirection, .leftToRight)
            }
            .font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))

            HStack(spacing: 8) {
                level("ورود", price: levels.entry, color: .primary)
                level("حد ضرر", price: levels.stop, color: ChartPalette.down)
                level("تارگت", price: levels.target, color: ChartPalette.up)
            }
        }
        .font(compact ? .caption2 : .caption)
        .monospacedDigit()
        .padding(.horizontal, 10)
        .padding(.vertical, compact ? 6 : 10)
        .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 10))
    }

    private func level(_ title: LocalizedStringKey, price: Double, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title).foregroundStyle(.secondary)
            Text(PriceFormatterHelper.format(price, reference: reference))
                .foregroundStyle(color)
                .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity)
    }
}

struct TradePlanCardView: View {
    let result: Result<TradePlan, Error>
    let reference: String?
    @Binding var manualStop: String
    @Binding var riskAmount: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("پیش‌نمایش معامله آزمایشی").font(.headline)
            switch result {
            case .success(let plan):
                row("ورود", plan.entryPrice, .blue)
                row("پیوت مبدأ", plan.originPivotPrice, .secondary)
                row("حد ضرر", plan.stopLoss, .red)
                row("تارگت", plan.takeProfit, .green)
                LabeledContent("ریسک / سود") {
                    Text("−\(plan.riskPercent, format: .number.precision(.fractionLength(2...2)))٪ / +\(plan.rewardPercent, format: .number.precision(.fractionLength(2...2)))٪")
                }
                LabeledContent("نسبت سود به ریسک", value: "1 : \(plan.rrRatio.formatted())")
                if let amount = Double(riskAmount), amount > 0 {
                    LabeledContent("حجم تقریبی", value: (amount / plan.riskDistance).formatted(.number.precision(.fractionLength(0...8))))
                }
            case .failure(let error):
                Text(error.localizedDescription).foregroundStyle(.red)
            }
            TextField("حد ضرر دستی (اختیاری)", text: $manualStop)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .environment(\.layoutDirection, .leftToRight)
            TextField("مقدار ریسک (اختیاری)", text: $riskAmount)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .environment(\.layoutDirection, .leftToRight)
            Text("ورود از قیمت دریافتی سیگنال محاسبه می‌شود؛ هنگام تأیید قیمت دوباره دریافت و طرح بازبینی می‌شود.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func row(_ title: String, _ value: Double, _ color: Color) -> some View {
        LabeledContent(title, value: PriceFormatterHelper.format(value, reference: reference))
            .foregroundStyle(color)
    }
}

enum TradePriceService {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.waitsForConnectivity = true
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    static func latestPrice(baseURL: String, symbol: String, isIranStock: Bool = false) async throws -> Double {
        guard var components = URLComponents(string: baseURL + "/api/klines") else {
            throw PriceError.unavailable
        }
        let interval = isIranStock ? "1d" : "5m"
        var query = [
            URLQueryItem(name: "symbol", value: symbol),
            URLQueryItem(name: "interval", value: interval),
            URLQueryItem(name: "limit", value: "5")
        ]
        if !isIranStock {
            query.append(URLQueryItem(name: "refresh", value: "1"))
        }
        components.queryItems = query
        guard let url = components.url else { throw PriceError.unavailable }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(KlinesResponse.self, from: data),
              decoded.error == nil,
              let candle = decoded.candles?.max(by: { $0.time < $1.time }),
              candle.close.isFinite, candle.close > 0 else { throw PriceError.unavailable }
        let age = Date().timeIntervalSince1970 - candle.time
        let maxAge: TimeInterval = isIranStock ? 7 * 86400 : 600
        guard age >= -60 && age <= maxAge else { throw PriceError.stale }
        return candle.close
    }

    enum PriceError: LocalizedError {
        case unavailable, stale
        var errorDescription: String? {
            switch self {
            case .unavailable: return "قیمت تازه در دسترس نیست؛ معامله ثبت نشد."
            case .stale: return "داده قیمت قدیمی است؛ معامله ثبت نشد."
            }
        }
    }
}

struct TradeReportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    var content: String

    init(content: String = "") { self.content = content }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        content = text
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data([0xEF, 0xBB, 0xBF]) + Data(content.utf8))
    }
}

struct TradesJournalView: View {
    @ObservedObject var store: TradeStore
    let chartBaseURL: String
    let onTradeDeleted: (String) async -> String?
    @State private var reportDocument = TradeReportDocument()
    @State private var showExport = false
    @State private var isExporting = false
    @State private var exportError: String?
    @State private var tradeToDelete: ConfirmedTrade?
    @State private var deleteError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let error = store.serverSyncError { Text(error).font(.footnote).foregroundStyle(.red) }
                    if let date = store.lastServerSync {
                        Text("آخرین دریافت ژورنال آنلاین: \(date, format: .dateTime.hour().minute().second())")
                            .font(.caption)
                    }
                }
                if store.lastServerSync != nil { statistics }
                if store.lastServerSync != nil && store.trades.isEmpty {
                    Text("هنوز معامله‌ای ثبت نشده است.").foregroundStyle(.secondary)
                }
                ForEach(JournalFilter.all.trades(in: store.trades)) { trade in
                    tradeRow(trade)
                }
            }
            .navigationTitle("فوروارد تست")
            .navigationDestination(for: TradeChartRoute.self) { route in
                ForwardTradeChartView(store: store, tradeID: route.id, baseURL: chartBaseURL)
            }
            .navigationDestination(for: JournalFilter.self) { filter in
                let matches = filter.trades(in: store.trades)
                List {
                    if matches.isEmpty {
                        Text("در این بخش معامله‌ای ثبت نشده است.").foregroundStyle(.secondary)
                    }
                    ForEach(matches) { trade in
                        tradeRow(trade)
                    }
                }
                .navigationTitle(filter.title)
                .refreshable { await store.refresh() }
            }
            .refreshable { await store.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        StrategySettingsView()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("قوانین معامله")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("خروجی CSV", systemImage: "square.and.arrow.up") {
                        Task {
                            isExporting = true
                            defer { isExporting = false }
                            guard await store.refresh() else {
                                exportError = store.serverSyncError ?? String(localized: "دریافت گزارش آنلاین کامل نشد. دوباره تلاش کنید.")
                                return
                            }
                            reportDocument = TradeReportDocument(content: csvReport())
                            showExport = true
                        }
                    }
                    .disabled(store.trades.isEmpty || isExporting)
                }
            }
            .fileExporter(isPresented: $showExport, document: reportDocument,
                          contentType: .commaSeparatedText, defaultFilename: "Structura-Forward") { result in
                if case .failure(let error) = result { exportError = error.localizedDescription }
            }
            .confirmationDialog("حذف معامله از فوروارد تست؟", isPresented: Binding(
                get: { tradeToDelete != nil },
                set: { if !$0 { tradeToDelete = nil } }
            ), titleVisibility: .visible) {
                Button("حذف معامله", role: .destructive) {
                    if let trade = tradeToDelete {
                        Task {
                            if let error = await store.delete(trade) {
                                deleteError = error
                            } else {
                                deleteError = await onTradeDeleted(trade.signalId)
                            }
                        }
                    }
                    tradeToDelete = nil
                }
                Button("انصراف", role: .cancel) { tradeToDelete = nil }
            } message: {
                Text("معامله از ژورنال حذف و وضعیت سیگنال به انتظار برگردانده می‌شود؛ پیام تلگرام حذف نمی‌شود.")
            }
            .alert("وضعیت حذف معامله", isPresented: Binding(
                get: { deleteError != nil },
                set: { if !$0 { deleteError = nil } }
            )) {
                Button("باشه") { deleteError = nil }
            } message: {
                Text(deleteError ?? "")
            }
            .alert("خروجی ذخیره نشد", isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } }
            )) {
                Button("باشه") { exportError = nil }
            } message: {
                Text(exportError ?? "")
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func csvReport() -> String {
        func textField(_ raw: String) -> String {
            let first = raw.drop(while: { $0.isWhitespace }).first
            let protected = first.map { "=+-@".contains($0) } == true ? "'" + raw : raw
            return "\"" + protected.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let header = "signal_id,symbol,timeframe,direction,confirmed_at,entry,origin,stop,target,rr,status,candle_at,reason,note"
        let rows = store.trades.map { trade in
            let status = trade.serverStatus == "unresolved" ? "unresolved" : trade.status.rawValue
            let fields: [String] = [
                textField(trade.signalId), textField(trade.ticker), textField(trade.timeframe), textField(trade.direction),
                textField(trade.confirmedAt.ISO8601Format()), String(trade.entryPrice), String(trade.originPivotPrice),
                String(trade.stopLoss), String(trade.takeProfit), String(trade.rrRatio),
                textField(status),
                textField(trade.serverCandleAt?.ISO8601Format() ?? ""),
                textField(trade.serverReason ?? ""), textField(trade.note ?? "")
            ]
            return fields.joined(separator: ",")
        }
        return ([header] + rows).joined(separator: "\r\n")
    }

    private var statistics: some View {
        let wins = JournalFilter.target.trades(in: store.trades)
        let losses = JournalFilter.stop.trades(in: store.trades)
        let resolvedCount = wins.count + losses.count
        let winRate = resolvedCount == 0 ? "—" : (Double(wins.count) / Double(resolvedCount)).formatted(.percent.precision(.fractionLength(1)))
        let totalR = wins.reduce(0.0) { $0 + $1.rrRatio } - Double(losses.count)

        return Section("آمار فوروارد تست") {
            statistic("کل سیگنال‌های ثبت‌شده", value: store.trades.count.formatted(), filter: .all)
            statistic("معامله‌های باز", value: JournalFilter.open.trades(in: store.trades).count.formatted(), filter: .open)
            statistic("معامله‌های بسته", value: resolvedCount.formatted(), filter: .closed)
            statistic("سودها", value: wins.count.formatted(), filter: .target)
            statistic("ضررها", value: losses.count.formatted(), filter: .stop)
            statistic("وین‌ریت", value: winRate, filter: .closed)
            statistic("مجموع R نظری", value: totalR.formatted(.number.precision(.fractionLength(2))), filter: .closed)
            statistic("نیاز به بررسی", value: JournalFilter.review.trades(in: store.trades).count.formatted(), filter: .review)
        }
    }

    private func statistic(_ title: LocalizedStringKey, value: String, filter: JournalFilter) -> some View {
        NavigationLink(value: filter) {
            LabeledContent(title) { Text(value) }
        }
    }

    private func tradeRow(_ trade: ConfirmedTrade) -> some View {
        NavigationLink(value: TradeChartRoute(id: trade.signalId)) {
            tradeSummary(trade)
        }
        .accessibilityHint(trade.status == .open ? "چارت معامله را باز می‌کند" : "نتیجه و چارت معامله را باز می‌کند")
        .swipeActions(edge: .trailing) {
            Button("حذف", role: .destructive) { tradeToDelete = trade }
        }
    }

    private func tradeSummary(_ trade: ConfirmedTrade) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(trade.ticker).font(.headline)
                Text(trade.tfLabel).font(.caption)
                Spacer()
                Text(trade.serverStatus == "unresolved" ? "نیاز به بررسی" : trade.status == .open ? "باز" : trade.status == .target ? "تارگت ثبت شد" : "حد ضرر ثبت شد")
                    .font(.caption)
            }
            Text(trade.label).font(.caption).foregroundStyle(.secondary)
            if trade.serverStatus == "unresolved" {
                Text(trade.unresolvedExplanation).font(.caption).foregroundStyle(.orange)
            }
            LabeledContent("جهت", value: trade.direction == "bullish" ? "خرید" : "فروش")
            LabeledContent("نسبت ثبت‌شده", value: "1 : \(trade.rrRatio.formatted(.number.precision(.fractionLength(0...2))))")
            LabeledContent("ورود", value: PriceFormatterHelper.format(trade.entryPrice, reference: trade.priceReference))
            LabeledContent("حد ضرر", value: PriceFormatterHelper.format(trade.stopLoss, reference: trade.priceReference))
            LabeledContent("تارگت", value: PriceFormatterHelper.format(trade.takeProfit, reference: trade.priceReference))
            if let candle = trade.serverCandleAt {
                VStack(alignment: .leading, spacing: 3) {
                    Text(trade.serverStatus == "unresolved" ? "زمان کندل نیازمند بررسی" : trade.status == .target ? "زمان کندل برخورد به تارگت" : "زمان کندل برخورد به حد ضرر")
                        .font(.caption.weight(.semibold))
                    Text(candle, format: .dateTime.year().month().day().hour().minute())
                        .font(.subheadline.monospacedDigit())
                    Text("شروع کندل ۵ دقیقه‌ای؛ زمان دقیق برخورد ثبت نشده است.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if trade.status != .open || trade.serverStatus == "unresolved" {
                Text("زمان کندل نتیجه در دسترس نیست.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if trade.status != .open {
                LabeledContent("نتیجه نظری R", value: (trade.status == .target ? trade.rrRatio : -1).formatted(.number.precision(.fractionLength(2))))
            }
            Text("زمان ورود: \(trade.confirmedAt, format: .dateTime.year().month().day().hour().minute())")
                .font(.caption).foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }

    private struct TradeChartRoute: Hashable {
        let id: String
    }

    private enum JournalFilter: Hashable {
        case all, open, closed, target, stop, review

        var title: LocalizedStringKey {
            switch self {
            case .all: "کل سیگنال‌های ثبت‌شده"
            case .open: "معامله‌های باز"
            case .closed: "معامله‌های بسته"
            case .target: "سودها"
            case .stop: "ضررها"
            case .review: "نیاز به بررسی"
            }
        }

        func trades(in trades: [ConfirmedTrade]) -> [ConfirmedTrade] {
            let matches = trades.filter { trade in
                switch self {
                case .all: true
                case .open: trade.status == .open && trade.serverStatus != "unresolved"
                case .closed: trade.status == .target || trade.status == .stop
                case .target: trade.status == .target
                case .stop: trade.status == .stop
                case .review: trade.serverStatus == "unresolved"
                }
            }
            return matches.sorted { lhs, rhs in
                if self == .closed || self == .target || self == .stop {
                    if (lhs.serverCandleAt != nil) != (rhs.serverCandleAt != nil) {
                        return lhs.serverCandleAt != nil
                    }
                }
                let left = sortDate(for: lhs)
                let right = sortDate(for: rhs)
                if left != right { return left > right }
                if lhs.confirmedAt != rhs.confirmedAt { return lhs.confirmedAt > rhs.confirmedAt }
                return lhs.signalId < rhs.signalId
            }
        }

        private func sortDate(for trade: ConfirmedTrade) -> Date {
            switch self {
            case .all, .open:
                return trade.confirmedAt
            case .closed, .target, .stop:
                // The server records the five-minute outcome candle, not an exact fill time.
                if let candle = trade.serverCandleAt { return candle }
                return trade.serverUpdatedAt.map { Date(timeIntervalSince1970: Double($0) / 1000) }
                    ?? trade.confirmedAt
            case .review:
                return trade.serverUpdatedAt.map { Date(timeIntervalSince1970: Double($0) / 1000) }
                    ?? trade.confirmedAt
            }
        }
    }
}
