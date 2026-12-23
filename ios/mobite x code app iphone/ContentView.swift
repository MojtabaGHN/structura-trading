
import SwiftUI
import UserNotifications
import Combine
import SafariServices
// MARK: - Models

struct SignalsResponse: Codable {
    let snapshotVersion: Int?
    let ok: Bool
    let updatedAt: Double?
    let count: Int?
    let signals: [OteSignal]?
    let error: String?
}

struct SignalsFeedResponse: Codable {
    let ok: Bool
    let snapshotVersion: Int?
    let notModified: Bool?
    let updatedAtMs: Double?
    let lastScanAtMs: Double?
    let isScanning: Bool?
    let items: [OteSignal]?
    let error: String?
}

struct FeedTelegramMeta: Codable, Hashable {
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

    private static func formatPrice(_ value: Double, category: String? = nil) -> String {
        if let cat = category?.lowercased(), ["iran_stocks", "iran_stock", "bourse", "tse"].contains(cat) {
            return value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.automatic).precision(.fractionLength(0)))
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

struct SignalMarketWitness: Codable, Hashable {
    let symbol: String
    let status: String
    let direction: String?
}

struct SignalConfluence: Codable, Hashable {
    let pairSymbol: String?
    let pairTicker: String?
    let relation: String?
    let status: String?
    let pairOteLabel: String?
    let pairDirection: String?
    let pairRetracementPct: Double?
    let shortTag: String?
    let marketSummaryFa: String?
    let alignedLeaders: Int?
    let totalLeaders: Int?
    let marketWitnesses: [SignalMarketWitness]?
    let noteFa: String?
}

struct SignalClassification: Codable, Hashable {
    let id: String
    let name: String
    let nameFa: String?
    let family: String
    let subtype: String?
    let scope: String?
    let version: String
    let classificationMode: String?
}

struct SignalReason: Codable, Hashable {
    let summary: String?
    let codes: [String]?
}

struct OteSignal: Codable, Identifiable, Hashable {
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

    var isBuy: Bool { direction == "bullish" }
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
    var displayPriceText: String? {
        if let priceFormatted, !priceFormatted.isEmpty {
            return isIranStock && !priceFormatted.contains("ریال") ? "\(priceFormatted) ریال" : priceFormatted
        }
        if isIranStock {
            return price.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.automatic).precision(.fractionLength(0))) + " ریال"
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
    var isStrongWitness: Bool { confluence?.status == "strong_ote" }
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
    case alerts = "اعلان‌ها"
    case pending = "در انتظار"
    case confirm = "تأیید شده"
    case reject = "رد شده"
    case all = "همه"

    var id: String { rawValue }
}

// MARK: - ViewModel

@MainActor
final class SignalsViewModel: ObservableObject {
    static let syncIntervalSeconds = 5
    private static let alertsRefreshIntervalSeconds: TimeInterval = 30
    private static let defaultBaseURL = "https://remix-remix-structura-6724.ai.studio"

    @AppStorage("structura_base_url") var baseURL: String = SignalsViewModel.defaultBaseURL

    @Published var signals: [OteSignal] = []
    @Published private(set) var marketCounts = MarketSignalCounts(signals: [])
    @Published var telegramAlerts: [TelegramSignalAlert] = []
    @Published var isLoading = false
    @Published var isLoadingAlerts = false
    @Published var isServerScanning = false
    @Published var isSubmitting = false
    @Published var errorMessage: String?
    @Published var alertsError: String?
    @Published var statusMessage: String?
    @Published var listSyncWarning: String?
    @Published var lastUpdated: Date?
    @Published var alertsLastUpdated: Date?
    @Published var selectedFilter: SignalFilter = .all
    @Published var selectedMarketGroup: MarketSignalCounts.Group? = nil
    @Published var searchText: String = ""
    let tradeStore = TradeStore()

    private var isFetchInFlight = false
    private var isAlertsFetchInFlight = false
    private var lastAlertsFetchAttempt: Date?
    private var lastSnapshotVersion: Int?
    private var hasSyncedLiveFeed = false
    private var signalDecisionRevision = 0
    private var statusDismissTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?

    private static let networkSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 50
        config.waitsForConnectivity = true
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private struct CachedSignalsPayload: Codable {
        let baseURL: String
        let snapshotVersion: Int?
        let lastUpdatedMs: Double?
        let signals: [OteSignal]
    }

    private struct CachedAlertsPayload: Codable {
        let lastUpdatedMs: Double?
        let alerts: [TelegramSignalAlert]
    }

    private static var cacheDirectory: URL {
        URL.cachesDirectory.appending(path: "StructuraCache", directoryHint: .isDirectory)
    }

    private static var signalsCacheURL: URL {
        cacheDirectory.appending(path: "signals_feed_v1.json")
    }

    private static var alertsCacheURL: URL {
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
        loadCachedState()
    }

    private func applySignals(_ updated: [OteSignal]) {
        guard signals != updated else { return }
        signals = updated
        marketCounts = MarketSignalCounts(signals: updated)
    }

    private func scheduleTopSignalPrefetch() {
        let baseURL = cleanedBaseURL
        guard !baseURL.isEmpty else { return }
        let candidates = Array(
            signals
                .filter { effectiveDecision(for: $0) != "reject" }
                .prefix(4)
        )
        guard !candidates.isEmpty else { return }
        prefetchTask?.cancel()
        prefetchTask = Task(priority: .utility) {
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
                    }
                }
            }
        }
    }

    private func loadCachedState() {
        if let data = try? Data(contentsOf: Self.signalsCacheURL),
           let cached = try? JSONDecoder().decode(CachedSignalsPayload.self, from: data),
           cached.baseURL == cleanedBaseURL, !cached.signals.isEmpty {
            applySignals(cached.signals)
            lastSnapshotVersion = cached.snapshotVersion
            if let ms = cached.lastUpdatedMs {
                lastUpdated = Date(timeIntervalSince1970: ms / 1000.0)
            }
        }
        if let data = try? Data(contentsOf: Self.alertsCacheURL),
           let cached = try? JSONDecoder().decode(CachedAlertsPayload.self, from: data),
           !cached.alerts.isEmpty {
            telegramAlerts = cached.alerts
            if let ms = cached.lastUpdatedMs {
                alertsLastUpdated = Date(timeIntervalSince1970: ms / 1000.0)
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
        guard let data = try? JSONEncoder().encode(payload) else { return }
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    private func persistAlertsCache(updatedAtMs: Double?) {
        let payload = CachedAlertsPayload(lastUpdatedMs: updatedAtMs, alerts: telegramAlerts)
        let url = Self.alertsCacheURL
        guard let data = try? JSONEncoder().encode(payload) else { return }
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    var cleanedBaseURL: String {
        Self.normalizeBaseURL(baseURL)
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
        if signal.decision == "confirm" || tradeStore.trades.contains(where: { $0.signalId == signal.id }) {
            return "confirm"
        }
        return signal.decision
    }

    private func matchesSearch(_ signal: OteSignal, query: String) -> Bool {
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
        return fields.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    var filteredSignals: [OteSignal] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [OteSignal]
        switch selectedFilter {
        case .alerts, .all: filtered = signals
        case .pending: filtered = signals.filter { effectiveDecision(for: $0) == "pending" }
        case .confirm: filtered = signals.filter { effectiveDecision(for: $0) == "confirm" }
        case .reject: filtered = signals.filter { effectiveDecision(for: $0) == "reject" }
        }
        let marketFiltered = selectedMarketGroup == nil ? filtered : filtered.filter { $0.marketGroup == selectedMarketGroup }
        let searched = query.isEmpty ? marketFiltered : marketFiltered.filter { matchesSearch($0, query: query) }
        return searched.enumerated().sorted { left, right in
            let leftStrong = left.element.hasStrongAlignedPair
            let rightStrong = right.element.hasStrongAlignedPair
            if leftStrong != rightStrong { return leftStrong }
            let leftTime = left.element.arrivedTimestampMs.flatMap { $0.isFinite ? $0 : nil } ?? -.infinity
            let rightTime = right.element.arrivedTimestampMs.flatMap { $0.isFinite ? $0 : nil } ?? -.infinity
            if leftTime != rightTime { return leftTime > rightTime }
            return left.offset < right.offset
        }.map(\.element)
    }

    var filteredTelegramAlerts: [TelegramSignalAlert] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let marketFiltered = selectedMarketGroup == nil ? telegramAlerts : telegramAlerts.filter { $0.snapshot.marketGroup == selectedMarketGroup }
        let searched = query.isEmpty
            ? marketFiltered
            : marketFiltered.filter { matchesSearch($0.snapshot, query: query) }
        return searched.sorted { $0.alertedAtMs > $1.alertedAtMs }
    }

    func liveSignal(for alert: TelegramSignalAlert) -> OteSignal? {
        signals.first { sig in
            sig.id == alert.snapshot.id
                || (sig.dedupeKey != nil && sig.dedupeKey == alert.stableZoneId)
                || (sig.dedupeKey != nil && sig.dedupeKey == alert.snapshot.dedupeKey)
        }
    }

    func count(for filter: SignalFilter) -> Int {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if filter == .alerts {
            let marketFiltered = selectedMarketGroup == nil ? telegramAlerts : telegramAlerts.filter { $0.snapshot.marketGroup == selectedMarketGroup }
            return query.isEmpty
                ? marketFiltered.count
                : marketFiltered.filter { matchesSearch($0.snapshot, query: query) }.count
        }
        let base: [OteSignal]
        switch filter {
        case .alerts, .all: base = signals
        case .pending: base = signals.filter { effectiveDecision(for: $0) == "pending" }
        case .confirm: base = signals.filter { effectiveDecision(for: $0) == "confirm" }
        case .reject: base = signals.filter { effectiveDecision(for: $0) == "reject" }
        }
        let marketFiltered = selectedMarketGroup == nil ? base : base.filter { $0.marketGroup == selectedMarketGroup }
        return query.isEmpty ? marketFiltered.count : marketFiltered.filter { matchesSearch($0, query: query) }.count
    }

    func fetchTelegramAlerts(force: Bool = false) async {
        guard !isAlertsFetchInFlight else { return }
        if !force, let last = lastAlertsFetchAttempt,
           Date().timeIntervalSince(last) < Self.alertsRefreshIntervalSeconds,
           alertsError == nil {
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
                return
            }
            let incoming = try await ForwardServerClient.listAlerts(baseURL: ForwardServerAddress.cloud, token: token)
            if Task.isCancelled { return }
            if telegramAlerts != incoming { telegramAlerts = incoming }
            if alertsError != nil { alertsError = nil }
            let now = Date()
            alertsLastUpdated = now
            persistAlertsCache(updatedAtMs: now.timeIntervalSince1970 * 1000.0)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            alertsError = error.localizedDescription
        }
    }

    private func fetchWithRetry(_ request: URLRequest, retries: Int = 2) async throws -> (Data, HTTPURLResponse) {
        var lastError: Error = URLError(.cannotConnectToHost)
        let delaysMs = [600, 1400]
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
                    lastError = URLError(.badServerResponse)
                    continue
                }
                return (data, http)
            } catch let error as CancellationError {
                throw error
            } catch let urlError as URLError where urlError.code == .cancelled {
                throw urlError
            } catch let urlError as URLError where attempt < retries && (
                urlError.code == .timedOut ||
                urlError.code == .networkConnectionLost ||
                urlError.code == .cannotConnectToHost ||
                urlError.code == .cannotFindHost ||
                urlError.code == .dnsLookupFailed ||
                urlError.code == .notConnectedToInternet
            ) {
                lastError = urlError
                continue
            } catch {
                throw error
            }
        }
        throw lastError
    }

    func fetchSignals(forceScan: Bool = false) async {
        guard !isFetchInFlight else { return }
        guard !cleanedBaseURL.isEmpty else {
            errorMessage = "آدرس سرور (Base URL) را در تنظیمات وارد کنید."
            return
        }

        isFetchInFlight = true
        let requestedRevision = signalDecisionRevision
        if signals.isEmpty { isLoading = true }
        defer {
            if isLoading { isLoading = false }
            isFetchInFlight = false
        }

        let cacheBust = Int64(Date().timeIntervalSince1970 * 1000)
        var feedQuery = "_t=\(cacheBust)"
        if forceScan {
            feedQuery += "&refresh=1"
        } else if hasSyncedLiveFeed, !signals.isEmpty, let version = lastSnapshotVersion {
            feedQuery += "&sinceVersion=\(version)"
        }

        guard let feedURL = URL(string: "\(cleanedBaseURL)/api/v1/signals/feed?\(feedQuery)") else {
            errorMessage = "آدرس سرور معتبر نیست."
            return
        }

        var feedRequest = URLRequest(url: feedURL)
        feedRequest.timeoutInterval = forceScan ? 150 : 25
        feedRequest.cachePolicy = .reloadIgnoringLocalCacheData
        feedRequest.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        feedRequest.setValue("no-cache", forHTTPHeaderField: "Pragma")

        do {
            let (data, http) = try await fetchWithRetry(feedRequest, retries: forceScan ? 1 : 2)
            if Task.isCancelled { return }

            if (200...299).contains(http.statusCode) {
                let decoded = try JSONDecoder().decode(SignalsFeedResponse.self, from: data)
                guard decoded.ok else {
                    errorMessage = decoded.error ?? "خطا در دریافت لیست سیگنال‌ها"
                    return
                }

                let scanning = decoded.isScanning ?? false
                if isServerScanning != scanning { isServerScanning = scanning }

                guard requestedRevision == signalDecisionRevision else { return }

                let tsMs = decoded.lastScanAtMs ?? decoded.updatedAtMs
                if decoded.notModified == true {
                    if let version = decoded.snapshotVersion { lastSnapshotVersion = version }
                    if errorMessage != nil { errorMessage = nil }
                    if listSyncWarning != nil { listSyncWarning = nil }
                    if let tsMs {
                        lastUpdated = Date(timeIntervalSince1970: tsMs / 1000.0)
                    } else if lastUpdated == nil {
                        lastUpdated = Date()
                    }
                    return
                }

                if let items = decoded.items {
                    applySignals(items)
                    lastSnapshotVersion = decoded.snapshotVersion
                    hasSyncedLiveFeed = true
                    if errorMessage != nil { errorMessage = nil }
                    if listSyncWarning != nil { listSyncWarning = nil }
                    if let tsMs {
                        lastUpdated = Date(timeIntervalSince1970: tsMs / 1000.0)
                    } else {
                        lastUpdated = Date()
                    }
                    persistSignalsCache(snapshotVersion: decoded.snapshotVersion, updatedAtMs: tsMs ?? Date().timeIntervalSince1970 * 1000.0)
                    scheduleTopSignalPrefetch()
                    return
                }
            } else if http.statusCode != 404 && http.statusCode != 405 {
                errorMessage = "خطای سرور (کد \(http.statusCode)) — مطمئن شوید آدرس سرور در دسترس است."
                return
            }
        } catch let error as CancellationError {
            _ = error
            return
        } catch let urlError as URLError where urlError.code == .cancelled {
            return
        } catch {
            if Task.isCancelled { return }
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
        request.timeoutInterval = forceScan ? 150 : 25
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")

        do {
            let (data, http) = try await fetchWithRetry(request, retries: 1)
            if Task.isCancelled { return }
            guard (200...299).contains(http.statusCode) else {
                errorMessage = "خطای سرور (کد \(http.statusCode)) — مطمئن شوید آدرس سرور در دسترس است."
                return
            }
            let decoded = try JSONDecoder().decode(SignalsResponse.self, from: data)
            guard decoded.ok else {
                errorMessage = decoded.error ?? "خطا در دریافت لیست سیگنال‌ها"
                return
            }
            let incoming = decoded.signals ?? []
            guard requestedRevision == signalDecisionRevision else { return }
            applySignals(incoming)
            lastSnapshotVersion = decoded.snapshotVersion
            if errorMessage != nil { errorMessage = nil }
            if listSyncWarning != nil { listSyncWarning = nil }
            let tsMs = decoded.updatedAt
            if let tsMs {
                lastUpdated = Date(timeIntervalSince1970: tsMs / 1000.0)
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
            if Task.isCancelled { return }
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
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(MainPageSyncResponse.self, from: data) else {
            return nil
        }
        return decoded
    }

    func resetDeletedTradeSignal(_ signalID: String) async -> String? {
        guard !isSubmitting,
              !tradeStore.trades.contains(where: { $0.signalId == signalID }),
              let encoded = signalID.addingPercentEncoding(
                withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))),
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
            let (data, response) = try await URLSession.shared.data(for: request)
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
        guard let encodedId = signal.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(cleanedBaseURL)/api/signals/\(encodedId)/decision") else {
            errorMessage = "ساخت آدرس ارسال تصمیم ناموفق بود."
            return false
        }
        guard !isSubmitting else { return false }
        if decision == "reject", (tradeStore.lastServerSync == nil || effectiveDecision(for: signal) != "pending") { return false }
        if decision == "pending", tradeStore.trades.contains(where: { $0.signalId == signal.id }) { return false }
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

        if decision == "confirm", let plan {
            do {
                try await tradeStore.register(signal: signal, plan: plan, note: note, frozenAnalysis: frozenAnalysis)
            } catch {
                errorMessage = String(localized: "ثبت معامله در ژورنال آنلاین تأیید نشد. دوباره تلاش کنید. \(error.localizedDescription)")
                return false
            }
        }

        let feedback = UIImpactFeedbackGenerator(style: decision == "confirm" ? .medium : .light)
        feedback.impactOccurred()

        do {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(
                DecisionRequest(decision: decision, note: note?.isEmpty == true ? nil : note)
            )

            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                errorMessage = decision == "confirm"
                    ? String(localized: "معامله در ژورنال آنلاین ثبت شد، ولی دریافت پاسخ تأیید سیگنال ناموفق بود (کد \(http.statusCode)).")
                    : "ارسال تصمیم ناموفق بود (کد \(http.statusCode))."
                return false
            }
            let decoded = try JSONDecoder().decode(DecisionResponse.self, from: data)
            if !decoded.ok {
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
                }
                errorMessage = nil
                if decision == "confirm" {
                    if decoded.telegramSent == true {
                        showStatus("سیگنال \(signal.ticker) تأیید و به تلگرام ارسال شد.")
                    } else {
                        showStatus("سیگنال \(signal.ticker) تأیید شد؛ ارسال به تلگرام در حال انجام است.")
                        Task {
                            let (sent, tgError) = await sendConfirmedSignalToTelegram(for: signal, note: note)
                            if sent {
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                                showStatus("سیگنال \(signal.ticker) به تلگرام ارسال شد.")
                            } else {
                                errorMessage = "تأیید ثبت شد، اما ارسال به تلگرام ناموفق بود: \(tgError ?? "خطای نامشخص")"
                            }
                        }
                    }
                }
            }
        } catch {
            errorMessage = decision == "confirm"
                ? String(localized: "معامله در ژورنال آنلاین ثبت شد ولی ارتباط با سرور سیگنال قطع شد. \(error.localizedDescription)")
                : "خطا در ارسال تصمیم: \(error.localizedDescription)"
            return false
        }
        return true
    }

    func resendToTelegram(for signal: OteSignal) async {
        isSubmitting = true
        defer { isSubmitting = false }
        let (sent, tgError) = await sendConfirmedSignalToTelegram(for: signal, note: signal.decisionNote)
        if sent {
            errorMessage = nil
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showStatus("سیگنال \(signal.ticker) به تلگرام ارسال شد.")
        } else {
            errorMessage = "ارسال به تلگرام ناموفق بود: \(tgError ?? "خطای نامشخص")"
        }
    }

    private func sendConfirmedSignalToTelegram(for signal: OteSignal, note: String?) async -> (Bool, String?) {
        guard let url = URL(string: "\(cleanedBaseURL)/api/ote-scanner/notify-hit") else {
            return (false, "آدرس ارسال به تلگرام معتبر نیست.")
        }
        do {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 30
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let cleanedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
            request.httpBody = try JSONEncoder().encode(
                NotifyHitRequest(
                    hitId: signal.id,
                    confirmed: true,
                    note: cleanedNote?.isEmpty == true ? nil : cleanedNote,
                    tradeLevels: tradeStore.trades.first(where: { $0.signalId == signal.id })
                        .map(NotifyHitRequest.TradeLevels.init)
                )
            )
            let (data, response) = try await URLSession.shared.data(for: request)
            let decoded = try? JSONDecoder().decode(NotifyHitResponse.self, from: data)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return (false, decoded?.error ?? "کد خطا \(http.statusCode)")
            }
            if decoded?.ok == false {
                return (false, decoded?.error ?? "خطا در ارسال پیام تلگرام")
            }
            return (true, nil)
        } catch {
            return (false, error.localizedDescription)
        }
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

    var body: some View {
        TimelineView(.everyMinute) { context in
            switch Self.calendar.component(.weekday, from: context.date) {
            case 7:
                Label("کریپتو · شنبه‌ها ممنوع", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
            case 1:
                Label("کریپتو · یکشنبه‌ها احتیاط بیشتر", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            default:
                EmptyView()
            }
        }
        .font(.caption.weight(.semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
    }
}

struct MarketSignalCounts {
    enum Group: Hashable {
        case bitcoin, altBitcoin, altDollar, forex, indices, iranStocks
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
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("جهت سیگنال‌های فعال")
                    .font(.caption.weight(.semibold))
                Spacer()
                if selectedGroup != nil {
                    Button("نمایش همه") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            selectedGroup = nil
                        }
                    }
                    .font(.caption2.weight(.semibold))
                }
            }
            HStack(spacing: 6) {
                group("بیت‌کوین/دلار", .bitcoin)
                group("آلت‌کوین/BTC", .altBitcoin)
                group("آلت‌کوین/دلار", .altDollar)
            }
            HStack(spacing: 6) {
                group("فارکس", .forex)
                group("شاخص‌ها", .indices)
                group("بورس ایران", .iranStocks)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 5)
    }

    private func group(_ title: LocalizedStringKey, _ group: MarketSignalCounts.Group) -> some View {
        let isSelected = selectedGroup == group
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selectedGroup = isSelected ? nil : group
            }
        } label: {
            VStack(alignment: .center, spacing: 2) {
                Text(title).foregroundStyle(isSelected ? Color.accentColor : .secondary)
                HStack(spacing: 6) {
                    Text("خرید \(counts.buy(group))").foregroundStyle(.green)
                    Text("فروش \(counts.sell(group))").foregroundStyle(.red)
                }
            }
            .font(.caption2)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .background(
                isSelected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isSelected ? Color.accentColor.opacity(0.75) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

struct SignalsListView: View {
    @ObservedObject var vm: SignalsViewModel
    @ObservedObject var tradeStore: TradeStore
    @State private var selectedSignal: OteSignal?
    @State private var selectedAlert: TelegramSignalAlert?
    @State private var showSettings = false

    private var isAlertsMode: Bool {
        vm.selectedFilter == .alerts
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                CryptoWeekendReminder()
                if vm.lastUpdated != nil || !vm.signals.isEmpty {
                    MarketSignalSummary(
                        counts: vm.marketCounts,
                        selectedGroup: $vm.selectedMarketGroup
                    )
                }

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
                    }
                }
                .padding(3)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 4)

                // Live Sync Status Bar (every 5s)
                HStack(spacing: 6) {
                    Circle()
                        .fill((isAlertsMode ? vm.alertsError : vm.errorMessage) == nil ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(
                        isAlertsMode
                            ? (vm.isLoadingAlerts && vm.telegramAlerts.isEmpty ? "در حال دریافت اعلان‌ها..." : "تاریخچه اعلان‌های تلگرام")
                            : (vm.isServerScanning
                                ? "سرور در حال اسکن..."
                                : (vm.isLoading && vm.signals.isEmpty ? "در حال همگام‌سازی..." : "سینک زنده (هر ۵ ثانیه)"))
                    )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(vm.selectedFilter.rawValue): \(vm.count(for: vm.selectedFilter))")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                    if let updated = isAlertsMode ? vm.alertsLastUpdated : vm.lastUpdated {
                        Text("· \(updated.formatted(date: .omitted, time: .standard))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 6)

                if !isAlertsMode, let warning = vm.listSyncWarning {
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                        .padding(.bottom, 6)
                }

                if let status = vm.statusMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "paperplane.fill")
                            .foregroundStyle(.green)
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(10)
                    .background(Color.green.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal)
                    .padding(.bottom, 6)
                }

                if let err = isAlertsMode ? vm.alertsError : vm.errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal)
                    .padding(.bottom, 6)
                }

                if isAlertsMode {
                    if vm.isLoadingAlerts && vm.telegramAlerts.isEmpty {
                        Spacer()
                        ProgressView("در حال دریافت اعلان‌های تلگرام...")
                        Spacer()
                    } else if vm.filteredTelegramAlerts.isEmpty {
                        Spacer()
                        ContentUnavailableView(
                            vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "اعلان تلگرامی یافت نشد"
                                : "اعلانی با این نماد پیدا نشد",
                            systemImage: "bell.slash",
                            description: Text("اعلان‌های ارسال‌شده در تلگرام اینجا ذخیره می‌شوند، حتی اگر از ناحیهٔ OTE خارج شوند.")
                        )
                        Spacer()
                    } else {
                        List(vm.filteredTelegramAlerts) { alert in
                            let live = vm.liveSignal(for: alert)
                            let confirmed = tradeStore.trades.contains { $0.signalId == alert.snapshot.id }
                                || (live.map { vm.effectiveDecision(for: $0) == "confirm" } ?? false)
                            TelegramAlertCardRow(
                                alert: alert,
                                liveSignal: live,
                                decision: live.map { vm.effectiveDecision(for: $0) } ?? (confirmed ? "confirm" : nil)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if let live {
                                    selectedSignal = live
                                } else {
                                    selectedAlert = alert
                                }
                            }
                        }
                        .listStyle(.plain)
                        .refreshable {
                            async let signalsTask: () = vm.fetchSignals(forceScan: false)
                            async let alertsTask: () = vm.fetchTelegramAlerts(force: true)
                            _ = await (signalsTask, alertsTask)
                        }
                    }
                } else if vm.isLoading && vm.signals.isEmpty {
                    Spacer()
                    ProgressView("در حال دریافت سیگنال‌های زنده...")
                    Spacer()
                } else if vm.filteredSignals.isEmpty {
                    Spacer()
                    ContentUnavailableView(
                        vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "سیگنالی در این بخش نیست"
                            : "سیگنالی با این نماد پیدا نشد",
                        systemImage: "waveform.path.ecg",
                        description: Text(
                            vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "برای اسکن مجدد صفحه را به پایین بکشید."
                                : "اگر سیگنال از ناحیهٔ OTE خارج شده، تب «اعلان‌ها» را بررسی کنید."
                        )
                    )
                    Spacer()
                } else {
                    List(vm.filteredSignals) { sig in
                        SignalCardRow(signal: sig, decision: vm.effectiveDecision(for: sig))
                            .contentShape(Rectangle())
                            .onTapGesture { selectedSignal = sig }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                if tradeStore.lastServerSync != nil && vm.effectiveDecision(for: sig) == "pending" {
                                    Button {
                                        selectedSignal = sig
                                    } label: {
                                        Label("تأیید", systemImage: "checkmark.circle.fill")
                                    }
                                    .tint(.green)
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                if tradeStore.lastServerSync != nil && vm.effectiveDecision(for: sig) == "pending" {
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
                        await vm.fetchSignals(forceScan: false)
                    }
                }
            }
            .searchable(text: $vm.searchText, prompt: "جست‌وجوی نماد (مثلاً DOGE)")
            .navigationTitle("سیگنال‌های OTE")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: vm.selectedFilter) { _, newValue in
                if newValue == .alerts {
                    Task { await vm.fetchTelegramAlerts(force: false) }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            async let signalsTask: () = vm.fetchSignals(forceScan: false)
                            async let alertsTask: () = vm.fetchTelegramAlerts(force: true)
                            _ = await (signalsTask, alertsTask)
                        }
                    } label: {
                        if (isAlertsMode ? vm.isLoadingAlerts && vm.telegramAlerts.isEmpty : vm.isLoading && vm.signals.isEmpty) {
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
            .sheet(item: $selectedAlert) { alert in
                ExpiredAlertDetailSheet(alert: alert, vm: vm) { live in
                    selectedAlert = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        selectedSignal = live
                    }
                }
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showSettings) {
                SettingsSheet(vm: vm)
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

// MARK: - Root (Tabs: Signals + Live Charts)

struct ContentView: View {
    @StateObject private var vm = SignalsViewModel()
    @AppStorage("forward_cloud_credential_revision") private var journalCredentialRevision = 0
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            SignalsListView(vm: vm, tradeStore: vm.tradeStore)
                .tabItem { Label("سیگنال‌ها", systemImage: "waveform.path.ecg") }
                .tag(0)

            ChartsTabView(vm: vm, isActive: selectedTab == 1)
                .tabItem { Label("چارت", systemImage: "chart.xyaxis.line") }
                .tag(1)

            StrategySettingsView()
                .tabItem { Label("قوانین معامله", systemImage: "slider.horizontal.3") }
                .tag(2)

            TradesJournalView(store: vm.tradeStore, chartBaseURL: vm.cleanedBaseURL) { signalID in
                await vm.resetDeletedTradeSignal(signalID)
            }
                .tabItem { Label("فوروارد تست", systemImage: "list.clipboard") }
                .tag(3)
        }
        .environment(\.layoutDirection, .rightToLeft)
        .task(id: "\(scenePhase == .active)|\(journalCredentialRevision)") {
            guard scenePhase == .active else { return }
            async let journalTask: () = vm.tradeStore.monitor()
            async let alertsTask: () = vm.fetchTelegramAlerts(force: true)
            _ = await (journalTask, alertsTask)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await vm.fetchSignals(forceScan: false)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(SignalsViewModel.syncIntervalSeconds))
                guard !Task.isCancelled else { break }
                await vm.fetchSignals(forceScan: false)
                await vm.fetchTelegramAlerts(force: false)
            }
        }
    }
}

// MARK: - Row Card

struct SignalCardRow: View {
    let signal: OteSignal
    let decision: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Text(signal.ticker)
                        .font(signal.isIranStock ? .headline : .system(.headline, design: .monospaced))
                        .environment(\.layoutDirection, signal.isIranStock ? .rightToLeft : .leftToRight)
                    if signal.isIranStock {
                        Text("بورس")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.teal.opacity(0.16))
                            .foregroundStyle(.teal)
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

                if let ago = signal.relativeArrivalText {
                    Text(ago)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                DecisionBadge(decision: decision)
            }

            HStack(spacing: 8) {
                Label(
                    "\(signal.label) · \(signal.isBuy ? "خرید" : "فروش")",
                    systemImage: signal.isBuy ? "arrow.up.right" : "arrow.down.right"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(signal.isBuy ? .green : .red)

                Spacer()

                if let priceStr = signal.displayPriceText {
                    Text(priceStr)
                        .font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .environment(\.layoutDirection, signal.isIranStock ? .rightToLeft : .leftToRight)
                }
            }

            if let dateText = signal.arrivalDateText {
                Label(dateText, systemImage: "calendar.badge.clock")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                if let grade = signal.grade {
                    Text("رتبه \(grade)")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.12))
                        .foregroundStyle(.blue)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }

                if let imp = signal.impulsePower, let pb = signal.pullbackPower {
                    Text(String(format: "قدرت %.1f > %.1f", imp, pb))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if signal.isStrongWitness, let tag = signal.confluence?.shortTag {
                    Text("🔥 \(tag)")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.16))
                        .foregroundStyle(.green)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                } else if signal.confluence?.status == "conflict", let tag = signal.confluence?.shortTag {
                    Text("⚠️ \(tag)")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.16))
                        .foregroundStyle(.orange)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }

                Spacer()

                if let pct = signal.retracementPct {
                    Text("\(Int(pct.rounded()))%")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            let aligned = signal.confluence?.alignedLeaders ?? 0
            let total = signal.confluence?.totalLeaders ?? 0
            let showMarketBadge = total > 0 && aligned > 0
            let nonStrongStatus = !signal.isStrongWitness ? signal.confluence?.status : nil
            let pairLabel = signal.confluence?.pairTicker ?? signal.confluence?.pairSymbol ?? ""
            let showMulti = signal.hasStrongAlignedPair && signal.hasAlignedBitcoin
            if showMarketBadge || nonStrongStatus == "conflict" || nonStrongStatus == "waiting_ote" || showMulti {
                HStack(spacing: 6) {
                    if showMarketBadge {
                        Text("\(aligned)/\(total) OTE")
                            .font(.caption2.bold().monospacedDigit())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.green.opacity(0.14))
                            .foregroundStyle(.green)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    if nonStrongStatus == "conflict" {
                        Text(pairLabel.isEmpty ? "⚠️ خلاف جفت" : "⚠️ \(pairLabel)")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    } else if nonStrongStatus == "waiting_ote" {
                        Text(pairLabel.isEmpty ? "⏳ جفت" : "⏳ \(pairLabel)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if showMulti {
                        Label("گواه چندگانه", systemImage: "checkmark.seal.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.purple)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }
}

struct DecisionBadge: View {
    let decision: String

    var body: some View {
        let (title, color): (String, Color) = {
            switch decision {
            case "confirm": return ("تأیید شده", .green)
            case "reject": return ("رد شده", .red)
            default: return ("در انتظار", .orange)
            }
        }()

        Text(title)
            .font(.caption2.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

struct TelegramAlertCardRow: View {
    let alert: TelegramSignalAlert
    let liveSignal: OteSignal?
    let decision: String?

    private var signal: OteSignal { alert.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Text(signal.ticker)
                        .font(signal.isIranStock ? .headline : .system(.headline, design: .monospaced))
                        .environment(\.layoutDirection, signal.isIranStock ? .rightToLeft : .leftToRight)
                    if signal.isIranStock {
                        Text("بورس")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.teal.opacity(0.16))
                            .foregroundStyle(.teal)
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
                        .background(Color.green.opacity(0.16))
                        .foregroundStyle(.green)
                        .clipShape(Capsule())
                } else {
                    Text("خارج از OTE")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.15))
                        .foregroundStyle(.secondary)
                        .clipShape(Capsule())
                }
            }

            HStack(spacing: 8) {
                Label(
                    "\(signal.strategy?.name ?? signal.label) · \(signal.isBuy ? "خرید" : "فروش")",
                    systemImage: signal.isBuy ? "arrow.up.right" : "arrow.down.right"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(signal.isBuy ? .green : .red)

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
                if let grade = signal.grade {
                    Text("رتبه \(grade)")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.12))
                        .foregroundStyle(.blue)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }

                if let pairTicker = signal.confluence?.pairTicker ?? signal.confluence?.pairSymbol {
                    Text("🔥 گواه \(pairTicker)")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.16))
                        .foregroundStyle(.green)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }

                Spacer()

                if let pct = signal.retracementPct {
                    Text("\(Int(pct.rounded()))%")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            if alert.isMultiWitness {
                Label(
                    alert.isPromoted ? "ارتقا به گواه چندگانه: بیت‌کوین هم‌جهت در OTE" : "گواه چندگانه: بیت‌کوین هم‌جهت در OTE",
                    systemImage: "checkmark.seal.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.purple)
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
    @State private var showPairChart = false

    private var signal: OteSignal { alert.snapshot }
    private var pairSymbol: String? { signal.confluence?.pairSymbol }
    private var pairTicker: String? { signal.confluence?.pairTicker ?? pairSymbol }
    private var liveMatch: OteSignal? { vm.liveSignal(for: alert) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Header
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(signal.ticker)
                                    .font(signal.isIranStock ? .title2.bold() : .system(.title2, design: .monospaced).bold())
                                    .environment(\.layoutDirection, signal.isIranStock ? .rightToLeft : .leftToRight)
                                if signal.isIranStock {
                                    Text("بورس ایران")
                                        .font(.caption.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(Color.teal.opacity(0.16))
                                        .foregroundStyle(.teal)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                Text(signal.tfLabel)
                                    .font(.subheadline.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.secondary.opacity(0.16))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                            if let fa = signal.faName {
                                Text(fa)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text("اعلان تلگرام: \(alert.alertDateText) · \(alert.relativeAlertText)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if liveMatch != nil {
                            Text("فعال در OTE")
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.green.opacity(0.16))
                                .foregroundStyle(.green)
                                .clipShape(Capsule())
                        } else {
                            Text("خارج از OTE")
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.15))
                                .foregroundStyle(.secondary)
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
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(.orange)
                            Text("این سیگنال در تلگرام اعلان شده ولی قیمت در آخرین اسکن از ناحیهٔ OTE خارج شده است. مشخصات لحظهٔ اعلان و چارت زندهٔ فعلی در زیر نمایش داده می‌شود.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    // Pair chart switcher + live interactive chart
                    if let pairTicker, pairSymbol != nil {
                        Picker("نماد چارت", selection: $showPairChart) {
                            Text(signal.ticker).tag(false)
                            Text("گواه \(pairTicker)").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }

                    let chartSymbol = (showPairChart ? pairSymbol : nil) ?? signal.symbol
                    LiveChartPanel(
                        baseURL: vm.cleanedBaseURL,
                        symbol: chartSymbol,
                        interval: signal.timeframe,
                        overlay: showPairChart ? nil : signal.chartOverlay,
                        fixedHeight: 330,
                        signal: showPairChart ? nil : signal
                    )
                    .id("\(chartSymbol)|\(signal.timeframe)")

                    // Snapshot details at alert time
                    VStack(alignment: .leading, spacing: 10) {
                        Text("مشخصات لحظهٔ اعلان")
                            .font(.subheadline.bold())

                        infoRow("استراتژی", signal.strategy?.nameFa ?? signal.strategy?.name ?? signal.label)
                        infoRow("جهت", signal.isBuy ? "خرید (صعودی)" : "فروش (نزولی)", valueColor: signal.isBuy ? .green : .red)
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

    var body: some View {
        let original = initialSignals[selectedIndex]
        let signal = vm.signals.first(where: { $0.id == original.id }) ?? original
        SignalDetailSheet(
            signal: signal,
            vm: vm,
            tradeStore: vm.tradeStore,
            hasPrevious: selectedIndex > 0,
            hasNext: selectedIndex + 1 < initialSignals.count,
            previous: { selectedIndex -= 1 },
            next: { selectedIndex += 1 }
        )
        .id(signal.id)
        .task(id: selectedIndex) {
            let nextIndex = selectedIndex + 1
            guard initialSignals.indices.contains(nextIndex) else { return }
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
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 40
        config.waitsForConnectivity = true
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private init() {
        entries.countLimit = 12
        entries.totalCostLimit = 12 * 1024 * 1024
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

    func image(for url: URL, requireWide: Bool = false) async throws -> UIImage {
        if let entry = entries.object(forKey: url as NSURL),
           Date().timeIntervalSince(entry.storedAt) >= 0,
           Date().timeIntervalSince(entry.storedAt) < 15 {
            return entry.image
        }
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
                urlError.code == .timedOut ||
                urlError.code == .networkConnectionLost ||
                urlError.code == .cannotConnectToHost
            ) {
                continue
            }
        }
        guard let data, !Task.isCancelled, let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        if http.statusCode == 404 {
            throw ImageError.signalExpired
        }
        if http.statusCode == 422,
           let detail = try? JSONDecoder().decode(ServerError.self, from: data),
           detail.insufficientHistory == true { throw ImageError.insufficientHistory }
        guard (200...299).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        if requireWide && http.value(forHTTPHeaderField: "X-Chart-Zoom")?.lowercased() != "out" {
            throw ImageError.wideUnavailable
        }
        guard let image = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? data.count
        entries.setObject(Entry(image: image), forKey: url as NSURL, cost: cost)
        return image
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
    @State private var confirmError: String?
    @State private var showCancelConfirmation = false
    @State private var isCancellingConfirmation = false
    @State private var showFullscreenChart = false
    @State private var showPairedChart = false
    @State private var showChartComparison = false
    @State private var comparisonVisibleBars = 180.0
    @State private var pairedAnalysis: AnalysisWitness?
    @State private var isAnalysisLoaded = false
    @State private var isAnalysisFailed = false
    @State private var isPreparingTrade = false
    @AppStorage("trade_rr_ratio") private var rrRatio = 1.0
    @AppStorage("trade_wave_buffer_pct") private var waveBuffer = 2.0
    @AppStorage("trade_price_buffer_pct") private var priceBuffer = 0.05

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if signal.category == "crypto" || signal.category == "crypto_btc" ||
                        (signal.category == nil && (signal.symbol.hasSuffix("USDT") || signal.ticker.hasSuffix("/BTC"))) {
                        CryptoWeekendReminder()
                    }

                    // Header Info
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(signal.ticker)
                                    .font(signal.isIranStock ? .title2.bold() : .system(.title2, design: .monospaced).bold())
                                    .environment(\.layoutDirection, signal.isIranStock ? .rightToLeft : .leftToRight)
                                if signal.isIranStock {
                                    Text("بورس ایران")
                                        .font(.caption.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(Color.teal.opacity(0.16))
                                        .foregroundStyle(.teal)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                Text(signal.tfLabel)
                                    .font(.subheadline.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.secondary.opacity(0.16))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                            if let fa = signal.faName {
                                Text(fa)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let date = signal.arrivalDateText {
                                HStack(spacing: 6) {
                                    Text(date)
                                    if let relative = signal.relativeArrivalText {
                                        Text("·")
                                        Text(relative)
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        DecisionBadge(decision: vm.effectiveDecision(for: signal))
                    }

                    if ["BTCUSDT", "BTCUSD", "BTCUSDC"].contains(signal.symbol.uppercased()) {
                        Label {
                            Text("دامیننس تتر (USDT.D) را هم بررسی کن؛ معمولاً خلاف جهت بیت‌کوین حرکت می‌کند، اما این رابطه همیشگی نیست.")
                        } icon: {
                            Image(systemName: "bell.badge")
                        }
                        .font(.subheadline)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if let classification = signal.strategy {
                        Text(classification.family == "BOS" ? "OTE BOS" :
                             classification.family == "CHoCH" ? "OTE CHoCH" :
                             (classification.nameFa ?? classification.name))
                            .font(.subheadline.weight(.semibold))
                            .environment(\.layoutDirection, .leftToRight)
                    }

                    if let confluence = signal.confluence {
                        WitnessCompactBar(confluence: confluence)
                    }

                    let registeredTrade = tradeStore.trades.first { $0.signalId == signal.id }
                    let preview = plan(for: signal.price)
                    let levels = registeredTrade.map { TradePositionLevels(trade: $0) }
                        ?? (try? preview.get()).map { TradePositionLevels(plan: $0) }
                    SignalPositionChart(signal: signal, baseURL: vm.cleanedBaseURL, levels: levels, trade: registeredTrade, witness: $pairedAnalysis, isComparing: showChartComparison,
                                        synchronizedVisibleBars: showChartComparison ? $comparisonVisibleBars : nil) { ready, failed in
                        isAnalysisLoaded = ready
                        isAnalysisFailed = failed
                    }
                    .id(signal.id)
                    if showChartComparison, let pair = pairedSymbol {
                        PairedSignalChartSheet(baseURL: vm.cleanedBaseURL, pair: pair, timeframe: signal.timeframe,
                                               mainDirection: signal.direction, witness: pairedAnalysis,
                                               signals: vm.signals, compact: true,
                                               synchronizedVisibleBars: $comparisonVisibleBars)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            if chartImageURL != nil {
                                Button {
                                    showFullscreenChart = true
                                } label: {
                                    Label("تصویر سرور", systemImage: "photo")
                                        .frame(minHeight: 44)
                                }
                            }
                            if let pair = pairedSymbol {
                                Button {
                                    showPairedChart = true
                                } label: {
                                    Label(pair.hasSuffix("USDT") ? "جفت دلاری" : "جفت بیت‌کوینی", systemImage: "chart.xyaxis.line")
                                        .frame(minHeight: 44)
                                }
                                Button {
                                    if !showChartComparison { comparisonVisibleBars = 180 }
                                    showChartComparison.toggle()
                                } label: {
                                    Label(showChartComparison ? "بستن مقایسه" : "مقایسه", systemImage: "rectangle.split.1x2")
                                        .frame(minHeight: 44)
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .font(.subheadline)
                    }

                    if levels == nil, case .failure(let error) = preview {
                        Text(error.localizedDescription).font(.footnote).foregroundStyle(.red)
                    }
                    if let confirmError {
                        Text(confirmError).font(.footnote).foregroundStyle(.red)
                    }

                }
                .padding(.horizontal, 8)
                .padding(.vertical, 12)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if tradeStore.lastServerSync == nil {
                        Text("برای بررسی سابقه این سیگنال، اتصال ژورنال لازم است.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if vm.effectiveDecision(for: signal) == "confirm" {
                        Button(role: .destructive) {
                            showCancelConfirmation = true
                        } label: {
                            Label("لغو تأیید سیگنال", systemImage: "arrow.uturn.backward.circle")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isCancellingConfirmation || isPreparingTrade || vm.isSubmitting || tradeStore.lastServerSync == nil)
                    }

                    HStack(spacing: 12) {
                        Button(action: next) {
                            Label("بعدی", systemImage: "chevron.left")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .disabled(!hasNext || isPreparingTrade || isCancellingConfirmation || vm.isSubmitting)
                        Button(action: previous) {
                            Label("قبلی", systemImage: "chevron.right")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .disabled(!hasPrevious || isPreparingTrade || isCancellingConfirmation || vm.isSubmitting)
                    }
                    .buttonStyle(.bordered)
                    .font(.subheadline.weight(.semibold))

                    if vm.effectiveDecision(for: signal) == "confirm" {
                        Button {
                            Task {
                                await vm.resendToTelegram(for: signal)
                                dismiss()
                            }
                        } label: {
                            Label("ارسال مجدد به تلگرام", systemImage: "paperplane.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                        .tint(.blue)
                        .disabled(vm.isSubmitting || !isDecisionReady)
                    }

                    HStack(spacing: 12) {
                        Button {
                            Task { await confirmTrade() }
                        } label: {
                            Label(vm.effectiveDecision(for: signal) == "confirm" ? "قبلاً تأیید شده" : signal.decision == "reject" ? "قبلاً رد شده" : "تأیید و تلگرام", systemImage: "checkmark.circle.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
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
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(vm.isSubmitting || isPreparingTrade || !canReject || tradeStore.lastServerSync == nil || vm.effectiveDecision(for: signal) != "pending")
                    }
                }
                .padding()
                .background(.ultraThinMaterial)
            }
            .fullScreenCover(isPresented: $showFullscreenChart) {
                if let url = chartImageURL {
                    FullscreenChartSheet(title: "\(signal.ticker) · \(signal.tfLabel)", imageURL: url)
                }
            }
            .sheet(isPresented: $showPairedChart) {
                if let pair = pairedSymbol {
                    PairedSignalChartSheet(baseURL: vm.cleanedBaseURL, pair: pair, timeframe: signal.timeframe,
                                           mainDirection: signal.direction, witness: pairedAnalysis,
                                           signals: vm.signals)
                        .presentationDragIndicator(.visible)
                }
            }
            .confirmationDialog("لغو تأیید سیگنال؟", isPresented: $showCancelConfirmation, titleVisibility: .visible) {
                Button("لغو تأیید و حذف معامله", role: .destructive) {
                    Task { await cancelConfirmation() }
                }
                Button("انصراف", role: .cancel) {}
            } message: {
                Text("معامله مرتبط از فوروارد تست حذف و سیگنال به حالت انتظار برمی‌گردد. پیام تلگرام حذف نمی‌شود.")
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

    private var pairedSymbol: String? {
        let symbol = signal.symbol.uppercased()
        if symbol.hasSuffix("USDT") {
            let base = String(symbol.dropLast(4))
            guard !base.isEmpty, base != "BTC" else { return nil }
            return base + "BTC"
        }
        if symbol.hasSuffix("BTC") {
            let base = String(symbol.dropLast(3))
            guard !base.isEmpty else { return nil }
            return base + "USDT"
        }
        return nil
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
            try TradePlan.make(signal: signal, entry: entry, ratio: rrRatio,
                               waveBuffer: waveBuffer, priceBuffer: priceBuffer)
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

private struct WitnessCompactBar: View {
    let confluence: SignalConfluence

    var body: some View {
        let pairLabel = confluence.pairTicker ?? confluence.pairSymbol ?? ""
        let pairText: String? = switch confluence.status {
        case "strong_ote":
            pairLabel.isEmpty ? "🔥 جفت همسو" : "🔥 \(pairLabel)"
        case "conflict":
            pairLabel.isEmpty ? "⚠️ تضاد جفت" : "⚠️ تضاد \(pairLabel)"
        case "waiting_ote":
            pairLabel.isEmpty ? "⏳ جفت" : "⏳ \(pairLabel)"
        default:
            pairLabel.isEmpty ? nil : "\(pairLabel) · بدون OTE"
        }
        let pairColor: Color = switch confluence.status {
        case "strong_ote": .green
        case "conflict": .orange
        default: .secondary
        }
        let total = confluence.totalLeaders ?? 0
        let aligned = confluence.alignedLeaders ?? 0
        let alignedNames = (confluence.marketWitnesses ?? [])
            .filter { $0.status == "aligned_ote" }
            .map { $0.symbol == "BTCUSDT" ? "BTC" : $0.symbol }
            .joined(separator: " · ")

        if pairText != nil || total > 0 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let pairText {
                        Text(pairText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(pairColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(pairColor.opacity(0.12), in: Capsule())
                    }
                    if total > 0 {
                        let marketText = aligned > 0
                            ? (alignedNames.isEmpty ? "✅ بازار \(aligned)/\(total)" : "✅ \(alignedNames) \(aligned)/\(total)")
                            : "بازار \(aligned)/\(total)"
                        let marketColor: Color = aligned > 0 ? .green : .secondary
                        Text(marketText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(marketColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(marketColor.opacity(0.12), in: Capsule())
                    }
                }
            }
        }
    }
}

private struct SignalPositionChart: View {
    let signal: OteSignal
    let baseURL: String
    let levels: TradePositionLevels?
    let trade: ConfirmedTrade?
    @Binding var witness: AnalysisWitness?
    var isComparing = false
    var synchronizedVisibleBars: Binding<Double>? = nil
    var onAnalysisState: ((_ ready: Bool, _ failed: Bool) -> Void)? = nil

    @Environment(\.scenePhase) private var scenePhase
    @State private var analysis: AnalysisGeometry?
    @State private var analysisError: String?
    @State private var isExpiredOnServer = false

    private var fallbackOverlay: ChartOverlay? {
        let low = signal.zoneLow ?? [signal.fib618, signal.fib786].compactMap { $0 }.min()
        let high = signal.zoneHigh ?? [signal.fib618, signal.fib786].compactMap { $0 }.max()
        guard low != nil || high != nil || signal.fib618 != nil || signal.fib786 != nil else { return nil }
        return ChartOverlay(zoneLow: low, zoneHigh: high, fib618: signal.fib618, fib786: signal.fib786, isBuy: signal.isBuy)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("چارت زنده و تعاملی", systemImage: "dot.radiowaves.left.and.right")
                .font(.headline)
                .foregroundStyle(.green)
            if let levels, !isComparing {
                TradePositionLevelsView(levels: levels, reference: signal.priceFormatted)
            }
            LiveChartPanel(
                baseURL: baseURL, symbol: signal.symbol, interval: signal.timeframe,
                overlay: fallbackOverlay, fixedHeight: 300, analysis: analysis,
                signal: signal, tradeLevels: levels, registeredTrade: trade,
                comparisonVisibleBars: isComparing ? 180 : nil,
                synchronizedVisibleBars: synchronizedVisibleBars
            )
            if let analysisError {
                Text(isExpiredOnServer ? analysisError : "\(analysisError) محدودهٔ OTE ثبت‌شده به‌صورت زنده روی چارت نمایش داده می‌شود.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: "\(baseURL)|\(signal.id)|\(scenePhase == .active)") {
            guard scenePhase == .active else { return }
            if let cached = await SignalAnalysisService.cachedLive(baseURL: baseURL, signalID: signal.id, wide: false) {
                analysis = cached.signal.geometry
                witness = cached.witness
                analysisError = nil
                isExpiredOnServer = false
                onAnalysisState?(true, false)
            }
            while !Task.isCancelled {
                do {
                    let response = try await SignalAnalysisService.loadLive(
                        baseURL: baseURL, signalID: signal.id, symbol: signal.symbol,
                        timeframe: signal.timeframe, wide: false
                    )
                    guard !Task.isCancelled else { return }
                    analysis = response.signal.geometry
                    witness = response.witness
                    analysisError = nil
                    isExpiredOnServer = false
                    onAnalysisState?(true, false)
                } catch {
                    guard !Task.isCancelled else { return }
                    analysis = nil
                    witness = nil
                    onAnalysisState?(false, true)
                    let typedError = error as? SignalAnalysisService.AnalysisError
                    isExpiredOnServer = (typedError == .expiredOnServer)
                    analysisError = typedError?.errorDescription
                        ?? "ارتباط با سرویس تحلیل برقرار نشد."
                    if isExpiredOnServer { return }
                }
                do { try await Task.sleep(for: .seconds(analysisError == nil ? 30 : 15)) }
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
    let witness: AnalysisWitness?
    var signals: [OteSignal] = []
    var compact = false
    var synchronizedVisibleBars: Binding<Double>? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTimeframe: String
    @State private var loadedPairAnalysis: SignalAnalysisResponse?

    private let timeframes: [(id: String, label: String)] = [
        ("5m", "5m"), ("15m", "15m"), ("30m", "30m"), ("4h", "4H"), ("1d", "1D")
    ]

    init(
        baseURL: String,
        pair: String,
        timeframe: String,
        mainDirection: String,
        witness: AnalysisWitness?,
        signals: [OteSignal] = [],
        compact: Bool = false,
        synchronizedVisibleBars: Binding<Double>? = nil
    ) {
        self.baseURL = baseURL
        self.pair = pair
        self.timeframe = timeframe
        self.mainDirection = mainDirection
        self.witness = witness
        self.signals = signals
        self.compact = compact
        self.synchronizedVisibleBars = synchronizedVisibleBars
        _selectedTimeframe = State(initialValue: timeframe)
    }

    private var activeInterval: String {
        compact ? timeframe : selectedTimeframe
    }

    private func activePairSignal(for tf: String) -> OteSignal? {
        signals.first {
            $0.symbol.uppercased() == pair.uppercased() && $0.timeframe == tf && $0.decision != "reject"
        }
    }

    private var verifiedGeometry: AnalysisGeometry? {
        guard activeInterval == timeframe,
              let witness,
              witness.symbol?.uppercased() == pair.uppercased(),
              witness.timeframe == timeframe,
              ["in_ote", "waiting_ote"].contains(witness.status),
              let geometry = witness.geometry,
              geometry.oteZone != nil || geometry.wave != nil else { return nil }
        if witness.status == "in_ote",
           let stableID = witness.stableZoneId, !stableID.isEmpty,
           let zoneID = geometry.oteZone?.stableZoneId, zoneID != stableID {
            return nil
        }
        return geometry
    }

    private var resolvedGeometry: AnalysisGeometry? {
        if let verifiedGeometry { return verifiedGeometry }
        if let loadedPairAnalysis,
           loadedPairAnalysis.signal.symbol.uppercased() == pair.uppercased(),
           loadedPairAnalysis.signal.timeframe == activeInterval {
            return loadedPairAnalysis.signal.geometry
        }
        return nil
    }

    private var pendingOverlay: ChartOverlay? {
        if let signal = activePairSignal(for: activeInterval) {
            return signal.chartOverlay
        }
        guard activeInterval == timeframe,
              let witness, witness.status == "waiting_ote",
              witness.symbol?.uppercased() == pair.uppercased(), witness.timeframe == timeframe,
              let pending = witness.pendingOte,
              let first = pending.fib618, let second = pending.fib786,
              first.isFinite, second.isFinite, first > 0, second > 0, first != second,
              let direction = pending.direction, ["bullish", "bearish"].contains(direction) else { return nil }
        return ChartOverlay(zoneLow: min(first, second), zoneHigh: max(first, second),
                            fib618: first, fib786: second, isBuy: direction == "bullish")
    }

    private var chartContent: some View {
        let matchedSignal = activePairSignal(for: activeInterval)
        let geometry = resolvedGeometry
        let isBaseTf = activeInterval == timeframe
        let headerTicker = matchedSignal?.ticker ?? (isBaseTf ? witness?.ticker : nil) ?? pair
        let headerLabel = geometry?.oteZone?.label
            ?? matchedSignal?.label
            ?? (isBaseTf ? witness?.pendingOte?.label : nil)
            ?? ""
        let headerDirection = geometry != nil
            ? (loadedPairAnalysis?.signal.direction ?? (isBaseTf ? witness?.actualDirection : nil) ?? matchedSignal?.direction ?? "")
            : (matchedSignal?.direction ?? (isBaseTf ? witness?.pendingOte?.direction : nil) ?? "")
        let priceRef = matchedSignal?.priceFormatted ?? (isBaseTf ? witness?.priceFormatted : nil)
        let otherActiveTf = timeframes.first { $0.id != activeInterval && activePairSignal(for: $0.id) != nil }

        return VStack(alignment: .leading, spacing: 10) {
            if !compact {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(timeframes, id: \.id) { item in
                            let hasSignal = activePairSignal(for: item.id) != nil || (item.id == timeframe && verifiedGeometry != nil)
                            Button {
                                selectedTimeframe = item.id
                            } label: {
                                HStack(spacing: 4) {
                                    Text(item.label)
                                    if hasSignal {
                                        Circle()
                                            .fill(Color.green)
                                            .frame(width: 6, height: 6)
                                    }
                                }
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(selectedTimeframe == item.id ? Color.accentColor : Color.secondary.opacity(0.14))
                                .foregroundStyle(selectedTimeframe == item.id ? Color.white : Color.primary)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            LiveChartPanel(
                baseURL: baseURL, symbol: pair, interval: activeInterval,
                overlay: pendingOverlay, fixedHeight: compact ? 300 : 350, analysis: geometry,
                signal: matchedSignal,
                customServerHeader: ServerTradeChartHeader(
                    ticker: headerTicker, timeframe: activeInterval,
                    priceReference: priceRef,
                    label: headerLabel,
                    direction: headerDirection,
                    analysis: geometry
                ),
                comparisonVisibleBars: compact ? 180 : nil,
                synchronizedVisibleBars: synchronizedVisibleBars
            )
            .id("\(pair)|\(activeInterval)")

            if geometry != nil,
               ["bullish", "bearish"].contains(headerDirection),
               ["bullish", "bearish"].contains(mainDirection) {
                Text(headerDirection == mainDirection ? "✅ جهت با سیگنال اصلی هم‌سو است" : "⚠️ جهت خلاف سیگنال اصلی است")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(headerDirection == mainDirection ? .green : .orange)
            } else if geometry == nil {
                HStack(spacing: 8) {
                    Text(pendingOverlay != nil
                         ? "⏳ در انتظار OTE — خطوط کامل موج از سرور برای وضعیت انتظار ارسال نشده است"
                         : "روی تایم‌فریم \(activeInterval) تحلیل فعالی ثبت نشده است")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !compact, let otherActiveTf {
                        Button("نمایش \(otherActiveTf.label)") {
                            selectedTimeframe = otherActiveTf.id
                        }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .task(id: "\(baseURL)|\(pair)|\(activeInterval)|\(matchedSignal?.id ?? "")") {
            if verifiedGeometry != nil {
                loadedPairAnalysis = nil
                return
            }
            guard let target = activePairSignal(for: activeInterval) else {
                loadedPairAnalysis = nil
                return
            }
            if let cached = await SignalAnalysisService.cachedLive(baseURL: baseURL, signalID: target.id, wide: false) {
                loadedPairAnalysis = cached
            }
            if let fresh = try? await SignalAnalysisService.loadLive(
                baseURL: baseURL, signalID: target.id, symbol: target.symbol, timeframe: target.timeframe, wide: false
            ), !Task.isCancelled {
                loadedPairAnalysis = fresh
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
        NavigationStack {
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
        }
    }
}

// MARK: - Settings Sheet

struct SettingsSheet: View {
    @ObservedObject var vm: SignalsViewModel
    @AppStorage("forward_cloud_credential_revision") private var journalCredentialRevision = 0
    @State private var forwardToken = ""
    @State private var forwardSettingsError: String?
    @AppStorage("app_appearance") private var appearance = "system"
    @AppStorage("trade_rr_ratio") private var rrRatio = 1.5
    @AppStorage("trade_wave_buffer_pct") private var waveBuffer = 2.0
    @AppStorage("trade_price_buffer_pct") private var priceBuffer = 0.05
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("ظاهر برنامه") {
                    Picker("تم", selection: $appearance) {
                        Text("مطابق دستگاه").tag("system")
                        Text("روشن").tag("light")
                        Text("تاریک").tag("dark")
                    }
                    .pickerStyle(.segmented)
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
                Section("درباره برنامه") {
                    LabeledContent("نسخه", value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–"))")
                }
                Section("آدرس سرور Structura (Base URL)") {
                    TextField("https://...", text: $vm.baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .environment(\.layoutDirection, .leftToRight)
                }
                Section {
                    Button("ذخیره و همگام‌سازی فوری") {
                        dismiss()
                        Task { await vm.fetchSignals(forceScan: false) }
                    }
                    Button("اسکن مجدد کل بازار روی سرور") {
                        dismiss()
                        Task { await vm.fetchSignals(forceScan: true) }
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("تنظیمات اتصال")
            .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("بستن") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

// MARK: - Fullscreen Zoomable Chart Viewer

struct FullscreenChartSheet: View {
    let title: String
    private let imageURL: URL?
    @Environment(\.dismiss) private var dismiss

    @State private var image: UIImage?
    @State private var isLoading = false
    @State private var errorMessage: String?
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
        _image = State(initialValue: image)
    }

    init(title: String, imageURL: URL) {
        self.title = title
        self.imageURL = imageURL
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
                guard image == nil, let url = imageURL else { return }
                isLoading = true
                errorMessage = nil
                defer { isLoading = false }
                do {
                    let loaded = try await SignalChartCache.shared.image(for: url, requireWide: false)
                    guard !Task.isCancelled else { return }
                    image = loaded
                } catch {
                    guard !Task.isCancelled else { return }
                    errorMessage = (error as? SignalChartCache.ImageError)?.errorDescription
                        ?? "دریافت تصویر از سرور ناموفق بود."
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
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
