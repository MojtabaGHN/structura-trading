import SwiftUI
import UIKit

// MARK: - Interactive Candlestick Chart
//
// Rendering: a single SwiftUI `Canvas` draws grid, axes, candles and the
// crosshair in batched `Path` calls with zero per-frame formatter/array
// allocations, so 60/120fps pan/zoom/crosshair stays silky smooth.

@Observable
@MainActor
private final class MarketCrosshairState {
    var isActive = false
    var index: Int? = nil
    var y: CGFloat? = nil

    func reset() {
        isActive = false
        index = nil
        y = nil
    }
}

private final class MarketTimeLabelCache {
    let storage = NSCache<NSNumber, NSString>()
    init() { storage.countLimit = 1024 }
}

struct MarketCandleChartView: View {
    let candles: [MarketCandle]
    let symbol: MarketSymbol
    var isLoading: Bool = false
    /// Changes when the symbol or timeframe changes; resets the visible window.
    var resetKey: String = ""
    /// Optional preferred number of bars shown initially (nil = auto-fit full loaded window up to 400 bars).
    var initialVisibleBars: Int? = nil
    /// Places the price Y-axis on the leading (left) edge (matches TradingView overview chart).
    var priceAxisOnLeading: Bool = false
    var onExpand: (() -> Void)? = nil
    var onPull: ((CGFloat, Bool) -> Void)? = nil
    var onInteractionChange: ((Bool) -> Void)? = nil

    // Visible window: number of bars shown and how many bars back from the latest.
    // Negative rightOffset = empty future space between latest candle and right price axis.
    @State private var visibleCount: Double = 120
    @State private var rightOffset: Double = 0
    @State private var priceScale: Double = 1.0
    @State private var priceOffset: Double = 0.0
    @State private var dragStartCount: Double? = nil
    @State private var dragStartOffset: Double? = nil
    @State private var dragStartPriceOffset: Double? = nil
    @State private var dragMode: DragMode = .none
    @State private var axisStartScale: Double? = nil
    @State private var timeAxisStartCount: Double? = nil
    @State private var timeAxisStartOffset: Double? = nil
    @State private var pinchStartCount: Double? = nil
    @State private var pinchStartOffset: Double? = nil
    @State private var pinchStartAnchorU: Double? = nil
    @State private var isPinching = false
    @State private var crosshair = MarketCrosshairState()
    @State private var timeLabelCache = MarketTimeLabelCache()
    @State private var hasInitializedWindow = false
    @State private var trackedLastCandleTime: Double? = nil
    // Box/range zoom: drag a rectangle over the chart to zoom into that exact
    // time + price window (e.g. a 63k → 40k drawdown).
    @State private var rangeZoomMode = false
    @State private var selectionStart: CGPoint? = nil
    @State private var selectionCurrent: CGPoint? = nil
    @State private var zoomAnimationTask: Task<Void, Never>? = nil
    @AppStorage("market_chart_log_scale_v1") private var isLogScale = false

    private enum DragMode {
        case none
        case ignored
        case panChart
        case priceAxis
        case timeAxis
    }

    private let axisWidth: CGFloat = 68
    private let timeAxisHeight: CGFloat = 44
    private let rightCandleMargin: CGFloat = 48

    // Cached language-neutral DateFormatters so Canvas never allocates formatters per frame.
    private static let timeFormatHM: DateFormatter = makeFormatter("HH:mm")
    private static let timeFormatMD: DateFormatter = makeFormatter("MM/dd")
    private static let timeFormatYM: DateFormatter = makeFormatter("yyyy/MM")
    private static let timeFormatY: DateFormatter = makeFormatter("yyyy")

    private static func makeFormatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = format
        return f
    }

    var body: some View {
        ZStack {
            if isLoading {
                MarketChartSkeleton(priceAxisOnLeading: priceAxisOnLeading)
                    .transition(.opacity)
            } else if candles.isEmpty {
                Color.clear
            } else {
                chartCanvas
                    .padding(.top, 42)
                    .transition(.opacity)
            }

            if let onExpand {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button(action: onExpand) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(MarketTheme.text)
                                .frame(width: 34, height: 34)
                                .background(MarketTheme.chip, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        // Keep clear of the right price axis when it sits on the trailing side.
                        .padding(.trailing, priceAxisOnLeading ? 8 : (axisWidth + 8))
                        .padding(.bottom, timeAxisHeight + 8)
                        .accessibilityLabel("نمایش تمام‌صفحه چارت")
                    }
                }
            }

            // Minimal chart controls: box zoom toggle, jump-to-latest & reset (hidden during crosshair inspection so OHLC badge never overlaps).
            if !isLoading && !candles.isEmpty {
                MarketChartControlsOverlay(
                    crosshair: crosshair,
                    rangeZoomMode: $rangeZoomMode,
                    isLogScale: isLogScale,
                    isViewportModified: isViewportModified,
                    rightOffset: rightOffset,
                    priceAxisOnLeading: priceAxisOnLeading,
                    axisWidth: axisWidth,
                    onToggleLogScale: {
                        priceOffset = 0.0
                        isLogScale.toggle()
                    },
                    onToggleRangeZoom: {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            rangeZoomMode.toggle()
                            selectionStart = nil
                            selectionCurrent = nil
                        }
                    },
                    onReset: {
                        withAnimation(.easeOut(duration: 0.18)) {
                            resetWindow()
                        }
                    },
                    onJumpToLatest: {
                        animateViewport(
                            count: visibleCount,
                            offset: 0,
                            scale: priceScale,
                            priceOffset: priceOffset
                        )
                    }
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .onAppear {
            if !hasInitializedWindow {
                visibleCount = defaultVisibleCount(for: candles.count)
                rightOffset = 0
                trackedLastCandleTime = candles.last?.time
                hasInitializedWindow = true
            }
        }
        .onDisappear {
            zoomAnimationTask?.cancel()
            zoomAnimationTask = nil
            rangeZoomMode = false
            endAllInteractions()
        }
        .onChange(of: candles.count) { oldCount, newCount in
            if newCount == 0 {
                visibleCount = 120
                rightOffset = 0
                trackedLastCandleTime = nil
            } else if oldCount == 0 {
                // First load for the selected timeframe: fit the range cleanly.
                visibleCount = defaultVisibleCount(for: newCount)
                rightOffset = 0
                trackedLastCandleTime = candles.last?.time
            } else if abs(rightOffset) <= 0.5 {
                // Preserve user zoom while following the latest bar cleanly.
                visibleCount = max(5, min(visibleCount, Double(newCount)))
                trackedLastCandleTime = candles.last?.time
            } else {
                // Preserve the exact historical candles in view when new live bars append on the right,
                // without jumping if deeper historical candles are prepended on the left.
                let appended: Int
                if let prevTime = trackedLastCandleTime {
                    appended = candles.reversed().prefix(while: { $0.time > prevTime }).count
                } else {
                    appended = max(0, newCount - oldCount)
                }
                visibleCount = max(5, min(visibleCount, Double(newCount)))
                let minOffset = minRightOffset(forVisible: visibleCount, total: newCount)
                let maxOffset = maxRightOffset(forVisible: visibleCount, total: newCount)
                rightOffset = max(minOffset, min(rightOffset + Double(appended), maxOffset))
                trackedLastCandleTime = candles.last?.time
            }
        }
        .onChange(of: symbol.id) { _, _ in
            resetWindow()
        }
        .onChange(of: resetKey) { _, _ in
            resetWindow()
        }
    }

    private func defaultVisibleCount(for count: Int) -> Double {
        guard count > 0 else { return 120 }
        let target = initialVisibleBars ?? min(count, 400)
        return Double(max(min(target, count), min(count, 20)))
    }

    private func resetWindow() {
        zoomAnimationTask?.cancel()
        zoomAnimationTask = nil
        rangeZoomMode = false
        selectionStart = nil
        selectionCurrent = nil
        visibleCount = defaultVisibleCount(for: candles.count)
        rightOffset = 0
        priceScale = 1.0
        priceOffset = 0.0
        trackedLastCandleTime = candles.last?.time
        endAllInteractions()
    }

    private func endAllInteractions() {
        dragStartCount = nil
        dragStartOffset = nil
        dragStartPriceOffset = nil
        dragMode = .none
        axisStartScale = nil
        timeAxisStartCount = nil
        timeAxisStartOffset = nil
        pinchStartCount = nil
        pinchStartOffset = nil
        pinchStartAnchorU = nil
        isPinching = false
        crosshair.reset()
        selectionStart = nil
        selectionCurrent = nil
        onInteractionChange?(false)
    }

    private func maxRightOffset(forVisible visible: Double, total: Int? = nil) -> Double {
        let countTotal = total ?? candles.count
        guard countTotal > 0 else { return 0 }
        let count = Int(max(5, min(visible, Double(countTotal))))
        return Double(max(0, countTotal - count))
    }

    private func minRightOffset(forVisible visible: Double, total: Int? = nil) -> Double {
        let countTotal = total ?? candles.count
        let count = Double(max(5, min(visible, Double(max(countTotal, 5)))))
        return -min(count * 0.35, 40)
    }

    private func clampedViewportWindow() -> (total: Int, count: Int, startIdx: Int, endIdx: Int, fracShift: Double) {
        let total = candles.count
        guard total > 0 else { return (0, 0, 0, 0, 0) }
        let count = Int(max(5, min(visibleCount, Double(total))))
        let minOffset = minRightOffset(forVisible: Double(count), total: total)
        let maxOffset = maxRightOffset(forVisible: Double(count), total: total)
        let clampedOffset = min(max(rightOffset, minOffset), maxOffset)
        let wholeRightOffset = clampedOffset >= 0 ? Int(floor(clampedOffset)) : 0
        let fracShift = clampedOffset >= 0 ? (clampedOffset - Double(wholeRightOffset)) : clampedOffset
        let endIdx = max(1, min(total, total - wholeRightOffset))
        let startIdx = max(0, endIdx - count)
        return (total, count, startIdx, endIdx, fracShift)
    }

    private func applyAnchoredZoom(
        startCount: Double,
        startOffset: Double,
        newCount: Double,
        focalFractionU u: Double
    ) {
        let total = Double(max(candles.count, 5))
        let clampedCount = max(8, min(total, newCount))
        visibleCount = clampedCount
        let minOffset = minRightOffset(forVisible: clampedCount)
        let maxOffset = maxRightOffset(forVisible: clampedCount)
        if abs(startOffset) > 0.5 {
            let clampedU = min(max(u, 0), 1)
            let rawOffset = startOffset + (1.0 - clampedU) * (startCount - clampedCount)
            rightOffset = max(minOffset, min(rawOffset, maxOffset))
        } else {
            rightOffset = max(minOffset, min(rightOffset, maxOffset))
        }
    }

    // MARK: Canvas

    private var isViewportModified: Bool {
        abs(priceScale - 1) > 0.01 || abs(priceOffset) > 1e-12 || abs(rightOffset) > 0.5 ||
            abs(visibleCount - defaultVisibleCount(for: candles.count)) > 0.5
    }

    private var chartCanvas: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let plotX: CGFloat = priceAxisOnLeading ? axisWidth : 0
            let plotRect = CGRect(x: plotX, y: 0, width: max(size.width - axisWidth, 10), height: max(size.height - timeAxisHeight, 10))
            let inset: CGFloat = priceAxisOnLeading ? 14 : 0
            let effectiveRightMargin: CGFloat = onExpand != nil ? 66 : rightCandleMargin
            let candlePlotRect = CGRect(x: plotRect.minX + inset, y: plotRect.minY, width: max(plotRect.width - effectiveRightMargin - inset, 10), height: plotRect.height)

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    draw(context: context, size: size, plotRect: plotRect, candlePlotRect: candlePlotRect)
                }
                MarketCrosshairOverlay(
                    crosshair: crosshair,
                    candles: candles,
                    symbol: symbol,
                    visibleCount: visibleCount,
                    rightOffset: rightOffset,
                    priceScale: priceScale,
                    priceOffset: priceOffset,
                    isLogScale: isLogScale,
                    axisWidth: axisWidth,
                    priceAxisOnLeading: priceAxisOnLeading,
                    size: size,
                    plotRect: plotRect,
                    candlePlotRect: candlePlotRect
                )
                .allowsHitTesting(false)
                if let start = selectionStart, let current = selectionCurrent {
                    let rect = clampedSelectionRect(start, current, in: candlePlotRect)
                    Rectangle()
                        .fill(MarketTheme.accent.opacity(0.16))
                        .overlay(Rectangle().stroke(MarketTheme.accent.opacity(0.85), lineWidth: 1))
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .allowsHitTesting(false)
                }
                MarketChartPanOverlay(
                    plotRect: plotRect,
                    candlePlotRect: candlePlotRect,
                    priceAxisOnLeading: priceAxisOnLeading,
                    rangeZoomMode: rangeZoomMode,
                    isPriceScaleModified: abs(priceScale - 1.0) > 0.02,
                    onPull: isViewportModified ? nil : onPull,
                    isCrosshairActive: crosshair.isActive,
                    isPinching: isPinching,
                    onBeganOrChanged: { start, location, translation in
                        handlePanChanged(
                            start: start,
                            location: location,
                            translation: translation,
                            plotRect: plotRect,
                            candlePlotRect: candlePlotRect
                        )
                    },
                    onEnded: { start, location in
                        handlePanEnded(
                            start: start,
                            location: location,
                            plotRect: plotRect,
                            candlePlotRect: candlePlotRect
                        )
                    },
                    onCancelled: {
                        handlePanCancelled()
                    }
                )
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                withAnimation(.easeOut(duration: 0.18)) {
                    resetWindow()
                }
            }
            .simultaneousGesture(pinchGesture(proxySize: size, candlePlotRect: candlePlotRect))
            .simultaneousGesture(crosshairGesture(plotRect: candlePlotRect))
        }
    }

    /// Long-press then drag inspects bars with the crosshair.
    private func crosshairGesture(plotRect: CGRect) -> some Gesture {
        LongPressGesture(minimumDuration: 0.22)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .onChanged { value in
                switch value {
                case .second(true, let drag?):
                    guard !rangeZoomMode else { return }
                    if !crosshair.isActive {
                        crosshair.isActive = true
                        onInteractionChange?(true)
                    }
                    let total = candles.count
                    guard total > 0, plotRect.width > 0 else { return }
                    let win = clampedViewportWindow()
                    let slot = plotRect.width / CGFloat(max(win.count, 1))
                    let shiftX = CGFloat(win.fracShift) * slot
                    let local = Int(((drag.location.x - plotRect.minX - shiftX) / max(slot, 1)).rounded(.down))
                    let nextIndex = min(max(win.startIdx + local, 0), total - 1)
                    let nextY = min(max(drag.location.y, plotRect.minY), plotRect.maxY)
                    if crosshair.index != nextIndex { crosshair.index = nextIndex }
                    if crosshair.y != nextY { crosshair.y = nextY }
                default:
                    break
                }
            }
            .onEnded { _ in
                crosshair.reset()
                if !isPinching && (dragMode == .none || dragMode == .ignored) {
                    onInteractionChange?(false)
                }
            }
    }

    private func draw(context: GraphicsContext, size: CGSize, plotRect: CGRect, candlePlotRect: CGRect) {
        let win = clampedViewportWindow()
        let total = win.total
        guard total > 0 else { return }
        let count = win.count
        let startIdx = win.startIdx
        let endIdx = win.endIdx
        let shown = endIdx - startIdx
        guard shown > 0 else { return }

        let slot = candlePlotRect.width / CGFloat(max(count, 1))
        let shiftX = CGFloat(win.fracShift) * slot
        let bodyWidth = max(min(slot * 0.68, 11), 1.0)
        let halfBody = bodyWidth / 2
        let trailingMarginWidth = max(0, plotRect.maxX - candlePlotRect.maxX)
        let extraRightSlots = win.fracShift >= 0 ? Int(ceil(trailingMarginWidth / max(slot, 1))) + 1 : 0
        let drawEndIdx = min(total, endIdx + extraRightSlots)

        var screenStartIdx = drawEndIdx
        var screenEndIdx = startIdx
        for idx in startIdx..<drawEndIdx {
            let cx = candlePlotRect.minX + (CGFloat(idx - startIdx) + 0.5) * slot + shiftX
            if cx + halfBody >= plotRect.minX - 2 && cx - halfBody <= plotRect.maxX + 2 {
                if idx < screenStartIdx { screenStartIdx = idx }
                screenEndIdx = idx + 1
            }
        }
        if screenStartIdx >= screenEndIdx {
            screenStartIdx = startIdx
            screenEndIdx = endIdx
        }
        let scaleStartIdx = screenStartIdx
        let scaleEndIdx = screenEndIdx
        let scaleCount = scaleEndIdx - scaleStartIdx

        // Single-pass min/max calculation (zero heap allocations).
        var hMin = candles[scaleStartIdx].low
        var hMax = candles[scaleStartIdx].high
        for i in (scaleStartIdx + 1)..<scaleEndIdx {
            let c = candles[i]
            if c.low < hMin { hMin = c.low }
            if c.high > hMax { hMax = c.high }
        }
        if symbol.isDominanceIndex && scaleCount >= 8 && hMin > 0 && (hMax - hMin) / max(hMin, 1e-6) > 0.12 {
            var closes: [Double] = []
            closes.reserveCapacity(scaleCount)
            for i in scaleStartIdx..<scaleEndIdx where candles[i].close.isFinite && candles[i].close > 0 {
                closes.append(candles[i].close)
            }
            if closes.count >= 8 {
                closes.sort()
                let median = closes[closes.count / 2]
                var cleanMin = Double.infinity
                var cleanMax = -Double.infinity
                var outlierCount = 0
                for i in scaleStartIdx..<scaleEndIdx {
                    let c = candles[i]
                    if abs(c.close - median) / median > 0.12 || abs(c.high - median) / median > 0.18 || abs(c.low - median) / median > 0.18 {
                        outlierCount += 1
                    } else {
                        if c.low < cleanMin { cleanMin = c.low }
                        if c.high > cleanMax { cleanMax = c.high }
                    }
                }
                if outlierCount > 0 && outlierCount <= max(2, scaleCount / 10) && cleanMax > cleanMin {
                    hMin = cleanMin
                    hMax = cleanMax
                }
            }
        }
        let axis = PriceAxisScale.make(
            minLow: hMin,
            maxHigh: hMax,
            priceScale: priceScale,
            priceOffset: priceOffset,
            requestLog: isLogScale
        )

        @inline(__always)
        func y(_ price: Double) -> CGFloat {
            axis.y(for: price, in: plotRect)
        }

        // Background
        context.fill(Path(plotRect), with: .color(MarketTheme.canvas))

        // Batched horizontal gridlines + price axis labels
        let gridRows = 5
        var gridPath = Path()
        for row in 0...gridRows {
            let frac = Double(row) / Double(gridRows)
            let value = axis.price(atFraction: frac)
            let gy = y(value)
            gridPath.move(to: CGPoint(x: plotRect.minX, y: gy))
            gridPath.addLine(to: CGPoint(x: plotRect.maxX, y: gy))

            let label = Text(MarketFormat.axisPrice(value, symbol: symbol))
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundColor(MarketTheme.secondaryText)
            // Keep the top/bottom axis labels fully inside the canvas instead of
            // centering them on the edge gridline where they get clipped in half.
            let labelY = min(max(gy, 7), plotRect.maxY - 7)
            if priceAxisOnLeading {
                context.draw(label, at: CGPoint(x: plotRect.minX - 6, y: labelY), anchor: .trailing)
            } else {
                context.draw(label, at: CGPoint(x: plotRect.maxX + 6, y: labelY), anchor: .leading)
            }
        }
        context.stroke(gridPath, with: .color(MarketTheme.gridLine), lineWidth: 1)

        // Subtle axis divider lines so users can feel interactive Y/X axis strips.
        let dividerX = priceAxisOnLeading ? plotRect.minX : plotRect.maxX
        var axisDivider = Path()
        axisDivider.move(to: CGPoint(x: dividerX, y: plotRect.minY))
        axisDivider.addLine(to: CGPoint(x: dividerX, y: plotRect.maxY))
        axisDivider.move(to: CGPoint(x: plotRect.minX, y: plotRect.maxY))
        axisDivider.addLine(to: CGPoint(x: plotRect.maxX, y: plotRect.maxY))
        context.stroke(axisDivider, with: .color(MarketTheme.hairline.opacity(0.65)), lineWidth: 0.75)

        // Clipped plot context for candles (keeps right margin clear of price axis).
        var candleContext = context
        candleContext.clip(to: Path(plotRect))

        let wickWidth = max(min(bodyWidth * 0.18, 1.4), 0.75)
        let cornerRadius = min(bodyWidth / 4, 1.2)
        let useRounded = bodyWidth > 4

        var bullWicks = Path()
        var bearWicks = Path()
        var bullBodies = Path()
        var bearBodies = Path()

        for idx in screenStartIdx..<screenEndIdx {
            let candle = candles[idx]
            let centerX = candlePlotRect.minX + (CGFloat(idx - startIdx) + 0.5) * slot + shiftX
            let highY = y(candle.high)
            let lowY = y(candle.low)
            let openY = y(candle.open)
            let closeY = y(candle.close)
            let top = min(openY, closeY)
            let height = max(abs(closeY - openY), 1)
            let rect = CGRect(x: centerX - halfBody, y: top, width: bodyWidth, height: height)

            if candle.isBullish {
                bullWicks.move(to: CGPoint(x: centerX, y: highY))
                bullWicks.addLine(to: CGPoint(x: centerX, y: lowY))
                if useRounded {
                    bullBodies.addRoundedRect(in: rect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
                } else {
                    bullBodies.addRect(rect)
                }
            } else {
                bearWicks.move(to: CGPoint(x: centerX, y: highY))
                bearWicks.addLine(to: CGPoint(x: centerX, y: lowY))
                if useRounded {
                    bearBodies.addRoundedRect(in: rect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
                } else {
                    bearBodies.addRect(rect)
                }
            }
        }

        candleContext.stroke(bullWicks, with: .color(MarketTheme.bullish), lineWidth: wickWidth)
        candleContext.stroke(bearWicks, with: .color(MarketTheme.bearish), lineWidth: wickWidth)
        candleContext.fill(bullBodies, with: .color(MarketTheme.bullish))
        candleContext.fill(bearBodies, with: .color(MarketTheme.bearish))

        // Time axis labels (cached formatted strings + clamped edge anchors so labels never clip).
        let labelCount = min(4, max(scaleCount / 12, 2))
        let bucket = timeAxisFormatBucket(firstTime: candles[scaleStartIdx].time, lastTime: candles[scaleEndIdx - 1].time)
        let formatter = timeAxisFormatter(forBucket: bucket)
        for i in 0..<labelCount {
            let localIdx = scaleCount == 1 ? 0 : Int(round(Double(scaleCount - 1) * Double(i) / Double(labelCount - 1)))
            let absIdx = scaleStartIdx + min(localIdx, scaleCount - 1)
            let candle = candles[absIdx]
            let rawX = candlePlotRect.minX + (CGFloat(absIdx - startIdx) + 0.5) * slot + shiftX
            if rawX < plotRect.minX - 10 || rawX > plotRect.maxX + 10 { continue }
            let anchor: UnitPoint = (i == 0 && rawX - plotRect.minX < 28) ? .leading : ((i == labelCount - 1 && plotRect.maxX - rawX < 28) ? .trailing : .center)
            let clampedX = min(max(rawX, plotRect.minX + 2), plotRect.maxX - 2)
            let cacheKey = NSNumber(value: (bucket << 56) ^ Int64(candle.time))
            let labelString: String
            if let cached = timeLabelCache.storage.object(forKey: cacheKey) {
                labelString = cached as String
            } else {
                let formatted = formatter.string(from: Date(timeIntervalSince1970: candle.time))
                timeLabelCache.storage.setObject(formatted as NSString, forKey: cacheKey)
                labelString = formatted
            }
            let text = Text(labelString)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundColor(MarketTheme.secondaryText)
            context.draw(text, at: CGPoint(x: clampedX, y: plotRect.maxY + timeAxisHeight / 2), anchor: anchor)
        }
    }

    private func timeAxisFormatBucket(firstTime: Double, lastTime: Double) -> Int64 {
        let span = lastTime - firstTime
        if span <= 2 * 86400 { return 0 }
        if span <= 120 * 86400 { return 1 }
        if span <= 2 * 366 * 86400 { return 2 }
        return 3
    }

    private func timeAxisFormatter(forBucket bucket: Int64) -> DateFormatter {
        switch bucket {
        case 0: return Self.timeFormatHM
        case 1: return Self.timeFormatMD
        case 2: return Self.timeFormatYM
        default: return Self.timeFormatY
        }
    }

    // MARK: Visible bounds

    private func visibleBounds() -> (start: Int, end: Int) {
        let win = clampedViewportWindow()
        return (win.startIdx, win.endIdx)
    }

    // MARK: Gestures

    private func handlePanChanged(
        start: CGPoint,
        location: CGPoint,
        translation: CGSize,
        plotRect: CGRect,
        candlePlotRect: CGRect
    ) {
        guard !crosshair.isActive, !isPinching else { return }
        // Box zoom selection takes priority over pan/axis drags.
        if rangeZoomMode {
            zoomAnimationTask?.cancel()
            zoomAnimationTask = nil
            if selectionStart == nil {
                selectionStart = clampPoint(start, in: candlePlotRect)
                onInteractionChange?(true)
            }
            selectionCurrent = clampPoint(location, in: candlePlotRect)
            return
        }
        zoomAnimationTask?.cancel()
        zoomAnimationTask = nil
        if dragMode == .none {
            let hitPriceAxis = priceAxisOnLeading ? (start.x < plotRect.minX) : (start.x > plotRect.maxX)
            if hitPriceAxis && abs(translation.height) >= abs(translation.width) {
                dragMode = .priceAxis
                axisStartScale = priceScale
                onInteractionChange?(true)
            } else if start.y > plotRect.maxY && abs(translation.width) >= abs(translation.height) {
                dragMode = .timeAxis
                timeAxisStartCount = visibleCount
                timeAxisStartOffset = rightOffset
                onInteractionChange?(true)
            } else {
                // `MarketChartPanOverlay.gestureRecognizerShouldBegin` already yielded vertical drags
                // to the parent ScrollView / sheet pull-to-dismiss when `priceScale` is at default ~1.0.
                dragMode = .panChart
                dragStartCount = visibleCount
                dragStartOffset = rightOffset
                dragStartPriceOffset = priceOffset
                onInteractionChange?(true)
            }
        }

        switch dragMode {
        case .priceAxis:
            let startScale = axisStartScale ?? priceScale
            let factor = exp(Double(translation.height) / 140.0)
            priceScale = max(0.25, min(4.0, startScale * factor))
        case .timeAxis:
            let startCount = timeAxisStartCount ?? visibleCount
            let startOffset = timeAxisStartOffset ?? rightOffset
            let total = Double(max(candles.count, 5))
            let factor = exp(Double(translation.width) / 140.0)
            let newCount = max(8, min(total, startCount * factor))
            applyAnchoredZoom(
                startCount: startCount,
                startOffset: startOffset,
                newCount: newCount,
                focalFractionU: 0.5
            )
        case .panChart:
            let visible = max(dragStartCount ?? visibleCount, 1)
            let slot = candlePlotRect.width / CGFloat(visible)
            let barDelta = Double(translation.width / max(slot, 1))
            let minOffset = minRightOffset(forVisible: visible)
            let maxOffset = maxRightOffset(forVisible: visible)
            rightOffset = max(minOffset, min((dragStartOffset ?? rightOffset) + barDelta, maxOffset))

            if abs(priceScale - 1.0) > 0.02 {
                let (s, e) = visibleBounds()
                if e > s {
                    var lo = candles[s].low
                    var hi = candles[s].high
                    for i in (s + 1)..<e {
                        lo = min(lo, candles[i].low)
                        hi = max(hi, candles[i].high)
                    }
                    let axis = PriceAxisScale.make(
                        minLow: lo,
                        maxHigh: hi,
                        priceScale: priceScale,
                        priceOffset: 0,
                        requestLog: isLogScale
                    )
                    let dy = Double(translation.height / max(plotRect.height, 1))
                    priceOffset = (dragStartPriceOffset ?? priceOffset) + dy * axis.span
                }
            }
        case .none, .ignored:
            break
        }
    }

    private func handlePanEnded(
        start: CGPoint,
        location: CGPoint,
        plotRect: CGRect,
        candlePlotRect: CGRect
    ) {
        if rangeZoomMode {
            let selStart = selectionStart ?? clampPoint(start, in: candlePlotRect)
            let selEnd = selectionCurrent ?? clampPoint(location, in: candlePlotRect)
            selectionStart = nil
            selectionCurrent = nil
            rangeZoomMode = false
            applyRangeZoom(from: selStart, to: selEnd, plotRect: plotRect, candlePlotRect: candlePlotRect)
            onInteractionChange?(false)
            return
        }
        handlePanCancelled()
    }

    private func handlePanCancelled() {
        selectionStart = nil
        selectionCurrent = nil
        dragStartCount = nil
        dragStartOffset = nil
        dragStartPriceOffset = nil
        axisStartScale = nil
        timeAxisStartCount = nil
        timeAxisStartOffset = nil
        dragMode = .none
        if !isPinching && !crosshair.isActive {
            onInteractionChange?(false)
        }
    }

    // MARK: Range (Box) Zoom

    private func clampPoint(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, rect.minX), rect.maxX),
            y: min(max(point.y, rect.minY), rect.maxY)
        )
    }

    private func clampedSelectionRect(_ a: CGPoint, _ b: CGPoint, in rect: CGRect) -> CGRect {
        let pa = clampPoint(a, in: rect)
        let pb = clampPoint(b, in: rect)
        return CGRect(
            x: min(pa.x, pb.x),
            y: min(pa.y, pb.y),
            width: abs(pb.x - pa.x),
            height: abs(pb.y - pa.y)
        )
    }

    /// Convert a drag rectangle into a new visible candle window + price range
    /// and glide there smoothly instead of jumping.
    private func applyRangeZoom(from start: CGPoint, to end: CGPoint, plotRect: CGRect, candlePlotRect: CGRect) {
        let win = clampedViewportWindow()
        let total = win.total
        guard total >= 2, plotRect.width > 0, plotRect.height > 0 else { return }

        let count = win.count
        let startIdx = win.startIdx
        let endIdx = win.endIdx
        guard endIdx - startIdx > 0 else { return }

        let slot = candlePlotRect.width / CGFloat(max(count, 1))
        let shiftX = CGFloat(win.fracShift) * slot
        let minX = min(start.x, end.x)
        let maxX = max(start.x, end.x)
        let minY = min(start.y, end.y)
        let maxY = max(start.y, end.y)

        guard maxX - minX >= 8, maxY - minY >= 8 else { return }

        func barIndex(atX x: CGFloat) -> Int {
            let raw = (x - candlePlotRect.minX - shiftX) / max(slot, 1)
            let local = Int(raw.rounded(.down))
            return max(startIdx, min(total - 1, startIdx + local))
        }
        let idxA = barIndex(atX: minX)
        let idxB = barIndex(atX: maxX)
        guard idxB > idxA else { return }

        let targetCount = Double(max(8, min(total, idxB - idxA + 1)))
        let targetOffset = min(maxRightOffset(forVisible: targetCount, total: total), Double(total - (idxB + 1)))

        // Invert the active price mapping (including user vertical scale/offset and log10 mode).
        var hMin = candles[startIdx].low
        var hMax = candles[startIdx].high
        for i in (startIdx + 1)..<endIdx {
            hMin = min(hMin, candles[i].low)
            hMax = max(hMax, candles[i].high)
        }
        let currentAxis = PriceAxisScale.make(
            minLow: hMin,
            maxHigh: hMax,
            priceScale: priceScale,
            priceOffset: priceOffset,
            requestLog: isLogScale
        )
        let highPrice = currentAxis.price(atY: minY, in: plotRect)
        let lowPrice = currentAxis.price(atY: maxY, in: plotRect)

        // Recompute the base range of the newly selected candles so we can set
        // priceScale/priceOffset that frame the chosen vertical range exactly.
        var nMin = candles[idxA].low
        var nMax = candles[idxA].high
        for i in (idxA + 1)...idxB {
            nMin = min(nMin, candles[i].low)
            nMax = max(nMax, candles[i].high)
        }
        let nextBaseAxis = PriceAxisScale.make(
            minLow: nMin,
            maxHigh: nMax,
            priceScale: 1.0,
            priceOffset: 0.0,
            requestLog: currentAxis.isLog
        )
        let nBaseMid = (nextBaseAxis.minBound + nextBaseAxis.maxBound) / 2
        let nBaseHalf = max(nextBaseAxis.span / 2, currentAxis.isLog ? 1e-6 : .ulpOfOne)

        var targetScale = priceScale
        var targetPriceOffset = priceOffset
        if highPrice.isFinite, lowPrice.isFinite, highPrice > lowPrice {
            let selHigh = currentAxis.isLog ? log10(max(highPrice, 1e-12)) : highPrice
            let selLow = currentAxis.isLog ? log10(max(lowPrice, 1e-12)) : lowPrice
            let selHalf = (selHigh - selLow) / 2
            targetScale = max(0.25, min(4.0, selHalf / nBaseHalf))
            targetPriceOffset = (selHigh + selLow) / 2 - nBaseMid
        }

        animateViewport(
            count: targetCount,
            offset: targetOffset,
            scale: targetScale,
            priceOffset: targetPriceOffset
        )
    }

    /// 60fps eased interpolation written directly into the render state so the
    /// Canvas redraws every frame (smooth regardless of SwiftUI implicit animation).
    private func animateViewport(count: Double, offset: Double, scale: Double, priceOffset: Double) {
        zoomAnimationTask?.cancel()
        let startCount = visibleCount
        let startOffset = rightOffset
        let startScale = priceScale
        let startPO = self.priceOffset
        let steps = 14
        zoomAnimationTask = Task { @MainActor in
            for step in 1...steps {
                if Task.isCancelled { return }
                let t = Double(step) / Double(steps)
                let e = t * t * (3 - 2 * t)
                visibleCount = startCount + (count - startCount) * e
                rightOffset = startOffset + (offset - startOffset) * e
                priceScale = startScale + (scale - startScale) * e
                self.priceOffset = startPO + (priceOffset - startPO) * e
                try? await Task.sleep(for: .milliseconds(16))
            }
            if !Task.isCancelled {
                visibleCount = count
                rightOffset = offset
                priceScale = scale
                self.priceOffset = priceOffset
            }
        }
    }

    private func pinchGesture(proxySize: CGSize, candlePlotRect: CGRect) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard !rangeZoomMode, !crosshair.isActive else { return }
                if !isPinching {
                    zoomAnimationTask?.cancel()
                    zoomAnimationTask = nil
                    isPinching = true
                    pinchStartCount = visibleCount
                    pinchStartOffset = rightOffset
                    let anchorX = value.startAnchor.x * proxySize.width
                    let rawU = Double((anchorX - candlePlotRect.minX) / max(candlePlotRect.width, 1))
                    pinchStartAnchorU = min(max(rawU, 0), 1)
                    onInteractionChange?(true)
                }
                let startCount = pinchStartCount ?? visibleCount
                let startOffset = pinchStartOffset ?? rightOffset
                let u = pinchStartAnchorU ?? 0.5
                let newCount = startCount / Double(max(value.magnification, 0.05))
                applyAnchoredZoom(
                    startCount: startCount,
                    startOffset: startOffset,
                    newCount: newCount,
                    focalFractionU: u
                )
            }
            .onEnded { _ in
                pinchStartCount = nil
                pinchStartOffset = nil
                pinchStartAnchorU = nil
                isPinching = false
                if !crosshair.isActive && (dragMode == .none || dragMode == .ignored) {
                    onInteractionChange?(false)
                }
            }
    }
}

private struct PriceAxisScale {
    let isLog: Bool
    let minBound: Double
    let maxBound: Double
    let span: Double

    static func make(
        minLow: Double,
        maxHigh: Double,
        priceScale: Double,
        priceOffset: Double,
        requestLog: Bool
    ) -> PriceAxisScale {
        let canUseLog = requestLog && minLow.isFinite && maxHigh.isFinite && minLow > 0 && maxHigh > 0
        if canUseLog {
            let lLo = log10(minLow)
            let lHi = log10(maxHigh)
            let rawSpan = max(lHi - lLo, 1e-6)
            let pad = max(rawSpan * 0.08, 1e-4)
            let baseMin = lLo - pad
            let baseMax = lHi + pad
            let mid = (baseMin + baseMax) / 2
            let half = max((baseMax - baseMin) / 2, 1e-6) * priceScale
            let lo = mid - half + priceOffset
            let hi = mid + half + priceOffset
            return PriceAxisScale(isLog: true, minBound: lo, maxBound: hi, span: max(hi - lo, 1e-6))
        }
        let basePad = max((maxHigh - minLow) * 0.08, abs(maxHigh) * 0.0005)
        let baseMin = minLow - basePad
        let baseMax = maxHigh + basePad
        let mid = (baseMin + baseMax) / 2
        let half = max((baseMax - baseMin) / 2, .ulpOfOne) * priceScale
        let lo = mid - half + priceOffset
        let hi = mid + half + priceOffset
        return PriceAxisScale(isLog: false, minBound: lo, maxBound: hi, span: max(hi - lo, .ulpOfOne))
    }

    @inline(__always)
    func y(for price: Double, in plotRect: CGRect) -> CGFloat {
        let mapped = isLog ? log10(max(price, 1e-12)) : price
        let frac = (mapped - minBound) / span
        return plotRect.maxY - CGFloat(frac) * plotRect.height
    }

    @inline(__always)
    func price(atFraction frac: Double) -> Double {
        let bound = minBound + span * frac
        if isLog {
            return pow(10.0, max(-12.0, min(12.0, bound)))
        }
        return bound
    }

    @inline(__always)
    func price(atY y: CGFloat, in plotRect: CGRect) -> Double {
        let frac = Double((plotRect.maxY - y) / max(plotRect.height, 1))
        return price(atFraction: frac)
    }
}

private struct MarketChartControlsOverlay: View {
    let crosshair: MarketCrosshairState
    @Binding var rangeZoomMode: Bool
    let isLogScale: Bool
    let isViewportModified: Bool
    let rightOffset: Double
    let priceAxisOnLeading: Bool
    let axisWidth: CGFloat
    let onToggleLogScale: () -> Void
    let onToggleRangeZoom: () -> Void
    let onReset: () -> Void
    let onJumpToLatest: () -> Void

    var body: some View {
        if !crosshair.isActive {
            VStack {
                HStack(spacing: 6) {
                    chartControlButton(
                        icon: rangeZoomMode ? "xmark" : "viewfinder",
                        label: rangeZoomMode ? "لغو زوم ناحیه‌ای" : "زوم ناحیه‌ای",
                        active: rangeZoomMode,
                        action: onToggleRangeZoom
                    )
                    Button(action: onToggleLogScale) {
                        HStack(spacing: 3) {
                            if isLogScale {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            Text("Log")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(isLogScale ? MarketTheme.ctaText : MarketTheme.text)
                        .padding(.horizontal, 9)
                        .frame(height: 30)
                        .background(isLogScale ? MarketTheme.cta : MarketTheme.chip, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isLogScale ? "غیرفعال کردن مقیاس لگاریتمی" : "فعال کردن مقیاس لگاریتمی")
                    Button(action: onReset) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isViewportModified ? MarketTheme.ctaText : MarketTheme.text)
                            .frame(width: 30, height: 30)
                            .background(
                                isViewportModified ? MarketTheme.cta : MarketTheme.chip,
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("بازنشانی نمای چارت")
                    Spacer()
                    if rangeZoomMode {
                        Text("روی محدودهٔ موردنظر بکشید")
                            .font(.marketText(10, weight: .medium))
                            .foregroundStyle(MarketTheme.secondaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(MarketTheme.canvas.opacity(0.92), in: Capsule())
                            .allowsHitTesting(false)
                    } else if rightOffset > 1.0 {
                        Button(action: onJumpToLatest) {
                            HStack(spacing: 4) {
                                Text("آخرین کندل")
                                    .font(.marketText(10.5, weight: .semibold))
                                Image(systemName: "forward.end.fill")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .foregroundStyle(MarketTheme.ctaText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5.5)
                            .background(MarketTheme.cta, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("پرش به آخرین کندل")
                    }
                }
                .padding(.leading, priceAxisOnLeading ? (axisWidth + 6) : 6)
                .padding(.trailing, priceAxisOnLeading ? 6 : (axisWidth + 6))
                .padding(.top, 6)
                Spacer()
            }
        }
    }

    private func chartControlButton(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(active ? MarketTheme.ctaText : MarketTheme.text)
                .frame(width: 30, height: 30)
                .background(active ? MarketTheme.cta : MarketTheme.chip, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct MarketCrosshairOverlay: View {
    let crosshair: MarketCrosshairState
    let candles: [MarketCandle]
    let symbol: MarketSymbol
    let visibleCount: Double
    let rightOffset: Double
    let priceScale: Double
    let priceOffset: Double
    let isLogScale: Bool
    let axisWidth: CGFloat
    let priceAxisOnLeading: Bool
    let size: CGSize
    let plotRect: CGRect
    let candlePlotRect: CGRect

    var body: some View {
        if crosshair.isActive, let index = crosshair.index, candles.indices.contains(index) {
            Canvas { context, _ in
                let total = candles.count
                guard total > 0 else { return }
                let count = Int(max(5, min(visibleCount, Double(total))))
                let maxBack = Double(max(0, total - count))
                let minFuture = -min(Double(count) * 0.35, 40)
                let clampedOffset = min(max(rightOffset, minFuture), maxBack)
                let wholeRightOffset = clampedOffset >= 0 ? Int(floor(clampedOffset)) : 0
                let fracShift = clampedOffset >= 0 ? (clampedOffset - Double(wholeRightOffset)) : clampedOffset
                let endIdx = max(1, min(total, total - wholeRightOffset))
                let startIdx = max(0, endIdx - count)
                guard endIdx - startIdx > 0 else { return }

                let slot = candlePlotRect.width / CGFloat(max(count, 1))
                let shiftX = CGFloat(fracShift) * slot
                let bodyWidth = max(min(slot * 0.68, 11), 1.0)
                let halfBody = bodyWidth / 2
                let trailingMarginWidth = max(0, plotRect.maxX - candlePlotRect.maxX)
                let extraRightSlots = fracShift >= 0 ? Int(ceil(trailingMarginWidth / max(slot, 1))) + 1 : 0
                let drawEndIdx = min(total, endIdx + extraRightSlots)

                var screenStartIdx = drawEndIdx
                var screenEndIdx = startIdx
                for idx in startIdx..<drawEndIdx {
                    let barX = candlePlotRect.minX + (CGFloat(idx - startIdx) + 0.5) * slot + shiftX
                    if barX + halfBody >= plotRect.minX - 2 && barX - halfBody <= plotRect.maxX + 2 {
                        if idx < screenStartIdx { screenStartIdx = idx }
                        screenEndIdx = idx + 1
                    }
                }
                if screenStartIdx >= screenEndIdx {
                    screenStartIdx = startIdx
                    screenEndIdx = endIdx
                }
                guard index >= screenStartIdx && index < screenEndIdx else { return }

                var hMin = candles[screenStartIdx].low
                var hMax = candles[screenStartIdx].high
                for i in (screenStartIdx + 1)..<screenEndIdx {
                    let c = candles[i]
                    if c.low < hMin { hMin = c.low }
                    if c.high > hMax { hMax = c.high }
                }
                let axis = PriceAxisScale.make(
                    minLow: hMin,
                    maxHigh: hMax,
                    priceScale: priceScale,
                    priceOffset: priceOffset,
                    requestLog: isLogScale
                )

                let candle = candles[index]
                let cx = min(max(candlePlotRect.minX + (CGFloat(index - startIdx) + 0.5) * slot + shiftX, plotRect.minX), plotRect.maxX)
                let rawCloseY = axis.y(for: candle.close, in: plotRect)
                let closeY = min(max(rawCloseY, plotRect.minY + 9), plotRect.maxY - 9)

                var crossPath = Path()
                crossPath.move(to: CGPoint(x: cx, y: plotRect.minY))
                crossPath.addLine(to: CGPoint(x: cx, y: plotRect.maxY))
                crossPath.move(to: CGPoint(x: plotRect.minX, y: closeY))
                crossPath.addLine(to: CGPoint(x: plotRect.maxX, y: closeY))
                context.stroke(
                    crossPath,
                    with: .color(MarketTheme.secondaryText.opacity(0.7)),
                    style: StrokeStyle(lineWidth: 0.8, dash: [3, 3])
                )

                // Active-axis price tag
                let tagX = priceAxisOnLeading ? 2 : (plotRect.maxX + 2)
                let tagRect = CGRect(x: tagX, y: closeY - 10, width: axisWidth - 4, height: 20)
                context.fill(Path(roundedRect: tagRect, cornerRadius: 4), with: .color(MarketTheme.text))
                let priceText = Text(MarketFormat.axisPrice(candle.close, symbol: symbol))
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(MarketTheme.canvas)
                context.draw(priceText, at: CGPoint(x: tagRect.midX, y: tagRect.midY), anchor: .center)

                // OHLC badge (moves to opposite top corner when inspecting left side).
                let badgeWidth: CGFloat = 196
                let badgeHeight: CGFloat = 34
                let badgeX = cx < plotRect.midX ? max(plotRect.minX + 6, plotRect.maxX - badgeWidth - 6) : plotRect.minX + 6
                let badgeRect = CGRect(x: badgeX, y: plotRect.minY + 6, width: min(badgeWidth, plotRect.width - 12), height: badgeHeight)
                let badgePath = Path(roundedRect: badgeRect, cornerRadius: 6)
                context.fill(badgePath, with: .color(MarketTheme.canvas.opacity(0.94)))
                context.stroke(badgePath, with: .color(MarketTheme.hairline), lineWidth: 0.5)

                let line1 = Text("O \(MarketFormat.axisPrice(candle.open, symbol: symbol))  H \(MarketFormat.axisPrice(candle.high, symbol: symbol))")
                    .font(.system(size: 9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(MarketTheme.text)
                let line2 = Text("L \(MarketFormat.axisPrice(candle.low, symbol: symbol))  C \(MarketFormat.axisPrice(candle.close, symbol: symbol))")
                    .font(.system(size: 9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(MarketTheme.text)
                context.draw(line1, at: CGPoint(x: badgeRect.minX + 7, y: badgeRect.minY + 10), anchor: .leading)
                context.draw(line2, at: CGPoint(x: badgeRect.minX + 7, y: badgeRect.minY + 24), anchor: .leading)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }
}
/// UIKit pan overlay so vertical drags on the chart body (before the price axis is zoomed)
/// return `false` from `gestureRecognizerShouldBegin(_:)` and immediately hand the live touch
/// off to the enclosing `ScrollView` / `UISheetPresentationController` pull-to-dismiss gesture.
private struct MarketChartPanOverlay: UIViewRepresentable {
    let plotRect: CGRect
    let candlePlotRect: CGRect
    let priceAxisOnLeading: Bool
    let rangeZoomMode: Bool
    let isPriceScaleModified: Bool
    let onPull: ((CGFloat, Bool) -> Void)?
    let isCrosshairActive: Bool
    let isPinching: Bool
    let onBeganOrChanged: (CGPoint, CGPoint, CGSize) -> Void
    let onEnded: (CGPoint, CGPoint) -> Void
    let onCancelled: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isOpaque = false
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: MarketChartPanOverlay
        private var pullHandler: ((CGFloat, Bool) -> Void)?
        private var startLocation: CGPoint = .zero

        init(parent: MarketChartPanOverlay) {
            self.parent = parent
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view else { return false }
            pullHandler = nil
            if parent.isCrosshairActive || parent.isPinching {
                return false
            }
            if parent.rangeZoomMode {
                let loc = pan.location(in: view)
                let tr = pan.translation(in: view)
                startLocation = CGPoint(x: loc.x - tr.x, y: loc.y - tr.y)
                return true
            }
            let loc = pan.location(in: view)
            let tr = pan.translation(in: view)
            let vel = pan.velocity(in: view)
            let start = CGPoint(x: loc.x - tr.x, y: loc.y - tr.y)
            let useTranslation = abs(tr.x) >= 2 || abs(tr.y) >= 2
            let dx = useTranslation ? tr.x : vel.x
            let dy = useTranslation ? tr.y : vel.y

            let hitPriceAxis = parent.priceAxisOnLeading
                ? (start.x < parent.plotRect.minX)
                : (start.x > parent.plotRect.maxX)
            if hitPriceAxis && abs(dy) >= abs(dx) {
                startLocation = start
                return true
            }
            if start.y > parent.plotRect.maxY && abs(dx) >= abs(dy) {
                startLocation = start
                return true
            }
            if parent.plotRect.contains(start), dy > abs(dx) * 1.25, let pull = parent.onPull {
                pullHandler = pull
                return true
            }
            // Chart body: always pan horizontally; only capture vertical drags after the price axis is zoomed.
            // Otherwise return `false` so the sheet's native pull-to-dismiss / ScrollView handles the live touch.
            if abs(dx) > abs(dy) || parent.isPriceScaleModified {
                startLocation = start
                return true
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Let enclosing ScrollView / sheet dismiss pan gestures wait only while we decide direction.
            // Returning false from gestureRecognizerShouldBegin immediately hands the live touch to them.
            guard gestureRecognizer !== otherGestureRecognizer,
                  otherGestureRecognizer is UIPanGestureRecognizer,
                  !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer),
                  let panView = gestureRecognizer.view,
                  let otherView = otherGestureRecognizer.view else { return false }
            return panView.isDescendant(of: otherView) && panView !== otherView
        }

        @objc func handlePan(_ pan: UIPanGestureRecognizer) {
            guard let view = pan.view else { return }
            let location = pan.location(in: view)
            let tr = pan.translation(in: view)
            if let pull = pullHandler {
                // Screen coordinates stay stable as the sheet content follows the finger.
                let delta = pan.translation(in: view.window)
                switch pan.state {
                case .began, .changed: pull(max(0, delta.y), false)
                case .ended:
                    pullHandler = nil
                    pull(delta.y > abs(delta.x) * 1.25 ? delta.y : 0, true)
                case .failed, .cancelled:
                    pullHandler = nil
                    pull(0, true)
                default: break
                }
                return
            }
            switch pan.state {
            case .began:
                startLocation = CGPoint(x: location.x - tr.x, y: location.y - tr.y)
                parent.onBeganOrChanged(startLocation, location, CGSize(width: tr.x, height: tr.y))
            case .changed:
                parent.onBeganOrChanged(startLocation, location, CGSize(width: tr.x, height: tr.y))
            case .ended:
                parent.onEnded(startLocation, location)
            case .cancelled, .failed:
                parent.onCancelled()
            default:
                break
            }
        }
    }
}

