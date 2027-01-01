import SwiftUI

/// Unified "where can I trade this signal?" routing layer.
///
/// Three venues are tracked per signal / chart symbol:
/// - **Nobitex**: real USDT margin (`NobitexStore`), keyed by `XXXXUSDT` market.
/// - **WM Markets**: MT5 demo on `WM Markets-Demo` (`MT5Store.snapshot.server`).
/// - **Vittaverse**: MT5 demo on `Vittaverse-Demo` (`MT5Store.snapshot.server`).
///
/// The same resolver is reused by the signals list, the chart tab, the watchlist and the
/// order sheet so availability is never guessed differently in two places.
nonisolated enum VenueKind: String, CaseIterable, Identifiable {
    case nobitex
    case wm
    case vittaverse

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nobitex: return "نوبیتکس"
        case .wm: return "WM Markets"
        case .vittaverse: return "Vittaverse"
        }
    }

    var shortTitle: String {
        switch self {
        case .nobitex: return "نوبیتکس"
        case .wm: return "WM"
        case .vittaverse: return "Vita"
        }
    }

    var systemImage: String {
        switch self {
        case .nobitex: return "chart.bar.xaxis"
        case .wm: return "building.columns"
        case .vittaverse: return "globe.americas"
        }
    }

    var tint: Color {
        switch self {
        case .nobitex: return Color(red: 0.96, green: 0.45, blue: 0.05)
        case .wm: return Color(red: 0.14, green: 0.42, blue: 0.92)
        case .vittaverse: return Color(red: 0.10, green: 0.62, blue: 0.48)
        }
    }

    /// Lowercase fragment expected in `MT5Snapshot.server`.
    var mt5ServerFragment: String {
        switch self {
        case .nobitex: return ""
        case .wm: return "wmmarkets"
        case .vittaverse: return "vittaverse"
        }
    }
}

nonisolated enum VenueAvailability: Equatable {
    /// The venue lists this market and can currently be traded (key/connection ready).
    case tradeable(symbol: String)
    /// The venue lists this market, but trading is currently off (unpaired / no key).
    case listed(symbol: String)
    /// The venue does not list this market (or the category is unsupported).
    case unsupported

    var isTradeable: Bool {
        if case .tradeable = self { return true }
        return false
    }

    var underlyingSymbol: String? {
        switch self {
        case .tradeable(let symbol), .listed(let symbol): return symbol
        case .unsupported: return nil
        }
    }
}

/// One snapshot of all three venues, read once per view render.
struct VenueContext {
    let nobitexMarkets: [String: NobitexMarginMarket]
    let nobitexConnected: Bool
    let nobitexLoading: Bool
    let mt5Quotes: [MT5Quote]
    let mt5Paired: Bool
    let mt5TradingReady: Bool
    let mt5Server: String

    static func current(nobitex: NobitexStore, mt5: MT5Store) -> VenueContext {
        let snapshot = mt5.snapshot
        return VenueContext(
            nobitexMarkets: nobitex.markets,
            nobitexConnected: nobitex.authenticated,
            nobitexLoading: nobitex.loading,
            mt5Quotes: snapshot?.quotes ?? [],
            mt5Paired: mt5.paired,
            mt5TradingReady: mt5.paired && snapshot?.enabled == true,
            mt5Server: snapshot?.server ?? ""
        )
    }

    var activeMT5Venue: VenueKind? {
        let lower = mt5Server.lowercased().filter { $0.isLetter || $0.isNumber }
        if lower.contains("wmmarkets") { return .wm }
        if lower.contains("vittaverse") { return .vittaverse }
        return nil
    }

    // A snapshot only describes the connected broker’s catalogue.
    func matchesSignalFilter(_ kind: VenueKind, signal: OteSignal) -> Bool {
        guard kind == .nobitex || activeMT5Venue == kind else { return false }
        return availability(kind: kind, symbol: signal.symbol, category: signal.category) != .unsupported
    }

    func availability(kind: VenueKind, symbol rawSymbol: String, category: String? = nil) -> VenueAvailability {
        switch kind {
        case .nobitex:
            guard let marginSymbol = VenueRoute.nobitexMarginSymbol(for: rawSymbol, category: category, markets: nobitexMarkets) else {
                return .unsupported
            }
            return nobitexConnected ? .tradeable(symbol: marginSymbol) : .listed(symbol: marginSymbol)
        case .wm, .vittaverse:
            guard mt5Paired, let quote = MT5SymbolHelper.matchQuote(for: rawSymbol, in: mt5Quotes) else {
                return .unsupported
            }
            return activeMT5Venue == kind && mt5TradingReady
                ? .tradeable(symbol: quote.symbol)
                : .listed(symbol: quote.symbol)
        }
    }

    func explanation(kind: VenueKind, availability: VenueAvailability) -> String {
        switch (kind, availability) {
        case (.nobitex, .tradeable):
            return "آمادهٔ سفارش واقعی تعهدی (USDT)"
        case (.nobitex, .listed):
            if nobitexLoading { return "در حال بررسی اتصال نوبیتکس…" }
            return "کلید نوبیتکس متصل نیست — از همین‌جا متصل شوید"
        case (.nobitex, .unsupported):
            if nobitexMarkets.isEmpty { return "فهرست بازارهای نوبیتکس بارگذاری نشده" }
            return "در نوبیتکس بازار تعهدی USDT ندارد"
        case (.wm, _), (.vittaverse, _):
            if !mt5Paired { return "به مک متصل نیست — کد اتصال متاتریدر را وارد کنید" }
            if activeMT5Venue == kind {
                if case .listed = availability, !mt5TradingReady { return "ربات متاتریدر خاموش است" }
                return "آمادهٔ سفارش دمو"
            }
            if let active = activeMT5Venue {
                return "حساب متصل فعلی \(active.title) است؛ برای \(kind.title) روی مک حساب جدا وصل کنید"
            }
            return "این نماد در فهرست نمادهای \(kind.title) نیست"
        }
    }

    /// Venues that should be visible for a symbol: Nobitex when it lists the market or is connected,
    /// MT5 venues only when the bridge is paired (so we know the broker's symbol list).
    func visibleVenues(for rawSymbol: String, category: String? = nil) -> [VenueKind] {
        // Tehran stock exchange is out of scope for all three venues.
        if ChartSymbolCatalog.isIranStock(rawSymbol) { return [] }
        var venues: [VenueKind] = []
        let nobitex = availability(kind: .nobitex, symbol: rawSymbol, category: category)
        let clean = rawSymbol.uppercased().filter { !"/-_ ".contains($0) }
        let cat = (category ?? "").lowercased()
        let isDollarCrypto = (clean.hasSuffix("USDT") || clean.hasSuffix("USDC")) && cat != "crypto_btc"
        // Nobitex is shown for USDT-pair crypto (even before the market list loads) so the
        // user always sees why a BTC-quoted or forex signal has no Nobitex venue.
        if nobitex != .unsupported || isDollarCrypto { venues.append(.nobitex) }
        if mt5Paired { venues.append(contentsOf: [.wm, .vittaverse]) }
        return venues
    }
}

/// MainActor bridge used by `SignalsViewModel` filtering to resolve a venue without importing stores.
@MainActor
enum VenueFilterContext {
    static func availability(_ kind: VenueKind, for signal: OteSignal) -> VenueAvailability {
        let ctx = VenueContext.current(nobitex: NobitexStore.shared, mt5: MT5Store.shared)
        return ctx.availability(kind: kind, symbol: signal.symbol, category: signal.category)
    }
}

nonisolated enum VenueRoute {
    /// Maps an app symbol to a Nobitex USDT margin market id.
    static func nobitexMarginSymbol(
        for rawSymbol: String,
        category: String? = nil,
        markets: [String: NobitexMarginMarket]
    ) -> String? {
        guard !ChartSymbolCatalog.isIranStock(rawSymbol) else { return nil }
        let cat = (category ?? "").lowercased()
        let clean = rawSymbol.uppercased().filter { !"/-_ ".contains($0) }
        guard !clean.isEmpty else { return nil }

        // BTC-quoted pairs (ETH/BTC, OP/BTC, ...) are not Nobitex USDT margin markets.
        if cat == "crypto_btc" { return nil }
        if clean.hasSuffix("BTC") && clean != "BTC" && clean != "BTCUSDT" && clean != "BTCUSD" { return nil }

        // rial pairs (AAVEIRR, ETHIRR, ...) map to their USDT margin quotation.
        if clean.hasSuffix("IRR") || clean.hasSuffix("TMN") {
            let base = String(clean.dropLast(3))
            guard !["XAU", "XAG", "EUR", "GBP", "AUD", "NZD", "USD", "GOLD18"].contains(base) else { return nil }
            let candidate = base + "USDT"
            return markets[candidate] != nil ? candidate : nil
        }

        // Forex / metals / indices / stocks are never Nobitex margin markets.
        if ["forex", "indices", "index", "commodities", "stocks"].contains(cat) { return nil }

        if clean.hasSuffix("USDT"), markets[clean] != nil { return clean }
        if clean.hasSuffix("USDC") {
            let candidate = String(clean.dropLast(4)) + "USDT"
            if markets[candidate] != nil { return candidate }
        }
        if ["XAU", "XAG", "EUR", "GBP", "AUD", "NZD", "USD", "JPY", "CHF", "CAD"].contains(clean) { return nil }
        let candidate = clean + "USDT"
        return markets[candidate] != nil ? candidate : nil
    }
}

// MARK: - Shared SwiftUI badges & venue center

/// Compact colored chips showing whether each venue lists/trades the symbol.
/// Reads stores directly so it updates as soon as Nobitex/MT5 status changes.
struct VenueChipsView: View {
    let symbol: String
    var category: String? = nil
    var compact = true
    var maxCount: Int? = nil

    private let nobitex = NobitexStore.shared
    private let mt5 = MT5Store.shared

    var body: some View {
        let ctx = VenueContext.current(nobitex: nobitex, mt5: mt5)
        let venues = ctx.visibleVenues(for: symbol, category: category)
        let visible = venues.filter { !compact || ctx.availability(kind: $0, symbol: symbol, category: category).isTradeable }
        let shown = maxCount.map { Array(visible.prefix($0)) } ?? visible
        if !shown.isEmpty {
            HStack(spacing: 4) {
                ForEach(shown) { kind in
                    let avail = ctx.availability(kind: kind, symbol: symbol, category: category)
                    VenueChip(kind: kind, availability: avail, compact: compact)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement(children: .combine)
        }
    }
}

struct VenueChip: View {
    let kind: VenueKind
    let availability: VenueAvailability
    var compact = true
    var showTitle = true

    var body: some View {
        let (fg, bg, border, symbolName): (Color, Color, Color, String) = {
            switch availability {
            case .tradeable:
                return (kind.tint, kind.tint.opacity(0.14), kind.tint.opacity(0.40), "checkmark.circle.fill")
            case .listed:
                return (kind.tint.opacity(0.85), kind.tint.opacity(0.07), kind.tint.opacity(0.28), "circle.dashed")
            case .unsupported:
                return (.secondary, Color.secondary.opacity(0.10), Color.secondary.opacity(0.22), "minus.circle")
            }
        }()
        HStack(spacing: 3) {
            Image(systemName: symbolName)
                .font(.system(size: compact ? 8.5 : 10, weight: .bold))
            if showTitle {
                Text(kind.shortTitle)
                    .font(.system(size: compact ? 9 : 10.5, weight: .bold))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(fg)
        .padding(.horizontal, compact ? 5 : 7)
        .padding(.vertical, compact ? 2 : 3)
        .background(bg, in: Capsule())
        .overlay(Capsule().stroke(border, lineWidth: 0.6))
    }
}

/// Unified venue switcher/status sheet opened from Settings, the chart header and signal cards.
/// Lists Nobitex, WM Markets and Vittaverse with live status and lets the user connect or place
/// an order for a selected symbol without hunting through separate settings pages.
struct VenueCenterView: View {
    var initialSymbol: String = ""
    var initialCategory: String? = nil
    @Environment(\.dismiss) private var dismiss
    private let nobitex = NobitexStore.shared
    private let mt5 = MT5Store.shared

    @State private var keyInput = ""
    @State private var pairingInput = ""
    @State private var feedback = ""
    @State private var orderNobitexSymbol: String?
    @State private var orderMT5: MT5OrderTarget?

    private struct MT5OrderTarget: Identifiable {
        let id = UUID()
        let brokerSymbol: String
    }

    private var resolvedSymbol: String {
        let trimmed = initialSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "BTCUSDT" : trimmed
    }

    var body: some View {
        let ctx = VenueContext.current(nobitex: nobitex, mt5: mt5)
        NavigationStack {
            Form {
                Section {
                    ForEach(VenueKind.allCases) { kind in
                        venueSection(kind: kind, ctx: ctx)
                    }
                } header: {
                    Text("محل‌های معامله • وضعیت زنده")
                } footer: {
                    Text("هر سه مقصد در یک صفحه: نوبیتکس (تعهدی واقعی USDT)، WM Markets و Vittaverse (دمو MT5). نشان سبز = آمادهٔ سفارش، حلقه = بازار هست ولی اتصال/کلید لازم است، خط تیره = این نماد آنجا نیست.")
                }

                if !initialSymbol.isEmpty {
                    quickOrderSection(ctx: ctx)
                }
            }
            .navigationTitle("محل معامله")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("بستن") { dismiss() }
                }
            }
            .sheet(item: Binding(
                get: { orderNobitexSymbol.map { IdentifiableString(id: $0) } },
                set: { orderNobitexSymbol = $0?.id }
            )) { item in
                NobitexManualOrderSheet(symbol: item.id)
            }
            .sheet(item: $orderMT5) { target in
                NavigationStack {
                    ManualDemoSheet(baseURL: SignalsViewModel.defaultBaseURL, initialSymbol: initialSymbol.isEmpty ? target.brokerSymbol : initialSymbol, forcedBrokerSymbol: target.brokerSymbol)
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    @ViewBuilder
    private func quickOrderSection(ctx: VenueContext) -> some View {
        let nobitexAvail = ctx.availability(kind: .nobitex, symbol: initialSymbol, category: initialCategory)
        let wmAvail = ctx.availability(kind: .wm, symbol: initialSymbol, category: initialCategory)
        let vitaAvail = ctx.availability(kind: .vittaverse, symbol: initialSymbol, category: initialCategory)
        let hasAny = nobitexAvail.isTradeable || wmAvail.isTradeable || vitaAvail.isTradeable
        Section("سفارش سریع برای \(initialSymbol)") {
            if !hasAny {
                Text("برای این نماد هنوز هیچ مقصدی آماده نیست؛ ابتدا اتصال/کلید را کامل کنید.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if case .tradeable(let marginSymbol) = nobitexAvail {
                Button {
                    orderNobitexSymbol = marginSymbol
                } label: {
                    Label("سفارش تعهدی نوبیتکس \(marginSymbol)", systemImage: VenueKind.nobitex.systemImage)
                }
            }
            if case .tradeable(let brokerSymbol) = wmAvail {
                Button {
                    orderMT5 = MT5OrderTarget(brokerSymbol: brokerSymbol)
                } label: {
                    Label("سفارش دمو WM Markets \(brokerSymbol)", systemImage: VenueKind.wm.systemImage)
                }
            }
            if case .tradeable(let brokerSymbol) = vitaAvail {
                Button {
                    orderMT5 = MT5OrderTarget(brokerSymbol: brokerSymbol)
                } label: {
                    Label("سفارش دمو Vittaverse \(brokerSymbol)", systemImage: VenueKind.vittaverse.systemImage)
                }
            }
        }
    }

    @ViewBuilder
    private func venueSection(kind: VenueKind, ctx: VenueContext) -> some View {
        let avail = ctx.availability(kind: kind, symbol: resolvedSymbol, category: initialCategory)
        let explanation = ctx.explanation(kind: kind, availability: avail)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: kind.systemImage)
                    .foregroundStyle(kind.tint)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.title).font(.subheadline.bold())
                    if !initialSymbol.isEmpty {
                        Text("\(initialSymbol) → \(availLabel(kind: kind, availability: avail))")
                            .font(.caption2)
                            .foregroundStyle(avail.isTradeable ? .green : .secondary)
                    }
                }
                Spacer()
                VenueChip(kind: kind, availability: avail, compact: false, showTitle: false)
            }
            Text(explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
            switch kind {
            case .nobitex:
                nobitexControls(ctx: ctx)
            case .wm, .vittaverse:
                mt5Controls(kind: kind, ctx: ctx)
            }
        }
        .padding(.vertical, 2)
    }

    private func availLabel(kind: VenueKind, availability: VenueAvailability) -> String {
        switch availability {
        case .tradeable(let symbol): return "آماده • \(symbol)"
        case .listed(let symbol): return "بازار موجود • \(symbol)"
        case .unsupported: return "ناموجود"
        }
    }

    @ViewBuilder
    private func nobitexControls(ctx: VenueContext) -> some View {
        if nobitex.authenticated {
            HStack(spacing: 10) {
                if let balance = nobitex.usdtBalance {
                    Text("موجودی: \(balance) USDT")
                        .font(.caption.bold().monospacedDigit())
                        .environment(\.layoutDirection, .leftToRight)
                }
                if let active = nobitex.usdtActiveBalance {
                    Text("آزاد: \(active)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .environment(\.layoutDirection, .leftToRight)
                }
                Spacer()
                Button("قطع", role: .destructive) {
                    nobitex.clearSecrets(removeSaved: true)
                }
                .font(.caption)
            }
            if !nobitex.walletError.isEmpty {
                Text(nobitex.walletError).font(.caption2).foregroundStyle(.orange)
            }
            if !nobitex.positions.isEmpty {
                Text("\(nobitex.positions.count) موقعیت باز تعهدی")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: 6) {
                SecureField("Secret Key نوبیتکس (یک‌بار)", text: $keyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                Button("اتصال") {
                    let key = keyInput
                    keyInput = ""
                    Task {
                        await nobitex.connect(secret: key)
                        feedback = nobitex.authenticated ? "" : nobitex.message
                    }
                }
                .buttonStyle(.borderedProminent)
                .font(.caption.bold())
                .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || nobitex.loading)
            }
            if !feedback.isEmpty {
                Text(feedback).font(.caption2).foregroundStyle(.orange)
            }
            if nobitex.hasSavedSecret {
                Button("اتصال مجدد با کلید ذخیره‌شده") {
                    Task { await nobitex.reconnectSavedSecret() }
                }
                .font(.caption)
            }
        }
    }

    @ViewBuilder
    private func mt5Controls(kind: VenueKind, ctx: VenueContext) -> some View {
        if !mt5.paired {
            HStack(spacing: 6) {
                SecureField("کد اتصال مک (Pairing.txt)", text: $pairingInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                Button("ذخیره و اتصال") {
                    do {
                        try mt5.pair(pairingInput)
                        pairingInput = ""
                        feedback = ""
                        Task { await mt5.refresh() }
                    } catch { feedback = error.localizedDescription }
                }
                .buttonStyle(.borderedProminent)
                .font(.caption.bold())
                .disabled(pairingInput.isEmpty || mt5.sending)
            }
            if !feedback.isEmpty { Text(feedback).font(.caption2).foregroundStyle(.orange) }
        } else if kind == ctx.activeMT5Venue {
            HStack(spacing: 10) {
                if let snap = mt5.snapshot {
                    Text("حساب \(snap.login) • موجودی \(snap.balance.formatted(.number.precision(.fractionLength(0...2)))) دلار")
                        .font(.caption.bold())
                    Spacer()
                    Text(snap.enabled ? "آماده" : "ربات خاموش")
                        .font(.caption2.bold())
                        .foregroundStyle(snap.enabled ? .green : .orange)
                } else {
                    Text(mt5.message.isEmpty ? "در حال اتصال به مک…" : mt5.message)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        } else {
            Text("حساب متصل فعلی: \(mt5.snapshot?.server ?? ctx.mt5Server). برای این بروکر حساب دمو را روی مک عوض و کد اتصال را دوباره ثبت کنید.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

/// Small helper used by sheets in this project (mirrors the private one in MT5Views).
private struct IdentifiableString: Identifiable { let id: String }
