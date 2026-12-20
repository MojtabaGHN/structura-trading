import SwiftUI

struct ForwardTradeChartView: View {
    @ObservedObject var store: TradeStore
    let tradeID: String
    let baseURL: String

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var feed = CandleFeed()
    @State private var focus = TimeFocus.entry

    private enum TimeFocus: Hashable {
        case entry, result
    }

    private var trade: ConfirmedTrade? {
        store.trades.first { $0.signalId == tradeID }
    }

    var body: some View {
        Group {
            if let trade {
                let interval = supportedInterval(trade.timeframe)
                let position = position(for: trade, interval: interval)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        tradeHeader(trade)
                        if position.exitTime != nil {
                            Picker("زمان چارت", selection: $focus) {
                                Text("ورود به معامله").tag(TimeFocus.entry)
                                Text("نتیجهٔ معامله").tag(TimeFocus.result)
                            }
                            .pickerStyle(.segmented)
                        }
                        chart(trade: trade, interval: interval, position: position)
                        tradeLevels(trade)
                    }
                    .padding()
                }
                .refreshable { await loadCandles(trade, interval: interval) }
                .task(id: "\(tradeID)|\(baseURL)|\(interval)|\(scenePhase == .active)|\(trade.serverStatus ?? "")") {
                    guard scenePhase == .active else { return }
                    await loadCandles(trade, interval: interval)
                    while !Task.isCancelled && trade.status == .open && trade.serverStatus != "unresolved" {
                        do { try await Task.sleep(for: .seconds(30)) }
                        catch { return }
                        await loadCandles(trade, interval: interval)
                    }
                }
            } else {
                ContentUnavailableView("معامله در دسترس نیست", systemImage: "chart.xyaxis.line")
            }
        }
        .navigationTitle("چارت معامله")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func tradeHeader(_ trade: ConfirmedTrade) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(trade.ticker)
                    .font(.title3.bold())
                Text(trade.tfLabel)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                if trade.direction == "bullish" {
                    Label("لانگ", systemImage: "arrow.up.right")
                        .foregroundStyle(ChartPalette.up)
                } else {
                    Label("شورت", systemImage: "arrow.down.right")
                        .foregroundStyle(ChartPalette.down)
                }
            }

            Text("ورود: \(trade.confirmedAt, format: .dateTime.year().month().day().hour().minute())")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            switch trade.status {
            case .target:
                Label("تارگت ثبت شد", systemImage: "checkmark.circle")
                    .foregroundStyle(ChartPalette.up)
            case .stop:
                Label("حد ضرر ثبت شد", systemImage: "exclamationmark.circle")
                    .foregroundStyle(ChartPalette.down)
            case .open:
                if trade.serverStatus == "unresolved" {
                    Label("نیاز به بررسی", systemImage: "questionmark.circle")
                        .foregroundStyle(.orange)
                } else {
                    Label("معامله باز است", systemImage: "clock")
                        .foregroundStyle(.secondary)
                }
            }
            if let candle = trade.serverCandleAt {
                Text("کندل برخورد: \(candle, format: .dateTime.year().month().day().hour().minute())")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func chart(trade: ConfirmedTrade, interval: String, position: ForwardChartPosition) -> some View {
        let time = focus == .result ? position.exitTime ?? position.entryTime : position.entryTime
        let candles = candles(near: time)

        return VStack(alignment: .leading, spacing: 8) {
            if candles.count >= 2 {
                CandleChartCanvas(candles: candles, interval: interval, symbol: trade.symbol, position: position)
                    .id(focus)
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(height: 340)
                    .background(ChartPalette.background)
                    .clipShape(.rect(cornerRadius: 12))

                if position.candleIndex(at: time, in: candles) == nil {
                    Text("کندل این زمان در تاریخچهٔ در دسترس نیست. خطوط قیمت از ژورنال معامله خوانده شده‌اند.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if feed.errorMessage != nil {
                    Text("به‌روزرسانی کندل‌ها ناموفق بود.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if feed.errorMessage != nil {
                ContentUnavailableView {
                    Label("کندل‌های چارت در دسترس نیستند", systemImage: "chart.xyaxis.line")
                } actions: {
                    Button("تلاش دوباره") {
                        Task { await loadCandles(trade, interval: interval) }
                    }
                }
            } else {
                ProgressView("در حال دریافت چارت…")
                    .frame(maxWidth: .infinity, minHeight: 180)
            }
        }
    }

    private func tradeLevels(_ trade: ConfirmedTrade) -> some View {
        VStack(spacing: 10) {
            level("ورود", color: .accentColor, price: trade.entryPrice, reference: trade.priceReference)
            level("حد ضرر", color: ChartPalette.down, price: trade.stopLoss, reference: trade.priceReference)
            level("تارگت", color: ChartPalette.up, price: trade.takeProfit, reference: trade.priceReference)
            Divider()
            LabeledContent("نسبت سود به ریسک") {
                Text(trade.rrRatio, format: .number.precision(.fractionLength(0...2)))
                    .monospacedDigit()
            }
        }
        .padding(14)
        .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
    }

    private func level(_ title: LocalizedStringKey, color: Color, price: Double, reference: String?) -> some View {
        LabeledContent {
            Text(PriceFormatterHelper.format(price, reference: reference))
                .monospacedDigit()
                .environment(\.layoutDirection, .leftToRight)
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: "circle.fill")
                    .imageScale(.small)
                    .foregroundStyle(color)
            }
        }
    }

    private func candles(near time: TimeInterval) -> [Candle] {
        let data = feed.candles
        guard !data.isEmpty else { return [] }
        let pivot = data.lastIndex(where: { $0.time <= time }) ?? data.startIndex
        let count = 66
        let start = min(max(0, pivot - 30), max(0, data.count - count))
        return Array(data[start..<min(start + count, data.count)])
    }

    private func supportedInterval(_ timeframe: String) -> String {
        let interval = timeframe.lowercased()
        return ["5m", "15m", "30m", "4h", "1d"].contains(interval) ? interval : "5m"
    }

    private func position(for trade: ConfirmedTrade, interval: String) -> ForwardChartPosition {
        let duration: TimeInterval = switch interval {
        case "15m": 900
        case "30m": 1800
        case "4h": 14400
        case "1d": 86400
        default: 300
        }
        let exitPrice: Double? = switch trade.status {
        case .target: trade.takeProfit
        case .stop: trade.stopLoss
        case .open: nil
        }
        return ForwardChartPosition(
            entryTime: trade.confirmedAt.timeIntervalSince1970,
            entry: trade.entryPrice,
            stop: trade.stopLoss,
            target: trade.takeProfit,
            exitTime: trade.serverCandleAt?.timeIntervalSince1970,
            exitPrice: exitPrice,
            candleDuration: duration
        )
    }

    private func loadCandles(_ trade: ConfirmedTrade, interval: String) async {
        await feed.load(baseURL: baseURL, symbol: trade.symbol, interval: interval, includeHistory: true)
    }
}
