
import SwiftUI
import UserNotifications
import Combine
import SafariServices
// MARK: - Models

struct SignalsResponse: Codable {
    let ok: Bool
    let updatedAt: Double?
    let count: Int?
    let signals: [OteSignal]?
    let error: String?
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
    let confluence: SignalConfluence?

    func toFallbackOteSignal() -> OteSignal? {
        guard let symbol, !symbol.isEmpty, let timeframe, !timeframe.isEmpty else { return nil }
        let rawIdSource = (dedupeKey?.isEmpty == false ? dedupeKey! : (id ?? "\(symbol):\(timeframe)"))
        let normalizedId = rawIdSource.replacingOccurrences(of: ":", with: "-")
        let priceVal = price ?? 0
        let formattedPrice: String? = price.map { Self.formatPrice($0) }
        return OteSignal(
            id: normalizedId,
            dedupeKey: dedupeKey,
            symbol: symbol,
            ticker: ticker ?? symbol,
            faName: faName,
            category: nil,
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

    private static func formatPrice(_ value: Double) -> String {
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
    let config: MainPageSyncConfig?
    let signals: [MainPageSignalRef]?
}

struct SignalConfluence: Codable, Hashable {
    let pairSymbol: String?
    let pairTicker: String?
    let relation: String?
    let status: String?
    let pairOteLabel: String?
    let pairRetracementPct: Double?
    let shortTag: String?
    let marketSummaryFa: String?
    let alignedLeaders: Int?
    let totalLeaders: Int?
    let noteFa: String?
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
    var sentAt: Double?
    var decision: String
    var decidedAt: Double?
    var decisionNote: String?
    var decisionSource: String?
    let chartImageUrl: String?
    var waveStartPrice: Double? = nil

    var isBuy: Bool { direction == "bullish" }
    var isStrongWitness: Bool { confluence?.status == "strong_ote" }
    var arrivedTimestampMs: Double? { sentAt ?? detectedAt }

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

    /// تاریخ و ساعت دریافت سیگنال (تقویم شمسی)
    var arrivalDateText: String? {
        guard let tsMs = arrivedTimestampMs else { return nil }
        let date = Date(timeIntervalSince1970: tsMs / 1000.0)
        let style = Date.FormatStyle(
            date: .numeric,
            time: .shortened,
            locale: Locale(identifier: "fa_IR"),
            calendar: Calendar(identifier: .persian)
        )
        return date.formatted(style)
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
}

// MARK: - ViewModel

@MainActor
final class SignalsViewModel: ObservableObject {
    static let syncIntervalSeconds = 5
    private static let defaultBaseURL = "https://remix-remix-structura-6724.ai.studio"

    @AppStorage("structura_base_url") var baseURL: String = SignalsViewModel.defaultBaseURL

    @Published var signals: [OteSignal] = []
    @Published var isLoading = false
    @Published var isServerScanning = false
    @Published var isSubmitting = false
    @Published var errorMessage: String?
    @Published var statusMessage: String?
    @Published var lastUpdated: Date?
    @Published var selectedFilter: SignalFilter = .pending
    let tradeStore = TradeStore()

    private var seenSignalIds: Set<String> = []
    private var hasLoadedOnce = false
    private var isFetchInFlight = false
    private var statusDismissTask: Task<Void, Never>?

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

    var filteredSignals: [OteSignal] {
        switch selectedFilter {
        case .all: return signals
        case .pending: return signals.filter { $0.decision == "pending" }
        case .confirm: return signals.filter { $0.decision == "confirm" }
        case .reject: return signals.filter { $0.decision == "reject" }
        }
    }

    func count(for filter: SignalFilter) -> Int {
        switch filter {
        case .all: return signals.count
        case .pending: return signals.filter { $0.decision == "pending" }.count
        case .confirm: return signals.filter { $0.decision == "confirm" }.count
        case .reject: return signals.filter { $0.decision == "reject" }.count
        }
    }

    func fetchSignals(forceScan: Bool = false) async {
        guard !isFetchInFlight else { return }
        guard !cleanedBaseURL.isEmpty else {
            errorMessage = "آدرس سرور (Base URL) را در تنظیمات وارد کنید."
            return
        }
        let cacheBust = Int64(Date().timeIntervalSince1970 * 1000)
        let urlString = forceScan
            ? "\(cleanedBaseURL)/api/signals?refresh=1&_t=\(cacheBust)"
            : "\(cleanedBaseURL)/api/signals?_t=\(cacheBust)"

        guard let url = URL(string: urlString) else {
            errorMessage = "آدرس سرور معتبر نیست."
            return
        }

        isFetchInFlight = true
        if signals.isEmpty { isLoading = true }
        defer {
            if isLoading { isLoading = false }
            isFetchInFlight = false
        }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = forceScan ? 150 : 15
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
            request.setValue("no-cache", forHTTPHeaderField: "Pragma")
            let immutableRequest = request

            let mainSync: MainPageSyncResponse?
            let signalsResult: Result<(Data, URLResponse), Error>

            if forceScan {
                // Wait for server rescan to complete before reading /api/telegram/config
                do {
                    signalsResult = .success(try await URLSession.shared.data(for: immutableRequest))
                } catch {
                    signalsResult = .failure(error)
                }
                mainSync = await fetchMainPageSync()
            } else {
                async let mainSyncTask = fetchMainPageSync()
                async let signalsResultTask: Result<(Data, URLResponse), Error> = {
                    do {
                        return .success(try await URLSession.shared.data(for: immutableRequest))
                    } catch {
                        return .failure(error)
                    }
                }()

                mainSync = await mainSyncTask
                signalsResult = await signalsResultTask
            }

            let mainRefs = mainSync?.signals ?? []
            let scanning = mainSync?.config?.isScanning ?? false
            if isServerScanning != scanning { isServerScanning = scanning }

            var apiSignals: [OteSignal] = []
            var apiUpdatedAt: Double? = nil
            var apiError: String? = nil

            switch signalsResult {
            case .success(let (data, response)):
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    apiError = "خطای سرور (کد \(http.statusCode)) — مطمئن شوید آدرس سرور در دسترس است."
                } else {
                    do {
                        let decoded = try JSONDecoder().decode(SignalsResponse.self, from: data)
                        if decoded.ok {
                            apiSignals = decoded.signals ?? []
                            apiUpdatedAt = decoded.updatedAt
                        } else {
                            apiError = decoded.error ?? "خطا در دریافت لیست سیگنال‌ها"
                        }
                    } catch {
                        apiError = "خطای خواندن اطلاعات سرور: \(error.localizedDescription)"
                    }
                }
            case .failure(let error):
                apiError = "خطای ارتباط با سرور: \(error.localizedDescription)"
            }

            // If both /api/signals and /api/telegram/config failed, show the error
            if let apiError, mainRefs.isEmpty {
                errorMessage = apiError
                return
            }

            var incoming: [OteSignal] = []

            if !mainRefs.isEmpty {
                // Build exact 1-to-1 mirror of the website's "سیگنال‌ها" side rail (exact items & server order)
                var byDedupe: [String: [Int]] = [:]
                var byPair: [String: [Int]] = [:]
                for (idx, sig) in apiSignals.enumerated() {
                    if let key = sig.dedupeKey, !key.isEmpty {
                        byDedupe[key, default: []].append(idx)
                    }
                    byPair["\(sig.symbol):\(sig.timeframe)", default: []].append(idx)
                }

                var usedIndices: Set<Int> = []
                for ref in mainRefs {
                    var matchedIndex: Int?
                    if let key = ref.dedupeKey, !key.isEmpty,
                       let idx = byDedupe[key]?.first(where: { !usedIndices.contains($0) }) {
                        matchedIndex = idx
                    } else if let sym = ref.symbol, let tf = ref.timeframe,
                              let idx = byPair["\(sym):\(tf)"]?.first(where: { !usedIndices.contains($0) }) {
                        matchedIndex = idx
                    }

                    if let idx = matchedIndex {
                        usedIndices.insert(idx)
                        var merged = apiSignals[idx]
                        if let ts = ref.sentAt {
                            merged.sentAt = ts
                        }
                        incoming.append(merged)
                    } else if let fallback = ref.toFallbackOteSignal() {
                        incoming.append(fallback)
                    }
                }

                // Keep any already confirmed/rejected items from /api/signals without adding extra pending items
                let extraDecided = apiSignals.enumerated()
                    .filter { !usedIndices.contains($0.offset) && $0.element.decision != "pending" }
                    .map(\.element)
                    .sorted { ($0.arrivedTimestampMs ?? 0) > ($1.arrivedTimestampMs ?? 0) }
                incoming.append(contentsOf: extraDecided)
            } else {
                // Keep exact server order from /api/signals so the list does not jump if /api/telegram/config hiccups
                incoming = apiSignals
            }

            if hasLoadedOnce {
                for sig in incoming where !seenSignalIds.contains(sig.id) {
                    sendLocalNotification(for: sig)
                }
            }
            seenSignalIds.formUnion(incoming.map(\.id))
            hasLoadedOnce = true

            if signals != incoming { signals = incoming }
            if errorMessage != nil { errorMessage = nil }
            if let ts = mainSync?.config?.lastScanAt ?? apiUpdatedAt {
                lastUpdated = Date(timeIntervalSince1970: ts / 1000.0)
            } else {
                lastUpdated = Date()
            }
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

    func hasConfirmation(for signal: OteSignal) -> Bool {
        signal.decision == "confirm" || signals.first(where: { $0.id == signal.id })?.decision == "confirm"
    }

    @discardableResult
    func submitDecision(for signal: OteSignal, decision: String, note: String? = nil, plan: TradePlan? = nil) async -> Bool {
        guard let encodedId = signal.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(cleanedBaseURL)/api/signals/\(encodedId)/decision") else {
            errorMessage = "ساخت آدرس ارسال تصمیم ناموفق بود."
            return false
        }
        guard !isSubmitting else { return false }
        if decision == "confirm" {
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
                try await tradeStore.register(signal: signal, plan: plan, note: note)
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
                        let (sent, tgError) = await sendConfirmedSignalToTelegram(for: signal, note: note)
                        if sent {
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            showStatus("سیگنال \(signal.ticker) تأیید و به تلگرام ارسال شد.")
                        } else {
                            errorMessage = "تأیید ثبت شد، اما ارسال به تلگرام ناموفق بود: \(tgError ?? "خطای نامشخص")"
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

struct SignalsListView: View {
    @ObservedObject var vm: SignalsViewModel
    @State private var selectedSignal: OteSignal?
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Filter Segmented Control
                Picker("فیلتر", selection: $vm.selectedFilter) {
                    ForEach(SignalFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 4)

                // Live Sync Status Bar (every 5s)
                HStack(spacing: 6) {
                    Circle()
                        .fill(vm.errorMessage == nil ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(
                        vm.isServerScanning
                            ? "سرور در حال اسکن..."
                            : (vm.isLoading && vm.signals.isEmpty ? "در حال همگام‌سازی..." : "سینک زنده (هر ۵ ثانیه)")
                    )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(vm.selectedFilter.rawValue): \(vm.count(for: vm.selectedFilter))")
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

                if let err = vm.errorMessage {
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

                if vm.isLoading && vm.signals.isEmpty {
                    Spacer()
                    ProgressView("در حال دریافت سیگنال‌های زنده...")
                    Spacer()
                } else if vm.filteredSignals.isEmpty {
                    Spacer()
                    ContentUnavailableView(
                        "سیگنالی در این بخش نیست",
                        systemImage: "waveform.path.ecg",
                        description: Text("برای اسکن مجدد صفحه را به پایین بکشید.")
                    )
                    Spacer()
                } else {
                    List(vm.filteredSignals) { sig in
                        SignalCardRow(signal: sig)
                            .contentShape(Rectangle())
                            .onTapGesture { selectedSignal = sig }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    selectedSignal = sig
                                } label: {
                                    Label("تأیید", systemImage: "checkmark.circle.fill")
                                }
                                .tint(.green)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    Task { await vm.submitDecision(for: sig, decision: "reject") }
                                } label: {
                                    Label("رد", systemImage: "xmark.circle.fill")
                                }
                                .tint(.red)
                            }
                    }
                    .listStyle(.plain)
                    .refreshable {
                        await vm.fetchSignals(forceScan: false)
                    }
                }
            }
            .navigationTitle("سیگنال‌های OTE")
            .navigationBarTitleDisplayMode(.inline)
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
                        Task { await vm.fetchSignals(forceScan: false) }
                    } label: {
                        if vm.isLoading && vm.signals.isEmpty {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
            }
            .sheet(item: $selectedSignal) { sig in
                SignalDetailSheet(
                    signal: vm.signals.first(where: { $0.id == sig.id }) ?? sig,
                    vm: vm,
                    tradeStore: vm.tradeStore
                )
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
            SignalsListView(vm: vm)
                .tabItem { Label("سیگنال‌ها", systemImage: "waveform.path.ecg") }
                .tag(0)

            ChartsTabView(vm: vm, isActive: selectedTab == 1)
                .tabItem { Label("چارت", systemImage: "chart.xyaxis.line") }
                .tag(1)

            TradesJournalView(store: vm.tradeStore, chartBaseURL: vm.cleanedBaseURL)
                .tabItem { Label("فوروارد تست", systemImage: "list.clipboard") }
                .tag(2)
        }
        .environment(\.layoutDirection, .rightToLeft)
        .task { await AppNotificationDelegate.requestAuthorization() }
        .task(id: "\(scenePhase == .active)|\(journalCredentialRevision)") {
            guard scenePhase == .active else { return }
            await AppNotificationDelegate.registerIfAuthorized()
            await vm.tradeStore.monitor()
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await vm.fetchSignals(forceScan: false)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(SignalsViewModel.syncIntervalSeconds))
                guard !Task.isCancelled else { break }
                await vm.fetchSignals(forceScan: false)
            }
        }
    }
}

// MARK: - Row Card

struct SignalCardRow: View {
    let signal: OteSignal

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Text(signal.ticker)
                        .font(.system(.headline, design: .monospaced))
                        .environment(\.layoutDirection, .leftToRight)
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

                DecisionBadge(decision: signal.decision)
            }

            HStack(spacing: 8) {
                Label(
                    "\(signal.label) · \(signal.isBuy ? "خرید" : "فروش")",
                    systemImage: signal.isBuy ? "arrow.up.right" : "arrow.down.right"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(signal.isBuy ? .green : .red)

                Spacer()

                if let priceStr = signal.priceFormatted {
                    Text(priceStr)
                        .font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .environment(\.layoutDirection, .leftToRight)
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
                }

                Spacer()

                if let pct = signal.retracementPct {
                    Text("\(Int(pct.rounded()))%")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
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

// MARK: - Signal Detail Sheet

struct SignalDetailSheet: View {
    let signal: OteSignal
    @ObservedObject var vm: SignalsViewModel
    @ObservedObject var tradeStore: TradeStore
    @Environment(\.dismiss) private var dismiss
    @State private var noteText: String = ""
    @State private var showFullscreenChart = false
    @State private var showLiveChart = false
    @State private var chartReloadToken: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    @State private var manualStop = ""
    @State private var riskAmount = ""
    @State private var confirmError: String?
    @State private var isPreparingTrade = false
    @AppStorage("trade_rr_ratio") private var rrRatio = 1.5
    @AppStorage("trade_wave_buffer_pct") private var waveBuffer = 2.0
    @AppStorage("trade_price_buffer_pct") private var priceBuffer = 0.05

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Header Info
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(signal.ticker)
                                    .font(.system(.title2, design: .monospaced).bold())
                                    .environment(\.layoutDirection, .leftToRight)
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
                        }
                        Spacer()
                        DecisionBadge(decision: signal.decision)
                    }

                    // Show the witness supplied by the server alongside the selected signal.
                    if let conf = signal.confluence {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("گواه جفت‌ارز و هم‌ترازی بازار")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                            if let pair = conf.pairTicker ?? conf.pairSymbol, !pair.isEmpty {
                                infoRow("جفت‌ارز گواه", pair)
                            }
                            if let label = conf.pairOteLabel, !label.isEmpty {
                                infoRow("سیگنال گواه", label)
                            }
                            if let retracement = conf.pairRetracementPct {
                                infoRow("اصلاح گواه", retracement.formatted(.number.precision(.fractionLength(0...2))) + "٪")
                            }
                            if let note = conf.noteFa, !note.isEmpty {
                                Text(note).font(.footnote)
                            }
                            if let summary = conf.marketSummaryFa, !summary.isEmpty {
                                Text(summary).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background((signal.isStrongWitness ? Color.green : Color.secondary).opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    // Live Candlestick Chart (auto-refresh every 5s, OTE zone overlay)
                    VStack(alignment: .leading, spacing: 6) {
                        Label("چارت زنده (هر ۵ ثانیه به‌روز می‌شود)", systemImage: "dot.radiowaves.left.and.right")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        LiveChartPanel(
                            baseURL: vm.cleanedBaseURL,
                            symbol: signal.symbol,
                            interval: signal.timeframe,
                            overlay: signal.chartOverlay,
                            fixedHeight: 320
                        )
                    }

                    // Live Annotated Chart PNG
                    if let imgURL = vm.chartURL(for: signal, cacheBuster: chartReloadToken) {
                        AsyncImage(url: imgURL) { phase in
                            switch phase {
                            case .empty:
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color.secondary.opacity(0.1))
                                    .frame(height: 220)
                                    .overlay(ProgressView("بارگذاری چارت..."))
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                                    )
                                    .overlay(alignment: .bottomLeading) {
                                        Label("زوم و تمام‌صفحه", systemImage: "arrow.up.left.and.arrow.down.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(Color.black.opacity(0.68), in: Capsule())
                                            .padding(8)
                                    }
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        showFullscreenChart = true
                                    }
                            case .failure:
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color.secondary.opacity(0.1))
                                    .frame(height: 160)
                                    .overlay(
                                        Text("تصویر چارت در دسترس نیست")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    )
                            @unknown default:
                                EmptyView()
                            }
                        }
                    }

                    // Chart Action Buttons (Fullscreen Zoom + Live Interactive Chart)
                    HStack(spacing: 10) {
                        if vm.chartURL(for: signal, cacheBuster: chartReloadToken) != nil {
                            Button {
                                showFullscreenChart = true
                            } label: {
                                Label("تمام‌صفحه و زوم", systemImage: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.bordered)
                        }

                        if vm.liveChartURL(for: signal) != nil {
                            Button {
                                showLiveChart = true
                            } label: {
                                Label("مشاهده چارت زنده", systemImage: "chart.xyaxis.line")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.bordered)
                            .tint(.blue)
                        }
                    }

                    TradePlanCardView(result: plan(for: signal.price), reference: signal.priceFormatted,
                                      manualStop: $manualStop, riskAmount: $riskAmount)
                    if let confirmError {
                        Text(confirmError).font(.footnote).foregroundStyle(.red)
                    }

                    // Key Metrics Card
                    VStack(spacing: 10) {
                        if let dateText = signal.arrivalDateText {
                            infoRow("زمان سیگنال", dateText)
                        }
                        infoRow("نوع ناحیه", "\(signal.label) (\(signal.isBuy ? "خرید ↗" : "فروش ↘"))")
                        infoRow("قیمت فعلی", signal.priceFormatted ?? String(signal.price))
                        if let pct = signal.retracementPct {
                            infoRow("عمق اصلاح", String(format: "%.1f%%", pct))
                        }
                        if let lvl = signal.touchLevelLabel {
                            infoRow("سطح برخورد", lvl)
                        }
                        if let imp = signal.impulsePower, let pb = signal.pullbackPower {
                            infoRow("قدرت ایمپالس / اصلاح", String(format: "%.1f در برابر %.1f", imp, pb))
                        }
                        if let grade = signal.grade, let score = signal.score {
                            infoRow("رتبه سیگنال", "\(grade) (امتیاز \(score)/100)")
                        }
                    }
                    .padding()
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    // Optional Trader Note
                    TextField("یادداشت اختیاری (مثلاً حجم ورود یا دلیل رد)...", text: $noteText)
                        .textFieldStyle(.roundedBorder)
                }
                .padding()
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if signal.decision == "confirm" {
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
                        .disabled(vm.isSubmitting)
                    }

                    HStack(spacing: 12) {
                        Button {
                            Task { await confirmTrade() }
                        } label: {
                            Label("تأیید و تلگرام", systemImage: "checkmark.circle.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .disabled(isConfirmationDisabled || (try? plan(for: signal.price).get()) == nil)

                        Button {
                            Task {
                                await vm.submitDecision(for: signal, decision: "reject", note: noteText)
                                dismiss()
                            }
                        } label: {
                            Label("رد (Reject)", systemImage: "xmark.circle.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(vm.isSubmitting || isPreparingTrade)
                    }
                }
                .padding()
                .background(.ultraThinMaterial)
            }
            .navigationTitle("جزئیات سیگنال")
            .interactiveDismissDisabled(isPreparingTrade || vm.isSubmitting)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("بستن") { dismiss() }
                        .disabled(isPreparingTrade || vm.isSubmitting)
                }
                if signal.decision != "pending" {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("بازگشت به انتظار") {
                            Task {
                                await vm.submitDecision(for: signal, decision: "pending")
                            }
                        }
                        .font(.caption)
                        .disabled(isPreparingTrade || vm.isSubmitting)
                    }
                }
            }
            .onAppear {
                noteText = signal.decisionNote ?? ""
            }
            .fullScreenCover(isPresented: $showFullscreenChart) {
                FullscreenChartSheet(
                    signal: signal,
                    imageURL: vm.chartURL(for: signal, cacheBuster: chartReloadToken)
                )
            }
            .sheet(isPresented: $showLiveChart) {
                if let liveURL = vm.liveChartURL(for: signal) {
                    SafariWebView(url: liveURL)
                        .ignoresSafeArea()
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func plan(for entry: Double) -> Result<TradePlan, Error> {
        Result {
            let text = manualStop.trimmingCharacters(in: .whitespacesAndNewlines)
            let stop = text.isEmpty ? nil : Double(text.replacingOccurrences(of: ",", with: "."))
            if !text.isEmpty && stop == nil { throw TradePlan.PlanError.invalidStop }
            return try TradePlan.make(signal: signal, entry: entry, ratio: rrRatio,
                                      waveBuffer: waveBuffer, priceBuffer: priceBuffer, manualStop: stop)
        }
    }

    private var isConfirmationDisabled: Bool {
        isPreparingTrade || vm.isSubmitting || vm.hasConfirmation(for: signal) ||
            !tradeStore.canRegister(signalID: signal.id)
    }

    private func confirmTrade() async {
        guard !isConfirmationDisabled else { return }
        isPreparingTrade = true
        defer { isPreparingTrade = false }
        confirmError = nil
        do {
            let price = try await TradePriceService.latestPrice(baseURL: vm.cleanedBaseURL, symbol: signal.symbol)
            let freshPlan = try plan(for: price).get()
            let format: (Double) -> String = { PriceFormatterHelper.format($0, reference: signal.priceFormatted) }
            let risk = freshPlan.riskPercent.formatted(.number.precision(.fractionLength(2)))
            let reward = freshPlan.rewardPercent.formatted(.number.precision(.fractionLength(2)))
            let summary = "Entry: \(format(freshPlan.entryPrice)) | SL: \(format(freshPlan.stopLoss)) (-\(risk)%) | TP: \(format(freshPlan.takeProfit)) (+\(reward)%) | R:R 1:\(freshPlan.rrRatio)"
            let note = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
            let combined = note.isEmpty ? summary : "\(summary) | \(note)"
            if await vm.submitDecision(for: signal, decision: "confirm", note: combined, plan: freshPlan) {
                dismiss()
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
                Section("تنظیمات معامله آزمایشی") {
                    LabeledContent("نسبت سود به ریسک") {
                        TextField("1.5", value: $rrRatio, format: .number).keyboardType(.decimalPad)
                    }
                    LabeledContent("بافر موج (درصد)") {
                        TextField("2", value: $waveBuffer, format: .number).keyboardType(.decimalPad)
                    }
                    LabeledContent("بافر قیمت (درصد)") {
                        TextField("0.05", value: $priceBuffer, format: .number).keyboardType(.decimalPad)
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
    let signal: OteSignal
    let imageURL: URL?
    @Environment(\.dismiss) private var dismiss

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    private let minScale: CGFloat = 1.0
    private let maxScale: CGFloat = 5.0

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ZStack {
                    Color.black.ignoresSafeArea()

                    if let url = imageURL {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .empty:
                                ProgressView("بارگذاری چارت...")
                                    .tint(.white)
                                    .foregroundStyle(.white)
                            case .success(let image):
                                image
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
                                            .onEnded { _ in
                                                guard scale > 1.01 else { return }
                                                lastOffset = offset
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
                            case .failure:
                                VStack(spacing: 10) {
                                    Image(systemName: "photo.badge.exclamationmark")
                                        .font(.largeTitle)
                                        .foregroundStyle(.secondary)
                                    Text("تصویر چارت در دسترس نیست")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            @unknown default:
                                EmptyView()
                            }
                        }
                    } else {
                        Text("تصویر چارت در دسترس نیست")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .overlay(alignment: .bottom) {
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
            .navigationTitle("\(signal.ticker) · \(signal.tfLabel)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.85), for: .navigationBar)
            .toolbar {
                if scale > 1.05 {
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
