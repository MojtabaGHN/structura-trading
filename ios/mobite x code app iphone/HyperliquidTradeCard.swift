import SwiftUI
import Foundation

struct HyperliquidTradeCard: View {
    let signal: OteSignal
    let entryPrice: Double
    let stopLoss: Double
    let rrRatio: Double
    let onOrderSubmitted: (() -> Void)?

    private let store = HyperliquidExecutionStore.shared
    @State private var risk = "5"
    @State private var leverage = 3
    @State private var market: HLMarket?
    @State private var error = ""
    @State private var refresh = 0
    @State private var confirmation: Confirmation?

    private struct Confirmation: Identifiable {
        let id: String
        let network: HLNetwork
        let agent: String
        let plan: HLPlan
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("هایپرلیکویید").bold()
                    Spacer()
                    Text(store.network.title).foregroundStyle(store.network == .mainnet ? Color.red : .blue)
                }
                if let record = store.submittedRecord(for: signal.id) {
                    Text("ورود انجام شد. شمارهٔ سفارش \(record.orderId)")
                    Text("قیمت ورود \(record.entryPrice.formatted()) • حجم \(record.quantity.formatted())")
                    if !record.warning.isEmpty {
                        Text(record.warning + "\nهمین حالا موقعیت را در صرافی بررسی کنید.").foregroundStyle(.red)
                    }
                } else {
                    HStack {
                        Text("ریسک به دلار")
                        TextField("۵", text: $risk).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    HStack {
                        ForEach([5, 10, 20, 50], id: \.self) { value in
                            Button("$\(value)") { risk = String(value) }
                        }
                    }.buttonStyle(.bordered)
                    if let market {
                        Picker("اهرم", selection: $leverage) {
                            ForEach(1...market.maxLeverage, id: \.self) { n in Text("\(n)×").tag(n) }
                        }
                        Text("نسبت سود به ریسک سیگنال \(rrRatio.formatted())")
                        Text("\(market.name) · \(market.mid.formatted(.number.precision(.significantDigits(1...7))))")
                            .environment(\.layoutDirection, .leftToRight)
                        preview(market)
                    } else {
                        Text(error.isEmpty ? "در حال دریافت قیمت…" : error)
                    }
                    Button("به‌روزرسانی قیمت") { refresh += 1 }
                    if store.hasConfiguredKeys {
                        Button("تست اتصال و موجودی") { Task { await store.test() } }
                        if store.orderSignalID == signal.id && !store.orderMessage.isEmpty {
                            Text(store.orderMessage).foregroundStyle(.orange)
                        }
                        if !store.message.isEmpty { Text(store.message) }
                    } else {
                        Text("ابتدا در تنظیمات، نمایندهٔ معاملاتی را ثبت کنید.")
                    }
                }
            }
            .disabled(store.busy)
            .buttonStyle(.borderless)
        }
        .environment(\.layoutDirection, .rightToLeft)
        .task(id: "\(store.network.rawValue)-\(signal.id)-\(refresh)") {
            market = nil
            confirmation = nil
            error = ""
            do {
                let result = try await store.api.market(signal.symbol)
                guard !Task.isCancelled else { return }
                leverage = min(leverage, result.maxLeverage)
                market = result
            } catch {
                if !Task.isCancelled { self.error = (error as? HLFailure)?.message ?? "قیمت دریافت نشد." }
            }
        }
        .alert(item: $confirmation) { item in
            let plan = item.plan
            let side = plan.long ? "خرید" : "فروش"
            let details = "\(side) \(plan.size) \(plan.market.name) با اهرم مشترک \(plan.leverage)×\nحد قیمت ورود \(plan.limit)\nحد ضرر \(plan.stop) • حد سود \(plan.target)\nلغزش و کارمزد می‌توانند زیان را بیشتر کنند."
            return Alert(title: Text(item.network.title), message: Text(details),
                primaryButton: .destructive(Text(item.network == .mainnet ? "ارسال سفارش واقعی" : "ارسال سفارش آزمایشی")) {
                    Task {
                        if await store.submit(plan, id: item.id, network: item.network, agent: item.agent) {
                            onOrderSubmitted?()
                        }
                    }
                }, secondaryButton: .cancel(Text("انصراف")))
        }
    }

    private func preview(_ market: HLMarket) -> some View {
        let normalized = risk.map { $0.wholeNumberValue.map(String.init) ?? String($0) }.joined()
            .replacingOccurrences(of: "٫", with: ".").replacingOccurrences(of: ",", with: ".")
        let result = Result {
            try HLPlan(market: market, long: signal.isBuy, entry: entryPrice, loss: stopLoss, rr: rrRatio,
                       risk: Double(normalized) ?? 0, leverage: leverage)
        }
        return Group {
            switch result {
            case .failure(let error):
                Text(error.localizedDescription).foregroundStyle(.orange)
            case .success(let plan):
                Text("حجم \(plan.size) • ارزش \(plan.notional.formatted(.number.precision(.fractionLength(2)))) دلار")
                Text("مارجین تقریبی \((plan.notional / Double(leverage)).formatted(.number.precision(.fractionLength(2)))) دلار")
                Text("حد ضرر \(plan.stop) • حد سود \(plan.target)")
                Text("ریسک در قیمت فعلی \(plan.estimatedRisk.formatted(.number.precision(.fractionLength(2)))) دلار، پیش از کارمزد و لغزش")
                if plan.liquidationWarning {
                    Text("احتمال لیکویید شدن پیش از حد ضرر وجود دارد. اهرم را کاهش دهید.").foregroundStyle(.red)
                }
                Button("بررسی و تأیید سفارش") {
                    if let account = store.account {
                        confirmation = Confirmation(id: signal.id, network: store.network, agent: account.agent, plan: plan)
                    }
                }.buttonStyle(.borderedProminent).disabled(!store.hasConfiguredKeys)
            }
        }
    }
}
