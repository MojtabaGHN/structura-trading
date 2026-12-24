import SwiftUI

private struct TradeServerChartImage: View {
    let url: URL
    let title: String
    var onUnavailable: (() -> Void)? = nil

    @State private var image: UIImage?
    @State private var loadedURL: URL?
    @State private var errorMessage: String?
    @Binding var showWideChart: Bool
    @State private var showFullscreen = false
    @State private var retryCount = 0

    private var imageURL: URL {
        guard showWideChart, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "zoom" }
        items.append(URLQueryItem(name: "zoom", value: "out"))
        components.queryItems = items
        return components.url ?? url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("تصویر تحلیل سرور").font(.headline)
            if let image, loadedURL == imageURL {
                Button {
                    showFullscreen = true
                } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("نمایش تمام‌صفحهٔ تصویر تحلیل")
            } else if let errorMessage {
                Text(errorMessage).foregroundStyle(.secondary)
                Button("تلاش دوباره") { retryCount += 1 }
            } else {
                ProgressView("در حال دریافت تصویر تحلیل…")
                    .frame(maxWidth: .infinity, minHeight: 160)
            }

            Button {
                showWideChart.toggle()
            } label: {
                Label(showWideChart ? "نمای معمولی" : "نمای بازتر", systemImage: "minus.magnifyingglass")
            }
            .buttonStyle(.bordered)

            Text("این تصویر از سرور دریافت می‌شود و ممکن است مربوط به وضعیت فعلی سیگنال باشد.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .task(id: "\(imageURL.absoluteString)|\(retryCount)") {
            let requestedURL = imageURL
            image = nil
            loadedURL = nil
            errorMessage = nil
            do {
                let result = try await SignalChartCache.shared.image(for: requestedURL, requireWide: showWideChart)
                guard !Task.isCancelled, requestedURL == imageURL else { return }
                image = result
                loadedURL = requestedURL
            } catch {
                guard !Task.isCancelled, requestedURL == imageURL else { return }
                if let typed = error as? SignalChartCache.ImageError, typed == .signalExpired {
                    onUnavailable?()
                    return
                }
                errorMessage = (error as? SignalChartCache.ImageError)?.errorDescription
                    ?? String(localized: "تصویر این سیگنال از سرور در دسترس نیست.")
            }
        }
        .fullScreenCover(isPresented: $showFullscreen) {
            if let image {
                FullscreenChartSheet(title: title, image: image)
            }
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
    @State private var focus = TimeFocus.live
    @State private var showTradePosition = true
    @State private var fullscreenOutcome: UIImage?
    @State private var showWideChart = false
    @State private var showServerChartDisclosure = false
    @State private var serverChartUnavailable = false
    @State private var showFiveMinute = false
    @State private var frozenAnalysis: SignalAnalysisResponse?
    @State private var liveAnalysis: SignalAnalysisResponse?
    @State private var analysisLoadFinished = false
    @State private var isChartInteracting = false
    private enum TimeFocus: Hashable {
        case live, entry, result
    }

    private var trade: ConfirmedTrade? {
        store.trades.first { $0.signalId == tradeID }
    }

    private func isIranStockTrade(_ trade: ConfirmedTrade) -> Bool {
        let upper = trade.symbol.uppercased()
        if upper.hasPrefix("TSE:") || upper.hasPrefix("IR:") || upper.hasPrefix("TSE_") { return true }
        return trade.symbol.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
    }

    var body: some View {
        Group {
            if let trade {
                let dailyOnly = isIranStockTrade(trade)
                let interval = (focus == .result && showFiveMinute && !dailyOnly) ? "5m" : supportedInterval(trade.timeframe)
                let cachedOutcome = trade.status != .open ? outcomeCandles(for: trade) : []
                let outcomeVerified = isOutcomeVerified(trade, outcomeCandles: cachedOutcome)
                let position = position(for: trade, interval: interval, outcomeVerified: outcomeVerified)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        tradeHeader(trade)
                        Text("چارت معامله").font(.headline)
                        Picker("زمان چارت", selection: $focus) {
                            if trade.status == .open { Text("زنده").tag(TimeFocus.live) }
                            Text("ورود").tag(TimeFocus.entry)
                            if position.exitTime != nil { Text("نتیجه").tag(TimeFocus.result) }
                        }
                        .pickerStyle(.segmented)
                        if focus == .result, !dailyOnly, supportedInterval(trade.timeframe) != "5m" {
                            Toggle("نمایش کندل‌های ۵ دقیقه‌ای برای بررسی نتیجه", isOn: $showFiveMinute)
                        }
                        Toggle(isOn: $showTradePosition) {
                            Label("ابزار سود و ریسک معامله", systemImage: "slider.horizontal.3")
                        }
                        chart(trade: trade, interval: interval, position: position, outcomeCandles: cachedOutcome)
                        if showTradePosition { tradeLevels(trade) }
                        if focus == .result, trade.status != .open {
                            tradeResult(trade, outcomeCandles: cachedOutcome)
                        }
                        if trade.status == .open, !serverChartUnavailable, let url = analysisURL(for: trade) {
                            DisclosureGroup("تصویر تحلیل سرور", isExpanded: $showServerChartDisclosure) {
                                if showServerChartDisclosure {
                                    TradeServerChartImage(
                                        url: url,
                                        title: "\(trade.ticker) · \(trade.tfLabel)",
                                        onUnavailable: { serverChartUnavailable = true },
                                        showWideChart: $showWideChart
                                    )
                                }
                            }
                        }
                        outcomeDetails(trade, outcomeVerified: outcomeVerified)
                    }
                    .padding()
                }
                .scrollDisabled(isChartInteracting)
                .onChange(of: interval) { oldInterval, newInterval in
                    if newInterval != "5m" && oldInterval != newInterval {
                        feed.reset()
                    }
                }
                .onChange(of: trade.status, initial: true) {
                    if trade.status != .open, focus == .live {
                        focus = .entry
                    }
                }
                .onChange(of: position.exitTime) {
                    if position.exitTime == nil, focus == .result {
                        focus = .entry
                    }
                }
                .refreshable {
                    await store.refresh()
                    await loadCandles(trade, interval: interval, includeLiveAnalysis: false)
                    if focus == .live && trade.status == .open {
                        await loadLiveAnalysis(trade, interval: interval)
                    }
                    if frozenAnalysis == nil { await loadAnalysis(trade: trade) }
                }
                .task(id: "\(tradeID)|\(baseURL)|\(trade.status.rawValue)") { await loadAnalysis(trade: trade) }
                .task(id: "\(tradeID)|\(baseURL)|\(interval)|\(focus)|\(showWideChart)|\(scenePhase == .active)|\(trade.status.rawValue)") {
                    guard scenePhase == .active, trade.status == .open, focus == .live else { return }
                    await loadLiveAnalysis(trade, interval: interval)
                }
                .task(id: "\(tradeID)|\(baseURL)|\(interval)|\(focus)|\(scenePhase == .active)|\(trade.status)|\(trade.serverStatus ?? "")") {
                    guard scenePhase == .active else { return }
                    let chartFeed = interval == "5m" ? verificationFeed : feed
                    if trade.status != .open, chartFeed.candles.count >= 2, !outcomeCandles(for: trade).isEmpty {
                        return
                    }
                    await loadCandles(trade, interval: interval, refreshVerification: trade.status == .open || outcomeCandles(for: trade).isEmpty, includeLiveAnalysis: false)
                    guard trade.status == .open else { return }
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(30)) }
                        catch { return }
                        await loadCandles(trade, interval: interval, refreshVerification: true, includeLiveAnalysis: focus == .live)
                    }
                }
            } else {
                ContentUnavailableView("معامله در دسترس نیست", systemImage: "chart.xyaxis.line")
            }
        }
        .navigationTitle("چارت معامله")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: Binding(
            get: { fullscreenOutcome != nil },
            set: { if !$0 { fullscreenOutcome = nil } }
        )) {
            if let fullscreenOutcome {
                FullscreenChartSheet(title: String(localized: "تصویر نتیجهٔ معامله"), image: fullscreenOutcome)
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
                VStack(alignment: .leading, spacing: 3) {
                    Text(trade.serverStatus == "unresolved" ? "زمان کندل نیازمند بررسی" : trade.status == .target ? "زمان کندل برخورد به تارگت" : "زمان کندل برخورد به حد ضرر")
                        .font(.subheadline.weight(.semibold))
                    Text(candle, format: .dateTime.year().month().day().hour().minute())
                        .font(.subheadline.monospacedDigit())
                    Text(isIranStockTrade(trade)
                         ? "شروع کندل روزانه؛ زمان دقیق برخورد ثبت نشده است."
                         : "شروع کندل ۵ دقیقه‌ای؛ زمان دقیق برخورد ثبت نشده است.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if trade.status != .open || trade.serverStatus == "unresolved" {
                Text("زمان کندل نتیجه در دسترس نیست.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func loadAnalysis(trade: ConfirmedTrade) async {
        analysisLoadFinished = false
        defer { analysisLoadFinished = true }
        guard trade.status == .open else {
            frozenAnalysis = nil
            return
        }
        if let cached = await SignalAnalysisService.cachedFrozen(signalID: tradeID) {
            guard !Task.isCancelled else { return }
            frozenAnalysis = cached
            return
        }
        guard !Task.isCancelled else { return }
        if let fromJournal = await store.fetchFrozenAnalysis(signalID: tradeID) {
            guard !Task.isCancelled else { return }
            await SignalAnalysisService.storeFrozenInMemory(fromJournal, signalID: tradeID)
            guard !Task.isCancelled else { return }
            frozenAnalysis = fromJournal
            return
        }
        guard !Task.isCancelled else { return }
        let loaded = try? await SignalAnalysisService.loadFrozen(baseURL: baseURL, signalID: tradeID)
        guard !Task.isCancelled else { return }
        frozenAnalysis = loaded
    }

    /// Frozen analysis is used only when it describes this exact trade's market and timeframe.
    private func matchedAnalysis(for trade: ConfirmedTrade) -> SignalAnalysisResponse? {
        guard let frozenAnalysis, frozenAnalysis.signal.signalId == trade.signalId,
              frozenAnalysis.signal.symbol == trade.symbol,
              frozenAnalysis.signal.timeframe == trade.timeframe else { return nil }
        return frozenAnalysis
    }

    private func analysisCaption(_ trade: ConfirmedTrade) -> some View {
        Group {
            if let analysis = matchedAnalysis(for: trade) {
                if let confirmed = analysis.confirmedAtMs {
                    Text("تحلیل سرور در لحظهٔ تأیید (\(Date(timeIntervalSince1970: confirmed / 1000), format: .dateTime.month().day().hour().minute())) روی چارت رسم شده است.")
                } else {
                    Text("تحلیل ثبت‌شدهٔ سرور در لحظهٔ تأیید روی چارت رسم شده است.")
                }
            } else if analysisLoadFinished {
                Text("تحلیل لحظهٔ تأیید این سیگنال از سرور در دسترس نیست؛ فقط ورود، حد ضرر و تارگت نمایش داده می‌شود.")
            } else {
                Text("در حال دریافت تحلیل سرور…")
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private func chart(trade: ConfirmedTrade, interval: String, position: ForwardChartPosition, outcomeCandles: [Candle]) -> some View {
        let time: TimeInterval? = switch focus {
        case .live: nil
        case .entry: position.entryTime
        case .result: position.exitTime ?? position.entryTime
        }
        let verificationInterval = isIranStockTrade(trade) ? "1d" : "5m"
        let chartFeed = interval == "5m" ? verificationFeed : feed
        let hasExitInFeed = position.exitTime.map { position.candleIndex(at: $0, in: chartFeed.candles) != nil } ?? false
        let resultCandles = focus == .result && interval == verificationInterval && !hasExitInFeed ? outcomeCandles : []
        let candles = resultCandles.count >= 2 ? resultCandles : chartFeed.candles

        return VStack(alignment: .leading, spacing: 8) {
            if candles.count >= 2 {
                let liveSignal = focus == .live ? matchedLiveAnalysis(for: trade)?.signal : nil
                let signal = interval == supportedInterval(trade.timeframe)
                    ? liveSignal ?? matchedAnalysis(for: trade)?.signal : nil
                let geometry = signal?.geometry
                let entryWindow = geometry?.viewport
                let snapshotEndTime: Double? = switch focus {
                case .live: nil
                case .entry: entryWindow?.toTime
                case .result:
                    if let entryWindow, let exit = position.exitTime,
                       exit >= entryWindow.fromTime, exit < entryWindow.toTime + position.candleDuration {
                        entryWindow.toTime
                    } else {
                        nil
                    }
                }
                let chartPosition = position.withEntryFrame(focus == .entry || snapshotEndTime != nil)
                CandleChartCanvas(
                    candles: candles,
                    interval: interval,
                    symbol: trade.symbol,
                    position: showTradePosition ? chartPosition : nil,
                    focusTime: time,
                    analysis: geometry,
                    drawingContext: trade.signalId,
                    snapshotEndTime: snapshotEndTime,
                    wideServerViewport: showWideChart,
                    serverHeader: ServerTradeChartHeader(
                        ticker: signal?.ticker ?? trade.ticker,
                        timeframe: signal?.tfLabel ?? chartIntervalLabel(interval),
                        priceReference: trade.priceReference,
                        label: signal?.label ?? trade.label,
                        direction: trade.direction,
                        analysis: geometry
                    ),
                    latestCandles: resultCandles.count >= 2 ? chartFeed.candles : nil,
                    onInteractionChange: { isChartInteracting = $0 }
                )
                .id("\(interval)|\(focus)")
                .environment(\.layoutDirection, .leftToRight)
                .clipShape(.rect(cornerRadius: 12))
                if signal != nil, liveSignal == nil, interval == supportedInterval(trade.timeframe) {
                    analysisCaption(trade)
                }

                if let time, position.candleIndex(at: time, in: candles) == nil {
                    Text("کندل این زمان در تاریخچهٔ در دسترس نیست.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if chartFeed.errorMessage != nil {
                    Text("به‌روزرسانی کندل‌ها ناموفق بود.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if chartFeed.errorMessage != nil {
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

    private func isOutcomeVerified(_ trade: ConfirmedTrade, outcomeCandles: [Candle]) -> Bool {
        let duration: TimeInterval = isIranStockTrade(trade) ? 86400 : 300
        guard trade.status != .open, let time = trade.serverCandleAt?.timeIntervalSince1970,
              let candle = outcomeCandles.first(where: { abs($0.time - time) < 1 }),
              time + duration > trade.confirmedAt.timeIntervalSince1970 else { return false }
        let targetHit = trade.direction == "bullish" ? candle.high >= trade.takeProfit : candle.low <= trade.takeProfit
        let stopHit = trade.direction == "bullish" ? candle.low <= trade.stopLoss : candle.high >= trade.stopLoss
        guard targetHit != stopHit else { return false }
        return trade.status == .target ? targetHit : stopHit
    }

    private func outcomeDetails(_ trade: ConfirmedTrade, outcomeVerified: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("دلیل سیگنال").font(.headline)
            Text(trade.label)
            if let analysis = matchedAnalysis(for: trade) {
                if let reason = analysis.witness?.reasonFa, !reason.isEmpty {
                    Text(reason)
                }
                if let summary = analysis.signal.confluenceSummary?.marketSummaryFa, !summary.isEmpty {
                    Text(summary)
                }
                if let note = analysis.signal.confluenceSummary?.noteFa, !note.isEmpty {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            } else if trade.status == .open {
                Text("جزئیات کامل دلیل تولید سیگنال در این معامله ذخیره نشده است.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if trade.status != .open {
                let candleKind = isIranStockTrade(trade) ? "کندل روزانه" : "کندل پنج‌دقیقه‌ای"
                Text("نتیجه ثبت‌شده توسط سرور").font(.headline)
                if outcomeVerified {
                    Text(trade.status == .target ? "\(candleKind) به سطح سود رسیده است." : "\(candleKind) به سطح ضرر رسیده است.")
                    Text("زمان دقیق برخورد در اطلاعات سرور ثبت نشده است.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("برخورد با داده‌های موجود تأیید نشد؛ نتیجه را بررسی کنید.")
                        .foregroundStyle(.orange)
                }
            } else if trade.serverStatus == "unresolved" {
                Text(trade.unresolvedExplanation)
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
                Text("1 : \(trade.rrRatio, format: .number.precision(.fractionLength(0...2)))")
                    .monospacedDigit()
                    .environment(\.layoutDirection, .leftToRight)
            }
            if trade.entryPrice > 0 {
                LabeledContent("ریسک قیمت تا حد ضرر") {
                    Text(abs(trade.entryPrice - trade.stopLoss) / trade.entryPrice,
                         format: .percent.precision(.fractionLength(0...2)))
                        .monospacedDigit()
                }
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

    private func tradeResult(_ trade: ConfirmedTrade, outcomeCandles candles: [Candle]) -> some View {
        let dailyOnly = isIranStockTrade(trade)
        let resultInterval = dailyOnly ? "1d" : "5m"
        let activeResultFeed = dailyOnly ? feed : verificationFeed
        let result = trade.status == .target ? trade.rrRatio : -1
        return VStack(alignment: .leading, spacing: 8) {
            LabeledContent {
                Text("\(result, format: .number.precision(.fractionLength(0...2))) R")
                    .monospacedDigit()
                    .environment(\.layoutDirection, .leftToRight)
            } label: {
                if trade.status == .target {
                    Label("تارگت ثبت شد", systemImage: "checkmark.circle")
                } else {
                    Label("حد ضرر ثبت شد", systemImage: "exclamationmark.circle")
                }
            }
            .font(.headline)
            .foregroundStyle(trade.status == .target ? ChartPalette.up : ChartPalette.down)

            if let date = trade.serverCandleAt {
                Text(dailyOnly
                     ? "کندل روزانه برخورد: \(date, format: .dateTime.month().day())"
                     : "کندل پنج‌دقیقه‌ای برخورد: \(date, format: .dateTime.month().day().hour().minute())")
                    .font(.caption)
            }

            if candles.count >= 2 {
                let plot = TradeOutcomePlot(candles: candles, position: position(for: trade, interval: resultInterval, outcomeVerified: isOutcomeVerified(trade, outcomeCandles: candles)),
                                            priceReference: trade.priceReference)
                Button {
                    let renderer = ImageRenderer(content: VStack(spacing: 0) {
                        Text("\(trade.ticker) · \(trade.status == .target ? "TP" : "SL") · \(result, format: .number.precision(.fractionLength(0...2))) R")
                            .font(.headline)
                            .foregroundStyle(.black)
                            .padding(.top, 12)
                        plot
                        TradePositionLevelsView(levels: TradePositionLevels(trade: trade), reference: trade.priceReference)
                            .padding(12)
                    }
                    .frame(width: 540)
                    .background(.white)
                    .environment(\.colorScheme, .light)
                    .environment(\.layoutDirection, .rightToLeft))
                    renderer.scale = 2
                    fullscreenOutcome = renderer.uiImage
                } label: {
                    plot.clipShape(.rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("باز کردن تصویر نتیجهٔ معامله")
            } else if trade.serverCandleAt == nil {
                Text("زمان کندل نتیجه در ژورنال موجود نیست.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if activeResultFeed.candles.isEmpty, activeResultFeed.errorMessage == nil {
                ProgressView("در حال دریافت کندل نتیجه…").font(.caption)
            } else {
                Text("تصویر نتیجه فعلاً در دسترس نیست. کندل‌های این زمان دریافت نشدند.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
    }

    private func outcomeCandles(for trade: ConfirmedTrade) -> [Candle] {
        guard trade.status != .open, let time = trade.serverCandleAt?.timeIntervalSince1970 else { return [] }
        let candles = isIranStockTrade(trade) ? feed.candles : verificationFeed.candles
        if let index = candles.firstIndex(where: { abs($0.time - time) < 1 }) {
            return Array(candles[max(0, index - 24)..<min(candles.count, index + 5)])
        }
        return []
    }

    private func supportedInterval(_ timeframe: String) -> String {
        let interval = timeframe.lowercased()
        return ["5m", "15m", "30m", "4h", "1d"].contains(interval) ? interval : "5m"
    }

    private func position(for trade: ConfirmedTrade, interval: String, outcomeVerified: Bool) -> ForwardChartPosition {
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
            exitPrice: outcomeVerified ? exitPrice : nil,
            candleDuration: duration,
            reportedExitPrice: exitPrice,
            keepsEntryFrame: focus == .entry
        )
    }

    private func matchedLiveAnalysis(for trade: ConfirmedTrade) -> SignalAnalysisResponse? {
        guard let liveAnalysis,
              liveAnalysis.signal.signalId == trade.signalId,
              liveAnalysis.signal.symbol == trade.symbol,
              liveAnalysis.signal.timeframe == trade.timeframe,
              (liveAnalysis.signal.geometry?.viewport?.zoom == "out") == showWideChart else { return nil }
        if let zone = matchedAnalysis(for: trade)?.signal.stableZoneId,
           liveAnalysis.signal.stableZoneId != zone { return nil }
        return liveAnalysis
    }

    private func loadLiveAnalysis(_ trade: ConfirmedTrade, interval: String) async {
        guard focus == .live, interval == supportedInterval(trade.timeframe) else { return }
        let analysis = try? await SignalAnalysisService.loadLive(
            baseURL: baseURL, signalID: trade.signalId, symbol: trade.symbol, timeframe: trade.timeframe, wide: showWideChart
        )
        guard !Task.isCancelled else { return }
        liveAnalysis = analysis
    }

    private func loadCandles(_ trade: ConfirmedTrade, interval: String, refreshVerification: Bool = true, includeLiveAnalysis: Bool = true) async {
        async let analysisLoad: Void = includeLiveAnalysis ? loadLiveAnalysis(trade, interval: interval) : ()
        if isIranStockTrade(trade) {
            await feed.load(baseURL: baseURL, symbol: trade.symbol, interval: "1d", includeHistory: true)
        } else if interval == "5m" {
            await verificationFeed.load(baseURL: baseURL, symbol: trade.symbol, interval: interval, includeHistory: true)
        } else {
            async let chartLoad: Void = feed.load(baseURL: baseURL, symbol: trade.symbol, interval: interval, includeHistory: true)
            if refreshVerification {
                await verificationFeed.load(baseURL: baseURL, symbol: trade.symbol, interval: "5m", includeHistory: true)
            }
            await chartLoad
        }
        await analysisLoad
    }
}
