import CryptoKit
import SwiftUI
import Foundation

private func mtNumber(_ value: Double, digits: Int = 2) -> String {
    value.formatted(.number.precision(.fractionLength(0...digits)))
}

struct MT5SettingsView: View {
    private let store = MT5Store.shared
    @AppStorage("mt5.demo.selected") private var selected = false
    @State private var code = ""
    @State private var error = ""

    var body: some View {
        Form {
            Section("حساب آزمایشی WM Markets") {
                Toggle("استفاده از متاتریدر برای سیگنال‌ها", isOn: $selected)
                Text("فقط حساب دموی تنظیم‌شده و نمادهای بیت‌کوین و اتریوم پشتیبانی می‌شوند.")
                Text("مک و آیفون را به یک شبکه وصل کنید. کد اتصال مک را وارد کنید. رمز بروکر لازم نیست.")
                SecureField("کد اتصال مک", text: $code)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                Button("ذخیره و اتصال به دمو") {
                    do {
                        try store.pair(code)
                        error = ""
                        code = ""
                        selected = true
                        Task { await store.refresh() }
                    } catch { self.error = error.localizedDescription }
                }.disabled(code.isEmpty || store.sending)
                if !error.isEmpty { Text(error).foregroundStyle(.orange) }
                if store.paired {
                    Button("بررسی اتصال") { Task { await store.refresh() } }
                }
            }
            if store.paired { DemoAlertSettings() }
            MT5AccountSections()
        }
        .navigationTitle("متاتریدر ۵")
        .environment(\.layoutDirection, .rightToLeft)
        .task(id: store.paired) { await store.watch() }
    }
}

private struct MT5AccountSections: View {
    private let store = MT5Store.shared
    var body: some View {
        if !store.message.isEmpty { Text(store.message).foregroundStyle(.orange) }
        if let demo = store.snapshot {
            Section("موجودی آزمایشی به دلار") {
                LabeledContent("موجودی", value: mtNumber(demo.balance))
                LabeledContent("ارزش حساب", value: mtNumber(demo.equity))
                Text(demo.enabled ? "ربات آمادهٔ معاملهٔ آزمایشی است" : "معاملات خودکار خاموش است")
                ForEach(demo.quotes, id: \.symbol) { quote in
                    LabeledContent(quote.symbol, value: "اسپرد \(mtNumber(quote.spread, digits: 4))٪")
                }
            }
            Section("موقعیت‌های باز حساب دمو") {
                if demo.positions.isEmpty { Text("موقعیت بازی ندارید.") }
                ForEach(demo.positions) { position in
                    VStack(alignment: .leading) {
                        Text("\(position.symbol) • \(position.buy ? "خرید" : "فروش") • \(mtNumber(position.lots, digits: 5)) لات")
                        Text("ورود \(mtNumber(position.price, digits: 6)) • سود و زیان \(mtNumber(position.pnl)) دلار")
                        Text("حد ضرر \(mtNumber(position.sl, digits: 6)) • حد سود \(mtNumber(position.tp, digits: 6))")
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
                Text("حجم \(mtNumber(lots, digits: 5)) لات • ورود \(mtNumber(price))")
            }
            Text("ریسک \(mtNumber(record.risk)) دلار • حد ضرر \(mtNumber(record.sl)) • حد سود \(mtNumber(record.tp))")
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
                Text("\(record.status == "closed" ? record.outcome : "خروج جزئی") • میانگین خروج \(mtNumber(exit, digits: 5))").bold()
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
    var body: some View {
        List {
            MT5AccountSections()
            DemoReport(records: store.records, manual: true)
            DemoReport(records: store.records, manual: false)
        }
        .navigationTitle("ژورنال دموی متاتریدر")
        .environment(\.layoutDirection, .rightToLeft)
        .task { await store.watch() }
        .refreshable { await store.refresh() }
    }
}

struct SignalExecutionCard: View {
    let signal: OteSignal
    let entryPrice: Double
    let stopLoss: Double
    let rrRatio: Double
    let onOrderSubmitted: (() -> Void)?
    @AppStorage("mt5.demo.selected") private var selected = false

    var body: some View {
        if selected {
            MT5TradeCard(orderID: signal.id, base: HyperliquidRiskCalculator.normalizedFuturesSymbol(signal.symbol) ?? "",
                         buy: signal.isBuy, entry: entryPrice, stop: stopLoss, rr: rrRatio)
                .id(signal.id)
        } else {
            HyperliquidTradeCard(signal: signal, entryPrice: entryPrice, stopLoss: stopLoss,
                                 rrRatio: rrRatio, onOrderSubmitted: onOrderSubmitted)
        }
    }
}

private struct MT5TradeCard: View {
    let orderID, base: String
    let buy: Bool
    let entry, stop, rr: Double
    private let store = MT5Store.shared
    @State private var risk = 5.0
    @State private var confirm: MT5Plan?
    @State private var feedback = ""

    var body: some View {
        let symbol = base + "USD"
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("متاتریدر ۵ • فقط دمو").bold().foregroundStyle(.blue)
                if !feedback.isEmpty { Text(feedback).foregroundStyle(.orange) }
                if !["BTC", "ETH"].contains(base) {
                    Text("فعلاً فقط بیت‌کوین و اتریوم در دموی متاتریدر فعال‌اند.")
                } else if !store.paired {
                    Text("در تنظیمات متاتریدر، کد اتصال مک را وارد کنید.")
                } else if let record = store.records.first(where: { $0.signal == orderID }),
                          !["expired", "rejected"].contains(record.status) {
                    MT5RecordView(record: record)
                } else if let demo = store.snapshot {
                    if let record = store.records.first(where: { $0.signal == orderID }) {
                        Text(record.title).foregroundStyle(.orange)
                    }
                    Text("موجودی آزمایشی \(mtNumber(demo.balance)) دلار")
                    if let quote = demo.quotes.first(where: { $0.symbol == symbol }) {
                        Text("\(symbol) • قیمت \(mtNumber(buy ? quote.ask : quote.bid)) • اسپرد \(mtNumber(quote.spread, digits: 4))٪")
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
                        preview(quote, demo: demo)
                    } else { Text("قیمت تازه از بروکر دریافت نشده است.") }
                } else {
                    Text(store.message.isEmpty ? "در حال اتصال به مک…" : store.message)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.layoutDirection, .rightToLeft)
        .task { if !orderID.hasPrefix("manual:") { await store.watch() } }
        .alert(item: $confirm) { plan in
            let side = plan.buy ? "خرید" : "فروش"
            let details = "\(side) \(plan.symbol) • \(mtNumber(plan.lots, digits: 5)) لات\nریسک هدف \(mtNumber(plan.risk)) دلار\nحد ضرر \(mtNumber(plan.sl)) • حد سود \(mtNumber(plan.tp))\nحجم نهایی با قیمت بروکر بررسی می‌شود. کارمزد و لغزش ممکن است زیان را بیشتر کنند."
            return Alert(title: Text("تأیید سفارش آزمایشی"), message: Text(details),
                primaryButton: .default(Text("ارسال به حساب دمو")) {
                    Task {
                        await store.submit(plan)
                        feedback = store.message
                    }
                }, secondaryButton: .cancel(Text("انصراف")))
        }
    }

    private func preview(_ quote: MT5Quote, demo: MT5Snapshot) -> some View {
        let result = Result {
            try MT5Plan(signal: orderID, quote: quote, buy: buy, entry: entry, loss: stop, rr: rr, risk: risk)
        }
        return Group {
            switch result {
            case .failure(let error): Text(error.localizedDescription).foregroundStyle(.orange)
            case .success(let plan):
                Text("حجم تقریبی \(mtNumber(plan.lots, digits: 5)) لات • نسبت سود به ریسک \(mtNumber(rr))")
                Text("حد ضرر \(mtNumber(plan.sl)) • حد سود \(mtNumber(plan.tp))")
                if !demo.enabled {
                    Text("مجوز معاملهٔ ربات در متاتریدر خاموش است.")
                } else if demo.positions.contains(where: { $0.symbol == quote.symbol }) {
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
    @State private var base: String
    @State private var buy = true
    private let store = MT5Store.shared

    init(baseURL: String, initialSymbol: String) {
        self.baseURL = baseURL
        _base = State(initialValue: initialSymbol.uppercased().hasPrefix("ETH") ? "ETH" : "BTC")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack {
                    Picker("نماد", selection: $base) {
                        Text("BTC").tag("BTC")
                        Text("ETH").tag("ETH")
                    }
                    Picker("جهت", selection: $buy) {
                        Text("لانگ").tag(true)
                        Text("شورت").tag(false)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(store.sending)
                .padding(.horizontal)
                if !store.paired {
                    ContentUnavailableView("اتصال به مک لازم است", systemImage: "desktopcomputer",
                        description: Text("در تنظیمات متاتریدر ۵ کد اتصال مک را وارد کنید."))
                } else {
                    ManualDemoTicket(baseURL: baseURL, base: base, buy: buy)
                        .id(base + (buy ? "-buy" : "-sell"))
                }
            }
            .navigationTitle("معاملهٔ دستی • فقط دمو")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("بستن") { dismiss() }.disabled(store.sending)
                }
            }
        }
        .interactiveDismissDisabled(store.sending)
        .environment(\.layoutDirection, .rightToLeft)
        .task { await store.watch() }
    }
}

private struct ManualDemoTicket: View {
    let baseURL, base: String
    let buy: Bool
    private let store = MT5Store.shared
    @State private var orderID = "manual:" + UUID().uuidString
    @State private var stop: Double?
    @State private var target: Double?
    @State private var interacting = false

    private var price: Double? {
        guard let quote = store.snapshot?.quotes.first(where: { $0.symbol == base + "USD" }) else { return nil }
        return buy ? quote.ask : quote.bid
    }

    // Anchor both handles once. Live quotes must never move the user's stop or target.
    private func reset(_ entry: Double) {
        stop = (entry * (buy ? 0.995 : 1.005) * 100).rounded() / 100
        target = (entry * (buy ? 1.01 : 0.99) * 100).rounded() / 100
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let record = store.records.first(where: { $0.signal == orderID }) {
                    MT5RecordView(record: record)
                    Text("وضعیت سفارش را در ژورنال دموی متاتریدر دنبال کنید.")
                } else if let entry = price, let stop, let target {
                    let levels = TradePositionLevels(manualEntry: entry, stop: stop, target: target)
                    Text("چارت \(base)/USDT • ورود بازار با قیمت بروکر \(base)USD")
                        .font(.caption).foregroundStyle(.secondary)
                    LiveChartPanel(baseURL: baseURL, symbol: base + "USDT", interval: "5m",
                        fixedHeight: 300, tradeLevels: levels, usesServerStyle: false,
                        onChartInteractionChange: { interacting = $0 },
                        onTargetPriceDrag: { value in
                            self.target = (max(0.01, value) * 100).rounded() / 100
                        },
                        onStopPriceDrag: { value in
                            self.stop = (max(0.01, value) * 100).rounded() / 100
                        })
                        .environment(\.layoutDirection, .leftToRight)
                    HStack {
                        Text("دستگیره‌های SL و TP را روی چارت بکشید.")
                        Spacer()
                        Button("بازنشانی") { reset(entry) }
                    }.font(.footnote)
                    TradePositionLevelsView(levels: levels, reference: mtNumber(entry), compact: true)
                    if buy ? stop < entry && entry < target : target < entry && entry < stop {
                        MT5TradeCard(orderID: orderID, base: base, buy: buy, entry: entry, stop: stop, rr: levels.ratio)
                    } else {
                        Text("برای جهت انتخابی، حد سود و ضرر را در دو طرف قیمت ورود قرار دهید.")
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text(store.message.isEmpty ? "منتظر قیمت تازهٔ بروکر…" : store.message)
                    Button("بررسی اتصال") { Task { await store.refresh() } }
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .scrollDisabled(interacting)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: price, initial: true) { _, value in
            if stop == nil, let value { reset(value) }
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


private final class NobitexRedirectGuard: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private struct NobitexSnapshot {
    struct Market: Decodable {
        let maxLeverage: String
        let buyEnabled, sellEnabled: Bool
    }
    struct Book: Decodable {
        let bids, asks: [[String]]
        var spread: Double? {
            guard let b = bids.first?.first, let a = asks.first?.first,
                  let bid = Double(b), let ask = Double(a), bid > 0, ask >= bid, ask.isFinite else { return nil }
            return 200 * (ask - bid) / (ask + bid)
        }
    }
    struct Position: Decodable, Identifiable {
        let id: Int
        let srcCurrency, dstCurrency, side, status: String
        let leverage: String?
    }
    struct Positions: Decodable {
        let positions: [Position]
        let hasNext: Bool?
    }
    struct Wallets: Decodable {
        struct Wallet: Decodable { let balance: String }
        let wallets: [String: Wallet]
    }
    struct Markets: Decodable { let markets: [String: Market] }
    let markets: [String: Market]
    let books: [String: Book]
    let positions: Positions?
    let balance: String?
    let updated = Date()

    static func load(secret: String) async throws -> Self {
        let session = URLSession(configuration: .ephemeral, delegate: NobitexRedirectGuard(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        func encoded(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        }
        func read(_ path: String, body: String = "", authenticated: Bool = true) async throws -> Data {
            guard let url = URL(string: "https://apiv2.nobitex.ir" + path) else { throw URLError(.badURL) }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("TraderBot/Structura-1.0", forHTTPHeaderField: "User-Agent")
            let method = body.isEmpty ? "GET" : "POST"
            request.httpMethod = method
            if !body.isEmpty {
                request.httpBody = Data(body.utf8)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            if authenticated && !secret.isEmpty {
                let base = secret.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                guard let bytes = Data(base64Encoded: base.count == 43 ? base + "=" : base),
                      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: bytes) else {
                    throw URLError(.userAuthenticationRequired)
                }
                let timestamp = String(Int(Date().timeIntervalSince1970))
                let signature = try key.signature(for: Data((timestamp + method + path + body).utf8))
                request.setValue(encoded(key.publicKey.rawRepresentation), forHTTPHeaderField: "Nobitex-Key")
                request.setValue(encoded(signature), forHTTPHeaderField: "Nobitex-Signature")
                request.setValue(timestamp, forHTTPHeaderField: "Nobitex-Timestamp")
            }
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode
            if code == 401 || code == 403 { throw URLError(.userAuthenticationRequired) }
            guard code == 200, var json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json.removeValue(forKey: "status") as? String == "ok" else { throw URLError(.badServerResponse) }
            return try JSONSerialization.data(withJSONObject: json)
        }
        let decoder = JSONDecoder()
        let markets = try decoder.decode(Markets.self, from: await read("/margin/markets/list")).markets
        let books = try decoder.decode([String: Book].self, from: await read("/v3/orderbook/all", authenticated: false))
        if secret.isEmpty { return Self(markets: markets, books: books, positions: nil, balance: nil) }
        let wallet = try decoder.decode(Wallets.self, from: await read("/v2/wallets", body: #"{"currencies":"usdt","type":"margin"}"#))
        let positions = try decoder.decode(Positions.self, from: await read("/positions/list?status=active"))
        return Self(markets: markets, books: books, positions: positions, balance: wallet.wallets["usdt"]?.balance)
    }
}

struct NobitexPanel: View {
    var initialSymbol = ""
    @State private var snapshot: NobitexSnapshot?
    @State private var secret = ""
    @State private var query = ""
    @State private var message = ""
    @State private var loading = false
    @State private var revision = 0
    @State private var accountMode = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            Section("نوبیتکس • فقط مشاهده") {
                Text("برای مشاهدهٔ حساب، فقط Secret Key کلید خواندنی را وارد کنید. کلید با خروج از صفحه یا رفتن به پس‌زمینه پاک می‌شود.")
                    .font(.footnote).foregroundStyle(.secondary)
                SecureField("Secret Key", text: $secret)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                    .disabled(accountMode || loading)
                if !accountMode {
                    Button("بررسی حساب واقعی") { accountMode = true; revision += 1 }
                        .disabled(secret.isEmpty || loading)
                } else {
                    Button("قطع اتصال و پاک کردن کلید") { reset() }
                }
                if loading { ProgressView() }
                if !message.isEmpty { Text(message).foregroundStyle(.orange) }
                if let snapshot {
                    LabeledContent("آخرین دریافت", value: snapshot.updated.formatted(date: .omitted, time: .standard))
                    if let active = snapshot.positions {
                        LabeledContent("موجودی تعهدی USDT", value: snapshot.balance ?? "—")
                        Text("موقعیت‌های فعال")
                        if active.positions.isEmpty { Text("موقعیت فعالی ندارید.") }
                        ForEach(active.positions) { position in
                            LabeledContent(position.srcCurrency.uppercased() + "/" + position.dstCurrency.uppercased(),
                                           value: position.side + " • " + (position.leverage ?? "—") + "×")
                        }
                        if active.hasNext == true { Text("فقط صفحهٔ اول نمایش داده شده است.") }
                    } else { Text("اطلاعات عمومی بازار • اهرم حساب می‌تواند متفاوت باشد.") }
                }
            }
            if let snapshot {
                let symbols = snapshot.markets.keys.filter { $0.hasSuffix("USDT") }.sorted()
                Section("تعهدی تتری • \(symbols.count) بازار") {
                    TextField("جستجوی نماد", text: $query).autocorrectionDisabled()
                    ForEach(symbols.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { symbol in
                        if let market = snapshot.markets[symbol] {
                            let book = snapshot.books[symbol]
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(verbatim: symbol).bold()
                                    Spacer()
                                    Text("سقف اهرم \(market.maxLeverage)×")
                                }
                                Text("Bid \(book?.bids.first?.first ?? "—")  ·  Ask \(book?.asks.first?.first ?? "—")")
                                    .monospacedDigit().environment(\.layoutDirection, .leftToRight)
                                if let spread = book?.spread {
                                    Text("اسپرد \(mtNumber(spread, digits: 4))٪")
                                } else { Text("قیمت دوطرفه موجود نیست") }
                                if !market.buyEnabled { Text("خرید غیرفعال") }
                                if !market.sellEnabled { Text("فروش غیرفعال") }
                            }.font(.subheadline)
                        }
                    }
                }
            }
        }
        .navigationTitle("نوبیتکس")
        .environment(\.layoutDirection, .rightToLeft)
        .toolbar {
            Button("تازه‌سازی", systemImage: "arrow.clockwise") { revision += 1 }.disabled(loading)
        }
        .onAppear { query = initialSymbol.uppercased().replacingOccurrences(of: "/", with: "") }
        .onDisappear { reset() }
        .onChange(of: phase) { if phase == .background { reset() } }
        .task(id: revision) {
            let current = revision
            loading = true
            message = ""
            defer { if current == revision { loading = false } }
            do {
                let result = try await NobitexSnapshot.load(secret: accountMode ? secret.trimmingCharacters(in: .whitespacesAndNewlines) : "")
                guard !Task.isCancelled, current == revision else { return }
                snapshot = result
            } catch {
                guard !Task.isCancelled, current == revision else { return }
                snapshot = nil
                message = (error as? URLError)?.code == .userAuthenticationRequired
                    ? String(localized: "کلید خواندنی و IP مجاز آیفون را بررسی کنید.")
                    : String(localized: "دریافت اطلاعات ناموفق بود. دوباره تلاش کنید.")
                secret = ""
                accountMode = false
            }
        }
    }

    private func reset() {
        secret = ""
        snapshot = nil
        accountMode = false
        revision += 1
    }
}
