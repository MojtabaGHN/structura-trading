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
    private static let posix = Locale(identifier: "en_US_POSIX")
    private static let integerStyle = FloatingPointFormatStyle<Double>.number
        .locale(posix)
        .grouping(.automatic)
        .precision(.fractionLength(0))

    static func format(_ value: Double, reference: String?) -> String {
        let referenceDecimals: Int
        if let reference, let dot = reference.firstIndex(of: ".") {
            let afterDot = reference.index(after: dot)
            referenceDecimals = reference.distance(from: afterDot, to: reference.endIndex)
        } else {
            referenceDecimals = 0
        }
        if reference != nil && referenceDecimals == 0 && abs(value) >= 100 {
            return value.formatted(integerStyle)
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

enum ManualTradeResolution: String, Codable {
    case target, stop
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

struct JournalStatistics: Equatable {
    let totalCount: Int
    let openCount: Int
    let targetCount: Int
    let stopCount: Int
    let reviewCount: Int
    let resolvedCount: Int
    let winRateText: String
    let totalR: Double
    let totalRText: String
    let profitFactorText: String
    let maxDrawdown: Double
    let maxDrawdownText: String
    let expectancyText: String
    let equityPoints: [Double]
    let bestSymbolLabel: String?
    let worstSymbolLabel: String?
    let bosCount: Int
    let bosWinRate: Int
    let bosNetR: Double
    let bosValueText: String
    let chochCount: Int
    let chochWinRate: Int
    let chochNetR: Double
    let chochValueText: String

    private static let oneDecimalStyle = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
    private static let twoDecimalStyle = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))
    private static let percentOneDecimalStyle = FloatingPointFormatStyle<Double>.Percent.percent.precision(.fractionLength(1))

    static let empty = compute(from: [])

    static func compute(from trades: [ConfirmedTrade]) -> JournalStatistics {
        var openCount = 0
        var targetCount = 0
        var stopCount = 0
        var reviewCount = 0
        var grossWinR = 0.0
        var resolvedTrades: [ConfirmedTrade] = []
        resolvedTrades.reserveCapacity(trades.count)

        for trade in trades {
            if trade.serverStatus == "unresolved" {
                reviewCount += 1
            } else {
                switch trade.status {
                case .open:
                    openCount += 1
                case .target:
                    targetCount += 1
                    grossWinR += trade.rrRatio
                    resolvedTrades.append(trade)
                case .stop:
                    stopCount += 1
                    resolvedTrades.append(trade)
                }
            }
        }

        let resolvedCount = targetCount + stopCount
        let winRateText = resolvedCount == 0
            ? "—"
            : (Double(targetCount) / Double(resolvedCount)).formatted(percentOneDecimalStyle)
        let grossLossR = Double(stopCount)
        let totalR = grossWinR - grossLossR
        let totalRText = (totalR > 0 ? "+" : "") + totalR.formatted(twoDecimalStyle)

        let profitFactorText: String
        if resolvedCount == 0 {
            profitFactorText = "—"
        } else if grossLossR == 0 {
            profitFactorText = grossWinR > 0 ? "∞" : "—"
        } else {
            profitFactorText = (grossWinR / grossLossR).formatted(twoDecimalStyle)
        }

        let resolvedChronological = resolvedTrades.sorted {
            ($0.serverCandleAt ?? $0.confirmedAt) < ($1.serverCandleAt ?? $1.confirmedAt)
        }

        var equity = 0.0
        var peak = 0.0
        var maxDrawdown = 0.0
        var equityPoints: [Double] = [0.0]
        equityPoints.reserveCapacity(resolvedChronological.count + 1)
        var rBySymbol: [String: Double] = [:]
        var bosCount = 0, bosWins = 0, bosNetR = 0.0
        var chochCount = 0, chochWins = 0, chochNetR = 0.0

        for trade in resolvedChronological {
            let isTarget = trade.status == .target
            let delta = isTarget ? trade.rrRatio : -1.0
            equity += delta
            peak = max(peak, equity)
            maxDrawdown = max(maxDrawdown, peak - equity)
            equityPoints.append(equity)
            rBySymbol[trade.ticker, default: 0] += delta

            if trade.label.localizedCaseInsensitiveContains("BOS") {
                bosCount += 1
                if isTarget { bosWins += 1 }
                bosNetR += delta
            }
            if trade.label.localizedCaseInsensitiveContains("CHoCH") {
                chochCount += 1
                if isTarget { chochWins += 1 }
                chochNetR += delta
            }
        }

        let maxDrawdownText = maxDrawdown > 0 ? "−\(maxDrawdown.formatted(twoDecimalStyle))R" : "0.00R"
        let expectancyText: String
        if resolvedCount > 0 {
            let exp = totalR / Double(resolvedCount)
            expectancyText = "\(exp >= 0 ? "+" : "")\(exp.formatted(twoDecimalStyle))R"
        } else {
            expectancyText = "—"
        }

        let bestSymbol = rBySymbol.max(by: { $0.value < $1.value })
        let worstSymbol = rBySymbol.min(by: { $0.value < $1.value })
        let bestSymbolLabel = (bestSymbol.flatMap { $0.value > 0 ? "\($0.key) +\($0.value.formatted(oneDecimalStyle))R" : nil })
        let worstSymbolLabel = (worstSymbol.flatMap { $0.value < 0 ? "\($0.key) \($0.value.formatted(oneDecimalStyle))R" : nil })

        let bosWinRate = bosCount > 0 ? Int((Double(bosWins) / Double(bosCount) * 100).rounded()) : 0
        let bosNetText = "\u{2066}\(bosNetR >= 0 ? "+" : "")\(bosNetR.formatted(oneDecimalStyle))R\u{2069}"
        let bosValueText = "برد \(bosWinRate)٪ · \(bosNetText)"
        let chochWinRate = chochCount > 0 ? Int((Double(chochWins) / Double(chochCount) * 100).rounded()) : 0
        let chochNetText = "\u{2066}\(chochNetR >= 0 ? "+" : "")\(chochNetR.formatted(oneDecimalStyle))R\u{2069}"
        let chochValueText = "برد \(chochWinRate)٪ · \(chochNetText)"

        return JournalStatistics(
            totalCount: trades.count,
            openCount: openCount,
            targetCount: targetCount,
            stopCount: stopCount,
            reviewCount: reviewCount,
            resolvedCount: resolvedCount,
            winRateText: winRateText,
            totalR: totalR,
            totalRText: totalRText,
            profitFactorText: profitFactorText,
            maxDrawdown: maxDrawdown,
            maxDrawdownText: maxDrawdownText,
            expectancyText: expectancyText,
            equityPoints: equityPoints,
            bestSymbolLabel: bestSymbolLabel,
            worstSymbolLabel: worstSymbolLabel,
            bosCount: bosCount,
            bosWinRate: bosWinRate,
            bosNetR: bosNetR,
            bosValueText: bosValueText,
            chochCount: chochCount,
            chochWinRate: chochWinRate,
            chochNetR: chochNetR,
            chochValueText: chochValueText
        )
    }
}

@MainActor
final class TradeStore: ObservableObject {
    @Published private(set) var trades: [ConfirmedTrade] = [] {
        didSet {
            tradeIDSet = Set(trades.map(\.signalId))
            cachedSortedAllTrades = trades.sorted { lhs, rhs in
                if lhs.confirmedAt != rhs.confirmedAt { return lhs.confirmedAt > rhs.confirmedAt }
                return lhs.signalId < rhs.signalId
            }
            cachedStatistics = JournalStatistics.compute(from: trades)
        }
    }
    @Published private(set) var serverSyncError: String?
    @Published private(set) var lastServerSync: Date?
    @Published private(set) var isResetting = false
    private(set) var tradeIDSet: Set<String> = []
    private(set) var cachedSortedAllTrades: [ConfirmedTrade] = []
    private(set) var cachedStatistics: JournalStatistics = .empty
    private var journalRevision = 0
    private var inFlightRefreshTask: Task<Bool, Never>?
    private var manualResolutions: [String: ManualTradeResolution] = [:]
    private static let manualResolutionsKey = "forward_manual_resolutions_v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.manualResolutionsKey),
           let decoded = try? AppMainCoders.decoder.decode([String: ManualTradeResolution].self, from: data) {
            manualResolutions = decoded
        }
    }

    private func persistManualResolutions() {
        if let data = try? AppMainCoders.encoder.encode(manualResolutions) {
            UserDefaults.standard.set(data, forKey: Self.manualResolutionsKey)
        }
    }

    func resolveManually(_ trade: ConfirmedTrade, as resolution: ManualTradeResolution) {
        manualResolutions[trade.signalId] = resolution
        persistManualResolutions()
        journalRevision += 1
        if let idx = trades.firstIndex(where: { $0.signalId == trade.signalId }) {
            var updated = trades[idx]
            updated.status = resolution == .target ? .target : .stop
            updated.serverStatus = resolution.rawValue
            updated.serverReason = "manual_resolution"
            trades[idx] = updated
        }
    }

    private func applyManualResolution(to trade: inout ConfirmedTrade) {
        guard let override = manualResolutions[trade.signalId] else { return }
        if trade.serverStatus == "target" || trade.serverStatus == "stop" {
            manualResolutions.removeValue(forKey: trade.signalId)
            persistManualResolutions()
            return
        }
        trade.status = override == .target ? .target : .stop
        trade.serverStatus = override.rawValue
        trade.serverReason = "manual_resolution"
    }

    func hasTrade(signalID: String) -> Bool {
        tradeIDSet.contains(signalID)
    }

    func canRegister(signalID: String) -> Bool {
        lastServerSync != nil && !tradeIDSet.contains(signalID)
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
        } catch let serverError as ForwardServerClient.ServerError where {
            switch serverError {
            case .unauthorized, .forbidden, .invalidTrade: return true
            default: return false
            }
        }() {
            // Definite client/auth rejection: the trade was not written, keep lastServerSync intact.
            throw serverError
        } catch {
            // An ambiguous/lost response may follow a successful write. Check the journal before allowing another attempt.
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
            manualResolutions.removeValue(forKey: trade.signalId)
            persistManualResolutions()
            trades.removeAll { $0.signalId == trade.signalId }
            serverSyncError = nil
            return nil
        } catch {
            journalRevision += 1
            serverSyncError = error.localizedDescription
            return error.localizedDescription
        }
    }

    func resetAll(onTradeDeleted: (String) async -> String?) async -> String? {
        guard !isResetting else { return nil }
        isResetting = true
        defer { isResetting = false }

        journalRevision += 1
        let snapshot = trades
        var deletedIDs: [String] = []
        var firstError: String?

        if !snapshot.isEmpty {
            let token: String
            do {
                token = try accessToken()
            } catch {
                serverSyncError = error.localizedDescription
                return error.localizedDescription
            }

            let chunkSize = 4
            var idx = 0
            while idx < snapshot.count {
                let chunk = Array(snapshot[idx..<min(idx + chunkSize, snapshot.count)])
                idx += chunkSize
                let results = await withTaskGroup(of: (String, String?).self) { group in
                    for trade in chunk {
                        group.addTask {
                            do {
                                try await ForwardServerClient.delete(signalID: trade.signalId, token: token)
                                return (trade.signalId, nil)
                            } catch {
                                return (trade.signalId, error.localizedDescription)
                            }
                        }
                    }
                    var items: [(String, String?)] = []
                    for await res in group { items.append(res) }
                    return items
                }
                for (sigID, err) in results {
                    if let err {
                        if firstError == nil { firstError = err }
                    } else {
                        deletedIDs.append(sigID)
                    }
                }
            }
        }

        let deletedSet = Set(deletedIDs)
        if deletedIDs.count == snapshot.count {
            manualResolutions.removeAll()
        } else {
            for sigID in deletedIDs {
                manualResolutions.removeValue(forKey: sigID)
            }
        }
        persistManualResolutions()
        trades.removeAll { deletedSet.contains($0.signalId) }
        journalRevision += 1

        var signalResetWarning: String?
        for sigID in deletedIDs {
            if let warn = await onTradeDeleted(sigID), signalResetWarning == nil {
                signalResetWarning = warn
            }
        }

        if deletedIDs.count == snapshot.count {
            serverSyncError = nil
        } else if let firstError {
            serverSyncError = firstError
        }
        return firstError ?? signalResetWarning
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
        if let existing = inFlightRefreshTask {
            return await existing.value
        }
        let revision = journalRevision
        let task = Task<Bool, Never> { @MainActor [weak self] in
            guard let self else { return false }
            defer { self.inFlightRefreshTask = nil }
            do {
                let token = try self.accessToken()
                let report = try await ForwardServerClient.list(baseURL: ForwardServerAddress.cloud, token: token)
                guard !Task.isCancelled else { return false }
                // A list requested before a local mutation cannot overwrite the newer mutation.
                guard self.journalRevision == revision else { return false }
                var seen = Set<String>()
                let updated = try report.trades.map { record in
                    guard seen.insert(record.signalId).inserted else { throw ForwardServerClient.ServerError.invalidResponse }
                    return try self.displayTrade(record)
                }.sorted { $0.confirmedAt > $1.confirmedAt }
                let didChange = self.trades != updated
                if didChange { self.trades = updated }
                let now = Date()
                let minuteChanged = self.lastServerSync.map {
                    Int($0.timeIntervalSince1970 / 60) != Int(now.timeIntervalSince1970 / 60)
                } ?? true
                if didChange || minuteChanged {
                    self.lastServerSync = now
                }
                if self.serverSyncError != nil { self.serverSyncError = nil }
                return true
            } catch {
                if !Task.isCancelled { self.serverSyncError = error.localizedDescription }
                return false
            }
        }
        inFlightRefreshTask = task
        return await task.value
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
        applyManualResolution(to: &trade)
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
        Group {
            if compact {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Label(levels.isLong ? "لانگ (خرید)" : "شورت (فروش)", systemImage: levels.isLong ? "arrow.up.right" : "arrow.down.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(levels.isLong ? ChartPalette.up : ChartPalette.down)
                        Spacer()
                        Text("R:R 1 : \(levels.ratio, format: .number.precision(.fractionLength(0...2)))")
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .environment(\.layoutDirection, .leftToRight)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }

                    HStack(spacing: 8) {
                        compactLevel("نقطه ورود", price: levels.entry, color: .primary)
                        compactLevel("حد ضرر", price: levels.stop, color: ChartPalette.down)
                        compactLevel("تارگت", price: levels.target, color: ChartPalette.up)
                    }
                }
                .monospacedDigit()
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 10))
            } else {
                VStack(spacing: 6) {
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
                    .font(.caption.weight(.semibold))

                    HStack(spacing: 8) {
                        level("ورود", price: levels.entry, color: .primary)
                        level("حد ضرر", price: levels.stop, color: ChartPalette.down)
                        level("تارگت", price: levels.target, color: ChartPalette.up)
                    }
                }
                .font(.caption)
                .monospacedDigit()
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 10))
            }
        }
    }

    private func compactLevel(_ title: LocalizedStringKey, price: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(PriceFormatterHelper.format(price, reference: reference))
                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
                .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
    private static let session: URLSession = AppNetwork.session

    static func latestPrice(baseURL: String, symbol: String, isIranStock: Bool = false) async throws -> Double {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: trimmedBase + "/api/klines") else {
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

struct LiveTradePnL {
    enum Sentiment {
        case profit
        case loss
        case breakeven
    }

    let currentPrice: Double
    let pnlPercent: Double
    let liveR: Double?
    let usdEstimate: Double?

    var sentiment: Sentiment {
        if abs(pnlPercent) < 0.02 { return .breakeven }
        return pnlPercent > 0 ? .profit : .loss
    }

    var statusLabel: String {
        switch sentiment {
        case .profit: "در سود"
        case .loss: "در ضرر"
        case .breakeven: "سر‌به‌سر"
        }
    }

    var tintColor: Color {
        switch sentiment {
        case .profit: ChartPalette.up
        case .loss: ChartPalette.down
        case .breakeven: .secondary
        }
    }

    var iconName: String {
        switch sentiment {
        case .profit: "arrow.up.right.circle.fill"
        case .loss: "arrow.down.right.circle.fill"
        case .breakeven: "equal.circle.fill"
        }
    }

    var signedPercentText: String {
        if sentiment == .breakeven { return "0.00%" }
        let sign = pnlPercent > 0 ? "+" : "−"
        return String(format: "%@%.2f%%", sign, abs(pnlPercent))
    }

    var signedRText: String? {
        guard let liveR, liveR.isFinite else { return nil }
        if abs(liveR) < 0.005 { return "0.00R" }
        let sign = liveR > 0 ? "+" : "−"
        return String(format: "%@%.2fR", sign, abs(liveR))
    }

    var signedUsdText: String? {
        guard let usdEstimate, usdEstimate.isFinite else { return nil }
        if abs(usdEstimate) < 0.005 { return "$0.00" }
        let sign = usdEstimate > 0 ? "+" : "−"
        return String(format: "%@$%.2f", sign, abs(usdEstimate))
    }

    static func compute(
        for trade: ConfirmedTrade,
        livePrice: Double,
        executionRecord: LBankExecutionRecord? = nil
    ) -> LiveTradePnL? {
        guard livePrice.isFinite, livePrice > 0,
              trade.entryPrice.isFinite, trade.entryPrice > 0 else { return nil }
        let isLong = trade.direction == "bullish"
        let delta = isLong ? (livePrice - trade.entryPrice) : (trade.entryPrice - livePrice)
        let pct = (delta / trade.entryPrice) * 100.0
        let riskDist = abs(trade.entryPrice - trade.stopLoss)
        let rValue: Double? = riskDist > 0 ? (delta / riskDist) : nil
        let usd: Double?
        if let rec = executionRecord {
            if rec.quantity > 0, rec.entryPrice > 0 {
                let execDelta = isLong ? (livePrice - rec.entryPrice) : (rec.entryPrice - livePrice)
                usd = execDelta * rec.quantity
            } else if let rValue {
                usd = rValue * rec.actualRiskUsd
            } else {
                usd = nil
            }
        } else {
            usd = nil
        }
        return LiveTradePnL(currentPrice: livePrice, pnlPercent: pct, liveR: rValue, usdEstimate: usd)
    }
}

private struct OpenTradesLiveSummaryView: View {
    let trades: [ConfirmedTrade]
    @ObservedObject var lbankStore: LBankExecutionStore
    @ObservedObject private var pulse = MarketDataService.shared.auxPulse

    var body: some View {
        let _ = pulse.version
        var profitCount = 0
        var lossCount = 0
        var evenCount = 0
        var netR = 0.0
        var hasLive = false
        for trade in trades {
            guard let price = MarketDataService.shared.cell(for: trade.symbol).quote?.price,
                  let pnl = LiveTradePnL.compute(for: trade, livePrice: price, executionRecord: lbankStore.submittedRecord(for: trade.signalId)) else {
                continue
            }
            hasLive = true
            switch pnl.sentiment {
            case .profit: profitCount += 1
            case .loss: lossCount += 1
            case .breakeven: evenCount += 1
            }
            if let r = pnl.liveR { netR += r }
        }
        let tint: Color = !hasLive ? .secondary : (abs(netR) < 0.01 ? .secondary : (netR > 0 ? ChartPalette.up : ChartPalette.down))
        let rSign = netR > 0 ? "+" : (netR < 0 ? "−" : "")
        return HStack(spacing: 8) {
            Image(systemName: "waveform.path.ecg")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            if hasLive {
                Text("شناور بازها:")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                if profitCount > 0 {
                    Text("\(profitCount) سود")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(ChartPalette.up)
                }
                if lossCount > 0 {
                    Text("\(lossCount) ضرر")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(ChartPalette.down)
                }
                if evenCount > 0 {
                    Text("\(evenCount) سر‌به‌سر")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(String(format: "%@%.2fR", rSign, abs(netR)))
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(tint)
                    .environment(\.layoutDirection, .leftToRight)
            } else {
                Text("در حال محاسبه سود/ضرر لحظه‌ای معاملات باز…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct OpenTradeLivePnLStrip: View {
    let trade: ConfirmedTrade
    @ObservedObject var cell: MarketDataService.SymbolQuoteCell
    let execRecord: LBankExecutionRecord?

    var body: some View {
        if let price = cell.quote?.price,
           let pnl = LiveTradePnL.compute(for: trade, livePrice: price, executionRecord: execRecord) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Text("قیمت لحظه‌ای:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(PriceFormatterHelper.format(price, reference: trade.priceReference))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .environment(\.layoutDirection, .leftToRight)
                }

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Image(systemName: pnl.iconName)
                        .font(.system(size: 10))
                    Text(pnl.statusLabel)
                        .font(.caption2.weight(.bold))
                    Text(pnl.signedPercentText)
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .environment(\.layoutDirection, .leftToRight)
                    if let rText = pnl.signedRText {
                        Text("· \(rText)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    if let usdText = pnl.signedUsdText {
                        Text("(\(usdText))")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
                .foregroundStyle(pnl.tintColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(pnl.tintColor.opacity(0.12), in: Capsule())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(pnl.tintColor.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        } else {
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                Text("در حال دریافت قیمت زنده…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

struct TradesJournalView: View {
    @ObservedObject var store: TradeStore
    @ObservedObject private var lbankStore = LBankExecutionStore.shared
    @Environment(\.scenePhase) private var scenePhase
    let chartBaseURL: String
    let onTradeDeleted: (String) async -> String?
    @State private var reportDocument = TradeReportDocument()
    @State private var showExport = false
    @State private var isExporting = false
    @State private var exportError: String?
    @State private var tradeToDelete: ConfirmedTrade?
    @State private var deleteError: String?
    @State private var navPath: [JournalRoute] = []
    @State private var showSettings = false
    @State private var showResetConfirm = false
    @State private var resetError: String?

    private static let rrRatioStyle = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))
    private static let rDeltaStyle = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))

    var body: some View {
        let sortedTrades = store.cachedSortedAllTrades
        NavigationStack(path: $navPath) {
            List {
                if let error = store.serverSyncError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                if store.lastServerSync != nil {
                    Section {
                        statisticsCard
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                if store.lastServerSync != nil && sortedTrades.isEmpty {
                    Section {
                        VStack(spacing: 8) {
                            Image(systemName: "chart.line.uptrend.xyaxis")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            Text("هنوز معامله‌ای ثبت نشده است.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(sortedTrades) { trade in
                            tradeRow(trade)
                        }
                    } header: {
                        HStack {
                            Text("معامله‌ها")
                            Spacer()
                            if let date = store.lastServerSync {
                                Text("به‌روزرسانی \(date, format: .dateTime.hour().minute())")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("فوروارد تست")
            .navigationDestination(for: JournalRoute.self) { route in
                switch route {
                case .trade(let id):
                    ForwardTradeChartView(
                        store: store,
                        tradeID: id,
                        baseURL: chartBaseURL,
                        onTradeDeleted: onTradeDeleted
                    )
                case .filter(let filter):
                    let lbankIDs = Set(lbankStore.recordsBySignalID.values.filter { $0.status == "submitted" }.map(\.signalId))
                    let matches = filter.trades(in: store.trades, lbankSignalIDs: lbankIDs)
                    List {
                        if matches.isEmpty {
                            Text("در این بخش معامله‌ای ثبت نشده است.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(matches) { trade in
                            tradeRow(trade)
                        }
                    }
                    .navigationTitle(filter.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .refreshable { await store.refresh() }
                }
            }
            .refreshable { await store.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("قوانین معامله")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showResetConfirm = true
                    } label: {
                        if store.isResetting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.counterclockwise")
                        }
                    }
                    .disabled((store.trades.isEmpty && lbankStore.recordsBySignalID.isEmpty) || store.isResetting)
                    .accessibilityLabel("ریست فوروارد تست")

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
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    StrategySettingsView()
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("بستن") { showSettings = false }
                            }
                        }
                }
                .environment(\.layoutDirection, .rightToLeft)
                .presentationDragIndicator(.visible)
            }
            .fileExporter(isPresented: $showExport, document: reportDocument,
                          contentType: .commaSeparatedText, defaultFilename: "Structura-Forward") { result in
                if case .failure(let error) = result { exportError = error.localizedDescription }
            }
            .confirmationDialog("ریست فوروارد تست؟", isPresented: $showResetConfirm, titleVisibility: .visible) {
                if !store.trades.isEmpty {
                    Button("صفر کردن معاملات فوروارد تست", role: .destructive) {
                        Task {
                            resetError = await store.resetAll(onTradeDeleted: onTradeDeleted)
                        }
                    }
                }
                if !lbankStore.recordsBySignalID.isEmpty {
                    Button("ریست کامل (فوروارد تست + سوابق LBank)", role: .destructive) {
                        Task {
                            resetError = await store.resetAll(onTradeDeleted: onTradeDeleted)
                            lbankStore.clearAllRecords()
                        }
                    }
                }
                Button("انصراف", role: .cancel) {}
            } message: {
                Text("تمام معاملات ثبت‌شده از ژورنال سرور حذف و سیگنال‌های مرتبط به حالت انتظار برگردانده می‌شوند.")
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
                Text("معامله از ژورنال حذف و وضعیت سیگنال به انتظار برگردانده می‌شود.")
            }
            .alert("خطا در ریست فوروارد تست", isPresented: Binding(
                get: { resetError != nil },
                set: { if !$0 { resetError = nil } }
            )) {
                Button("باشه") { resetError = nil }
            } message: {
                Text(resetError ?? "")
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
        .onDisappear {
            MarketDataService.shared.setAuxiliaryStream(owner: "forward_journal", symbols: [])
        }
        .task(id: openQuotePollKey) {
            let symbols = openTradeSymbols
            guard scenePhase == .active, !symbols.isEmpty else {
                MarketDataService.shared.setAuxiliaryStream(owner: "forward_journal", symbols: [])
                return
            }
            MarketDataService.shared.configure(baseURL: chartBaseURL)
            MarketDataService.shared.setAuxiliaryStream(owner: "forward_journal", symbols: symbols)
            defer {
                MarketDataService.shared.setAuxiliaryStream(owner: "forward_journal", symbols: [])
            }
            while !Task.isCancelled {
                // Only hit REST for non-Binance symbols or if a WebSocket quote is missing/stale (>15s).
                let now = Date()
                let restFallbackSymbols = symbols.filter { sym in
                    if !MarketDataService.isBinanceStreamable(sym) { return true }
                    guard let updated = MarketDataService.shared.cell(for: sym).quote?.updatedAt else { return true }
                    return now.timeIntervalSince(updated) > 15
                }
                if !restFallbackSymbols.isEmpty {
                    await MarketDataService.shared.refreshQuotesNow(symbols: restFallbackSymbols)
                }
                if Task.isCancelled { return }
                do { try await Task.sleep(for: .seconds(10)) }
                catch { return }
            }
        }
    }

    private var openTrades: [ConfirmedTrade] {
        store.trades.filter { $0.status == .open && $0.serverStatus != "unresolved" }
    }

    private var openTradeSymbols: [String] {
        Array(Set(openTrades.map { $0.symbol.uppercased() })).sorted()
    }

    private var openQuotePollKey: String {
        "\(scenePhase == .active)|\(chartBaseURL)|\(openTradeSymbols.joined(separator: ","))"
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

    private var statisticsCard: some View {
        let stats = store.cachedStatistics
        let rColor: Color = stats.totalR > 0 ? ChartPalette.up : (stats.totalR < 0 ? ChartPalette.down : .primary)
        let submittedIDs = Set(lbankStore.recordsBySignalID.values.lazy.filter { $0.status == "submitted" }.map(\.signalId))
        let lbankCount = submittedIDs.intersection(store.tradeIDSet).count
        let telegramOnlyCount = max(0, stats.totalCount - lbankCount)

        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    navPath = [.filter(.closed)]
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("وین‌ریت")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(stats.winRateText)
                            .font(.title2.bold().monospacedDigit())
                            .foregroundStyle(.primary)
                            .environment(\.layoutDirection, .leftToRight)
                        Text("\(stats.resolvedCount.formatted()) بسته")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)

                Button {
                    navPath = [.filter(.closed)]
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("مجموع R")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(stats.totalRText)
                            .font(.title2.bold().monospacedDigit())
                            .foregroundStyle(rColor)
                            .environment(\.layoutDirection, .leftToRight)
                        Text("نظری")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                filterChip("کل", value: stats.totalCount.formatted(), tint: .primary, filter: .all)
                filterChip("باز", value: stats.openCount.formatted(), tint: .blue, filter: .open)
                filterChip("سود", value: stats.targetCount.formatted(), tint: ChartPalette.up, filter: .target)
                filterChip("ضرر", value: stats.stopCount.formatted(), tint: ChartPalette.down, filter: .stop)
            }

            HStack(spacing: 8) {
                filterChip("معامله LBank", value: lbankCount.formatted(), tint: .indigo, filter: .lbankOnly)
                filterChip("تأیید دستی (بدون LBank)", value: telegramOnlyCount.formatted(), tint: .secondary, filter: .telegramOnly)
            }

            if !openTrades.isEmpty {
                OpenTradesLiveSummaryView(trades: openTrades, lbankStore: lbankStore)
            }

            if stats.resolvedCount > 0 {
                if stats.equityPoints.count >= 3 {
                    equityCurveCard(points: stats.equityPoints, totalR: stats.totalR)
                }
                let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
                LazyVGrid(columns: columns, spacing: 8) {
                    metricPill("ضریب سود (PF)", value: stats.profitFactorText, tint: .primary)
                    metricPill("حداکثر افت (DD)", value: stats.maxDrawdownText, tint: stats.maxDrawdown > 0 ? ChartPalette.down : .secondary)
                    metricPill("امید ریاضی", value: stats.expectancyText, tint: stats.totalR >= 0 ? ChartPalette.up : ChartPalette.down)
                    if let bestLabel = stats.bestSymbolLabel {
                        metricPill("بهترین نماد", value: bestLabel, tint: ChartPalette.up)
                    } else if let worstLabel = stats.worstSymbolLabel {
                        metricPill("ضعیف‌ترین نماد", value: worstLabel, tint: ChartPalette.down)
                    }
                    if stats.bosCount > 0 {
                        metricPill("BOS · \(stats.bosCount) معامله", value: stats.bosValueText, tint: stats.bosNetR >= 0 ? ChartPalette.up : ChartPalette.down, isRTLValue: true)
                    }
                    if stats.chochCount > 0 {
                        metricPill("CHoCH · \(stats.chochCount) معامله", value: stats.chochValueText, tint: stats.chochNetR >= 0 ? ChartPalette.up : ChartPalette.down, isRTLValue: true)
                    }
                }
            }

            if stats.reviewCount > 0 {
                Button {
                    navPath = [.filter(.review)]
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                        Text("\(stats.reviewCount.formatted()) معامله نیاز به بررسی دارد")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                        Spacer()
                        Image(systemName: "chevron.left")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange.opacity(0.8))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func equityCurveCard(points: [Double], totalR: Double) -> some View {
        let lineColor: Color = totalR > 0 ? ChartPalette.up : (totalR < 0 ? ChartPalette.down : .blue)
        let rawMin = min(points.min() ?? 0, 0)
        let rawMax = max(points.max() ?? 0, 0)
        let padding = max((rawMax - rawMin) * 0.18, 0.35)
        let minV = rawMin - padding
        let maxV = rawMax + padding
        let span = max(maxV - minV, 0.001)
        let formatR: (Double) -> String = { val in
            if abs(val) < 0.005 { return "0R" }
            let sign = val > 0 ? "+" : ""
            return "\(sign)\(val.formatted(.number.precision(.fractionLength(0...1))))R"
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("منحنی سود و زیان تجمعی (بر حسب R)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("شروع از 0R · بالا = سود (+R)، پایین = ضرر (-R)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Text("\(points.count - 1) معامله بسته")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
            }

            HStack(alignment: .center, spacing: 6) {
                // Y-axis reference labels
                VStack(alignment: .trailing, spacing: 0) {
                    Text(formatR(rawMax))
                        .foregroundStyle(rawMax > 0 ? ChartPalette.up : .secondary)
                    Spacer()
                    Text("0R")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(formatR(rawMin))
                        .foregroundStyle(rawMin < 0 ? ChartPalette.down : .secondary)
                }
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .frame(width: 38, height: 92)
                .environment(\.layoutDirection, .leftToRight)

                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height
                    let yFor: (Double) -> CGFloat = { val in
                        h - CGFloat((val - minV) / span) * h
                    }
                    let zeroY = yFor(0)
                    let topY = yFor(rawMax)
                    let bottomY = yFor(rawMin)
                    let stepX = points.count > 1 ? w / CGFloat(points.count - 1) : w
                    let coords: [CGPoint] = points.enumerated().map { i, val in
                        CGPoint(x: CGFloat(i) * stepX, y: yFor(val))
                    }
                    let curvePath = Path { path in
                        for (i, pt) in coords.enumerated() {
                            if i == 0 { path.move(to: pt) }
                            else { path.addLine(to: pt) }
                        }
                    }
                    let fillPath = Path { path in
                        guard let first = coords.first, let last = coords.last else { return }
                        path.addPath(curvePath)
                        path.addLine(to: CGPoint(x: last.x, y: zeroY))
                        path.addLine(to: CGPoint(x: first.x, y: zeroY))
                        path.closeSubpath()
                    }
                    ZStack {
                        // Subtle top/bottom reference gridlines
                        Path { p in
                            if abs(topY - zeroY) > 6 {
                                p.move(to: CGPoint(x: 0, y: topY))
                                p.addLine(to: CGPoint(x: w, y: topY))
                            }
                            if abs(bottomY - zeroY) > 6 {
                                p.move(to: CGPoint(x: 0, y: bottomY))
                                p.addLine(to: CGPoint(x: w, y: bottomY))
                            }
                        }
                        .stroke(Color.secondary.opacity(0.16), lineWidth: 0.7)

                        // Clear 0R baseline
                        Path { p in
                            p.move(to: CGPoint(x: 0, y: zeroY))
                            p.addLine(to: CGPoint(x: w, y: zeroY))
                        }
                        .stroke(Color.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

                        // Area fill
                        fillPath.fill(
                            LinearGradient(
                                colors: [lineColor.opacity(0.20), lineColor.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        // Cumulative curve
                        curvePath.stroke(
                            lineColor,
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                        )

                        // Trade points + readable value tags when few trades
                        ForEach(Array(points.enumerated()), id: \.offset) { idx, val in
                            let pt = coords[idx]
                            let isStart = idx == 0
                            let prev = isStart ? 0.0 : points[idx - 1]
                            let dotColor: Color = isStart ? .secondary : (val >= prev ? ChartPalette.up : ChartPalette.down)
                            Circle()
                                .fill(dotColor)
                                .frame(width: isStart ? 6 : 8, height: isStart ? 6 : 8)
                                .overlay(Circle().stroke(Color(.secondarySystemGroupedBackground), lineWidth: 1.5))
                                .position(pt)

                            if points.count <= 10 {
                                let delta = val - prev
                                let labelText = isStart ? "شروع" : formatR(val)
                                let tagY: CGFloat = isStart
                                    ? max(9, min(h - 9, pt.y - 12))
                                    : (delta >= 0 ? max(9, pt.y - 12) : min(h - 9, pt.y + 12))
                                let tagX = min(max(pt.x, 16), max(16, w - 16))
                                Text(labelText)
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(isStart ? Color.secondary : dotColor)
                                    .padding(.horizontal, 3)
                                    .padding(.vertical, 1)
                                    .background(Color(.secondarySystemGroupedBackground).opacity(0.88), in: Capsule())
                                    .position(x: tagX, y: tagY)
                            }
                        }
                    }
                }
                .frame(height: 92)
            }
            .environment(\.layoutDirection, .leftToRight)

            // X-axis caption aligned left-to-right with the curve
            HStack {
                Text("شروع (0R)")
                Spacer()
                if points.count > 2 {
                    Text("ترتیب بسته‌شدن معاملات →")
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                Text("معامله \(points.count - 1)")
            }
            .font(.system(size: 9.5))
            .foregroundStyle(.secondary)
            .padding(.leading, 44)
            .environment(\.layoutDirection, .leftToRight)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func filterChip(_ title: LocalizedStringKey, value: String, tint: Color, filter: JournalFilter) -> some View {
        Button {
            navPath = [.filter(filter)]
        } label: {
            VStack(spacing: 2) {
                Text(value)
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func metricPill(_ title: String, value: String, tint: Color, isRTLValue: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(value)
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .environment(\.layoutDirection, isRTLValue ? .rightToLeft : .leftToRight)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    private func tradeRow(_ trade: ConfirmedTrade) -> some View {
        let isUnresolved = trade.serverStatus == "unresolved"
        return Button {
            navPath.append(.trade(trade.signalId))
        } label: {
            HStack(spacing: 6) {
                tradeSummary(trade)
                Image(systemName: "chevron.left")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(trade.status == .open ? "چارت معامله را باز می‌کند" : "نتیجه و چارت معامله را باز می‌کند")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("حذف", role: .destructive) { tradeToDelete = trade }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if isUnresolved {
                Button {
                    withAnimation { store.resolveManually(trade, as: .target) }
                } label: {
                    Label("تارگت", systemImage: "checkmark.circle.fill")
                }
                .tint(ChartPalette.up)
                Button {
                    withAnimation { store.resolveManually(trade, as: .stop) }
                } label: {
                    Label("حد ضرر", systemImage: "xmark.circle.fill")
                }
                .tint(ChartPalette.down)
            }
        }
        .contextMenu {
            if isUnresolved {
                Button {
                    withAnimation { store.resolveManually(trade, as: .target) }
                } label: {
                    Label("ثبت دستی: تارگت خورد", systemImage: "checkmark.circle")
                }
                Button {
                    withAnimation { store.resolveManually(trade, as: .stop) }
                } label: {
                    Label("ثبت دستی: حد ضرر خورد", systemImage: "xmark.circle")
                }
                Divider()
            }
            Button(role: .destructive) {
                tradeToDelete = trade
            } label: {
                Label("حذف معامله", systemImage: "trash")
            }
        }
    }

    private func tradeSummary(_ trade: ConfirmedTrade) -> some View {
        let isLong = trade.direction == "bullish"
        let isUnresolved = trade.serverStatus == "unresolved"
        let statusTitle: String
        let statusColor: Color
        if isUnresolved {
            statusTitle = "بررسی"
            statusColor = .orange
        } else {
            switch trade.status {
            case .open:
                statusTitle = "باز"
                statusColor = .blue
            case .target:
                statusTitle = "تارگت"
                statusColor = ChartPalette.up
            case .stop:
                statusTitle = "حد ضرر"
                statusColor = ChartPalette.down
            }
        }
        let realizedR = trade.status == .target ? trade.rrRatio : -1.0

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(trade.ticker)
                    .font(.subheadline.weight(.bold).monospaced())
                    .environment(\.layoutDirection, .leftToRight)
                Text(trade.tfLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                Text(isLong ? "لانگ" : "شورت")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isLong ? ChartPalette.up : ChartPalette.down)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background((isLong ? ChartPalette.up : ChartPalette.down).opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                Spacer(minLength: 4)
                Text(statusTitle)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(statusColor.opacity(0.12), in: Capsule())
            }

            HStack(spacing: 8) {
                compactPrice("ورود", value: trade.entryPrice, reference: trade.priceReference, color: .primary)
                compactPrice("حد ضرر", value: trade.stopLoss, reference: trade.priceReference, color: ChartPalette.down)
                compactPrice("تارگت", value: trade.takeProfit, reference: trade.priceReference, color: ChartPalette.up)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

            if trade.status == .open && !isUnresolved {
                OpenTradeLivePnLStrip(
                    trade: trade,
                    cell: MarketDataService.shared.cell(for: trade.symbol),
                    execRecord: lbankStore.submittedRecord(for: trade.signalId)
                )
            }

            HStack(spacing: 8) {
                let execRecord = lbankStore.submittedRecord(for: trade.signalId)
                let source: TradeExecutionSource = execRecord != nil ? .lbankFutures : .telegramOnly
                Label(source.badgeTitle, systemImage: source == .lbankFutures ? "bolt.shield.fill" : "paperplane")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(source == .lbankFutures ? .indigo : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((source == .lbankFutures ? Color.indigo : Color.secondary).opacity(0.12), in: Capsule())
                if let execRecord {
                    Text(String(format: "-$%.2f · %dx", execRecord.actualRiskUsd, execRecord.leverage))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.indigo)
                        .environment(\.layoutDirection, .leftToRight)
                }
                Spacer(minLength: 4)
            }

            HStack(spacing: 8) {
                Text("R:R 1:\(trade.rrRatio.formatted(Self.rrRatioStyle))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
                if trade.status != .open && !isUnresolved {
                    Text((realizedR > 0 ? "+" : "") + realizedR.formatted(Self.rDeltaStyle) + "R")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(realizedR >= 0 ? ChartPalette.up : ChartPalette.down)
                        .environment(\.layoutDirection, .leftToRight)
                }
                Spacer(minLength: 4)
                Text(trade.serverCandleAt ?? trade.confirmedAt, format: .dateTime.month().day().hour().minute())
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if isUnresolved {
                Text(trade.unresolvedExplanation)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 3)
    }

    private func compactPrice(_ title: LocalizedStringKey, value: Double, reference: String?, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(PriceFormatterHelper.format(value, reference: reference))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity)
    }

    private enum JournalRoute: Hashable {
        case filter(JournalFilter)
        case trade(String)
    }

    private enum JournalFilter: Hashable {
        case all, open, closed, target, stop, review, lbankOnly, telegramOnly

        var title: LocalizedStringKey {
            switch self {
            case .all: "کل سیگنال‌های ثبت‌شده"
            case .open: "معامله‌های باز"
            case .closed: "معامله‌های بسته"
            case .target: "سودها"
            case .stop: "ضررها"
            case .review: "نیاز به بررسی"
            case .lbankOnly: "معامله‌های اجراشده در LBank"
            case .telegramOnly: "تأیید دستی (بدون معامله LBank)"
            }
        }

        func trades(in trades: [ConfirmedTrade], lbankSignalIDs: Set<String> = []) -> [ConfirmedTrade] {
            let matches = trades.filter { trade in
                switch self {
                case .all: true
                case .open: trade.status == .open && trade.serverStatus != "unresolved"
                case .closed: trade.status == .target || trade.status == .stop
                case .target: trade.status == .target
                case .stop: trade.status == .stop
                case .review: trade.serverStatus == "unresolved"
                case .lbankOnly: lbankSignalIDs.contains(trade.signalId)
                case .telegramOnly: !lbankSignalIDs.contains(trade.signalId)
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
            case .all, .open, .lbankOnly, .telegramOnly:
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
