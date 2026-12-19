
import SwiftUI
import UserNotifications
import Combine
// MARK: - Models

struct SignalsResponse: Codable {
    let ok: Bool
    let updatedAt: Double?
    let count: Int?
    let signals: [OteSignal]?
    let error: String?
}

struct MainPageSignalRef: Codable {
    let dedupeKey: String?
    let symbol: String?
    let timeframe: String?
    let sentAt: Double?
}

struct MainPageSyncResponse: Codable {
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
    private static let defaultBaseURL = "http://127.0.0.1:3000"

    @AppStorage("structura_base_url") var baseURL: String = SignalsViewModel.defaultBaseURL

    @Published var signals: [OteSignal] = []
    @Published var isLoading = false
    @Published var isSubmitting = false
    @Published var errorMessage: String?
    @Published var lastUpdated: Date?
    @Published var selectedFilter: SignalFilter = .pending

    private var seenSignalIds: Set<String> = []
    private var hasLoadedOnce = false
    private var isFetchInFlight = false

    init() {
        let normalized = Self.normalizeBaseURL(baseURL)
        if normalized.isEmpty {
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

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func fetchSignals(forceScan: Bool = false) async {
        guard !isFetchInFlight else { return }
        guard !cleanedBaseURL.isEmpty else {
            errorMessage = "آدرس سرور (Base URL) را در تنظیمات وارد کنید."
            return
        }
        let urlString = forceScan
            ? "\(cleanedBaseURL)/api/signals?refresh=1"
            : "\(cleanedBaseURL)/api/signals"

        guard let url = URL(string: urlString) else {
            errorMessage = "آدرس سرور معتبر نیست."
            return
        }

        isFetchInFlight = true
        isLoading = true
        defer {
            isLoading = false
            isFetchInFlight = false
        }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = (!hasLoadedOnce || forceScan) ? 60 : 15
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let immutableRequest = request

            async let signalsTask = URLSession.shared.data(for: immutableRequest)
            async let mainRefsTask = fetchMainPageSignals()

            let (data, response) = try await signalsTask
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                errorMessage = "خطای سرور (کد \(http.statusCode)) — مطمئن شوید آدرس سرور در دسترس است."
                return
            }

            let decoded = try JSONDecoder().decode(SignalsResponse.self, from: data)
            guard decoded.ok else {
                errorMessage = decoded.error ?? "خطا در دریافت لیست سیگنال‌ها"
                return
            }

            var incoming = decoded.signals ?? []

            // Match the exact order of the website's "سیگنال‌ها" side rail (NO timeframe sorting)
            let mainRefs = await mainRefsTask ?? []
            var orderIndex: [String: Int] = [:]
            var sentAtByKey: [String: Double] = [:]
            for (idx, ref) in mainRefs.enumerated() {
                if let key = ref.dedupeKey, !key.isEmpty {
                    if orderIndex[key] == nil { orderIndex[key] = idx }
                    if let ts = ref.sentAt, sentAtByKey[key] == nil { sentAtByKey[key] = ts }
                }
                if let sym = ref.symbol, let tf = ref.timeframe {
                    let pairKey = "\(sym):\(tf)"
                    if orderIndex[pairKey] == nil { orderIndex[pairKey] = idx }
                    if let ts = ref.sentAt, sentAtByKey[pairKey] == nil { sentAtByKey[pairKey] = ts }
                }
            }

            for i in incoming.indices {
                let dedupe = incoming[i].dedupeKey ?? ""
                let pairKey = "\(incoming[i].symbol):\(incoming[i].timeframe)"
                if incoming[i].sentAt == nil {
                    incoming[i].sentAt = sentAtByKey[dedupe] ?? sentAtByKey[pairKey]
                }
            }

            if !orderIndex.isEmpty {
                // Keep exact order from the website's "سیگنال‌ها" list
                incoming.sort { lhs, rhs in
                    let lDedupe = lhs.dedupeKey ?? ""
                    let rDedupe = rhs.dedupeKey ?? ""
                    let lPair = "\(lhs.symbol):\(lhs.timeframe)"
                    let rPair = "\(rhs.symbol):\(rhs.timeframe)"

                    let lIdx = orderIndex[lDedupe] ?? orderIndex[lPair]
                    let rIdx = orderIndex[rDedupe] ?? orderIndex[rPair]
                    if let lIdx, let rIdx, lIdx != rIdx {
                        return lIdx < rIdx
                    }
                    if (lIdx != nil) != (rIdx != nil) {
                        return lIdx != nil
                    }
                    return (lhs.arrivedTimestampMs ?? 0) > (rhs.arrivedTimestampMs ?? 0)
                }
            } else {
                // Fallback: strictly newest arrival first (NO timeframe sorting)
                incoming.sort { lhs, rhs in
                    (lhs.arrivedTimestampMs ?? 0) > (rhs.arrivedTimestampMs ?? 0)
                }
            }

            if hasLoadedOnce {
                for sig in incoming where !seenSignalIds.contains(sig.id) {
                    sendLocalNotification(for: sig)
                }
            }
            seenSignalIds.formUnion(incoming.map(\.id))
            hasLoadedOnce = true

            signals = incoming
            errorMessage = nil
            if let ts = decoded.updatedAt {
                lastUpdated = Date(timeIntervalSince1970: ts / 1000.0)
            } else {
                lastUpdated = Date()
            }
        } catch {
            errorMessage = "خطای ارتباط با سرور: \(error.localizedDescription)"
        }
    }

    private func fetchMainPageSignals() async -> [MainPageSignalRef]? {
        guard let url = URL(string: "\(cleanedBaseURL)/api/telegram/config") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(MainPageSyncResponse.self, from: data) else {
            return nil
        }
        return decoded.signals
    }

    func submitDecision(for signal: OteSignal, decision: String, note: String? = nil) async {
        guard let encodedId = signal.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(cleanedBaseURL)/api/signals/\(encodedId)/decision") else {
            errorMessage = "ساخت آدرس ارسال تصمیم ناموفق بود."
            return
        }

        isSubmitting = true
        defer { isSubmitting = false }

        // Optimistic update
        if let idx = signals.firstIndex(where: { $0.id == signal.id }) {
            signals[idx].decision = decision
            signals[idx].decidedAt = decision == "pending" ? nil : Date().timeIntervalSince1970 * 1000
            signals[idx].decisionNote = note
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
                errorMessage = "ارسال تصمیم ناموفق بود (کد \(http.statusCode))."
                await fetchSignals()
                return
            }
            let decoded = try JSONDecoder().decode(DecisionResponse.self, from: data)
            if !decoded.ok {
                errorMessage = decoded.error ?? "خطا در ثبت تصمیم"
                await fetchSignals()
            } else {
                errorMessage = nil
            }
        } catch {
            errorMessage = "خطا در ارسال تصمیم: \(error.localizedDescription)"
            await fetchSignals()
        }
    }

    func chartURL(for signal: OteSignal) -> URL? {
        guard let path = signal.chartImageUrl else { return nil }
        return URL(string: "\(cleanedBaseURL)\(path)")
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

struct ContentView: View {
    @StateObject private var vm = SignalsViewModel()
    @State private var selectedSignal: OteSignal?
    @State private var showSettings = false
    @Environment(\.scenePhase) private var scenePhase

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

                // Live Sync Status Bar (every 10s)
                HStack(spacing: 6) {
                    Circle()
                        .fill(vm.errorMessage == nil ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(vm.isLoading ? "در حال همگام‌سازی..." : "سینک زنده (هر ۱۰ ثانیه)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(vm.selectedFilter.rawValue): \(vm.count(for: vm.selectedFilter))")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                    if let updated = vm.lastUpdated {
                        Text("· \(updated.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 6)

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
                                    Task { await vm.submitDecision(for: sig, decision: "confirm") }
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
                        await vm.fetchSignals(forceScan: true)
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
                        Task { await vm.fetchSignals(forceScan: true) }
                    } label: {
                        if vm.isLoading {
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
                    vm: vm
                )
            }
            .sheet(isPresented: $showSettings) {
                SettingsSheet(vm: vm)
            }
            .task {
                vm.requestNotificationPermission()
                await vm.fetchSignals(forceScan: true)
                var tick = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(10))
                    guard !Task.isCancelled else { break }
                    tick += 1
                    // Poll every 10s for instant parity; trigger server refresh every 60s
                    await vm.fetchSignals(forceScan: tick % 6 == 0)
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task { await vm.fetchSignals(forceScan: false) }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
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
    @Environment(\.dismiss) private var dismiss
    @State private var noteText: String = ""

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

                    // Live Annotated Chart PNG
                    if let imgURL = vm.chartURL(for: signal) {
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

                    // Key Metrics Card
                    VStack(spacing: 10) {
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

                    // Confluence Witness Info
                    if let conf = signal.confluence {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("گواه جفت‌ارز و هم‌ترازی بازار")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                            if let note = conf.noteFa {
                                Text(note)
                                    .font(.footnote)
                            }
                            if let summary = conf.marketSummaryFa {
                                Text(summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(
                            (signal.isStrongWitness ? Color.green : Color.secondary).opacity(0.1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    // Optional Trader Note
                    TextField("یادداشت اختیاری (مثلاً حجم ورود یا دلیل رد)...", text: $noteText)
                        .textFieldStyle(.roundedBorder)
                }
                .padding()
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button {
                        Task {
                            await vm.submitDecision(for: signal, decision: "confirm", note: noteText)
                            dismiss()
                        }
                    } label: {
                        Label("تأیید (Confirm)", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(vm.isSubmitting)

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
                    .disabled(vm.isSubmitting)
                }
                .padding()
                .background(.ultraThinMaterial)
            }
            .navigationTitle("جزئیات سیگنال")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("بستن") { dismiss() }
                }
                if signal.decision != "pending" {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("بازگشت به انتظار") {
                            Task {
                                await vm.submitDecision(for: signal, decision: "pending")
                            }
                        }
                        .font(.caption)
                    }
                }
            }
            .onAppear {
                noteText = signal.decisionNote ?? ""
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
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
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("آدرس سرور Structura (Base URL)") {
                    TextField("https://...", text: $vm.baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .environment(\.layoutDirection, .leftToRight)
                }
                Section {
                    Button("ذخیره و دریافت سیگنال‌ها") {
                        dismiss()
                        Task { await vm.fetchSignals(forceScan: true) }
                    }
                }
            }
            .navigationTitle("تنظیمات اتصال")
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

#Preview {
    ContentView()
}
