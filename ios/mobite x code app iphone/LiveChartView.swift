import SwiftUI
import CoreText
import UIKit
import WebKit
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
    if a >= 1000 && abs(value - value.rounded()) < 1e-6 {
        return value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.automatic).precision(.fractionLength(0)))
    }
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
    @Published var isDisplayingCached = false

    private struct CachedCandles: Codable {
        let candles: [Candle]
        let savedAt: Date
    }

    private static var recentCandles: [String: CachedCandles] = [:]
    private static var inFlightLoads: [String: Task<Result<[Candle], CandleLoadFailure>, Never>] = [:]
    private static var lastPrefetchAttempt: [String: Date] = [:]
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 35
        config.waitsForConnectivity = true
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private enum CandleLoadFailure: Error {
        case message(String)
        case staleCrypto
        case cancelled
    }

    private static func intervalSeconds(_ interval: String) -> TimeInterval? {
        guard let unit = interval.last, let value = Double(interval.dropLast()), value > 0 else { return nil }
        switch unit {
        case "m": return value * 60
        case "h": return value * 3600
        case "d": return value * 86400
        case "w": return value * 604800
        default: return nil
        }
    }

    private static func diskCacheURL(for cacheKey: String) -> URL {
        let safe = Data(cacheKey.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        return URL.cachesDirectory
            .appending(path: "CandleCache", directoryHint: .isDirectory)
            .appending(path: "\(safe).json")
    }

    private static func readCached(for cacheKey: String, interval: String, requiresFreshCrypto: Bool) -> CachedCandles? {
        let candidate: CachedCandles?
        if let mem = recentCandles[cacheKey] {
            candidate = mem
        } else if let data = try? Data(contentsOf: diskCacheURL(for: cacheKey)),
                  let disk = try? JSONDecoder().decode(CachedCandles.self, from: data) {
            recentCandles[cacheKey] = disk
            candidate = disk
        } else {
            candidate = nil
        }
        guard let entry = candidate, !entry.candles.isEmpty else { return nil }
        if requiresFreshCrypto, let last = entry.candles.last, let duration = intervalSeconds(interval) {
            // Allow cached display up to 15m (or 4 candles) while refreshing live in background
            let maxDisplayAge = max(duration * 4, 900)
            if Date().timeIntervalSince1970 - last.time > maxDisplayAge {
                return nil
            }
        }
        return entry
    }

    private static func writeCached(_ candles: [Candle], for cacheKey: String) {
        let entry = CachedCandles(candles: candles, savedAt: Date())
        recentCandles[cacheKey] = entry
        if recentCandles.count > 40,
           let oldest = recentCandles.min(by: { $0.value.savedAt < $1.value.savedAt })?.key {
            recentCandles.removeValue(forKey: oldest)
        }
        let url = diskCacheURL(for: cacheKey)
        guard let encoded = try? JSONEncoder().encode(entry) else { return }
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? encoded.write(to: url, options: .atomic)
        }
    }

    private static func mergeCandles(existing: [Candle], incoming: [Candle], maxCount: Int) -> [Candle] {
        guard !existing.isEmpty else {
            return incoming.count > maxCount ? Array(incoming.suffix(maxCount)) : incoming
        }
        guard let firstIncomingTime = incoming.first?.time else { return existing }
        if firstIncomingTime <= existing.first!.time && incoming.count >= existing.count {
            return incoming.count > maxCount ? Array(incoming.suffix(maxCount)) : incoming
        }
        let prefix = existing.filter { $0.time < firstIncomingTime }
        let combined = prefix + incoming
        return combined.count > maxCount ? Array(combined.suffix(maxCount)) : combined
    }

    static func prefetch(baseURL: String, symbol: String, interval: String, requiresFreshCrypto: Bool = false) async {
        guard !baseURL.isEmpty else { return }
        let cacheKey = "\(baseURL)|\(symbol)|\(interval)|false"
        let now = Date()
        if let lastAttempt = lastPrefetchAttempt[cacheKey], now.timeIntervalSince(lastAttempt) < 25 {
            return
        }
        let freshWindow: TimeInterval = interval == "1d" ? 180 : 30
        if let mem = recentCandles[cacheKey],
           now.timeIntervalSince(mem.savedAt) < freshWindow,
           mem.candles.count >= 120 {
            return
        }
        if inFlightLoads[cacheKey] != nil { return }
        lastPrefetchAttempt[cacheKey] = now
        if lastPrefetchAttempt.count > 64 {
            lastPrefetchAttempt = lastPrefetchAttempt.filter { now.timeIntervalSince($0.value) < 60 }
        }
        if case .success(let list) = await fetchSharedCandles(
            baseURL: baseURL, symbol: symbol, interval: interval,
            requestLimit: "500", cacheKey: cacheKey, requiresFreshCrypto: requiresFreshCrypto
        ), !list.isEmpty {
            let existing = recentCandles[cacheKey]?.candles ?? []
            let updated = mergeCandles(existing: existing, incoming: list, maxCount: 1500)
            writeCached(updated, for: cacheKey)
        }
    }

    private static func fetchSharedCandles(
        baseURL: String,
        symbol: String,
        interval: String,
        requestLimit: String,
        cacheKey: String,
        requiresFreshCrypto: Bool
    ) async -> Result<[Candle], CandleLoadFailure> {
        if let existingTask = inFlightLoads[cacheKey] {
            return await existingTask.value
        }
        let task = Task<Result<[Candle], CandleLoadFailure>, Never> {
            guard var comps = URLComponents(string: baseURL + "/api/klines") else {
                return .failure(.message("آدرس سرور معتبر نیست."))
            }
            comps.queryItems = [
                URLQueryItem(name: "symbol", value: symbol),
                URLQueryItem(name: "interval", value: interval),
                URLQueryItem(name: "limit", value: requestLimit),
                URLQueryItem(name: "_t", value: String(Int64(Date().timeIntervalSince1970 * 1000)))
            ]
            guard let url = comps.url else {
                return .failure(.message("آدرس سرور معتبر نیست."))
            }
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 20
            req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

            var lastError: Error?
            for attempt in 0..<2 {
                if attempt > 0 {
                    try? await Task.sleep(for: .milliseconds(500))
                    if Task.isCancelled { return .failure(.cancelled) }
                }
                do {
                    let (data, response) = try await Self.session.data(for: req)
                    if Task.isCancelled { return .failure(.cancelled) }
                    guard let http = response as? HTTPURLResponse else {
                        return .failure(.message("پاسخ سرور چارت معتبر نیست."))
                    }
                    if (502...504).contains(http.statusCode), attempt == 0 {
                        lastError = URLError(.badServerResponse)
                        continue
                    }
                    guard (200...299).contains(http.statusCode) else {
                        return .failure(.message("دریافت کندل‌ها ناموفق بود (HTTP \(http.statusCode))."))
                    }
                    let decoded = try JSONDecoder().decode(KlinesResponse.self, from: data)
                    if let err = decoded.error {
                        return .failure(.message("سرور کندل‌ها را برنگرداند: \(err)"))
                    }
                    guard (decoded.symbol == nil || decoded.symbol?.uppercased() == symbol.uppercased()),
                          (decoded.interval == nil || decoded.interval == interval) else {
                        return .failure(.message("نماد یا تایم‌فریم دادهٔ سرور با چارت مطابقت ندارد."))
                    }
                    guard let list = decoded.candles, !list.isEmpty else {
                        return .failure(.message("داده‌ای برای این نماد/تایم‌فریم نیست."))
                    }
                    let sorted = zip(list, list.dropFirst()).allSatisfy { $0.time <= $1.time }
                        ? list : list.sorted { $0.time < $1.time }
                    if requiresFreshCrypto, let last = sorted.last,
                       let duration = Self.intervalSeconds(interval),
                       Date().timeIntervalSince1970 - last.time > max(duration * 2, 300) {
                        return .failure(.staleCrypto)
                    }
                    return .success(sorted)
                } catch let urlError as URLError where urlError.code == .cancelled {
                    return .failure(.cancelled)
                } catch let urlError as URLError where attempt == 0 && (
                    urlError.code == .timedOut ||
                    urlError.code == .networkConnectionLost ||
                    urlError.code == .cannotConnectToHost ||
                    urlError.code == .notConnectedToInternet
                ) {
                    lastError = urlError
                    continue
                } catch {
                    if Task.isCancelled { return .failure(.cancelled) }
                    return .failure(.message("خطا در دریافت چارت: \(error.localizedDescription)"))
                }
            }
            return .failure(.message("خطا در دریافت چارت: \(lastError?.localizedDescription ?? "خطای شبکه")"))
        }
        inFlightLoads[cacheKey] = task
        let result = await task.value
        inFlightLoads.removeValue(forKey: cacheKey)
        return result
    }

    func reset() {
        candles = []
        errorMessage = nil
        isDisplayingCached = false
    }

    func hydrateFromCache(baseURL: String, symbol: String, interval: String, includeHistory: Bool = false, requiresFreshCrypto: Bool = false) {
        let cacheKey = "\(baseURL)|\(symbol)|\(interval)|\(includeHistory)"
        errorMessage = nil
        if let cached = Self.readCached(for: cacheKey, interval: interval, requiresFreshCrypto: requiresFreshCrypto) {
            candles = cached.candles
            isDisplayingCached = Date().timeIntervalSince(cached.savedAt) >= 6
        } else {
            candles = []
            isDisplayingCached = false
        }
    }

    func load(baseURL: String, symbol: String, interval: String, includeHistory: Bool = false, requiresFreshCrypto: Bool = false) async {
        guard !baseURL.isEmpty else {
            errorMessage = "آدرس سرور معتبر نیست."
            return
        }
        let cacheKey = "\(baseURL)|\(symbol)|\(interval)|\(includeHistory)"
        if candles.isEmpty,
           let cached = Self.readCached(for: cacheKey, interval: interval, requiresFreshCrypto: requiresFreshCrypto) {
            candles = cached.candles
            isDisplayingCached = Date().timeIntervalSince(cached.savedAt) >= 6
        }
        // Skip immediate duplicate network hit if prefetched within the last 5 seconds
        if !includeHistory,
           let mem = Self.recentCandles[cacheKey],
           Date().timeIntervalSince(mem.savedAt) < 5,
           mem.candles.count >= 120 {
            if candles != mem.candles { candles = mem.candles }
            isDisplayingCached = false
            if errorMessage != nil { errorMessage = nil }
            return
        }

        let isDeltaRefresh = !includeHistory && candles.count >= 200
        let requestLimit = includeHistory ? "1500" : (isDeltaRefresh ? "120" : "500")
        let result = await Self.fetchSharedCandles(
            baseURL: baseURL, symbol: symbol, interval: interval,
            requestLimit: requestLimit, cacheKey: cacheKey, requiresFreshCrypto: requiresFreshCrypto
        )
        if Task.isCancelled { return }
        switch result {
        case .success(let sorted):
            let updated = includeHistory
                ? sorted
                : Self.mergeCandles(existing: candles, incoming: sorted, maxCount: 1500)
            if candles != updated { candles = updated }
            Self.writeCached(updated, for: cacheKey)
            isDisplayingCached = false
            if errorMessage != nil { errorMessage = nil }
        case .failure(.staleCrypto):
            candles = []
            isDisplayingCached = false
            Self.recentCandles.removeValue(forKey: cacheKey)
            try? FileManager.default.removeItem(at: Self.diskCacheURL(for: cacheKey))
            errorMessage = "کندل‌های دریافتی قدیمی هستند؛ چارت زنده قابل نمایش نیست."
        case .failure(.message(let message)):
            errorMessage = message
        case .failure(.cancelled):
            return
        }
    }
}

struct TradeOutcomePlot: View {
    let candles: [Candle]
    let position: ForwardChartPosition
    let priceReference: String?

    private static let timeFormatter = serverChartDateFormatter("dd HH:mm")

    var body: some View {
        Canvas { context, size in
            guard let last = candles.last else { return }
            let frame = CandleChartFrame(size: size, serverStyle: true)
            let low = min(candles.map(\.low).min() ?? position.stop, position.entry, position.stop, position.target)
            let high = max(candles.map(\.high).max() ?? position.target, position.entry, position.stop, position.target)
            let margin = max((high - low) * 0.12, 1e-12)
            let labels = stride(from: 0, to: candles.count, by: max(1, candles.count / 5)).map { index in
                ChartTimeLabel(index: index, text: Self.timeFormatter.string(from: Date(timeIntervalSince1970: candles[index].time)))
            }
            let layout = ChartLayout(
                slice: candles, pad: 0, slots: candles.count + 3,
                lo: low - margin, hi: high + margin,
                lastPrice: last.close, lastIsUp: last.isUp, timeLabels: labels, overlay: nil,
                position: position, serverStyle: true, priceReference: priceReference
            )
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            context.scaleBy(x: frame.scale, y: frame.scale)
            context.translateBy(x: frame.origin.x, y: frame.origin.y / 3)
            drawCandleChart(&context, frame: frame, layout: layout)
        }
        .aspectRatio(ServerChartStyle.aspectRatio, contentMode: .fit)
    }
}

// MARK: - Drawing

nonisolated enum ChartPalette {
    static let background = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.075, green: 0.09, blue: 0.133, alpha: 1) : .systemBackground
    })
    static let grid = Color.primary.opacity(0.10)
    static let up = Color(red: 0.031, green: 0.6, blue: 0.506)
    static let down = Color(red: 0.949, green: 0.212, blue: 0.271)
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
    var isProjection = false
    var reportedExitPrice: Double? = nil
    var keepsEntryFrame = false

    func withEntryFrame(_ enabled: Bool) -> Self {
        var position = self
        position.keepsEntryFrame = enabled
        return position
    }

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
    var serverStyle = false
    var priceReference: String?

    func priceText(_ price: Double) -> String {
        guard serverStyle, let priceReference else { return chartFormatPrice(price) }
        let fraction = priceReference.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first
        let decimals = min(fraction?.prefix(while: \.isNumber).count ?? 0, 15)
        return price.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
            .grouping(decimals >= 6 ? .never : .automatic).precision(.fractionLength(decimals)))
    }
}

nonisolated enum ServerChartFonts {
    private static let filenames = ["DejaVuSansMono", "DejaVuSansMono-Bold", "NotoSans-Bold"]
    private static let available = Set(filenames.filter { name in
        guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { return false }
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    })

    static func mono(_ size: CGFloat, bold: Bool = false) -> Font {
        let name = bold ? "DejaVuSansMono-Bold" : "DejaVuSansMono"
        if available.contains(name) { return .custom(name, fixedSize: size) }
        return .system(size: size, weight: bold ? .bold : .regular, design: .monospaced)
    }

    static func heading(_ size: CGFloat) -> Font {
        if available.contains("NotoSans-Bold") { return .custom("NotoSans-Bold", fixedSize: size) }
        return .system(size: size, weight: .bold)
    }
}

nonisolated enum ServerChartStyle {
    static let aspectRatio: CGFloat = 1280.0 / 720.0
    static let up = Color(red: 0.247, green: 0.58, blue: 0.498)
    static let down = Color(red: 0.851, green: 0.263, blue: 0.29)
    static let grid = Color(red: 0.94, green: 0.96, blue: 0.98)
    static let axis = Color(red: 0.16, green: 0.21, blue: 0.29)
    static let border = Color(red: 0.89, green: 0.91, blue: 0.94)
    static let header = Color(red: 0.96, green: 0.97, blue: 0.98)
}

private nonisolated struct CandleChartFrame {
    let scale: CGFloat
    let origin: CGPoint
    let size: CGSize
    let axisWidth: CGFloat
    let axisHeight: CGFloat

    init(size: CGSize, serverStyle: Bool) {
        if serverStyle {
            scale = max(size.width / 1280, 0.001)
            origin = CGPoint(x: 16, y: 68)
            self.size = CGSize(width: 1264, height: 652)
            axisWidth = 112
            axisHeight = 32
        } else {
            scale = 1
            origin = .zero
            self.size = size
            axisWidth = 64
            axisHeight = 20
        }
    }

    var plotSize: CGSize {
        CGSize(width: max(1, size.width - axisWidth), height: max(1, size.height - axisHeight))
    }

    func local(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x / scale - origin.x, y: point.y / scale - origin.y)
    }
}

private nonisolated func drawCandleChart(_ ctx: inout GraphicsContext, frame: CandleChartFrame, layout: ChartLayout) {
    let size = frame.size
    let axisW = frame.axisWidth
    let axisH = frame.axisHeight
    let serverStyle = layout.serverStyle
    let grid = serverStyle ? ServerChartStyle.grid : ChartPalette.grid
    let up = serverStyle ? ServerChartStyle.up : ChartPalette.up
    let down = serverStyle ? ServerChartStyle.down : ChartPalette.down
    let plot = CGRect(x: 0, y: 0, width: max(1, size.width - axisW), height: max(1, size.height - axisH))
    let span = layout.hi - layout.lo
    guard span > 0 else { return }
    let mono = serverStyle ? ServerChartFonts.mono(10.5) : Font.system(size: 9, design: .monospaced)
    let axisText = serverStyle ? ServerChartStyle.axis : ChartPalette.text
    let tickCount = serverStyle ? 7 : 8

    func yPos(_ price: Double) -> CGFloat {
        plot.height * CGFloat(1 - (price - layout.lo) / span)
    }

    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(serverStyle ? .white : ChartPalette.background))

    // Horizontal grid + price axis
    for i in 0...tickCount {
        let price = layout.lo + span * Double(i) / Double(tickCount)
        let y = yPos(price)
        var line = Path()
        line.move(to: CGPoint(x: 0, y: y))
        line.addLine(to: CGPoint(x: plot.width, y: y))
        ctx.stroke(line, with: .color(grid), lineWidth: serverStyle ? 1 : 0.5)
        ctx.draw(
            Text(layout.priceText(price)).font(mono).foregroundColor(axisText),
            at: CGPoint(x: plot.width + 6, y: y),
            anchor: .leading
        )
    }

    // OTE zone + Fibonacci levels
    let gridStep = plot.width / CGFloat(max(layout.slots, 1))
    for label in layout.timeLabels {
        let gx = (CGFloat(label.index + layout.pad) + 0.5) * gridStep
        guard gx > 0, gx < plot.width else { continue }
        var line = Path()
        line.move(to: CGPoint(x: gx, y: 0))
        line.addLine(to: CGPoint(x: gx, y: plot.height))
        ctx.stroke(line, with: .color(grid.opacity(0.6)), lineWidth: serverStyle ? 1 : 0.5)
    }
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
    let bodyW = serverStyle ? min(max(2, step * 0.68), 9.5) : max(1, step * 0.7)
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
    candleContext.stroke(upWicks, with: .color(up), lineWidth: serverStyle ? 1.25 : 1)
    candleContext.stroke(downWicks, with: .color(down), lineWidth: serverStyle ? 1.25 : 1)
    candleContext.fill(upBodies, with: .color(up))
    candleContext.fill(downBodies, with: .color(down))

    if let analysis = layout.analysis {
        drawSignalAnalysis(&ctx, geometry: analysis, layout: layout, plot: plot, step: step,
                           intervalSeconds: layout.intervalSeconds, priceY: yPos, aboveCandles: true)
    }
    if let position = layout.position {
        drawForwardPosition(&ctx, position: position, layout: layout, plot: plot, step: step, axisWidth: axisW, priceY: yPos)
    }

    // Last price line + tag
    if (serverStyle || layout.position == nil || layout.analysis != nil) && layout.lastPrice >= layout.lo && layout.lastPrice <= layout.hi {
        let y = yPos(layout.lastPrice)
        let tint = layout.lastIsUp ? up : down
        var line = Path()
        line.move(to: CGPoint(x: 0, y: y))
        line.addLine(to: CGPoint(x: plot.width, y: y))
        ctx.stroke(line, with: .color(tint.opacity(0.8)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 3]))
        let tagY = serverStyle ? min(max(y, 11), plot.height - 11) : y
        let tag = CGRect(x: plot.width + (serverStyle ? 1 : 0), y: tagY - (serverStyle ? 11 : 8),
                         width: axisW - (serverStyle ? 4 : 0), height: serverStyle ? 22 : 16)
        ctx.fill(Path(roundedRect: tag, cornerRadius: serverStyle ? 3 : 0), with: .color(tint))
        ctx.draw(
            Text(layout.priceText(layout.lastPrice)).font(serverStyle ? ServerChartFonts.mono(10.5, bold: true) : mono.bold())
                .foregroundColor(.white),
            at: CGPoint(x: serverStyle ? tag.minX + 7 : tag.midX, y: tagY),
            anchor: serverStyle ? .leading : .center
        )
    }

    // Time axis
    for label in layout.timeLabels {
        let x = (CGFloat(label.index + layout.pad) + 0.5) * step
        guard x >= 24, x <= plot.width - 24 else { continue }
        ctx.draw(
            Text(label.text).font(mono).foregroundColor(axisText),
            at: CGPoint(x: x, y: plot.height + axisH / 2),
            anchor: .center
        )
    }

    // Axis borders
    var border = Path()
    border.move(to: CGPoint(x: plot.width, y: 0))
    border.addLine(to: CGPoint(x: plot.width, y: plot.height))
    border.addLine(to: CGPoint(x: 0, y: plot.height))
    ctx.stroke(border, with: .color(serverStyle ? ServerChartStyle.border : ChartPalette.grid.opacity(2)),
               lineWidth: serverStyle ? 1.5 : 0.5)
}

private nonisolated func drawForwardPosition(
    _ context: inout GraphicsContext,
    position: ForwardChartPosition,
    layout: ChartLayout,
    plot: CGRect,
    step: CGFloat,
    axisWidth: CGFloat,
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
    let exitX = position.exitTime.flatMap { position.candleIndex(at: $0, in: candles) }
        .map { (CGFloat($0 + layout.pad) + 0.5) * step }
    // The entry candle can be missing from the feed; anchor to the next available candle instead of hiding the tool.
    let anchoredX: CGFloat? = entryX ?? (position.entryTime >= firstCandle.time
        ? candles.firstIndex(where: { $0.time >= position.entryTime }).map { CGFloat($0 + layout.pad) * step }
        : nil)
    let lastVisibleEdge = min(plot.maxX, CGFloat(layout.pad + candles.count) * step)
    // A confirmation can follow the final candle in its frozen analysis.
    let entryNearSnapshotEnd = position.keepsEntryFrame && position.entryTime >= lastCandle.time
        && position.entryTime < lastCandle.time + 2 * position.candleDuration
    let left = anchoredX ?? (entryNearSnapshotEnd ? lastVisibleEdge
                             : position.entryTime < firstCandle.time ? plot.minX : plot.maxX)
    let right: CGFloat
    if position.isProjection || position.keepsEntryFrame {
        right = min(plot.maxX, max(lastVisibleEdge, left + step * 12))
    } else {
        right = exitX ?? (position.exitTime.map { $0 < firstCandle.time } == true ? plot.minX : lastVisibleEdge)
    }
    var plotContext = context
    plotContext.clip(to: Path(plot))

    let levels: [(price: Double, color: Color)] = [
        (position.stop, ChartPalette.down),
        (position.target, ChartPalette.up),
        (position.entry, .blue)
    ]
    let entryY = priceY(position.entry)
    if right > left && (position.entryTime < lastCandle.time + position.candleDuration || entryNearSnapshotEnd) {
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

    if let entryX { drawMarker(x: entryX, y: entryY, color: .blue) }
    if let exitX, let exitPrice = position.exitPrice {
        drawMarker(x: exitX, y: priceY(exitPrice), color: exitPrice == position.target ? ChartPalette.up : ChartPalette.down)
    }

    // Labels on the lines plus price tags on the axis, so entry, stop and target are identifiable.
    let isLong = position.target > position.entry
    let font = layout.serverStyle ? ServerChartFonts.mono(11, bold: true) : Font.system(size: 9, weight: .bold, design: .monospaced)
    let labels: [(price: Double, color: Color, name: String, above: Bool)] = [
        (position.target, ChartPalette.up, "TP", isLong),
        (position.stop, ChartPalette.down, "SL", !isLong),
        (position.entry, .blue, isLong ? "LONG ▲ ENTRY" : "SHORT ▼ ENTRY", true)
    ]
    for item in labels {
        let y = priceY(item.price)
        guard y >= 0, y <= plot.height else { continue }
        if right > left {
            let wasHit = position.reportedExitPrice == item.price
            if wasHit {
                let badgeText = plotContext.resolve(Text(verbatim: item.name + " HIT")
                    .font(layout.serverStyle ? ServerChartFonts.mono(14, bold: true) : font)
                    .foregroundColor(.white))
                let badgeSize = badgeText.measure(in: CGSize(width: 140, height: 25))
                let width = badgeSize.width + 12
                let height = badgeSize.height + 6
                let badgeX = max(plot.minX, min(right - width, plot.maxX - width))
                let badgeY = min(max(y - height / 2, plot.minY), plot.maxY - height)
                let badge = CGRect(x: badgeX, y: badgeY, width: width, height: height)
                plotContext.fill(Path(roundedRect: badge, cornerRadius: 4), with: .color(item.color))
                plotContext.draw(badgeText, at: CGPoint(x: badge.midX, y: badge.midY))
            } else {
                let x = min(max(left, plot.minX) + 6, plot.maxX - (layout.serverStyle ? 115 : 75))
                plotContext.draw(Text(item.name).font(font).foregroundColor(item.color),
                                 at: CGPoint(x: max(plot.minX, x), y: y + (item.above ? -7 : 7)), anchor: .leading)
            }
        }
        // Position labels stay on the plot so the original price tags remain unobstructed.
        if layout.serverStyle { continue }
        let tag = CGRect(x: plot.maxX, y: y - 8, width: axisWidth, height: 16)
        context.fill(Path(tag), with: .color(item.color))
        context.draw(Text(chartFormatPrice(item.price)).font(.system(size: 9, design: .monospaced)).foregroundColor(.white),
                     at: CGPoint(x: plot.maxX + axisWidth / 2, y: y), anchor: .center)
    }
}

// Drawing anchors are stored in market coordinates, not screen coordinates.
nonisolated struct DrawingAnchor: Codable {
    let time: Double
    let price: Double
}

nonisolated enum DrawingTool: String, Codable, CaseIterable {
    case pan, trend, horizontal, vertical, rectangle, fibonacci, fibonacciExtension

    var title: LocalizedStringResource {
        switch self {
        case .pan: return "جابجایی"
        case .trend: return "خط روند"
        case .horizontal: return "خط افقی"
        case .vertical: return "خط عمودی"
        case .rectangle: return "مستطیل"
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
    /// The signals screen frames the server viewport; the forward chart frames the trade time instead.
    var framesAnalysisViewport = true
    var drawingContext: String? = nil
    var snapshotEndTime: Double? = nil
    var wideServerViewport = false
    var serverHeader: ServerTradeChartHeader? = nil
    var latestCandles: [Candle]? = nil
    var initialVisibleBars: Int? = nil
    var synchronizedVisibleBars: Binding<Double>? = nil

    private var serverStyle: Bool { serverHeader != nil }

    @State private var viewportAdjusted = false
    @State private var isBrowsingTime = false
    @State private var followsLatest = false
    @State private var showsLatestCandles = false

    private var chartCandles: [Candle] {
        showsLatestCandles ? latestCandles ?? candles : candles
    }
    @State private var drawings: [ChartDrawing] = []
    @State private var selectedTool: DrawingTool = .pan
    @State private var firstAnchor: DrawingAnchor?
    private var trailingSlots: Int {
        guard serverStyle else { return 15 }
        if initialVisibleBars != nil { return 14 }
        if wideServerViewport, analysis?.viewport?.zoom != "out" { return 24 }
        return min(50, max(0, analysis?.viewport?.rightPadBars ?? 14))
    }

    @State private var visibleCount: Double = 70
    @State private var pinchBase: Double?
    @State private var scrollBack: Double = 0
    @State private var dragBase: Double?
    @State private var priceScale: Double = 1
    @State private var priceScaleBase: Double?
    @State private var priceOffset: Double = 0
    @State private var priceOffsetBase: Double?
    @State private var dragSpanBase: Double?
    @State private var timeScaleBase: Double?
    @State private var activeDrag: ChartDragMode?
    @State private var longPressCrosshairActive = false
    @State private var crosshairEnabled = false
    @State private var crosshairLocation: CGPoint?

    private enum ChartDragMode {
        case pan, drawing, priceAxis, timeAxis, crosshair, ignored
    }

    private func dragMode(at point: CGPoint, frame: CandleChartFrame) -> ChartDragMode {
        let location = frame.local(point)
        guard location.x >= 0, location.y >= 0 else { return .ignored }
        if location.y >= frame.plotSize.height {
            return location.x < frame.plotSize.width ? .timeAxis : .ignored
        }
        if location.x >= frame.plotSize.width { return .priceAxis }
        if crosshairEnabled { return .crosshair }
        return selectedTool == .pan ? .pan : .drawing
    }

    private func crosshairSnapshot(layout: ChartLayout, frame: CandleChartFrame) -> (candle: Candle, x: CGFloat, y: CGFloat, price: Double, timeText: String)? {
        guard let loc = crosshairLocation else { return nil }
        let plot = frame.plotSize
        guard plot.width > 0, plot.height > 0, !layout.slice.isEmpty else { return nil }
        let clampedX = min(max(loc.x, 0), plot.width)
        let clampedY = min(max(loc.y, 0), plot.height)
        let step = plot.width / CGFloat(max(layout.slots, 1))
        let rawIndex = Int((clampedX / step - CGFloat(layout.pad)).rounded(.down))
        let index = min(max(rawIndex, 0), layout.slice.count - 1)
        let candle = layout.slice[index]
        let snappedX = (CGFloat(index + layout.pad) + 0.5) * step
        let span = max(layout.hi - layout.lo, 1e-12)
        let price = layout.hi - Double(clampedY / plot.height) * span
        return (candle, min(max(snappedX, 0), plot.width), clampedY, price, timeText(candle.time))
    }

    var body: some View {
        if serverStyle {
            VStack(spacing: 8) {
                chartCanvas
                    .aspectRatio(ServerChartStyle.aspectRatio, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 12))
                if drawingContext != nil { historyControls }
                HStack(spacing: 8) {
                    zoomControls
                    Spacer(minLength: 0)
                    drawingControls
                }
            }
        } else {
            chartCanvas
        }
    }

    private var chartCanvas: some View {
        GeometryReader { geo in
            let layout = makeLayout()
            let frame = CandleChartFrame(size: geo.size, serverStyle: serverStyle)
            let snap = layout.flatMap { crosshairSnapshot(layout: $0, frame: frame) }
            Canvas { ctx, _ in
                guard let layout else { return }
                ctx.scaleBy(x: frame.scale, y: frame.scale)
                if let serverHeader {
                    serverHeader.draw(in: &ctx, layout: layout)
                }
                ctx.translateBy(x: frame.origin.x, y: frame.origin.y)
                drawCandleChart(&ctx, frame: frame, layout: layout)
                drawAnnotations(&ctx, plot: frame.plotSize, layout: layout)
                if let snap {
                    drawCrosshair(&ctx, snap: snap, frame: frame, layout: layout)
                }
            }
            .accessibilityHidden(position != nil)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                crosshairLocation = nil
                crosshairEnabled = false
                withAnimation(.easeOut(duration: 0.2)) {
                    resetViewport()
                }
            }
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.35)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .onChanged { value in
                        switch value {
                        case .second(true, let drag):
                            longPressCrosshairActive = true
                            if let drag {
                                let local = frame.local(drag.location)
                                crosshairLocation = CGPoint(
                                    x: min(max(local.x, 0), frame.plotSize.width),
                                    y: min(max(local.y, 0), frame.plotSize.height)
                                )
                            }
                        default:
                            break
                        }
                    }
                    .onEnded { _ in
                        longPressCrosshairActive = false
                        if !crosshairEnabled {
                            crosshairLocation = nil
                        }
                    }
            )
            .highPriorityGesture(
                DragGesture(minimumDistance: selectedTool == .pan && !crosshairEnabled ? 4 : 0)
                    .onChanged { value in
                        let mode: ChartDragMode = longPressCrosshairActive
                            ? .crosshair
                            : (activeDrag ?? dragMode(at: value.startLocation, frame: frame))
                        if activeDrag == nil && !longPressCrosshairActive {
                            activeDrag = mode
                        }
                        switch mode {
                        case .crosshair:
                            let local = frame.local(value.location)
                            crosshairLocation = CGPoint(
                                x: min(max(local.x, 0), frame.plotSize.width),
                                y: min(max(local.y, 0), frame.plotSize.height)
                            )
                        case .priceAxis:
                            viewportAdjusted = true
                            let base = priceScaleBase ?? priceScale
                            priceScaleBase = base
                            priceScale = min(max(base * exp(Double(value.translation.height) / 180), 0.2), 5)
                        case .timeAxis:
                            viewportAdjusted = true
                            let base = timeScaleBase ?? visibleCount
                            timeScaleBase = base
                            let updated = min(max(base * exp(Double(value.translation.width) / 180), 15), 1500).rounded()
                            if visibleCount != updated { visibleCount = updated }
                        case .pan:
                            viewportAdjusted = true
                            let base = dragBase ?? scrollBack
                            dragBase = base
                            let slots = Double(layout?.slots ?? (Int(visibleCount.rounded()) + trailingSlots))
                            let step = max(0.1, frame.plotSize.width * frame.scale / CGFloat(slots))
                            let proposed = base + Double(value.translation.width / step)
                            moveViewport(to: proposed)

                            let span = dragSpanBase ?? max((layout?.hi ?? 1) - (layout?.lo ?? 0), 1e-12)
                            dragSpanBase = span
                            let plotScreenHeight = max(1.0, Double(frame.plotSize.height * frame.scale))
                            let baseY = priceOffsetBase ?? priceOffset
                            priceOffsetBase = baseY
                            let deltaPrice = Double(value.translation.height) / plotScreenHeight * span
                            priceOffset = min(max(baseY + deltaPrice, -span * 4), span * 4)
                        case .drawing, .ignored:
                            break
                        }
                    }
                    .onEnded { value in
                        let mode: ChartDragMode = longPressCrosshairActive
                            ? .crosshair
                            : (activeDrag ?? dragMode(at: value.startLocation, frame: frame))
                        if mode == .drawing, let layout {
                            addAnchor(at: frame.local(value.location), plot: frame.plotSize, layout: layout)
                        }
                        activeDrag = nil
                        dragBase = nil
                        priceOffsetBase = nil
                        dragSpanBase = nil
                        priceScaleBase = nil
                        timeScaleBase = nil
                        if longPressCrosshairActive {
                            longPressCrosshairActive = false
                            if !crosshairEnabled { crosshairLocation = nil }
                        }
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        viewportAdjusted = true
                        let base = pinchBase ?? visibleCount
                        pinchBase = base
                        let updated = min(max(base / Double(value.magnification), 15), 1500).rounded()
                        if visibleCount != updated { visibleCount = updated }
                    }
                    .onEnded { _ in pinchBase = nil }
            )
            .overlay(alignment: .topLeading) {
                if let snap, let layout {
                    let c = snap.candle
                    let pct = c.open != 0 ? (c.close - c.open) / c.open * 100 : 0
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(snap.timeText)  (\(String(format: "%+.2f%%", pct)))")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(c.isUp ? ChartPalette.up : ChartPalette.down)
                        Text("O \(layout.priceText(c.open))  H \(layout.priceText(c.high))  L \(layout.priceText(c.low))  C \(layout.priceText(c.close))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .padding(6)
                    .allowsHitTesting(false)
                } else if !serverStyle {
                    zoomControls.padding(8)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if !serverStyle { drawingControls.padding(8) }
            }
            .onAppear {
                loadDrawings()
                resetViewport()
            }
            .onChange(of: analysis?.viewport?.visibleBarCount, initial: true) {
                if framesAnalysisViewport, !viewportAdjusted { resetViewport() }
            }
            .onChange(of: initialVisibleBars) {
                resetViewport()
            }
            .onChange(of: visibleCount) {
                if let synchronizedVisibleBars,
                   abs(synchronizedVisibleBars.wrappedValue - visibleCount) > 0.5 {
                    synchronizedVisibleBars.wrappedValue = visibleCount
                }
            }
            .onChange(of: synchronizedVisibleBars?.wrappedValue) {
                guard let value = synchronizedVisibleBars?.wrappedValue, value.isFinite else { return }
                let bounded = min(max(value, 15), 1500).rounded()
                if abs(visibleCount - bounded) > 0.5 {
                    viewportAdjusted = true
                    visibleCount = bounded
                }
            }
            .onChange(of: snapshotEndTime) {
                if !viewportAdjusted { resetViewport() }
            }
            .onChange(of: chartCandles.last?.time) { oldTime, _ in
                guard serverStyle, !followsLatest, scrollBack > 0 || focusTime != nil,
                      let oldTime, let index = chartCandles.lastIndex(where: { $0.time <= oldTime }) else { return }
                if viewportAdjusted {
                    scrollBack = min(maximumScrollBack, scrollBack + Double(chartCandles.count - index - 1))
                } else {
                    resetViewport()
                }
            }
            .onChange(of: storageKey) { loadDrawings() }
            .onChange(of: selectedTool) { firstAnchor = nil }
        }
    }

    private func drawCrosshair(
        _ ctx: inout GraphicsContext,
        snap: (candle: Candle, x: CGFloat, y: CGFloat, price: Double, timeText: String),
        frame: CandleChartFrame,
        layout: ChartLayout
    ) {
        let plot = frame.plotSize
        let lineColor = Color.primary.opacity(0.55)
        var vLine = Path()
        vLine.move(to: CGPoint(x: snap.x, y: 0))
        vLine.addLine(to: CGPoint(x: snap.x, y: plot.height))
        ctx.stroke(vLine, with: .color(lineColor), style: StrokeStyle(lineWidth: 0.9, dash: [3, 3]))

        var hLine = Path()
        hLine.move(to: CGPoint(x: 0, y: snap.y))
        hLine.addLine(to: CGPoint(x: plot.width, y: snap.y))
        ctx.stroke(hLine, with: .color(lineColor), style: StrokeStyle(lineWidth: 0.9, dash: [3, 3]))

        let badgeBg = Color(red: 0.22, green: 0.26, blue: 0.34)
        let priceTag = CGRect(x: plot.width, y: min(max(snap.y - 8, 0), plot.height - 16), width: frame.axisWidth, height: 16)
        ctx.fill(Path(roundedRect: priceTag, cornerRadius: 2), with: .color(badgeBg))
        ctx.draw(
            Text(layout.priceText(snap.price)).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(.white),
            at: CGPoint(x: priceTag.midX, y: priceTag.midY),
            anchor: .center
        )

        let timeW: CGFloat = 76
        let timeX = min(max(snap.x - timeW / 2, 0), max(0, plot.width - timeW))
        let timeTag = CGRect(x: timeX, y: plot.height + 1, width: timeW, height: frame.axisHeight - 2)
        ctx.fill(Path(roundedRect: timeTag, cornerRadius: 3), with: .color(badgeBg))
        ctx.draw(
            Text(snap.timeText).font(.system(size: 8.5, weight: .bold, design: .monospaced)).foregroundColor(.white),
            at: CGPoint(x: timeTag.midX, y: timeTag.midY),
            anchor: .center
        )
    }

    private var zoomControls: some View {
        HStack(spacing: 6) {
            zoomButton(crosshairEnabled ? "scope" : "plus", title: "نشانگر قیمت (Crosshair)", active: crosshairEnabled) {
                crosshairEnabled.toggle()
                if !crosshairEnabled { crosshairLocation = nil }
            }
            zoomButton("plus.magnifyingglass", title: "بزرگ‌نمایی") {
                viewportAdjusted = true
                visibleCount = max(15, visibleCount * (serverStyle ? 0.75 : 0.7))
            }
            zoomButton("minus.magnifyingglass", title: "کوچک‌نمایی") {
                viewportAdjusted = true
                visibleCount = min(1500, visibleCount * (serverStyle ? 1.32 : 1.4))
            }
            if serverStyle {
                zoomButton("arrow.counterclockwise", title: "بازنشانی نمای چارت") { resetViewport() }
            } else {
                if abs(priceScale - 1) > 0.01 || abs(priceOffset) > 1e-12 {
                    zoomButton("arrow.up.left.and.arrow.down.right", title: "بازنشانی محور قیمت") {
                        priceScale = 1
                        priceOffset = 0
                    }
                }
                if abs(scrollBack) > 0.5 {
                    zoomButton("forward.end.fill", title: "آخرین کندل") { scrollBack = 0 }
                }
            }
        }
    }

    private var historyControls: some View {
        HStack(spacing: 8) {
            Button("قدیمی‌تر", systemImage: "chevron.left") {
                moveViewport(to: scrollBack + max(5, (visibleCount / 2).rounded()))
            }
            .disabled(scrollBack >= maximumScrollBack)

            Spacer(minLength: 0)

            Button(followsLatest ? "زنده" : "آخرین کندل", systemImage: "dot.radiowaves.left.and.right") {
                showsLatestCandles = true
                isBrowsingTime = true
                viewportAdjusted = true
                followsLatest = true
                scrollBack = 0
            }
            .disabled((latestCandles ?? candles).count < 2)

            Spacer(minLength: 0)

            Button {
                moveViewport(to: max(0, scrollBack - max(5, (visibleCount / 2).rounded())))
            } label: {
                HStack(spacing: 4) {
                    Text("جدیدتر")
                    Image(systemName: "chevron.right")
                }
            }
            .disabled(abs(scrollBack) < 0.5)
        }
        .buttonStyle(.bordered)
        .font(.caption)
    }

    private var maximumScrollBack: Double {
        Double(max(0, chartCandles.count - (serverStyle ? 2 : 10)))
    }

    private func moveViewport(to barsBack: Double) {
        let updated = min(max(barsBack, -futureLimit), maximumScrollBack).rounded()
        guard scrollBack != updated else { return }
        scrollBack = updated
        if drawingContext != nil {
            viewportAdjusted = true
            isBrowsingTime = true
            followsLatest = updated == 0 && (latestCandles == nil || showsLatestCandles)
        }
    }

    private func resetViewport() {
        showsLatestCandles = false
        followsLatest = drawingContext != nil && snapshotEndTime == nil && focusTime == nil
        isBrowsingTime = false
        viewportAdjusted = false
        let viewport = framesAnalysisViewport ? analysis?.viewport : nil
        let usualCount = initialVisibleBars ?? viewport?.visibleBarCount ?? (serverStyle ? 105 : 70)
        let count = wideServerViewport && viewport?.zoom != "out" ? max(220, usualCount * 2) : usualCount
        visibleCount = Double(min(1500, max(15, count)))
        priceScale = 1
        priceOffset = 0
        scrollBack = 0
        if let snapshotEndTime, let index = chartCandles.lastIndex(where: { $0.time <= snapshotEndTime }) {
            scrollBack = Double(chartCandles.count - index - 1)
        } else if let focusTime, let index = chartCandles.lastIndex(where: { $0.time <= focusTime }) {
            let afterFocus = serverStyle ? max(8, Int(visibleCount * 0.24)) : 35
            scrollBack = Double(max(0, chartCandles.count - min(chartCandles.count, index + afterFocus)))
        }
    }

    private var storageKey: String {
        if let drawingContext { return "trade_chart_drawings_v1_" + drawingContext }
        return "chart_drawings_v1_" + symbol.uppercased()
    }

    /// How far (in candle slots) the chart can be dragged past the latest candle to reveal empty space.
    private var futureLimit: Double { min(max(visibleCount, 15), 400) * 0.5 }

    private var drawingControls: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(DrawingTool.allCases, id: \.self) { tool in
                    Button(String(localized: tool.title)) { selectedTool = tool }
                }
            } label: {
                Label { Text(selectedTool.title) } icon: { Image(systemName: "pencil.tip.crop.circle") }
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

    private func addAnchor(at point: CGPoint, plot: CGSize, layout: ChartLayout) {
        let plotWidth = plot.width
        let plotHeight = plot.height
        guard plotWidth > 0, plotHeight > 0, point.x >= 0, point.x <= plotWidth,
              point.y >= 0, point.y <= plotHeight else { return }
        let step = plotWidth / CGFloat(layout.slots)
        let index = Int((point.x / step - CGFloat(layout.pad)).rounded(.down))
        guard layout.slice.indices.contains(index) else { return }
        let price = layout.hi - Double(point.y / plotHeight) * (layout.hi - layout.lo)
        let anchor = DrawingAnchor(time: layout.slice[index].time, price: price)
        if selectedTool == .horizontal || selectedTool == .vertical {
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

    private func drawAnnotations(_ context: inout GraphicsContext, plot: CGSize, layout: ChartLayout) {
        let width = plot.width
        let height = plot.height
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
            case .vertical:
                var line = Path()
                line.move(to: CGPoint(x: x(a.time), y: 0))
                line.addLine(to: CGPoint(x: x(a.time), y: height))
                clipped.stroke(line, with: .color(.cyan), lineWidth: 1)
            case .rectangle:
                let box = CGRect(x: min(x(a.time), x(b.time)), y: min(y(a.price), y(b.price)),
                                 width: abs(x(a.time) - x(b.time)), height: abs(y(a.price) - y(b.price)))
                clipped.fill(Path(box), with: .color(.cyan.opacity(0.12)))
                clipped.stroke(Path(box), with: .color(.cyan), lineWidth: 1)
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

    private func zoomButton(_ icon: String, title: LocalizedStringKey, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? Color.white : .primary)
                .frame(width: 30, height: 28)
                .background(active ? Color.accentColor : Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func makeLayout() -> ChartLayout? {
        guard chartCandles.count >= 2 else { return nil }
        let visibleSlots = Int(min(max(visibleCount, 15), 1500).rounded())
        let back = Int(min(max(scrollBack, -futureLimit), maximumScrollBack).rounded())
        // Negative `back` drags the chart past the latest candle: the candles shift left, leaving empty space.
        let future = max(0, -back)
        let end = chartCandles.count - max(back, 0)
        let start = max(0, end - visibleSlots)
        let slice = Array(chartCandles[start..<end])
        guard slice.count >= 2 else { return nil }
        let hiddenLeft = min(future, slice.count - 2)
        let visiblePosition = position.flatMap { trade -> ForwardChartPosition? in
            guard isBrowsingTime else { return trade }
            let first = slice[hiddenLeft].time
            let last = slice[slice.count - 1].time + trade.candleDuration
            guard trade.entryTime < last, (trade.exitTime ?? .infinity) >= first else { return nil }
            return trade.withEntryFrame(false)
        }

        var lo = slice[hiddenLeft].low
        var hi = slice[hiddenLeft].high
        for candle in slice.dropFirst(hiddenLeft + 1) {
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
            let firstTime = slice[hiddenLeft].time
            let lastTime = slice[slice.count - 1].time
            var values: [Double] = []
            if let wave = analysis.wave {
                for anchor in [wave.origin, wave.extreme] where !serverStyle || (firstTime...lastTime).contains(anchor.time) {
                    values.append(anchor.price)
                }
            }
            if let zone = analysis.oteZone, !serverStyle || (zone.boxStartTime <= lastTime && (analysis.liveCandle?.time ?? zone.boxEndTime) >= firstTime) {
                values.append(contentsOf: [zone.fib618, zone.fib786])
            }
            for value in values where value.isFinite {
                lo = min(lo, value)
                hi = max(hi, value)
            }
            range = max(hi - lo, 1e-12)
        }
        if let visiblePosition {
            lo = min(lo, visiblePosition.entry, visiblePosition.stop, visiblePosition.target)
            hi = max(hi, visiblePosition.entry, visiblePosition.stop, visiblePosition.target)
            range = max(hi - lo, 1e-12)
        }
        let viewport = analysis?.viewport
        if serverStyle, !viewportAdjusted, position == nil, future == 0,
           !wideServerViewport || viewport?.zoom == "out",
           viewport?.fromTime == slice.first?.time, viewport?.toTime == slice.last?.time,
           let low = viewport?.paddedMinPrice, let high = viewport?.paddedMaxPrice,
           low.isFinite, high.isFinite, high > low {
            lo = low
            hi = high
        } else {
            let midpoint = (lo + hi) / 2
            let serverPadding = min(0.5, max(0, viewport?.yPaddingRatio ?? 0.12))
            let halfRange = range * (serverStyle ? 0.5 + serverPadding : 0.56) * priceScale
            lo = midpoint - halfRange + priceOffset
            hi = midpoint + halfRange + priceOffset
        }

        var labels: [ChartTimeLabel] = []
        let visibleCountInSlice = slice.count - hiddenLeft
        if serverStyle, visibleCountInSlice >= 6 {
            let tickStep = max(3, Int((Double(visibleCountInSlice) / 7).rounded()))
            for index in stride(from: hiddenLeft + tickStep / 2, to: slice.count, by: tickStep) {
                labels.append(ChartTimeLabel(index: index, text: timeText(slice[index].time)))
            }
        } else if visibleCountInSlice >= 6 {
            // Evenly spaced inner labels (20%...80%) so none is clamped against the plot edge.
            for k in 1...4 {
                let idx = hiddenLeft + k * (visibleCountInSlice - 1) / 5
                labels.append(ChartTimeLabel(index: idx, text: timeText(slice[idx].time)))
            }
        }

        let latest = serverStyle ? slice[slice.count - 1] : chartCandles[chartCandles.count - 1]
        return ChartLayout(
            slice: slice,
            pad: (serverStyle ? 0 : max(0, visibleSlots - slice.count)) - future,
            slots: (serverStyle ? slice.count : visibleSlots) + trailingSlots,
            lo: lo,
            hi: hi,
            lastPrice: latest.close,
            lastIsUp: latest.isUp,
            timeLabels: labels,
            overlay: overlay,
            position: visiblePosition,
            analysis: analysis,
            intervalSeconds: intervalDuration,
            serverStyle: serverStyle,
            priceReference: serverHeader?.priceReference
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
        if serverStyle {
            if interval == "1d" { return Self.serverDailyFormatter.string(from: date) }
            return Self.serverIntradayFormatter.string(from: date)
        }
        let locale = Locale(identifier: "en_GB")
        switch interval {
        case "1d":
            return date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).locale(locale))
        case "4h":
            return date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(locale))
        default:
            return Self.intradayFormatter.string(from: date)
        }
    }

    private static let serverDailyFormatter = serverChartDateFormatter("MMM dd")
    private static let serverIntradayFormatter = serverChartDateFormatter("dd HH:mm")

    /// Day and time, like the server chart axis (e.g. "21 01:15").
    private static let intradayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "dd HH:mm"
        return formatter
    }()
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
    var signal: OteSignal? = nil
    var tradeLevels: TradePositionLevels? = nil
    var registeredTrade: ConfirmedTrade? = nil
    var usesServerStyle = true
    var customServerHeader: ServerTradeChartHeader? = nil
    var comparisonVisibleBars: Int? = nil
    var synchronizedVisibleBars: Binding<Double>? = nil

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var feed = CandleFeed()
    @State private var retryCount = 0

    private var position: ForwardChartPosition? {
        guard let tradeLevels, let last = feed.candles.last else { return nil }
        let duration: TimeInterval = switch interval {
        case "1m": 60
        case "15m": 900
        case "30m": 1800
        case "1h": 3600
        case "4h": 14400
        case "1d": 86400
        default: 300
        }
        return ForwardChartPosition(
            entryTime: registeredTrade?.confirmedAt.timeIntervalSince1970 ?? last.time,
            entry: tradeLevels.entry, stop: tradeLevels.stop, target: tradeLevels.target,
            exitTime: registeredTrade?.serverCandleAt?.timeIntervalSince1970,
            exitPrice: nil, candleDuration: duration, isProjection: registeredTrade == nil
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if signal == nil && customServerHeader == nil { header }
            ZStack {
                ChartPalette.background
                if feed.candles.count >= 2 {
                    CandleChartCanvas(
                        candles: feed.candles, interval: interval, symbol: symbol, overlay: overlay,
                        position: position, analysis: analysis,
                        serverHeader: customServerHeader ?? (usesServerStyle ? signal : nil).map {
                            ServerTradeChartHeader(ticker: $0.ticker, timeframe: $0.tfLabel, priceReference: $0.priceFormatted,
                                                   label: $0.label, direction: $0.direction, analysis: analysis)
                        },
                        initialVisibleBars: comparisonVisibleBars,
                        synchronizedVisibleBars: synchronizedVisibleBars
                    )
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
                        Button("تلاش دوباره") { retryCount += 1 }
                            .buttonStyle(.bordered)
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
            if feed.isDisplayingCached || (feed.errorMessage != nil && !feed.candles.isEmpty) {
                Text(feed.errorMessage == nil ? "در حال به‌روزرسانی کندل‌ها…" : "به‌روزرسانی کندل‌ها ناموفق بود؛ آخرین دادهٔ دریافت‌شده نمایش داده می‌شود.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .rightToLeft)
            }
            if let analysis, let first = feed.candles.first {
                let times = [analysis.wave?.origin.time, analysis.wave?.extreme.time,
                             analysis.triggerBreak?.startTime].compactMap { $0 }
                if let earliest = times.min(), earliest < first.time {
                    Text("بخشی از تاریخچهٔ تحلیل در کندل‌های دریافت‌شده نیست.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .environment(\.layoutDirection, .rightToLeft)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .onChange(of: "\(baseURL)|\(symbol)|\(interval)", initial: true) {
            let crypto = signal?.category == "crypto" || signal?.category == "crypto_btc"
                || (signal?.category == nil && (symbol.hasSuffix("USDT") || symbol.hasSuffix("BTC")))
            feed.hydrateFromCache(baseURL: baseURL, symbol: symbol, interval: interval, requiresFreshCrypto: crypto)
        }
        .task(id: "\(baseURL)|\(symbol)|\(interval)|\(isActive)|\(scenePhase == .active)|\(retryCount)") {
            guard isActive && scenePhase == .active else { return }
            while !Task.isCancelled {
                let crypto = signal?.category == "crypto" || signal?.category == "crypto_btc"
                    || (signal?.category == nil && (symbol.hasSuffix("USDT") || symbol.hasSuffix("BTC")))
                await feed.load(baseURL: baseURL, symbol: symbol, interval: interval, requiresFreshCrypto: crypto)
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

// MARK: - Charts Tab

struct ChartsTabView: View {
    @ObservedObject var vm: SignalsViewModel
    var isActive = true

    @AppStorage("charts_tab_native_mode") private var showNativeChart = true

    var body: some View {
        NavigationStack {
            Group {
                if showNativeChart {
                    NativeChartsView(vm: vm, tradeStore: vm.tradeStore, isActive: isActive)
                } else if let url = URL(string: vm.cleanedBaseURL) {
                    ServerLiveChart(url: url)
                        .id(url)
                } else {
                    ContentUnavailableView("آدرس چارت سرور معتبر نیست", systemImage: "chart.xyaxis.line")
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                CryptoWeekendReminder()
                    .background(.background)
            }
            .navigationTitle(showNativeChart ? "چارت زنده" : "چارت سرور (وب)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("نمای چارت", systemImage: "chart.xyaxis.line") {
                        Picker("نمای چارت", selection: $showNativeChart) {
                            Text("چارت سریع داخل اپ (پیشنهادی)").tag(true)
                            Text("چارت سرور (وب)").tag(false)
                        }
                    }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

private struct ServerLiveChart: View {
    let url: URL

    @State private var page = WebPage()
    @State private var didLoad = false
    @State private var loadFailed = false
    @State private var retryCount = 0

    var body: some View {
        WebView(page)
            .overlay {
                if loadFailed {
                    ContentUnavailableView {
                        Label("چارت سرور در دسترس نیست", systemImage: "chart.xyaxis.line")
                    } actions: {
                        Button("تلاش دوباره") { retryCount += 1 }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                } else if !didLoad {
                    ProgressView("در حال دریافت چارت…")
                        .allowsHitTesting(false)
                }
            }
            .task(id: retryCount) {
                guard !didLoad else { return }
                loadFailed = false
                do {
                    for try await _ in page.load(url) {}
                    guard !Task.isCancelled else { return }
                    didLoad = true
                } catch {
                    guard !Task.isCancelled else { return }
                    loadFailed = true
                }
            }
    }
}

private struct NativeChartsView: View {
    @ObservedObject var vm: SignalsViewModel
    @ObservedObject var tradeStore: TradeStore
    var isActive = true

    @State private var symbol: String = "BTCUSDT"
    @State private var interval: String = "1d"
    @State private var customSymbol: String = ""
    @State private var selectedSignalID: String?
    @AppStorage("chart_watchlist") private var watchlistData = "BTCUSDT,ETHUSDT,SOLUSDT,BNBUSDT,XRPUSDT,XAUUSD,EURUSD,GBPUSD,AAPL,NVDA,TSLA"
    @State private var showWatchlist = true
    @State private var editingWatchlist = false

    private let intervals: [(id: String, label: String)] = [
        ("5m", "5m"), ("15m", "15m"), ("30m", "30m"), ("4h", "4H"), ("1d", "1D")
    ]
    private let iranStockSymbols: [String] = [
        "فولاد", "فملی", "شستا", "فارس", "شبندر",
        "شپنا", "وبملت", "وتجارت", "خودرو", "خساپا"
    ]
    private var symbolOptions: [String] {
        watchlistData.split(separator: ",").map(String.init)
    }

    private func displayName(_ sym: String) -> String {
        vm.signals.first(where: { $0.symbol == sym })?.ticker ?? sym
    }

    @AppStorage("trade_rr_ratio") private var rrRatio = 1.0
    @AppStorage("trade_wave_buffer_pct") private var waveBuffer = 2.0
    @AppStorage("trade_price_buffer_pct") private var priceBuffer = 0.05

    private var positionSignals: [OteSignal] {
        vm.signals.filter { signal in
            vm.effectiveDecision(for: signal) != "reject" &&
                (tradeStore.trades.contains { $0.signalId == signal.id } ||
                 (try? TradePlan.make(signal: signal, entry: signal.price, ratio: rrRatio,
                                      waveBuffer: waveBuffer, priceBuffer: priceBuffer)) != nil)
        }
    }

    private var activeSignal: OteSignal? {
        let matches = vm.signals.filter {
            ($0.symbol == symbol || $0.ticker == symbol) && $0.timeframe == interval && vm.effectiveDecision(for: $0) != "reject"
        }
        return matches.first { $0.id == selectedSignalID } ?? matches.first
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button(showWatchlist ? "بستن فهرست نمادها" : "باز کردن فهرست نمادها") {
                    withAnimation { showWatchlist.toggle() }
                }
                Spacer()
                Menu("بورس ایران", systemImage: "building.columns") {
                    ForEach(iranStockSymbols, id: \.self) { stock in
                        let liveMatch = vm.signals.first {
                            ($0.symbol == stock || $0.ticker == stock) && vm.effectiveDecision(for: $0) != "reject"
                        }
                        Button {
                            selectedSignalID = liveMatch?.id
                            symbol = liveMatch?.symbol ?? stock
                            interval = "1d"
                        } label: {
                            if let liveMatch {
                                Label("\(stock) · \(liveMatch.isBuy ? "خرید" : "فروش")",
                                      systemImage: liveMatch.isBuy ? "arrow.up.right" : "arrow.down.right")
                            } else {
                                Text(stock)
                            }
                        }
                    }
                }
                if !positionSignals.isEmpty {
                    Menu("پوزیشن سیگنال‌ها", systemImage: "chart.line.uptrend.xyaxis") {
                        ForEach(positionSignals) { signal in
                            Button {
                                selectedSignalID = signal.id
                                symbol = signal.symbol
                                interval = signal.timeframe
                            } label: {
                                Label("\(signal.ticker) · \(signal.tfLabel)", systemImage: signal.isBuy ? "arrow.up.right" : "arrow.down.right")
                            }
                        }
                    }
                }
                if showWatchlist {
                    Button(editingWatchlist ? "پایان" : "ویرایش") { editingWatchlist.toggle() }
                }
            }
            .font(.caption)

            if showWatchlist {
            if editingWatchlist {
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
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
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

            let signal = activeSignal
            let trade = tradeStore.trades.first { $0.signalId == signal?.id }
            let plan = signal.flatMap {
                try? TradePlan.make(signal: $0, entry: $0.price, ratio: rrRatio, waveBuffer: waveBuffer, priceBuffer: priceBuffer)
            }
            let levels = trade.map { TradePositionLevels(trade: $0) } ?? plan.map { TradePositionLevels(plan: $0) }

            if let levels {
                TradePositionLevelsView(levels: levels, reference: signal?.priceFormatted)
            }
            LiveChartPanel(
                baseURL: vm.cleanedBaseURL,
                symbol: symbol,
                interval: interval,
                overlay: signal?.chartOverlay,
                fixedHeight: nil,
                isActive: isActive,
                signal: signal,
                tradeLevels: levels,
                registeredTrade: trade,
                usesServerStyle: false
            )

        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private func applyCustomSymbol() {
        let cleaned = customSymbol
            .uppercased()
            .replacingOccurrences(of: "/", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "=" || $0 == ":" || $0 == "_" }) else { return }
        if !symbolOptions.contains(cleaned) {
            watchlistData = (symbolOptions + [cleaned]).joined(separator: ",")
        }
        symbol = cleaned
        if cleaned.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) }) || cleaned.hasPrefix("TSE:") {
            interval = "1d"
        }
        customSymbol = ""
    }
}
