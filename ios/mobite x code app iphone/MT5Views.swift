import CryptoKit
import SwiftUI
import Foundation

private func mtNumber(_ value: Double, digits: Int = 2) -> String {
    value.formatted(.number.precision(.fractionLength(0...digits)))
}

private func mtAutoNumber(_ value: Double) -> String {
    let absVal = abs(value)
    let digits = absVal >= 1000 ? 2 : absVal >= 1 ? 4 : 6
    return mtNumber(value, digits: digits)
}

struct MT5SettingsView: View {
    private let store = MT5Store.shared
    @State private var code = ""
    @State private var error = ""
    @State private var showAllQuotes = false

    var body: some View {
        Form {
            Section("حساب آزمایشی \(store.brokerDisplayName)") {
                Text("حساب‌های دموی Vittaverse و WM Markets و همهٔ نمادهای فعال بروکر (کریپتو، طلا، نقره و فارکس) پشتیبانی می‌شوند.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("مک و آیفون را به یک شبکه وصل کنید. کد اتصال مک (`Pairing.txt`) را وارد کنید. رمز بروکر لازم نیست.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                SecureField("کد اتصال مک", text: $code)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                Button("ذخیره و اتصال به دمو") {
                    do {
                        try store.pair(code)
                        error = ""
                        code = ""
                        Task { await store.refresh() }
                    } catch { self.error = error.localizedDescription }
                }.disabled(code.isEmpty || store.sending)
                if !error.isEmpty { Text(error).foregroundStyle(.orange) }
                if store.paired {
                    Button("بررسی اتصال") { Task { await store.refresh() } }
                }
            }
            if store.paired { DemoAlertSettings() }
            MT5AccountSections(showAllQuotes: $showAllQuotes)
        }
        .navigationTitle("متاتریدر ۵")
        .environment(\.layoutDirection, .rightToLeft)
    }
}

private struct MT5AccountSections: View {
    private let store = MT5Store.shared
    @Binding var showAllQuotes: Bool

    init(showAllQuotes: Binding<Bool> = .constant(false)) {
        _showAllQuotes = showAllQuotes
    }

    var body: some View {
        if !store.message.isEmpty { Text(store.message).foregroundStyle(.orange) }
        if let demo = store.snapshot {
            Section("موجودی آزمایشی به دلار • \(demo.server)") {
                LabeledContent("شماره حساب", value: String(demo.login))
                LabeledContent("موجودی", value: mtNumber(demo.balance))
                LabeledContent("ارزش حساب", value: mtNumber(demo.equity))
                Text(demo.enabled ? "ربات آمادهٔ معاملهٔ آزمایشی است (\(demo.quotes.count) نماد فعال)" : "معاملات خودکار در MT5 خاموش است")
                let previewQuotes = showAllQuotes ? demo.quotes : Array(demo.quotes.prefix(6))
                ForEach(previewQuotes, id: \.symbol) { quote in
                    LabeledContent(quote.symbol, value: "\(mtNumber(quote.bid, digits: quote.priceDigits)) • اسپرد \(mtNumber(quote.spread, digits: 4))٪")
                }
                if demo.quotes.count > 6 {
                    Button(showAllQuotes ? "نمایش کمتر" : "نمایش همهٔ \(demo.quotes.count) نماد") {
                        showAllQuotes.toggle()
                    }
                }
            }
            Section("موقعیت‌های باز حساب دمو") {
                if demo.positions.isEmpty { Text("موقعیت بازی ندارید.") }
                ForEach(demo.positions) { position in
                    VStack(alignment: .leading) {
                        Text("\(position.symbol) • \(position.buy ? "خرید" : "فروش") • \(mtNumber(position.lots, digits: 5)) لات")
                        Text("ورود \(mtAutoNumber(position.price)) • سود و زیان \(mtNumber(position.pnl)) دلار")
                        Text("حد ضرر \(mtAutoNumber(position.sl)) • حد سود \(mtAutoNumber(position.tp))")
                        if position.sl == 0 || position.tp == 0 {
                            Text("حدهای این موقعیت را در متاتریدر بررسی کنید.").foregroundStyle(.red)
                        }
                    }
                }
            }
        }
    }
}

private struct MT5RecordView: View {
    let record: MT5Record
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if record.signal.hasPrefix("manual:") {
                Label("معاملهٔ دستی دمو", systemImage: "hand.tap").foregroundStyle(.blue)
            }
            Text("\(record.symbol) • \(record.buy ? "خرید" : "فروش") • \(record.title)").bold()
            Text(Date(timeIntervalSince1970: (record.openedAt ?? record.created) / 1000), format: .dateTime.month().day().hour().minute())
                .font(.caption).foregroundStyle(.secondary)
            if let lots = record.lots, let price = record.price {
                Text("حجم \(mtNumber(lots, digits: 5)) لات • ورود \(mtAutoNumber(price))")
            }
            Text("ریسک \(mtNumber(record.risk)) دلار • حد ضرر \(mtAutoNumber(record.sl)) • حد سود \(mtAutoNumber(record.tp))")
            if let pnl = record.pnl {
                Text("سود و زیان تحقق‌یافته \(mtNumber(pnl)) دلار")
                    .foregroundStyle(pnl < 0 ? Color.red : .primary)
            }
            if let lots = record.lots, let contract = record.contract, let price = record.price {
                Text("مقدار \(mtNumber(lots * contract, digits: 6)) • ارزش ورود \(mtNumber(lots * contract * price)) دلار")
                Text("ریسک اولیه تا حد ضرر \(mtNumber(abs(price - record.sl) * lots * contract)) دلار")
            }
            if let positionID = record.positionID, let live = MT5Store.shared.snapshot?.positions.first(where: { $0.positionID == positionID }) {
                Text("حجم باز \(mtNumber(live.lots, digits: 5)) لات • سود و زیان شناور \(mtNumber(live.pnl)) دلار")
                    .foregroundStyle(live.pnl < 0 ? Color.red : .green)
            }
            if let exit = record.exitPrice {
                Text("\(record.status == "closed" ? record.outcome : "خروج جزئی") • میانگین خروج \(mtAutoNumber(exit))").bold()
                Text("حجم بسته‌شده \(mtNumber(record.closedLots ?? 0, digits: 5)) لات")
            }
            if let date = record.closedAt {
                LabeledContent("زمان خروج") {
                    Text(Date(timeIntervalSince1970: date / 1000), format: .dateTime.month().day().hour().minute().second())
                }
            }
            if let gross = record.gross {
                Text("ناخالص \(mtNumber(gross)) • کمیسیون \(mtNumber(record.commission ?? 0)) • سواپ \(mtNumber(record.swap ?? 0)) • هزینه \(mtNumber(record.fee ?? 0)) دلار")
            }
            if let exitTicket = record.exitTicket { Text("شمارهٔ خروج \(exitTicket)").font(.caption) }
            if let state = record.telegramState {
                Label(state == "sent" ? "هشدار تلگرام ارسال شد" : "هشدار در صف تلگرام", systemImage: "paperplane").font(.caption)
            }
            if let ticket = record.ticket, ticket != "0" { Text("شمارهٔ اجرا \(ticket)").font(.caption) }
        }.font(.subheadline)
    }
}

struct MT5Journal: View {
    private let store = MT5Store.shared
    @State private var showAllQuotes = false
    var body: some View {
        List {
            MT5AccountSections(showAllQuotes: $showAllQuotes)
            let groups = Dictionary(grouping: store.records) { $0.broker ?? "بروکر ثبت‌نشده • سوابق قدیمی" }
            ForEach(groups.keys.sorted(), id: \.self) { broker in
                let rows = groups[broker] ?? []
                DemoReport(records: rows, manual: true, broker: broker)
                DemoReport(records: rows, manual: false, broker: broker)
            }
            if !store.paired { NavigationLink("اتصال متاتریدر") { MT5SettingsView() } }
        }
        .navigationTitle("ژورنال دموی متاتریدر")
        .environment(\.layoutDirection, .rightToLeft)
        .refreshable { await store.refresh() }
    }
}

nonisolated enum MT5SymbolHelper {
    private static let aliases: [String: [String]] = [
        "DOGE": ["DOGE", "DOG"],
        "DOG": ["DOG", "DOGE"],
        "LINK": ["LINK", "LNK"],
        "LNK": ["LNK", "LINK"],
        "SHIB": ["SHIB", "1000SHIB"],
        "PEPE": ["PEPE", "1000PEPE"],
        "BONK": ["BONK", "1000BONK"],
        "FLOKI": ["FLOKI", "1000FLOKI"]
    ]

    private static let reverseChartAliases: [String: String] = [
        "DOGUSD": "DOGEUSDT",
        "LNKUSD": "LINKUSDT",
        "1000SHIBUSD": "SHIBUSDT",
        "1000PEPEUSD": "PEPEUSDT",
        "1000BONKUSD": "BONKUSDT",
        "1000FLOKIUSD": "FLOKIUSDT"
    ]

    private static let directChartSymbols: Set<String> = [
        "XAUUSD", "XAGUSD", "EURUSD", "GBPUSD", "AUDUSD", "NZDUSD", "USDJPY", "USDCHF", "USDCAD"
    ]

    static func stripBrokerSuffix(_ raw: String) -> String {
        var s = raw.uppercased().filter { !"/-_ ".contains($0) }
        for suffix in ["@", ".V", ".M", ".C", ".RAW", ".ECN", ".PRO", ".I", "I"] where s.hasSuffix(suffix) && s.count > suffix.count + 3 {
            s.removeLast(suffix.count)
            break
        }
        return s
    }

    static func normalizedBase(_ raw: String) -> String? {
        guard !ChartSymbolCatalog.isIranStock(raw) else { return nil }
        var value = stripBrokerSuffix(raw)
        if value.hasSuffix("USDT") || value.hasSuffix("USDC") {
            value.removeLast(4)
        } else if value.hasSuffix("USD") && value.count > 3 && !directChartSymbols.contains(value) {
            value.removeLast(3)
        }
        return value.isEmpty ? nil : value
    }

    static func matchQuote(for rawSymbol: String, in quotes: [MT5Quote]) -> MT5Quote? {
        guard !ChartSymbolCatalog.isIranStock(rawSymbol) else { return nil }
        let clean = rawSymbol.uppercased().filter { !"/-_ ".contains($0) }
        if clean.hasSuffix("BTC") && clean != "BTC" && clean != "BTCUSDT" && clean != "BTCUSD" {
            return nil
        }

        if let exact = quotes.first(where: { $0.symbol.uppercased() == clean }) {
            return exact
        }
        if let strippedExact = quotes.first(where: { stripBrokerSuffix($0.symbol) == clean }) {
            return strippedExact
        }

        var base = clean
        if base.hasSuffix("USDT") || base.hasSuffix("USDC") {
            base.removeLast(4)
        } else if base.hasSuffix("USD") && base.count > 3 {
            base.removeLast(3)
        }
        let candidates = aliases[base] ?? [base]
        for candidate in candidates {
            for suffix in ["USDT", "USD"] {
                let target = candidate + suffix
                if let match = quotes.first(where: { stripBrokerSuffix($0.symbol) == target }) {
                    return match
                }
            }
        }
        return nil
    }

    static func chartSymbol(forBrokerSymbol raw: String) -> String {
        let clean = stripBrokerSuffix(raw)
        if let mapped = reverseChartAliases[clean] { return mapped }
        if directChartSymbols.contains(clean) { return clean }
        if clean.hasSuffix("USDT") { return clean }
        if clean.hasSuffix("USD") && clean.count > 3 {
            return String(clean.dropLast(3)) + "USDT"
        }
        return clean
    }
}

/// Unified "where can I trade this signal?" panel: shows Nobitex, WM Markets and Vittaverse
/// with live availability chips and lets the user open the matching order form inline.
struct SignalExecutionCard: View {
    let signal: OteSignal
    let entryPrice: Double
    let stopLoss: Double
    let rrRatio: Double
    let onOrderSubmitted: (() -> Void)?

    private let nobitexStore = NobitexStore.shared
    private let mt5Store = MT5Store.shared
    @State private var expandedVenue: VenueKind?
    @State private var showVenueCenter = false

    var body: some View {
        let ctx = VenueContext.current(nobitex: nobitexStore, mt5: mt5Store)
        let venues = ctx.visibleVenues(for: signal.symbol, category: signal.category).filter {
            ctx.matchesSignalFilter($0, signal: signal)
        }
        if !ChartSymbolCatalog.isIranStock(signal.symbol) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Label("محل معامله", systemImage: "arrow.triangle.branch")
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    Button {
                        showVenueCenter = true
                    } label: {
                        Label("مدیریت اتصال‌ها", systemImage: "gearshape")
                            .font(.caption2.bold())
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                if venues.isEmpty {
                    Text(ctx.mt5Paired ? "برای این نماد بازار منطبق پیدا نشد" : "بازار منطبق پیدا نشد · متاتریدر متصل نیست")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                ForEach(venues) { kind in
                    let avail = ctx.availability(kind: kind, symbol: signal.symbol, category: signal.category)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            VenueChip(kind: kind, availability: avail, compact: false, showTitle: true)
                            Text(ctx.explanation(kind: kind, availability: avail))
                                .font(.caption2)
                                .foregroundStyle(avail.isTradeable ? .green : .secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            if avail.isTradeable {
                                Button(expandedVenue == kind ? "بستن" : "سفارش") {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        expandedVenue = expandedVenue == kind ? nil : kind
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(kind.tint)
                                .controlSize(.small)
                                .font(.caption.bold())
                            }
                        }

                        if expandedVenue == kind && avail.isTradeable {
                            switch kind {
                            case .nobitex:
                                if let marginSymbol = avail.underlyingSymbol {
                                    NobitexSignalTradeCard(
                                        orderID: signal.id,
                                        symbol: marginSymbol,
                                        buy: signal.isBuy,
                                        entry: entryPrice,
                                        stop: stopLoss,
                                        rr: rrRatio
                                    )
                                    .id("nbx-\(signal.id)-\(marginSymbol)")
                                }
                            case .wm, .vittaverse:
                                if let brokerSymbol = avail.underlyingSymbol,
                                   let quote = mt5Store.snapshot?.quotes.first(where: { $0.symbol == brokerSymbol }) {
                                    MT5TradeCard(orderID: signal.id, quote: quote,
                                                 buy: signal.isBuy, entry: entryPrice, stop: stopLoss, rr: rrRatio)
                                        .id("mt5-\(signal.id)-\(quote.symbol)")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(avail.isTradeable ? kind.tint.opacity(0.35) : Color.secondary.opacity(0.18), lineWidth: 0.7)
                    )
                }
            }
            .environment(\.layoutDirection, .rightToLeft)
            .onChange(of: signal.id) { _, _ in expandedVenue = nil }
            .sheet(isPresented: $showVenueCenter) {
                VenueCenterView(initialSymbol: signal.symbol, initialCategory: signal.category)
            }
        }
    }
}

struct MT5TradeCard: View {
    let orderID: String
    let quote: MT5Quote
    let buy: Bool
    let entry, stop, rr: Double
    private let store = MT5Store.shared
    @State private var risk = 5.0
    @State private var confirm: MT5Plan?
    @State private var feedback = ""

    var body: some View {
        let symbol = quote.symbol
        VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("متاتریدر ۵ • \(store.brokerDisplayName)").bold().foregroundStyle(.blue)
                    Spacer()
                    Text(symbol).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if !feedback.isEmpty { Text(feedback).foregroundStyle(.orange) }
                if !store.paired {
                    Text("در تنظیمات متاتریدر، کد اتصال مک را وارد کنید.")
                } else if let record = store.records.first(where: { $0.signal == orderID }),
                          !["expired", "rejected"].contains(record.status) {
                    MT5RecordView(record: record)
                } else if let demo = store.snapshot {
                    if let record = store.records.first(where: { $0.signal == orderID }) {
                        Text(record.title).foregroundStyle(.orange)
                    }
                    Text("موجودی آزمایشی \(mtNumber(demo.balance)) دلار")
                    let liveQuote = demo.quotes.first(where: { $0.symbol == symbol }) ?? quote
                    Text("\(symbol) • قیمت \(mtNumber(buy ? liveQuote.ask : liveQuote.bid, digits: liveQuote.priceDigits)) • اسپرد \(mtNumber(liveQuote.spread, digits: 4))٪")
                    HStack {
                        Text("ریسک دلاری")
                        TextField("ریسک", value: $risk, format: .number)
                            .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    HStack {
                        ForEach([5,10,20,50], id: \.self) { value in
                            Button("$\(value)") { risk = Double(value) }.buttonStyle(.bordered)
                        }
                    }
                    preview(liveQuote, demo: demo)
                } else {
                    Text(store.message.isEmpty ? "در حال اتصال به مک…" : store.message)
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.blue.opacity(0.25), lineWidth: 0.7))
        .environment(\.layoutDirection, .rightToLeft)
        .alert(item: $confirm) { plan in
            let side = plan.buy ? "خرید" : "فروش"
            let d = quote.priceDigits
            let details = "\(side) \(plan.symbol) • \(mtNumber(plan.lots, digits: 5)) لات\nریسک هدف \(mtNumber(plan.risk)) دلار\nحد ضرر \(mtNumber(plan.sl, digits: d)) • حد سود \(mtNumber(plan.tp, digits: d))\nحجم نهایی با قیمت بروکر بررسی می‌شود. کارمزد و لغزش ممکن است زیان را بیشتر کنند."
            return Alert(title: Text("تأیید سفارش آزمایشی"), message: Text(details),
                primaryButton: .default(Text("ارسال به حساب دمو")) {
                    Task {
                        await store.submit(plan)
                        feedback = store.message
                    }
                }, secondaryButton: .cancel(Text("انصراف")))
        }
    }

    private func preview(_ liveQuote: MT5Quote, demo: MT5Snapshot) -> some View {
        let result = Result {
            try MT5Plan(signal: orderID, quote: liveQuote, buy: buy, entry: entry, loss: stop, rr: rr, risk: risk)
        }
        let d = liveQuote.priceDigits
        return Group {
            switch result {
            case .failure(let error): Text(error.localizedDescription).foregroundStyle(.orange)
            case .success(let plan):
                Text("حجم تقریبی \(mtNumber(plan.lots, digits: 5)) لات • نسبت سود به ریسک \(mtNumber(rr))")
                Text("حد ضرر \(mtNumber(plan.sl, digits: d)) • حد سود \(mtNumber(plan.tp, digits: d))")
                if !demo.enabled {
                    Text("مجوز معاملهٔ ربات در متاتریدر خاموش است.")
                } else if demo.positions.contains(where: { $0.symbol == liveQuote.symbol }) {
                    Text("برای این نماد موقعیت باز دارید.")
                } else {
                    Button("بررسی سفارش دمو") { confirm = plan }
                        .buttonStyle(.borderedProminent).disabled(store.sending)
                }
            }
        }
    }
}

struct ManualDemoSheet: View {
    let baseURL: String
    @Environment(\.dismiss) private var dismiss
    @State private var selectedSymbol: String
    @State private var buy = true
    private let store = MT5Store.shared

    init(baseURL: String, initialSymbol: String, forcedBrokerSymbol: String? = nil) {
        self.baseURL = baseURL
        let quotes = MT5Store.shared.snapshot?.quotes ?? []
        if let forced = forcedBrokerSymbol, !forced.isEmpty {
            _selectedSymbol = State(initialValue: forced)
        } else if let matched = MT5SymbolHelper.matchQuote(for: initialSymbol, in: quotes) {
            _selectedSymbol = State(initialValue: matched.symbol)
        } else if let first = quotes.first?.symbol {
            _selectedSymbol = State(initialValue: first)
        } else {
            _selectedSymbol = State(initialValue: initialSymbol.uppercased().hasPrefix("ETH") ? "ETHUSD" : "BTCUSD")
        }
    }

    private var availableQuotes: [MT5Quote] {
        let quotes = store.snapshot?.quotes ?? []
        let priority = ["BTCUSD", "ETHUSD", "SOLUSD", "XRPUSD", "XAUUSD", "XAGUSD", "EURUSD", "GBPUSD"]
        return quotes.sorted { a, b in
            let ia = priority.firstIndex(where: { MT5SymbolHelper.stripBrokerSuffix(a.symbol) == $0 }) ?? Int.max
            let ib = priority.firstIndex(where: { MT5SymbolHelper.stripBrokerSuffix(b.symbol) == $0 }) ?? Int.max
            if ia != ib { return ia < ib }
            return a.symbol < b.symbol
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack {
                    if !availableQuotes.isEmpty {
                        Menu {
                            ForEach(availableQuotes, id: \.symbol) { q in
                                Button {
                                    selectedSymbol = q.symbol
                                } label: {
                                    HStack {
                                        Text(q.symbol)
                                        if q.symbol == selectedSymbol { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        } label: {
                            Label(selectedSymbol, systemImage: "chevron.down")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .disabled(store.sending)
                    } else {
                        Picker("نماد", selection: $selectedSymbol) {
                            Text("BTCUSD").tag("BTCUSD")
                            Text("ETHUSD").tag("ETHUSD")
                        }
                        .pickerStyle(.segmented)
                        .disabled(store.sending)
                    }
                    Picker("جهت", selection: $buy) {
                        Text("لانگ").tag(true)
                        Text("شورت").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .disabled(store.sending)
                }
                .padding(.horizontal)
                if !store.paired {
                    ContentUnavailableView("اتصال به مک لازم است", systemImage: "desktopcomputer",
                        description: Text("در تنظیمات متاتریدر ۵ کد اتصال مک را وارد کنید."))
                } else {
                    ManualDemoTicket(baseURL: baseURL, brokerSymbol: selectedSymbol, buy: buy)
                        .id(selectedSymbol + (buy ? "-buy" : "-sell"))
                }
            }
            .navigationTitle("معاملهٔ دستی • \(store.brokerDisplayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("بستن") { dismiss() }.disabled(store.sending)
                }
            }
        }
        .interactiveDismissDisabled(store.sending)
        .environment(\.layoutDirection, .rightToLeft)
    }
}

private struct ManualDemoTicket: View {
    let baseURL, brokerSymbol: String
    let buy: Bool
    private let store = MT5Store.shared
    @State private var orderID = "manual:" + UUID().uuidString
    @State private var stop: Double?
    @State private var target: Double?
    @State private var interacting = false

    private var quote: MT5Quote? {
        store.snapshot?.quotes.first(where: { $0.symbol == brokerSymbol })
    }

    private var price: Double? {
        guard let quote else { return nil }
        return buy ? quote.ask : quote.bid
    }

    // Anchor both handles once. Live quotes must never move the user's stop or target.
    private func reset(_ entry: Double, quote: MT5Quote) {
        stop = quote.roundPrice(entry * (buy ? 0.995 : 1.005))
        target = quote.roundPrice(entry * (buy ? 1.01 : 0.99))
    }

    var body: some View {
        let chartSym = MT5SymbolHelper.chartSymbol(forBrokerSymbol: brokerSymbol)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let record = store.records.first(where: { $0.signal == orderID }) {
                    MT5RecordView(record: record)
                    Text("وضعیت سفارش را در ژورنال دموی متاتریدر دنبال کنید.")
                } else if let quote, let entry = price, let stop, let target {
                    let levels = TradePositionLevels(manualEntry: entry, stop: stop, target: target)
                    let minTick = quote.effectiveTick
                    Text("چارت \(chartSym) • ورود بازار با قیمت بروکر \(brokerSymbol)")
                        .font(.caption).foregroundStyle(.secondary)
                    LiveChartPanel(baseURL: baseURL, symbol: chartSym, interval: "5m",
                        fixedHeight: 300, tradeLevels: levels, usesServerStyle: false,
                        onChartInteractionChange: { interacting = $0 },
                        onTargetPriceDrag: { value in
                            self.target = quote.roundPrice(max(minTick, value))
                        },
                        onStopPriceDrag: { value in
                            self.stop = quote.roundPrice(max(minTick, value))
                        })
                        .environment(\.layoutDirection, .leftToRight)
                    HStack {
                        Text("دستگیره‌های SL و TP را روی چارت بکشید.")
                        Spacer()
                        Button("بازنشانی") { reset(entry, quote: quote) }
                    }.font(.footnote)
                    TradePositionLevelsView(levels: levels, reference: mtNumber(entry, digits: quote.priceDigits), compact: true)
                    if buy ? stop < entry && entry < target : target < entry && entry < stop {
                        MT5TradeCard(orderID: orderID, quote: quote, buy: buy, entry: entry, stop: stop, rr: levels.ratio)
                    } else {
                        Text("برای جهت انتخابی، حد سود و ضرر را در دو طرف قیمت ورود قرار دهید.")
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text(store.message.isEmpty ? "منتظر قیمت تازهٔ بروکر برای \(brokerSymbol)…" : store.message)
                    Button("بررسی اتصال") { Task { await store.refresh() } }
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .scrollDisabled(interacting)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: price, initial: true) { _, value in
            if stop == nil, let value, let quote { reset(value, quote: quote) }
        }
    }
}

private struct DemoReport: View {
    let records: [MT5Record]
    let manual: Bool
    let broker: String

    var body: some View {
        let items = records.filter { $0.signal.hasPrefix("manual:") == manual }
        let closed = items.filter { $0.status == "closed" }
        let filled = items.filter { $0.status == "filled" }
        let amounts = closed.compactMap(\.pnl)
        let net = amounts.reduce(0,+)
        Section {
            if items.isEmpty {
                Text("هنوز سفارشی ثبت نشده است.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ورود ثبت‌شده بدون خروج نهایی \(filled.count) • بسته \(closed.count) • سایر سفارش‌ها \(items.count - filled.count - closed.count)")
                    let targetCount = closed.filter { $0.exitReason == "target" }.count
                    let stopCount = closed.filter { $0.exitReason == "stop" }.count
                    let manualCount = closed.filter { $0.exitReason == "manual" }.count
                    let stopoutCount = closed.filter { $0.exitReason == "stopout" }.count
                    Text("تارگت \(targetCount) • استاپ \(stopCount) • دستی \(manualCount)\(stopoutCount > 0 ? " • اجباری \(stopoutCount)" : "")")
                    LabeledContent("خالص معاملات بسته", value: amounts.count == closed.count ? "\(mtNumber(net)) دلار" : "اطلاعات ناقص")
                        .bold().foregroundStyle(net < 0 ? Color.red : .primary)
                }
                .font(.subheadline.monospacedDigit())
                ForEach(items) { item in MT5RecordView(record: item) }
            }
        } header: {
            Text("\(broker) • \(manual ? "دستی" : "سیگنال") • دمو")
        } footer: {
            Text("از ۳۰۰ سفارش اخیر دمو • مبالغ به دلار")
        }
    }
}

private struct DemoAlertSettings: View {
    private let store = MT5Store.shared
    @State private var token = ""
    @State private var chat = ""
    @State private var feedback = ""
    @State private var saving = false

    var body: some View {
        Section("هشدار معاملات و گزارش تلگرام") {
            DisclosureGroup(store.telegramConfigured ? "تلگرام تنظیم شده • تغییر مقصد" : "تنظیم تلگرام") {
                SecureField("توکن ربات تلگرام", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                TextField("شناسهٔ عددی چت", text: $chat)
                    .environment(\.layoutDirection, .leftToRight)
                Text("توکن و مقصد روی مک رمزگذاری می‌شوند. هشدارهای در صف هم به این چت می‌روند.").font(.caption)
                Button("ذخیره روی مک") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            try await store.configureTelegram(token: token.trimmingCharacters(in: .whitespacesAndNewlines),
                                                              chat: chat.trimmingCharacters(in: .whitespacesAndNewlines))
                            feedback = "تنظیمات ذخیره شد. تحویل پیام هنوز بررسی نشده است."
                            token = ""
                            chat = ""
                        } catch { feedback = error.localizedDescription }
                    }
                }.disabled(saving || token.isEmpty || chat.isEmpty)
                if !feedback.isEmpty { Text(feedback).font(.caption) }
            }
            Text("هشدار داخل برنامه هنگام اتصال به مک نمایش داده می‌شود. برای تلگرام مک و ربات باید فعال باشند.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Nobitex Live Margin Trading & Signal Execution

nonisolated enum NobitexSymbolHelper {
    static func resolve(_ rawSymbol: String, markets: [String: NobitexMarginMarket]) -> String? {
        guard !ChartSymbolCatalog.isIranStock(rawSymbol) else { return nil }
        let clean = rawSymbol.uppercased().filter { !"/-_ ".contains($0) }
        if clean.hasSuffix("BTC") && clean != "BTC" && clean != "BTCUSDT" && clean != "BTCUSD" {
            return nil
        }
        if !markets.isEmpty {
            return NobitexStore.resolveMarginSymbol(for: rawSymbol, in: markets)
        }
        if clean.hasSuffix("USDT") { return clean }
        if clean.hasSuffix("USDC") || clean.hasSuffix("USD") {
            let base = clean.hasSuffix("USD") ? String(clean.dropLast(3)) : String(clean.dropLast(4))
            guard !["XAU", "XAG", "EUR", "GBP", "AUD", "NZD"].contains(base) else { return nil }
            return base + "USDT"
        }
        return nil
    }
}

struct NobitexPanel: View {
    var initialSymbol = ""
    private let store = NobitexStore.shared
    @AppStorage("nobitex.margin.maxBudget") private var maxBudgetUSDT = 10.0
    @AppStorage("nobitex.margin.defaultLeverage") private var defaultLeverage = 1
    @AppStorage("nobitex.margin.maxSpreadPct") private var maxSpreadPct = 0.15

    @State private var secretInput = ""
    @State private var query = ""
    @State private var orderSheetSymbol: String?
    @State private var showVenueCenter = false

    private var quickSymbol: String? {
        guard !initialSymbol.isEmpty,
              !ChartSymbolCatalog.isIranStock(initialSymbol) else { return nil }
        let resolved = VenueRoute.nobitexMarginSymbol(for: initialSymbol, markets: store.markets)
            ?? NobitexSymbolHelper.resolve(initialSymbol, markets: store.markets)
        guard let resolved, let market = store.markets[resolved],
              market.buyEnabled || market.sellEnabled else { return nil }
        return resolved
    }

    var body: some View {
        List {
            Section {
                if store.authenticated {
                    HStack(spacing: 8) {
                        Label("متصل", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                            .font(.subheadline.bold())
                        Spacer()
                        Button("قطع اتصال", role: .destructive) {
                            store.clearSecrets(removeSaved: true)
                        }
                        .font(.caption.bold())
                    }
                    if let balance = store.usdtBalance {
                        LabeledContent("موجودی کل تعهدی") {
                            Text("\(balance) USDT")
                                .bold().monospacedDigit()
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    if let active = store.usdtActiveBalance {
                        LabeledContent("آزاد / قابل معامله") {
                            Text("\(active) USDT")
                                .foregroundStyle(.green)
                                .monospacedDigit()
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    if let blocked = store.usdtBlockedBalance, (NobitexDecimal.parse(blocked) ?? 0) > 0 {
                        LabeledContent("درگیر در سفارش/پوزیشن") {
                            Text("\(blocked) USDT")
                                .foregroundStyle(.orange)
                                .monospacedDigit()
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    if let spot = store.spotUsdtBalance {
                        LabeledContent("موجودی اسپات") {
                            Text("\(spot) USDT")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .environment(\.layoutDirection, .leftToRight)
                        }
                        if (NobitexDecimal.parse(store.usdtBalance ?? "0") ?? 0) == 0,
                           (NobitexDecimal.parse(spot) ?? 0) > 0 {
                            Text("تتر شما در کیف‌پول اسپات است؛ برای معاملهٔ تعهدی آن را در نوبیتکس به کیف‌پول تعهدی منتقل کنید.")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    if !store.walletError.isEmpty {
                        Text(store.walletError).font(.caption).foregroundStyle(.orange)
                    }
                } else {
                    Text("Secret Key را یک‌بار وارد کنید تا روی همان گوشی ذخیره بماند و هر بار وارد نکنید.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    SecureField("Secret Key نوبیتکس", text: $secretInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .environment(\.layoutDirection, .leftToRight)
                    Button("ذخیره و اتصال") {
                        let key = secretInput
                        secretInput = ""
                        Task { await store.connect(secret: key) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(secretInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.loading)
                    if store.hasSavedSecret {
                        Button("اتصال مجدد با کلید ذخیره‌شده") {
                            Task { await store.reconnectSavedSecret() }
                        }
                        .font(.caption)
                    }
                }
                if store.loading { ProgressView() }
                if !store.message.isEmpty {
                    Text(store.message).font(.caption).foregroundStyle(.orange)
                }
                if let updated = store.updated {
                    LabeledContent("آخرین دریافت", value: updated.formatted(date: .omitted, time: .standard))
                        .font(.caption)
                }
            } header: {
                Text("حساب تعهدی نوبیتکس • USDT")
            }

            if let quickSymbol {
                Section {
                    Button {
                        orderSheetSymbol = quickSymbol
                    } label: {
                        Label("سفارش تعهدی \(quickSymbol)", systemImage: "bolt.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                }
            }

            Section {
                ForEach(store.positions) { position in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(position.srcCurrency.uppercased() + "/" + position.dstCurrency.uppercased()).bold()
                            Spacer()
                            Text("\(position.side.uppercased()) • \(position.leverage ?? "—")×")
                                .font(.caption.bold())
                        }
                        if let entry = position.entryPrice, let amount = position.amount {
                            Text("مقدار \(amount) • ورود \(entry)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let pnl = position.unrealizedPNL {
                            Text("سود/زیان شناور: \(pnl) USDT \(position.unrealizedPNLPercent.map { "(\($0)٪)" } ?? "")")
                                .font(.caption)
                                .foregroundStyle(pnl.hasPrefix("-") ? .red : .green)
                        }
                    }
                }
                if !store.positionsError.isEmpty {
                    Text(store.positionsError).font(.caption).foregroundStyle(.orange)
                } else if store.positions.isEmpty {
                    Text("موقعیت تعهدی فعالی ندارید.").foregroundStyle(.secondary)
                }
                if store.hasMorePositions {
                    Text("فقط صفحهٔ اول نمایش داده شده است.").font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("موقعیت‌های باز")
            }

            if !store.receipts.isEmpty {
                Section("رسید سفارش‌های ثبت‌شده در اپ") {
                    ForEach(store.receipts) { receipt in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("\(receipt.symbol) • \(receipt.buy ? "خرید" : "فروش") • \(receipt.leverage)×").bold()
                                Spacer()
                                Text("#\(receipt.orderID)").font(.caption.monospaced())
                            }
                            Text("حجم \(receipt.amount) • ورود \(receipt.price) • بودجه \(receipt.budgetUSDT) USDT")
                                .font(.caption)
                            Text(receipt.exitSummary)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("تنظیمات") {
                Picker("سقف بودجه هر سفارش", selection: $maxBudgetUSDT) {
                    Text("۱۰ تتر").tag(10.0)
                    Text("۲۵ تتر").tag(25.0)
                    Text("۵۰ تتر").tag(50.0)
                    Text("۱۰۰ تتر").tag(100.0)
                }
                Picker("اهرم پیش‌فرض", selection: $defaultLeverage) {
                    Text("۱× (بدون اهرم)").tag(1)
                    Text("۲×").tag(2)
                    Text("۳×").tag(3)
                    Text("۵×").tag(5)
                }
                Picker("سقف اسپرد مجاز", selection: $maxSpreadPct) {
                    Text("۰٫۱۵٪").tag(0.15)
                    Text("۰٫۲۵٪").tag(0.25)
                    Text("۰٫۵۰٪").tag(0.50)
                }
            }

            let symbols = store.usdtMarketSymbols
            if !symbols.isEmpty {
                Section {
                    TextField("جستجوی نماد", text: $query).autocorrectionDisabled()
                    ForEach(symbols.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { symbol in
                        if let market = store.markets[symbol] {
                            let book = store.books[symbol]
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(verbatim: symbol).bold()
                                    Spacer()
                                    Text("اهرم تا \(market.maxLeverage)×")
                                        .font(.caption).foregroundStyle(.secondary)
                                    if market.buyEnabled || market.sellEnabled {
                                        Button("سفارش") { orderSheetSymbol = symbol }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                            .font(.caption)
                                    }
                                }
                                Text("خرید \(book?.asks.first?.first ?? "—")  ·  فروش \(book?.bids.first?.first ?? "—")")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .monospacedDigit().environment(\.layoutDirection, .leftToRight)
                                if let spread = book?.spreadPct {
                                    Text("اسپرد \(mtNumber(spread, digits: 4))٪")
                                        .font(.caption2)
                                        .foregroundStyle(spread <= maxSpreadPct ? Color.secondary : Color.orange)
                                }
                            }
                            .font(.subheadline)
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("بازارهای تعهدی تتری • \(symbols.count)")
                }
            }
        }
        .navigationTitle("نوبیتکس")
        .environment(\.layoutDirection, .rightToLeft)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("تازه‌سازی", systemImage: "arrow.clockwise") {
                    Task { await store.refresh() }
                }.disabled(store.loading)
            }
        }
        .sheet(item: Binding(
            get: { orderSheetSymbol.map { IdentifiableString(id: $0) } },
            set: { orderSheetSymbol = $0?.id }
        )) { item in
            NobitexManualOrderSheet(symbol: item.id)
        }
        .onAppear {
            if !initialSymbol.isEmpty && query.isEmpty {
                query = initialSymbol.uppercased().replacingOccurrences(of: "/", with: "")
            }
            Task { await store.refresh() }
        }
    }
}

private struct IdentifiableString: Identifiable { let id: String }

private struct NobitexSignalTradeCard: View {
    let orderID, symbol: String
    let buy: Bool
    let entry, stop, rr: Double

    private let store = NobitexStore.shared
    @AppStorage("nobitex.margin.maxBudget") private var maxBudgetUSDT = 10.0
    @AppStorage("nobitex.margin.defaultLeverage") private var defaultLeverage = 1
    @AppStorage("nobitex.margin.maxSpreadPct") private var maxSpreadPct = 0.15

    @State private var budget = 10.0
    @State private var leverage = 1
    @State private var tpText = ""
    @State private var slText = ""
    @State private var limits: NobitexDelegationLimits?
    @State private var confirmPlan: NobitexMarginPlan?
    @State private var submittedReceipt: NobitexOrderReceipt?
    @State private var feedback = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("نوبیتکس • تعهدی").bold().foregroundStyle(.orange)
                    Spacer()
                    Text(symbol).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }

                if let receipt = submittedReceipt ?? store.receipts.first(where: { $0.symbol == symbol && abs($0.createdAt.timeIntervalSinceNow) < 1800 }) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("سفارش #\(receipt.orderID) ثبت شد", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).bold()
                        Text("حجم \(receipt.amount) • ورود \(receipt.price) • اهرم \(receipt.leverage)×")
                        Text(receipt.exitSummary)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                } else if !store.authenticated {
                    Text("برای ارسال سفارش واقعی، از بخش «محل معامله» یا تنظیمات، کلید نوبیتکس را متصل کنید.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let market = store.markets[symbol],
                          let book = store.books[symbol],
                          let options = store.options {
                    if let balance = store.usdtBalance {
                        if let active = store.usdtActiveBalance {
                            Text("موجودی تعهدی: آزاد \(active) • کل \(balance) USDT")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("موجودی تعهدی: \(balance) USDT")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else if !store.walletError.isEmpty {
                        Text(store.walletError)
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if let bid = book.bestBid, let ask = book.bestAsk, let spread = book.spreadPct {
                        Text("خرید \(NobitexDecimal.format(ask)) · فروش \(NobitexDecimal.format(bid)) • اسپرد \(mtNumber(spread, digits: 4))٪")
                            .font(.caption.monospacedDigit())
                    }
                    let maxLev = min(5, max(1, market.maxLeverageValue))
                    HStack {
                        Text("بودجه (USDT)")
                        TextField("بودجه", value: $budget, format: .number)
                            .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            .environment(\.layoutDirection, .leftToRight)
                        Picker("اهرم", selection: $leverage) {
                            ForEach(1...maxLev, id: \.self) { lev in
                                Text("\(lev)×").tag(lev)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    let presets = [5.0, 10.0, 25.0, 50.0].filter { $0 <= maxBudgetUSDT }
                    if !presets.isEmpty {
                        HStack {
                            ForEach(presets, id: \.self) { val in
                                Button("\(Int(val)) USDT") { budget = val }.buttonStyle(.bordered)
                            }
                        }
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("تارگت (TP)").font(.caption2).foregroundStyle(.secondary)
                            TextField("اختیاری", text: $tpText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("استاپ‌لاس (SL)").font(.caption2).foregroundStyle(.secondary)
                            TextField("اختیاری", text: $slText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    if !tpText.isEmpty || !slText.isEmpty {
                        Button("حذف TP/SL (سفارش بدون حد)") {
                            tpText = ""
                            slText = ""
                        }
                        .font(.caption2)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(.red)
                    }

                    previewPlan(market: market, book: book, options: options)
                } else {
                    HStack {
                        Text("در حال بارگذاری بازار \(symbol) از نوبیتکس…")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("بروزرسانی") { Task { await loadContext() } }
                            .font(.caption)
                    }
                }

                if !feedback.isEmpty {
                    Text(feedback).font(.caption).foregroundStyle(.orange)
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.orange.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.28), lineWidth: 0.7))
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear {
            budget = min(budget, maxBudgetUSDT)
            leverage = defaultLeverage
            if tpText.isEmpty && slText.isEmpty {
                let rawTP = entry + (buy ? 1 : -1) * abs(entry - stop) * rr
                if rawTP > 0 { tpText = NobitexDecimal.format(Decimal(rawTP)) }
                if stop > 0 { slText = NobitexDecimal.format(Decimal(stop)) }
            }
        }
        .task(id: "\(symbol)-\(store.authenticated)") {
            await loadContext()
        }
        .alert(item: $confirmPlan) { plan in
            let side = plan.buy ? "خرید (لانگ)" : "فروش (شورت)"
            let riskLine: String = plan.hasExits
                ? "حجم \(plan.amountString) • ورود لیمیت \(plan.entryString) • TP \(plan.tpString) • SL \(plan.slString)"
                : "حجم \(plan.amountString) • ورود لیمیت \(plan.entryString)\n⚠️ بدون حد سود و حد ضرر"
            let msg = "\(side) \(plan.symbol) • اهرم \(plan.leverage)×\nبودجه \(NobitexDecimal.format(plan.budgetUSDT)) USDT (ارزش \(plan.notionalString) USDT)\n\(riskLine)\nشروع لیکوئیدیشن حدود \(plan.liquidationString)"
            return Alert(
                title: Text("تأیید نهایی سفارش واقعی نوبیتکس"),
                message: Text(msg),
                primaryButton: .destructive(Text("ارسال سفارش واقعی")) {
                    Task {
                        do {
                            let receipt = try await store.prepareAndSubmit(
                                symbol: plan.symbol,
                                buy: plan.buy,
                                budgetUSDT: plan.budgetUSDT,
                                maxBudgetUSDT: Decimal(maxBudgetUSDT),
                                leverage: plan.leverage,
                                entry: plan.entryPrice,
                                tp: plan.tpPrice,
                                sl: plan.slPrice,
                                slLimit: plan.slLimitPrice,
                                maxSpreadPct: maxSpreadPct
                            )
                            submittedReceipt = receipt
                            feedback = ""
                        } catch {
                            feedback = error.localizedDescription
                        }
                    }
                },
                secondaryButton: .cancel(Text("انصراف"))
            )
        }
    }

    private func loadContext() async {
        if store.markets.isEmpty || store.books[symbol] == nil || (store.authenticated && store.usdtBalance == nil) {
            await store.refresh()
        }
        if store.authenticated {
            limits = try? await store.fetchDelegationLimits(symbol: symbol)
        }
    }

    @ViewBuilder
    private func previewPlan(market: NobitexMarginMarket, book: NobitexOrderbook, options: NobitexOptionsData) -> some View {
        let parsedTP = NobitexDecimal.parse(tpText)
        let parsedSL = NobitexDecimal.parse(slText)
        let hasTP = (parsedTP ?? 0) > 0
        let hasSL = (parsedSL ?? 0) > 0
        if hasTP != hasSL {
            Text("حد سود و حد ضرر باید هر دو با هم وارد شوند، یا هر دو خالی بمانند.")
                .font(.caption).foregroundStyle(.orange)
        } else {
            let result = Result<NobitexMarginPlan, Error> {
                try NobitexMarginPlan(
                    symbol: symbol,
                    buy: buy,
                    budgetUSDT: Decimal(budget),
                    maxBudgetUSDT: Decimal(maxBudgetUSDT),
                    leverage: leverage,
                    rawEntry: Decimal(entry),
                    rawTP: hasTP ? parsedTP : nil,
                    rawSL: hasSL ? parsedSL : nil,
                    maxSpreadPct: maxSpreadPct,
                    market: market,
                    book: book,
                    options: options,
                    limits: limits
                )
            }

            switch result {
            case .failure(let err):
                Text(err.localizedDescription).font(.caption).foregroundStyle(.orange)
            case .success(let plan):
                VStack(alignment: .leading, spacing: 4) {
                    Text("حجم \(plan.amountString) • ارزش \(plan.notionalString) USDT • ورود \(plan.entryString)")
                        .font(.caption.monospacedDigit())
                    if plan.hasExits {
                        Text("TP \(plan.tpString) • SL \(plan.slString) (لیمیت \(plan.slLimitString))")
                            .font(.caption.monospacedDigit())
                        Text("ریسک ~\(mtNumber(plan.estimatedLossUSDT ?? 0)) USDT • سود ~\(mtNumber(plan.estimatedProfitUSDT ?? 0)) USDT (R:R \(mtNumber(plan.rrRatio ?? 0)))")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("⚠️ بدون حد سود و حد ضرر — در صورت حرکت مخالف، پوزیشن حدود \(plan.liquidationString) لیکویید می‌شود.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Button(plan.hasExits ? "بررسی سفارش واقعی نوبیتکس" : "بررسی سفارش بدون حد ضرر") {
                        confirmPlan = plan
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(plan.hasExits ? .orange : .red)
                    .disabled(store.submitting)
                }
            }
        }
    }
}

struct NobitexManualOrderSheet: View {
    let symbol: String
    @Environment(\.dismiss) private var dismiss
    private let store = NobitexStore.shared
    @AppStorage("nobitex.margin.maxBudget") private var maxBudgetUSDT = 10.0
    @AppStorage("nobitex.margin.defaultLeverage") private var defaultLeverage = 1
    @AppStorage("nobitex.margin.maxSpreadPct") private var maxSpreadPct = 0.15

    @State private var buy = true
    @State private var budgetText = "10"
    @State private var leverage = 1
    @State private var entryText = ""
    @State private var tpText = ""
    @State private var slText = ""
    @State private var slLimitText = ""
    @State private var limits: NobitexDelegationLimits?
    @State private var confirmPlan: NobitexMarginPlan?
    @State private var receipt: NobitexOrderReceipt?
    @State private var feedback = ""
    @State private var secretInput = ""

    var body: some View {
        NavigationStack {
            Form {
                if let receipt {
                    Section("سفارش ارسال شد") {
                        Label("شناسه سفارش #\(receipt.orderID)", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("\(receipt.symbol) • \(receipt.buy ? "خرید" : "فروش") • \(receipt.leverage)×")
                        Text("حجم \(receipt.amount) • ورود \(receipt.price)")
                        Text(receipt.exitSummary)
                        Text("وضعیت نهایی را در نوبیتکس بررسی کنید.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Section("سفارش \(symbol)") {
                        Picker("جهت", selection: $buy) {
                            Text("خرید (لانگ)").tag(true)
                            Text("فروش (شورت)").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: buy) { _, _ in prefillDefaults() }

                        if let market = store.markets[symbol] {
                            let maxLev = min(5, max(1, market.maxLeverageValue))
                            Picker("اهرم", selection: $leverage) {
                                ForEach(1...maxLev, id: \.self) { lev in
                                    Text("\(lev)×").tag(lev)
                                }
                            }
                        }

                        if let book = store.books[symbol], let bid = book.bestBid, let ask = book.bestAsk {
                            LabeledContent("بهترین خرید / فروش", value: "\(NobitexDecimal.format(bid)) / \(NobitexDecimal.format(ask))")
                            if let spread = book.spreadPct {
                                LabeledContent("اسپرد", value: "\(mtNumber(spread, digits: 4))٪")
                            }
                        }

                        TextField("بودجه مارجین (حداکثر \(Int(maxBudgetUSDT)) USDT)", text: $budgetText)
                            .keyboardType(.decimalPad).environment(\.layoutDirection, .leftToRight)
                        TextField("قیمت ورود لیمیت", text: $entryText)
                            .keyboardType(.decimalPad).environment(\.layoutDirection, .leftToRight)
                    }

                    Section {
                        TextField("تارگت / حد سود (TP) — اختیاری", text: $tpText)
                            .keyboardType(.decimalPad).environment(\.layoutDirection, .leftToRight)
                        TextField("استاپ‌لاس / حد ضرر (SL) — اختیاری", text: $slText)
                            .keyboardType(.decimalPad).environment(\.layoutDirection, .leftToRight)
                        HStack(spacing: 6) {
                            Button("SL 0.5% / TP 1.5%") { applyPreset(slPct: 0.005, tpPct: 0.015) }
                            Button("SL 1% / TP 2%") { applyPreset(slPct: 0.01, tpPct: 0.02) }
                            Button("SL 2% / TP 4%") { applyPreset(slPct: 0.02, tpPct: 0.04) }
                        }
                        .font(.caption2)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Button("پاک کردن TP/SL (بدون حد)") {
                            tpText = ""
                            slText = ""
                            slLimitText = ""
                        }
                        .font(.caption2)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        TextField("لیمیت استاپ (SL Limit — اختیاری)", text: $slLimitText)
                            .keyboardType(.decimalPad).environment(\.layoutDirection, .leftToRight)
                    } header: {
                        Text("حد سود و حد ضرر (اختیاری)")
                    } footer: {
                        Text("اگر TP/SL خالی بماند، سفارش بدون حد ثبت می‌شود و در صورت حرکت مخالف بازار، پوزیشن با ضرر کامل مارجین لیکویید می‌شود. برای تعیین سریع، یکی از دکمه‌های بالا را بزنید.")
                    }

                    Section("پیش‌نمایش و ارسال") {
                        if !store.authenticated {
                            Text("Secret Key نوبیتکس را یک‌بار وارد کنید؛ روی همین گوشی ذخیره می‌ماند.")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            SecureField("Secret Key نوبیتکس", text: $secretInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .environment(\.layoutDirection, .leftToRight)
                            Button("ذخیره و اتصال") {
                                let key = secretInput
                                secretInput = ""
                                Task {
                                    await store.connect(secret: key)
                                    if store.authenticated {
                                        limits = try? await store.fetchDelegationLimits(symbol: symbol)
                                    } else {
                                        feedback = store.message
                                    }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(secretInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.loading)
                        } else if let market = store.markets[symbol],
                                  let book = store.books[symbol],
                                  let options = store.options {
                            buildPreview(market: market, book: book, options: options)
                        } else {
                            Text("در حال بارگذاری بازار \(symbol)…")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !feedback.isEmpty { Text(feedback).foregroundStyle(.orange) }
                    }
                }
            }
            .navigationTitle("سفارش تعهدی \(symbol)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("بستن") { dismiss() }
                }
            }
            .task {
                leverage = defaultLeverage
                budgetText = String(Int(min(10, maxBudgetUSDT)))
                await store.refreshOrderbook(symbol: symbol)
                if store.authenticated {
                    limits = try? await store.fetchDelegationLimits(symbol: symbol)
                }
                prefillDefaults()
            }
            .alert(item: $confirmPlan) { plan in
                let side = plan.buy ? "خرید" : "فروش"
                let exitText: String = plan.hasExits
                    ? "TP \(plan.tpString) (+~\(mtNumber(plan.estimatedProfitUSDT ?? 0)) USDT)\nSL \(plan.slString) (-~\(mtNumber(plan.estimatedLossUSDT ?? 0)) USDT) • لیمیت \(plan.slLimitString)"
                    : "⚠️ بدون حد سود و حد ضرر\nشروع لیکوئیدیشن حدود \(plan.liquidationString)"
                return Alert(
                    title: Text("تأیید نهایی سفارش واقعی نوبیتکس"),
                    message: Text("\(side) \(plan.symbol) • اهرم \(plan.leverage)×\nحجم \(plan.amountString) • ورود \(plan.entryString)\n\(exitText)"),
                    primaryButton: .destructive(Text("ارسال سفارش واقعی")) {
                        Task {
                            do {
                                receipt = try await store.prepareAndSubmit(
                                    symbol: plan.symbol,
                                    buy: plan.buy,
                                    budgetUSDT: plan.budgetUSDT,
                                    maxBudgetUSDT: Decimal(maxBudgetUSDT),
                                    leverage: plan.leverage,
                                    entry: plan.entryPrice,
                                    tp: plan.tpPrice,
                                    sl: plan.slPrice,
                                    slLimit: plan.slLimitPrice,
                                    maxSpreadPct: maxSpreadPct
                                )
                                feedback = ""
                            } catch {
                                feedback = error.localizedDescription
                            }
                        }
                    },
                    secondaryButton: .cancel(Text("انصراف"))
                )
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func prefillDefaults() {
        guard let book = store.books[symbol],
              let entry = buy ? book.bestAsk : book.bestBid else { return }
        entryText = NobitexDecimal.format(entry)
        // TP/SL intentionally stay empty: the user can pick a preset or trade without exits (with warning).
        tpText = ""
        slText = ""
        slLimitText = ""
    }

    private func applyPreset(slPct: Double, tpPct: Double) {
        guard let book = store.books[symbol],
              let tickStr = store.options?.pricePrecisions[symbol],
              let tick = NobitexDecimal.parse(tickStr) else { return }
        let baseEntry = NobitexDecimal.parse(entryText) ?? (buy ? book.bestAsk : book.bestBid)
        guard let entry = baseEntry, entry > 0 else { return }
        let slFactor = Decimal(buy ? (1.0 - slPct) : (1.0 + slPct))
        let tpFactor = Decimal(buy ? (1.0 + tpPct) : (1.0 - tpPct))
        let sl = NobitexDecimal.snapNearest(entry * slFactor, tick: tick)
        let tp = NobitexDecimal.snapNearest(entry * tpFactor, tick: tick)
        entryText = NobitexDecimal.format(entry)
        slText = NobitexDecimal.format(sl)
        tpText = NobitexDecimal.format(tp)
        slLimitText = ""
    }

    @ViewBuilder
    private func buildPreview(market: NobitexMarginMarket, book: NobitexOrderbook, options: NobitexOptionsData) -> some View {
        let budget = NobitexDecimal.parse(budgetText) ?? 0
        let entry = NobitexDecimal.parse(entryText) ?? 0
        let tp = NobitexDecimal.parse(tpText)
        let sl = NobitexDecimal.parse(slText)
        let rawSLLimit = slLimitText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil
            : NobitexDecimal.parse(slLimitText)
        let hasTP = (tp ?? 0) > 0
        let hasSL = (sl ?? 0) > 0

        if hasTP != hasSL {
            Text("حد سود و حد ضرر باید هر دو با هم وارد شوند، یا هر دو خالی بمانند.")
                .foregroundStyle(.orange)
        } else {
            let result = Result<NobitexMarginPlan, Error> {
                try NobitexMarginPlan(
                    symbol: symbol,
                    buy: buy,
                    budgetUSDT: budget,
                    maxBudgetUSDT: Decimal(maxBudgetUSDT),
                    leverage: leverage,
                    rawEntry: entry,
                    rawTP: hasTP ? tp : nil,
                    rawSL: hasSL ? sl : nil,
                    rawSLLimit: rawSLLimit,
                    maxSpreadPct: maxSpreadPct,
                    market: market,
                    book: book,
                    options: options,
                    limits: limits
                )
            }
            switch result {
            case .failure(let err):
                Text(err.localizedDescription).foregroundStyle(.orange)
            case .success(let plan):
                LabeledContent("حجم محاسبه‌شده", value: plan.amountString)
                LabeledContent("ارزش معامله", value: "\(plan.notionalString) USDT")
                LabeledContent("شروع لیکوئیدیشن (تخمینی)", value: plan.liquidationString)
                if plan.hasExits {
                    LabeledContent("حد لیمیت استاپ", value: plan.slLimitString)
                    LabeledContent("سود تخمینی تا TP") {
                        Text("+~\(mtNumber(plan.estimatedProfitUSDT ?? 0)) USDT")
                            .foregroundStyle(.green)
                            .monospacedDigit()
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    LabeledContent("ضرر تخمینی تا SL") {
                        Text("-~\(mtNumber(plan.estimatedLossUSDT ?? 0)) USDT")
                            .foregroundStyle(.red)
                            .monospacedDigit()
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    LabeledContent("R:R", value: "1 : \(mtNumber(plan.rrRatio ?? 0))")
                } else {
                    Text("⚠️ شما بدون حد ضرر و حد سود وارد می‌شوید. در صورت حرکت مخالف بازار، پوزیشن حدود \(plan.liquidationString) لیکویید می‌شود و کل مارجین از دست می‌رود.")
                        .font(.callout.bold())
                        .foregroundStyle(.red)
                        .padding(.vertical, 4)
                }
                Button(plan.hasExits ? "تأیید و ارسال سفارش واقعی" : "ثبت سفارش بدون حد ضرر (با هشدار)") {
                    confirmPlan = plan
                }
                .buttonStyle(.borderedProminent)
                .tint(plan.hasExits ? .orange : .red)
                .disabled(store.submitting)
            }
        }
    }
}

struct VenueJournalSection: View {
    var chartBaseURL: String = MarketDefaults.baseURL
    private let nb = NobitexStore.shared
    private let mt = MT5Store.shared

    var body: some View {
        Section("معاملات حساب‌ها") {
            NavigationLink {
                NobitexJournalView(chartBaseURL: chartBaseURL)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Label("نوبیتکس • تعهدی واقعی", systemImage: "building.columns")
                    if !nb.authenticated {
                        Text("اتصال لازم است").font(.caption)
                    } else if nb.journalTime == nil && nb.positions.isEmpty && nb.settled.isEmpty {
                        Text("در انتظار تأیید وضعیت حساب").font(.caption).foregroundStyle(.orange)
                    } else {
                        Text("فعال \(nb.positions.count) • تسویه‌شده \(nb.settled.count)").font(.caption)
                        VenueTotals(items: nb.positions, closed: false)
                        if !nb.settled.isEmpty {
                            VenueTotals(items: nb.settled, closed: true)
                        }
                        if !nb.journalError.isEmpty || !nb.positionsError.isEmpty {
                            Text("آخرین به‌روزرسانی ناموفق بود؛ داده‌های ذخیره‌شده نمایش داده می‌شوند.")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
            NavigationLink {
                MT5Journal()
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Label("متاتریدر ۵ • دمو", systemImage: "chart.bar.doc.horizontal")
                    if let account = mt.snapshot {
                        Text(account.server).font(.subheadline.bold())
                        let pnl = account.positions.reduce(0) { $0 + $1.pnl }
                        Text("باز \(account.positions.count) • شناور \(mtNumber(pnl)) USD")
                            .font(.caption).foregroundStyle(pnl < 0 ? Color.red : .primary)
                    } else {
                        Text("اتصال زنده برقرار نیست • سوابق بروکرها").font(.caption)
                    }
                }
            }
            NavigationLink {
                VenueNotificationJournal()
            } label: {
                Label("اعلان‌ها و گزارش تلگرام", systemImage: "bell.badge")
            }
        }
        Section {
            Text("فوروارد شبیه‌سازی‌شده").font(.headline)
            Text("آمار زیر فقط برای سیگنال‌های شبیه‌سازی‌شده است. حساب‌های بالا جدا محاسبه می‌شوند.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private enum JournalDisplay {
    static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fa_IR")
        formatter.calendar = Calendar(identifier: .persian)
        formatter.timeZone = TimeZone(identifier: "Asia/Tehran")
        formatter.dateFormat = "yyyy/MM/dd  HH:mm"
        return formatter
    }()

    static func time(_ raw: String?) -> String {
        guard let raw else { return "—" }
        let date = (try? Date(raw, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(raw, strategy: .iso8601))
        return date.map { clock.string(from: $0) } ?? raw
    }

    static func number(_ value: Decimal, digits: Int) -> String {
        let style = Decimal.FormatStyle(locale: Locale(identifier: "en_US"))
        if value != 0 && abs(value) < Decimal(sign: .plus, exponent: -digits, significand: 1) {
            return value.formatted(style.precision(.significantDigits(1...3)))
        }
        return value.formatted(style.precision(.fractionLength(0...digits)))
    }

    static func price(_ raw: String?) -> String {
        guard let n = raw.flatMap(NobitexDecimal.parse) else { return "—" }
        return number(n, digits: abs(n) >= 1000 ? 2 : 6)
    }

    static func outcome(_ n: Decimal?, currency: String) -> String {
        guard let n else { return "نتیجه نامشخص • " + currency }
        let label = n == 0 ? "سربه‌سر" : n > 0 ? "سود" : "زیان"
        let rial = ["RLS", "IRR"].contains(currency)
        let unit = rial ? "ریال" : currency == "USDT" ? "تتر" : currency
        return "\(label)  \(number(abs(n), digits: rial ? 0 : 2)) \(unit)"
    }

    static func color(_ value: Decimal?) -> Color {
        guard let value, value != 0 else { return .secondary }
        return value > 0 ? .green : .red
    }

    static func exitReasonTint(_ reason: NobitexExitReason) -> Color {
        switch reason {
        case .takeProfit: .green
        case .stopLoss, .liquidated: .red
        case .combined, .expired: .orange
        case .manual: .blue
        case .unknown: .secondary
        }
    }

    static func resolutionTint(_ res: NobitexOrderResolution) -> Color {
        switch res.stage {
        case .exitsCompletedTP, .entryFilledNoExits: .green
        case .exitsCompletedSL, .exitsFailed, .exitsCanceled: .red
        case .exitsCompletedCombined, .exitsPartial, .exitsArmedPending: .orange
        case .entryPending, .entryCanceled: .secondary
        }
    }
}

private struct JournalPositionRow: View {
    let p: NobitexPosition
    let closed: Bool
    let attribution: NobitexPositionExitAttribution
    let onOpenChart: () -> Void

    private func quote(_ title: String, price: String?, date: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(JournalDisplay.price(price)).monospacedDigit()
            if let date {
                Text(JournalDisplay.time(date)).font(.caption).foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        let raw = closed ? p.PNL : p.unrealizedPNL
        let result = raw.flatMap(NobitexDecimal.parse)
        let percent = closed ? p.PNLPercent : p.unrealizedPNLPercent
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onOpenChart) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(p.market).bold()
                        Text(p.direction)
                        Spacer()
                        if closed {
                            let badgeText = attribution.reason == .unknown ? "علت خروج: نامشخص" : attribution.reason.title
                            let tint = JournalDisplay.exitReasonTint(attribution.reason)
                            Text(badgeText)
                                .font(.caption.bold())
                                .foregroundStyle(tint)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(tint.opacity(0.14), in: Capsule())
                        } else {
                            Text(p.state).font(.caption).foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.forward")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    HStack {
                        Text(JournalDisplay.outcome(result, currency: p.dstCurrency.uppercased()))
                        Spacer()
                        if let ratio = percent.flatMap(NobitexDecimal.parse) {
                            Text(verbatim: "\u{2066}\(JournalDisplay.number(ratio, digits: 2))%\u{2069}")
                        }
                    }.font(.headline.monospacedDigit()).foregroundStyle(JournalDisplay.color(result))
                    HStack(alignment: .top) {
                        quote("ورود", price: p.entryPrice, date: p.openedAt ?? p.createdAt)
                        quote(closed ? "خروج" : "مارک", price: closed ? p.exitPrice : p.markPrice, date: closed ? p.closedAt : nil)
                    }
                    if !closed, let price = p.liquidationPrice {
                        Text("قیمت لیکویید \(JournalDisplay.price(price))").foregroundStyle(.orange)
                    }
                    HStack(spacing: 5) {
                        Image(systemName: "chart.xyaxis.line")
                        Text("مشاهده چارت و نقاط خرید و فروش")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            DisclosureGroup("جزئیات") {
                LabeledContent("شناسه", value: String(p.id))
                if closed {
                    LabeledContent("وضعیت موقعیت", value: p.state)
                    LabeledContent("علت خروج", value: attribution.reason.title)
                }
                if let raw { LabeledContent("نتیجه دقیق", value: raw + " " + p.dstCurrency.uppercased()) }
                if let amount = p.amount { LabeledContent("حجم", value: amount) }
                if let borrowed = p.delegatedAmount { LabeledContent("مقدار وکالت", value: borrowed) }
                if let leverage = p.leverage { LabeledContent("اهرم", value: leverage) }
                if let collateral = p.collateral { LabeledContent("وجه تضمین", value: collateral) }
                if closed && attribution.hasLinkedDetails {
                    LabeledContent("سفارش‌های خروج متصل", value: attribution.linkedOrderIDs.map(String.init).joined(separator: ", "))
                    if attribution.tpExecutedVolume > 0 {
                        LabeledContent("حجم خروج TP", value: NobitexExitResolver.formatVolume(attribution.tpExecutedVolume))
                    }
                    if attribution.slExecutedVolume > 0 {
                        LabeledContent("حجم خروج SL", value: NobitexExitResolver.formatVolume(attribution.slExecutedVolume))
                    }
                    if attribution.manualExecutedVolume > 0 {
                        LabeledContent("حجم خروج دستی", value: NobitexExitResolver.formatVolume(attribution.manualExecutedVolume))
                    }
                    if let avgExit = attribution.weightedExitPrice {
                        LabeledContent("میانگین موزون خروج", value: NobitexExitResolver.formatVolume(avgExit))
                    }
                }
                if let note = attribution.note, closed {
                    Text(note).foregroundStyle(.secondary)
                } else if closed && p.status.lowercased() == "closed" && attribution.reason == .unknown {
                    Text("پیوند شناسه‌دار بین این موقعیت و سفارش خروج در پاسخ نوبیتکس نیست؛ علت خروج «نامشخص» ثبت شده است.")
                        .foregroundStyle(.secondary)
                }
            }.font(.caption)
        }.font(.subheadline).padding(.vertical, 5)
    }
}

private struct VenueTotals: View {
    let items: [NobitexPosition]
    let closed: Bool
    private let nb = NobitexStore.shared

    private func exitBreakdownText(for group: [NobitexPosition]) -> String? {
        guard closed, !group.isEmpty else { return nil }
        let reasons = group.map { nb.exitAttribution(for: $0).reason }
        let buckets: [(String, NobitexExitReason)] = [
            ("TP", .takeProfit),
            ("SL", .stopLoss),
            ("ترکیبی", .combined),
            ("دستی", .manual),
            ("لیکویید", .liquidated),
            ("منقضی", .expired),
            ("نامشخص", .unknown)
        ]
        var parts: [String] = []
        for (label, target) in buckets {
            let count = reasons.filter { $0 == target }.count
            if count > 0 { parts.append("\(label) \(count)") }
        }
        guard !parts.isEmpty else { return nil }
        return "علت خروج: " + parts.joined(separator: " • ")
    }

    var body: some View {
        let groups = Dictionary(grouping: items, by: { $0.dstCurrency.uppercased() })
        ForEach(groups.keys.sorted(), id: \.self) { currency in
            let group = groups[currency] ?? []
            let values = group.compactMap { (closed ? $0.PNL : $0.unrealizedPNL).flatMap(NobitexDecimal.parse) }
            let total = values.reduce(Decimal.zero, +)
            let net: Decimal? = values.isEmpty ? nil : total
            VStack(alignment: .leading, spacing: 5) {
                Text("\(closed ? "خالص قطعی" : "خالص شناور") • \(JournalDisplay.outcome(net, currency: currency))")
                    .font(.headline.monospacedDigit()).foregroundStyle(JournalDisplay.color(net))
                Text("\(values.filter { $0 > 0 }.count) سودده • \(values.filter { $0 < 0 }.count) زیان‌ده • \(values.count) از \(group.count) موقعیت")
                    .font(.caption).foregroundStyle(.secondary)
                if let breakdown = exitBreakdownText(for: group) {
                    Text(breakdown)
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct SelectedNobitexPosition: Identifiable, Hashable {
    let position: NobitexPosition
    let closed: Bool
    var id: String { "\(closed)-\(position.id)" }
}

private struct NobitexJournalView: View {
    let chartBaseURL: String
    private let nb = NobitexStore.shared
    @State private var page = 0
    @State private var selectedPosition: SelectedNobitexPosition?
    @State private var positionToDelete: NobitexPosition?
    @State private var receiptToDelete: NobitexOrderReceipt?

    var body: some View {
        List {
            if !nb.authenticated {
                NavigationLink("اتصال نوبیتکس") { NobitexPanel() }
            } else {
                Section {
                    Picker("وضعیت", selection: $page) {
                        Text("فعال (\(nb.positions.count))").tag(0)
                        Text("تسویه (\(nb.settled.count))").tag(1)
                        Text("سفارش‌ها").tag(2)
                    }.pickerStyle(.segmented)
                    if let time = nb.journalTime {
                        LabeledContent("آخرین دریافت (تهران)", value: JournalDisplay.clock.string(from: time))
                    }
                    if !nb.journalError.isEmpty { Text(nb.journalError).foregroundStyle(.orange) }
                    if !nb.positionsError.isEmpty { Text(nb.positionsError).foregroundStyle(.orange) }
                }
                if page == 2 {
                    Section("سفارش‌های ثبت‌شده با این اپ") {
                        if nb.receipts.isEmpty { Text("رسیدی ثبت نشده است.") }
                        ForEach(nb.receipts) { r in
                            let res = nb.resolution(for: r.orderID)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("\(r.symbol) • \(r.buy ? "خرید" : "فروش") • #\(r.orderID)").bold()
                                    Spacer()
                                    if let res {
                                        let tint = JournalDisplay.resolutionTint(res)
                                        Text(res.badgeText)
                                            .font(.caption.bold())
                                            .foregroundStyle(tint)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 2)
                                            .background(tint.opacity(0.14), in: Capsule())
                                    }
                                }
                                Text(JournalDisplay.clock.string(from: r.createdAt))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text("حجم سفارش \(r.amount) • قیمت \(r.price) • اهرم \(r.leverage)×")
                                Text(r.hasExits ? "TP \(r.tp) • SL \(r.sl) • قیمت سفارش استاپ \(r.slLimit)" : "بدون حد سود و ضرر")
                                if let res {
                                    Text(res.displayText)
                                        .foregroundStyle(JournalDisplay.resolutionTint(res))
                                    if res.tpExecutedVolume > 0 && res.slExecutedVolume > 0 {
                                        Text("تفکیک خروج: TP \(NobitexExitResolver.formatVolume(res.tpExecutedVolume)) + SL \(NobitexExitResolver.formatVolume(res.slExecutedVolume))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                } else {
                                    Text(nb.orderUpdates[r.orderID] ?? "سفارش ثبت شده؛ اجرا هنوز بررسی نشده")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .font(.subheadline.monospacedDigit())
                            .padding(.vertical, 3)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    receiptToDelete = r
                                } label: {
                                    Label("حذف", systemImage: "trash")
                                }
                            }
                        }
                    }
                } else {
                    let closed = page == 1
                    let items = closed ? nb.settled : nb.positions
                    Section {
                        VenueTotals(items: items, closed: closed)
                        if items.isEmpty && nb.journalTime != nil && nb.journalError.isEmpty && nb.positionsError.isEmpty {
                            Text("موردی در این فهرست نیست.")
                        }
                        ForEach(items) { p in
                            JournalPositionRow(
                                p: p,
                                closed: closed,
                                attribution: nb.exitAttribution(for: p)
                            ) {
                                selectedPosition = SelectedNobitexPosition(position: p, closed: closed)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    positionToDelete = p
                                } label: {
                                    Label("حذف", systemImage: "trash")
                                }
                            }
                        }
                    } footer: {
                        if closed ? nb.moreSettled : nb.hasMorePositions { Text("فقط صفحهٔ اول و تسویه‌های پیگیری‌شده در جمع لحاظ شده‌اند.") }
                        Text("برای مشاهدهٔ چارت و نقاط خرید و فروش روی هر معامله بزنید و برای حذف از فهرست به سمت چپ بکشید. نوبیتکس پیوند مستقیم positionID به orderID را در تاریخچه برنمی‌گرداند؛ مگر آنکه شناسه در پاسخ موجود باشد.")
                    }
                }
            }
        }
        .navigationTitle("نوبیتکس • واقعی")
        .refreshable { await nb.updateJournal() }
        .task {
            if nb.authenticated && (nb.journalTime == nil || !nb.journalError.isEmpty || !nb.positionsError.isEmpty) {
                await nb.updateJournal()
            }
        }
        .toolbar {
            if nb.authenticated && nb.hiddenPositionsCount > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            Task { await nb.restoreHiddenPositions() }
                        } label: {
                            Label("بازگردانی حذف‌شده‌ها (\(nb.hiddenPositionsCount))", systemImage: "arrow.uturn.backward")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("گزینه‌های فهرست")
                }
            }
        }
        .navigationDestination(item: $selectedPosition) { item in
            NobitexPositionChartView(
                position: item.position,
                closed: item.closed,
                baseURL: chartBaseURL
            )
        }
        .confirmationDialog(
            "حذف معامله از فهرست؟",
            isPresented: Binding(
                get: { positionToDelete != nil },
                set: { if !$0 { positionToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = positionToDelete {
                Button("حذف از فهرست", role: .destructive) {
                    nb.hidePosition(id: target.id)
                    positionToDelete = nil
                }
            }
            Button("انصراف", role: .cancel) {
                positionToDelete = nil
            }
        } message: {
            if let target = positionToDelete {
                Text("«\(target.market)» فقط از فهرست داخل اپ حذف می‌شود و موقعیت واقعی شما در نوبیتکس بسته یا لغو نخواهد شد.")
            }
        }
        .confirmationDialog(
            "حذف رسید سفارش؟",
            isPresented: Binding(
                get: { receiptToDelete != nil },
                set: { if !$0 { receiptToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = receiptToDelete {
                Button("حذف رسید", role: .destructive) {
                    nb.deleteReceipt(id: target.id)
                    receiptToDelete = nil
                }
            }
            Button("انصراف", role: .cancel) {
                receiptToDelete = nil
            }
        } message: {
            if let target = receiptToDelete {
                Text("رسید \(target.symbol) فقط از حافظهٔ اپ حذف می‌شود و سفارش واقعی در نوبیتکس لغو نمی‌گردد.")
            }
        }
    }
}

nonisolated enum NobitexChartHelper {
    struct ChartTarget: Equatable {
        let symbol: String
        let priceScale: Double
        let scaleNote: String?
    }

    static let supportedIntervals = ["5m", "15m", "30m", "4h", "1d"]

    static func parseDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let date = try? Date(trimmed, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            return date
        }
        return try? Date(trimmed, strategy: .iso8601)
    }

    static func parseNumber(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        if let dec = NobitexDecimal.parse(raw) {
            let val = (dec as NSDecimalNumber).doubleValue
            return val.isFinite ? val : nil
        }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let val = Double(cleaned), val.isFinite else { return nil }
        return val
    }

    static func chartTarget(for position: NobitexPosition) -> ChartTarget {
        let src = position.srcCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let dst = position.dstCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if dst == "USDT" {
            return ChartTarget(symbol: src + "USDT", priceScale: 1.0, scaleNote: nil)
        }
        if ["RLS", "IRR", "TMN"].contains(dst) {
            if src == "USDT" {
                let scale = dst == "TMN" ? 1.0 : 0.1
                let note = dst == "TMN" ? nil : "نمودار USDTTMN بر حسب تومان است؛ سطوح ریالی معامله به‌صورت خودکار به تومان تبدیل و رسم شده‌اند."
                return ChartTarget(symbol: "USDTTMN", priceScale: scale, scaleNote: note)
            }
            return ChartTarget(symbol: src + "IRR", priceScale: 1.0, scaleNote: nil)
        }
        return ChartTarget(symbol: src + dst, priceScale: 1.0, scaleNote: nil)
    }

    static func intervalSeconds(_ interval: String) -> TimeInterval {
        switch interval {
        case "1m": 60
        case "5m": 300
        case "15m": 900
        case "30m": 1800
        case "1h": 3600
        case "4h": 14400
        case "1d": 86400
        case "1w": 604800
        case "1M": 2592000
        default: 300
        }
    }

    static func bestInitialInterval(entryDate: Date?, exitDate: Date?, now: Date = Date()) -> String {
        let reference = entryDate ?? exitDate ?? now
        let age = max(0, now.timeIntervalSince(reference))
        let duration = max(0, (exitDate ?? now).timeIntervalSince(reference))
        if age <= 850 * 300 {
            return duration > 6 * 3600 ? "15m" : "5m"
        }
        if age <= 850 * 900 {
            return "15m"
        }
        if age <= 850 * 1800 {
            return "30m"
        }
        if age <= 850 * 14400 {
            return "4h"
        }
        return "1d"
    }

    static func linkedTPSL(
        for position: NobitexPosition,
        receipts: [NobitexOrderReceipt],
        linkedOrders: [NobitexLinkedOrder]
    ) -> (tp: Double?, sl: Double?) {
        let isBuy = position.side.lowercased() == "buy"
        let entry = parseNumber(position.entryPrice)

        var tp: Double?
        var sl: Double?

        if let entryOrderId = position.entryOrderId,
           let receipt = receipts.first(where: { Int($0.orderID) == entryOrderId && $0.hasExits }) {
            tp = parseNumber(receipt.tp)
            sl = parseNumber(receipt.sl)
        }

        if tp == nil || sl == nil {
            let orders = linkedOrders.isEmpty ? (position.orders ?? []) : linkedOrders
            for order in orders {
                let exec = (order.execution ?? "").lowercased()
                let isExitOrder = order.isKnownExitLeg == true
                    || (order.side != nil && order.side?.lowercased() != position.side.lowercased())
                guard isExitOrder else { continue }
                if exec.contains("stop") {
                    if sl == nil {
                        sl = parseNumber(order.param1) ?? parseNumber(order.price)
                    }
                } else {
                    if tp == nil {
                        tp = parseNumber(order.price)
                    }
                }
            }
        }

        if let entry, entry > 0 {
            if let t = tp, !(isBuy ? t > entry : t < entry) { tp = nil }
            if let s = sl, !(isBuy ? s < entry : s > entry) { sl = nil }
        }
        return (tp, sl)
    }
}

private struct NobitexLiveQuoteCard: View {
    let entryPriceText: String?
    let entryPrice: Double?
    let isBuy: Bool
    let dstCurrency: String
    @ObservedObject var cell: MarketDataService.SymbolQuoteCell
    let fallbackPrice: Double?
    let priceScale: Double

    private var liveChartPrice: Double? {
        if let quote = cell.quote?.price, quote.isFinite, quote > 0 {
            return quote
        }
        if let fallbackPrice, fallbackPrice.isFinite, fallbackPrice > 0 {
            return fallbackPrice
        }
        return nil
    }

    var body: some View {
        if let liveChartPrice {
            let displayLive = priceScale > 0 && priceScale != 1 ? liveChartPrice / priceScale : liveChartPrice
            let movePct: Double? = if let entryPrice, entryPrice > 0 {
                (isBuy ? (displayLive - entryPrice) : (entryPrice - displayLive)) / entryPrice * 100
            } else {
                nil
            }
            let tint: Color = if let movePct {
                movePct > 0 ? ChartPalette.up : movePct < 0 ? ChartPalette.down : .secondary
            } else {
                .primary
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("قیمت لحظه‌ای بازار")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(PriceFormatterHelper.format(displayLive, reference: entryPriceText)) \(dstCurrency)")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .environment(\.layoutDirection, .leftToRight)
                }
                Spacer()
                if let movePct {
                    Text(String(format: "%+.2f%%", movePct))
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(tint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(tint.opacity(0.14), in: Capsule())
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .padding(12)
            .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

private struct NobitexPositionChartView: View {
    let position: NobitexPosition
    let closed: Bool
    let baseURL: String

    private let nb = NobitexStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var feed = CandleFeed()
    @State private var interval: String
    @State private var isChartInteracting = false
    @State private var showDeleteConfirm = false

    init(position: NobitexPosition, closed: Bool, baseURL: String) {
        self.position = position
        self.closed = closed
        self.baseURL = baseURL
        let entryDate = NobitexChartHelper.parseDate(position.openedAt ?? position.createdAt)
        let exitDate = closed ? NobitexChartHelper.parseDate(position.closedAt) : nil
        _interval = State(initialValue: NobitexChartHelper.bestInitialInterval(entryDate: entryDate, exitDate: exitDate))
    }

    private var isBuy: Bool {
        position.side.lowercased() == "buy"
    }

    private var dstCurrency: String {
        position.dstCurrency.uppercased()
    }

    private var attribution: NobitexPositionExitAttribution {
        nb.exitAttribution(for: position)
    }

    private var entryDate: Date? {
        NobitexChartHelper.parseDate(position.openedAt ?? position.createdAt)
    }

    private var exitDate: Date? {
        closed ? NobitexChartHelper.parseDate(position.closedAt) : nil
    }

    private var target: NobitexChartHelper.ChartTarget {
        NobitexChartHelper.chartTarget(for: position)
    }

    private var effectiveExitPriceString: String? {
        if closed {
            if let exitPrice = position.exitPrice, NobitexDecimal.parse(exitPrice) != nil {
                return exitPrice
            }
            if let weighted = attribution.weightedExitPrice {
                return NobitexExitResolver.formatVolume(weighted)
            }
            return nil
        }
        return position.markPrice
    }

    private var pnlDecimal: Decimal? {
        (closed ? position.PNL : position.unrealizedPNL).flatMap(NobitexDecimal.parse)
    }

    private var pnlPercentDecimal: Decimal? {
        (closed ? position.PNLPercent : position.unrealizedPNLPercent).flatMap(NobitexDecimal.parse)
    }

    private var linkedTPSL: (tp: Double?, sl: Double?) {
        NobitexChartHelper.linkedTPSL(
            for: position,
            receipts: nb.receipts,
            linkedOrders: nb.positionLinkedOrders[String(position.id)] ?? []
        )
    }

    private var forwardPosition: ForwardChartPosition? {
        guard let rawEntry = NobitexChartHelper.parseNumber(position.entryPrice), rawEntry > 0 else {
            return nil
        }
        let scale = target.priceScale
        let entryScaled = rawEntry * scale
        let rawExit = closed ? (NobitexChartHelper.parseNumber(position.exitPrice) ?? attribution.weightedExitPrice) : nil
        let exitScaled = rawExit.flatMap { $0 > 0 ? $0 * scale : nil }
        let tpsl = linkedTPSL
        let hasValidTPSL = tpsl.tp != nil && tpsl.sl != nil
        let stopScaled = (tpsl.sl ?? rawEntry) * scale
        let targetScaled = (tpsl.tp ?? rawEntry) * scale
        let entryTime = entryDate?.timeIntervalSince1970 ?? feed.candles.first?.time ?? Date().timeIntervalSince1970
        let exitTime = closed ? exitDate?.timeIntervalSince1970 : nil
        let isProfit: Bool? = if let pnlDecimal {
            pnlDecimal >= 0
        } else if let exitScaled {
            isBuy ? (exitScaled >= entryScaled) : (exitScaled <= entryScaled)
        } else {
            nil
        }

        return ForwardChartPosition(
            entryTime: entryTime,
            entry: entryScaled,
            stop: stopScaled,
            target: targetScaled,
            exitTime: exitTime,
            exitPrice: exitScaled,
            candleDuration: NobitexChartHelper.intervalSeconds(interval),
            isProjection: false,
            reportedExitPrice: nil,
            keepsEntryFrame: false,
            isTargetDraggable: false,
            isStopDraggable: false,
            showsTPStopBands: hasValidTPSL,
            isLongSide: isBuy,
            entryBadgeLabel: isBuy ? "خرید" : "فروش",
            exitBadgeLabel: closed ? (isBuy ? "فروش" : "خرید") : nil,
            isProfitExit: isProfit,
            drawExecutionSpan: true
        )
    }

    private var isEntryOlderThanLoadedCandles: Bool {
        guard let entryDate, let firstCandle = feed.candles.first else { return false }
        return entryDate.timeIntervalSince1970 < firstCandle.time
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerAndOutcomeCard
                executionPointsCard
                if !closed {
                    NobitexLiveQuoteCard(
                        entryPriceText: position.entryPrice,
                        entryPrice: NobitexChartHelper.parseNumber(position.entryPrice),
                        isBuy: isBuy,
                        dstCurrency: dstCurrency,
                        cell: MarketDataService.shared.cell(for: target.symbol),
                        fallbackPrice: feed.candles.last?.close,
                        priceScale: target.priceScale
                    )
                }
                timeframeControls
                chartSection
                levelsAndDetailsCard
            }
            .padding()
        }
        .scrollDisabled(isChartInteracting)
        .navigationTitle(position.market)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("حذف از فهرست")
            }
        }
        .confirmationDialog("حذف معامله از فهرست؟", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("حذف از فهرست", role: .destructive) {
                nb.hidePosition(id: position.id)
                dismiss()
            }
            Button("انصراف", role: .cancel) {}
        } message: {
            Text("«\(position.market)» فقط از فهرست داخل اپ حذف می‌شود و موقعیت واقعی شما در نوبیتکس بسته یا لغو نخواهد شد.")
        }
        .onChange(of: interval) { oldValue, newValue in
            if oldValue != newValue {
                feed.reset()
            }
        }
        .refreshable {
            await loadCandles()
        }
        .task(id: "\(position.id)|\(target.symbol)|\(interval)|\(baseURL)|\(scenePhase == .active)") {
            guard scenePhase == .active else { return }
            feed.hydrateFromCache(baseURL: baseURL, symbol: target.symbol, interval: interval, includeHistory: true)
            await loadCandles()
            guard !closed else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(25)) }
                catch { return }
                await loadCandles()
            }
        }
        .task(id: "nobitex-quote|\(position.id)|\(target.symbol)|\(baseURL)|\(scenePhase == .active)|\(closed)") {
            guard scenePhase == .active, !closed else {
                MarketDataService.shared.setAuxiliaryStream(owner: "nobitex_detail", symbols: [])
                return
            }
            MarketDataService.shared.configure(baseURL: baseURL)
            MarketDataService.shared.setAuxiliaryStream(owner: "nobitex_detail", symbols: [target.symbol])
            defer {
                MarketDataService.shared.setAuxiliaryStream(owner: "nobitex_detail", symbols: [])
            }
            while !Task.isCancelled {
                let isBinance = MarketDataService.isBinanceStreamable(target.symbol)
                let quoteAge = MarketDataService.shared.cell(for: target.symbol).quote.map { Date().timeIntervalSince($0.updatedAt) } ?? .infinity
                if !isBinance || quoteAge > 15 {
                    await MarketDataService.shared.refreshQuotesNow(symbols: [target.symbol])
                }
                do { try await Task.sleep(for: .seconds(10)) }
                catch { return }
            }
        }
    }

    private func loadCandles() async {
        await feed.load(baseURL: baseURL, symbol: target.symbol, interval: interval, includeHistory: true)
    }

    private var headerAndOutcomeCard: some View {
        let tint = JournalDisplay.color(pnlDecimal)
        let outcomeTitle: String = if let pnlDecimal {
            closed
                ? (pnlDecimal > 0 ? "نتیجه معامله: سود" : pnlDecimal < 0 ? "نتیجه معامله: زیان" : "نتیجه معامله: سربه‌سر")
                : (pnlDecimal > 0 ? "وضعیت فعلی: در سود (شناور)" : pnlDecimal < 0 ? "وضعیت فعلی: در زیان (شناور)" : "وضعیت فعلی: سربه‌سر")
        } else {
            closed ? "نتیجه معامله" : "موقعیت باز"
        }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(position.market)
                    .font(.title3.bold())
                Text(isBuy ? "خرید (لانگ)" : "فروش (شورت)")
                    .font(.caption.bold())
                    .foregroundStyle(isBuy ? ChartPalette.up : ChartPalette.down)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((isBuy ? ChartPalette.up : ChartPalette.down).opacity(0.14), in: Capsule())
                Spacer()
                if closed {
                    let reasonTint = JournalDisplay.exitReasonTint(attribution.reason)
                    Text(attribution.reason == .unknown ? position.state : attribution.reason.title)
                        .font(.caption.bold())
                        .foregroundStyle(reasonTint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(reasonTint.opacity(0.14), in: Capsule())
                } else {
                    Text(position.state)
                        .font(.caption.bold())
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.blue.opacity(0.14), in: Capsule())
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(outcomeTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline) {
                    Text(JournalDisplay.outcome(pnlDecimal, currency: dstCurrency))
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(tint)
                    Spacer()
                    if let pnlPercentDecimal {
                        Text(verbatim: "\u{2066}\(JournalDisplay.number(pnlPercentDecimal, digits: 2))%\u{2069}")
                            .font(.headline.weight(.bold).monospacedDigit())
                            .foregroundStyle(tint)
                    }
                }
            }
            .padding(12)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(tint.opacity(0.24), lineWidth: 1)
            )
        }
    }

    private var executionPointsCard: some View {
        let entryLabel = isBuy ? "نقطه خرید (ورود)" : "نقطه فروش (ورود)"
        let exitLabel = closed ? (isBuy ? "نقطه فروش (خروج)" : "نقطه خرید (بستن)") : "قیمت مارک فعلی"
        let exitColor: Color = closed ? ((pnlDecimal ?? 0) >= 0 ? ChartPalette.up : ChartPalette.down) : .secondary

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle().fill(Color(red: 0.14, green: 0.45, blue: 0.92)).frame(width: 8, height: 8)
                    Text(entryLabel).font(.caption).foregroundStyle(.secondary)
                }
                Text(JournalDisplay.price(position.entryPrice))
                    .font(.subheadline.weight(.bold).monospacedDigit())
                Text(JournalDisplay.time(position.openedAt ?? position.createdAt))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle().fill(exitColor).frame(width: 8, height: 8)
                    Text(exitLabel).font(.caption).foregroundStyle(.secondary)
                }
                Text(JournalDisplay.price(effectiveExitPriceString))
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(closed ? exitColor : .primary)
                Text(closed ? JournalDisplay.time(position.closedAt) : "موقعیت هنوز باز است")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(exitColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var timeframeControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("چارت کوین")
                    .font(.headline)
                Spacer()
                Text(target.symbol)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Picker("تایم‌فریم", selection: $interval) {
                ForEach(NobitexChartHelper.supportedIntervals, id: \.self) { tf in
                    Text(chartIntervalLabel(tf)).tag(tf)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder
    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if feed.candles.count >= 2 {
                CandleChartCanvas(
                    candles: feed.candles,
                    interval: interval,
                    symbol: target.symbol,
                    position: forwardPosition,
                    focusTime: nil,
                    drawingContext: "nobitex_\(position.id)",
                    serverHeader: ServerTradeChartHeader(
                        ticker: position.market,
                        timeframe: chartIntervalLabel(interval),
                        priceReference: position.entryPrice,
                        label: "Nobitex",
                        direction: isBuy ? "bullish" : "bearish",
                        analysis: nil
                    ),
                    useLogScale: false,
                    hidesControlsBar: true,
                    onInteractionChange: { isChartInteracting = $0 }
                )
                .id("\(position.id)|\(interval)")
                .aspectRatio(ServerChartStyle.aspectRatio, contentMode: .fit)
                .environment(\.layoutDirection, .leftToRight)
                .clipShape(.rect(cornerRadius: 12))

                HStack(spacing: 12) {
                    Label(isBuy ? "ورود (خرید)" : "ورود (فروش)", systemImage: "circle.fill")
                        .foregroundStyle(Color(red: 0.14, green: 0.45, blue: 0.92))
                    if closed {
                        let win = (pnlDecimal ?? 0) >= 0
                        Label(
                            "\(isBuy ? "خروج (فروش)" : "خروج (خرید)") • \(win ? "سود" : "زیان")",
                            systemImage: "circle.fill"
                        )
                        .foregroundStyle(win ? ChartPalette.up : ChartPalette.down)
                    }
                    Spacer()
                    Text("نگه داشتن: خط‌کش قیمت")
                        .foregroundStyle(.secondary)
                }
                .font(.caption2.weight(.medium))

                if isEntryOlderThanLoadedCandles {
                    let higherTF = interval == "5m" ? "15m" : interval == "15m" ? "30m" : interval == "30m" ? "4h" : "1d"
                    HStack(spacing: 8) {
                        Text("زمان ورود قبل از قدیمی‌ترین کندل این تایم‌فریم است؛ برای دیدن نقطهٔ دقیق خرید و فروش تایم‌فریم بزرگ‌تر را انتخاب کنید.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        if interval != "1d" {
                            Button(chartIntervalLabel(higherTF)) {
                                interval = higherTF
                            }
                            .buttonStyle(.bordered)
                            .font(.caption.bold())
                        }
                    }
                }

                if let scaleNote = target.scaleNote {
                    Text(scaleNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if feed.errorMessage != nil {
                    Text("به‌روزرسانی کندل‌ها ناموفق بود.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if let err = feed.errorMessage {
                ContentUnavailableView {
                    Label("کندل‌های چارت در دسترس نیستند", systemImage: "chart.xyaxis.line")
                } description: {
                    Text(err)
                } actions: {
                    Button("تلاش دوباره") {
                        Task { await loadCandles() }
                    }
                }
                .frame(minHeight: 200)
            } else {
                ProgressView("در حال دریافت چارت \(target.symbol)…")
                    .frame(maxWidth: .infinity, minHeight: 220)
            }
        }
    }

    private var levelsAndDetailsCard: some View {
        let tpsl = linkedTPSL
        return VStack(alignment: .leading, spacing: 10) {
            Text("جزئیات کامل معامله")
                .font(.headline)

            LabeledContent("شناسه موقعیت", value: "#\(position.id)")
            LabeledContent("وضعیت", value: position.state)
            if closed {
                LabeledContent("علت خروج", value: attribution.reason.title)
            }
            if let entry = position.entryPrice {
                LabeledContent("قیمت ورود", value: "\(JournalDisplay.price(entry)) \(dstCurrency)")
            }
            if let exitStr = effectiveExitPriceString {
                LabeledContent(closed ? "قیمت خروج" : "قیمت مارک", value: "\(JournalDisplay.price(exitStr)) \(dstCurrency)")
            }
            if let tp = tpsl.tp {
                LabeledContent("حد سود (TP)", value: "\(PriceFormatterHelper.format(tp, reference: position.entryPrice)) \(dstCurrency)")
                    .foregroundStyle(ChartPalette.up)
            }
            if let sl = tpsl.sl {
                LabeledContent("حد ضرر (SL)", value: "\(PriceFormatterHelper.format(sl, reference: position.entryPrice)) \(dstCurrency)")
                    .foregroundStyle(ChartPalette.down)
            }
            if let liq = position.liquidationPrice {
                LabeledContent("قیمت لیکویید", value: "\(JournalDisplay.price(liq)) \(dstCurrency)")
                    .foregroundStyle(.orange)
            }
            if let amount = position.amount {
                LabeledContent("حجم", value: amount)
            }
            if let leverage = position.leverage {
                LabeledContent("اهرم", value: "\(leverage)×")
            }
            if let collateral = position.collateral {
                LabeledContent("وجه تضمین", value: collateral)
            }
            if let borrowed = position.delegatedAmount {
                LabeledContent("مقدار وکالت", value: borrowed)
            }
            if closed && attribution.hasLinkedDetails {
                Divider()
                LabeledContent("سفارش‌های خروج متصل", value: attribution.linkedOrderIDs.map(String.init).joined(separator: ", "))
                if attribution.tpExecutedVolume > 0 {
                    LabeledContent("حجم خروج TP", value: NobitexExitResolver.formatVolume(attribution.tpExecutedVolume))
                }
                if attribution.slExecutedVolume > 0 {
                    LabeledContent("حجم خروج SL", value: NobitexExitResolver.formatVolume(attribution.slExecutedVolume))
                }
                if attribution.manualExecutedVolume > 0 {
                    LabeledContent("حجم خروج دستی", value: NobitexExitResolver.formatVolume(attribution.manualExecutedVolume))
                }
                if let avgExit = attribution.weightedExitPrice {
                    LabeledContent("میانگین موزون خروج", value: NobitexExitResolver.formatVolume(avgExit))
                }
            }
            if let note = attribution.note, closed {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .padding()
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct VenueNotificationJournal: View {
    private let nb = NobitexStore.shared
    private let mt = MT5Store.shared
    private let alerts = VenueAlerts.shared
    var body: some View {
        List {
            if mt.paired { DemoAlertSettings() }
            else { NavigationLink("اتصال مک برای تلگرام") { MT5SettingsView() } }
            Section {
                Text("در انتظار تحویل به مک \(alerts.pending.count)")
                if !alerts.status.isEmpty { Text(alerts.status).font(.caption) }
                Button("ارسال گزارش موقعیت‌های باز به تلگرام") {
                    Task {
                        if nb.authenticated { await nb.updateJournal() }
                        await mt.refresh()
                        var lines = ["گزارش موقعیت‌های باز • " + Date().formatted()]
                        if nb.authenticated && nb.journalError.isEmpty && nb.positionsError.isEmpty && nb.journalTime != nil {
                            lines.append("نوبیتکس واقعی • \(nb.positions.count) فعال" + (nb.hasMorePositions ? " • صفحهٔ اول" : ""))
                            lines += nb.positions.map { $0.report(closed: false) }
                        } else { lines.append("نوبیتکس • وضعیت نامشخص") }
                        if let account = mt.snapshot {
                            lines.append("دمو • \(account.server) • \(account.positions.count) باز")
                            for p in account.positions {
                                lines.append("\(p.symbol) • \(p.buy ? "خرید" : "فروش") \(p.lots) لات • ورود \(p.price) • TP \(p.tp) • SL \(p.sl) • شناور \(mtNumber(p.pnl)) USD")
                            }
                        } else { lines.append("متاتریدر • وضعیت نامشخص") }
                        var chunk = ""
                        for line in lines {
                            if chunk.utf16.count + line.utf16.count > 2700 {
                                alerts.post(UUID().uuidString, chunk, notify: false)
                                chunk = ""
                            }
                            chunk += line + "\n"
                        }
                        alerts.post(UUID().uuidString, chunk, notify: false)
                    }
                }.disabled(!mt.telegramConfigured || !mt.paired)
            } footer: {
                Text("برای دریافت گزارش در همان کانال، مقصد ربات مک را تنظیم کنید. پایش نوبیتکس فقط هنگام فعال بودن اپ انجام می‌شود. تغییرات در بررسی بعدی دریافت می‌شوند.")
            }
            Section("آخرین رویدادهای حساب‌ها") {
                ForEach(Array(alerts.recent.enumerated()), id: \.offset) { _, event in Text(event).font(.subheadline) }
            }
        }.navigationTitle("گزارش و اعلان")
    }
}
