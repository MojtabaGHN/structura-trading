
import SwiftUI
import UserNotifications
import Combine
import SafariServices
import CryptoKit
// MARK: - Models

nonisolated struct SignalsResponse: Codable {
    let snapshotVersion: Int?
    let ok: Bool
    let updatedAt: Double?
    let count: Int?
    let signals: [OteSignal]?
    let error: String?
}

nonisolated struct SignalsFeedResponse: Codable {
    let ok: Bool
    let snapshotVersion: Int?
    let notModified: Bool?
    let contentHash: String?
    let updatedAtMs: Double?
    let lastScanAtMs: Double?
    let isScanning: Bool?
    let items: [OteSignal]?
    let error: String?
}

nonisolated struct FeedTelegramMeta: Codable, Hashable {
    let sentAtMs: Double?
}

struct MainPageSignalRef: Codable {
    let id: String?
    let dedupeKey: String?
    let symbol: String?
    let ticker: String?
    let faName: String?
    let timeframe: String?
    let tfLabel: String?
    let kind: String?
    let label: String?
    let direction: String?
    let touchLevel: Int?
    let retracementPct: Double?
    let price: Double?
    let sentAt: Double?
    let impulsePower: Double?
    let pullbackPower: Double?
    let powerRatio: Double?
    let grade: String?
    let category: String?
    let confluence: SignalConfluence?

    func toFallbackOteSignal() -> OteSignal? {
        guard let symbol, !symbol.isEmpty, let timeframe, !timeframe.isEmpty else { return nil }
        let rawIdSource = (dedupeKey?.isEmpty == false ? dedupeKey! : (id ?? "\(symbol):\(timeframe)"))
        let normalizedId = rawIdSource.replacingOccurrences(of: ":", with: "-")
        let priceVal = price ?? 0
        let formattedPrice: String? = price.map { Self.formatPrice($0, category: category) }
        return OteSignal(
            id: normalizedId,
            dedupeKey: dedupeKey,
            symbol: symbol,
            ticker: ticker ?? symbol,
            faName: faName,
            category: category,
            timeframe: timeframe,
            tfLabel: tfLabel ?? timeframe.uppercased(),
            kind: kind ?? "BOS",
            scope: nil,
            label: label ?? "OTE \(kind ?? "BOS")",
            direction: direction ?? "bullish",
            price: priceVal,
            priceFormatted: formattedPrice,
            fib618: nil,
            fib786: nil,
            zoneLow: nil,
            zoneHigh: nil,
            retracementPct: retracementPct,
            touchLevel: touchLevel,
            touchLevelLabel: nil,
            impulsePower: impulsePower,
            pullbackPower: pullbackPower,
            powerRatio: powerRatio,
            grade: grade,
            score: nil,
            confluence: confluence,
            detectedAt: sentAt,
            sentAt: sentAt,
            decision: "pending",
            decidedAt: nil,
            decisionNote: nil,
            decisionSource: nil,
            chartImageUrl: "/api/signals/\(normalizedId)/chart.png"
        )
    }

    private static let iranPriceStyle = FloatingPointFormatStyle<Double>.number
        .locale(Locale(identifier: "en_US_POSIX"))
        .grouping(.automatic)
        .precision(.fractionLength(0))

    private static func formatPrice(_ value: Double, category: String? = nil) -> String {
        if let cat = category?.lowercased(), ["iran_stocks", "iran_stock", "bourse", "tse"].contains(cat) {
            return value.formatted(iranPriceStyle)
        }
        let absVal = abs(value)
        if absVal >= 1000 { return String(format: "%.2f", value) }
        if absVal >= 1 { return String(format: "%.4f", value) }
        if absVal >= 0.01 { return String(format: "%.5f", value) }
        if absVal >= 0.0001 { return String(format: "%.7f", value) }
        return String(format: "%.8f", value)
    }
}

struct MainPageSyncConfig: Codable {
    let isScanning: Bool?
    let lastScanAt: Double?
    let autoScanEnabled: Bool?
}

struct MainPageSyncResponse: Codable {
    let snapshotVersion: Int?
    let config: MainPageSyncConfig?
    let signals: [MainPageSignalRef]?
}

nonisolated struct SignalMarketWitness: Codable, Hashable {
    let symbol: String
    let status: String
    let direction: String?
}

nonisolated struct SignalConfluence: Codable, Hashable {
    let pairSymbol: String?
    var pairHunt: Bool? = nil
    let pairTicker: String?
    let relation: String?
    let status: String?
    let pairOteLabel: String?
    let pairDirection: String?
    let pairRetracementPct: Double?
    let pairImpulsePower: Double?
    let pairPullbackPower: Double?
    let pairStrongPower: Bool?
    let shortTag: String?
    let marketSummaryFa: String?
    let alignedLeaders: Int?
    let totalLeaders: Int?
    let marketWitnesses: [SignalMarketWitness]?
    let noteFa: String?
}

nonisolated struct SignalClassification: Codable, Hashable {
    let id: String
    let name: String
    let nameFa: String?
    let family: String
    let subtype: String?
    let scope: String?
    let version: String
    let classificationMode: String?
}

nonisolated struct SignalReason: Codable, Hashable {
    let summary: String?
    let codes: [String]?
}

nonisolated struct OriginHunt: Codable, Hashable {
    let kind: String
    let level: Double
    let pivotTime: Double
    let time: Double
    let count: Int
}

nonisolated struct OteSignal: Codable, Identifiable, Hashable {
    var returnHunt: Bool? = nil
    var returnTime: Double? = nil
    var returnTurnTime: Double? = nil
    var returnPrice: Double? = nil
    var originHunt: OriginHunt? = nil
    var hasOriginLiquiditySweep: Bool? = nil
    var originSweepPrice: Double? = nil
    let id: String
    let dedupeKey: String?
    let symbol: String
    let ticker: String
    let faName: String?
    let category: String?
    let timeframe: String
    let tfLabel: String
    let kind: String
    let scope: String?
    let label: String
    var bosNumber: Int? = nil
    let direction: String
    let price: Double
    let priceFormatted: String?
    let fib618: Double?
    let fib786: Double?
    let zoneLow: Double?
    let zoneHigh: Double?
    let retracementPct: Double?
    let touchLevel: Int?
    let touchLevelLabel: String?
    let impulsePower: Double?
    let pullbackPower: Double?
    let powerRatio: Double?
    let grade: String?
    let score: Int?
    let confluence: SignalConfluence?
    let detectedAt: Double?
    var detectedAtMs: Double? = nil
    var telegram: FeedTelegramMeta? = nil
    var sentAt: Double?
    var decision: String
    var decidedAt: Double?
    var decisionNote: String?
    var decisionSource: String?
    let chartImageUrl: String?
    var waveStartPrice: Double? = nil
    var strategy: SignalClassification? = nil
    var signalReason: SignalReason? = nil
    var trendlineBreak: AnalysisTrendlineBreak? = nil

    var isBuy: Bool { direction == "bullish" }
    /// Compact strategy label including BOS sequence number when present (e.g. `OTE BOS 1`, `OTE BOS 2`, `OTE CHoCH`).
    var strategyDisplayTitle: String {
        if let cls = strategy {
            if cls.family == "BOS" {
                if let n = bosNumber, n > 0 { return "OTE BOS \(n)" }
                return "OTE BOS"
            }
            if cls.family == "CHoCH" { return "OTE CHoCH" }
            return cls.nameFa ?? cls.name
        }
        if kind.uppercased() == "BOS", let n = bosNumber, n > 0 {
            return label.contains("\(n)") ? label : "\(label) \(n)"
        }
        return label
    }
    var isIranStock: Bool {
        let cat = category?.lowercased() ?? ""
        if ["iran_stocks", "iran_stock", "bourse", "tse"].contains(cat) { return true }
        let upper = symbol.uppercased()
        if upper.hasPrefix("TSE:") || upper.hasPrefix("IR:") || upper.hasPrefix("TSE_") { return true }
        if cat.isEmpty {
            return symbol.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
        }
        return false
    }
    private static let iranDisplayPriceStyle = FloatingPointFormatStyle<Double>.number
        .locale(Locale(identifier: "en_US_POSIX"))
        .grouping(.automatic)
        .precision(.fractionLength(0))

    var displayPriceText: String? {
        if let priceFormatted, !priceFormatted.isEmpty {
            return isIranStock && !priceFormatted.contains("ریال") ? "\(priceFormatted) ریال" : priceFormatted
        }
        if isIranStock {
            return price.formatted(Self.iranDisplayPriceStyle) + " ریال"
        }
        return nil
    }
    var marketGroup: MarketSignalCounts.Group? {
        let cat = category?.lowercased()
        let sym = symbol.uppercased().replacingOccurrences(of: " ", with: "")
        guard !sym.isEmpty else { return nil }
        if isIranStock { return .iranStocks }
        if cat == "forex" { return .forex }
        if cat == "indices" || cat == "index" { return .indices }
        guard cat == nil || cat == "crypto" || cat == "crypto_btc" else { return nil }
        let cleanTicker = ticker.uppercased().replacingOccurrences(of: " ", with: "")
        let parts = cleanTicker.split(separator: "/", omittingEmptySubsequences: false)
        let base: String
        let quote: String
        if parts.count == 2 {
            base = String(parts[0])
            quote = String(parts[1])
        } else if parts.count == 1,
                  let suffix = ["USDT", "USDC", "BTC", "USD"].first(where: { sym.hasSuffix($0) && sym.count > $0.count }) {
            base = String(sym.dropLast(suffix.count))
            quote = suffix
        } else {
            return nil
        }
        guard !base.isEmpty else { return nil }
        if base == "BTC" && ["USDT", "USDC", "USD"].contains(quote) { return .bitcoin }
        if base != "BTC" && quote == "BTC" { return .altBitcoin }
        if base != "BTC" && (quote == "USDT" || quote == "USDC" || (quote == "USD" && cat == "crypto")) { return .altDollar }
        return nil
    }
    var marketIdentity: String {
        switch marketGroup {
        case .bitcoin, .altBitcoin, .altDollar:
            let cleanTicker = ticker.uppercased().replacingOccurrences(of: " ", with: "")
            if let slash = cleanTicker.firstIndex(of: "/") {
                return String(cleanTicker[..<slash])
            }
            let sym = symbol.uppercased()
            if let suffix = ["USDT", "USDC", "BTC", "USD"].first(where: { sym.hasSuffix($0) && sym.count > $0.count }) {
                return String(sym.dropLast(suffix.count))
            }
            return sym
        default:
            return symbol.uppercased().replacingOccurrences(of: " ", with: "")
        }
    }
    var pairedMarketSymbol: String? {
        if let pair = confluence?.pairSymbol?.trimmingCharacters(in: .whitespacesAndNewlines), !pair.isEmpty {
            return pair
        }
        return ChartSymbolCatalog.pairedSymbol(for: symbol)
    }
    var pairedMarketTicker: String? {
        if let pairTicker = confluence?.pairTicker?.trimmingCharacters(in: .whitespacesAndNewlines), !pairTicker.isEmpty {
            return pairTicker
        }
        return pairedMarketSymbol.map { ChartSymbolCatalog.displayTicker(for: $0) }
    }
    var isStrongWitness: Bool { confluence?.status == "strong_ote" }
    /// True when the pullback wave reaching OTE has weaker power than the BOS/CHoCH impulse wave.
    var hasSlowPullbackPower: Bool {
        if let imp = impulsePower, let pb = pullbackPower {
            return imp > pb
        }
        return signalReason?.codes?.contains("impulse_gt_pullback") ?? true
    }
    var pairedConfluenceSlowPullback: Bool? {
        if let strong = confluence?.pairStrongPower { return strong }
        if let imp = confluence?.pairImpulsePower, let pb = confluence?.pairPullbackPower {
            return imp > pb
        }
        return nil
    }
    var hasStrongAlignedPair: Bool {
        guard let confluence, confluence.status == "strong_ote", confluence.relation == "same",
              confluence.pairDirection == direction, let pair = confluence.pairSymbol?.uppercased() else { return false }
        let value = symbol.uppercased()
        if value.hasSuffix("USDT") {
            let base = String(value.dropLast(4))
            return !base.isEmpty && base != "BTC" && pair == base + "BTC"
        }
        if value.hasSuffix("BTC") {
            let base = String(value.dropLast(3))
            return !base.isEmpty && pair == base + "USDT"
        }
        return false
    }
    var hasAlignedBitcoin: Bool {
        confluence?.marketWitnesses?.contains {
            $0.symbol == "BTCUSDT" && $0.status == "aligned_ote" && $0.direction == direction
        } == true
    }
    var arrivedTimestampMs: Double? { sentAt ?? telegram?.sentAtMs ?? detectedAt ?? detectedAtMs }

    var relativeArrivalText: String? {
        guard let tsMs = arrivedTimestampMs else { return nil }
        let diffSec = max(0, Int(Date().timeIntervalSince1970 - tsMs / 1000.0))
        if diffSec < 60 { return "الان" }
        let mins = diffSec / 60
        if mins < 60 { return "\(mins)د پیش" }
        let hrs = mins / 60
        if hrs < 24 { return "\(hrs)س پیش" }
        let days = hrs / 24
        return "\(days)ر پیش"
    }

    private static let persianDateStyle = Date.FormatStyle(
        date: .numeric,
        time: .shortened,
        locale: Locale(identifier: "fa_IR"),
        calendar: Calendar(identifier: .persian)
    )

    /// تاریخ و ساعت دریافت سیگنال (تقویم شمسی)
    var arrivalDateText: String? {
        guard let tsMs = arrivedTimestampMs else { return nil }
        return Date(timeIntervalSince1970: tsMs / 1000.0).formatted(Self.persianDateStyle)
    }
}

struct DecisionRequest: Codable {
    let decision: String
    let note: String?
}

struct DecisionResponse: Codable {
    let ok: Bool
    let id: String?
    let decision: String?
    let decidedAt: Double?
    let note: String?
    let telegramSent: Bool?
    let error: String?
}

struct NotifyHitRequest: Encodable {
    struct TradeLevels: Encodable {
        let entryPrice: Double
        let stopLoss: Double
        let takeProfit: Double

        init(_ trade: ConfirmedTrade) {
            entryPrice = trade.entryPrice
            stopLoss = trade.stopLoss
            takeProfit = trade.takeProfit
        }
    }

    let hitId: String
    let confirmed: Bool?
    let note: String?
    let tradeLevels: TradeLevels?
}

struct NotifyHitResponse: Codable {
    let ok: Bool?
    let error: String?
}

enum SignalFilter: String, CaseIterable, Identifiable {
    case pending = "در انتظار"
    case confirm = "تأیید شده"
    case reject = "رد شده"
    case all = "همه"

    var id: String { rawValue }

    /// Long, explicit name used for captions and accessibility.
    var explanationTitle: String {
        rawValue
    }
}

struct ChartNavigationTarget: Equatable {
    let id = UUID()
    let symbol: String
    let timeframe: String
    let signalID: String?
}

// MARK: - ViewModel

@MainActor
final class SignalsViewModel: ObservableObject {
    static let syncIntervalSeconds = 5
    static let backgroundTabSyncIntervalSeconds = 20
    private static let alertsRefreshIntervalSeconds: TimeInterval = 30
    static let defaultBaseURL = "https://remix-remix-structura-6724.ai.studio"

    @AppStorage("structura_base_url") var baseURL: String = SignalsViewModel.defaultBaseURL

    @Published var signals: [OteSignal] = []
    @Published private(set) var marketCounts = MarketSignalCounts(signals: [])
    @Published var telegramAlerts: [TelegramSignalAlert] = []
    @Published private(set) var cachedFilteredSignals: [OteSignal] = []
    @Published private(set) var cachedFilteredAlerts: [TelegramSignalAlert] = []
    @Published private(set) var cachedFilterCounts: [SignalFilter: Int] = [:]
    @Published private(set) var cachedOtherMarketMatchesCount: Int = 0
    struct PairedPowerMetrics: Equatable {
        let impulse: Double
        let pullback: Double
    }

    @Published private(set) var pairedPowerVerifiedBySignalID: [String: Bool] = [:]
    @Published private(set) var pairedPowerMetricsBySignalID: [String: PairedPowerMetrics] = [:]
    @Published var isLoading = false
    @Published var isManualRefreshing = false
    @Published var isLoadingAlerts = false
    @Published var isServerScanning = false
    @Published var isSubmitting = false
    @Published var errorMessage: String?
    @Published var alertsError: String?
    @Published var statusMessage: String?
    @Published var listSyncWarning: String?
    @Published var lastUpdated: Date?
    @Published var alertsLastUpdated: Date?
    @Published var selectedFilter: SignalFilter = .pending {
        didSet { if oldValue != selectedFilter { recomputeDerivedFilters() } }
    }
    @Published var selectedMarketGroup: MarketSignalCounts.Group? = nil {
        didSet { if oldValue != selectedMarketGroup { recomputeDerivedFilters() } }
    }
    @Published var onlyTrendlineBreaks: Bool = false {
        didSet { if oldValue != onlyTrendlineBreaks { recomputeDerivedFilters() } }
    }
    /// Venue filter: nil = all, or restrict the list to signals tradeable/listed on that venue.
    @Published var selectedVenueFilter: VenueKind? = nil {
        didSet { if oldValue != selectedVenueFilter { recomputeDerivedFilters() } }
    }
    @Published private(set) var cachedTrendlineCount: Int = 0
    @Published private(set) var resolvedTrendlineBySignalID: [String: AnalysisTrendlineBreak] = [:]
    @Published var searchText: String = "" {
        didSet { if oldValue != searchText { recomputeDerivedFilters() } }
    }
    @Published var chartNavigationRequest: ChartNavigationTarget?
    let tradeStore = TradeStore()

    private var isFetchInFlight = false
    private var fetchGeneration: Int = 0
    private var isAlertsFetchInFlight = false
    private var lastAlertsFetchAttempt: Date?
    private var lastSnapshotVersion: Int?
    private var lastFeedHash: String?
    private var consecutiveNotModifiedCount = 0
    private var consecutiveFetchErrors = 0
    private(set) var hasSyncedLiveFeed = false
    private var hasLoadedAlerts = false
    private var signalDecisionRevision = 0 {
        didSet { lastFeedHash = nil }
    }
    private var statusDismissTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var strongWitnessVerifyTask: Task<Void, Never>?
    private var witnessVerifyAttemptedAt: [String: Date] = [:]
    private static let witnessVerifyCooldownSeconds: TimeInterval = 60
    private var initialCacheTask: Task<Void, Never>?
    private var tradesCancellable: AnyCancellable?
    private var reconnectObserver: AnyCancellable?
    @Published private(set) var networkReconnectRevision: Int = 0

    func waitForInitialCache() async {
        await initialCacheTask?.value
    }

    private var confirmedTradeSignalIDs = Set<String>()
    private var signalsByID: [String: OteSignal] = [:]
    private var signalsByDedupeKey: [String: OteSignal] = [:]
    private var activeSignalsBySymbol: [String: [OteSignal]] = [:]
    private var allSignalsBySymbol: [String: [OteSignal]] = [:]

    private static let networkSession: URLSession = AppNetwork.session

    /// Poll visible signals every three seconds, retaining a short retry cadence on errors so VPN recovery is quick.
    func nextSyncDelaySeconds(baseInterval: Int, signalsVisible: Bool = false) -> Int {
        if consecutiveFetchErrors > 0 {
            if signalsVisible {
                return consecutiveFetchErrors <= 8 ? 3 : 5
            }
            return min(baseInterval, consecutiveFetchErrors <= 4 ? 5 : 10)
        }
        if signalsVisible { return 3 }
        if consecutiveNotModifiedCount >= 6 {
            return min(max(baseInterval, 8), 20)
        }
        return baseInterval
    }

    func handleNetworkReconnect() {
        AppNetwork.resetConnections()
        consecutiveFetchErrors = 0
        consecutiveNotModifiedCount = 0
        alertsConsecutiveErrors = 0
        lastAlertsCooldownSeconds = Self.alertsRefreshIntervalSeconds
        networkReconnectRevision &+= 1
        if alertsError != nil || hasLoadedAlerts {
            Task { [weak self] in
                await self?.fetchTelegramAlerts(force: true)
            }
        }
        tradeStore.handleNetworkReconnect()
    }

    private nonisolated struct CachedSignalsPayload: Codable {
        let baseURL: String
        let snapshotVersion: Int?
        let lastUpdatedMs: Double?
        let signals: [OteSignal]
    }

    private nonisolated struct CachedAlertsPayload: Codable {
        let lastUpdatedMs: Double?
        let alerts: [TelegramSignalAlert]
    }

    private nonisolated static var cacheDirectory: URL {
        URL.cachesDirectory.appending(path: "StructuraCache", directoryHint: .isDirectory)
    }

    private nonisolated static var signalsCacheURL: URL {
        cacheDirectory.appending(path: "signals_feed_v1.json")
    }

    private nonisolated static var alertsCacheURL: URL {
        cacheDirectory.appending(path: "telegram_alerts_v1.json")
    }

    init() {
        let normalized = Self.normalizeBaseURL(baseURL)
        let isLegacyDefault = normalized.isEmpty
            || normalized == "http://127.0.0.1:3000"
            || normalized == "http://localhost:3000"
            || normalized.contains("ais-pre-itbnnzfsapuzpkewxlstcd-705178918581.us-east1.run.app")
        if isLegacyDefault {
            baseURL = Self.defaultBaseURL
        } else if normalized != baseURL {
            baseURL = normalized
        }
        confirmedTradeSignalIDs = Set(tradeStore.trades.map(\.signalId))
        tradesCancellable = tradeStore.$trades
            .dropFirst()
            .sink { [weak self] trades in
                guard let self else { return }
                let updatedIDs = Set(trades.map(\.signalId))
                guard updatedIDs != self.confirmedTradeSignalIDs else { return }
                self.confirmedTradeSignalIDs = updatedIDs
                self.rebuildSignalIndex()
                self.recomputeDerivedFilters()
            }
        reconnectObserver = NotificationCenter.default.publisher(for: .marketNetworkDidReconnect)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleNetworkReconnect()
            }
        loadCachedStateAsync()
    }

    @discardableResult
    private func applySignals(_ updated: [OteSignal], verifyWitnesses: Bool = true) -> Bool {
        guard signals != updated else { return false }
        signals = updated
        marketCounts = MarketSignalCounts(signals: updated)
        rebuildSignalIndex()
        recomputeDerivedFilters()
        if verifyWitnesses {
            verifyStrongPairWitnesses()
        }
        return true
    }

    private func applyTelegramAlerts(_ updated: [TelegramSignalAlert]) {
        let sorted = updated.sorted { $0.alertedAtMs > $1.alertedAtMs }
        guard telegramAlerts != sorted else { return }
        telegramAlerts = sorted
        recomputeDerivedFilters()
    }

    private func rebuildSignalIndex() {
        var byID: [String: OteSignal] = Dictionary(minimumCapacity: signals.count)
        var byDedupe: [String: OteSignal] = Dictionary(minimumCapacity: signals.count)
        var bySymbol: [String: [OteSignal]] = [:]
        var allBySymbol: [String: [OteSignal]] = [:]

        for sig in signals {
            byID[sig.id] = sig
            if let key = sig.dedupeKey, !key.isEmpty, byDedupe[key] == nil {
                byDedupe[key] = sig
            }
            let symKey = sig.symbol.uppercased().replacingOccurrences(of: "/", with: "")
            let tickerKey = sig.ticker.uppercased().replacingOccurrences(of: "/", with: "")
            allBySymbol[symKey, default: []].append(sig)
            if tickerKey != symKey {
                allBySymbol[tickerKey, default: []].append(sig)
            }
            if effectiveDecision(for: sig) != "reject" && (sig.returnHunt == true || sig.hasSlowPullbackPower) {
                bySymbol[symKey, default: []].append(sig)
                if tickerKey != symKey {
                    bySymbol[tickerKey, default: []].append(sig)
                }
            }
        }
        signalsByID = byID
        signalsByDedupeKey = byDedupe
        activeSignalsBySymbol = bySymbol
        allSignalsBySymbol = allBySymbol
    }

    private static let pathDisallowedChars = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))

    func updateBaseURL(_ raw: String) {
        let normalized = Self.normalizeBaseURL(raw)
        guard !normalized.isEmpty, normalized != baseURL else { return }
        baseURL = normalized
        lastSnapshotVersion = nil
        lastFeedHash = nil
        hasSyncedLiveFeed = false
        signals = []
        marketCounts = MarketSignalCounts(signals: [])
        rebuildSignalIndex()
        recomputeDerivedFilters()
    }

    func effectiveTrendlineBreak(for signal: OteSignal) -> AnalysisTrendlineBreak? {
        signal.trendlineBreak ?? resolvedTrendlineBySignalID[signal.id]
    }

    func recordTrendlineBreak(_ tl: AnalysisTrendlineBreak?, for signalID: String) {
        if let tl {
            if resolvedTrendlineBySignalID[signalID] != tl {
                resolvedTrendlineBySignalID[signalID] = tl
                recomputeDerivedFilters()
            }
        }
    }

    func recordWitnessPower(for signalID: String, signalDirection: String, witness: AnalysisWitness?) {
        guard applyWitnessPower(for: signalID, signalDirection: signalDirection, witness: witness) else {
            return
        }
        recomputeDerivedFilters()
    }

    @discardableResult
    private func applyWitnessPower(for signalID: String, signalDirection: String, witness: AnalysisWitness?) -> Bool {
        guard let witness,
              let cmp = witness.geometry?.powerComparison,
              let imp = cmp.impulsePower,
              let pb = cmp.pullbackPower else {
            return false
        }
        let metrics = PairedPowerMetrics(impulse: imp, pullback: pb)
        if pairedPowerMetricsBySignalID[signalID] != metrics {
            pairedPowerMetricsBySignalID[signalID] = metrics
        }
        let verified = witness.status == "in_ote" && witness.actualDirection == signalDirection && imp > pb
        if pairedPowerVerifiedBySignalID[signalID] != verified {
            pairedPowerVerifiedBySignalID[signalID] = verified
            return true
        }
        return false
    }

    func isGoldenPairSignal(_ signal: OteSignal) -> Bool {
        guard signal.hasSlowPullbackPower, signal.hasStrongAlignedPair else { return false }
        if let paired = pairedLiveSignal(for: signal),
           paired.direction == signal.direction,
           paired.hasSlowPullbackPower {
            return true
        }
        if let explicit = signal.pairedConfluenceSlowPullback {
            return explicit
        }
        return pairedPowerVerifiedBySignalID[signal.id] == true
    }

    func pairedPowerMetrics(for signal: OteSignal) -> (impulse: Double, pullback: Double)? {
        if let paired = pairedLiveSignal(for: signal),
           paired.direction == signal.direction,
           let imp = paired.impulsePower,
           let pb = paired.pullbackPower {
            return (imp, pb)
        }
        if let imp = signal.confluence?.pairImpulsePower,
           let pb = signal.confluence?.pairPullbackPower {
            return (imp, pb)
        }
        if let cached = pairedPowerMetricsBySignalID[signal.id] {
            return (cached.impulse, cached.pullback)
        }
        return nil
    }

    private func verifyStrongPairWitnesses() {
        let baseURL = cleanedBaseURL
        guard !baseURL.isEmpty else { return }
        let now = Date()
        let activeIDs = Set(signals.lazy.map(\.id))
        witnessVerifyAttemptedAt = witnessVerifyAttemptedAt.filter { key, attemptDate in
            activeIDs.contains(key) && now.timeIntervalSince(attemptDate) < Self.witnessVerifyCooldownSeconds * 3
        }
        let candidates = signals.filter { sig in
            effectiveDecision(for: sig) != "reject" &&
                sig.hasSlowPullbackPower &&
                sig.hasStrongAlignedPair &&
                !(pairedLiveSignal(for: sig)?.direction == sig.direction && pairedLiveSignal(for: sig)?.hasSlowPullbackPower == true) &&
                sig.pairedConfluenceSlowPullback == nil &&
                (witnessVerifyAttemptedAt[sig.id].map { now.timeIntervalSince($0) >= Self.witnessVerifyCooldownSeconds } ?? true)
        }
        guard !candidates.isEmpty else { return }
        strongWitnessVerifyTask?.cancel()
        let limitedCandidates = Array(candidates.prefix(8))
        for sig in limitedCandidates {
            witnessVerifyAttemptedAt[sig.id] = now
        }
        strongWitnessVerifyTask = Task(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(750))
            if Task.isCancelled { return }
            let maxConcurrency = 3
            var needsFilterRecompute = false
            for chunkStart in stride(from: 0, to: limitedCandidates.count, by: maxConcurrency) {
                if Task.isCancelled { break }
                let chunk = Array(limitedCandidates[chunkStart..<min(chunkStart + maxConcurrency, limitedCandidates.count)])
                let results = await withTaskGroup(of: (String, String, AnalysisWitness?).self) { group in
                    for sig in chunk {
                        group.addTask {
                            if Task.isCancelled { return (sig.id, sig.direction, nil) }
                            if let cachedWitness = await SignalAnalysisService.cachedLive(baseURL: baseURL, signalID: sig.id, wide: false)?.witness {
                                return (sig.id, sig.direction, cachedWitness)
                            }
                            if Task.isCancelled { return (sig.id, sig.direction, nil) }
                            let fresh = try? await SignalAnalysisService.loadLive(
                                baseURL: baseURL,
                                signalID: sig.id,
                                symbol: sig.symbol,
                                timeframe: sig.timeframe,
                                wide: false
                            )
                            return (sig.id, sig.direction, fresh?.witness)
                        }
                    }
                    var collected: [(String, String, AnalysisWitness?)] = []
                    for await item in group {
                        collected.append(item)
                    }
                    return collected
                }
                if Task.isCancelled { break }
                for (signalID, direction, witness) in results {
                    if let witness {
                        if applyWitnessPower(for: signalID, signalDirection: direction, witness: witness) {
                            needsFilterRecompute = true
                        }
                    }
                }
            }
            if needsFilterRecompute {
                recomputeDerivedFilters()
            }
        }
    }

    private func scheduleTopSignalPrefetch() {
        let baseURL = cleanedBaseURL
        guard !baseURL.isEmpty else { return }
        let candidates = Array(
            signals.lazy
                .filter { self.effectiveDecision(for: $0) != "reject" }
                .prefix(12)
        )
        guard !candidates.isEmpty else { return }
        prefetchTask?.cancel()
        prefetchTask = Task(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(900))
            if Task.isCancelled { return }
            for chunkStart in stride(from: 0, to: candidates.count, by: 2) {
                if Task.isCancelled { return }
                let chunk = candidates[chunkStart..<min(chunkStart + 2, candidates.count)]
                await withTaskGroup(of: Void.self) { group in
                    for sig in chunk {
                        let crypto = sig.category == "crypto" || sig.category == "crypto_btc"
                            || (sig.category == nil && (sig.symbol.hasSuffix("USDT") || sig.symbol.hasSuffix("BTC")))
                        group.addTask {
                            await CandleFeed.prefetch(
                                baseURL: baseURL,
                                symbol: sig.symbol,
                                interval: sig.timeframe,
                                requiresFreshCrypto: crypto
                            )
                        }
                        group.addTask {
                            await SignalAnalysisService.prefetchLive(
                                baseURL: baseURL,
                                signalID: sig.id,
                                symbol: sig.symbol,
                                timeframe: sig.timeframe
                            )
                        }
                        if sig.id == candidates.first?.id, let pngURL = chartURL(for: sig) {
                            group.addTask {
                                await SignalChartCache.shared.prefetch(url: pngURL)
                            }
                        }
                    }
                }
            }
        }
    }

    private func loadCachedStateAsync() {
        let expectedBaseURL = cleanedBaseURL
        let signalsURL = Self.signalsCacheURL
        let alertsURL = Self.alertsCacheURL
        initialCacheTask = Task(priority: .userInitiated) {
            async let signalsTask: CachedSignalsPayload? = Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: signalsURL),
                      let cached = try? JSONDecoder().decode(CachedSignalsPayload.self, from: data),
                      cached.baseURL == expectedBaseURL, !cached.signals.isEmpty else { return nil }
                return cached
            }.value

            async let alertsTask: CachedAlertsPayload? = Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: alertsURL),
                      let cached = try? JSONDecoder().decode(CachedAlertsPayload.self, from: data),
                      !cached.alerts.isEmpty else { return nil }
                return cached
            }.value

            let loadedSignals = await signalsTask
            if !self.hasSyncedLiveFeed, self.signals.isEmpty, let loadedSignals {
                self.applySignals(loadedSignals.signals, verifyWitnesses: false)
                self.lastSnapshotVersion = loadedSignals.snapshotVersion
                if let ms = loadedSignals.lastUpdatedMs {
                    self.lastUpdated = Date(timeIntervalSince1970: ms / 1000.0)
                }
            }

            let loadedAlerts = await alertsTask
            if !self.hasLoadedAlerts, self.telegramAlerts.isEmpty, let loadedAlerts {
                self.applyTelegramAlerts(loadedAlerts.alerts)
                if let ms = loadedAlerts.lastUpdatedMs {
                    self.alertsLastUpdated = Date(timeIntervalSince1970: ms / 1000.0)
                }
            }
        }
    }

    private func persistSignalsCache(snapshotVersion: Int?, updatedAtMs: Double?) {
        let payload = CachedSignalsPayload(
            baseURL: cleanedBaseURL,
            snapshotVersion: snapshotVersion,
            lastUpdatedMs: updatedAtMs,
            signals: signals
        )
        let url = Self.signalsCacheURL
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(payload) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    private func persistAlertsCache(updatedAtMs: Double?) {
        let payload = CachedAlertsPayload(lastUpdatedMs: updatedAtMs, alerts: telegramAlerts)
        let url = Self.alertsCacheURL
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(payload) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    var cleanedBaseURL: String {
        Self.normalizeBaseURL(baseURL)
    }

    /// Re-run the list filter when venue availability changes (Nobitex key added/removed,
    /// MT5 bridge paired or switched broker).
    func refreshVenueFilter() {
        recomputeDerivedFilters()
    }

    private static func normalizeBaseURL(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let components = URLComponents(string: value),
           components.host?.contains("google.com") == true,
           components.path == "/url",
           let redirected = components.queryItems?.first(where: { $0.name == "q" })?.value,
           !redirected.isEmpty {
            value = redirected
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    func effectiveDecision(for signal: OteSignal) -> String {
        if signal.decision == "confirm" || confirmedTradeSignalIDs.contains(signal.id) {
            return "confirm"
        }
        return signal.decision
    }

    func preferredChartTimeframe(for rawSymbol: String) -> String {
        if ChartSymbolCatalog.isIranStock(rawSymbol) { return "1d" }
        if let active = liveSignal(forSymbol: rawSymbol) {
            return active.timeframe
        }
        return "1d"
    }

    func openChart(symbol: String, timeframe: String, signalID: String? = nil) {
        let safeInterval = ChartSymbolCatalog.isIranStock(symbol) ? "1d" : timeframe
        chartNavigationRequest = ChartNavigationTarget(
            symbol: symbol,
            timeframe: safeInterval,
            signalID: signalID
        )
    }

    private func matchesSearch(_ signal: OteSignal, query: String, normalizedQuery: String) -> Bool {
        guard !query.isEmpty else { return true }
        let fields = [
            signal.symbol,
            signal.ticker,
            signal.faName ?? "",
            signal.timeframe,
            signal.tfLabel,
            signal.confluence?.pairTicker ?? "",
            signal.confluence?.pairSymbol ?? ""
        ]
        return fields.contains {
            $0.localizedCaseInsensitiveContains(query)
            || (!normalizedQuery.isEmpty
                && $0.replacingOccurrences(of: "/", with: "")
                    .replacingOccurrences(of: " ", with: "")
                    .localizedCaseInsensitiveContains(normalizedQuery))
        }
    }

    private func recomputeDerivedFilters() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery = query
            .replacingOccurrences(of: "/", with: "")
            .replacingOccurrences(of: " ", with: "")

        let searchMatchedSignals: [OteSignal] = query.isEmpty
            ? signals
            : signals.filter { matchesSearch($0, query: query, normalizedQuery: normalizedQuery) }

        var pendingCount = 0
        var confirmCount = 0
        var rejectCount = 0
        var allCount = 0
        var otherGroupSignalsCount = 0

        var trendlineCount = 0
        var activeFilteredSignals: [OteSignal] = []
        for sig in searchMatchedSignals {
            let decision = effectiveDecision(for: sig)
            // Keep historical confirmed/rejected items, but enforce impulse > pullback on active/pending signals.
            guard decision != "pending" || sig.returnHunt == true || sig.hasSlowPullbackPower else { continue }
            let inGroup = selectedMarketGroup?.includes(sig.marketGroup) ?? true
            let inVenue: Bool = {
                guard let venue = selectedVenueFilter else { return true }
                let availability = VenueFilterContext.availability(venue, for: sig)
                return availability != .unsupported
            }()
            guard inVenue else { continue }
            let hasTL = effectiveTrendlineBreak(for: sig) != nil
            if inGroup {
                allCount += 1
                switch decision {
                case "pending": pendingCount += 1
                case "confirm": confirmCount += 1
                case "reject": rejectCount += 1
                default: break
                }
            }

            let matchesSelectedFilter: Bool = switch selectedFilter {
            case .all: true
            case .pending: decision == "pending"
            case .confirm: decision == "confirm"
            case .reject: decision == "reject"
            }
            if matchesSelectedFilter && inGroup && hasTL {
                trendlineCount += 1
            }
            if matchesSelectedFilter && (!onlyTrendlineBreaks || hasTL) {
                if inGroup {
                    activeFilteredSignals.append(sig)
                } else if selectedMarketGroup != nil {
                    otherGroupSignalsCount += 1
                }
            }
        }

        let keyedSignals = activeFilteredSignals.enumerated().map { offset, sig in
            let rawTime = sig.detectedAt ?? sig.detectedAtMs ?? sig.arrivedTimestampMs
            let time = rawTime.flatMap { $0.isFinite ? $0 : nil } ?? -.infinity
            let retDist = sig.retracementPct.flatMap { $0.isFinite ? abs($0 - 70.5) : nil } ?? .infinity
            return (
                offset: offset,
                signal: sig,
                isGolden: isGoldenPairSignal(sig),
                isStrongPair: sig.hasStrongAlignedPair,
                time: time,
                isStrongWitness: sig.isStrongWitness,
                score: sig.score ?? 0,
                retDist: retDist,
                dedupeKey: sig.dedupeKey ?? sig.id
            )
        }
        // Prioritize a confirmed return after a sweep, then retain the existing pair ranking.
        let sortedSignals = keyedSignals.sorted { left, right in
            if (left.signal.returnHunt == true) != (right.signal.returnHunt == true) {
                return left.signal.returnHunt == true
            }
            if left.isGolden != right.isGolden { return left.isGolden }
            if left.isStrongPair != right.isStrongPair { return left.isStrongPair }
            if left.time != right.time { return left.time > right.time }
            if left.isStrongWitness != right.isStrongWitness { return left.isStrongWitness }
            if left.score != right.score { return left.score > right.score }
            let distDiff = left.retDist - right.retDist
            if distDiff.isFinite, abs(distDiff) > 1e-6 { return distDiff < 0 }
            if left.retDist != right.retDist { return left.retDist < right.retDist }
            if left.dedupeKey != right.dedupeKey {
                return left.dedupeKey.localizedCompare(right.dedupeKey) == .orderedAscending
            }
            return left.offset < right.offset
        }.map(\.signal)

        cachedFilteredSignals = sortedSignals
        cachedFilterCounts = [
            .pending: pendingCount,
            .confirm: confirmCount,
            .reject: rejectCount,
            .all: allCount
        ]
        cachedTrendlineCount = trendlineCount
        cachedOtherMarketMatchesCount = otherGroupSignalsCount
    }

    var otherMarketMatchesCount: Int {
        cachedOtherMarketMatchesCount
    }

    var filteredSignals: [OteSignal] {
        cachedFilteredSignals
    }

    var filteredTelegramAlerts: [TelegramSignalAlert] {
        cachedFilteredAlerts
    }

    func liveSignal(for alert: TelegramSignalAlert) -> OteSignal? {
        if let direct = signalsByID[alert.snapshot.id] {
            return direct
        }
        if let byStable = signalsByDedupeKey[alert.stableZoneId] {
            return byStable
        }
        if let key = alert.snapshot.dedupeKey, let byKey = signalsByDedupeKey[key] {
            return byKey
        }
        return nil
    }

    func liveSignals(forSymbol rawSymbol: String) -> [OteSignal] {
        let normalized = rawSymbol
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "")
            .uppercased()
        guard !normalized.isEmpty else { return [] }
        return activeSignalsBySymbol[normalized] ?? []
    }

    func liveSignal(forSymbol rawSymbol: String, timeframe: String? = nil, strictTimeframe: Bool = false) -> OteSignal? {
        let matches = liveSignals(forSymbol: rawSymbol)
        if let timeframe {
            if let exact = matches.first(where: { $0.timeframe == timeframe }) {
                return exact
            }
            if strictTimeframe {
                return nil
            }
        }
        return matches.first
    }

    func pairedLiveSignal(for signal: OteSignal) -> OteSignal? {
        guard let pair = signal.pairedMarketSymbol else { return nil }
        return liveSignal(forSymbol: pair, timeframe: signal.timeframe, strictTimeframe: true)
    }

    /// Exact-timeframe lookup across *all* feed signals (pending, confirm, reject, fast-pullback)
    /// so paired badges always tell the user honestly where the paired coin lives.
    func pairedFeedSignal(for signal: OteSignal) -> OteSignal? {
        guard let pair = signal.pairedMarketSymbol else { return nil }
        let normalized = pair
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "/", with: "")
        guard let matches = allSignalsBySymbol[normalized]?.filter({ $0.timeframe == signal.timeframe }),
              !matches.isEmpty else {
            return nil
        }
        return matches.first(where: { effectiveDecision(for: $0) == "pending" && $0.hasSlowPullbackPower })
            ?? matches.first(where: { effectiveDecision(for: $0) == "confirm" })
            ?? matches.first(where: { effectiveDecision(for: $0) != "reject" })
            ?? matches.first
    }

    /// Concise Persian status suffix for a paired coin badge when it is NOT sitting in the
    /// default "در انتظار" list (e.g. already confirmed, rejected, filtered by pullback power,
    /// or only computed dynamically as a live chart witness without a separate signal card).
    func pairedStatusBadge(for signal: OteSignal) -> String? {
        guard let paired = pairedFeedSignal(for: signal) else {
            return "گواه زنده"
        }
        switch effectiveDecision(for: paired) {
        case "confirm":
            return "تأیید شده"
        case "reject":
            return "رد شده"
        default:
            return paired.hasSlowPullbackPower ? nil : "پولبک تند"
        }
    }

    func pairedAnyLiveSignal(for signal: OteSignal) -> OteSignal? {
        guard let pair = signal.pairedMarketSymbol?.uppercased(), !pair.isEmpty else { return nil }
        if let indexed = activeSignalsBySymbol[pair], !indexed.isEmpty {
            if let exact = indexed.first(where: { $0.timeframe == signal.timeframe }) {
                return exact
            }
            return indexed.first
        }
        let candidates = signals.filter {
            effectiveDecision(for: $0) != "reject" && $0.symbol.uppercased() == pair
        }
        if let exact = candidates.first(where: { $0.timeframe == signal.timeframe }) {
            return exact
        }
        return candidates.first
    }

    func pairedLiveSignal(for alert: TelegramSignalAlert) -> OteSignal? {
        pairedLiveSignal(for: alert.snapshot)
    }

    func count(for filter: SignalFilter) -> Int {
        cachedFilterCounts[filter] ?? 0
    }

    private var lastAlertsCooldownSeconds: TimeInterval = 30
    private var alertsConsecutiveErrors = 0

    func fetchTelegramAlerts(force: Bool = false) async {
        guard !isAlertsFetchInFlight else { return }
        if !force, let last = lastAlertsFetchAttempt,
           Date().timeIntervalSince(last) < lastAlertsCooldownSeconds {
            return
        }
        isAlertsFetchInFlight = true
        lastAlertsFetchAttempt = Date()
        if telegramAlerts.isEmpty { isLoadingAlerts = true }
        defer {
            if isLoadingAlerts { isLoadingAlerts = false }
            isAlertsFetchInFlight = false
        }
        do {
            guard let token = try ForwardCredentials.read(for: ForwardServerAddress.cloud) else {
                alertsError = ForwardCredentials.ConnectionError.missingToken.localizedDescription
                // Pause automatic polling until the user saves a token (force=true).
                lastAlertsCooldownSeconds = 3600
                return
            }
            let incoming = try await ForwardServerClient.listAlerts(baseURL: ForwardServerAddress.cloud, token: token)
            if Task.isCancelled { return }
            hasLoadedAlerts = true
            alertsConsecutiveErrors = 0
            lastAlertsCooldownSeconds = Self.alertsRefreshIntervalSeconds
            applyTelegramAlerts(incoming)
            if alertsError != nil { alertsError = nil }
            let now = Date()
            alertsLastUpdated = now
            persistAlertsCache(updatedAtMs: now.timeIntervalSince1970 * 1000.0)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            alertsError = error.localizedDescription
            if case ForwardServerClient.ServerError.alertsUnavailable = error {
                lastAlertsCooldownSeconds = 300
            } else {
                alertsConsecutiveErrors += 1
                lastAlertsCooldownSeconds = min(Self.alertsRefreshIntervalSeconds * pow(2, Double(min(alertsConsecutiveErrors - 1, 4))), 300)
            }
        }
    }

    private func fetchWithRetry(_ request: URLRequest, retries: Int = 2) async throws -> (Data, HTTPURLResponse) {
        var lastError: Error = URLError(.cannotConnectToHost)
        let delaysMs = [500, 1200]
        for attempt in 0...retries {
            if attempt > 0 {
                let delay = delaysMs[min(attempt - 1, delaysMs.count - 1)]
                try? await Task.sleep(for: .milliseconds(delay))
                try Task.checkCancellation()
            }
            do {
                let (data, response) = try await Self.networkSession.data(for: request)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse else {
                    throw URLError(.badServerResponse)
                }
                if (502...504).contains(http.statusCode), attempt < retries {
                    AppNetwork.resetConnections()
                    lastError = URLError(.badServerResponse)
                    continue
                }
                return (data, http)
            } catch let error as CancellationError {
                throw error
            } catch let urlError as URLError where urlError.code == .cancelled {
                throw urlError
            } catch let urlError as URLError where attempt < retries && (
                urlError.code == .networkConnectionLost ||
                urlError.code == .cannotConnectToHost ||
                urlError.code == .cannotFindHost ||
                urlError.code == .dnsLookupFailed ||
                urlError.code == .timedOut
            ) {
                AppNetwork.resetConnections()
                lastError = urlError
                continue
            } catch {
                throw error
            }
        }
        throw lastError
    }

    func fetchSignals(forceScan: Bool = false, manual: Bool = false, bypassInFlight: Bool = false) async {
        // Never restart an active manual refresh when the other refresh control is tapped.
        if (manual || forceScan) && isManualRefreshing { return }
        if isFetchInFlight && !manual && !forceScan && !bypassInFlight {
            // A tab switch cancels the previous poll before its deferred cleanup runs.
            await Task.yield()
            guard !Task.isCancelled, !isFetchInFlight else { return }
        }
        guard !cleanedBaseURL.isEmpty else {
            errorMessage = "آدرس سرور (Base URL) را در تنظیمات وارد کنید."
            return
        }

        fetchGeneration += 1
        let myGeneration = fetchGeneration
        isFetchInFlight = true
        let requestedRevision = signalDecisionRevision
        if signals.isEmpty { isLoading = true }
        if manual || forceScan {
            isManualRefreshing = true
            consecutiveFetchErrors = 0
            consecutiveNotModifiedCount = 0
        }
        defer {
            if fetchGeneration == myGeneration {
                if isLoading { isLoading = false }
                if isManualRefreshing { isManualRefreshing = false }
                isFetchInFlight = false
            }
        }

        let cacheBust = Int64(Date().timeIntervalSince1970 * 1000)
        var feedQuery = "_t=\(cacheBust)"
        if forceScan {
            feedQuery += "&refresh=1"
        } else if hasSyncedLiveFeed, lastFeedHash != nil, let version = lastSnapshotVersion {
            feedQuery += "&sinceVersion=\(version)"
        }

        guard let feedURL = URL(string: "\(cleanedBaseURL)/api/v1/signals/feed?\(feedQuery)") else {
            errorMessage = "آدرس سرور معتبر نیست."
            return
        }

        var feedRequest = URLRequest(url: feedURL)
        feedRequest.timeoutInterval = forceScan ? 90 : 10
        feedRequest.cachePolicy = .reloadIgnoringLocalCacheData
        feedRequest.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        feedRequest.setValue("no-cache", forHTTPHeaderField: "Pragma")

        do {
            let (data, http) = try await fetchWithRetry(feedRequest, retries: 1)
            if Task.isCancelled || fetchGeneration != myGeneration { return }

            if (200...299).contains(http.statusCode) {
                var decoded = try await Task.detached(priority: .userInitiated) {
                    try JSONDecoder().decode(SignalsFeedResponse.self, from: data)
                }.value
                guard !Task.isCancelled, fetchGeneration == myGeneration,
                      requestedRevision == signalDecisionRevision else { return }
                // A restarted server can reuse a version number for different signals.
                if decoded.notModified == true && (decoded.contentHash == nil || decoded.contentHash != lastFeedHash) {
                    lastFeedHash = nil
                    var fullRequest = feedRequest
                    fullRequest.url = URL(string: "\(cleanedBaseURL)/api/v1/signals/feed?_t=\(cacheBust)")
                    guard fullRequest.url != nil else { throw URLError(.badURL) }
                    let (fullData, response) = try await fetchWithRetry(fullRequest, retries: 0)
                    guard (200...299).contains(response.statusCode) else { throw URLError(.badServerResponse) }
                    decoded = try await Task.detached(priority: .userInitiated) {
                        try JSONDecoder().decode(SignalsFeedResponse.self, from: fullData)
                    }.value
                    guard decoded.items != nil, decoded.notModified != true else { throw URLError(.badServerResponse) }
                }
                if Task.isCancelled || fetchGeneration != myGeneration { return }
                guard decoded.ok else {
                    errorMessage = decoded.error ?? "خطا در دریافت لیست سیگنال‌ها"
                    return
                }

                let scanning = decoded.isScanning ?? false
                if isServerScanning != scanning { isServerScanning = scanning }

                guard requestedRevision == signalDecisionRevision else { return }

                let tsMs = decoded.lastScanAtMs ?? decoded.updatedAtMs
                if decoded.notModified == true {
                    consecutiveFetchErrors = 0
                    consecutiveNotModifiedCount += 1
                    if let version = decoded.snapshotVersion { lastSnapshotVersion = version }
                    if errorMessage != nil { errorMessage = nil }
                    if listSyncWarning != nil { listSyncWarning = nil }
                    if let tsMs {
                        let next = Date(timeIntervalSince1970: tsMs / 1000.0)
                        if lastUpdated != next { lastUpdated = next }
                    } else if lastUpdated == nil {
                        lastUpdated = Date()
                    }
                    return
                }

                if let items = decoded.items {
                    consecutiveFetchErrors = 0
                    consecutiveNotModifiedCount = 0
                    let changed = applySignals(items)
                    lastFeedHash = decoded.contentHash
                    lastSnapshotVersion = decoded.snapshotVersion
                    hasSyncedLiveFeed = true
                    if errorMessage != nil { errorMessage = nil }
                    if listSyncWarning != nil { listSyncWarning = nil }
                    if let tsMs {
                        let next = Date(timeIntervalSince1970: tsMs / 1000.0)
                        if lastUpdated != next { lastUpdated = next }
                    } else {
                        lastUpdated = Date()
                    }
                    if changed {
                        persistSignalsCache(snapshotVersion: decoded.snapshotVersion, updatedAtMs: tsMs ?? Date().timeIntervalSince1970 * 1000.0)
                        scheduleTopSignalPrefetch()
                    }
                    return
                }
            } else if http.statusCode != 404 && http.statusCode != 405 {
                if http.statusCode == 403 || http.statusCode >= 500 {
                    AppNetwork.resetConnections()
                }
                consecutiveFetchErrors += 1
                errorMessage = "خطای سرور (کد \(http.statusCode)) — مطمئن شوید آدرس سرور در دسترس است."
                return
            }
        } catch let error as CancellationError {
            _ = error
            return
        } catch let urlError as URLError where urlError.code == .cancelled {
            return
        } catch {
            if Task.isCancelled || fetchGeneration != myGeneration { return }
            AppNetwork.resetConnections()
            consecutiveFetchErrors += 1
            errorMessage = "خطای ارتباط با سرور: \(error.localizedDescription)"
            return
        }

        // Legacy fallback only when /api/v1/signals/feed is unavailable (404/405)
        let urlString = forceScan
            ? "\(cleanedBaseURL)/api/signals?refresh=1&_t=\(cacheBust)"
            : "\(cleanedBaseURL)/api/signals?_t=\(cacheBust)"
        guard let url = URL(string: urlString) else {
            errorMessage = "آدرس سرور معتبر نیست."
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = forceScan ? 90 : 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")

        do {
            let (data, http) = try await fetchWithRetry(request, retries: 1)
            if Task.isCancelled || fetchGeneration != myGeneration { return }
            guard (200...299).contains(http.statusCode) else {
                if http.statusCode == 403 || http.statusCode >= 500 {
                    AppNetwork.resetConnections()
                }
                consecutiveFetchErrors += 1
                errorMessage = "خطای سرور (کد \(http.statusCode)) — مطمئن شوید آدرس سرور در دسترس است."
                return
            }
            let decoded = try await Task.detached(priority: .userInitiated) {
                try JSONDecoder().decode(SignalsResponse.self, from: data)
            }.value
            if Task.isCancelled { return }
            guard decoded.ok else {
                errorMessage = decoded.error ?? "خطا در دریافت لیست سیگنال‌ها"
                return
            }
            let incoming = decoded.signals ?? []
            guard requestedRevision == signalDecisionRevision else { return }
            applySignals(incoming)
            hasSyncedLiveFeed = true
            lastFeedHash = nil
            lastSnapshotVersion = decoded.snapshotVersion
            if errorMessage != nil { errorMessage = nil }
            if listSyncWarning != nil { listSyncWarning = nil }
            let tsMs = decoded.updatedAt
            if let tsMs {
                let next = Date(timeIntervalSince1970: tsMs / 1000.0)
                if lastUpdated != next { lastUpdated = next }
            } else {
                lastUpdated = Date()
            }
            persistSignalsCache(snapshotVersion: decoded.snapshotVersion, updatedAtMs: tsMs ?? Date().timeIntervalSince1970 * 1000.0)
            scheduleTopSignalPrefetch()
        } catch let error as CancellationError {
            _ = error
            return
        } catch let urlError as URLError where urlError.code == .cancelled {
            return
        } catch {
            if Task.isCancelled || fetchGeneration != myGeneration { return }
            AppNetwork.resetConnections()
            consecutiveFetchErrors += 1
            errorMessage = "خطای ارتباط با سرور: \(error.localizedDescription)"
        }
    }

    private func fetchMainPageSync() async -> MainPageSyncResponse? {
        let cacheBust = Int64(Date().timeIntervalSince1970 * 1000)
        guard let url = URL(string: "\(cleanedBaseURL)/api/telegram/config?_t=\(cacheBust)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        guard let (data, response) = try? await AppNetwork.session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(MainPageSyncResponse.self, from: data) else {
            return nil
        }
        return decoded
    }

    func resetDeletedTradeSignal(_ signalID: String) async -> String? {
        guard !isSubmitting,
              !tradeStore.hasTrade(signalID: signalID),
              let encoded = signalID.addingPercentEncoding(withAllowedCharacters: Self.pathDisallowedChars),
              let url = URL(string: "\(cleanedBaseURL)/api/signals/\(encoded)/decision") else {
            return "معامله از فوروارد حذف شد، اما وضعیت سیگنال به انتظار برنگشت؛ از صفحه سیگنال «بازگشت به انتظار» را بزنید."
        }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 15
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(DecisionRequest(decision: "pending", note: nil))
            let (data, response) = try await Self.networkSession.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let result = try? JSONDecoder().decode(DecisionResponse.self, from: data),
                  result.ok, result.decision == "pending" else {
                throw URLError(.badServerResponse)
            }
            signalDecisionRevision += 1
            if let index = signals.firstIndex(where: { $0.id == signalID }) {
                signals[index].decision = "pending"
                signals[index].decidedAt = nil
                signals[index].decisionNote = nil
                rebuildSignalIndex()
                recomputeDerivedFilters()
            }
            return nil
        } catch {
            return "معامله از فوروارد حذف شد، اما وضعیت سیگنال به انتظار برنگشت؛ از صفحه سیگنال «بازگشت به انتظار» را بزنید."
        }
    }

    func hasConfirmation(for signal: OteSignal) -> Bool {
        effectiveDecision(for: signal) == "confirm" ||
            signals.first(where: { $0.id == signal.id }).map { effectiveDecision(for: $0) == "confirm" } == true
    }

    @discardableResult
    func submitDecision(for signal: OteSignal, decision: String, note: String? = nil, plan: TradePlan? = nil, frozenAnalysis: SignalAnalysisResponse? = nil) async -> Bool {
        guard let encodedId = signal.id.addingPercentEncoding(withAllowedCharacters: Self.pathDisallowedChars),
              let url = URL(string: "\(cleanedBaseURL)/api/signals/\(encodedId)/decision") else {
            errorMessage = "ساخت آدرس ارسال تصمیم ناموفق بود."
            return false
        }
        guard !isSubmitting else { return false }
        if decision == "reject", (tradeStore.lastServerSync == nil || effectiveDecision(for: signal) != "pending") { return false }
        if decision == "pending", tradeStore.hasTrade(signalID: signal.id) { return false }
        if decision == "confirm" {
            guard effectiveDecision(for: signal) == "pending" else { return false }
            guard plan != nil else {
                errorMessage = String(localized: "طرح معامله معتبر نیست.")
                return false
            }
            guard !hasConfirmation(for: signal), tradeStore.canRegister(signalID: signal.id) else { return false }
        }

        isSubmitting = true
        defer { isSubmitting = false }

        var tradeRegistered = false
        if decision == "confirm", let plan {
            do {
                try await tradeStore.register(signal: signal, plan: plan, note: note, frozenAnalysis: frozenAnalysis)
                tradeRegistered = true
            } catch {
                errorMessage = String(localized: "ثبت معامله در ژورنال آنلاین تأیید نشد. دوباره تلاش کنید. \(error.localizedDescription)")
                return false
            }
        }

        let feedback = UIImpactFeedbackGenerator(style: decision == "confirm" ? .medium : .light)
        feedback.impactOccurred()

        // Ensure local signal state stays consistent with Supabase if the signal server fails after register.
        func markLocallyConfirmed() {
            signalDecisionRevision += 1
            if let idx = signals.firstIndex(where: { $0.id == signal.id }) {
                signals[idx].decision = "confirm"
                signals[idx].decisionNote = note
                rebuildSignalIndex()
                recomputeDerivedFilters()
            }
        }

        do {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(
                DecisionRequest(decision: decision, note: note?.isEmpty == true ? nil : note)
            )

            let (data, response) = try await Self.networkSession.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                if tradeRegistered { markLocallyConfirmed() }
                errorMessage = decision == "confirm"
                    ? String(localized: "معامله در ژورنال آنلاین ثبت شد، ولی دریافت پاسخ تأیید سیگنال ناموفق بود (کد \(http.statusCode)).")
                    : "ارسال تصمیم ناموفق بود (کد \(http.statusCode))."
                return false
            }
            let decoded = try JSONDecoder().decode(DecisionResponse.self, from: data)
            if !decoded.ok {
                if tradeRegistered { markLocallyConfirmed() }
                errorMessage = decision == "confirm"
                    ? String(localized: "معامله در ژورنال آنلاین ثبت شد، ولی سرور سیگنال تأیید را نپذیرفت.")
                    : decoded.error ?? "خطا در ثبت تصمیم"
                return false
            } else {
                signalDecisionRevision += 1
                if let idx = signals.firstIndex(where: { $0.id == signal.id }) {
                    signals[idx].decision = decision
                    signals[idx].decidedAt = decoded.decidedAt
                    signals[idx].decisionNote = note
                    rebuildSignalIndex()
                    recomputeDerivedFilters()
                }
                errorMessage = nil
                if decision == "confirm" {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    showStatus("سیگنال \(signal.ticker) تأیید شد.")
                }
            }
        } catch {
            if tradeRegistered { markLocallyConfirmed() }
            errorMessage = decision == "confirm"
                ? String(localized: "معامله در ژورنال آنلاین ثبت شد ولی ارتباط با سرور سیگنال قطع شد. \(error.localizedDescription)")
                : "خطا در ارسال تصمیم: \(error.localizedDescription)"
            return false
        }
        return true
    }

    private func showStatus(_ message: String) {
        statusDismissTask?.cancel()
        statusMessage = message
        statusDismissTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            statusMessage = nil
        }
    }

    func chartURL(for signal: OteSignal, cacheBuster: Int64? = nil) -> URL? {
        guard let path = signal.chartImageUrl else { return nil }
        let raw = "\(cleanedBaseURL)\(path)"
        guard var components = URLComponents(string: raw) else {
            return URL(string: raw)
        }
        let token = cacheBuster ?? Int64(signal.sentAt ?? signal.detectedAt ?? 0)
        if token > 0 {
            var items = components.queryItems ?? []
            items.removeAll { $0.name == "_t" }
            items.append(URLQueryItem(name: "_t", value: String(token)))
            components.queryItems = items
        }
        return components.url ?? URL(string: raw)
    }

    func liveChartURL(for signal: OteSignal) -> URL? {
        guard var components = URLComponents(string: cleanedBaseURL) else {
            return URL(string: cleanedBaseURL)
        }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "symbol", value: signal.symbol))
        items.append(URLQueryItem(name: "interval", value: signal.timeframe))
        components.queryItems = items
        return components.url ?? URL(string: cleanedBaseURL)
    }

    private func sendLocalNotification(for sig: OteSignal) {
        let content = UNMutableNotificationContent()
        let dirText = sig.isBuy ? "خرید (BUY ↗)" : "فروش (SELL ↘)"
        content.title = "سیگنال جدید \(sig.ticker) [\(sig.tfLabel)]"
        content.body = "\(sig.label) · \(dirText) · قیمت: \(sig.priceFormatted ?? String(sig.price))"
        content.sound = .default
        let req = UNNotificationRequest(identifier: sig.id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}

// MARK: - Main View

struct CryptoWeekendReminder: View {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        if let tehran = TimeZone(identifier: "Asia/Tehran") {
            calendar.timeZone = tehran
        }
        return calendar
    }()

    static func isWeekend(at date: Date = Date()) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 7 || weekday == 1
    }

    var body: some View {
        let weekday = Self.calendar.component(.weekday, from: Date())
        if weekday == 7 {
            Label("کریپتو · شنبه‌ها ممنوع", systemImage: "exclamationmark.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        } else if weekday == 1 {
            Label("کریپتو · یکشنبه‌ها احتیاط بیشتر", systemImage: "exclamationmark.triangle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }
}

nonisolated struct MarketSignalCounts {
    enum Group: Hashable {
        case bitcoin, altBitcoin, altDollar, forex, indices, iranStocks
        case dollarPairs

        func includes(_ market: Group?) -> Bool {
            if self == .dollarPairs { return market == .bitcoin || market == .altDollar }
            return self == market
        }
    }

    struct DirectionCounts {
        var buys = Set<String>()
        var sells = Set<String>()
    }

    private var values: [Group: DirectionCounts] = [:]

    init(signals: [OteSignal]) {
        for signal in signals {
            guard signal.direction == "bullish" || signal.direction == "bearish",
                  let group = signal.marketGroup else { continue }
            let identity = signal.marketIdentity
            guard !identity.isEmpty else { continue }
            if signal.direction == "bullish" {
                values[group, default: DirectionCounts()].buys.insert(identity)
            } else {
                values[group, default: DirectionCounts()].sells.insert(identity)
            }
        }
    }

    func buy(_ group: Group) -> Int { values[group]?.buys.count ?? 0 }
    func sell(_ group: Group) -> Int { values[group]?.sells.count ?? 0 }
}

private struct MarketSignalSummary: View {
    let counts: MarketSignalCounts
    @Binding var selectedGroup: MarketSignalCounts.Group?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                group("بیت‌کوین", .bitcoin)
                group("آلت/دلار", .altDollar)
                group("آلت/BTC", .altBitcoin)
                group("فارکس", .forex)
                group("شاخص‌ها", .indices)
                group("بورس", .iranStocks)
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
    }

    private func group(_ title: LocalizedStringKey, _ group: MarketSignalCounts.Group) -> some View {
        let isSelected = selectedGroup == group
        let buys = counts.buy(group)
        let sells = counts.sell(group)
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selectedGroup = isSelected ? nil : group
            }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.caption2.weight(isSelected ? .bold : .semibold))
                    .foregroundStyle(isSelected ? Color.accentColor : .primary)
                if buys > 0 {
                    Text("\(buys)▲")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(SignalPalette.green)
                }
                if sells > 0 {
                    Text("\(sells)▼")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(SignalPalette.red)
                }
                if buys == 0 && sells == 0 {
                    Text("0")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                isSelected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.09),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.accentColor.opacity(0.75) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

struct SignalsListView: View {
    private func pairFilter(_ title: LocalizedStringKey, group: MarketSignalCounts.Group?) -> some View {
        let selected = vm.selectedMarketGroup == group
        return Button {
            vm.selectedMarketGroup = group
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(selected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.08), in: Capsule())
                .foregroundStyle(selected ? Color.accentColor : .primary)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ObservedObject var vm: SignalsViewModel
    @ObservedObject var tradeStore: TradeStore
    var isActive: Bool = true
    @State private var selectedSignal: OteSignal?
    @State private var showSignalGuide = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if vm.lastUpdated != nil || !vm.signals.isEmpty {
                    MarketSignalSummary(
                        counts: vm.marketCounts,
                        selectedGroup: $vm.selectedMarketGroup
                    )
                }

                HStack(spacing: 6) {
                    pairFilter("همهٔ بازارها", group: nil)
                    pairFilter("دلاری", group: .dollarPairs)
                    pairFilter("بیت‌کوینی", group: .altBitcoin)
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            vm.onlyTrendlineBreaks.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("خط روند")
                                .font(.caption.weight(vm.onlyTrendlineBreaks ? .bold : .semibold))
                            Text("\(vm.cachedTrendlineCount)")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    (vm.onlyTrendlineBreaks ? Color.white : Color(red: 0.008, green: 0.518, blue: 0.780)).opacity(0.18),
                                    in: Capsule()
                                )
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 36)
                        .background(
                            vm.onlyTrendlineBreaks ? Color(red: 0.008, green: 0.518, blue: 0.780) : Color(red: 0.878, green: 0.949, blue: 0.996),
                            in: Capsule()
                        )
                        .foregroundStyle(vm.onlyTrendlineBreaks ? Color.white : Color(red: 0.008, green: 0.518, blue: 0.780))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal)
                .padding(.vertical, 5)

                // Venue filter: which bar can I trade this signal on? (Nobitex / WM / Vittaverse)
                let venueContext = VenueContext.current(nobitex: NobitexStore.shared, mt5: MT5Store.shared)
                HStack(spacing: 6) {
                    Text("محل معامله:")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { vm.selectedVenueFilter = nil }
                    } label: {
                        Text("همه")
                            .font(.caption2.weight(vm.selectedVenueFilter == nil ? .bold : .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(vm.selectedVenueFilter == nil ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.10), in: Capsule())
                            .foregroundStyle(vm.selectedVenueFilter == nil ? Color.accentColor : .primary)
                    }
                    .buttonStyle(.plain)
                    ForEach(VenueKind.allCases) { venue in
                        let count = {
                            let active = vm.signals.filter {
                                vm.effectiveDecision(for: $0) != "reject"
                                    && ($0.returnHunt == true || $0.hasSlowPullbackPower)
                                    && venueContext.availability(kind: venue, symbol: $0.symbol, category: $0.category) != .unsupported
                            }.count
                            return active
                        }()
                        let selected = vm.selectedVenueFilter == venue
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                vm.selectedVenueFilter = selected ? nil : venue
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: venue.systemImage)
                                    .font(.system(size: 9, weight: .bold))
                                Text("\(venue.shortTitle) \(count)")
                                    .font(.caption2.weight(selected ? .bold : .semibold))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(selected ? venue.tint.opacity(0.18) : Color.secondary.opacity(0.10), in: Capsule())
                            .overlay(Capsule().stroke(selected ? venue.tint.opacity(0.5) : Color.clear, lineWidth: 0.8))
                            .foregroundStyle(selected ? venue.tint : .primary)
                        }
                        .buttonStyle(.plain)
                        .disabled(count == 0 && !selected)
                        .opacity(count == 0 && !selected ? 0.45 : 1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal)
                .padding(.bottom, 5)

                // Filter Segmented Control with live counts
                HStack(spacing: 3) {
                    ForEach(SignalFilter.allCases) { filter in
                        let isSelected = vm.selectedFilter == filter
                        let itemCount = vm.count(for: filter)
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                vm.selectedFilter = filter
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(filter.rawValue)
                                    .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.68)
                                Text("\(itemCount)")
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(
                                        (isSelected ? Color.accentColor : Color.secondary).opacity(0.14),
                                        in: Capsule()
                                    )
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(isSelected ? Color(.systemBackground) : Color.clear)
                                    .shadow(color: isSelected ? .black.opacity(0.08) : .clear, radius: 1.5, y: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(filter.explanationTitle)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(3)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 4)

                // The market scan runs independently of the phone’s feed request.
                HStack(spacing: 6) {
                    Circle()
                        .fill(vm.errorMessage == nil ? SignalPalette.green : SignalPalette.orange)
                        .frame(width: 7, height: 7)
                    Group {
                        if vm.isManualRefreshing || (vm.isLoading && vm.signals.isEmpty) {
                            Text("در حال دریافت فهرست…")
                        } else if vm.errorMessage != nil {
                            Text("خطا در همگام‌سازی")
                        } else if vm.isServerScanning {
                            Text("اسکن بازار در پس‌زمینه")
                        } else {
                            Text("همگام‌سازی خودکار")
                        }
                    }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(vm.selectedFilter.explanationTitle): \(vm.count(for: vm.selectedFilter))")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                    if let updated = vm.lastUpdated {
                        Text("· \(updated.formatted(date: .omitted, time: .standard))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 6)

                if let warning = vm.listSyncWarning {
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                        .padding(.bottom, 6)
                }

                if let status = vm.statusMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(SignalPalette.green)
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(10)
                    .background(SignalPalette.greenBg)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(SignalPalette.greenBorder, lineWidth: 0.8))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal)
                    .padding(.bottom, 6)
                }

                if let err = vm.errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SignalPalette.orange)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(10)
                    .background(SignalPalette.orangeBg)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(SignalPalette.orangeBorder, lineWidth: 0.8))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal)
                    .padding(.bottom, 6)
                }

                if vm.selectedMarketGroup != nil, vm.otherMarketMatchesCount > 0,
                   !vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            vm.selectedMarketGroup = nil
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                                .foregroundStyle(Color.accentColor)
                            Text("«\(vm.otherMarketMatchesCount)» نتیجهٔ دیگر در بازارهای دیگر هم هست")
                                .font(.caption)
                                .foregroundStyle(.primary)
                            Spacer()
                            Text("نمایش همه")
                                .font(.caption.bold())
                                .foregroundStyle(Color.accentColor)
                        }
                        .padding(10)
                        .background(Color.accentColor.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                    .padding(.bottom, 6)
                }

                if vm.isLoading && vm.signals.isEmpty {
                    Spacer()
                    ProgressView("در حال دریافت سیگنال‌های زنده...")
                    Spacer()
                } else if vm.filteredSignals.isEmpty {
                    Spacer()
                    ContentUnavailableView {
                        Label(
                            vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "سیگنالی در این بخش نیست"
                                : "سیگنالی با این نماد پیدا نشد",
                            systemImage: "waveform.path.ecg"
                        )
                    } description: {
                        Text(
                            vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "برای دریافت فهرست تازه، دکمهٔ به‌روزرسانی را بزنید."
                                : "موردی با این جست‌وجو پیدا نشد."
                        )
                    } actions: {
                        if vm.selectedMarketGroup != nil, vm.otherMarketMatchesCount > 0 {
                            Button("نمایش همهٔ بازارها (\(vm.otherMarketMatchesCount) مورد)") {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    vm.selectedMarketGroup = nil
                                }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    Spacer()
                } else {
                    ScrollViewReader { proxy in
                        List(vm.filteredSignals) { sig in
                            let decision = vm.effectiveDecision(for: sig)
                            let canSwipePending = tradeStore.lastServerSync != nil && decision == "pending"
                            let pairedFeed = vm.pairedFeedSignal(for: sig)
                            SignalCardRow(
                                signal: sig,
                                decision: decision,
                                isGoldenStar: vm.isGoldenPairSignal(sig),
                                pairedLiveSignal: vm.pairedLiveSignal(for: sig),
                                pairedStatusTag: vm.pairedStatusBadge(for: sig),
                                resolvedTrendline: vm.effectiveTrendlineBreak(for: sig),
                                onOpenPairedSignal: pairedFeed.map { paired in { selectedSignal = paired } }
                            )
                                .id(sig.id)
                                .contentShape(Rectangle())
                                .onTapGesture { selectedSignal = sig }
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12))
                                .listRowBackground(Color.clear)
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    if canSwipePending {
                                        Button {
                                            selectedSignal = sig
                                        } label: {
                                            Label("تأیید", systemImage: "checkmark.circle.fill")
                                        }
                                        .tint(.green)
                                    }
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    if canSwipePending {
                                        Button(role: .destructive) {
                                            Task { await vm.submitDecision(for: sig, decision: "reject") }
                                        } label: {
                                            Label("رد", systemImage: "xmark.circle.fill")
                                        }
                                        .tint(.red)
                                    }
                                }
                        }
                        .listStyle(.plain)
                        .refreshable {
                            await vm.fetchSignals(forceScan: false, manual: true)
                        }
                        .onChange(of: isActive) { _, active in
                            guard active, let firstID = vm.filteredSignals.first?.id else { return }
                            proxy.scrollTo(firstID, anchor: .top)
                        }
                    }
                }
            }
            .searchable(text: $vm.searchText, prompt: "جست‌وجوی نماد (مثلاً DOGE)")
            .navigationTitle("سیگنال‌های OTE")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showSignalGuide) {
                SignalListGuide()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("راهنمای سیگنال‌ها", systemImage: "questionmark.circle") {
                        showSignalGuide = true
                    }
                    .labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await vm.fetchSignals(forceScan: false, manual: true) }
                    } label: {
                        if vm.isManualRefreshing || (vm.isLoading && vm.signals.isEmpty) {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
            }
            .sheet(item: $selectedSignal) { sig in
                SignalBrowserSheet(initialSignal: sig, signals: vm.filteredSignals, vm: vm)
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showSettings) {
                SettingsSheet(vm: vm)
            }
            .onChange(of: venueAvailabilityToken) { _, _ in
                vm.refreshVenueFilter()
            }
            .onAppear {
                Task { await NobitexStore.shared.refresh() }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    /// Changes whenever any venue's connection/availability state changes.
    private var venueAvailabilityToken: String {
        let nobx = NobitexStore.shared
        let mt5 = MT5Store.shared
        return "\(nobx.authenticated)-\(nobx.markets.count)-\(mt5.paired)-\(mt5.snapshot?.server ?? "")-\(mt5.snapshot?.enabled ?? false)"
    }
}

// MARK: - Root (Tabs: Watchlist + Signals + Live Charts + Forward Test)

struct ContentView: View {
    @StateObject private var vm = SignalsViewModel()
    @AppStorage("forward_cloud_credential_revision") private var journalCredentialRevision = 0
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab = 0
    @State private var wasBackgroundedOrInactive = false
    @State private var lastBackgroundAt: Date?
    @State private var handledReconnectRevision = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            MarketWatchlistTab(vm: vm, isActive: selectedTab == 0)
                .tabItem { Label("Watchlist", systemImage: "list.bullet.rectangle.portrait") }
                .tag(0)

            SignalsListView(vm: vm, tradeStore: vm.tradeStore, isActive: selectedTab == 1)
                .tabItem { Label("سیگنال‌ها", systemImage: "waveform.path.ecg") }
                .tag(1)

            ChartsTabView(vm: vm, isActive: selectedTab == 2)
                .tabItem { Label("چارت", systemImage: "chart.xyaxis.line") }
                .tag(2)

            TradesJournalView(store: vm.tradeStore, chartBaseURL: vm.cleanedBaseURL) { signalID in
                await vm.resetDeletedTradeSignal(signalID)
            }
                .tabItem { Label("فوروارد تست", systemImage: "list.clipboard") }
                .tag(3)
        }
        .environment(\.layoutDirection, .rightToLeft)
        .overlay(alignment: .top) {
            PriceAlertToastBanner(store: PriceAlertStore.shared)
        }
        .onChange(of: vm.chartNavigationRequest) { _, request in
            if request != nil {
                selectedTab = 2
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                wasBackgroundedOrInactive = true
                lastBackgroundAt = Date()
            }
        }
        .task(id: "\(scenePhase == .active)|\(journalCredentialRevision)|\(vm.networkReconnectRevision)") {
            guard scenePhase == .active else { return }
            if selectedTab != 3 {
                // Let the initial frame render and Watchlist socket start before monitoring Forward Journal.
                await Task.yield()
                guard !Task.isCancelled else { return }
            }
            await vm.tradeStore.monitor()
        }
        .task(id: "\(scenePhase == .active)|\(selectedTab)|\(vm.networkReconnectRevision)") {
            guard scenePhase == .active else { return }
            let didReturnFromBackground = wasBackgroundedOrInactive
            if didReturnFromBackground {
                wasBackgroundedOrInactive = false
            }
            let awaySeconds = lastBackgroundAt.map { Date().timeIntervalSince($0) } ?? 0
            let reconnectTriggered = vm.networkReconnectRevision != handledReconnectRevision
            handledReconnectRevision = vm.networkReconnectRevision

            await vm.waitForInitialCache()
            guard !Task.isCancelled else { return }

            if didReturnFromBackground && (vm.errorMessage != nil || vm.tradeStore.serverSyncError != nil || awaySeconds >= 2) {
                vm.tradeStore.handleNetworkReconnect()
                MarketDataService.shared.refreshOnForegroundIfNeeded()
            }

            let isSignalsForeground = (selectedTab == 0 || selectedTab == 1)
            let interval = isSignalsForeground
                ? SignalsViewModel.syncIntervalSeconds
                : SignalsViewModel.backgroundTabSyncIntervalSeconds
            let isStale = vm.lastUpdated.map { Date().timeIntervalSince($0) >= TimeInterval(interval) } ?? true
            let needsImmediateRecovery = reconnectTriggered || vm.errorMessage != nil || vm.signals.isEmpty || (didReturnFromBackground && awaySeconds >= 2)
            if selectedTab == 0 && (isStale || vm.signals.isEmpty) && !reconnectTriggered {
                await Task.yield()
                guard !Task.isCancelled else { return }
            }
            if selectedTab == 1 || isStale || needsImmediateRecovery {
                await vm.fetchSignals(forceScan: false, bypassInFlight: reconnectTriggered || didReturnFromBackground)
            }
            while !Task.isCancelled {
                let nextDelay = vm.nextSyncDelaySeconds(baseInterval: interval, signalsVisible: selectedTab == 1)
                try? await Task.sleep(for: .seconds(nextDelay))
                guard !Task.isCancelled else { break }
                await vm.fetchSignals(forceScan: false)
            }
        }
    }
}

// MARK: - Row Card

struct GoldenStarIcon: View {
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            Circle()
                .fill(SignalPalette.amberBg)
                .frame(width: size + 8, height: size + 8)
                .overlay(Circle().stroke(SignalPalette.amberBorder, lineWidth: 0.7))
            Image(systemName: "star.fill")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [SignalPalette.goldTop, SignalPalette.goldBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .accessibilityLabel("ستاره طلایی گواه دوطرفه")
    }
}

/// Adaptive light/dark palette tuned for WCAG AA/AAA (>= 4.5:1) contrast in the Signals section.
nonisolated enum SignalPalette {
    private static func dynamic(light: (CGFloat, CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat, CGFloat)) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
    }

    // Green: Bullish / Profit / Confirmed / Aligned (#15803D on #DCFCE7 in light)
    static let green = dynamic(light: (0.082, 0.502, 0.239, 1), dark: (0.290, 0.871, 0.502, 1))
    static let greenBg = dynamic(light: (0.863, 0.988, 0.906, 1), dark: (0.133, 0.773, 0.369, 0.18))
    static let greenBorder = dynamic(light: (0.082, 0.502, 0.239, 0.22), dark: (0.290, 0.871, 0.502, 0.30))

    // Teal/Emerald: Pair / Leaders / Iran Stock (#0F766E on #CCFBF1 in light)
    static let teal = dynamic(light: (0.059, 0.463, 0.431, 1), dark: (0.176, 0.831, 0.749, 1))
    static let tealBg = dynamic(light: (0.800, 0.984, 0.945, 1), dark: (0.176, 0.831, 0.749, 0.18))
    static let tealBorder = dynamic(light: (0.059, 0.463, 0.431, 0.22), dark: (0.176, 0.831, 0.749, 0.30))

    // Amber/Gold: Golden Star / Partial / Warning (#92400E on #FEF3C7 in light)
    static let amber = dynamic(light: (0.573, 0.251, 0.055, 1), dark: (0.984, 0.749, 0.141, 1))
    static let amberBg = dynamic(light: (0.996, 0.953, 0.780, 1), dark: (0.984, 0.749, 0.141, 0.18))
    static let amberBorder = dynamic(light: (0.573, 0.251, 0.055, 0.24), dark: (0.984, 0.749, 0.141, 0.30))
    static let goldTop = dynamic(light: (0.851, 0.467, 0.024, 1), dark: (0.992, 0.878, 0.278, 1))
    static let goldBottom = dynamic(light: (0.706, 0.325, 0.035, 1), dark: (0.961, 0.620, 0.043, 1))

    // Orange: Caution / Conflict / Pending (#C2410C on #FFEDD5 in light)
    static let orange = dynamic(light: (0.761, 0.255, 0.047, 1), dark: (0.984, 0.573, 0.235, 1))
    static let orangeBg = dynamic(light: (1.000, 0.929, 0.835, 1), dark: (0.984, 0.573, 0.235, 0.18))
    static let orangeBorder = dynamic(light: (0.761, 0.255, 0.047, 0.22), dark: (0.984, 0.573, 0.235, 0.30))

    // Red/Crimson: Bearish / Loss / Rejected / SL (#B91C1C on #FEE2E2 in light)
    static let red = dynamic(light: (0.725, 0.110, 0.110, 1), dark: (0.973, 0.443, 0.443, 1))
    static let redBg = dynamic(light: (0.996, 0.886, 0.886, 1), dark: (0.973, 0.443, 0.443, 0.18))
    static let redBorder = dynamic(light: (0.725, 0.110, 0.110, 0.20), dark: (0.973, 0.443, 0.443, 0.30))

    // Blue: Waiting / Info / Entry (#1D4ED8 on #DBEAFE in light)
    static let blue = dynamic(light: (0.114, 0.306, 0.847, 1), dark: (0.376, 0.647, 0.980, 1))
    static let blueBg = dynamic(light: (0.859, 0.918, 0.996, 1), dark: (0.376, 0.647, 0.980, 0.18))
    static let blueBorder = dynamic(light: (0.114, 0.306, 0.847, 0.20), dark: (0.376, 0.647, 0.980, 0.30))

    // Purple: Multi-witness promotion (#6D28D9 in light)
    static let purple = dynamic(light: (0.427, 0.157, 0.851, 1), dark: (0.753, 0.518, 0.988, 1))

    // Neutral/Meta/Unavailable (#334155 on #F1F5F9 in light)
    static let neutral = dynamic(light: (0.200, 0.255, 0.333, 1), dark: (0.796, 0.835, 0.882, 1))
    static let neutralBg = dynamic(light: (0.945, 0.961, 0.976, 1), dark: (0.796, 0.835, 0.882, 0.12))
    static let neutralBorder = dynamic(light: (0.200, 0.255, 0.333, 0.16), dark: (0.796, 0.835, 0.882, 0.20))
}

nonisolated struct SignalEvidenceSummary {
    enum State {
        case aligned
        case waiting
        case conflict
        case neutral

        var symbol: String {
            switch self {
            case .aligned: return "✓"
            case .waiting: return "…"
            case .conflict: return "✕"
            case .neutral: return "—"
            }
        }

        var color: Color {
            switch self {
            case .aligned: return SignalPalette.green
            case .waiting: return SignalPalette.blue
            case .conflict: return SignalPalette.orange
            case .neutral: return SignalPalette.neutral
            }
        }

        var background: Color {
            switch self {
            case .aligned: return SignalPalette.greenBg
            case .waiting: return SignalPalette.blueBg
            case .conflict: return SignalPalette.orangeBg
            case .neutral: return SignalPalette.neutralBg
            }
        }

        var border: Color {
            switch self {
            case .aligned: return SignalPalette.greenBorder
            case .waiting: return SignalPalette.blueBorder
            case .conflict: return SignalPalette.orangeBorder
            case .neutral: return SignalPalette.neutralBorder
            }
        }
    }

    struct Item: Identifiable {
        let id: String
        let label: String
        let state: State
        let symbolOverride: String?
        let subBadge: String?

        var displaySymbol: String { symbolOverride ?? state.symbol }
    }

    let items: [Item]
    let alignedCount: Int
    let totalCount: Int
    let leadersText: String?
    let leadersAligned: Bool

    var scoreText: String {
        guard totalCount > 0 else { return "—" }
        let ratio = Double(alignedCount) / Double(totalCount)
        let percent = ratio.formatted(.percent.precision(.fractionLength(0)).rounded(rule: .toNearestOrAwayFromZero))
        return String(localized: "هم‌سویی \(alignedCount)/\(totalCount) · \(percent)")
    }

    private static func shortPairLabel(pairSymbol: String?, pairTicker: String?) -> String {
        let sym = (pairSymbol ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if sym == "USDT.D" { return "USDT.D" }
        if sym == "BTCUSDT" || sym == "BTCUSDC" || sym == "BTCUSD" { return "جفت BTC" }
        if sym.hasSuffix("BTC"), sym.count > 3 { return "جفت BTC" }
        if (sym.hasSuffix("USDT") && sym.count > 4)
            || (sym.hasSuffix("USDC") && sym.count > 4)
            || (sym.hasSuffix("USD") && sym.count > 3) {
            return "جفت USD"
        }
        let ticker = (pairTicker ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return ticker.isEmpty ? (sym.isEmpty ? "جفت" : sym) : ticker
    }

    static func build(for signal: OteSignal, pairedLiveSignal: OteSignal?) -> SignalEvidenceSummary {
        var items: [Item] = []

        // 1. Own origin liquidity sweep / return after hunt (missing hunt is neutral, not an error).
        let isReturnHunt = signal.returnHunt == true
        let hasOwnHunt = isReturnHunt || signal.hasOriginLiquiditySweep == true
        let huntLabel: String = switch (signal.hasOriginLiquiditySweep, isReturnHunt) {
        case (true, true): String(localized: "هانت مبدأ و برگشت")
        case (_, true): String(localized: "هانت برگشت")
        case (true, false): String(localized: "هانت مبدأ")
        case (false, false): String(localized: "بدون هانت")
        case (nil, false): String(localized: "هانت نامشخص")
        }
        items.append(
            Item(
                id: "hunt",
                label: huntLabel,
                state: hasOwnHunt ? .aligned : .neutral,
                symbolOverride: isReturnHunt ? "↺✓" : nil,
                subBadge: nil
            )
        )

        // 2. Opposite pair witness (e.g. ETH/BTC for ETH/USDT, or ETH/USDT for ETH/BTC).
        let pairSymRaw = signal.confluence?.pairSymbol ?? signal.pairedMarketSymbol
        let pairTickerRaw = signal.confluence?.pairTicker ?? signal.pairedMarketTicker
        let pairSymUpper = (pairSymRaw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !pairSymUpper.isEmpty || !(pairTickerRaw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let pairLabel = shortPairLabel(pairSymbol: pairSymRaw, pairTicker: pairTickerRaw)
            let pairState: State = {
                if let paired = pairedLiveSignal {
                    return paired.direction == signal.direction ? .aligned : .conflict
                }
                guard let conf = signal.confluence else { return .neutral }
                if (conf.status == "strong_ote" || conf.status == "aligned_ote")
                    && (conf.relation == "inverse" || conf.pairDirection == nil || conf.pairDirection == signal.direction) {
                    return .aligned
                }
                if conf.status == "conflict" { return .conflict }
                if conf.status == "waiting_ote" { return .waiting }
                return .neutral
            }()
            let pairHuntBadge: String? = (signal.confluence?.pairHunt == true) ? "هانت" : nil
            items.append(
                Item(
                    id: "pair",
                    label: pairLabel,
                    state: pairState,
                    symbolOverride: nil,
                    subBadge: pairHuntBadge
                )
            )
        }

        // 3. Bitcoin (BTCUSDT) OTE alignment in signal direction for altcoins and crypto indices.
        let symUpper = signal.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let isSelfBtc = symUpper == "BTCUSDT" || symUpper == "BTCUSDC" || symUpper == "BTCUSD"
        let pairIsAlreadyBtc = pairSymUpper == "BTCUSDT" || pairSymUpper == "BTCUSDC"
        let group = signal.marketGroup
        let isCryptoOrIndex = group == .altDollar || group == .altBitcoin || group == .indices
        if !isSelfBtc && !pairIsAlreadyBtc && isCryptoOrIndex {
            let btcState: State = {
                guard let witness = signal.confluence?.marketWitnesses?.first(where: {
                    $0.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "BTCUSDT"
                }) else {
                    return .neutral
                }
                if (witness.status == "aligned_ote" || witness.status == "strong_ote")
                    && (witness.direction == nil || witness.direction == signal.direction) {
                    return .aligned
                }
                if witness.status == "conflict" { return .conflict }
                if witness.status == "waiting_ote" { return .waiting }
                return .neutral
            }()
            items.append(
                Item(
                    id: "btc",
                    label: "BTC",
                    state: btcState,
                    symbolOverride: nil,
                    subBadge: nil
                )
            )
        }

        let alignedCount = items.reduce(0) { $0 + ($1.state == .aligned ? 1 : 0) }
        let totalLeaders = signal.confluence?.totalLeaders ?? 0
        let alignedLeaders = signal.confluence?.alignedLeaders ?? 0
        let leadersText = (totalLeaders > 0 && alignedLeaders > 0) ? "شاخص بازار \(alignedLeaders)/\(totalLeaders)" : nil

        return SignalEvidenceSummary(
            items: items,
            alignedCount: alignedCount,
            totalCount: items.count,
            leadersText: leadersText,
            leadersAligned: alignedLeaders > 0
        )
    }
}

private struct OriginHuntLabel: View {
    let signal: OteSignal
    var detailed = false

    private static let huntDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "MMM dd · HH:mm 'UTC'"
        return formatter
    }()

    private func huntPill(_ text: String, icon: String, color: Color, bg: Color, border: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .bold))
            Text(text)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(bg, in: Capsule())
        .overlay(Capsule().stroke(border, lineWidth: 0.6))
    }

    var pairedLiveSignal: OteSignal? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SignalEvidenceStrip(
                summary: SignalEvidenceSummary.build(for: signal, pairedLiveSignal: pairedLiveSignal)
            )
            if detailed, signal.returnHunt == true {
                huntPill(
                    "بازگشت به OTE پس از هانت",
                    icon: "arrow.uturn.down.circle.fill",
                    color: SignalPalette.green,
                    bg: SignalPalette.greenBg,
                    border: SignalPalette.greenBorder
                )
            }
            if detailed, signal.returnHunt == true, signal.originHunt == nil {
                Text(signal.isBuy
                     ? "هانت کف مبدأ در بازگشت به OTE (شدو عبور کرده، بدنه داخل مانده)"
                     : "هانت سقف مبدأ در بازگشت به OTE (شدو عبور کرده، بدنه داخل مانده)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if detailed, let level = signal.originHunt?.level ?? signal.originSweepPrice {
                let price = PriceFormatterHelper.format(level, reference: signal.priceFormatted)
                VStack(alignment: .leading, spacing: 2) {
                    if signal.isBuy {
                        Text("کف هانت‌شده: \(price)")
                    } else {
                        Text("سقف هانت‌شده: \(price)")
                    }
                    if let hunt = signal.originHunt {
                        let sweepStamp = Self.huntDateFormatter.string(from: Date(timeIntervalSince1970: hunt.time))
                        let pivotStamp = Self.huntDateFormatter.string(from: Date(timeIntervalSince1970: hunt.pivotTime))
                        Text("هانت \(hunt.kind) · تعداد \(hunt.count) · کندل هانت \(sweepStamp)")
                        Text("پیوت مبدا: \(pivotStamp)")
                            .foregroundStyle(.tertiary)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct SignalEvidenceStrip: View {
    let summary: SignalEvidenceSummary

    private var scoreColor: Color {
        if summary.alignedCount >= 2 || (summary.totalCount > 0 && summary.alignedCount == summary.totalCount) {
            return SignalPalette.green
        }
        return summary.alignedCount > 0 ? SignalPalette.teal : SignalPalette.neutral
    }

    private var scoreBg: Color {
        if summary.alignedCount >= 2 || (summary.totalCount > 0 && summary.alignedCount == summary.totalCount) {
            return SignalPalette.greenBg
        }
        return summary.alignedCount > 0 ? SignalPalette.tealBg : SignalPalette.neutralBg
    }

    private var scoreBorder: Color {
        if summary.alignedCount >= 2 || (summary.totalCount > 0 && summary.alignedCount == summary.totalCount) {
            return SignalPalette.greenBorder
        }
        return summary.alignedCount > 0 ? SignalPalette.tealBorder : SignalPalette.neutralBorder
    }

    var body: some View {
        HStack(spacing: 4) {
            if summary.totalCount >= 2 {
                Text(summary.scoreText)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(scoreColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(scoreBg, in: Capsule())
                    .overlay(Capsule().stroke(scoreBorder, lineWidth: 0.6))
            }

            HStack(spacing: 4) {
                ForEach(summary.items) { item in
                    HStack(spacing: 2.5) {
                        Text(item.label)
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(item.displaySymbol)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        if let subBadge = item.subBadge {
                            Text("· \(subBadge)")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(SignalPalette.green)
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(item.state.color)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2)
                    .background(item.state.background, in: Capsule())
                    .overlay(Capsule().stroke(item.state.border, lineWidth: 0.6))
                }

                if let leadersText = summary.leadersText {
                    Text(leadersText)
                        .font(.system(size: 9.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(SignalPalette.teal)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2)
                        .background(SignalPalette.tealBg, in: Capsule())
                        .overlay(Capsule().stroke(SignalPalette.tealBorder, lineWidth: 0.6))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

struct SignalCardRow: View {
    let signal: OteSignal
    let decision: String
    var isGoldenStar: Bool = false
    var pairedLiveSignal: OteSignal? = nil
    var pairedStatusTag: String? = nil
    var resolvedTrendline: AnalysisTrendlineBreak? = nil
    var onOpenPairedSignal: (() -> Void)? = nil

    private var strategyTitle: String {
        signal.strategyDisplayTitle
    }

    private var isDualPair: Bool {
        isGoldenStar || signal.hasStrongAlignedPair
    }

    var body: some View {
        let dirColor: Color = signal.isBuy ? SignalPalette.green : SignalPalette.red
        let dirBg: Color = signal.isBuy ? SignalPalette.greenBg : SignalPalette.redBg
        let accentColor: Color? = isGoldenStar
            ? SignalPalette.amber
            : (signal.hasStrongAlignedPair ? SignalPalette.teal : (signal.returnHunt == true ? SignalPalette.green : nil))
        let cardFill: Color = isGoldenStar
            ? SignalPalette.amberBg.opacity(0.42)
            : (signal.hasStrongAlignedPair
                ? SignalPalette.tealBg.opacity(0.26)
                : (signal.returnHunt == true ? SignalPalette.greenBg.opacity(0.24) : Color(.secondarySystemGroupedBackground)))
        let cardBorder: Color = isGoldenStar
            ? SignalPalette.amberBorder
            : (signal.hasStrongAlignedPair
                ? SignalPalette.tealBorder
                : (signal.returnHunt == true ? SignalPalette.greenBorder : Color(.separator).opacity(0.28)))

        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(accentColor ?? dirColor.opacity(0.45))
                .frame(width: 3.5)
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 7) {
                // Row 1: Primary scan line — Ticker, Larger TF badge, Direction on leading; Price + Time on trailing
                HStack(alignment: .center, spacing: 6) {
                    if isGoldenStar {
                        GoldenStarIcon(size: 15)
                    }

                    Text(signal.ticker)
                        .font(signal.isIranStock ? .headline.bold() : .system(size: 17, weight: .bold, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .environment(\.layoutDirection, signal.isIranStock ? .rightToLeft : .leftToRight)

                    Text(signal.tfLabel)
                        .font(.system(size: 13.5, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(SignalPalette.blueBg, in: RoundedRectangle(cornerRadius: 6.5))
                        .overlay(RoundedRectangle(cornerRadius: 6.5).stroke(SignalPalette.blueBorder, lineWidth: 0.7))
                        .foregroundStyle(SignalPalette.blue)
                        .environment(\.layoutDirection, .leftToRight)

                    HStack(spacing: 2.5) {
                        Image(systemName: signal.isBuy ? "arrow.up.right" : "arrow.down.right")
                            .font(.system(size: 9.5, weight: .bold))
                        Text(signal.isBuy ? "لانگ" : "شورت")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(dirBg, in: Capsule())
                    .foregroundStyle(dirColor)

                    Spacer(minLength: 4)

                    if let priceStr = signal.displayPriceText {
                        Text(priceStr)
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .environment(\.layoutDirection, signal.isIranStock ? .rightToLeft : .leftToRight)
                    }
                }

                // Row 2: Prominent Bold Strategy, retracement %, trendline break & arrival age cleanly elevated
                HStack(alignment: .center, spacing: 6) {
                    HStack(spacing: 5) {
                        Text(strategyTitle)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(dirColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(dirBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
                            .lineLimit(1)

                        if let pct = signal.retracementPct {
                            Text("\(Int(pct.rounded()))%")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(.primary)
                                .environment(\.layoutDirection, .leftToRight)
                        }

                        if let tl = resolvedTrendline ?? signal.trendlineBreak {
                            Text("✓ خط روند \(tl.direction == "bearish" ? "↘" : "↗")")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(Color(red: 0.008, green: 0.518, blue: 0.780))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(Color(red: 0.878, green: 0.949, blue: 0.996), in: Capsule())
                                .lineLimit(1)
                        }

                        if isDualPair {
                            let badgeColor: Color = isGoldenStar ? SignalPalette.amber : SignalPalette.teal
                            let badgeBg: Color = isGoldenStar ? SignalPalette.amberBg : SignalPalette.tealBg
                            let badgeBorder: Color = isGoldenStar ? SignalPalette.amberBorder : SignalPalette.tealBorder
                            HStack(spacing: 3) {
                                Image(systemName: isGoldenStar ? "star.fill" : "checkmark.circle.fill")
                                    .font(.system(size: 8.5, weight: .bold))
                                Text(isGoldenStar ? "BTC + USD" : (signal.pairedMarketTicker ?? "BTC + USD"))
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(badgeColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(badgeBg, in: Capsule())
                            .overlay(Capsule().stroke(badgeBorder, lineWidth: 0.7))
                            .environment(\.layoutDirection, .leftToRight)
                        }
                    }

                    Spacer(minLength: 6)

                    if decision != "pending" {
                        DecisionBadge(decision: decision)
                    } else if let ago = signal.relativeArrivalText {
                        HStack(spacing: 3) {
                            Image(systemName: "clock")
                                .font(.system(size: 10, weight: .semibold))
                            Text(ago)
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(.primary.opacity(0.82))
                        .lineLimit(1)
                    }
                }

                Rectangle()
                    .fill(Color(.separator).opacity(0.16))
                    .frame(height: 0.6)

                // Row 3: Evidence strip + optional paired shortcut on same compact footer
                HStack(alignment: .center, spacing: 6) {
                    VenueChipsView(symbol: signal.symbol, category: signal.category, compact: true, maxCount: 2)

                    SignalEvidenceStrip(
                        summary: SignalEvidenceSummary.build(for: signal, pairedLiveSignal: pairedLiveSignal)
                    )

                    if isDualPair, let pairedStatusTag, let onOpenPairedSignal {
                        let pairTicker = signal.pairedMarketTicker ?? "جفت"
                        let noteColor: Color = {
                            switch pairedStatusTag {
                            case "تأیید شده": return SignalPalette.green
                            case "رد شده": return SignalPalette.red
                            case "پولبک تند": return SignalPalette.orange
                            default: return SignalPalette.teal
                            }
                        }()
                        Button(action: onOpenPairedSignal) {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.up.left.circle.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(verbatim: pairTicker)
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            .foregroundStyle(noteColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(noteColor.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 11)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(cardBorder, lineWidth: 0.75)
        )
    }
}

struct DecisionBadge: View {
    let decision: String

    var body: some View {
        let (title, fg, bg, border): (String, Color, Color, Color) = {
            switch decision {
            case "confirm": return ("تأیید شده", SignalPalette.green, SignalPalette.greenBg, SignalPalette.greenBorder)
            case "reject": return ("رد شده", SignalPalette.red, SignalPalette.redBg, SignalPalette.redBorder)
            default: return ("در انتظار", SignalPalette.amber, SignalPalette.amberBg, SignalPalette.amberBorder)
            }
        }()

        Text(title)
            .font(.caption2.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(bg, in: Capsule())
            .overlay(Capsule().stroke(border, lineWidth: 0.7))
            .foregroundStyle(fg)
    }
}

struct TelegramAlertCardRow: View {
    let alert: TelegramSignalAlert
    let liveSignal: OteSignal?
    var pairedLiveSignal: OteSignal? = nil
    let decision: String?
    var isGoldenStar: Bool = false

    private var signal: OteSignal { alert.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    if isGoldenStar {
                        GoldenStarIcon(size: 18)
                    }
                    Text(signal.ticker)
                        .font(signal.isIranStock ? .headline : .system(.headline, design: .monospaced))
                        .environment(\.layoutDirection, signal.isIranStock ? .rightToLeft : .leftToRight)
                    if signal.isIranStock {
                        Text("بورس")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(SignalPalette.tealBg)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(SignalPalette.tealBorder, lineWidth: 0.7))
                            .foregroundStyle(SignalPalette.teal)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    Text(signal.tfLabel)
                        .font(.caption.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }

                Spacer()

                Text(alert.relativeAlertText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if let decision, decision != "pending" {
                    DecisionBadge(decision: decision)
                } else if liveSignal != nil {
                    Text("فعال در OTE")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(SignalPalette.greenBg)
                        .overlay(Capsule().stroke(SignalPalette.greenBorder, lineWidth: 0.7))
                        .foregroundStyle(SignalPalette.green)
                        .clipShape(Capsule())
                } else if let pairedLiveSignal {
                    Text("گواه \(pairedLiveSignal.ticker) فعال")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(SignalPalette.blueBg)
                        .overlay(Capsule().stroke(SignalPalette.blueBorder, lineWidth: 0.7))
                        .foregroundStyle(SignalPalette.blue)
                        .clipShape(Capsule())
                } else {
                    Text("خارج از OTE")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(SignalPalette.neutralBg)
                        .overlay(Capsule().stroke(SignalPalette.neutralBorder, lineWidth: 0.7))
                        .foregroundStyle(SignalPalette.neutral)
                        .clipShape(Capsule())
                }
            }

            HStack(spacing: 8) {
                Label(
                    "\(signal.strategy?.name ?? signal.label) · \(signal.isBuy ? "خرید" : "فروش")",
                    systemImage: signal.isBuy ? "arrow.up.right" : "arrow.down.right"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(signal.isBuy ? SignalPalette.green : SignalPalette.red)

                Spacer()

                if let priceStr = signal.displayPriceText {
                    Text(priceStr)
                        .font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .environment(\.layoutDirection, signal.isIranStock ? .rightToLeft : .leftToRight)
                }
            }

            Label("اعلان تلگرام: \(alert.alertDateText)", systemImage: "paperplane")
                .font(.caption2)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                if let tl = signal.trendlineBreak {
                    Text("✓ خط روند \(tl.direction == "bearish" ? "↘" : "↗")")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(red: 0.878, green: 0.949, blue: 0.996), in: Capsule())
                        .foregroundStyle(Color(red: 0.008, green: 0.518, blue: 0.780))
                }
                if let grade = signal.grade {
                    Text("رتبه \(grade)")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(SignalPalette.blueBg)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(SignalPalette.blueBorder, lineWidth: 0.7))
                        .foregroundStyle(SignalPalette.blue)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }

                Spacer()

                if let pct = signal.retracementPct {
                    Text("\(Int(pct.rounded()))%")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            SignalEvidenceStrip(
                summary: SignalEvidenceSummary.build(for: signal, pairedLiveSignal: pairedLiveSignal)
            )

            if alert.isMultiWitness {
                Label(
                    alert.isPromoted ? "ارتقا به گواه چندگانه: بیت‌کوین هم‌جهت در OTE" : "گواه چندگانه: بیت‌کوین هم‌جهت در OTE",
                    systemImage: "checkmark.seal.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(SignalPalette.purple)
            }
        }
        .padding(.vertical, 6)
    }
}

struct ExpiredAlertDetailSheet: View {
    let alert: TelegramSignalAlert
    @ObservedObject var vm: SignalsViewModel
    let onOpenLiveSignal: (OteSignal) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var showPairChart = false

    private var signal: OteSignal { alert.snapshot }
    private var pairSymbol: String? { signal.pairedMarketSymbol }
    private var pairTicker: String? { signal.pairedMarketTicker }
    private var liveMatch: OteSignal? { vm.liveSignal(for: alert) }
    private var pairedLiveMatch: OteSignal? { vm.pairedLiveSignal(for: alert) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    // Header
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(signal.ticker)
                                    .font(signal.isIranStock ? .title3.bold() : .system(.title3, design: .monospaced).bold())
                                    .environment(\.layoutDirection, signal.isIranStock ? .rightToLeft : .leftToRight)
                                if signal.isIranStock {
                                    Text("بورس ایران")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(SignalPalette.tealBg)
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(SignalPalette.tealBorder, lineWidth: 0.7))
                                        .foregroundStyle(SignalPalette.teal)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                Text(signal.tfLabel)
                                    .font(.caption.bold())
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(SignalPalette.neutralBg)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(SignalPalette.neutralBorder, lineWidth: 0.7))
                                    .foregroundStyle(SignalPalette.neutral)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                            let subtitleParts = [
                                signal.faName,
                                "تلگرام: \(alert.alertDateText)",
                                alert.relativeAlertText
                            ].compactMap { $0 }.filter { !$0.isEmpty }
                            Text(subtitleParts.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        Spacer()
                        if liveMatch != nil {
                            Text("فعال در OTE")
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(SignalPalette.greenBg)
                                .overlay(Capsule().stroke(SignalPalette.greenBorder, lineWidth: 0.7))
                                .foregroundStyle(SignalPalette.green)
                                .clipShape(Capsule())
                        } else if let pairedLive = pairedLiveMatch {
                            Text("گواه \(pairedLive.ticker) فعال")
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(SignalPalette.blueBg)
                                .overlay(Capsule().stroke(SignalPalette.blueBorder, lineWidth: 0.7))
                                .foregroundStyle(SignalPalette.blue)
                                .clipShape(Capsule())
                        } else {
                            Text("خارج از OTE")
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(SignalPalette.neutralBg)
                                .overlay(Capsule().stroke(SignalPalette.neutralBorder, lineWidth: 0.7))
                                .foregroundStyle(SignalPalette.neutral)
                                .clipShape(Capsule())
                        }
                    }

                    // Status notice or live jump button
                    if let live = liveMatch {
                        Button {
                            onOpenLiveSignal(live)
                        } label: {
                            Label("این سیگنال اکنون در OTE فعال است — باز کردن صفحه بررسی و تأیید", systemImage: "arrow.up.right.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                    } else {
                        if let pairedLive = pairedLiveMatch {
                            Button {
                                onOpenLiveSignal(pairedLive)
                            } label: {
                                Label("باز کردن سیگنال فعال \(pairedLive.ticker) (\(pairedLive.tfLabel))", systemImage: "arrow.up.right.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.blue)
                        }
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(SignalPalette.orange)
                            Text("این سیگنال در تلگرام اعلان شده ولی قیمت در آخرین اسکن از ناحیهٔ OTE خارج شده است. مشخصات لحظهٔ اعلان و چارت زندهٔ فعلی در زیر نمایش داده می‌شود.")
                                .font(.caption)
                                .foregroundStyle(SignalPalette.neutral)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(SignalPalette.orangeBg)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(SignalPalette.orangeBorder, lineWidth: 0.8))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    // Pair chart switcher + live interactive chart
                    if let pairTicker, pairSymbol != nil {
                        Picker("نماد چارت", selection: $showPairChart) {
                            Text(signal.ticker).tag(false)
                            Text("جفت \(pairTicker)").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }

                    let chartSymbol = (showPairChart ? pairSymbol : nil) ?? signal.symbol
                    let activeChartSignal = showPairChart ? pairedLiveMatch : liveMatch ?? signal
                    LiveChartPanel(
                        baseURL: vm.cleanedBaseURL,
                        symbol: chartSymbol,
                        interval: signal.timeframe,
                        overlay: showPairChart ? pairedLiveMatch?.chartOverlay : signal.chartOverlay,
                        fixedHeight: 330,
                        signal: activeChartSignal
                    )
                    .id("\(chartSymbol)|\(signal.timeframe)")

                    Button {
                        vm.openChart(
                            symbol: chartSymbol,
                            timeframe: signal.timeframe,
                            signalID: showPairChart ? pairedLiveMatch?.id : liveMatch?.id
                        )
                        dismiss()
                    } label: {
                        Label("باز کردن \(ChartSymbolCatalog.displayTicker(for: chartSymbol)) در تب چارت", systemImage: "chart.xyaxis.line")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    // Snapshot details at alert time
                    VStack(alignment: .leading, spacing: 10) {
                        Text("مشخصات لحظهٔ اعلان")
                            .font(.subheadline.bold())

                        infoRow("استراتژی", signal.strategyDisplayTitle)
                        infoRow("جهت", signal.isBuy ? "خرید (صعودی)" : "فروش (نزولی)", valueColor: signal.isBuy ? SignalPalette.green : SignalPalette.red)
                        if let priceStr = signal.priceFormatted {
                            infoRow("قیمت در لحظهٔ اعلان", priceStr, monospaced: true)
                        }
                        if let f618 = signal.fib618, let f786 = signal.fib786 {
                            let lowText = PriceFormatterHelper.format(min(f618, f786), reference: signal.priceFormatted)
                            let highText = PriceFormatterHelper.format(max(f618, f786), reference: signal.priceFormatted)
                            infoRow("ناحیه OTE", "\(lowText) – \(highText)", monospaced: true)
                        }
                        if let pct = signal.retracementPct {
                            infoRow("درصد اصلاح (Retracement)", "\(Int(pct.rounded()))%")
                        }
                        if let grade = signal.grade {
                            infoRow("رتبه", grade)
                        }
                        if let imp = signal.impulsePower, let pb = signal.pullbackPower {
                            infoRow("قدرت موج", String(format: "%.1f > %.1f", imp, pb))
                        }
                        if let pairTicker {
                            infoRow("جفت گواه", pairTicker, monospaced: true)
                        }
                        if alert.isPromoted {
                            infoRow("اعلان اولیه", alert.initialDateText)
                            infoRow("ارتقا به گواه چندگانه", alert.alertDateText, valueColor: .purple)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    if let confluence = signal.confluence {
                        WitnessCompactBar(confluence: confluence)
                    }
                }
                .padding()
            }
            .navigationTitle("جزئیات اعلان تلگرام")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("بستن") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    @ViewBuilder
    private func infoRow(_ title: String, _ value: String, valueColor: Color = .primary, monospaced: Bool = false) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if monospaced {
                Text(value)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(valueColor)
                    .environment(\.layoutDirection, .leftToRight)
            } else {
                Text(value)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(valueColor)
            }
        }
    }
}

// MARK: - Signal Detail Sheet

struct SignalBrowserSheet: View {
    @ObservedObject var vm: SignalsViewModel
    @State private var initialSignals: [OteSignal]
    @State private var selectedIndex: Int

    init(initialSignal: OteSignal, signals: [OteSignal], vm: SignalsViewModel) {
        self.vm = vm
        let available = signals.contains(where: { $0.id == initialSignal.id }) ? signals : [initialSignal]
        _initialSignals = State(initialValue: available)
        _selectedIndex = State(initialValue: available.firstIndex(where: { $0.id == initialSignal.id }) ?? 0)
    }

    private func isLiveSignal(_ sig: OteSignal) -> Bool {
        !vm.hasSyncedLiveFeed || vm.signals.contains(where: { $0.id == sig.id })
    }

    private var previousLiveIndex: Int? {
        (0..<selectedIndex).reversed().first { isLiveSignal(initialSignals[$0]) }
    }

    private var nextLiveIndex: Int? {
        ((selectedIndex + 1)..<initialSignals.count).first { isLiveSignal(initialSignals[$0]) }
    }

    private func switchToSignal(_ target: OteSignal) {
        if let idx = initialSignals.firstIndex(where: { $0.id == target.id }) {
            selectedIndex = idx
        } else {
            initialSignals.append(target)
            selectedIndex = initialSignals.count - 1
        }
    }

    var body: some View {
        let original = initialSignals[selectedIndex]
        let signal = vm.signals.first(where: { $0.id == original.id }) ?? original
        SignalDetailSheet(
            signal: signal,
            vm: vm,
            tradeStore: vm.tradeStore,
            hasPrevious: previousLiveIndex != nil,
            hasNext: nextLiveIndex != nil,
            previous: { if let idx = previousLiveIndex { selectedIndex = idx } },
            next: { if let idx = nextLiveIndex { selectedIndex = idx } },
            onSelectSignal: switchToSignal
        )
        .id(signal.id)
        .task(id: selectedIndex) {
            guard let nextIndex = nextLiveIndex else { return }
            let nextSignal = initialSignals[nextIndex]
            let base = vm.cleanedBaseURL
            guard !base.isEmpty else { return }
            _ = try? await SignalAnalysisService.loadLive(
                baseURL: base,
                signalID: nextSignal.id,
                symbol: nextSignal.symbol,
                timeframe: nextSignal.timeframe,
                wide: false
            )
            if let pngURL = vm.chartURL(for: nextSignal) {
                await SignalChartCache.shared.prefetch(url: pngURL)
            }
        }
    }
}

@MainActor
final class SignalChartCache {
    static let shared = SignalChartCache()
    private final class Entry {
        let image: UIImage
        let storedAt: Date
        init(image: UIImage) {
            self.image = image
            self.storedAt = Date()
        }
    }
    private let entries = NSCache<NSURL, Entry>()
    private var inFlight: [String: Task<UIImage, Error>] = [:]
    private var writesSincePrune = 0
    private static let session: URLSession = AppNetwork.session

    private init() {
        entries.countLimit = 20
        entries.totalCostLimit = 24 * 1024 * 1024
    }

    private struct ServerError: Decodable {
        let insufficientHistory: Bool?
        let errorFa: String?
    }

    enum ImageError: LocalizedError {
        case insufficientHistory, wideUnavailable, signalExpired
        var errorDescription: String? {
            switch self {
            case .insufficientHistory: "تاریخچه کافی برای نمایش کامل این سیگنال در سرور موجود نیست."
            case .wideUnavailable: "نمای بازتر هنوز روی سرور عمومی فعال نیست."
            case .signalExpired: "این سیگنال هم‌اکنون از لیست فعال OTE سرور خارج شده و تصویر سرور برای آن در دسترس نیست."
            }
        }
    }

    nonisolated private static var diskDirectory: URL {
        URL.cachesDirectory
            .appending(path: "StructuraCache", directoryHint: .isDirectory)
            .appending(path: "ServerChartPNG", directoryHint: .isDirectory)
    }

    func clearCache() {
        entries.removeAllObjects()
        let dir = Self.diskDirectory
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    nonisolated static func totalAppCacheBytes() -> Int64 {
        let fm = FileManager.default
        let dirs = [
            diskDirectory,
            URL.cachesDirectory.appending(path: "CandleCache", directoryHint: .isDirectory),
            URL.cachesDirectory.appending(path: "StructuraMarket", directoryHint: .isDirectory)
        ]
        var total: Int64 = 0
        for dir in dirs {
            guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey], options: .skipsHiddenFiles) else { continue }
            for case let fileURL as URL in enumerator {
                if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                    total += Int64(size)
                }
            }
        }
        return total
    }

    private static func normalizedKeyURL(for url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        if var items = components.queryItems {
            items.removeAll { $0.name == "_t" }
            components.queryItems = items.isEmpty ? nil : items
        }
        return components.url ?? url
    }

    /// SHA-256 hex guarantees fixed 68-byte filenames (never hits APFS 255-byte limit).
    nonisolated private static func diskFileURL(for normalizedURL: URL) -> URL {
        let digest = SHA256.hash(data: Data(normalizedURL.absoluteString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appending(path: "\(hex).png")
    }

    private func persistToDisk(_ data: Data, normalizedURL: URL) {
        let dir = Self.diskDirectory
        let fileURL = Self.diskFileURL(for: normalizedURL)
        writesSincePrune += 1
        let shouldPrune = writesSincePrune >= 8
        if shouldPrune { writesSincePrune = 0 }
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
            if shouldPrune,
               let files = try? fm.contentsOfDirectory(
                   at: dir,
                   includingPropertiesForKeys: [.contentModificationDateKey],
                   options: .skipsHiddenFiles
               ), files.count > 30 {
                let sorted = files.sorted { lhs, rhs in
                    let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return lDate < rDate
                }
                for obsolete in sorted.prefix(files.count - 30) {
                    try? fm.removeItem(at: obsolete)
                }
            }
        }
    }

    nonisolated private static func loadDiskFallback(keyURL: URL) async -> (image: UIImage, cost: Int)? {
        await Task.detached(priority: .userInitiated) {
            let diskURL = Self.diskFileURL(for: keyURL)
            guard let data = try? Data(contentsOf: diskURL),
                  let rawImage = UIImage(data: data) else {
                return nil
            }
            let image = rawImage.preparingForDisplay() ?? rawImage
            let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? data.count
            return (image, cost)
        }.value
    }

    private func fallbackCachedImage(for url: URL) async -> UIImage? {
        let keyURL = Self.normalizedKeyURL(for: url)
        if let entry = entries.object(forKey: keyURL as NSURL) {
            return entry.image
        }
        guard let loaded = await Self.loadDiskFallback(keyURL: keyURL) else {
            return nil
        }
        entries.setObject(Entry(image: loaded.image), forKey: keyURL as NSURL, cost: loaded.cost)
        return loaded.image
    }

    func cachedImage(for url: URL) -> UIImage? {
        let keyURL = Self.normalizedKeyURL(for: url)
        if let entry = entries.object(forKey: keyURL as NSURL) {
            return entry.image
        }
        let diskURL = Self.diskFileURL(for: keyURL)
        guard let data = try? Data(contentsOf: diskURL),
              let image = UIImage(data: data) else {
            return nil
        }
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? data.count
        entries.setObject(Entry(image: image), forKey: keyURL as NSURL, cost: cost)
        return image
    }

    func prefetch(url: URL) async {
        let keyURL = Self.normalizedKeyURL(for: url)
        if let entry = entries.object(forKey: keyURL as NSURL),
           Date().timeIntervalSince(entry.storedAt) < 20 {
            return
        }
        _ = try? await image(for: url, requireWide: false)
    }

    func image(for url: URL, requireWide: Bool = false) async throws -> UIImage {
        let keyURL = Self.normalizedKeyURL(for: url)
        if let entry = entries.object(forKey: keyURL as NSURL),
           Date().timeIntervalSince(entry.storedAt) >= 0,
           Date().timeIntervalSince(entry.storedAt) < 45 {
            return entry.image
        }
        let flightKey = "\(keyURL.absoluteString)|\(requireWide)"
        if let existing = inFlight[flightKey] {
            return try await existing.value
        }
        let task = Task<UIImage, Error> { [self] in
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 25

            var data: Data?
            var response: URLResponse?
            for attempt in 0..<2 {
                if attempt > 0 {
                    try? await Task.sleep(for: .milliseconds(500))
                    try Task.checkCancellation()
                }
                do {
                    let result = try await Self.session.data(for: request)
                    if let http = result.1 as? HTTPURLResponse, (502...504).contains(http.statusCode), attempt == 0 {
                        continue
                    }
                    data = result.0
                    response = result.1
                    break
                } catch let urlError as URLError where attempt == 0 && (
                    urlError.code == .networkConnectionLost ||
                    urlError.code == .cannotConnectToHost
                ) {
                    continue
                } catch {
                    if !requireWide, let fallback = await self.fallbackCachedImage(for: url) {
                        return fallback
                    }
                    throw error
                }
            }
            guard let data, !Task.isCancelled, let http = response as? HTTPURLResponse else {
                if !requireWide, let fallback = await self.fallbackCachedImage(for: url) {
                    return fallback
                }
                throw URLError(.badServerResponse)
            }
            if http.statusCode == 404 {
                if !requireWide, let fallback = await self.fallbackCachedImage(for: url) {
                    return fallback
                }
                throw ImageError.signalExpired
            }
            if http.statusCode == 422,
               let detail = try? JSONDecoder().decode(ServerError.self, from: data),
               detail.insufficientHistory == true { throw ImageError.insufficientHistory }
            guard (200...299).contains(http.statusCode) else {
                if !requireWide, let fallback = await self.fallbackCachedImage(for: url) {
                    return fallback
                }
                throw URLError(.badServerResponse)
            }
            if requireWide && http.value(forHTTPHeaderField: "X-Chart-Zoom")?.lowercased() != "out" {
                throw ImageError.wideUnavailable
            }
            // Decode and decompress PNG bytes off the main actor.
            let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
                guard let img = UIImage(data: data) else { return nil }
                return img.preparingForDisplay() ?? img
            }.value
            guard let image = decoded else { throw URLError(.cannotDecodeContentData) }
            let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? data.count
            self.entries.setObject(Entry(image: image), forKey: keyURL as NSURL, cost: cost)
            if !requireWide {
                self.persistToDisk(data, normalizedURL: keyURL)
            }
            return image
        }
        inFlight[flightKey] = task
        defer { inFlight.removeValue(forKey: flightKey) }
        return try await task.value
    }
}

private struct SignalHeroPrimaryRow: View {
    let signal: OteSignal
    let decision: String

    private var accent: Color { signal.isBuy ? SignalPalette.green : SignalPalette.red }
    private var accentBg: Color { signal.isBuy ? SignalPalette.greenBg : SignalPalette.redBg }
    private var accentBorder: Color { signal.isBuy ? SignalPalette.greenBorder : SignalPalette.redBorder }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(signal.ticker)
                .font(signal.isIranStock ? .title2.bold() : .system(.title2, design: .monospaced).bold())
                .environment(\.layoutDirection, signal.isIranStock ? .rightToLeft : .leftToRight)

            Text(signal.tfLabel)
                .font(.system(size: 16, weight: .heavy, design: .monospaced))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(SignalPalette.blueBg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(SignalPalette.blueBorder, lineWidth: 0.8))
                .foregroundStyle(SignalPalette.blue)
                .environment(\.layoutDirection, .leftToRight)

            Label(
                signal.isBuy ? "لانگ" : "شورت",
                systemImage: signal.isBuy ? "arrow.up.right" : "arrow.down.right"
            )
            .font(.caption.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(accentBg, in: Capsule())
            .overlay(Capsule().stroke(accentBorder, lineWidth: 0.7))
            .foregroundStyle(accent)

            Spacer(minLength: 4)

            DecisionBadge(decision: decision)
        }
        .overlay(alignment: .bottomLeading) {
            VenueChipsView(symbol: signal.symbol, category: signal.category, compact: true, maxCount: 3)
                .offset(y: 22)
        }
        .padding(.bottom, 22)
    }
}

private struct SignalHeroStrategyRow: View {
    let signal: OteSignal

    private var accent: Color { signal.isBuy ? SignalPalette.green : SignalPalette.red }
    private var accentBg: Color { signal.isBuy ? SignalPalette.greenBg : SignalPalette.redBg }

    var body: some View {
        HStack(spacing: 8) {
            Text(signal.strategyDisplayTitle)
                .font(.subheadline.bold())
                .foregroundStyle(accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(accentBg, in: RoundedRectangle(cornerRadius: 6.5))

            if let timeLabel = signal.relativeArrivalText ?? signal.arrivalDateText, !timeLabel.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "clock")
                        .font(.caption.bold())
                    Text(timeLabel)
                        .font(.subheadline.bold())
                }
                .foregroundStyle(.primary.opacity(0.85))
            }

            if let fa = signal.faName, !fa.isEmpty {
                Text("· \(fa)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
    }
}

private struct SignalDetailHeroHeaderCard: View {
    let signal: OteSignal
    let decision: String
    let pairedLiveSignal: OteSignal?

    @State private var expanded = false
    private var accent: Color { signal.isBuy ? SignalPalette.green : SignalPalette.red }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            SignalHeroPrimaryRow(signal: signal, decision: decision)
            SignalHeroStrategyRow(signal: signal)
            Button {
                expanded.toggle()
            } label: {
                HStack {
                    OriginHuntLabel(signal: signal, detailed: expanded, pairedLiveSignal: pairedLiveSignal)
                    Spacer(minLength: 2)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("نمایش یا جمع کردن جزئیات هانت")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .onChange(of: signal.id) { expanded = false }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [accent.opacity(0.09), Color.secondary.opacity(0.05)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 13)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13)
                .stroke(accent.opacity(0.20), lineWidth: 1)
        )
    }
}

private struct SignalTrendlineBanner: View {
    let trendline: AnalysisTrendlineBreak

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.caption.bold())
                .foregroundStyle(Color(red: 0.008, green: 0.518, blue: 0.780))
            Text(trendline.badgeTextFa ?? "گواه شکست خط روند اصلاحی (\(trendline.touches ?? 2) برخورد)")
                .font(.caption.bold())
                .foregroundStyle(Color(red: 0.012, green: 0.412, blue: 0.631))
            Spacer(minLength: 0)
            Text(trendline.label ?? (trendline.direction == "bearish" ? "TL ↘" : "TL ↗"))
                .font(.caption2.bold().monospaced())
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color(red: 0.008, green: 0.518, blue: 0.780), in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(red: 0.878, green: 0.949, blue: 0.996), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color(red: 0.008, green: 0.518, blue: 0.780).opacity(0.35), lineWidth: 0.8)
        )
    }
}

private struct SignalDetailActionButtonsRow: View {
    let signal: OteSignal
    let pairedSymbol: String?
    @Binding var showChartComparison: Bool
    @Binding var showFullscreenChart: Bool
    let pairedLive: OteSignal?
    let pairedDecision: String?
    let onOpenChartTab: () -> Void
    let onSelectSignal: ((OteSignal) -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let pair = pairedSymbol {
                    let pairTicker = ChartSymbolCatalog.displayTicker(for: pair)
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showChartComparison.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: showChartComparison ? "xmark.rectangle" : "rectangle.split.1x2")
                            if showChartComparison {
                                Text("بستن مقایسه")
                            } else {
                                Text("مقایسه با")
                                Text(verbatim: pairTicker)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                        }
                        .font(.caption.bold())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            showChartComparison ? SignalPalette.redBg : SignalPalette.blueBg,
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(showChartComparison ? SignalPalette.redBorder : SignalPalette.blueBorder, lineWidth: 0.7)
                        )
                        .foregroundStyle(showChartComparison ? SignalPalette.red : SignalPalette.blue)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showFullscreenChart = true
                } label: {
                    Label("تصویر سرور", systemImage: "photo")
                        .font(.caption.bold())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)

                Button(action: onOpenChartTab) {
                    Label("تب چارت", systemImage: "chart.xyaxis.line")
                        .font(.caption.bold())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)

                if let pairedLive, let onSelectSignal {
                    let isConfirmedPair = pairedDecision == "confirm"
                    Button {
                        onSelectSignal(pairedLive)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isConfirmedPair ? "checkmark.circle.fill" : "arrow.left.arrow.right.circle.fill")
                            Text(isConfirmedPair ? "تأیید شده" : "سیگنال")
                            Text(verbatim: pairedLive.ticker)
                                .environment(\.layoutDirection, .leftToRight)
                            Text(pairedLive.tfLabel)
                                .font(.caption2.bold().monospaced())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(SignalPalette.green.opacity(0.18), in: Capsule())
                        }
                        .font(.caption.bold())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(SignalPalette.greenBg, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(SignalPalette.greenBorder, lineWidth: 0.7))
                        .foregroundStyle(SignalPalette.green)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct SignalDetailSheet: View {
    let signal: OteSignal
    @ObservedObject var vm: SignalsViewModel
    @ObservedObject var tradeStore: TradeStore
    @Environment(\.dismiss) private var dismiss
    let hasPrevious: Bool
    let hasNext: Bool
    let previous: () -> Void
    let next: () -> Void
    var onSelectSignal: ((OteSignal) -> Void)? = nil
    @State private var confirmError: String?
    @State private var showCancelConfirmation = false
    @State private var isCancellingConfirmation = false
    @State private var showFullscreenChart = false
    @State private var showChartComparison = false
    @State private var comparisonVisibleBars = 180.0
    @State private var isChartInteracting = false
    private enum CompareFocusMode {
        case auto, primary, pair
    }
    @State private var compareFocus: CompareFocusMode = .auto
    @State private var pairedAnalysis: AnalysisWitness?
    @State private var loadedAnalysis: AnalysisGeometry?
    @State private var resolvedTrendline: AnalysisTrendlineBreak?
    @State private var isAnalysisLoaded = false
    @State private var isAnalysisFailed = false
    @State private var isPreparingTrade = false
    @State private var customRRRatio: Double? = nil
    @State private var customStopPrice: Double? = nil
    @AppStorage("trade_rr_ratio") private var rrRatio = 1.0
    @AppStorage("trade_wave_buffer_pct") private var waveBuffer = 2.0
    @AppStorage("trade_price_buffer_pct") private var priceBuffer = 0.05

    private var effectiveRRRatio: Double {
        customRRRatio ?? rrRatio
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    // Hero Header Card
                    SignalDetailHeroHeaderCard(
                        signal: signal,
                        decision: vm.effectiveDecision(for: signal),
                        pairedLiveSignal: vm.pairedLiveSignal(for: signal)
                    )

                    // Quick Schematic Toolbar (Anchored above charts so Compare toggle stays easy to reach)
                    SignalDetailActionButtonsRow(
                        signal: signal,
                        pairedSymbol: pairedSymbol,
                        showChartComparison: $showChartComparison,
                        showFullscreenChart: $showFullscreenChart,
                        pairedLive: vm.pairedAnyLiveSignal(for: signal),
                        pairedDecision: vm.pairedAnyLiveSignal(for: signal).map { vm.effectiveDecision(for: $0) },
                        onOpenChartTab: {
                            vm.openChart(symbol: signal.symbol, timeframe: signal.timeframe, signalID: signal.id)
                            dismiss()
                        },
                        onSelectSignal: onSelectSignal
                    )

                    let registeredTrade = tradeStore.trades.first { $0.signalId == signal.id }
                    let preview = plan(for: signal.price)
                    let levels = registeredTrade.map { TradePositionLevels(trade: $0) }
                        ?? (try? preview.get()).map { TradePositionLevels(plan: $0) }

                    let prioritizePair: Bool = {
                        guard showChartComparison else { return false }
                        switch compareFocus {
                        case .pair: return true
                        case .primary: return false
                        case .auto:
                            let mainDirNorm = signal.isBuy ? "bullish" : "bearish"
                            if let w = pairedAnalysis,
                               w.status == "in_ote" || w.status == "ambiguous_ote"
                                || (w.actualDirection == mainDirNorm && (w.geometry != nil || w.pendingOte != nil)) {
                                return true
                            }
                            return signal.confluence?.status == "strong_ote" || signal.confluence?.pairHunt == true
                        }
                    }()

                    if showChartComparison, let pair = pairedSymbol {
                        comparisonHeaderBar(pair: pair, prioritizePair: prioritizePair)
                    }

                    let primaryChartView = SignalPositionChart(
                        signal: signal,
                        baseURL: vm.cleanedBaseURL,
                        levels: levels,
                        trade: registeredTrade,
                        witness: $pairedAnalysis,
                        chartHeight: showChartComparison ? (prioritizePair ? 260 : 305) : 305,
                        isComparing: showChartComparison,
                        onChartInteractionChange: { active in
                            if isChartInteracting != active { isChartInteracting = active }
                        },
                        onTargetPriceDrag: registeredTrade == nil ? { newTarget in
                            guard let refLevels = levels else { return }
                            let risk = abs(refLevels.entry - refLevels.stop)
                            guard risk > 0 else { return }
                            let isLong = signal.isBuy
                            let validTarget = isLong
                                ? max(newTarget, refLevels.entry + risk * 0.25)
                                : min(newTarget, refLevels.entry - risk * 0.25)
                            let newRatio = max(0.25, min(25.0, abs(validTarget - refLevels.entry) / risk))
                            if customRRRatio != newRatio {
                                customRRRatio = newRatio
                            }
                        } : nil,
                        onStopPriceDrag: registeredTrade == nil ? { newStop in
                            guard let refLevels = levels else { return }
                            let minSpan = max(abs(refLevels.entry) * 0.0005, 1e-8)
                            let validStop = signal.isBuy
                                ? min(newStop, refLevels.entry - minSpan)
                                : max(newStop, refLevels.entry + minSpan)
                            guard validStop.isFinite, validStop > 0 else { return }
                            let newRisk = abs(refLevels.entry - validStop)
                            guard newRisk > 0 else { return }
                            let pinnedReward = abs(refLevels.target - refLevels.entry)
                            let updatedRatio = max(0.25, min(25.0, pinnedReward / newRisk))
                            if customStopPrice != validStop {
                                customStopPrice = validStop
                            }
                            if customRRRatio != updatedRatio {
                                customRRRatio = updatedRatio
                            }
                        } : nil,
                        onResetLevels: (registeredTrade == nil && (customRRRatio != nil || customStopPrice != nil)) ? {
                            customRRRatio = nil
                            customStopPrice = nil
                        } : nil,
                        onAnalysisState: { ready, failed in
                            isAnalysisLoaded = ready
                            isAnalysisFailed = failed
                        },
                        onAnalysisLoaded: { loadedAnalysis = $0 },
                        onTrendlineResolved: { tl in
                            resolvedTrendline = tl
                            vm.recordTrendlineBreak(tl, for: signal.id)
                        },
                        onWitnessLoaded: { loadedWitness in
                            vm.recordWitnessPower(for: signal.id, signalDirection: signal.direction, witness: loadedWitness)
                        },
                        onExpiredOnServer: {
                            Task { await vm.fetchSignals(bypassInFlight: true) }
                        }
                    )
                    .id(signal.id)

                    if showChartComparison, let pair = pairedSymbol {
                        let pairedChartView = PairedSignalChartSheet(
                            baseURL: vm.cleanedBaseURL,
                            pair: pair,
                            timeframe: signal.timeframe,
                            mainDirection: signal.direction,
                            mainSymbol: signal.symbol,
                            witness: pairedAnalysis,
                            parentPairHunt: signal.confluence?.pairHunt,
                            signals: vm.signals,
                            decisionForSignal: { vm.effectiveDecision(for: $0) },
                            compact: true,
                            chartHeight: prioritizePair ? 305 : 260,
                            onOpenLiveSignal: onSelectSignal
                        )
                        if prioritizePair {
                            pairedChartView
                            primaryChartView
                        } else {
                            primaryChartView
                            pairedChartView
                        }
                    } else {
                        primaryChartView
                    }

                    if let tl = resolvedTrendline ?? loadedAnalysis?.trendlineBreak ?? vm.effectiveTrendlineBreak(for: signal) {
                        SignalTrendlineBanner(trendline: tl)
                    }

                    signalSpecsCard(levels: levels, isLocked: registeredTrade != nil)

                    if let confluence = signal.confluence {
                        WitnessCompactBar(confluence: confluence)
                    }

                    if let levels {
                        SignalExecutionCard(
                            signal: signal,
                            entryPrice: levels.entry,
                            stopLoss: levels.stop,
                            rrRatio: effectiveRRRatio,
                            onOrderSubmitted: nil
                        )
                    }

                    if levels == nil, case .failure(let error) = preview {
                        Text(error.localizedDescription).font(.footnote).foregroundStyle(.red)
                    }
                    if let confirmError {
                        Text(confirmError).font(.footnote).foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 10)
            }
            .scrollDisabled(isChartInteracting)
            .safeAreaInset(edge: .bottom) {
                bottomDecisionBar
            }
            .task(id: signal.id) {
                customRRRatio = nil
                customStopPrice = nil
                compareFocus = .auto
                resolvedTrendline = signal.trendlineBreak ?? vm.effectiveTrendlineBreak(for: signal)
                let baseURL = vm.cleanedBaseURL
                let pairToPrefetch = pairedSymbol
                let tf = signal.timeframe
                let mainSym = signal.symbol
                let isCrypto = signal.category == "crypto" || signal.category == "crypto_btc"
                    || (signal.category == nil && (mainSym.uppercased().hasSuffix("USDT") || mainSym.uppercased().hasSuffix("BTC")))
                await withTaskGroup(of: Void.self) { group in
                    if let pngURL = chartImageURL {
                        group.addTask {
                            await SignalChartCache.shared.prefetch(url: pngURL)
                        }
                    }
                    if let pairToPrefetch, !baseURL.isEmpty {
                        group.addTask(priority: .utility) {
                            await CandleFeed.prefetch(
                                baseURL: baseURL,
                                symbol: pairToPrefetch,
                                interval: tf,
                                requiresFreshCrypto: isCrypto
                            )
                        }
                        group.addTask(priority: .utility) {
                            _ = await PairConfluenceService.fetch(
                                baseURL: baseURL,
                                symbol: mainSym,
                                timeframe: tf
                            )
                        }
                    }
                }
            }
            .fullScreenCover(isPresented: $showFullscreenChart) {
                let registeredTrade = tradeStore.trades.first { $0.signalId == signal.id }
                let previewLevels = (try? plan(for: signal.price).get()).map { TradePositionLevels(plan: $0) }
                let activeLevels = registeredTrade.map { TradePositionLevels(trade: $0) } ?? previewLevels
                FullscreenChartSheet(
                    title: "\(signal.ticker) · \(signal.tfLabel)",
                    imageURL: chartImageURL,
                    fallbackSignal: signal,
                    baseURL: vm.cleanedBaseURL,
                    fallbackAnalysis: loadedAnalysis,
                    fallbackLevels: activeLevels,
                    fallbackTrade: registeredTrade
                )
            }
            .confirmationDialog("لغو تأیید سیگنال؟", isPresented: $showCancelConfirmation, titleVisibility: .visible) {
                Button("لغو تأیید و حذف معامله", role: .destructive) {
                    Task { await cancelConfirmation() }
                }
                Button("انصراف", role: .cancel) {}
            } message: {
                Text("معامله مرتبط از فوروارد تست حذف و سیگنال به حالت انتظار برمی‌گردد.")
            }
            .navigationTitle("جزئیات سیگنال")
            .interactiveDismissDisabled(isPreparingTrade || isCancellingConfirmation || vm.isSubmitting)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("بستن") { dismiss() }
                        .disabled(isPreparingTrade || isCancellingConfirmation || vm.isSubmitting)
                }
                if vm.effectiveDecision(for: signal) == "reject" && tradeStore.lastServerSync != nil &&
                    !tradeStore.trades.contains(where: { $0.signalId == signal.id }) {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("بازگشت به انتظار") {
                            Task {
                                await vm.submitDecision(for: signal, decision: "pending")
                            }
                        }
                        .font(.caption)
                        .disabled(isPreparingTrade || vm.isSubmitting || !isDecisionReady)
                    }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    @ViewBuilder
    private func comparisonHeaderBar(pair: String, prioritizePair: Bool) -> some View {
        let pairTicker = ChartSymbolCatalog.displayTicker(for: pair)
        HStack(spacing: 6) {
            Text("بزرگ‌نمایی:")
                .font(.caption2.bold())
                .foregroundStyle(.secondary)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) { compareFocus = .primary }
            } label: {
                Text(signal.ticker)
                    .font(.caption2.bold().monospaced())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(!prioritizePair ? Color.accentColor : Color.secondary.opacity(0.14), in: Capsule())
                    .foregroundStyle(!prioritizePair ? .white : .primary)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) { compareFocus = .pair }
            } label: {
                Text(pairTicker)
                    .font(.caption2.bold().monospaced())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(prioritizePair ? Color.accentColor : Color.secondary.opacity(0.14), in: Capsule())
                    .foregroundStyle(prioritizePair ? .white : .primary)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showChartComparison = false
                }
            } label: {
                Label("بستن", systemImage: "xmark.circle.fill")
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.red.opacity(0.14), in: Capsule())
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.accentColor.opacity(0.25), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func signalSpecsCard(levels: TradePositionLevels?, isLocked: Bool) -> some View {
        if levels != nil {
            if !isLocked && showChartComparison && (customRRRatio != nil || customStopPrice != nil) {
                HStack {
                    Spacer(minLength: 4)
                    Button("بازنشانی TP/SL") {
                        customRRRatio = nil
                        customStopPrice = nil
                    }
                    .font(.caption2.bold())
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 2)
            }
        } else if let priceStr = signal.displayPriceText {
            metricTile("قیمت لحظهٔ سیگنال", priceStr, monospaced: true)
        }
    }

    private func priceLevelTile(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .environment(\.layoutDirection, .leftToRight)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground).opacity(0.7), in: RoundedRectangle(cornerRadius: 9))
    }

    @ViewBuilder
    private func metricTile(_ title: String, _ value: String, tint: Color = .primary, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(monospaced ? .system(size: 11.5, weight: .bold, design: .monospaced) : .caption.bold())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .environment(\.layoutDirection, monospaced ? .leftToRight : .rightToLeft)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground).opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
    }

    @ViewBuilder
    private var bottomDecisionBar: some View {
        VStack(spacing: 6) {
            if tradeStore.lastServerSync == nil {
                Text("برای بررسی سابقه این سیگنال، اتصال ژورنال لازم است.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if vm.effectiveDecision(for: signal) == "confirm" {
                Button(role: .destructive) {
                    showCancelConfirmation = true
                } label: {
                    Label("لغو تأیید سیگنال", systemImage: "arrow.uturn.backward.circle")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .disabled(isCancellingConfirmation || isPreparingTrade || vm.isSubmitting || tradeStore.lastServerSync == nil)
            }

            HStack(spacing: 10) {
                Button(action: next) {
                    Label("بعدی", systemImage: "chevron.left")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .disabled(!hasNext || isPreparingTrade || isCancellingConfirmation || vm.isSubmitting)
                Button(action: previous) {
                    Label("قبلی", systemImage: "chevron.right")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .disabled(!hasPrevious || isPreparingTrade || isCancellingConfirmation || vm.isSubmitting)
            }
            .buttonStyle(.bordered)
            .font(.caption.weight(.semibold))

            HStack(spacing: 10) {
                Button {
                    Task { await confirmTrade() }
                } label: {
                    let confirmLabel = vm.effectiveDecision(for: signal) == "confirm"
                        ? "قبلاً تأیید شده"
                        : (signal.decision == "reject" ? "قبلاً رد شده" : "تأیید معامله")
                    Label(confirmLabel, systemImage: "checkmark.circle.fill")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(isConfirmationDisabled || (try? plan(for: signal.price).get()) == nil)

                Button {
                    Task {
                        guard canReject else { return }
                        confirmError = nil
                        if await vm.submitDecision(for: signal, decision: "reject") {
                            if hasNext { next() }
                        } else {
                            confirmError = vm.errorMessage ?? "ثبت رد سیگنال ناموفق بود."
                        }
                    }
                } label: {
                    Label("رد (Reject)", systemImage: "xmark.circle.fill")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(vm.isSubmitting || isPreparingTrade || !canReject || tradeStore.lastServerSync == nil || vm.effectiveDecision(for: signal) != "pending")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var pairedSymbol: String? {
        signal.pairedMarketSymbol
    }

    private func cancelConfirmation() async {
        guard !isCancellingConfirmation, tradeStore.lastServerSync != nil else { return }
        isCancellingConfirmation = true
        defer { isCancellingConfirmation = false }
        confirmError = nil
        guard await tradeStore.refresh() else {
            confirmError = "دریافت وضعیت ژورنال ناموفق بود؛ دوباره تلاش کنید."
            return
        }

        if let trade = tradeStore.trades.first(where: { $0.signalId == signal.id }),
           let error = await tradeStore.delete(trade) {
            confirmError = "حذف معامله از فوروارد تست انجام نشد: \(error)"
            return
        }
        if let error = await vm.resetDeletedTradeSignal(signal.id) {
            confirmError = error
        }
    }

    private var chartImageURL: URL? {
        vm.chartURL(for: signal)
    }

    private var isDecisionReady: Bool {
        isAnalysisLoaded
    }

    private var canReject: Bool {
        isDecisionReady || isAnalysisFailed || chartImageURL == nil
    }

    private func plan(for entry: Double) -> Result<TradePlan, Error> {
        Result {
            try TradePlan.make(signal: signal, entry: entry, ratio: effectiveRRRatio,
                               waveBuffer: waveBuffer, priceBuffer: priceBuffer,
                               manualStop: customStopPrice)
        }
    }

    private var isConfirmationDisabled: Bool {
        !isDecisionReady || isPreparingTrade || vm.isSubmitting || signal.decision == "reject" || vm.hasConfirmation(for: signal) ||
            !tradeStore.canRegister(signalID: signal.id)
    }

    private func confirmTrade() async {
        guard !isConfirmationDisabled else { return }
        isPreparingTrade = true
        defer { isPreparingTrade = false }
        confirmError = nil
        do {
            let price = try await TradePriceService.latestPrice(
                baseURL: vm.cleanedBaseURL,
                symbol: signal.symbol,
                isIranStock: signal.isIranStock
            )
            let freshPlan = try plan(for: price).get()
            let format: (Double) -> String = { PriceFormatterHelper.format($0, reference: signal.priceFormatted) }
            let risk = freshPlan.riskPercent.formatted(.number.precision(.fractionLength(2)))
            let reward = freshPlan.rewardPercent.formatted(.number.precision(.fractionLength(2)))
            let summary = "Entry: \(format(freshPlan.entryPrice)) | SL: \(format(freshPlan.stopLoss)) (-\(risk)%) | TP: \(format(freshPlan.takeProfit)) (+\(reward)%) | R:R 1:\(freshPlan.rrRatio)"
            let frozenAnalysis = await SignalAnalysisService.cachedLive(baseURL: vm.cleanedBaseURL, signalID: signal.id, wide: false)
            if await vm.submitDecision(for: signal, decision: "confirm", note: summary, plan: freshPlan, frozenAnalysis: frozenAnalysis) {
                if hasNext { next() }
            } else {
                confirmError = vm.errorMessage ?? "ثبت معامله ناموفق بود."
            }
        } catch {
            confirmError = error.localizedDescription
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.footnote.weight(.semibold))
        }
    }
}

struct WitnessCompactBar: View {
    let confluence: SignalConfluence
    @State private var showExplanation = false

    private func cleanLeaderName(_ sym: String) -> String {
        switch sym.uppercased() {
        case "BTCUSDT": return "BTC"
        case "ETHUSDT": return "ETH"
        case "SOLUSDT": return "SOL"
        case "BNBUSDT": return "BNB"
        default: return ChartSymbolCatalog.displayTicker(for: sym)
        }
    }

    private func statusLabel(_ status: String) -> (String, Color) {
        switch status {
        case "aligned_ote", "strong_ote": return ("هم‌سو", SignalPalette.green)
        case "conflict": return ("تضاد", SignalPalette.orange)
        case "waiting_ote": return ("در انتظار", SignalPalette.blue)
        default: return ("خارج OTE", SignalPalette.neutral)
        }
    }

    var body: some View {
        let pairLabel = confluence.pairTicker ?? confluence.pairSymbol ?? ""
        let pairIcon: String = switch confluence.status {
        case "strong_ote": "checkmark.seal.fill"
        case "conflict": "exclamationmark.triangle.fill"
        case "waiting_ote": "clock.fill"
        default: "minus.circle"
        }
        let pairText: String = switch confluence.status {
        case "strong_ote": "\(pairLabel.isEmpty ? "جفت‌ارز" : pairLabel) · هم‌سو با سیگنال"
        case "conflict": "\(pairLabel.isEmpty ? "جفت‌ارز" : pairLabel) · تضاد با سیگنال"
        case "waiting_ote": "\(pairLabel.isEmpty ? "جفت‌ارز" : pairLabel) · در انتظار OTE"
        default: "\(pairLabel.isEmpty ? "جفت‌ارز" : pairLabel) · خارج از OTE"
        }
        let pairColor: Color = switch confluence.status {
        case "strong_ote": SignalPalette.green
        case "conflict": SignalPalette.orange
        case "waiting_ote": SignalPalette.blue
        default: SignalPalette.neutral
        }
        let total = confluence.totalLeaders ?? 0
        let aligned = confluence.alignedLeaders ?? 0
        let witnesses = confluence.marketWitnesses ?? []
        let alignedNames = witnesses
            .filter { $0.status == "aligned_ote" }
            .map { cleanLeaderName($0.symbol) }
            .joined(separator: " · ")
        let marketColor: Color = aligned > 0 ? SignalPalette.green : SignalPalette.neutral

        if confluence.pairSymbol != nil || confluence.pairTicker != nil || total > 0 {
            VStack(alignment: .leading, spacing: 8) {
                // Row 1: pair alignment with the primary signal.
                HStack(spacing: 6) {
                    Image(systemName: pairIcon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(pairColor)
                    Text(pairText)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(pairColor)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }

                // Row 2: market-index alignment summary (tap for details).
                if total > 0 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showExplanation.toggle()
                        }
                    } label: {
                        HStack(alignment: .center, spacing: 8) {
                            Image(systemName: aligned > 0 ? "checkmark.circle.fill" : "circle.dashed")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(marketColor)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("همسویی شاخص‌های بازار")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(aligned > 0
                                     ? (alignedNames.isEmpty ? "\(aligned) از \(total) شاخص هم‌سو" : "\(aligned) از \(total) هم‌سو · \(alignedNames)")
                                     : "۰ از \(total) شاخص هم‌سو")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(aligned > 0 ? .primary : .secondary)
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 4)
                            Text("\(aligned)/\(total)")
                                .font(.footnote.bold().monospacedDigit())
                                .foregroundStyle(marketColor)
                                .environment(\.layoutDirection, .leftToRight)
                            Image(systemName: showExplanation ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if showExplanation, total > 0 {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("تعداد نمادهای مرجع بازار (از \(total) شاخص اصلی مثل بیت‌کوین و لیدرها) که اکنون در همین جهت داخل محدودهٔ OTE هستند.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        if let summary = confluence.marketSummaryFa, !summary.isEmpty {
                            Text(summary)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        if let note = confluence.noteFa, !note.isEmpty {
                            Text(note)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        if !witnesses.isEmpty {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6)], alignment: .leading, spacing: 6) {
                                ForEach(witnesses, id: \.symbol) { item in
                                    let info = statusLabel(item.status)
                                    HStack(spacing: 4) {
                                        Text(cleanLeaderName(item.symbol))
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        Spacer(minLength: 0)
                                        Text(info.0)
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundStyle(info.1)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(info.1.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                                }
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
        }
    }
}

private struct SignalPositionChart: View {
    let signal: OteSignal
    let baseURL: String
    let levels: TradePositionLevels?
    let trade: ConfirmedTrade?
    @Binding var witness: AnalysisWitness?
    var chartHeight: CGFloat? = nil
    var isComparing = false
    var synchronizedVisibleBars: Binding<Double>? = nil
    var onChartInteractionChange: ((Bool) -> Void)? = nil
    var onTargetPriceDrag: ((Double) -> Void)? = nil
    var onStopPriceDrag: ((Double) -> Void)? = nil
    var onResetLevels: (() -> Void)? = nil
    var onAnalysisState: ((_ ready: Bool, _ failed: Bool) -> Void)? = nil
    var onAnalysisLoaded: ((AnalysisGeometry?) -> Void)? = nil
    var onTrendlineResolved: ((AnalysisTrendlineBreak?) -> Void)? = nil
    var onWitnessLoaded: ((AnalysisWitness?) -> Void)? = nil
    var onExpiredOnServer: (() -> Void)? = nil

    @Environment(\.scenePhase) private var scenePhase
    @State private var analysis: AnalysisGeometry?
    @State private var analysisError: String?
    @State private var isExpiredOnServer = false
    @State private var allowLocalStructureFallback = false

    private var fallbackOverlay: ChartOverlay? {
        let low = signal.zoneLow ?? [signal.fib618, signal.fib786].compactMap { $0 }.min()
        let high = signal.zoneHigh ?? [signal.fib618, signal.fib786].compactMap { $0 }.max()
        guard low != nil || high != nil || signal.fib618 != nil || signal.fib786 != nil else { return nil }
        return ChartOverlay(zoneLow: low, zoneHigh: high, fib618: signal.fib618, fib786: signal.fib786, isBuy: signal.isBuy)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let levels, !isComparing {
                TradePositionLevelsView(levels: levels, reference: signal.priceFormatted, compact: true, onReset: onResetLevels)
            }
            LiveChartPanel(
                baseURL: baseURL, symbol: signal.symbol, interval: signal.timeframe,
                overlay: fallbackOverlay, fixedHeight: chartHeight ?? 305, analysis: analysis,
                signal: signal, tradeLevels: levels, registeredTrade: trade,
                allowLocalStructureFallback: allowLocalStructureFallback,
                comparisonVisibleBars: nil,
                synchronizedVisibleBars: nil,
                onChartInteractionChange: onChartInteractionChange,
                onTargetPriceDrag: onTargetPriceDrag,
                onStopPriceDrag: onStopPriceDrag,
                onTrendlineResolved: onTrendlineResolved
            )
            if let analysisError, !isExpiredOnServer && analysis == nil {
                Text(analysisError)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: "\(baseURL)|\(signal.id)|\(scenePhase == .active)") {
            guard scenePhase == .active else { return }
            allowLocalStructureFallback = false
            if let cached = await SignalAnalysisService.cachedLive(baseURL: baseURL, signalID: signal.id, wide: false) {
                analysis = cached.signal.geometry
                witness = cached.witness
                analysisError = nil
                isExpiredOnServer = false
                onAnalysisState?(true, false)
                onAnalysisLoaded?(cached.signal.geometry)
                onWitnessLoaded?(cached.witness)
            } else if let known = await SignalAnalysisService.lastKnownLive(baseURL: baseURL, signalID: signal.id, wide: false) {
                analysis = known.signal.geometry
                witness = known.witness
                onAnalysisLoaded?(known.signal.geometry)
                onWitnessLoaded?(known.witness)
            }
            var pollCount = 0
            while !Task.isCancelled {
                do {
                    let response = try await SignalAnalysisService.loadLive(
                        baseURL: baseURL, signalID: signal.id, symbol: signal.symbol,
                        timeframe: signal.timeframe, wide: false, bypassCache: pollCount > 0
                    )
                    pollCount += 1
                    guard !Task.isCancelled else { return }
                    analysis = response.signal.geometry
                    witness = response.witness
                    analysisError = nil
                    isExpiredOnServer = false
                    allowLocalStructureFallback = false
                    onAnalysisState?(true, false)
                    onAnalysisLoaded?(response.signal.geometry)
                    onWitnessLoaded?(response.witness)
                } catch {
                    pollCount += 1
                    guard !Task.isCancelled else { return }
                    if analysis == nil,
                       let known = await SignalAnalysisService.lastKnownLive(baseURL: baseURL, signalID: signal.id, wide: false) {
                        analysis = known.signal.geometry
                        witness = known.witness
                        onAnalysisLoaded?(known.signal.geometry)
                        onWitnessLoaded?(known.witness)
                    }
                    if analysis == nil {
                        if let fallbackStruct = await SignalAnalysisService.loadSymbolStructure(
                            baseURL: baseURL, symbol: signal.symbol, timeframe: signal.timeframe,
                            allowActiveOte: false, bypassCache: false
                        ) {
                            guard !Task.isCancelled else { return }
                            analysis = fallbackStruct
                            allowLocalStructureFallback = false
                        } else {
                            allowLocalStructureFallback = true
                        }
                    }
                    onAnalysisState?(false, true)
                    let typedError = error as? SignalAnalysisService.AnalysisError
                    isExpiredOnServer = (typedError == .expiredOnServer)
                    if isExpiredOnServer && (analysis != nil || allowLocalStructureFallback) {
                        analysisError = "این سیگنال هم‌اکنون از لیست فعال OTE سرور خارج شده است؛ ساختار زنده بازار و محدودهٔ OTE ثبت‌شده روی چارت نمایش داده می‌شود."
                    } else {
                        analysisError = typedError?.errorDescription
                            ?? "ارتباط با سرویس تحلیل برقرار نشد."
                    }
                    if isExpiredOnServer {
                        onExpiredOnServer?()
                        return
                    }
                }
                do { try await Task.sleep(for: .seconds(analysisError == nil ? 10 : 4)) }
                catch { return }
            }
        }
    }
}

private struct PairedSignalChartSheet: View {
    let baseURL: String
    let pair: String
    let timeframe: String
    let mainDirection: String
    /// The primary signal's symbol (e.g. `OPUSDT`). Used to query the server's
    /// live confluence for every timeframe so the pair chart always has server
    /// analysis (OTE zone / trend) even when no active pair signal exists.
    let mainSymbol: String?
    let witness: AnalysisWitness?
    var parentPairHunt: Bool? = nil
    var signals: [OteSignal] = []
    var decisionForSignal: (OteSignal) -> String = { $0.decision }
    var compact = false
    var chartHeight: CGFloat? = nil
    var synchronizedVisibleBars: Binding<Double>? = nil
    var onOpenLiveSignal: ((OteSignal) -> Void)? = nil
    var onOpenInChartsTab: ((String, String, String?) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedTimeframe: String
    @State private var loadedPairAnalysis: SignalAnalysisResponse?
    @State private var didAutoSelectFallback = false
    @State private var autoSwitchedFromMainTf = false
    @State private var confluenceWitnessesByTf: [String: PairConfluenceWitness] = [:]
    @State private var confluenceSnapshotsByTf: [String: PairConfluenceSnapshot] = [:]
    @State private var loadingConfluenceTfs: Set<String> = []

    private let timeframes: [(id: String, label: String)] = [
        ("5m", "5m"), ("15m", "15m"), ("30m", "30m"), ("4h", "4H"), ("1d", "1D"), ("1w", "1W"), ("1M", "1M")
    ]

    init(
        baseURL: String,
        pair: String,
        timeframe: String,
        mainDirection: String,
        mainSymbol: String? = nil,
        witness: AnalysisWitness?,
        parentPairHunt: Bool? = nil,
        signals: [OteSignal] = [],
        decisionForSignal: @escaping (OteSignal) -> String = { $0.decision },
        compact: Bool = false,
        chartHeight: CGFloat? = nil,
        synchronizedVisibleBars: Binding<Double>? = nil,
        onOpenLiveSignal: ((OteSignal) -> Void)? = nil,
        onOpenInChartsTab: ((String, String, String?) -> Void)? = nil
    ) {
        self.baseURL = baseURL
        self.pair = pair
        self.timeframe = timeframe
        self.mainDirection = mainDirection
        self.mainSymbol = mainSymbol
        self.witness = witness
        self.parentPairHunt = parentPairHunt
        self.signals = signals
        self.decisionForSignal = decisionForSignal
        self.compact = compact
        self.chartHeight = chartHeight
        self.synchronizedVisibleBars = synchronizedVisibleBars
        self.onOpenLiveSignal = onOpenLiveSignal
        self.onOpenInChartsTab = onOpenInChartsTab
        _selectedTimeframe = State(initialValue: timeframe)
    }

    private var activeInterval: String {
        selectedTimeframe
    }

    private var activeConfluenceWitness: PairConfluenceWitness? {
        confluenceWitnessesByTf[activeInterval]
    }

    private var activeConfluenceOverlay: ChartOverlay? {
        guard let witness = activeConfluenceWitness else { return nil }
        return (witness.ote ?? witness.pendingOte)?.chartOverlay
    }

    private var activeConfluenceHasOte: Bool {
        guard let witness = activeConfluenceWitness else { return false }
        return witness.ote != nil || witness.pendingOte != nil
    }

    private var activeConfluenceVerdict: String? {
        guard let witness = activeConfluenceWitness else { return nil }
        if let verdict = witness.verdictFa, !verdict.isEmpty { return verdict }
        guard let trend = witness.trend, !trend.isEmpty else { return nil }
        let trendFa: String
        switch trend.lowercased() {
        case "bullish": trendFa = "صعودی"
        case "bearish": trendFa = "نزولی"
        default: trendFa = "خنثی"
        }
        return "روند تایم‌فریم: \(trendFa)"
    }

    private func activePairSignal(for tf: String) -> OteSignal? {
        signals.first {
            $0.symbol.uppercased() == pair.uppercased() && $0.timeframe == tf && decisionForSignal($0) != "reject"
        }
    }

    private func latestPairSignal(for tf: String) -> OteSignal? {
        if let active = activePairSignal(for: tf) { return active }
        return signals
            .filter { $0.symbol.uppercased() == pair.uppercased() && $0.timeframe == tf }
            .max { ($0.arrivedTimestampMs ?? -.infinity) < ($1.arrivedTimestampMs ?? -.infinity) }
    }

    private func bestFallbackTimeframe(excluding currentTf: String) -> String? {
        let pairMatches = signals.filter { $0.symbol.uppercased() == pair.uppercased() && $0.timeframe != currentTf }
        if let bestActive = pairMatches
            .filter({ decisionForSignal($0) != "reject" })
            .max(by: { ($0.arrivedTimestampMs ?? -.infinity) < ($1.arrivedTimestampMs ?? -.infinity) }) {
            return bestActive.timeframe
        }
        if let contextTf = timeframes.first(where: { $0.id != currentTf && hasAnyOteContext(for: $0.id) }) {
            return contextTf.id
        }
        return pairMatches
            .max(by: { ($0.arrivedTimestampMs ?? -.infinity) < ($1.arrivedTimestampMs ?? -.infinity) })?
            .timeframe
    }

    private func matchesPairZone(_ summary: WitnessZoneSummary, tf: String) -> Bool {
        if let stable = summary.stableZoneId {
            let parts = stable.split(separator: ":").map(String.init)
            if parts.count >= 2 {
                return parts[0].uppercased() == pair.uppercased() && parts[1] == tf
            }
        }
        return tf == timeframe && witness?.symbol?.uppercased() == pair.uppercased()
    }

    private func witnessZoneSummary(for tf: String) -> WitnessZoneSummary? {
        if let conflict = witness?.conflictingOte, matchesPairZone(conflict, tf: tf), conflict.chartOverlay != nil {
            return conflict
        }
        if let candidate = witness?.candidateZones?.first(where: { matchesPairZone($0, tf: tf) && $0.chartOverlay != nil }) {
            return candidate
        }
        if let alt = witness?.alternativeZones?.first(where: { matchesPairZone($0, tf: tf) && $0.chartOverlay != nil }) {
            return alt
        }
        return nil
    }

    private func directWitnessGeometry(for tf: String) -> AnalysisGeometry? {
        guard tf == timeframe,
              let witness,
              witness.symbol?.uppercased() == pair.uppercased(),
              witness.timeframe == timeframe,
              let geometry = witness.geometry,
              geometry.oteZone != nil || geometry.wave != nil else { return nil }
        if witness.status == "in_ote",
           let stableID = witness.stableZoneId, !stableID.isEmpty,
           let zoneID = geometry.oteZone?.stableZoneId, zoneID != stableID {
            return nil
        }
        return geometry
    }

    private var verifiedGeometry: AnalysisGeometry? {
        if let direct = directWitnessGeometry(for: activeInterval) {
            return direct
        }
        if let summaryGeometry = witnessZoneSummary(for: activeInterval)?.toFallbackGeometry() {
            return summaryGeometry
        }
        return nil
    }

    private var resolvedGeometry: AnalysisGeometry? {
        if let loadedPairAnalysis,
           loadedPairAnalysis.signal.symbol.uppercased() == pair.uppercased(),
           loadedPairAnalysis.signal.timeframe == activeInterval,
           let liveGeometry = loadedPairAnalysis.signal.geometry {
            return liveGeometry
        }
        if let verified = verifiedGeometry {
            return verified
        }
        if let confluenceGeometry = activeConfluenceWitness?.geometry,
           confluenceGeometry.oteZone != nil || confluenceGeometry.wave != nil {
            return confluenceGeometry
        }
        return nil
    }

    private func pendingOverlay(for tf: String) -> ChartOverlay? {
        if let signal = activePairSignal(for: tf) {
            return signal.chartOverlay
        }
        if tf == timeframe,
           let witness,
           witness.symbol?.uppercased() == pair.uppercased(),
           witness.timeframe == timeframe,
           let pending = witness.pendingOte?.chartOverlay {
            return pending
        }
        if let summaryOverlay = witnessZoneSummary(for: tf)?.chartOverlay {
            return summaryOverlay
        }
        // Server live confluence joined for this exactly selected timeframe.
        if tf == activeInterval,
           let conflict = activeConfluenceWitness,
           let overlay = conflict.ote?.chartOverlay ?? conflict.pendingOte?.chartOverlay {
            return overlay
        }
        return nil
    }

    private func hasAnyOteContext(for tf: String) -> Bool {
        activePairSignal(for: tf) != nil ||
            directWitnessGeometry(for: tf) != nil ||
            pendingOverlay(for: tf) != nil
    }

    private func confluenceHasOte(for tf: String) -> Bool {
        guard let witness = confluenceWitnessesByTf[tf] else { return false }
        return witness.ote != nil || witness.pendingOte != nil || witness.geometry?.oteZone != nil
    }

    private var chartContent: some View {
        let matchedSignal = activePairSignal(for: activeInterval)
        let geometry = resolvedGeometry
        let activeOverlay = pendingOverlay(for: activeInterval)
        let summaryZone = witnessZoneSummary(for: activeInterval)
        let confluence = activeConfluenceWitness
        let confluenceZone = confluence?.ote ?? confluence?.pendingOte
        let isBaseTf = activeInterval == timeframe
        let headerTicker = matchedSignal?.ticker ?? (isBaseTf ? witness?.ticker : nil) ?? ChartSymbolCatalog.displayTicker(for: pair)
        let headerLabel = geometry?.oteZone?.label
            ?? matchedSignal?.label
            ?? summaryZone?.label
            ?? confluenceZone?.label
            ?? (isBaseTf ? witness?.pendingOte?.label : nil)
            ?? ""
        let headerDirection = geometry != nil
            ? (loadedPairAnalysis?.signal.direction
                ?? matchedSignal?.direction
                ?? summaryZone?.direction
                ?? geometry?.oteZone?.direction
                ?? confluenceZone?.direction
                ?? (isBaseTf ? witness?.actualDirection : nil)
                ?? "")
            : (matchedSignal?.direction
                ?? summaryZone?.direction
                ?? confluenceZone?.direction
                ?? (isBaseTf ? witness?.pendingOte?.direction : nil)
                ?? "")
        let priceRef = matchedSignal?.priceFormatted ?? (isBaseTf ? witness?.priceFormatted : nil)
        let otherActiveTf = timeframes.first { $0.id != activeInterval && activePairSignal(for: $0.id) != nil }

        return VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: compact ? 6 : 8) {
                    ForEach(timeframes, id: \.id) { item in
                        let hasSignal = hasAnyOteContext(for: item.id) || confluenceHasOte(for: item.id)
                        Button {
                            autoSwitchedFromMainTf = false
                            selectedTimeframe = item.id
                        } label: {
                            HStack(spacing: 4) {
                                Text(item.label)
                                if hasSignal {
                                    Circle()
                                        .fill(selectedTimeframe == item.id ? Color.white : Color.green)
                                        .frame(width: 6, height: 6)
                                }
                            }
                            .font(.caption.bold().monospaced())
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, compact ? 9 : 10)
                            .padding(.vertical, compact ? 5 : 6)
                            .background(selectedTimeframe == item.id ? Color.accentColor : Color.secondary.opacity(0.14))
                            .foregroundStyle(selectedTimeframe == item.id ? Color.white : Color.primary)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if autoSwitchedFromMainTf && activeInterval != timeframe {
                Text("در تایم‌فریم \(chartIntervalLabel(timeframe)) تحلیلی نبود؛ نمایش خودکار آخرین تحلیل \(chartIntervalLabel(activeInterval))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            LiveChartPanel(
                baseURL: baseURL, symbol: pair, interval: activeInterval,
                overlay: activeOverlay, fixedHeight: chartHeight ?? (compact ? 290 : 350), analysis: geometry,
                originHunt: matchedSignal?.originHunt,
                signal: matchedSignal,
                customServerHeader: ServerTradeChartHeader(
                    ticker: headerTicker, timeframe: chartIntervalLabel(activeInterval),
                    priceReference: priceRef,
                    label: headerLabel,
                    direction: headerDirection,
                    analysis: geometry
                ),
                comparisonVisibleBars: nil,
                synchronizedVisibleBars: nil
            )
            .id("\(pair)|\(activeInterval)")

            if isBaseTf, let parentPairHunt {
                let (text, icon, color, bg, border): (String, String, Color, Color, Color) = parentPairHunt
                    ? ("هانت جفت در ساختار \(chartIntervalLabel(activeInterval)) تأیید شده", "checkmark.circle.fill", SignalPalette.green, SignalPalette.greenBg, SignalPalette.greenBorder)
                    : ("بدون هانت در جفت \(chartIntervalLabel(activeInterval))", "xmark.circle.fill", SignalPalette.red, SignalPalette.redBg, SignalPalette.redBorder)
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .font(.caption2.bold())
                    Text(text)
                        .font(.caption2.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(color)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(bg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(border, lineWidth: 0.6))
            }

            if let cw = confluence {
                HStack(spacing: 6) {
                    Image(systemName: cw.strongOte == true ? "checkmark.seal.fill" : (cw.aligned == true ? "checkmark.circle.fill" : "info.circle"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(cw.aligned == true ? .green : .secondary)
                    Text(cw.verdictFa?.isEmpty == false ? cw.verdictFa! : "تحلیل زندهٔ سرور برای \(chartIntervalLabel(activeInterval))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.82)
                    Spacer(minLength: 4)
                    if let label = confluenceZone?.label ?? cw.geometry?.oteZone?.label, !label.isEmpty {
                        Text(label)
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            } else if loadingConfluenceTfs.contains(activeInterval), !(mainSymbol ?? "").isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("در حال دریافت تحلیل \(chartIntervalLabel(activeInterval)) از سرور…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if geometry != nil,
               ["bullish", "bearish"].contains(headerDirection),
               ["bullish", "bearish"].contains(mainDirection) {
                Text(headerDirection == mainDirection ? "✅ جهت با سیگنال اصلی هم‌سو است" : "⚠️ جهت خلاف سیگنال اصلی است")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(headerDirection == mainDirection ? .green : .orange)
            } else if geometry == nil {
                HStack(spacing: 8) {
                    Text(activeOverlay != nil
                         ? "ناحیهٔ OTE سرور روی چارت \(chartIntervalLabel(activeInterval)) نمایش داده می‌شود"
                         : (confluence != nil
                            ? "تحلیل زندهٔ سرور برای \(chartIntervalLabel(activeInterval)) دریافت شد؛ قیمت خارج از ناحیهٔ ورود است."
                            : (activeConfluenceVerdict ?? "روی تایم‌فریم \(chartIntervalLabel(activeInterval)) تحلیل فعالی ثبت نشده است")))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let otherActiveTf {
                        Button("نمایش \(otherActiveTf.label)") {
                            autoSwitchedFromMainTf = false
                            selectedTimeframe = otherActiveTf.id
                        }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                    }
                }
            }

            if let matchedSignal, let onOpenLiveSignal {
                let matchedDecision = decisionForSignal(matchedSignal)
                let buttonPrefix: String = {
                    if matchedDecision == "confirm" { return "تأیید شده ·" }
                    if !matchedSignal.hasSlowPullbackPower { return "پولبک تند ·" }
                    return "سیگنال فعال"
                }()
                let buttonIcon = matchedDecision == "confirm" ? "checkmark.circle.fill" : "arrow.up.right.circle.fill"
                HStack(spacing: 8) {
                    Button {
                        onOpenLiveSignal(matchedSignal)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: buttonIcon)
                            Text(buttonPrefix)
                            Text(verbatim: matchedSignal.ticker)
                                .environment(\.layoutDirection, .leftToRight)
                            Text(matchedSignal.tfLabel)
                                .font(.caption2.bold().monospaced())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.white.opacity(0.22), in: Capsule())
                        }
                        .font(compact ? .caption.bold() : .subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(matchedDecision == "confirm" ? .green : (matchedSignal.hasSlowPullbackPower ? .green : .orange))

                    if !compact, let onOpenInChartsTab {
                        Button {
                            onOpenInChartsTab(pair, activeInterval, matchedSignal.id)
                        } label: {
                            Label("تب چارت", systemImage: "chart.xyaxis.line")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                if !compact, let onOpenInChartsTab {
                    Button {
                        onOpenInChartsTab(pair, activeInterval, nil)
                    } label: {
                        Label("تب چارت", systemImage: "chart.xyaxis.line")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .onAppear {
            guard !didAutoSelectFallback else { return }
            didAutoSelectFallback = true
            // When the primary symbol is known, server confluence fills every
            // timeframe; keep the requested timeframe instead of jumping away.
            if (mainSymbol ?? "").isEmpty,
               !hasAnyOteContext(for: selectedTimeframe),
               let fallbackTf = bestFallbackTimeframe(excluding: selectedTimeframe) {
                autoSwitchedFromMainTf = true
                selectedTimeframe = fallbackTf
            }
        }
        .task(id: "\(scenePhase == .active)|\(baseURL)|\(mainSymbol ?? "")|\(pair)|\(activeInterval)") {
            guard scenePhase == .active, let mainSymbol, !mainSymbol.isEmpty else { return }
            let targetTf = activeInterval
            if confluenceSnapshotsByTf[targetTf] == nil {
                loadingConfluenceTfs.insert(targetTf)
                let snapshot = await PairConfluenceService.fetch(baseURL: baseURL, symbol: mainSymbol, timeframe: targetTf)
                if Task.isCancelled { return }
                loadingConfluenceTfs.remove(targetTf)
                if let snapshot {
                    confluenceSnapshotsByTf[targetTf] = snapshot
                    let matched = snapshot.witnesses.first { $0.symbol.uppercased() == pair.uppercased() }
                        ?? snapshot.witnesses.first { $0.role == "pair" }
                    confluenceWitnessesByTf[targetTf] = matched
                }
            }
            // Fetch remaining timeframe dots gently after active timeframe resolves so initial candle load stays fast.
            let remaining = timeframes.map(\.id).filter { $0 != targetTf && confluenceSnapshotsByTf[$0] == nil }
            for tf in remaining {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
                loadingConfluenceTfs.insert(tf)
                let snapshot = await PairConfluenceService.fetch(baseURL: baseURL, symbol: mainSymbol, timeframe: tf)
                if Task.isCancelled { return }
                loadingConfluenceTfs.remove(tf)
                guard let snapshot else { continue }
                confluenceSnapshotsByTf[tf] = snapshot
                let matched = snapshot.witnesses.first { $0.symbol.uppercased() == pair.uppercased() }
                    ?? snapshot.witnesses.first { $0.role == "pair" }
                confluenceWitnessesByTf[tf] = matched
            }
        }
        .task(id: "\(scenePhase == .active)|\(baseURL)|\(pair)|\(activeInterval)|\(matchedSignal?.id ?? "")") {
            guard scenePhase == .active else { return }
            guard let target = activePairSignal(for: activeInterval) ?? latestPairSignal(for: activeInterval) else {
                if directWitnessGeometry(for: activeInterval) == nil && witnessZoneSummary(for: activeInterval) == nil {
                    loadedPairAnalysis = nil
                }
                return
            }
            if let cached = await SignalAnalysisService.cachedLive(baseURL: baseURL, signalID: target.id, wide: false) {
                loadedPairAnalysis = cached
            } else if let known = await SignalAnalysisService.lastKnownLive(baseURL: baseURL, signalID: target.id, wide: false) {
                loadedPairAnalysis = known
            }
            var pollCount = 0
            var errorCount = 0
            while !Task.isCancelled {
                do {
                    let fresh = try await SignalAnalysisService.loadLive(
                        baseURL: baseURL, signalID: target.id, symbol: target.symbol,
                        timeframe: target.timeframe, wide: false, bypassCache: pollCount > 0
                    )
                    pollCount += 1
                    errorCount = 0
                    guard !Task.isCancelled else { return }
                    loadedPairAnalysis = fresh
                } catch {
                    pollCount += 1
                    errorCount += 1
                    guard !Task.isCancelled else { return }
                    if (error as? SignalAnalysisService.AnalysisError) == .expiredOnServer {
                        return
                    }
                }
                let sleepSeconds = errorCount == 0 ? 10 : min(10 * Int(pow(2.0, Double(min(errorCount - 1, 3)))), 60)
                do { try await Task.sleep(for: .seconds(sleepSeconds)) }
                catch { return }
            }
        }
    }

    var body: some View {
        if compact {
            chartContent
        } else {
            NavigationStack {
                ScrollView { chartContent.padding() }
                    .navigationTitle(witness?.ticker ?? pair)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("بستن") { dismiss() } } }
            }
            .environment(\.layoutDirection, .rightToLeft)
        }
    }
}

struct StrategySettingsView: View {
    private enum RuleField: Hashable { case ratio, wave, price }
    @FocusState private var editingRule: RuleField?
    @AppStorage("trade_rr_ratio") private var rrRatio = 1.0
    @AppStorage("trade_wave_buffer_pct") private var waveBuffer = 2.0
    @AppStorage("trade_price_buffer_pct") private var priceBuffer = 0.05

    var body: some View {
        Form {
            Section("مبنای سیگنال") {
                Text("ناحیه اصلاحی فیبوناچی OTE از موج ساختار بازار")
                Text("نوع ساختار، مانند BOS یا تغییر کاراکتر (CHoCH)، همراه سیگنال سرور نمایش داده می‌شود.")
                Text("تشخیص موج و ساختار بازار در سرور انجام می‌شود؛ این بخش قوانین معامله پس از تأیید را تنظیم می‌کند.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("ورود", value: "قیمت تازه هنگام تأیید")
                LabeledContent("مبنای حد ضرر", value: "پیوت مبدأ همان ناحیه")
                LabeledContent("نسبت سود به ریسک ۱ به") {
                    TextField("1", value: $rrRatio, format: .number).keyboardType(.decimalPad).focused($editingRule, equals: .ratio)
                }
                LabeledContent("بافر موج (درصد)") {
                    TextField("2", value: $waveBuffer, format: .number).keyboardType(.decimalPad).focused($editingRule, equals: .wave)
                }
                LabeledContent("بافر قیمت (درصد)") {
                    TextField("0.05", value: $priceBuffer, format: .number).keyboardType(.decimalPad).focused($editingRule, equals: .price)
                }
            } header: {
                Text("قوانین ورود و خروج")
            } footer: {
                Text("نسبت و قیمت‌های هر معامله هنگام تأیید ذخیره می‌شوند. تغییر این تنظیمات فقط روی معامله‌های بعدی اثر می‌گذارد.")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("تأیید") { editingRule = nil }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if editingRule != nil {
                    Button("تأیید") { editingRule = nil }
                        .fontWeight(.semibold)
                }
            }
        }
        .navigationTitle("قوانین معامله")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Settings Sheet

struct SettingsSheet: View {
    @ObservedObject var vm: SignalsViewModel
    @ObservedObject private var wsConnection = MarketDataService.shared.connection
    @AppStorage("forward_cloud_credential_revision") private var journalCredentialRevision = 0
    @State private var forwardToken = ""
    @State private var forwardSettingsError: String?
    @State private var draftBaseURL = ""
    @State private var cacheSizeBytes: Int64?
    @State private var cacheClearedNotice = false
    @AppStorage("app_appearance") private var appearance = "system"
    @AppStorage(WatchlistViewModel.bottomTickerModeKey) private var bottomTickerMode = WatchlistViewModel.BottomTickerMode.defaultBTC.rawValue
    @AppStorage("structura_market_pinned_v1") private var customPinnedSymbolID = "BTCUSDT"
    @AppStorage("trade_rr_ratio") private var rrRatio = 1.0
    @AppStorage("trade_wave_buffer_pct") private var waveBuffer = 2.0
    @AppStorage("trade_price_buffer_pct") private var priceBuffer = 0.05
    @Environment(\.dismiss) private var dismiss

    private var selectableBottomTickerSymbols: [MarketSymbol] {
        var ids = WatchlistViewModel.defaultSymbolIDs
        if let data = UserDefaults.standard.data(forKey: "structura_market_symbols_v1"),
           let stored = try? AppMainCoders.decoder.decode([String].self, from: data) {
            for id in stored where !ids.contains(id) {
                ids.append(id)
            }
        }
        return ids.map(MarketSymbol.resolve)
    }

    /// One-line summary of which venues are connected right now.
    private var venueSummary: String {
        var parts: [String] = []
        parts.append(NobitexStore.shared.authenticated ? "نوبیتکس ✓" : "نوبیتکس —")
        if let snap = MT5Store.shared.snapshot {
            parts.append("\(MT5Store.shared.brokerDisplayName) ✓")
        } else {
            parts.append("MT5 —")
        }
        return parts.joined(separator: " • ")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("قوانین معامله و ریسک") {
                    NavigationLink {
                        StrategySettingsView()
                    } label: {
                        LabeledContent {
                            Text("1 : \(rrRatio.formatted(.number.precision(.fractionLength(0...2))))")
                                .font(.caption.bold().monospaced())
                                .foregroundStyle(.secondary)
                        } label: {
                            Label("قوانین معامله (R:R و حد ضرر)", systemImage: "slider.horizontal.3")
                        }
                    }
                }
                Section("محل‌های معامله") {
                    NavigationLink {
                        VenueCenterView()
                    } label: {
                        LabeledContent {
                            Text(venueSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } label: {
                            Label("مدیریت اتصال‌ها (نوبیتکس / WM / Vittaverse)", systemImage: "arrow.triangle.branch")
                        }
                    }
                    NavigationLink {
                        MT5SettingsView()
                    } label: {
                        Label("متاتریدر ۵ • دمو و حساب‌های WM/Vittaverse", systemImage: "desktopcomputer")
                    }
                    NavigationLink {
                        NobitexPanel()
                    } label: {
                        Label("نوبیتکس • حساب، موجودی و بازارها", systemImage: "chart.bar.xaxis")
                    }
                }
                Section("ظاهر برنامه") {
                    Picker("تم", selection: $appearance) {
                        Text("مطابق دستگاه").tag("system")
                        Text("کریستال").tag("crystal")
                        Text("روشن").tag("light")
                        Text("تاریک").tag("dark")
                    }
                    .pickerStyle(.segmented)
                }
                Section("نوار قیمت پایین واچ‌لیست") {
                    Picker("حالت نمایش", selection: $bottomTickerMode) {
                        ForEach(WatchlistViewModel.BottomTickerMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                    if bottomTickerMode == WatchlistViewModel.BottomTickerMode.custom.rawValue {
                        Picker("نماد پین‌شده", selection: $customPinnedSymbolID) {
                            ForEach(selectableBottomTickerSymbols) { symbol in
                                Text(symbol.ticker).tag(symbol.id)
                            }
                        }
                    }
                }
                Section("ژورنال آنلاین فوروارد تست") {
                    SecureField("کلید ژورنال آنلاین", text: $forwardToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .environment(\.layoutDirection, .leftToRight)
                    Button("ذخیره کلید") {
                        Task {
                            do {
                                let token = forwardToken.trimmingCharacters(in: .whitespacesAndNewlines)
                                try ForwardCredentials.validate(token)
                                _ = try await ForwardServerClient.list(baseURL: ForwardServerAddress.cloud, token: token)
                                try ForwardCredentials.save(token, for: ForwardServerAddress.cloud)
                                forwardToken = ""
                                forwardSettingsError = nil
                                journalCredentialRevision += 1
                            } catch {
                                forwardSettingsError = error.localizedDescription
                            }
                        }
                    }
                    if let forwardSettingsError { Text(forwardSettingsError).foregroundStyle(.red) }
                    Text("کلید ژورنال را یک‌بار وارد کنید. برنامه ژورنال را هنگام باز شدن از سرور می‌خواند.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("وضعیت اتصال و کش") {
                    connectionRow(
                        title: "سرور سیگنال",
                        isOK: vm.errorMessage == nil && vm.lastUpdated != nil,
                        detail: vm.errorMessage != nil ? "خطای اتصال" : (vm.lastUpdated.map { $0.formatted(date: .omitted, time: .shortened) } ?? "در حال دریافت…")
                    )
                    connectionRow(
                        title: "WebSocket بایننس",
                        isOK: wsConnection.isWebSocketLive,
                        detail: wsConnection.isWebSocketLive ? "متصل (زنده)" : "حالت REST"
                    )
                    connectionRow(
                        title: "ژورنال فوروارد تست",
                        isOK: vm.tradeStore.serverSyncError == nil && vm.tradeStore.lastServerSync != nil,
                        detail: vm.tradeStore.serverSyncError != nil ? "خطای همگام‌سازی" : (vm.tradeStore.lastServerSync.map { $0.formatted(date: .omitted, time: .shortened) } ?? "بررسی نشده")
                    )
                    LabeledContent("حجم کش دیسک") {
                        Text(cacheSizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Button("پاک‌سازی کش تصاویر و کندل‌ها", role: .destructive) {
                        SignalChartCache.shared.clearCache()
                        CandleFeed.clearCache()
                        MarketDataService.shared.clearCache()
                        URLCache.shared.removeAllCachedResponses()
                        cacheSizeBytes = 0
                        cacheClearedNotice = true
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    }
                    if cacheClearedNotice {
                        Text("کش با موفقیت پاک شد.")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
                Section("درباره برنامه") {
                    LabeledContent("نسخه", value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–"))")
                }
                Section("آدرس سرور Structura (Base URL)") {
                    TextField("https://...", text: $draftBaseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .environment(\.layoutDirection, .leftToRight)
                }
                Section {
                    Button("ذخیره و همگام‌سازی فوری") {
                        vm.updateBaseURL(draftBaseURL)
                        dismiss()
                        Task { await vm.fetchSignals(forceScan: false) }
                    }
                    Button("اسکن مجدد کل بازار روی سرور") {
                        vm.updateBaseURL(draftBaseURL)
                        dismiss()
                        Task { await vm.fetchSignals(forceScan: true) }
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .onAppear {
                if draftBaseURL.isEmpty { draftBaseURL = vm.baseURL }
            }
            .task {
                cacheSizeBytes = await Task.detached(priority: .utility) {
                    SignalChartCache.totalAppCacheBytes()
                }.value
            }
            .navigationTitle("تنظیمات اتصال")
            .preferredColorScheme((appearance == "light" || appearance == "crystal") ? .light : appearance == "dark" ? .dark : nil)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("بستن") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func connectionRow(title: String, isOK: Bool, detail: String) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                Circle()
                    .fill(isOK ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } label: {
            Text(title)
        }
    }
}

// MARK: - Fullscreen Zoomable Chart Viewer

struct FullscreenChartSheet: View {
    let title: String
    private let imageURL: URL?
    private let fallbackSignal: OteSignal?
    private let baseURL: String?
    private let fallbackAnalysis: AnalysisGeometry?
    private let fallbackLevels: TradePositionLevels?
    private let fallbackTrade: ConfirmedTrade?
    @Environment(\.dismiss) private var dismiss

    @State private var image: UIImage?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var resolvedFallbackAnalysis: AnalysisGeometry?
    @State private var showNativeServerFallback = false
    @State private var reloadToken = 0
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    private let minScale: CGFloat = 1.0
    private let maxScale: CGFloat = 5.0

    init(title: String, image: UIImage) {
        self.title = title
        self.imageURL = nil
        self.fallbackSignal = nil
        self.baseURL = nil
        self.fallbackAnalysis = nil
        self.fallbackLevels = nil
        self.fallbackTrade = nil
        _image = State(initialValue: image)
    }

    init(
        title: String,
        imageURL: URL?,
        fallbackSignal: OteSignal? = nil,
        baseURL: String? = nil,
        fallbackAnalysis: AnalysisGeometry? = nil,
        fallbackLevels: TradePositionLevels? = nil,
        fallbackTrade: ConfirmedTrade? = nil
    ) {
        self.title = title
        self.imageURL = imageURL
        self.fallbackSignal = fallbackSignal
        self.baseURL = baseURL
        self.fallbackAnalysis = fallbackAnalysis
        self.fallbackLevels = fallbackLevels
        self.fallbackTrade = fallbackTrade
        _image = State(initialValue: nil)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ZStack {
                    Color.black.ignoresSafeArea()

                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .scaleEffect(scale)
                            .offset(offset)
                            .contentShape(Rectangle())
                            .gesture(
                                MagnifyGesture()
                                    .onChanged { value in
                                        let updated = min(max(lastScale * value.magnification, minScale), maxScale)
                                        scale = updated
                                        if updated <= 1.01 {
                                            offset = .zero
                                            lastOffset = .zero
                                        }
                                    }
                                    .onEnded { _ in
                                        lastScale = scale
                                        if scale <= 1.01 {
                                            resetZoom()
                                        } else {
                                            offset = clampedOffset(offset, in: geometry.size, for: scale)
                                            lastOffset = offset
                                        }
                                    }
                            )
                            .simultaneousGesture(
                                DragGesture()
                                    .onChanged { value in
                                        guard scale > 1.01 else { return }
                                        let proposed = CGSize(
                                            width: lastOffset.width + value.translation.width,
                                            height: lastOffset.height + value.translation.height
                                        )
                                        offset = clampedOffset(proposed, in: geometry.size, for: scale)
                                    }
                                    .onEnded { value in
                                        if scale > 1.01 {
                                            lastOffset = offset
                                        } else if value.translation.height > 100,
                                                  value.translation.height > abs(value.translation.width) * 1.3 {
                                            dismiss()
                                        }
                                    }
                            )
                            .onTapGesture(count: 2) {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    if scale > 1.1 {
                                        scale = 1.0
                                        lastScale = 1.0
                                        offset = .zero
                                        lastOffset = .zero
                                    } else {
                                        scale = 2.5
                                        lastScale = 2.5
                                        offset = .zero
                                        lastOffset = .zero
                                    }
                                }
                            }
                    } else if showNativeServerFallback, let fallbackSignal, let baseURL, !baseURL.isEmpty {
                        VStack(spacing: 10) {
                            LiveChartPanel(
                                baseURL: baseURL,
                                symbol: fallbackSignal.symbol,
                                interval: fallbackSignal.timeframe,
                                overlay: fallbackSignal.chartOverlay,
                                fixedHeight: nil,
                                analysis: resolvedFallbackAnalysis ?? fallbackAnalysis,
                                signal: fallbackSignal,
                                tradeLevels: fallbackLevels,
                                registeredTrade: fallbackTrade,
                                usesServerStyle: true
                            )
                            .padding(.horizontal, 8)

                            Text("سیگنال از لیست زنده OTE سرور خارج شد · نمایش نمای سرور با آخرین ساختار تحلیل و کندل‌های زنده")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.12), in: Capsule())
                        }
                        .padding(.vertical, 12)
                    } else if isLoading {
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(1.15)
                            Text("در حال دریافت تصویر سرور...")
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.title2)
                                .foregroundStyle(.orange)
                            Text(errorMessage ?? "تصویر این سیگنال از سرور در دسترس نیست.")
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.88))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                            if imageURL != nil {
                                Button("تلاش دوباره") {
                                    reloadToken += 1
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.blue)
                            }
                        }
                    }
                }
                .clipped()
                .overlay(alignment: .bottom) {
                    if image != nil {
                        Text(scale > 1.05
                             ? String(format: "بزرگ‌نمایی %.1fx · دوبار ضربه برای بازگشت", scale)
                             : "با دو انگشت زوم کنید یا دوبار ضربه بزنید")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.65), in: Capsule())
                            .padding(.bottom, 18)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.85), for: .navigationBar)
            .toolbar {
                if image != nil, scale > 1.05 {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("بازنشانی") {
                            resetZoom()
                        }
                        .foregroundStyle(.white)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("بستن") {
                        dismiss()
                    }
                    .foregroundStyle(.white)
                }
            }
            .task(id: "\(imageURL?.absoluteString ?? "local")|\(reloadToken)") {
                guard image == nil else { return }
                guard let url = imageURL else {
                    await activateNativeFallbackIfPossible()
                    return
                }
                isLoading = true
                errorMessage = nil
                showNativeServerFallback = false
                defer { isLoading = false }
                do {
                    let loaded = try await SignalChartCache.shared.image(for: url, requireWide: false)
                    guard !Task.isCancelled else { return }
                    image = loaded
                } catch {
                    guard !Task.isCancelled else { return }
                    if await activateNativeFallbackIfPossible() {
                        return
                    }
                    errorMessage = (error as? SignalChartCache.ImageError)?.errorDescription
                        ?? "دریافت تصویر از سرور ناموفق بود."
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
    }

    @discardableResult
    private func activateNativeFallbackIfPossible() async -> Bool {
        guard let fallbackSignal, let baseURL, !baseURL.isEmpty else { return false }
        if fallbackAnalysis == nil,
           let known = await SignalAnalysisService.lastKnownLive(baseURL: baseURL, signalID: fallbackSignal.id, wide: false) {
            resolvedFallbackAnalysis = known.signal.geometry
        } else {
            resolvedFallbackAnalysis = fallbackAnalysis
        }
        showNativeServerFallback = true
        return true
    }

    private func resetZoom() {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            scale = 1.0
            lastScale = 1.0
            offset = .zero
            lastOffset = .zero
        }
    }

    private func clampedOffset(_ proposed: CGSize, in size: CGSize, for currentScale: CGFloat) -> CGSize {
        let maxX = max(0, (size.width * (currentScale - 1)) / 2)
        let maxY = max(0, (size.height * (currentScale - 1)) / 2)
        return CGSize(
            width: min(max(proposed.width, -maxX), maxX),
            height: min(max(proposed.height, -maxY), maxY)
        )
    }
}

// MARK: - In-App Live Chart Browser

struct SafariWebView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let vc = SFSafariViewController(url: url)
        vc.dismissButtonStyle = .close
        return vc
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

#Preview {
    ContentView()
}

private struct SignalListGuide: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selectedPin: Int = 1

    private struct PinNote: Identifiable {
        let id: Int
        let numeral: String
        let title: String
        let summary: String
        let color: Color
    }

    private let pinNotes: [PinNote] = [
        PinNote(id: 1, numeral: "۱", title: "نوار رنگی و ستاره", summary: "اولویت و نوع تأیید ردیف را در یک نگاه نشان می‌دهد", color: SignalPalette.amber),
        PinNote(id: 2, numeral: "۲", title: "تایم‌فریم و جهت", summary: "تایم‌فریم چارت و جهت معامله (لانگ / شورت)", color: SignalPalette.blue),
        PinNote(id: 3, numeral: "۳", title: "قیمت و درصد OTE", summary: "قیمت لحظه‌ای و عمق اصلاح داخل محدوده OTE", color: .primary),
        PinNote(id: 4, numeral: "۴", title: "امتیاز شواهد (۱/۳)", summary: "تعداد تأییدهای فعال از کل شواهد بررسی‌شده", color: SignalPalette.teal),
        PinNote(id: 5, numeral: "۵", title: "هانت، جفت و BTC", summary: "✓ تأیید  ·  ↺✓ هانت برگشت  ·  × خلاف  ·  … انتظار", color: SignalPalette.green)
    ]

    private func pinBadge(_ number: Int, color: Color) -> some View {
        let isSelected = selectedPin == number
        let numeral = pinNotes.first(where: { $0.id == number })?.numeral ?? "\(number)"
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { selectedPin = number }
        } label: {
            Text(numeral)
                .font(.system(size: 10.5, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 19, height: 19)
                .background(color, in: Circle())
                .overlay(Circle().stroke(.white, lineWidth: isSelected ? 2 : 1))
                .shadow(color: color.opacity(isSelected ? 0.55 : 0.25), radius: isSelected ? 4 : 1.5, y: 1)
                .scaleEffect(isSelected ? 1.15 : 1.0)
        }
        .buttonStyle(.plain)
    }

    private func highlightStroke(_ pin: Int, color: Color) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(selectedPin == pin ? color : .clear, lineWidth: 1.6)
            .padding(-3)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 1. Visual Annotated Sample Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("کالبدشکافی کارت سیگنال", systemImage: "viewfinder")
                                .font(.subheadline.bold())
                            Spacer()
                            Text("روی شماره‌ها بزنید")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        // Miniature real-looking signal card with numbered pins
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(SignalPalette.amber)
                                .frame(width: 4)
                                .padding(.vertical, 2)
                                .overlay(alignment: .top) {
                                    pinBadge(1, color: SignalPalette.amber)
                                        .offset(x: 4, y: -10)
                                }

                            VStack(alignment: .leading, spacing: 8) {
                                // Row 1
                                HStack(spacing: 6) {
                                    GoldenStarIcon(size: 15)
                                    Text(verbatim: "XLM/USDT")
                                        .font(.system(size: 15.5, weight: .bold, design: .monospaced))
                                        .environment(\.layoutDirection, .leftToRight)

                                    HStack(spacing: 4) {
                                        Text(verbatim: "5m")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 2)
                                            .background(SignalPalette.blueBg, in: RoundedRectangle(cornerRadius: 5))
                                            .foregroundStyle(SignalPalette.blue)
                                        Text("شورت")
                                            .font(.system(size: 10, weight: .bold))
                                            .padding(.horizontal, 6.5)
                                            .padding(.vertical, 2)
                                            .background(SignalPalette.redBg, in: Capsule())
                                            .foregroundStyle(SignalPalette.red)
                                    }
                                    .overlay(highlightStroke(2, color: SignalPalette.blue))
                                    .overlay(alignment: .top) {
                                        pinBadge(2, color: SignalPalette.blue)
                                            .offset(y: -14)
                                    }

                                    Spacer(minLength: 4)

                                    Text(verbatim: "0.1558")
                                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                                        .environment(\.layoutDirection, .leftToRight)
                                        .overlay(highlightStroke(3, color: .primary))
                                        .overlay(alignment: .top) {
                                            pinBadge(3, color: Color(.label))
                                                .offset(y: -14)
                                        }
                                }

                                // Row 2
                                HStack(spacing: 6) {
                                    HStack(spacing: 3) {
                                        Image(systemName: "star.fill")
                                            .font(.system(size: 8))
                                        Text(verbatim: "BTC + USD")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    }
                                    .foregroundStyle(SignalPalette.amber)
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 2)
                                    .background(SignalPalette.amberBg, in: Capsule())
                                    .overlay(Capsule().stroke(SignalPalette.amberBorder, lineWidth: 0.7))
                                    .environment(\.layoutDirection, .leftToRight)

                                    Text(verbatim: "OTE BOS 5 · 75%")
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .environment(\.layoutDirection, .leftToRight)

                                    Spacer()

                                    Text("۲د پیش")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }

                                Rectangle()
                                    .fill(Color(.separator).opacity(0.18))
                                    .frame(height: 0.6)

                                // Row 3: Evidence strip
                                HStack(spacing: 5) {
                                    Text(verbatim: "2/3")
                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(SignalPalette.green)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 2)
                                        .background(SignalPalette.greenBg, in: Capsule())
                                        .overlay(Capsule().stroke(SignalPalette.greenBorder, lineWidth: 0.6))
                                        .overlay(highlightStroke(4, color: SignalPalette.teal))
                                        .overlay(alignment: .bottom) {
                                            pinBadge(4, color: SignalPalette.teal)
                                                .offset(y: 14)
                                        }

                                    HStack(spacing: 4) {
                                        guideChip("هانت ↺✓", fg: SignalPalette.green, bg: SignalPalette.greenBg, border: SignalPalette.greenBorder)
                                        guideChip("جفت BTC ✓", fg: SignalPalette.green, bg: SignalPalette.greenBg, border: SignalPalette.greenBorder)
                                        guideChip("BTC —", fg: SignalPalette.neutral, bg: SignalPalette.neutralBg, border: SignalPalette.neutralBorder)
                                    }
                                    .overlay(highlightStroke(5, color: SignalPalette.green))
                                    .overlay(alignment: .bottom) {
                                        pinBadge(5, color: SignalPalette.green)
                                            .offset(y: 14)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .padding(.vertical, 16)
                        .padding(.horizontal, 12)
                        .background(SignalPalette.amberBg.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(SignalPalette.amberBorder, lineWidth: 0.9)
                        )
                        .padding(.vertical, 4)

                        // Numbered 1-line explanations (tappable)
                        VStack(spacing: 5) {
                            ForEach(pinNotes) { note in
                                let active = selectedPin == note.id
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) { selectedPin = note.id }
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(note.numeral)
                                            .font(.system(size: 11, weight: .heavy))
                                            .foregroundStyle(.white)
                                            .frame(width: 20, height: 20)
                                            .background(note.color, in: Circle())
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(note.title)
                                                .font(.caption.bold())
                                                .foregroundStyle(.primary)
                                            Text(note.summary)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(
                                        active ? note.color.opacity(0.11) : Color(.secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .stroke(active ? note.color.opacity(0.55) : Color(.separator).opacity(0.2), lineWidth: active ? 1 : 0.6)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // 2. Visual Row Colors Legend
                    VStack(alignment: .leading, spacing: 8) {
                        Label("رنگ ردیف‌ها", systemImage: "paintpalette")
                            .font(.subheadline.bold())

                        VStack(spacing: 7) {
                            colorSwatchRow(
                                accent: SignalPalette.amber,
                                bg: SignalPalette.amberBg.opacity(0.42),
                                border: SignalPalette.amberBorder,
                                icon: "star.fill",
                                title: "طلایی ★",
                                subtitle: "جفت هم‌جهت + قدرت موج اصلی بیشتر در هر دو چارت"
                            )
                            colorSwatchRow(
                                accent: SignalPalette.teal,
                                bg: SignalPalette.tealBg.opacity(0.30),
                                border: SignalPalette.tealBorder,
                                icon: "checkmark.circle.fill",
                                title: "سبزآبی",
                                subtitle: "جفت هم‌جهت فعال (بدون همهٔ شرط‌های طلایی)"
                            )
                            colorSwatchRow(
                                accent: SignalPalette.green,
                                bg: SignalPalette.greenBg.opacity(0.28),
                                border: SignalPalette.greenBorder,
                                icon: "arrow.uturn.down.circle.fill",
                                title: "سبز · ↺✓",
                                subtitle: "هانت برگشت (شدو از مبدأ رد شده و به OTE برگشته)"
                            )
                        }
                    }

                    // 3. Visual Priority Flow
                    VStack(alignment: .leading, spacing: 8) {
                        Label("ترتیب چینش از بالا به پایین", systemImage: "arrow.up.arrow.down")
                            .font(.subheadline.bold())

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                priorityStep("۱", "هانت ↺✓", SignalPalette.green)
                                Image(systemName: "chevron.left")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.tertiary)
                                priorityStep("۲", "طلایی ★", SignalPalette.amber)
                                Image(systemName: "chevron.left")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.tertiary)
                                priorityStep("۳", "جفت قوی", SignalPalette.teal)
                                Image(systemName: "chevron.left")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.tertiary)
                                priorityStep("۴", "جدیدترین", SignalPalette.blue)
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    // 4. Visual Wave Power Comparison
                    VStack(alignment: .leading, spacing: 8) {
                        Label("قدرت موج روی چارت", systemImage: "waveform.path.ecg")
                            .font(.subheadline.bold())

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Text("موج اصلی")
                                    .font(.caption2.bold())
                                    .foregroundStyle(SignalPalette.green)
                                    .frame(width: 58, alignment: .leading)
                                GeometryReader { geo in
                                    Capsule()
                                        .fill(SignalPalette.green.opacity(0.85))
                                        .frame(width: geo.size.width * 0.82, height: 8)
                                        .frame(maxHeight: .infinity, alignment: .center)
                                }
                                .frame(height: 14)
                                Text(verbatim: "1.4")
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(SignalPalette.green)
                            }

                            HStack(spacing: 10) {
                                Text("اصلاح")
                                    .font(.caption2.bold())
                                    .foregroundStyle(SignalPalette.orange)
                                    .frame(width: 58, alignment: .leading)
                                GeometryReader { geo in
                                    Capsule()
                                        .fill(SignalPalette.orange.opacity(0.85))
                                        .frame(width: geo.size.width * 0.24, height: 8)
                                        .frame(maxHeight: .infinity, alignment: .center)
                                }
                                .frame(height: 14)
                                Text(verbatim: "0.2")
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(SignalPalette.orange)
                            }

                            Text("عدد بزرگ‌تر = حرکت قوی‌تر و روان‌تر نسبت به نوسان عادی (درصد نیست)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color(.separator).opacity(0.22), lineWidth: 0.7))
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("راهنمای سیگنال‌ها")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("بستن") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func guideChip(_ text: String, fg: Color, bg: Color, border: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(bg, in: Capsule())
            .overlay(Capsule().stroke(border, lineWidth: 0.6))
    }

    private func colorSwatchRow(accent: Color, bg: Color, border: Color, icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(accent)
                .frame(width: 4, height: 32)
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(accent)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.bold())
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(bg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(border, lineWidth: 0.75))
    }

    private func priorityStep(_ num: String, _ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text(num)
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 17, height: 17)
                .background(color, in: Circle())
            Text(title)
                .font(.caption2.bold())
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 0.7))
    }
}
