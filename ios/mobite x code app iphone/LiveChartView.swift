import SwiftUI
import UIKit
import Combine

// MARK: - Candle Models

nonisolated struct Candle: Codable, Identifiable, Hashable {
    let time: Double
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    let volume: Double?

    var id: Double { time }
    var isUp: Bool { close >= open }
}

nonisolated struct KlinesResponse: Codable {
    let symbol: String?
    let interval: String?
    let source: String?
    let candles: [Candle]?
    let error: String?
}

/// OTE zone + Fibonacci levels drawn on top of the candles.
nonisolated struct ChartOverlay: Hashable {
    var zoneLow: Double?
    var zoneHigh: Double?
    var fib618: Double?
    var fib786: Double?
    var isBuy: Bool
}

extension OteSignal {
    var chartOverlay: ChartOverlay {
        ChartOverlay(zoneLow: zoneLow, zoneHigh: zoneHigh, fib618: fib618, fib786: fib786, isBuy: isBuy)
    }
}

nonisolated func chartFormatPrice(_ value: Double) -> String {
    let a = abs(value)
    if a >= 1000 { return String(format: "%.2f", value) }
    if a >= 1 { return String(format: "%.4f", value) }
    if a >= 0.01 { return String(format: "%.5f", value) }
    if a >= 0.0001 { return String(format: "%.7f", value) }
    if a >= 0.00000001 { return String(format: "%.9f", value) }
    return String(format: "%.2e", value)
}

nonisolated func chartIntervalLabel(_ interval: String) -> String {
    switch interval {
    case "4h": return "4H"
    case "1d": return "1D"
    default: return interval
    }
}

// MARK: - Live Candle Feed (polls /api/klines)

@MainActor
final class CandleFeed: ObservableObject {
    @Published var candles: [Candle] = []
    @Published var errorMessage: String?

    func reset() {
        candles = []
        errorMessage = nil
    }

    func load(baseURL: String, symbol: String, interval: String, includeHistory: Bool = false) async {
        guard !baseURL.isEmpty, var comps = URLComponents(string: baseURL + "/api/klines") else {
            errorMessage = "آدرس سرور معتبر نیست."
            return
        }
        comps.queryItems = [
            URLQueryItem(name: "symbol", value: symbol),
            URLQueryItem(name: "interval", value: interval),
            URLQueryItem(name: "limit", value: "400"),
            URLQueryItem(name: "_t", value: String(Int64(Date().timeIntervalSince1970 * 1000)))
        ]
        guard let url = comps.url else {
            errorMessage = "آدرس سرور معتبر نیست."
            return
        }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 20
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            if Task.isCancelled { return }
            let decoded = try JSONDecoder().decode(KlinesResponse.self, from: data)
            if let err = decoded.error {
                errorMessage = "نماد یا تایم‌فریم پشتیبانی نمی‌شود (\(err))"
                return
            }
            guard let list = decoded.candles, !list.isEmpty else {
                errorMessage = "داده‌ای برای این نماد/تایم‌فریم نیست."
                return
            }
            let sorted = zip(list, list.dropFirst()).allSatisfy { $0.time <= $1.time }
                ? list : list.sorted { $0.time < $1.time }
            let updated = includeHistory ? sorted : Array(sorted.suffix(600))
            if candles != updated { candles = updated }
            if errorMessage != nil { errorMessage = nil }
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            errorMessage = "خطا در دریافت چارت: \(error.localizedDescription)"
        }
    }
}

// MARK: - Drawing

nonisolated enum ChartPalette {
    static let background = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.075, green: 0.09, blue: 0.133, alpha: 1) : .systemBackground
    })
    static let grid = Color.primary.opacity(0.10)
    static let up = Color(red: 0.149, green: 0.651, blue: 0.604)
    static let down = Color(red: 0.937, green: 0.325, blue: 0.314)
    static let text = Color.primary.opacity(0.65)
    static let fib = Color(red: 1.0, green: 0.76, blue: 0.2)
}

nonisolated struct ChartTimeLabel {
    let index: Int
    let text: String
}

nonisolated struct ForwardChartPosition {
    let entryTime: TimeInterval
    let entry: Double
    let stop: Double
    let target: Double
    let exitTime: TimeInterval?
    let exitPrice: Double?
    let candleDuration: TimeInterval

    func candleIndex(at time: TimeInterval, in candles: [Candle]) -> Int? {
        guard let index = candles.lastIndex(where: { $0.time <= time }),
              time < candles[index].time + candleDuration else { return nil }
        return index
    }
}

nonisolated struct ChartLayout {
    var slice: [Candle]
    var pad: Int
    var slots: Int
    var lo: Double
    var hi: Double
    var lastPrice: Double
    var lastIsUp: Bool
    var timeLabels: [ChartTimeLabel]
    var overlay: ChartOverlay?
    var position: ForwardChartPosition? = nil
    var analysis: AnalysisGeometry? = nil
    var intervalSeconds: Double = 300
}

nonisolated func drawCandleChart(_ ctx: inout GraphicsContext, size: CGSize, layout: ChartLayout) {
    let axisW: CGFloat = 64
    let axisH: CGFloat = 20
    let plot = CGRect(x: 0, y: 0, width: max(1, size.width - axisW), height: max(1, size.height - axisH))
    let span = layout.hi - layout.lo
    guard span > 0 else { return }
    let mono = Font.system(size: 9, design: .monospaced)

    func yPos(_ price: Double) -> CGFloat {
        plot.height * CGFloat(1 - (price - layout.lo) / span)
    }

    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ChartPalette.background))

    // Horizontal grid + price axis
    for i in 0...4 {
        let price = layout.lo + span * Double(i) / 4
        let y = yPos(price)
        var line = Path()
        line.move(to: CGPoint(x: 0, y: y))
        line.addLine(to: CGPoint(x: plot.width, y: y))
        ctx.stroke(line, with: .color(ChartPalette.grid), lineWidth: 0.5)
        ctx.draw(
            Text(chartFormatPrice(price)).font(mono).foregroundColor(ChartPalette.text),
            at: CGPoint(x: plot.width + 6, y: y),
            anchor: .leading
        )
    }

    // OTE zone + Fibonacci levels
    if layout.analysis == nil, let o = layout.overlay {
        if let zl = o.zoneLow, let zh = o.zoneHigh, zh >= zl {
            let top = min(max(yPos(zh), 0), plot.height)
            let bottom = min(max(yPos(zl), 0), plot.height)
            if bottom - top > 0.5 {
                let rect = CGRect(x: 0, y: top, width: plot.width, height: bottom - top)
                let tint = o.isBuy ? ChartPalette.up : ChartPalette.down
                ctx.fill(Path(rect), with: .color(tint.opacity(0.16)))
                ctx.draw(
                    Text("OTE").font(mono).foregroundColor(tint),
                    at: CGPoint(x: 6, y: top + 8),
                    anchor: .leading
                )
            }
        }
        let fibs: [(Double?, String)] = [(o.fib618, "0.618"), (o.fib786, "0.786")]
        for (value, name) in fibs {
            guard let v = value, v >= layout.lo, v <= layout.hi else { continue }
            let y = yPos(v)
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: plot.width, y: y))
            ctx.stroke(
                line,
                with: .color(ChartPalette.fib.opacity(0.85)),
                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
            )
            ctx.draw(
                Text(name).font(mono).foregroundColor(ChartPalette.fib),
                at: CGPoint(x: plot.width - 4, y: y - 6),
                anchor: .trailing
            )
        }
    }

    // Candles
    let step = plot.width / CGFloat(max(layout.slots, 1))
    if let analysis = layout.analysis {
        drawSignalAnalysis(&ctx, geometry: analysis, layout: layout, plot: plot, step: step,
                           intervalSeconds: layout.intervalSeconds, priceY: yPos, aboveCandles: false)
    }
    let bodyW = max(1, step * 0.7)
    var candleContext = ctx
    candleContext.clip(to: Path(plot))
    var upWicks = Path()
    var downWicks = Path()
    var upBodies = Path()
    var downBodies = Path()
    for (i, c) in layout.slice.enumerated() {
        let x = (CGFloat(i + layout.pad) + 0.5) * step
        let yOpen = yPos(c.open)
        let yClose = yPos(c.close)
        let body = CGRect(
            x: x - bodyW / 2,
            y: min(yOpen, yClose),
            width: bodyW,
            height: max(1, abs(yOpen - yClose))
        )
        if c.isUp {
            upWicks.move(to: CGPoint(x: x, y: yPos(c.high)))
            upWicks.addLine(to: CGPoint(x: x, y: yPos(c.low)))
            upBodies.addRect(body)
        } else {
            downWicks.move(to: CGPoint(x: x, y: yPos(c.high)))
            downWicks.addLine(to: CGPoint(x: x, y: yPos(c.low)))
            downBodies.addRect(body)
        }
    }
    candleContext.stroke(upWicks, with: .color(ChartPalette.up), lineWidth: 1)
    candleContext.stroke(downWicks, with: .color(ChartPalette.down), lineWidth: 1)
    candleContext.fill(upBodies, with: .color(ChartPalette.up))
    candleContext.fill(downBodies, with: .color(ChartPalette.down))

    if let analysis = layout.analysis {
        drawSignalAnalysis(&ctx, geometry: analysis, layout: layout, plot: plot, step: step,
                           intervalSeconds: layout.intervalSeconds, priceY: yPos, aboveCandles: true)
    }
    if let position = layout.position {
        drawForwardPosition(&ctx, position: position, layout: layout, plot: plot, step: step, priceY: yPos)
    }

    // Last price line + tag
    if layout.position == nil && layout.lastPrice >= layout.lo && layout.lastPrice <= layout.hi {
        let y = yPos(layout.lastPrice)
        let tint = layout.lastIsUp ? ChartPalette.up : ChartPalette.down
        var line = Path()
        line.move(to: CGPoint(x: 0, y: y))
        line.addLine(to: CGPoint(x: plot.width, y: y))
        ctx.stroke(line, with: .color(tint.opacity(0.8)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 3]))
        let tag = CGRect(x: plot.width, y: y - 8, width: axisW, height: 16)
        ctx.fill(Path(tag), with: .color(tint))
        ctx.draw(
            Text(chartFormatPrice(layout.lastPrice)).font(mono).foregroundColor(.white),
            at: CGPoint(x: plot.width + axisW / 2, y: y),
            anchor: .center
        )
    }

    // Time axis
    for label in layout.timeLabels {
        let x = min(max((CGFloat(label.index + layout.pad) + 0.5) * step, 24), plot.width - 24)
        ctx.draw(
            Text(label.text).font(mono).foregroundColor(ChartPalette.text),
            at: CGPoint(x: x, y: plot.height + axisH / 2),
            anchor: .center
        )
    }

    // Axis borders
    var border = Path()
    border.move(to: CGPoint(x: plot.width, y: 0))
    border.addLine(to: CGPoint(x: plot.width, y: plot.height))
    border.addLine(to: CGPoint(x: 0, y: plot.height))
    ctx.stroke(border, with: .color(ChartPalette.grid.opacity(2)), lineWidth: 0.5)
}

private nonisolated func drawForwardPosition(
    _ context: inout GraphicsContext,
    position: ForwardChartPosition,
    layout: ChartLayout,
    plot: CGRect,
    step: CGFloat,
    priceY: (Double) -> CGFloat
) {
    let candles = layout.slice
    guard let firstCandle = candles.first, let lastCandle = candles.last else { return }

    func x(for time: TimeInterval) -> CGFloat? {
        guard let index = position.candleIndex(at: time, in: candles) else { return nil }
        let candle = candles[index]
        let fraction = (time - candle.time) / position.candleDuration
        return (CGFloat(index + layout.pad) + CGFloat(fraction)) * step
    }

    let entryX = x(for: position.entryTime)
    let exitX = position.exitTime.flatMap { x(for: $0) }
    let left = entryX ?? (position.entryTime < firstCandle.time ? plot.minX : plot.maxX)
    let right = exitX ?? (position.exitTime.map { $0 < firstCandle.time } == true
                         ? plot.minX : min(plot.maxX, CGFloat(layout.pad + candles.count) * step))
    var plotContext = context
    plotContext.clip(to: Path(plot))

    let levels: [(price: Double, color: Color)] = [
        (position.stop, ChartPalette.down),
        (position.target, ChartPalette.up),
        (position.entry, .primary)
    ]
    let entryY = priceY(position.entry)
    if right > left && position.entryTime < lastCandle.time + position.candleDuration {
        for level in levels.prefix(2) {
            let y = priceY(level.price)
            let rect = CGRect(x: left, y: min(entryY, y), width: right - left, height: abs(entryY - y))
            plotContext.fill(Path(rect), with: .color(level.color.opacity(0.16)))
        }
    }

    if right > left {
        for level in levels {
            let y = priceY(level.price)
            let line = Path { path in
                path.move(to: CGPoint(x: left, y: y))
                path.addLine(to: CGPoint(x: right, y: y))
            }
            plotContext.stroke(line, with: .color(level.color), lineWidth: 1)
        }
    }

    func drawMarker(x: CGFloat, y: CGFloat, color: Color) {
        let dot = Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
        plotContext.fill(dot, with: .color(color))
        plotContext.stroke(dot, with: .color(ChartPalette.background), lineWidth: 1.5)
    }

    if let entryX { drawMarker(x: entryX, y: entryY, color: .primary) }
    if let exitX, let exitPrice = position.exitPrice {
        drawMarker(x: exitX, y: priceY(exitPrice), color: exitPrice == position.target ? ChartPalette.up : ChartPalette.down)
    }
}

// Drawing anchors are stored in market coordinates, not screen coordinates.
nonisolated struct DrawingAnchor: Codable {
    let time: Double
    let price: Double
}

nonisolated enum DrawingTool: String, Codable, CaseIterable {
    case pan, trend, horizontal, fibonacci, fibonacciExtension

    var title: String {
        switch self {
        case .pan: return "جابجایی"
        case .trend: return "خط روند"
        case .horizontal: return "خط افقی"
        case .fibonacci: return "فیبوناچی اصلاحی"
        case .fibonacciExtension: return "فیبوناچی گسترشی"
        }
    }
}

nonisolated struct ChartDrawing: Codable, Identifiable {
    var id = UUID()
    let tool: DrawingTool
    let first: DrawingAnchor
    let second: DrawingAnchor
}

// MARK: - Interactive Candle Chart (pinch zoom + pan)

struct CandleChartCanvas: View {
    let candles: [Candle]
    let interval: String
    let symbol: String
    var overlay: ChartOverlay?
    var position: ForwardChartPosition? = nil
    var focusTime: TimeInterval? = nil
    var analysis: AnalysisGeometry? = nil

    @State private var framedAnalysis = false
    @State private var drawings: [ChartDrawing] = []
    @State private var selectedTool: DrawingTool = .pan
    @State private var firstAnchor: DrawingAnchor?
    private let trailingSlots = 15

    @State private var visibleCount: Double = 70
    @State private var pinchBase: Double?
    @State private var scrollBack: Double = 0
    @State private var dragBase: Double?
    @State private var priceScale: Double = 1
    @State private var priceScaleBase: Double?
    @State private var timeScaleBase: Double?
    @State private var activeDrag: ChartDragMode?

    private enum ChartDragMode {
        case pan, drawing, priceAxis, timeAxis, ignored
    }

    private func dragMode(at point: CGPoint, size: CGSize) -> ChartDragMode {
        if point.y >= size.height - 20 {
            return point.x < size.width - 64 ? .timeAxis : .ignored
        }
        if point.x >= size.width - 64 { return .priceAxis }
        return selectedTool == .pan ? .pan : .drawing
    }

    var body: some View {
        GeometryReader { geo in
            let layout = makeLayout()
            Canvas { ctx, size in
                if let layout {
                    drawCandleChart(&ctx, size: size, layout: layout)
                    drawAnnotations(&ctx, size: size, layout: layout)
                }
            }
            .accessibilityHidden(position != nil)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: selectedTool == .pan ? 4 : 0)
                    .onChanged { value in
                        let mode = activeDrag ?? dragMode(at: value.startLocation, size: geo.size)
                        if activeDrag == nil { activeDrag = mode }
                        switch mode {
                        case .priceAxis:
                            let base = priceScaleBase ?? priceScale
                            priceScaleBase = base
                            priceScale = min(max(base * exp(Double(value.translation.height) / 180), 0.2), 5)
                        case .timeAxis:
                            let base = timeScaleBase ?? visibleCount
                            timeScaleBase = base
                            let updated = min(max(base * exp(Double(value.translation.width) / 180), 15), 400).rounded()
                            if visibleCount != updated { visibleCount = updated }
                        case .pan:
                            let base = dragBase ?? scrollBack
                            dragBase = base
                            let slots = min(max(visibleCount, 15), 400) + Double(trailingSlots)
                            let step = max(1, (geo.size.width - 64) / CGFloat(slots))
                            let proposed = base + Double(value.translation.width / step)
                            let updated = min(max(proposed, 0), Double(max(0, candles.count - 10))).rounded()
                            if scrollBack != updated { scrollBack = updated }
                        case .drawing, .ignored:
                            break
                        }
                    }
                    .onEnded { value in
                        let mode = activeDrag ?? dragMode(at: value.startLocation, size: geo.size)
                        if mode == .drawing, let layout {
                            addAnchor(at: value.location, size: geo.size, layout: layout)
                        }
                        activeDrag = nil
                        dragBase = nil
                        priceScaleBase = nil
                        timeScaleBase = nil
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        let base = pinchBase ?? visibleCount
                        pinchBase = base
                        let updated = min(max(base / Double(value.magnification), 15), 400).rounded()
                        if visibleCount != updated { visibleCount = updated }
                    }
                    .onEnded { _ in pinchBase = nil }
            )
            .overlay(alignment: .bottomLeading) {
                if position == nil {
                    drawingControls
                        .padding(8)
                }
            }
            .onAppear {
                if position == nil { loadDrawings() }
                if let focusTime, let index = candles.lastIndex(where: { $0.time <= focusTime }) {
                    scrollBack = Double(max(0, candles.count - min(candles.count, index + 35)))
                }
            }
            .onChange(of: analysis?.viewport?.fromTime, initial: true) {
                guard !framedAnalysis, let viewport = analysis?.viewport else { return }
                visibleCount = Double(min(400, max(15, viewport.visibleBarCount ?? 70)))
                framedAnalysis = true
            }
            .onChange(of: symbol) { if position == nil { loadDrawings() } }
            .onChange(of: selectedTool) { firstAnchor = nil }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    zoomButton("plus.magnifyingglass") { visibleCount = max(15, visibleCount * 0.7) }
                    zoomButton("minus.magnifyingglass") { visibleCount = min(400, visibleCount * 1.4) }
                    if abs(priceScale - 1) > 0.01 {
                        zoomButton("arrow.up.left.and.arrow.down.right") { priceScale = 1 }
                    }
                    if scrollBack > 0.5 {
                        zoomButton("forward.end.fill") { scrollBack = 0 }
                    }
                }
                .padding(8)
            }
        }
    }

    private var storageKey: String { "chart_drawings_v1_" + symbol.uppercased() }

    private var drawingControls: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(DrawingTool.allCases.filter { $0 != .fibonacciExtension }, id: \.self) { tool in
                    Button(tool.title) { selectedTool = tool }
                }
            } label: {
                Label(selectedTool.title, systemImage: "pencil.tip.crop.circle")
            }
            if selectedTool != .pan {
                Text(firstAnchor == nil ? "نقطه اول" : "نقطه دوم")
            }
            if !drawings.isEmpty {
                Button("حذف آخرین رسم", systemImage: "arrow.uturn.backward") {
                    drawings.removeLast()
                    saveDrawings()
                }
                .labelStyle(.iconOnly)
            }
        }
        .font(.caption)
        .foregroundStyle(.white)
        .padding(8)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func loadDrawings() {
        firstAnchor = nil
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode([ChartDrawing].self, from: data) else {
            drawings = []
            return
        }
        drawings = saved
    }

    private func saveDrawings() {
        guard let data = try? JSONEncoder().encode(drawings) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    private func addAnchor(at point: CGPoint, size: CGSize, layout: ChartLayout) {
        let plotWidth = size.width - 64
        let plotHeight = size.height - 20
        guard plotWidth > 0, plotHeight > 0, point.x >= 0, point.x <= plotWidth,
              point.y >= 0, point.y <= plotHeight else { return }
        let step = plotWidth / CGFloat(layout.slots)
        let index = Int((point.x / step - CGFloat(layout.pad)).rounded(.down))
        guard layout.slice.indices.contains(index) else { return }
        let price = layout.hi - Double(point.y / plotHeight) * (layout.hi - layout.lo)
        let anchor = DrawingAnchor(time: layout.slice[index].time, price: price)
        if selectedTool == .horizontal {
            drawings.append(ChartDrawing(tool: selectedTool, first: anchor, second: anchor))
            saveDrawings()
        } else if let firstAnchor {
            drawings.append(ChartDrawing(tool: selectedTool, first: firstAnchor, second: anchor))
            self.firstAnchor = nil
            saveDrawings()
        } else {
            firstAnchor = anchor
        }
    }

    private func drawAnnotations(_ context: inout GraphicsContext, size: CGSize, layout: ChartLayout) {
        let width = size.width - 64
        let height = size.height - 20
        guard width > 0, height > 0, let first = layout.slice.first,
              let last = layout.slice.last, layout.slice.count > 1 else { return }
        // Map actual candle times, including market closures, to their plotted slots.
        let step = width / CGFloat(layout.slots)
        func x(_ time: Double) -> CGFloat {
            let slice = layout.slice
            var lower = 0
            var upper = slice.count - 1
            while upper - lower > 1 {
                let middle = (lower + upper) / 2
                if slice[middle].time <= time { lower = middle } else { upper = middle }
            }
            if time <= first.time { lower = 0; upper = 1 }
            if time >= last.time { lower = slice.count - 2; upper = slice.count - 1 }
            let duration = slice[upper].time - slice[lower].time
            guard duration > 0 else { return 0 }
            let index = Double(lower) + (time - slice[lower].time) / duration
            return (CGFloat(index) + CGFloat(layout.pad) + 0.5) * step
        }
        func y(_ price: Double) -> CGFloat {
            height * CGFloat(1 - (price - layout.lo) / (layout.hi - layout.lo))
        }
        var clipped = context
        clipped.clip(to: Path(CGRect(x: 0, y: 0, width: width, height: height)))
        for drawing in drawings {
            let a = drawing.first
            let b = drawing.second
            switch drawing.tool {
            case .pan: break
            case .horizontal:
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y(a.price)))
                line.addLine(to: CGPoint(x: width, y: y(a.price)))
                clipped.stroke(line, with: .color(.cyan), lineWidth: 1)
            case .trend:
                var line = Path()
                line.move(to: CGPoint(x: x(a.time), y: y(a.price)))
                line.addLine(to: CGPoint(x: x(b.time), y: y(b.price)))
                clipped.stroke(line, with: .color(.cyan), lineWidth: 1.5)
            case .fibonacci, .fibonacciExtension:
                let left = min(x(a.time), x(b.time))
                let right = max(x(a.time), x(b.time))
                let levels = drawing.tool == .fibonacci
                    ? [0.0, 0.236, 0.382, 0.5, 0.618, 0.786, 1.0]
                    : [0.0, 1.0, 1.272, 1.618, 2.0, 2.618]
                for level in levels {
                    let price = a.price + (b.price - a.price) * level
                    let position = y(price)
                    var line = Path()
                    line.move(to: CGPoint(x: left, y: position))
                    line.addLine(to: CGPoint(x: right, y: position))
                    clipped.stroke(line, with: .color(.yellow.opacity(0.9)), lineWidth: 1)
                    clipped.draw(Text(level.formatted(.number.precision(.fractionLength(0...3)))).font(.caption2).foregroundColor(.yellow),
                                 at: CGPoint(x: left + 3, y: position - 6), anchor: .leading)
                }
            }
        }
    }

    private func zoomButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 28)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }

    private func makeLayout() -> ChartLayout? {
        guard candles.count >= 2 else { return nil }
        let visibleSlots = Int(min(max(visibleCount, 15), 400).rounded())
        let slots = visibleSlots + trailingSlots
        let maxBack = max(0, candles.count - 10)
        let back = Int(min(max(scrollBack, 0), Double(maxBack)).rounded())
        let end = candles.count - back
        let start = max(0, end - visibleSlots)
        let slice = Array(candles[start..<end])
        guard slice.count >= 2 else { return nil }

        var lo = slice[0].low
        var hi = slice[0].high
        for candle in slice.dropFirst() {
            lo = min(lo, candle.low)
            hi = max(hi, candle.high)
        }
        var range = hi - lo
        if range <= 0 { range = max(abs(hi) * 0.01, 1e-12) }

        if let o = overlay {
            let values = [o.zoneLow, o.zoneHigh, o.fib618, o.fib786].compactMap { $0 }
            let minAllowed = lo - range * 0.6
            let maxAllowed = hi + range * 0.6
            for v in values where v >= minAllowed && v <= maxAllowed {
                lo = min(lo, v)
                hi = max(hi, v)
            }
            range = max(hi - lo, 1e-12)
        }
        if let analysis {
            let values = [analysis.wave?.origin.price, analysis.wave?.extreme.price,
                          analysis.oteZone?.fib618, analysis.oteZone?.fib786].compactMap { $0 }
            for value in values where value.isFinite {
                lo = min(lo, value)
                hi = max(hi, value)
            }
            range = max(hi - lo, 1e-12)
        }
        if let position {
            lo = min(lo, position.entry, position.stop, position.target)
            hi = max(hi, position.entry, position.stop, position.target)
            range = max(hi - lo, 1e-12)
        }
        let midpoint = (lo + hi) / 2
        let halfRange = range * 0.56 * priceScale
        lo = midpoint - halfRange
        hi = midpoint + halfRange

        var labels: [ChartTimeLabel] = []
        if slice.count >= 4 {
            for k in 0..<4 {
                let idx = k * (slice.count - 1) / 3
                labels.append(ChartTimeLabel(index: idx, text: timeText(slice[idx].time)))
            }
        }

        let latest = candles[candles.count - 1]
        return ChartLayout(
            slice: slice,
            pad: max(0, visibleSlots - slice.count),
            slots: slots,
            lo: lo,
            hi: hi,
            lastPrice: latest.close,
            lastIsUp: latest.isUp,
            timeLabels: labels,
            overlay: overlay,
            position: position,
            analysis: analysis,
            intervalSeconds: intervalDuration
        )
    }

    private var intervalDuration: Double {
        switch interval.lowercased() {
        case "1m": 60
        case "5m": 300
        case "15m": 900
        case "30m": 1800
        case "1h": 3600
        case "4h": 14400
        case "1d": 86400
        default: 300
        }
    }

    private func timeText(_ t: Double) -> String {
        let date = Date(timeIntervalSince1970: t)
        let locale = Locale(identifier: "en_GB")
        switch interval {
        case "1d":
            return date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).locale(locale))
        case "4h":
            return date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(locale))
        default:
            return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(locale))
        }
    }
}

// MARK: - Live Chart Panel (header + chart + auto refresh every 5s)

struct LiveChartPanel: View {
    let baseURL: String
    let symbol: String
    let interval: String
    var overlay: ChartOverlay? = nil
    /// nil = fill all available height
    var fixedHeight: CGFloat? = 320
    var isActive = true
    var analysis: AnalysisGeometry? = nil

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var feed = CandleFeed()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            ZStack {
                ChartPalette.background
                if feed.candles.count >= 2 {
                    CandleChartCanvas(candles: feed.candles, interval: interval, symbol: symbol, overlay: overlay, analysis: analysis)
                        .id("\(symbol)|\(interval)")
                } else if let err = feed.errorMessage {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.title3)
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.caption)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.primary.opacity(0.75))
                            .padding(.horizontal, 16)
                    }
                } else {
                    ProgressView("در حال دریافت چارت...")
                        .tint(.primary)
                        .foregroundStyle(.primary.opacity(0.8))
                        .font(.caption)
                }
            }
            .frame(minHeight: fixedHeight ?? 280, maxHeight: fixedHeight ?? .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .environment(\.layoutDirection, .leftToRight)
        .onChange(of: "\(baseURL)|\(symbol)|\(interval)", initial: true) {
            feed.reset()
        }
        .task(id: "\(baseURL)|\(symbol)|\(interval)|\(isActive)|\(scenePhase == .active)") {
            guard isActive && scenePhase == .active else { return }
            while !Task.isCancelled {
                await feed.load(baseURL: baseURL, symbol: symbol, interval: interval)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Circle()
                    .fill(feed.errorMessage == nil && !feed.candles.isEmpty ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text("\(symbol) · \(chartIntervalLabel(interval))")
                    .font(.system(.caption, design: .monospaced).bold())
                Spacer()
                if let last = feed.candles.last {
                    let prev = feed.candles.count >= 2 ? feed.candles[feed.candles.count - 2].close : last.open
                    let pct = prev != 0 ? (last.close - prev) / prev * 100 : 0
                    Text("\(chartFormatPrice(last.close))  \(String(format: "%+.2f%%", pct))")
                        .font(.system(.caption, design: .monospaced).bold())
                        .foregroundStyle(pct >= 0 ? ChartPalette.up : ChartPalette.down)
                }
            }
            if let last = feed.candles.last {
                Text("O \(chartFormatPrice(last.open))  H \(chartFormatPrice(last.high))  L \(chartFormatPrice(last.low))  C \(chartFormatPrice(last.close))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
        }
    }
}

// MARK: - Charts Tab (TradingView-like)

struct ChartsTabView: View {
    @ObservedObject var vm: SignalsViewModel
    var isActive = true

    @State private var symbol: String = "BTCUSDT"
    @State private var interval: String = "1d"
    @State private var customSymbol: String = ""
    @AppStorage("chart_watchlist") private var watchlistData = "BTCUSDT,ETHUSDT,SOLUSDT,BNBUSDT,XRPUSDT,XAUUSD,EURUSD,GBPUSD,AAPL,NVDA,TSLA"
    @State private var showWatchlist = true
    @State private var editingWatchlist = false

    private let intervals: [(id: String, label: String)] = [
        ("5m", "5m"), ("15m", "15m"), ("30m", "30m"), ("4h", "4H"), ("1d", "1D")
    ]
    private var symbolOptions: [String] {
        watchlistData.split(separator: ",").map(String.init)
    }

    private func displayName(_ sym: String) -> String {
        vm.signals.first(where: { $0.symbol == sym })?.ticker ?? sym
    }

    private var activeSignal: OteSignal? {
        vm.signals.first(where: { $0.symbol == symbol && $0.timeframe == interval })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                HStack {
                    Button(showWatchlist ? "بستن فهرست نمادها" : "باز کردن فهرست نمادها") {
                        withAnimation { showWatchlist.toggle() }
                    }
                    Spacer()
                    if showWatchlist {
                        Button(editingWatchlist ? "پایان" : "ویرایش") { editingWatchlist.toggle() }
                    }
                }
                .font(.caption)

                if showWatchlist {
                HStack(spacing: 8) {
                    TextField("نماد دلخواه (مثلاً SOLUSDT یا AAPL)", text: $customSymbol)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                        .environment(\.layoutDirection, .leftToRight)
                        .onSubmit(applyCustomSymbol)
                    Button("افزودن", action: applyCustomSymbol)
                        .buttonStyle(.borderedProminent)
                        .disabled(customSymbol.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                // Symbol chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(symbolOptions, id: \.self) { sym in
                            Button {
                                if editingWatchlist {
                                    watchlistData = symbolOptions.filter { $0 != sym }.joined(separator: ",")
                                } else {
                                    symbol = sym
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(displayName(sym))
                                    if editingWatchlist { Image(systemName: "minus.circle.fill") }
                                }
                                    .font(.system(.caption, design: .monospaced).bold())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(symbol == sym ? Color.accentColor : Color.secondary.opacity(0.15))
                                    .foregroundStyle(symbol == sym ? Color.white : Color.primary)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                }

                // Timeframe picker
                Picker("تایم‌فریم", selection: $interval) {
                    ForEach(intervals, id: \.id) { item in
                        Text(item.label).tag(item.id)
                    }
                }
                .pickerStyle(.segmented)

                LiveChartPanel(
                    baseURL: vm.cleanedBaseURL,
                    symbol: symbol,
                    interval: interval,
                    overlay: activeSignal?.chartOverlay,
                    fixedHeight: nil,
                    isActive: isActive
                )

                Text(activeSignal != nil
                     ? "ناحیه رنگی = OTE سیگنال فعال · خطوط زرد = فیبو ۰.۶۱۸ و ۰.۷۸۶"
                     : "با دو انگشت زوم کن و با کشیدن، چارت را جابه‌جا کن")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
            .navigationTitle("چارت زنده")
            .navigationBarTitleDisplayMode(.inline)
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func applyCustomSymbol() {
        let cleaned = customSymbol
            .uppercased()
            .replacingOccurrences(of: "/", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "=") }) else { return }
        if !symbolOptions.contains(cleaned) {
            watchlistData = (symbolOptions + [cleaned]).joined(separator: ",")
        }
        symbol = cleaned
        customSymbol = ""
    }
}
