import SwiftUI

private struct TradeAnalysisImageZoom: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .scaleEffect(scale)
                        .offset(offset)
                        .gesture(MagnifyGesture().onChanged { value in
                            scale = min(max(baseScale * value.magnification, 1), 5)
                        }.onEnded { _ in
                            baseScale = scale
                            if scale <= 1 { offset = .zero; baseOffset = .zero }
                        })
                        .simultaneousGesture(DragGesture().onChanged { value in
                            guard scale > 1 else { return }
                            offset = CGSize(width: baseOffset.width + value.translation.width,
                                            height: baseOffset.height + value.translation.height)
                        }.onEnded { _ in baseOffset = offset })
                } placeholder: {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .clipped()
            }
            .navigationTitle("تصویر تحلیل سرور")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("بستن") { dismiss() } } }
        }
    }
}

struct ForwardTradeChartView: View {
    @ObservedObject var store: TradeStore
    let tradeID: String
    let baseURL: String

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var feed = CandleFeed()
    @StateObject private var verificationFeed = CandleFeed()
    @State private var focus = TimeFocus.entry
    @State private var showFiveMinute = false
    @State private var showAnalysisImage = false

    private enum TimeFocus: Hashable {
        case entry, result
    }

    private var trade: ConfirmedTrade? {
        store.trades.first { $0.signalId == tradeID }
    }

    var body: some View {
        Group {
            if let trade {
                let interval = showFiveMinute ? "5m" : supportedInterval(trade.timeframe)
                let position = position(for: trade, interval: interval)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        tradeHeader(trade)
                        serverAnalysisImage(trade)
                        if position.exitTime != nil {
                            Picker("زمان چارت", selection: $focus) {
                                Text("ورود به معامله").tag(TimeFocus.entry)
                                Text("نتیجهٔ معامله").tag(TimeFocus.result)
                            }
                            .pickerStyle(.segmented)
                        }
                        if supportedInterval(trade.timeframe) != "5m" {
                            Toggle("نمایش کندل‌های ۵ دقیقه‌ای برای بررسی نتیجه", isOn: $showFiveMinute)
                        }
                        chart(trade: trade, interval: interval, position: position)
                        outcomeDetails(trade)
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
        .sheet(isPresented: $showAnalysisImage) {
            if let trade, let url = analysisURL(for: trade) {
                TradeAnalysisImageZoom(url: url)
            }
        }
    }

    private func analysisURL(for trade: ConfirmedTrade) -> URL? {
        guard var components = URLComponents(string: baseURL),
              let encoded = trade.signalId.addingPercentEncoding(
                withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) else { return nil }
        let prefix = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.percentEncodedPath = (prefix.isEmpty ? "" : "/" + prefix) + "/api/signals/" + encoded + "/chart.png"
        return components.url
    }

    private func serverAnalysisImage(_ trade: ConfirmedTrade) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("تصویر تحلیل سرور").font(.headline)
            if let url = analysisURL(for: trade) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .empty:
                        ProgressView("در حال دریافت تصویر تحلیل…").frame(maxWidth: .infinity, minHeight: 160)
                    case .success(let image):
                        image.resizable().scaledToFit()
                            .clipShape(.rect(cornerRadius: 12))
                            .contentShape(Rectangle())
                            .onTapGesture { showAnalysisImage = true }
                    case .failure:
                        Text("تصویر این سیگنال از سرور در دسترس نیست.").foregroundStyle(.secondary)
                    @unknown default:
                        EmptyView()
                    }
                }
                Text("این تصویر از سرور دریافت می‌شود و ممکن است مربوط به وضعیت فعلی سیگنال باشد.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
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
        let candles = feed.candles

        return VStack(alignment: .leading, spacing: 8) {
            if candles.count >= 2 {
                CandleChartCanvas(candles: candles, interval: interval, symbol: trade.symbol, position: position, focusTime: time)
                    .id("\(interval)|\(focus)")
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

    private func isOutcomeVerified(_ trade: ConfirmedTrade) -> Bool {
        guard trade.status != .open, let time = trade.serverCandleAt?.timeIntervalSince1970,
              let candle = verificationFeed.candles.first(where: { abs($0.time - time) < 1 }),
              time >= trade.confirmedAt.timeIntervalSince1970 else { return false }
        let targetHit = trade.direction == "bullish" ? candle.high >= trade.takeProfit : candle.low <= trade.takeProfit
        let stopHit = trade.direction == "bullish" ? candle.low <= trade.stopLoss : candle.high >= trade.stopLoss
        guard targetHit != stopHit else { return false }
        return trade.status == .target ? targetHit : stopHit
    }

    private func outcomeDetails(_ trade: ConfirmedTrade) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("دلیل سیگنال").font(.headline)
            Text(trade.label)
            Text("جزئیات کامل دلیل تولید سیگنال در این معامله ذخیره نشده است.")
                .font(.caption).foregroundStyle(.secondary)
            if trade.status != .open {
                Text("نتیجه ثبت‌شده توسط سرور").font(.headline)
                if isOutcomeVerified(trade) {
                    Text(trade.status == .target ? "کندل پنج‌دقیقه‌ای به سطح سود رسیده است." : "کندل پنج‌دقیقه‌ای به سطح ضرر رسیده است.")
                    Text("زمان دقیق برخورد در اطلاعات سرور ثبت نشده است.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("برخورد با داده‌های موجود تأیید نشد؛ نتیجه را بررسی کنید.")
                        .foregroundStyle(.orange)
                }
            } else if let reason = trade.serverReason, !reason.isEmpty {
                Text("دلیل ثبت‌شده: \(reason)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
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
            exitPrice: isOutcomeVerified(trade) ? exitPrice : nil,
            candleDuration: duration
        )
    }

    private func loadCandles(_ trade: ConfirmedTrade, interval: String) async {
        async let chartLoad: Void = feed.load(baseURL: baseURL, symbol: trade.symbol, interval: interval, includeHistory: true)
        async let checkLoad: Void = verificationFeed.load(baseURL: baseURL, symbol: trade.symbol, interval: "5m", includeHistory: true)
        _ = await (chartLoad, checkLoad)
    }
}
