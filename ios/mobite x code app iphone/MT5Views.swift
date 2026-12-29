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
            Text("\(record.symbol) • \(record.buy ? "خرید" : "فروش") • \(record.title)").bold()
            Text(Date(timeIntervalSince1970: record.created / 1000), format: .dateTime.month().day().hour().minute())
                .font(.caption).foregroundStyle(.secondary)
            if let lots = record.lots, let price = record.price {
                Text("حجم \(mtNumber(lots, digits: 5)) لات • ورود \(mtNumber(price))")
            }
            Text("ریسک \(mtNumber(record.risk)) دلار • حد ضرر \(mtNumber(record.sl)) • حد سود \(mtNumber(record.tp))")
            if let pnl = record.pnl {
                Text("سود و زیان تحقق‌یافته \(mtNumber(pnl)) دلار")
                    .foregroundStyle(pnl < 0 ? Color.red : .primary)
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
            Section("سوابق آزمایشی این اپ") {
                if store.records.isEmpty { Text("هنوز سفارشی ارسال نشده است.") }
                ForEach(store.records) { record in MT5RecordView(record: record) }
            }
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
            MT5TradeCard(signal: signal, entry: entryPrice, stop: stopLoss, rr: rrRatio)
                .id(signal.id)
        } else {
            HyperliquidTradeCard(signal: signal, entryPrice: entryPrice, stopLoss: stopLoss,
                                 rrRatio: rrRatio, onOrderSubmitted: onOrderSubmitted)
        }
    }
}

private struct MT5TradeCard: View {
    let signal: OteSignal
    let entry, stop, rr: Double
    private let store = MT5Store.shared
    @State private var risk = 5.0
    @State private var confirm: MT5Plan?
    @State private var feedback = ""

    var body: some View {
        let base = HyperliquidRiskCalculator.normalizedFuturesSymbol(signal.symbol) ?? ""
        let symbol = base + "USD"
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("متاتریدر ۵ • فقط دمو").bold().foregroundStyle(.blue)
                if !feedback.isEmpty { Text(feedback).foregroundStyle(.orange) }
                if !["BTC", "ETH"].contains(base) {
                    Text("فعلاً فقط بیت‌کوین و اتریوم در دموی متاتریدر فعال‌اند.")
                } else if !store.paired {
                    Text("در تنظیمات متاتریدر، کد اتصال مک را وارد کنید.")
                } else if let record = store.records.first(where: { $0.signal == signal.id }),
                          !["expired", "rejected"].contains(record.status) {
                    MT5RecordView(record: record)
                } else if let demo = store.snapshot {
                    if let record = store.records.first(where: { $0.signal == signal.id }) {
                        Text(record.title).foregroundStyle(.orange)
                    }
                    Text("موجودی آزمایشی \(mtNumber(demo.balance)) دلار")
                    if let quote = demo.quotes.first(where: { $0.symbol == symbol }) {
                        Text("\(symbol) • قیمت \(mtNumber(signal.isBuy ? quote.ask : quote.bid)) • اسپرد \(mtNumber(quote.spread, digits: 4))٪")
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
        .task { await store.watch() }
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
            try MT5Plan(signal: signal.id, quote: quote, buy: signal.isBuy, entry: entry, loss: stop, rr: rr, risk: risk)
        }
        return Group {
            switch result {
            case .failure(let error): Text(error.localizedDescription).foregroundStyle(.orange)
            case .success(let plan):
                Text("حجم تقریبی \(mtNumber(plan.lots, digits: 5)) لات • نسبت سود به ریسک سیگنال \(mtNumber(rr))")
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
