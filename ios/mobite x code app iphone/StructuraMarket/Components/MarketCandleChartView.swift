import SwiftUI

// MARK: - Interactive Candlestick Chart
//
// Rendering: a single SwiftUI `Canvas` draws grid, axes, candles and the
// crosshair, so a 60/120fps pan/zoom costs one draw pass instead of N views.
// Interaction state (`visibleCount`, `panOffset`, `crosshair`) lives in a small
// `@State` struct on the view, so price ticks never invalidate the chart tree.

struct MarketCandleChartView: View {
    let candles: [MarketCandle]
    let symbol: MarketSymbol
    var isLoading: Bool = false
    /// Changes when the symbol or timeframe changes; resets the visible window.
    var resetKey: String = ""
    var onExpand: (() -> Void)? = nil

    // Visible window: number of bars shown and how many bars back from the latest.
    @State private var visibleCount: Double = 70
    @State private var rightOffset: Double = 0      // bars scrolled back from the live edge
    @State private var dragStartCount: Double? = nil
    @State private var dragStartOffset: Double? = nil
    @State private var pinchStartCount: Double? = nil
    @State private var crosshairLocation: CGPoint? = nil
    @State private var crosshairIndex: Int? = nil
    @State private var showCrosshair = false

    private let axisWidth: CGFloat = 58
    private let timeAxisHeight: CGFloat = 22

    var body: some View {
        ZStack {
            if isLoading || candles.isEmpty {
                if isLoading {
                    MarketChartSkeleton()
                        .padding(.trailing, 0)
                } else {
                    Color.clear
                }
            } else {
                chartCanvas
                if showCrosshair {
                    crosshairOverlay
                }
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
                        .padding(.trailing, 8)
                        .padding(.bottom, 30)
                        .accessibilityLabel("نمایش تمام‌صفحه چارت")
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .onAppear {
            visibleCount = Double(min(70, max(candles.count, 20)))
            rightOffset = 0
        }
        .onChange(of: candles.count) { _, newCount in
            if newCount == 0 {
                visibleCount = 70
                rightOffset = 0
            } else {
                visibleCount = min(visibleCount, Double(newCount))
                rightOffset = min(rightOffset, Double(max(newCount - 10, 0)))
            }
        }
        .onChange(of: symbol.id) { _, _ in
            resetWindow()
        }
        .onChange(of: resetKey) { _, _ in
            resetWindow()
        }
    }

    private func resetWindow() {
        visibleCount = Double(min(70, max(candles.count, 20)))
        rightOffset = 0
        showCrosshair = false
        crosshairLocation = nil
        crosshairIndex = nil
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
            .simultaneousGesture(pinchGesture(plotWidth: plotRect.width))
            .simultaneousGesture(crosshairGesture(plotRect: plotRect))
        }
    }

    /// Long-press then drag inspects bars with the crosshair. While the crosshair
    /// is active the pan gesture stands down so the inspection point follows the finger.
    private func crosshairGesture(plotRect: CGRect) -> some Gesture {
        LongPressGesture(minimumDuration: 0.22)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .onChanged { value in
                switch value {
                case .second(true, let drag?):
                    showCrosshair = true
                    crosshairLocation = drag.location
                    let total = candles.count
                    guard total > 0, plotRect.width > 0 else { return }
                    let count = max(5, Int(min(visibleCount, Double(total))))
                    let end = max(0, min(total, total - Int(rightOffset)))
                    let start = max(0, end - count)
                    let shown = max(end - start, 1)
                    let slot = plotRect.width / CGFloat(shown)
                    let local = Int((drag.location.x / slot).rounded(.down))
                    let clamped = min(max(local, 0), shown - 1)
                    crosshairIndex = min(start + clamped, total - 1)
                default:
                    break
                }
            }
            .onEnded { _ in
                showCrosshair = false
                crosshairLocation = nil
                crosshairIndex = nil
            }
    }

    private func draw(context: GraphicsContext, size: CGSize, plotRect: CGRect) {
        guard !candles.isEmpty else { return }
        let visible = visibleSlice()
        guard !visible.isEmpty else { return }

        let hMin = visible.map(\.low).min() ?? 0
        let hMax = visible.map(\.high).max() ?? 1
        let pad = max((hMax - hMin) * 0.08, hMax * 0.0005)
        let minP = hMin - pad
        let maxP = hMax + pad
        let priceSpan = max(maxP - minP, .ulpOfOne)

        func y(_ price: Double) -> CGFloat {
            plotRect.maxY - CGFloat((price - minP) / priceSpan) * plotRect.height
        }

        // Background
        context.fill(Path(plotRect), with: .color(MarketTheme.canvas))

        // Horizontal gridlines + price axis labels
        let gridRows = 5
        for row in 0...gridRows {
            let value = minP + priceSpan * Double(row) / Double(gridRows)
            let gy = y(value)
            var line = Path()
            line.move(to: CGPoint(x: plotRect.minX, y: gy))
            line.addLine(to: CGPoint(x: plotRect.maxX, y: gy))
            context.stroke(line, with: .color(MarketTheme.gridLine), lineWidth: 1)

            let label = Text(MarketFormat.axisPrice(value, symbol: symbol))
                .font(.system(size: 9.5))
                .monospacedDigit()
                .foregroundColor(MarketTheme.tertiaryText)
            context.draw(label, at: CGPoint(x: plotRect.maxX + 6, y: gy), anchor: .leading)
        }

        // Candles
        let slot = plotRect.width / CGFloat(max(visible.count, 1))
        let bodyWidth = max(min(slot * 0.68, 11), 2)

        for (i, candle) in visible.enumerated() {
            let centerX = plotRect.minX + (CGFloat(i) + 0.5) * slot
            let isUp = candle.isBullish
            let color: Color = isUp ? MarketTheme.bullish : MarketTheme.bearish

            // Wick
            var wick = Path()
            wick.move(to: CGPoint(x: centerX, y: y(candle.high)))
            wick.addLine(to: CGPoint(x: centerX, y: y(candle.low)))
            context.stroke(wick, with: .color(color), lineWidth: max(min(bodyWidth * 0.18, 1.4), 1))

            // Body
            let openY = y(candle.open)
            let closeY = y(candle.close)
            let top = min(openY, closeY)
            let height = max(abs(closeY - openY), 1)
            let bodyRect = CGRect(x: centerX - bodyWidth / 2, y: top, width: bodyWidth, height: height)
            let bodyPath = RoundedRectangle(cornerRadius: min(bodyWidth / 4, 1.2)).path(in: bodyRect)
            context.fill(bodyPath, with: .color(color))
        }

        // Time axis labels (a few evenly spaced)
        let labelCount = min(4, max(visible.count / 12, 2))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = timeAxisFormat(for: visible)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for i in 0..<labelCount {
            let index = visible.count == 1 ? 0 : Int(round(Double(visible.count - 1) * Double(i) / Double(labelCount - 1)))
            let candle = visible[min(index, visible.count - 1)]
            let x = plotRect.minX + (CGFloat(index) + 0.5) * slot
            let text = Text(formatter.string(from: Date(timeIntervalSince1970: candle.time)))
                .font(.system(size: 9.5))
                .monospacedDigit()
                .foregroundColor(MarketTheme.tertiaryText)
            context.draw(text, at: CGPoint(x: x, y: plotRect.maxY + 12), anchor: .center)
        }
    }

    /// Numeric-only date formats (language-neutral, legible in LTR or RTL).
    private func timeAxisFormat(for visible: [MarketCandle]) -> String {
        guard let first = visible.first, let last = visible.last else { return "yyyy/MM/dd" }
        let span = last.time - first.time
        if span <= 2 * 86400 { return "HH:mm" }
        if span <= 120 * 86400 { return "MM/dd" }
        if span <= 2 * 366 * 86400 { return "yyyy/MM" }
        return "yyyy"
    }

    // MARK: Visible slice / mapping

    private func visibleSlice() -> [MarketCandle] {
        let total = candles.count
        guard total > 0 else { return [] }
        let count = Int(max(5, min(visibleCount, Double(total))))
        let endIndex = max(0, min(total, total - Int(rightOffset)))
        let startIndex = max(0, endIndex - count)
        let slice = candles[startIndex..<endIndex]
        return Array(slice)
    }

    private func startIndexForVisible() -> Int {
        let total = candles.count
        let count = Int(max(5, min(visibleCount, Double(max(total, 1)))))
        let endIndex = max(0, min(total, total - Int(rightOffset)))
        return max(0, endIndex - count)
    }

    private func indexForX(_ x: CGFloat, plotWidth: CGFloat) -> Int? {
        let visible = visibleSlice()
        guard !visible.isEmpty, plotWidth > 0 else { return nil }
        let slot = plotWidth / CGFloat(visible.count)
        let local = Int((x / slot).rounded(.down))
        guard local >= 0, local < visible.count else { return nil }
        return startIndexForVisible() + local
    }

    // MARK: Gestures

    private func dragGesture(plotWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard !showCrosshair else { return }
                if dragStartCount == nil {
                    dragStartCount = visibleCount
                    dragStartOffset = rightOffset
                }
                let visible = max(Int(dragStartCount ?? visibleCount), 1)
                let slot = plotWidth / CGFloat(visible)
                let barDelta = Double(value.translation.width / max(slot, 1))
                // Dragging left reveals newer/older bars depending on direction:
                // dragging content right -> look back (increase offset).
                let total = Double(candles.count)
                let newOffset = (dragStartOffset ?? rightOffset) + barDelta
                rightOffset = max(0, min(newOffset, max(total - 5, 0)))
            }
            .onEnded { _ in
                dragStartCount = nil
                dragStartOffset = nil
            }
    }

    private func pinchGesture(plotWidth: CGFloat) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStartCount == nil { pinchStartCount = visibleCount }
                let start = pinchStartCount ?? visibleCount
                let total = Double(max(candles.count, 1))
                let newCount = start / Double(max(value.magnification, 0.05))
                visibleCount = max(8, min(newCount, total))
            }
            .onEnded { _ in
                pinchStartCount = nil
            }
    }

    // MARK: Crosshair

    private var crosshairOverlay: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let plotRect = CGRect(x: 0, y: 0, width: max(size.width - axisWidth, 10), height: max(size.height - timeAxisHeight, 10))
            ZStack(alignment: .topLeading) {
                if let location = crosshairLocation, let index = crosshairIndex,
                   candles.indices.contains(index) {
                    let visible = visibleSlice()
                    let slot = plotRect.width / CGFloat(max(visible.count, 1))
                    let candle = candles[index]
                    let startIdx = startIndexForVisible()
                    let localIdx = index - startIdx
                    let cx = plotRect.minX + (CGFloat(localIdx) + 0.5) * slot

                    let hMin = visible.map(\.low).min() ?? 0
                    let hMax = visible.map(\.high).max() ?? 1
                    let pad = max((hMax - hMin) * 0.08, hMax * 0.0005)
                    let minP = hMin - pad
                    let maxP = hMax + pad
                    let span = max(maxP - minP, .ulpOfOne)
                    let closeY = plotRect.maxY - CGFloat((candle.close - minP) / span) * plotRect.height

                    // Vertical + horizontal crosshair lines
                    Path { p in
                        p.move(to: CGPoint(x: cx, y: plotRect.minY))
                        p.addLine(to: CGPoint(x: cx, y: plotRect.maxY))
                    }
                    .stroke(MarketTheme.secondaryText.opacity(0.7), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))

                    Path { p in
                        p.move(to: CGPoint(x: plotRect.minX, y: closeY))
                        p.addLine(to: CGPoint(x: plotRect.maxX, y: closeY))
                    }
                    .stroke(MarketTheme.secondaryText.opacity(0.7), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))

                    // Price tag on the right axis
                    Text(MarketFormat.axisPrice(candle.close, symbol: symbol))
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(MarketTheme.text, in: RoundedRectangle(cornerRadius: 3))
                        .position(x: plotRect.maxX + axisWidth / 2, y: closeY)

                    // OHLC readout at top-left
                    VStack(alignment: .leading, spacing: 2) {
                        Text("O \(MarketFormat.axisPrice(candle.open, symbol: symbol))  H \(MarketFormat.axisPrice(candle.high, symbol: symbol))")
                        Text("L \(MarketFormat.axisPrice(candle.low, symbol: symbol))  C \(MarketFormat.axisPrice(candle.close, symbol: symbol))")
                    }
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(MarketTheme.text)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(MarketTheme.canvas.opacity(0.94), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(MarketTheme.hairline, lineWidth: 0.5))
                    .padding(6)

                    let _ = location
                }
            }
        }
        .allowsHitTesting(false)
    }
}
