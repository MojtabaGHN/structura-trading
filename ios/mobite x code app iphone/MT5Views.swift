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
            DemoReport(records: store.records, manual: true)
            DemoReport(records: store.records, manual: false)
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
        let venues = ctx.visibleVenues(for: signal.symbol, category: signal.category)
        if !venues.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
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

                        if expandedVenue == kind {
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
                    .padding(10)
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

    var body: some View {
        let items = records.filter { $0.signal.hasPrefix("manual:") == manual }
        let closed = items.filter { $0.status == "closed" }
        let filled = items.filter { $0.status == "filled" }
        let net = closed.reduce(0.0) { $0 + ($1.pnl ?? 0) }
        Section {
            if items.isEmpty {
                Text("هنوز سفارشی ثبت نشده است.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("باز \(filled.count) • بسته \(closed.count) • سایر سفارش‌ها \(items.count - filled.count - closed.count)")
                    Text("تارگت \(closed.filter { $0.exitReason == "target" }.count) • استاپ \(closed.filter { $0.exitReason == "stop" }.count)")
                    LabeledContent("خالص معاملات بسته", value: "\(mtNumber(net)) دلار")
                        .bold().foregroundStyle(net < 0 ? Color.red : .primary)
                }
                .font(.subheadline.monospacedDigit())
                ForEach(items) { item in MT5RecordView(record: item) }
            }
        } header: {
            Text(manual ? "معاملات دستی دمو" : "معاملات سیگنال‌های دمو")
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
        Section("هشدار حد سود و ضرر دمو") {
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
                Section("سفارش‌های ارسال‌شده در این نشست") {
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
