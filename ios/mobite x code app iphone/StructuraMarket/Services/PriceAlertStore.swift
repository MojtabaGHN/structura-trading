import Foundation
import SwiftUI
import Combine
import UserNotifications

// MARK: - Local Price Alerts Model & Store

nonisolated struct MarketPriceAlert: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let symbol: String
    let ticker: String
    let targetPrice: Double
    let isAbove: Bool
    var isEnabled: Bool
    let createdAt: Date
    var triggeredAt: Date?

    var directionTitle: String {
        isAbove ? "بالاتر از" : "پایین‌تر از"
    }
}

@MainActor
final class PriceAlertStore: ObservableObject {
    static let shared = PriceAlertStore()

    @Published private(set) var alerts: [MarketPriceAlert] = []
    @Published var activeToast: MarketPriceAlert?

    /// Fast O(1) lookup set so live ticks pay zero cost when a symbol has no active alerts.
    private var activeSymbols: Set<String> = []
    private var toastTask: Task<Void, Never>?
    private static let storageKey = "structura_price_alerts_v1"

    private init() {
        load()
    }

    var activeCount: Int {
        alerts.reduce(0) { $0 + ($1.isEnabled && $1.triggeredAt == nil ? 1 : 0) }
    }

    func activeAlerts(for symbol: String) -> [MarketPriceAlert] {
        let key = MarketDataService.normalize(symbol)
        return alerts.filter { MarketDataService.normalize($0.symbol) == key && $0.isEnabled && $0.triggeredAt == nil }
    }

    func allAlerts(for symbol: String) -> [MarketPriceAlert] {
        let key = MarketDataService.normalize(symbol)
        return alerts.filter { MarketDataService.normalize($0.symbol) == key }
    }

    func add(symbol: String, ticker: String, targetPrice: Double, isAbove: Bool) {
        guard targetPrice.isFinite, targetPrice > 0 else { return }
        let normalized = MarketDataService.normalize(symbol)
        let alert = MarketPriceAlert(
            id: UUID(),
            symbol: normalized,
            ticker: ticker,
            targetPrice: targetPrice,
            isAbove: isAbove,
            isEnabled: true,
            createdAt: Date(),
            triggeredAt: nil
        )
        alerts.insert(alert, at: 0)
        rebuildActiveSymbols()
        persist()
        Task {
            await requestNotificationPermissionIfNeeded()
        }
    }

    func remove(id: UUID) {
        alerts.removeAll { $0.id == id }
        rebuildActiveSymbols()
        persist()
    }

    func toggle(id: UUID) {
        guard let idx = alerts.firstIndex(where: { $0.id == id }) else { return }
        alerts[idx].isEnabled.toggle()
        if alerts[idx].isEnabled {
            alerts[idx].triggeredAt = nil
        }
        rebuildActiveSymbols()
        persist()
    }

    func clearTriggered() {
        alerts.removeAll { $0.triggeredAt != nil }
        rebuildActiveSymbols()
        persist()
    }

    /// Evaluate live price ticks against enabled alerts with near-zero overhead.
    func evaluate(symbol: String, price: Double) {
        guard price.isFinite, price > 0, !activeSymbols.isEmpty else { return }
        let key = MarketDataService.normalize(symbol)
        guard activeSymbols.contains(key) else { return }

        var triggeredList: [MarketPriceAlert] = []
        var mutated = false
        let now = Date()

        for idx in alerts.indices {
            guard alerts[idx].isEnabled,
                  alerts[idx].triggeredAt == nil,
                  MarketDataService.normalize(alerts[idx].symbol) == key else { continue }
            let hit = alerts[idx].isAbove ? (price >= alerts[idx].targetPrice) : (price <= alerts[idx].targetPrice)
            if hit {
                alerts[idx].isEnabled = false
                alerts[idx].triggeredAt = now
                triggeredList.append(alerts[idx])
                mutated = true
            }
        }

        guard mutated else { return }
        rebuildActiveSymbols()
        persist()

        if let first = triggeredList.first {
            showToast(first)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        for alert in triggeredList {
            scheduleLocalNotification(for: alert, hitPrice: price)
        }
    }

    func dismissToast() {
        toastTask?.cancel()
        toastTask = nil
        activeToast = nil
    }

    private func showToast(_ alert: MarketPriceAlert) {
        toastTask?.cancel()
        withAnimation(.spring(duration: 0.28)) {
            activeToast = alert
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                self.activeToast = nil
            }
        }
    }

    private func requestNotificationPermissionIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
    }

    private func scheduleLocalNotification(for alert: MarketPriceAlert, hitPrice: Double) {
        let symbol = MarketSymbol.resolve(alert.symbol)
        let content = UNMutableNotificationContent()
        content.title = "هشدار قیمت \(alert.ticker)"
        content.body = "\(alert.ticker) به \(MarketFormat.price(hitPrice, symbol: symbol)) رسید (هدف: \(alert.directionTitle) \(MarketFormat.price(alert.targetPrice, symbol: symbol)))."
        content.sound = .default
        content.userInfo = ["kind": "price_alert", "symbol": alert.symbol]

        let request = UNNotificationRequest(
            identifier: "price-alert-\(alert.id.uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func rebuildActiveSymbols() {
        activeSymbols = Set(
            alerts
                .filter { $0.isEnabled && $0.triggeredAt == nil }
                .map { MarketDataService.normalize($0.symbol) }
        )
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? AppMainCoders.decoder.decode([MarketPriceAlert].self, from: data) else { return }
        alerts = decoded
        rebuildActiveSymbols()
    }

    private func persist() {
        guard let data = try? AppMainCoders.encoder.encode(alerts) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
}

// MARK: - Price Alert Toast Banner

struct PriceAlertToastBanner: View {
    @ObservedObject var store: PriceAlertStore

    var body: some View {
        if let alert = store.activeToast {
            let symbol = MarketSymbol.resolve(alert.symbol)
            HStack(spacing: 10) {
                Image(systemName: "bell.badge.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(alert.isAbove ? MarketTheme.bullish : MarketTheme.bearish)
                VStack(alignment: .leading, spacing: 1) {
                    Text("هشدار محلی \(alert.ticker) فعال شد")
                        .font(.marketText(13, weight: .semibold))
                        .foregroundStyle(MarketTheme.text)
                    Text("\(alert.directionTitle) \(MarketFormat.price(alert.targetPrice, symbol: symbol))")
                        .font(.marketPrice(11.5))
                        .foregroundStyle(MarketTheme.secondaryText)
                }
                Spacer()
                Button {
                    store.dismissToast()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(MarketTheme.tertiaryText)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(MarketTheme.canvas, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(alert.isAbove ? MarketTheme.bullish.opacity(0.45) : MarketTheme.bearish.opacity(0.45), lineWidth: 1))
            .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .environment(\.layoutDirection, .rightToLeft)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

// MARK: - Symbol Price Alert Sheet

struct SymbolPriceAlertsSheet: View {
    let symbol: MarketSymbol
    let currentPrice: Double?
    @ObservedObject var store = PriceAlertStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var isAbove = true
    @State private var priceText = ""
    @State private var errorMessage: String?
    @State private var addedMessage: String?
    @FocusState private var isPriceFocused: Bool

    private var symbolAlerts: [MarketPriceAlert] {
        store.allAlerts(for: symbol.id)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("هشدار محلی روی همین دستگاه", systemImage: "iphone")
                        .font(.footnote.weight(.semibold))
                    Text("این هشدار فقط روی این گوشی پایش می‌شود و با رسیدن قیمت به سطح هدف، نوتیفیکیشن محلی ارسال می‌کند.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("ثبت هشدار جدید برای \(symbol.ticker)") {
                    Picker("شرط", selection: $isAbove) {
                        Text("بالاتر از ↑").tag(true)
                        Text("پایین‌تر از ↓").tag(false)
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 8) {
                        Text("قیمت هدف")
                        Spacer()
                        TextField(currentPrice.map { MarketFormat.price($0, symbol: symbol) } ?? "0", text: $priceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .font(.marketPrice(15, weight: .semibold))
                            .focused($isPriceFocused)
                            .environment(\.layoutDirection, .leftToRight)
                            .onChange(of: priceText) { _, _ in
                                if errorMessage != nil { errorMessage = nil }
                                if addedMessage != nil { addedMessage = nil }
                            }
                        if !priceText.isEmpty {
                            Button {
                                priceText = ""
                                errorMessage = nil
                                addedMessage = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("پاک کردن قیمت")
                        }
                    }

                    if let base = currentPrice, base > 0 {
                        HStack(spacing: 8) {
                            presetChip(label: "−3%", multiplier: 0.97, above: false, base: base)
                            presetChip(label: "−1%", multiplier: 0.99, above: false, base: base)
                            presetChip(label: "+1%", multiplier: 1.01, above: true, base: base)
                            presetChip(label: "+3%", multiplier: 1.03, above: true, base: base)
                        }
                        .padding(.vertical, 2)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    if let addedMessage {
                        Label(addedMessage, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(MarketTheme.bullish)
                    }

                    Button {
                        addAlert()
                    } label: {
                        HStack {
                            Spacer()
                            Label("افزودن هشدار", systemImage: "bell.badge.plus")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                }

                if !symbolAlerts.isEmpty {
                    Section("هشدارهای این نماد") {
                        ForEach(symbolAlerts) { alert in
                            HStack(spacing: 10) {
                                Image(systemName: alert.triggeredAt != nil ? "checkmark.circle.fill" : (alert.isAbove ? "arrow.up.right" : "arrow.down.right"))
                                    .foregroundStyle(alert.triggeredAt != nil ? MarketTheme.accent : (alert.isAbove ? MarketTheme.bullish : MarketTheme.bearish))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(alert.directionTitle) \(MarketFormat.price(alert.targetPrice, symbol: symbol))")
                                        .font(.marketPrice(13.5, weight: .semibold))
                                    Text(alert.triggeredAt != nil ? "فعال شد" : (alert.isEnabled ? "در حال پایش" : "متوقف"))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { alert.isEnabled },
                                    set: { _ in store.toggle(id: alert.id) }
                                ))
                                .labelsHidden()
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    store.remove(id: alert.id)
                                } label: {
                                    Label("حذف", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("هشدار قیمت (محلی)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("تأیید") {
                        isPriceFocused = false
                    }
                    .fontWeight(.semibold)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("بستن") { dismiss() }
                }
            }
            .onAppear {
                if priceText.isEmpty, let base = currentPrice, base > 0 {
                    let suggested = base * 1.01
                    priceText = Self.editableNumber(suggested, symbol: symbol)
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func presetChip(label: String, multiplier: Double, above: Bool, base: Double) -> some View {
        Button(label) {
            isAbove = above
            priceText = Self.editableNumber(base * multiplier, symbol: symbol)
            errorMessage = nil
            addedMessage = nil
        }
        .font(.marketPrice(12, weight: .semibold))
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity)
    }

    private func addAlert() {
        let normalized = Self.normalizeNumericInput(priceText)
        guard let value = Double(normalized), value.isFinite, value > 0 else {
            errorMessage = "عدد معتبر وارد کنید."
            addedMessage = nil
            return
        }
        errorMessage = nil
        isPriceFocused = false
        store.add(symbol: symbol.id, ticker: symbol.ticker, targetPrice: value, isAbove: isAbove)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        addedMessage = "هشدار در قیمت \(MarketFormat.price(value, symbol: symbol)) ثبت شد."
        priceText = ""
    }

    private static func normalizeNumericInput(_ raw: String) -> String {
        let map: [Character: Character] = [
            "۰": "0", "۱": "1", "۲": "2", "۳": "3", "۴": "4",
            "۵": "5", "۶": "6", "۷": "7", "۸": "8", "۹": "9",
            "٠": "0", "١": "1", "٢": "2", "٣": "3", "٤": "4",
            "٥": "5", "٦": "6", "٧": "7", "٨": "8", "٩": "9",
            "٫": "."
        ]
        var result = ""
        result.reserveCapacity(raw.count)
        for ch in raw {
            if ch == "," || ch == "٬" || ch == " " || ch == "\u{00A0}" || ch == "\u{200F}" || ch == "\u{200E}" {
                continue
            }
            if let mapped = map[ch] {
                result.append(mapped)
            } else {
                result.append(ch)
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func editableNumber(_ value: Double, symbol: MarketSymbol) -> String {
        if symbol.isIranStock || (symbol.isRialOrToman && abs(value) >= 10) { return String(format: "%.0f", value) }
        let raw: String
        if value >= 1000 { raw = String(format: "%.2f", value) }
        else if value >= 1 { raw = String(format: "%.4f", value) }
        else { raw = String(format: "%.6f", value) }
        return MarketFormat.trimTrailingDecimalZeros(raw)
    }
}

// MARK: - All Price Alerts Manager Sheet

struct AllPriceAlertsSheet: View {
    @ObservedObject var store = PriceAlertStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if store.alerts.isEmpty {
                    ContentUnavailableView(
                        "هشداری ثبت نشده",
                        systemImage: "bell.slash",
                        description: Text("از داخل صفحهٔ هر نماد، روی آیکون زنگ بزنید و هشدار قیمت بسازید.")
                    )
                } else {
                    ForEach(store.alerts) { alert in
                        let sym = MarketSymbol.resolve(alert.symbol)
                        HStack(spacing: 10) {
                            Image(systemName: alert.triggeredAt != nil ? "checkmark.circle.fill" : (alert.isAbove ? "arrow.up.right.circle.fill" : "arrow.down.right.circle.fill"))
                                .font(.title3)
                                .foregroundStyle(alert.triggeredAt != nil ? MarketTheme.accent : (alert.isAbove ? MarketTheme.bullish : MarketTheme.bearish))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(alert.ticker)
                                    .font(.marketText(14, weight: .semibold))
                                Text("\(alert.directionTitle) \(MarketFormat.price(alert.targetPrice, symbol: sym))")
                                    .font(.marketPrice(12))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { alert.isEnabled },
                                set: { _ in store.toggle(id: alert.id) }
                            ))
                            .labelsHidden()
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.remove(id: alert.id)
                            } label: {
                                Label("حذف", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .navigationTitle("هشدارهای قیمتی (محلی)")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                Text("هشدارهای قیمتی این بخش محلی و مخصوص همین دستگاه‌اند.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
            .toolbar {
                if store.alerts.contains(where: { $0.triggeredAt != nil }) {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("پاک‌کردن فعال‌شده‌ها") { store.clearTriggered() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("بستن") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}
