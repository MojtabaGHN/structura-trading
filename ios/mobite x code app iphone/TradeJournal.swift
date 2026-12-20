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
              f618.isFinite, f786.isFinite, entry.isFinite, entry > 0,
              ratio.isFinite, ratio > 0, waveBuffer.isFinite, waveBuffer >= 0,
              priceBuffer.isFinite, priceBuffer >= 0 else { throw PlanError.missingData }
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
        case missingData, invalidated, invalidStop
        var errorDescription: String? {
            switch self {
            case .missingData: return "اطلاعات موج یا تنظیمات معتبر نیست."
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
        let significantDecimals = value != 0 && abs(value) < 1 ? Int(ceil(-log10(abs(value)))) + 3 : 4
        let decimals = min(referenceDecimals, 15)
        let extra = min(max(decimals + 3, significantDecimals, 4), 15)
        return value.formatted(.number.grouping(.never).precision(.fractionLength(decimals...extra)))
    }
}

enum TradeStatus: String, Codable {
    case open, target, stop
}

struct ConfirmedTrade: Identifiable, Codable {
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
    var closedAt: Date?
    var observedPrice: Double?
    var serverStatus: String? = nil
    var serverReason: String? = nil
    var serverCandleAt: Date? = nil
    var serverUpdatedAt: Int64? = nil
}

@MainActor
final class TradeStore: ObservableObject {
    @Published private(set) var trades: [ConfirmedTrade] = []
    @Published private(set) var storageError: String?
    @Published private(set) var lastPriceCheck: Date?
    @Published private(set) var serverSyncError: String?
    @Published private(set) var lastServerSync: Date?
    @Published private(set) var telegramConfigured: Bool?
    @Published private(set) var pendingNotifications: Int?
    private let key = "forward_trades_v1"

    init() {
        guard let data = UserDefaults.standard.data(forKey: key) else { return }
        do { trades = try JSONDecoder().decode([ConfirmedTrade].self, from: data) }
        catch { storageError = "خواندن دفتر معاملات ناموفق بود؛ ثبت جدید متوقف شد." }
    }

    func contains(_ id: String) -> Bool { trades.contains { $0.signalId == id } }

    @discardableResult
    func add(signal: OteSignal, plan: TradePlan, at date: Date) -> Bool {
        guard storageError == nil, !contains(signal.id) else { return false }
        let trade = ConfirmedTrade(signalId: signal.id, symbol: signal.symbol, ticker: signal.ticker,
                                   timeframe: signal.timeframe, tfLabel: signal.tfLabel, label: signal.label,
                                   direction: signal.direction, entryPrice: plan.entryPrice,
                                   originPivotPrice: plan.originPivotPrice, stopLoss: plan.stopLoss,
                                   takeProfit: plan.takeProfit, rrRatio: plan.rrRatio,
                                   priceReference: signal.priceFormatted, confirmedAt: date)
        let updated = [trade] + trades
        guard let data = try? JSONEncoder().encode(updated) else {
            storageError = "ذخیره معامله ناموفق بود."
            return false
        }
        UserDefaults.standard.set(data, forKey: key)
        trades = updated
        return true
    }

    // Samples only the latest price while the app is active; gaps are not treated as proof of an outcome.
    func monitor(baseURL: String, useServer: Bool) async {
        while !Task.isCancelled {
            if useServer {
                await synchronize(baseURL: baseURL)
                do { try await Task.sleep(for: .seconds(30)) }
                catch { return }
                continue
            }
            serverSyncError = nil
            let symbols = Set(trades.filter { $0.status == .open && $0.serverStatus == nil }.map(\.symbol))
            for symbol in symbols.sorted() {
                guard !Task.isCancelled else { return }
                let requestedAt = Date()
                if let price = try? await TradePriceService.latestPrice(baseURL: baseURL, symbol: symbol), !Task.isCancelled {
                    recordObservedPrice(price, symbol: symbol, requestedAt: requestedAt)
                }
            }
            do { try await Task.sleep(for: .seconds(30)) }
            catch { return }
        }
    }

    func uploadCreatedTrade(signalId: String, baseURL: String) async {
        do {
            guard let trade = trades.first(where: { $0.signalId == signalId }),
                  let token = try ForwardCredentials.read(for: baseURL) else {
                serverSyncError = "معامله روی گوشی ذخیره شد؛ کلید اتصال سرور در دسترس نیست."
                return
            }
            let record = try await ForwardServerClient.create(baseURL: baseURL, token: token, trade: trade)
            guard !Task.isCancelled else { return }
            try mergeServerTrades([record])
            serverSyncError = nil
            lastServerSync = Date()
        } catch {
            if !Task.isCancelled { serverSyncError = "معامله روی گوشی ذخیره شد؛ همگام‌سازی سرور ناموفق بود: \(error.localizedDescription)" }
        }
    }

    private func synchronize(baseURL: String) async {
        do {
            guard let token = try ForwardCredentials.read(for: baseURL) else {
                serverSyncError = "کلید دسترسی سرور فوروارد تنظیم نشده است."
                return
            }
            let report = try await ForwardServerClient.list(baseURL: baseURL, token: token)
            guard !Task.isCancelled else { return }
            var remote = report.trades
            var ids = Set(remote.map(\.signalId))
            // Already locally closed trades remain local; their sampled outcomes cannot be promoted to server evidence.
            for trade in trades where trade.status == .open && !ids.contains(trade.signalId) {
                guard !Task.isCancelled else { return }
                let created = try await ForwardServerClient.create(baseURL: baseURL, token: token, trade: trade)
                remote.append(created)
                ids.insert(created.signalId)
            }
            guard !Task.isCancelled else { return }
            try mergeServerTrades(remote)
            telegramConfigured = report.delivery?.configured
            pendingNotifications = report.delivery?.pending
            serverSyncError = nil
            lastServerSync = Date()
        } catch {
            if !Task.isCancelled { serverSyncError = error.localizedDescription }
        }
    }

    private func mergeServerTrades(_ records: [ForwardServerTrade]) throws {
        var updated = trades
        var notifications: [ConfirmedTrade] = []
        var seen = Set<String>()
        var changed = false
        for record in records {
            guard record.signalId == record.snapshot.signalId, seen.insert(record.signalId).inserted,
                  ["open", "target", "stop", "unresolved"].contains(record.status) else {
                throw ForwardServerClient.ServerError.invalidResponse
            }
            let index: Int
            if let existing = updated.firstIndex(where: { $0.signalId == record.signalId }) {
                guard ForwardSnapshot(trade: updated[existing]) == record.snapshot else {
                    throw ForwardServerClient.ServerError.snapshotConflict
                }
                index = existing
            } else {
                updated.append(record.snapshot.localTrade())
                index = updated.count - 1
                changed = true
            }
            if let last = updated[index].serverUpdatedAt, last >= record.updatedAt { continue }
            changed = true
            let previousStatus = updated[index].status
            updated[index].serverUpdatedAt = record.updatedAt
            updated[index].serverStatus = record.status
            updated[index].serverReason = record.reason
            updated[index].serverCandleAt = record.outcomeCandle.map { Date(timeIntervalSince1970: Double($0) / 1000) }
            switch record.status {
            case "target": updated[index].status = .target
            case "stop": updated[index].status = .stop
            default: updated[index].status = .open
            }
            // The server provides a candle interval, not an exact execution time or price.
            updated[index].closedAt = nil
            updated[index].observedPrice = nil
            if previousStatus == .open && updated[index].status != .open { notifications.append(updated[index]) }
        }
        guard changed else { return }
        let data = try JSONEncoder().encode(updated)
        UserDefaults.standard.set(data, forKey: key)
        trades = updated
        for trade in notifications {
            let content = UNMutableNotificationContent()
            content.title = trade.status == .target ? "تارگت در سرور ثبت شد" : "حد ضرر در سرور ثبت شد"
            content.body = trade.ticker
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "trade-server-\(trade.signalId)", content: content, trigger: nil))
        }
    }

    private func recordObservedPrice(_ price: Double, symbol: String, requestedAt: Date) {
        let now = Date()
        var updated = trades
        var closed: [ConfirmedTrade] = []
        for index in updated.indices where updated[index].status == .open && updated[index].serverStatus == nil && updated[index].symbol == symbol && updated[index].confirmedAt <= requestedAt {
            let trade = updated[index]
            let isBuy = trade.direction == "bullish"
            let targetHit = isBuy ? price >= trade.takeProfit : price <= trade.takeProfit
            let stopHit = isBuy ? price <= trade.stopLoss : price >= trade.stopLoss
            guard targetHit || stopHit else { continue }
            updated[index].status = targetHit ? .target : .stop
            updated[index].observedPrice = price
            updated[index].closedAt = now
            closed.append(updated[index])
        }
        lastPriceCheck = now
        guard !closed.isEmpty, let data = try? JSONEncoder().encode(updated) else { return }
        UserDefaults.standard.set(data, forKey: key)
        trades = updated
        for trade in closed {
            let content = UNMutableNotificationContent()
            content.title = trade.status == .target ? "تارگت مشاهده شد" : "حد ضرر مشاهده شد"
            content.body = trade.ticker
            content.sound = .default
            let request = UNNotificationRequest(identifier: "trade-\(trade.signalId)", content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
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
    static func latestPrice(baseURL: String, symbol: String) async throws -> Double {
        guard var components = URLComponents(string: baseURL + "/api/klines") else {
            throw PriceError.unavailable
        }
        components.queryItems = [
            URLQueryItem(name: "symbol", value: symbol),
            URLQueryItem(name: "interval", value: "5m"),
            URLQueryItem(name: "refresh", value: "1")
        ]
        guard let url = components.url else { throw PriceError.unavailable }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(KlinesResponse.self, from: data),
              decoded.error == nil,
              let candle = decoded.candles?.max(by: { $0.time < $1.time }),
              candle.close.isFinite, candle.close > 0 else { throw PriceError.unavailable }
        let age = Date().timeIntervalSince1970 - candle.time
        guard age >= -60 && age <= 600 else { throw PriceError.stale }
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
    @AppStorage("trade_server_enabled") private var serverEnabled = false
    @State private var reportDocument = TradeReportDocument()
    @State private var showExport = false
    @State private var exportError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if serverEnabled {
                        Text("همگام‌سازی با سرور فعال است. پس از اتصال، سرور نتیجه را با کندل بسته بررسی می‌کند؛ اعلان هنگام بسته بودن اپ هنوز فعال نیست.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let error = store.serverSyncError { Text(error).font(.footnote).foregroundStyle(.red) }
                        if store.telegramConfigured == false { Text("ربات تلگرام روی سرور فوروارد تنظیم نشده است.").font(.footnote).foregroundStyle(.orange) }
                        if let pending = store.pendingNotifications, pending > 0 { Text("\(pending) اعلان در انتظار ارسال است.").font(.footnote).foregroundStyle(.orange) }
                        if let date = store.lastServerSync { Text("آخرین همگام‌سازی: \(date, format: .dateTime.hour().minute().second())").font(.caption) }
                    } else {
                        Text("قیمت فقط هنگام فعال بودن برنامه به‌صورت دوره‌ای بررسی می‌شود؛ برخورد بین بررسی‌ها یا هنگام بسته بودن برنامه ممکن است ثبت نشود. پایش دائمی سرور و اعلان پس‌زمینه هنوز فعال نیست.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let error = store.storageError {
                    Text(error).foregroundStyle(.red)
                }
                let serverClosed = store.trades.filter { $0.status != .open && $0.serverStatus != nil }
                let localClosed = store.trades.filter { $0.status != .open && $0.serverStatus == nil }
                if !serverClosed.isEmpty { statistics("نتایج سرور", trades: serverClosed) }
                if !localClosed.isEmpty { statistics("نتایج مشاهده‌شده محلی", trades: localClosed) }
                if store.trades.isEmpty {
                    Text("هنوز معامله‌ای ثبت نشده است.").foregroundStyle(.secondary)
                }
                ForEach(store.trades) { trade in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(trade.ticker).font(.headline)
                            Text(trade.tfLabel).font(.caption)
                            Spacer()
                            Text(trade.serverStatus == "unresolved" ? "نیاز به بررسی" : trade.status == .open ? "باز" : trade.status == .target ? "تارگت ثبت شد" : "حد ضرر ثبت شد")
                                .font(.caption)
                        }
                        Text(trade.label).font(.caption).foregroundStyle(.secondary)
                        Text(trade.serverStatus == nil ? (serverEnabled && trade.status == .open ? "در انتظار همگام‌سازی" : "پایش محلی") : "پایش سرور")
                            .font(.caption).foregroundStyle(.secondary)
                        if trade.serverStatus == "unresolved" { Text("ترتیب برخورد یا تاریخچه مشخص نیست.") .font(.caption).foregroundStyle(.orange) }
                        LabeledContent("جهت", value: trade.direction == "bullish" ? "خرید" : "فروش")
                        LabeledContent("ورود", value: PriceFormatterHelper.format(trade.entryPrice, reference: trade.priceReference))
                        LabeledContent("حد ضرر", value: PriceFormatterHelper.format(trade.stopLoss, reference: trade.priceReference))
                        LabeledContent("تارگت", value: PriceFormatterHelper.format(trade.takeProfit, reference: trade.priceReference))
                        if let candle = trade.serverCandleAt {
                            Text("کندل برخورد: \(candle, format: .dateTime.year().month().day().hour().minute())")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let price = trade.observedPrice, let closedAt = trade.closedAt {
                            LabeledContent("قیمت مشاهده‌شده", value: PriceFormatterHelper.format(price, reference: trade.priceReference))
                            LabeledContent("نتیجه نظری R", value: (trade.status == .target ? trade.rrRatio : -1).formatted(.number.precision(.fractionLength(2))))
                            Text("زمان مشاهده: \(closedAt, format: .dateTime.year().month().day().hour().minute())")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text(trade.confirmedAt, format: .dateTime.year().month().day().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                }
            }
            .navigationTitle("فوروارد تست")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("خروجی CSV", systemImage: "square.and.arrow.up") {
                        reportDocument = TradeReportDocument(content: csvReport())
                        showExport = true
                    }
                    .disabled(store.trades.isEmpty)
                }
            }
            .fileExporter(isPresented: $showExport, document: reportDocument,
                          contentType: .commaSeparatedText, defaultFilename: "Structura-Forward") { result in
                if case .failure(let error) = result { exportError = error.localizedDescription }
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
        let header = "symbol,timeframe,direction,confirmed_at,entry,origin,stop,target,rr,status,source,observed_price,observed_at,candle_at,reason"
        let rows = store.trades.map { trade in
            let status = trade.serverStatus == "unresolved" ? "unresolved" : trade.status.rawValue
            let fields: [String] = [
                textField(trade.ticker), textField(trade.timeframe), textField(trade.direction),
                textField(trade.confirmedAt.ISO8601Format()), String(trade.entryPrice), String(trade.originPivotPrice),
                String(trade.stopLoss), String(trade.takeProfit), String(trade.rrRatio),
                textField(status), textField(trade.serverStatus == nil ? "local_sample" : "server_5m"),
                trade.observedPrice.map { String($0) } ?? "",
                textField(trade.closedAt?.ISO8601Format() ?? ""),
                textField(trade.serverCandleAt?.ISO8601Format() ?? ""),
                textField(trade.serverReason ?? "")
            ]
            return fields.joined(separator: ",")
        }
        return ([header] + rows).joined(separator: "\r\n")
    }

    private func statistics(_ title: LocalizedStringKey, trades: [ConfirmedTrade]) -> some View {
        let wins = trades.filter { $0.status == .target }.count
        let totalR = trades.reduce(0.0) { $0 + ($1.status == .target ? $1.rrRatio : -1) }
        return Section(title) {
            LabeledContent("تعداد بسته", value: "\(trades.count)")
            LabeledContent("تارگت", value: "\(wins)")
            LabeledContent("حد ضرر", value: "\(trades.count - wins)")
            LabeledContent("وین‌ریت", value: (Double(wins) / Double(trades.count)).formatted(.percent.precision(.fractionLength(1))))
            LabeledContent("مجموع R نظری", value: totalR.formatted(.number.precision(.fractionLength(2))))
        }
    }
}
