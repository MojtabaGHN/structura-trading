import SwiftUI

// MARK: - Interactive Candlestick Chart
//
// Rendering: a single SwiftUI `Canvas` draws grid, axes, candles and the
// crosshair in batched `Path` calls with zero per-frame formatter/array
// allocations, so 60/120fps pan/zoom/crosshair stays silky smooth.

struct MarketCandleChartView: View {
    let candles: [MarketCandle]
    let symbol: MarketSymbol
    var isLoading: Bool = false
    /// Changes when the symbol or timeframe changes; resets the visible window.
    var resetKey: String = ""
    /// Optional preferred number of bars shown initially (nil = auto-fit full loaded window up to 400 bars).
    var initialVisibleBars: Int? = nil
    var onExpand: (() -> Void)? = nil
    var onInteractionChange: ((Bool) -> Void)? = nil

    // Visible window: number of bars shown and how many bars back from the latest.
    @State private var visibleCount: Double = 120
    @State private var rightOffset: Double = 0
    @State private var dragStartCount: Double? = nil
    @State private var dragStartOffset: Double? = nil
    @State private var dragAxisLocked: Bool = false
    @State private var pinchStartCount: Double? = nil
    @State private var isPinching = false
    @State private var crosshairIndex: Int? = nil
    @State private var crosshairY: CGFloat? = nil
    @State private var showCrosshair = false
    @State private var hasInitializedWindow = false

    private let axisWidth: CGFloat = 58
    private let timeAxisHeight: CGFloat = 22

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
                MarketChartSkeleton()
            } else if candles.isEmpty {
                Color.clear
            } else {
                chartCanvas
            }

            if let onExpand {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button(action: onExpand) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(MarketTheme.text)
                                .frame(width: 34, height: 34)
                                .background(MarketTheme.chip, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        // Keep clear of the right price axis.
                        .padding(.trailing, axisWidth + 8)
                        .padding(.bottom, timeAxisHeight + 8)
                        .accessibilityLabel("نمایش تمام‌صفحه چارت")
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .onAppear {
            if !hasInitializedWindow {
                visibleCount = defaultVisibleCount(for: candles.count)
                rightOffset = 0
                hasInitializedWindow = true
            }
        }
        .onDisappear {
            endAllInteractions()
        }
        .onChange(of: candles.count) { oldCount, newCount in
            if newCount == 0 {
                visibleCount = 120
                rightOffset = 0
            } else if oldCount == 0 || rightOffset == 0 {
                // When fresh series arrives for the selected timeframe, fit the range cleanly.
                visibleCount = defaultVisibleCount(for: newCount)
                rightOffset = 0
            } else {
                visibleCount = max(5, min(visibleCount, Double(newCount)))
                rightOffset = min(rightOffset, Double(max(newCount - 5, 0)))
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
        visibleCount = defaultVisibleCount(for: candles.count)
        rightOffset = 0
        endAllInteractions()
    }

    private func endAllInteractions() {
        dragStartCount = nil
        dragStartOffset = nil
        dragAxisLocked = false
        pinchStartCount = nil
        isPinching = false
        showCrosshair = false
        crosshairIndex = nil
        crosshairY = nil
        onInteractionChange?(false)
    }

    // MARK: Canvas

    private var chartCanvas: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let plotRect = CGRect(x: 0, y: 0, width: max(size.width - axisWidth, 10), height: max(size.height - timeAxisHeight, 10))

            Canvas { context, _ in
                draw(context: context, size: size, plotRect: plotRect)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(plotWidth: plotRect.width))
            .simultaneousGesture(pinchGesture())
            .simultaneousGesture(crosshairGesture(plotRect: plotRect))
        }
    }

    /// Long-press then drag inspects bars with the crosshair.
    private func crosshairGesture(plotRect: CGRect) -> some Gesture {
        LongPressGesture(minimumDuration: 0.22)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .onChanged { value in
                switch value {
                case .second(true, let drag?):
                    if !showCrosshair {
                        showCrosshair = true
                        onInteractionChange?(true)
                    }
                    let total = candles.count
                    guard total > 0, plotRect.width > 0 else { return }
                    let (start, end) = visibleBounds()
                    let shown = max(end - start, 1)
                    let slot = plotRect.width / CGFloat(shown)
                    let local = Int((drag.location.x / slot).rounded(.down))
                    let clamped = min(max(local, 0), shown - 1)
                    crosshairIndex = min(start + clamped, total - 1)
                    crosshairY = min(max(drag.location.y, plotRect.minY), plotRect.maxY)
                default:
                    break
                }
            }
            .onEnded { _ in
                showCrosshair = false
                crosshairIndex = nil
                crosshairY = nil
                if !isPinching && dragStartOffset == nil {
                    onInteractionChange?(false)
                }
            }
    }

    private func draw(context: GraphicsContext, size: CGSize, plotRect: CGRect) {
        let total = candles.count
        guard total > 0 else { return }
        let (startIdx, endIdx) = visibleBounds()
        let count = endIdx - startIdx
        guard count > 0 else { return }
        let visible = candles[startIdx..<endIdx]

        // Single-pass min/max calculation (zero heap allocations).
        var hMin = visible[startIdx].low
        var hMax = visible[startIdx].high
        for i in (startIdx + 1)..<endIdx {
            let c = candles[i]
            if c.low < hMin { hMin = c.low }
            if c.high > hMax { hMax = c.high }
        }
        let pad = max((hMax - hMin) * 0.08, hMax * 0.0005)
        let minP = hMin - pad
        let maxP = hMax + pad
        let priceSpan = max(maxP - minP, .ulpOfOne)

        @inline(__always)
        func y(_ price: Double) -> CGFloat {
            plotRect.maxY - CGFloat((price - minP) / priceSpan) * plotRect.height
        }

        // Background
        context.fill(Path(plotRect), with: .color(MarketTheme.canvas))

        // Batched horizontal gridlines + price axis labels
        let gridRows = 5
        var gridPath = Path()
        for row in 0...gridRows {
            let value = minP + priceSpan * Double(row) / Double(gridRows)
            let gy = y(value)
            gridPath.move(to: CGPoint(x: plotRect.minX, y: gy))
            gridPath.addLine(to: CGPoint(x: plotRect.maxX, y: gy))

            let label = Text(MarketFormat.axisPrice(value, symbol: symbol))
                .font(.system(size: 9.5))
                .monospacedDigit()
                .foregroundColor(MarketTheme.tertiaryText)
            context.draw(label, at: CGPoint(x: plotRect.maxX + 6, y: gy), anchor: .leading)
        }
        context.stroke(gridPath, with: .color(MarketTheme.gridLine), lineWidth: 1)

        // Batched candles (4 draw calls total instead of 2 * N).
        let slot = plotRect.width / CGFloat(count)
        let bodyWidth = max(min(slot * 0.68, 11), 1.0)
        let halfBody = bodyWidth / 2
        let wickWidth = max(min(bodyWidth * 0.18, 1.4), 0.75)
        let cornerRadius = min(bodyWidth / 4, 1.2)
        let useRounded = bodyWidth > 4

        var bullWicks = Path()
        var bearWicks = Path()
        var bullBodies = Path()
        var bearBodies = Path()

        for offset in 0..<count {
            let candle = candles[startIdx + offset]
            let centerX = plotRect.minX + (CGFloat(offset) + 0.5) * slot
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

        context.stroke(bullWicks, with: .color(MarketTheme.bullish), lineWidth: wickWidth)
        context.stroke(bearWicks, with: .color(MarketTheme.bearish), lineWidth: wickWidth)
        context.fill(bullBodies, with: .color(MarketTheme.bullish))
        context.fill(bearBodies, with: .color(MarketTheme.bearish))

        // Time axis labels (cached DateFormatter, clamped edge anchors so labels never clip).
        let labelCount = min(4, max(count / 12, 2))
        let formatter = timeAxisFormatter(firstTime: visible[startIdx].time, lastTime: visible[endIdx - 1].time)
        for i in 0..<labelCount {
            let localIdx = count == 1 ? 0 : Int(round(Double(count - 1) * Double(i) / Double(labelCount - 1)))
            let candle = candles[startIdx + min(localIdx, count - 1)]
            let rawX = plotRect.minX + (CGFloat(localIdx) + 0.5) * slot
            let anchor: UnitPoint = (i == 0 && rawX < 28) ? .leading : ((i == labelCount - 1 && plotRect.maxX - rawX < 28) ? .trailing : .center)
            let clampedX = min(max(rawX, plotRect.minX + 2), plotRect.maxX - 2)
            let text = Text(formatter.string(from: Date(timeIntervalSince1970: candle.time)))
                .font(.system(size: 9.5))
                .monospacedDigit()
                .foregroundColor(MarketTheme.tertiaryText)
            context.draw(text, at: CGPoint(x: clampedX, y: plotRect.maxY + 12), anchor: anchor)
        }

        // Crosshair drawn directly inside Canvas (no extra SwiftUI layout pass per drag pixel).
        if showCrosshair, let index = crosshairIndex, candles.indices.contains(index) {
            let localIdx = index - startIdx
            if localIdx >= 0 && localIdx < count {
                let candle = candles[index]
                let cx = plotRect.minX + (CGFloat(localIdx) + 0.5) * slot
                let closeY = min(max(y(candle.close), plotRect.minY + 9), plotRect.maxY - 9)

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

                // Right-axis price tag
                let tagRect = CGRect(x: plotRect.maxX + 2, y: closeY - 9, width: axisWidth - 4, height: 18)
                context.fill(Path(roundedRect: tagRect, cornerRadius: 3), with: .color(MarketTheme.text))
                let priceText = Text(MarketFormat.axisPrice(candle.close, symbol: symbol))
                    .font(.system(size: 9.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(.white)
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
        }
    }

    private func timeAxisFormatter(firstTime: Double, lastTime: Double) -> DateFormatter {
        let span = lastTime - firstTime
        if span <= 2 * 86400 { return Self.timeFormatHM }
        if span <= 120 * 86400 { return Self.timeFormatMD }
        if span <= 2 * 366 * 86400 { return Self.timeFormatYM }
        return Self.timeFormatY
    }

    // MARK: Visible bounds

    private func visibleBounds() -> (start: Int, end: Int) {
        let total = candles.count
        guard total > 0 else { return (0, 0) }
        let count = Int(max(5, min(visibleCount, Double(total))))
        let endIndex = max(0, min(total, total - Int(rightOffset)))
        let startIndex = max(0, endIndex - count)
        return (startIndex, endIndex)
    }

    // MARK: Gestures

    private func dragGesture(plotWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard !showCrosshair, !isPinching else { return }
                if !dragAxisLocked {
                    // Only claim horizontal pans; let vertical gestures scroll the parent ScrollView.
                    guard abs(value.translation.width) >= abs(value.translation.height) else { return }
                    dragAxisLocked = true
                    dragStartCount = visibleCount
                    dragStartOffset = rightOffset
                    onInteractionChange?(true)
                }
                let visible = max(Int(dragStartCount ?? visibleCount), 1)
                let slot = plotWidth / CGFloat(visible)
                let barDelta = Double(value.translation.width / max(slot, 1))
                let total = Double(candles.count)
                let newOffset = (dragStartOffset ?? rightOffset) + barDelta
                rightOffset = max(0, min(newOffset, max(total - 5, 0)))
            }
            .onEnded { _ in
                dragStartCount = nil
                dragStartOffset = nil
                dragAxisLocked = false
                if !isPinching && !showCrosshair {
                    onInteractionChange?(false)
                }
            }
    }

    private func pinchGesture() -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if !isPinching {
                    isPinching = true
                    pinchStartCount = visibleCount
                    onInteractionChange?(true)
                }
                let start = pinchStartCount ?? visibleCount
                let total = Double(max(candles.count, 1))
                let newCount = start / Double(max(value.magnification, 0.05))
                visibleCount = max(8, min(newCount, total))
            }
            .onEnded { _ in
                pinchStartCount = nil
                isPinching = false
                if !showCrosshair && !dragAxisLocked {
                    onInteractionChange?(false)
                }
            }
    }
}
