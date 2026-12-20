import SwiftUI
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
    @Published var source: String?
    @Published var lastUpdate: Date?

    func reset() {
        candles = []
        errorMessage = nil
        source = nil
        lastUpdate = nil
    }

    func load(baseURL: String, symbol: String, interval: String) async {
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
            candles = Array(list.sorted { $0.time < $1.time }.suffix(600))
            source = decoded.source
            errorMessage = nil
            lastUpdate = Date()
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            errorMessage = "خطا در دریافت چارت: \(error.localizedDescription)"
        }
    }
}

// MARK: - Drawing

nonisolated enum ChartPalette {
    static let background = Color(red: 0.075, green: 0.09, blue: 0.133)
    static let grid = Color.white.opacity(0.07)
    static let up = Color(red: 0.149, green: 0.651, blue: 0.604)
    static let down = Color(red: 0.937, green: 0.325, blue: 0.314)
    static let text = Color.white.opacity(0.55)
    static let fib = Color(red: 1.0, green: 0.76, blue: 0.2)
}

nonisolated struct ChartTimeLabel {
    let index: Int
    let text: String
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
    if let o = layout.overlay {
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
    let bodyW = max(1, step * 0.7)
    for (i, c) in layout.slice.enumerated() {
        let x = (CGFloat(i + layout.pad) + 0.5) * step
        let color = c.isUp ? ChartPalette.up : ChartPalette.down
        var wick = Path()
        wick.move(to: CGPoint(x: x, y: yPos(c.high)))
        wick.addLine(to: CGPoint(x: x, y: yPos(c.low)))
        ctx.stroke(wick, with: .color(color), lineWidth: 1)

        let yOpen = yPos(c.open)
        let yClose = yPos(c.close)
        let body = CGRect(
            x: x - bodyW / 2,
            y: min(yOpen, yClose),
            width: bodyW,
            height: max(1, abs(yOpen - yClose))
        )
        ctx.fill(Path(body), with: .color(color))
    }

    // Last price line + tag
    if layout.lastPrice >= layout.lo && layout.lastPrice <= layout.hi {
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

// MARK: - Interactive Candle Chart (pinch zoom + pan)

struct CandleChartCanvas: View {
    let candles: [Candle]
    let interval: String
    var overlay: ChartOverlay?

    @State private var visibleCount: Double = 70
    @State private var pinchBase: Double?
    @State private var scrollBack: Double = 0
    @State private var dragBase: Double?

    var body: some View {
        GeometryReader { geo in
            let layout = makeLayout()
            Canvas { ctx, size in
                if let layout {
                    drawCandleChart(&ctx, size: size, layout: layout)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        let base = dragBase ?? scrollBack
                        dragBase = base
                        let slots = min(max(visibleCount, 15), 300)
                        let step = max(1, (geo.size.width - 64) / CGFloat(slots))
                        let proposed = base + Double(value.translation.width / step)
                        scrollBack = min(max(proposed, 0), Double(max(0, candles.count - 10)))
                    }
                    .onEnded { _ in dragBase = nil }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        let base = pinchBase ?? visibleCount
                        pinchBase = base
                        visibleCount = min(max(base / Double(value.magnification), 15), 300)
                    }
                    .onEnded { _ in pinchBase = nil }
            )
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    zoomButton("plus.magnifyingglass") { visibleCount = max(15, visibleCount * 0.7) }
                    zoomButton("minus.magnifyingglass") { visibleCount = min(300, visibleCount * 1.4) }
                    if scrollBack > 0.5 {
                        zoomButton("forward.end.fill") { scrollBack = 0 }
                    }
                }
                .padding(8)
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
        let slots = Int(min(max(visibleCount, 15), 300).rounded())
        let maxBack = max(0, candles.count - 10)
        let back = Int(min(max(scrollBack, 0), Double(maxBack)).rounded())
        let end = candles.count - back
        let start = max(0, end - slots)
        let slice = Array(candles[start..<end])
        guard slice.count >= 2 else { return nil }

        var lo = slice.map(\.low).min() ?? 0
        var hi = slice.map(\.high).max() ?? 1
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
        let padding = range * 0.06
        lo -= padding
        hi += padding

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
            pad: max(0, slots - slice.count),
            slots: slots,
            lo: lo,
            hi: hi,
            lastPrice: latest.close,
            lastIsUp: latest.isUp,
            timeLabels: labels,
            overlay: overlay
        )
    }

    private func timeText(_ t: Double) -> String {
        let date = Date(timeIntervalSince1970: t)
        let locale = Locale(identifier: "en_GB")
        let day = date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).locale(locale))
        let hm = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(locale))
        switch interval {
        case "1d": return day
        case "4h": return "\(day) \(hm)"
        default: return hm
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

    @StateObject private var feed = CandleFeed()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            ZStack {
                ChartPalette.background
                if feed.candles.count >= 2 {
                    CandleChartCanvas(candles: feed.candles, interval: interval, overlay: overlay)
                        .id("\(symbol)|\(interval)")
                } else if let err = feed.errorMessage {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.title3)
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.caption)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.horizontal, 16)
                    }
                } else {
                    ProgressView("در حال دریافت چارت...")
                        .tint(.white)
                        .foregroundStyle(.white.opacity(0.8))
                        .font(.caption)
                }
            }
            .frame(minHeight: fixedHeight ?? 280, maxHeight: fixedHeight ?? .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .environment(\.layoutDirection, .leftToRight)
        .task(id: "\(baseURL)|\(symbol)|\(interval)") {
            feed.reset()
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

    @State private var symbol: String = "BTCUSDT"
    @State private var interval: String = "15m"
    @State private var customSymbol: String = ""

    private let intervals: [(id: String, label: String)] = [
        ("5m", "5m"), ("15m", "15m"), ("30m", "30m"), ("4h", "4H"), ("1d", "1D")
    ]
    private let defaultSymbols = [
        "BTCUSDT", "ETHUSDT", "SOLUSDT", "BNBUSDT", "XRPUSDT",
        "XAUUSD", "EURUSD", "GBPUSD", "AAPL", "NVDA", "TSLA"
    ]

    private var symbolOptions: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for s in vm.signals.map(\.symbol) + defaultSymbols {
            if seen.insert(s).inserted { result.append(s) }
        }
        return result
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
                // Custom symbol search
                HStack(spacing: 8) {
                    TextField("نماد دلخواه (مثلاً SOLUSDT یا AAPL)", text: $customSymbol)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                        .environment(\.layoutDirection, .leftToRight)
                        .onSubmit(applyCustomSymbol)
                    Button("نمایش", action: applyCustomSymbol)
                        .buttonStyle(.borderedProminent)
                        .disabled(customSymbol.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                // Symbol chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(symbolOptions, id: \.self) { sym in
                            Button {
                                symbol = sym
                            } label: {
                                Text(displayName(sym))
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
                    fixedHeight: nil
                )

                Text(activeSignal != nil
                     ? "ناحیه رنگی = OTE سیگنال فعال · خطوط زرد = فیبو ۰.۶۱۸ و ۰.۷۸۶"
                     : "با دو انگشت زوم کن و با کشیدن، چارت را جابه‌جا کن · به‌روزرسانی هر ۵ ثانیه")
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
        guard !cleaned.isEmpty else { return }
        symbol = cleaned
        customSymbol = ""
    }
}
