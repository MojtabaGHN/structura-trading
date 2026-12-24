import Foundation
import Combine
import SwiftUI

// MARK: - Defaults

nonisolated enum MarketDefaults {
    /// Same default backend as `SignalsViewModel`; override at runtime with the
    /// configured base URL via `MarketDataService.configure(baseURL:)`.
    static let baseURL = "https://remix-remix-structura-6724.ai.studio"
}

// MARK: - Provider Protocol
//
// The UI layer only talks to `MarketDataProvider`. Swap the REST implementation
// for `MockReplayMarketProvider` to run fully offline or in SwiftUI previews.

nonisolated protocol MarketDataProvider: Sendable {
    /// Historical OHLCV for a symbol/interval. `interval` uses server names
    /// (`5m`, `15m`, `30m`, `4h`, `1d` — whatever `/api/klines` supports).
    func fetchCandles(symbol: String, interval: String, limit: Int) async throws -> [MarketCandle]

    /// One-shot daily quote used to hydrate rows before live ticks arrive.
    func fetchQuote(symbol: String) async throws -> MarketQuote

    /// Long-lived stream of last prices for `symbols`.
    func tickStream(symbols: [String]) -> AsyncStream<MarketTick>
}

nonisolated enum MarketDataError: LocalizedError, Sendable {
    case invalidURL
    case unsupportedSymbol(String)
    case http(Int, String?)
    case empty(String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "آدرس سرور معتبر نیست."
        case .unsupportedSymbol(let s): return "نماد \(s) در سرور پشتیبانی نمی‌شود."
        case .http(let code, let msg): return msg?.isEmpty == false ? msg : "خطای سرور (\(code))"
        case .empty(let s): return "داده‌ای برای \(s) موجود نیست."
        case .transport(let m): return "خطای ارتباط: \(m)"
        }
    }
}

// MARK: - REST Provider (live Structura /api/klines backend)

/// Live provider backed by the existing Structura `/api/klines` endpoint.
///
/// `fetchCandles` and `fetchQuote` speak the REST contract directly. `tickStream`
/// is a lightweight adaptive poller: it reads the forming `5m` candle's close for
/// each symbol and yields it as a tick. Cadence adapts per asset class so we do
/// not hammer the server: 4s for crypto, 12s for indices/metals/forex, 60s for
/// Iran stocks. To switch to a real push feed, implement `MarketDataProvider`
/// with a WebSocket and pass it to `MarketDataService` instead.
nonisolated final class RESTMarketDataProvider: MarketDataProvider {
    let baseURL: String

    init(baseURL: String) {
        self.baseURL = baseURL
    }

    func fetchCandles(symbol: String, interval: String, limit: Int) async throws -> [MarketCandle] {
        let isIran = ChartSymbolCatalog.isIranStock(symbol)
        if !isIran && baseURL.isEmpty { throw MarketDataError.invalidURL }

        // Iran stocks have a direct free source in CandleFeed; reuse it so the
        // new module shows the same data as the rest of the app.
        if isIran,
           let direct = await CandleFeed.fetchIranCandlesDirectly(symbol: symbol, interval: interval, limit: limit > 0 ? limit : 5000),
           !direct.isEmpty {
            return direct.map { MarketCandle(time: $0.time, open: $0.open, high: $0.high, low: $0.low, close: $0.close, volume: $0.volume) }
        }

        guard var comps = URLComponents(string: baseURL + "/api/klines") else { throw MarketDataError.invalidURL }
        var queryItems = [
            URLQueryItem(name: "symbol", value: symbol),
            URLQueryItem(name: "interval", value: interval),
            URLQueryItem(name: "_t", value: String(Int64(Date().timeIntervalSince1970 * 1000)))
        ]
        // limit <= 0 requests the provider's full available history (server omits the slice).
        if limit > 0 {
            queryItems.insert(URLQueryItem(name: "limit", value: String(limit)), at: 2)
        }
        comps.queryItems = queryItems
        guard let url = comps.url else { throw MarketDataError.invalidURL }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 15
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await MarketHTTPSession.shared.data(for: req)
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch {
            throw MarketDataError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw MarketDataError.transport("پاسخ نامعتبر") }

        struct Envelope: Decodable {
            let symbol: String?
            let interval: String?
            let candles: [Candle]?
            let error: String?
        }
        let decoded = try? JSONDecoder().decode(Envelope.self, from: data)
        guard (200...299).contains(http.statusCode) else {
            if let msg = decoded?.error, msg.lowercased().contains("unsupported") {
                if msg.lowercased().contains("timeframe") {
                    throw MarketDataError.http(http.statusCode, msg)
                }
                throw MarketDataError.unsupportedSymbol(symbol)
            }
            throw MarketDataError.http(http.statusCode, decoded?.error)
        }
        if let err = decoded?.error, !err.isEmpty { throw MarketDataError.http(http.statusCode, err) }
        guard let list = decoded?.candles, !list.isEmpty else { throw MarketDataError.empty(symbol) }
        let mapped = list.map { MarketCandle(time: $0.time, open: $0.open, high: $0.high, low: $0.low, close: $0.close, volume: $0.volume) }
        return mapped.sorted { $0.time < $1.time }
    }

    func fetchQuote(symbol: String) async throws -> MarketQuote {
        let candles = try await fetchCandles(symbol: symbol, interval: "1d", limit: 8)
        guard let last = candles.last else { throw MarketDataError.empty(symbol) }
        let prev = candles.count >= 2 ? candles[candles.count - 2].close : last.open
        let change = last.close - prev
        let pct = prev != 0 ? change / prev * 100 : 0
        return MarketQuote(
            symbol: symbol,
            price: last.close,
            change: change,
            changePercent: pct,
            previousClose: prev,
            sparkline: candles.suffix(7).map(\.close),
            updatedAt: Date(timeIntervalSince1970: last.time)
        )
    }

    func tickStream(symbols: [String]) -> AsyncStream<MarketTick> {
        let provider = self
        let unique = Array(Set(symbols)).sorted()
        return AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    if unique.isEmpty {
                        try? await Task.sleep(for: .seconds(2))
                        continue
                    }
                    // Skip symbols whose market is closed (Iran stocks outside Tehran hours).
                    let active = unique.filter { sym in
                        !ChartSymbolCatalog.isIranStock(sym) || Self.isTehranMarketOpen()
                    }
                    // Bound concurrency to 4 so the poll stays light on the backend.
                    for chunkStart in stride(from: 0, to: active.count, by: 4) {
                        if Task.isCancelled { return }
                        let chunk = Array(active[chunkStart..<min(chunkStart + 4, active.count)])
                        let results: [(String, Double)] = await withTaskGroup(of: (String, Double)?.self) { group in
                            for sym in chunk {
                                group.addTask {
                                    guard let candles = try? await provider.fetchCandles(symbol: sym, interval: "5m", limit: 1),
                                          let last = candles.last else { return nil }
                                    return (sym, last.close)
                                }
                            }
                            var collected: [(String, Double)] = []
                            for await pair in group {
                                if let pair { collected.append(pair) }
                            }
                            return collected
                        }
                        if Task.isCancelled { return }
                        for (sym, price) in results {
                            continuation.yield(MarketTick(symbol: sym, price: price))
                        }
                    }
                    let hasCrypto = active.contains { s in
                        let u = s.uppercased()
                        return u.hasSuffix("USDT") || u.hasSuffix("BTC") || u.hasSuffix(".D") || u.hasPrefix("TOTAL")
                    }
                    let delay: Double = hasCrypto ? 6 : 15
                    try? await Task.sleep(for: .seconds(delay))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Tehran Stock Exchange trades Saturday–Wednesday, roughly 09:00–12:30 IRST (+03:30).
    nonisolated static func isTehranMarketOpen(now: Date = Date()) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3 * 3600 + 1800) ?? .current
        let weekday = calendar.component(.weekday, from: now) // 1 Sun ... 7 Sat
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let minutes = hour * 60 + minute
        let isWeekday = weekday != 5 && weekday != 6 // Thu(5), Fri(6) closed
        return isWeekday && minutes >= 9 * 60 && minutes <= 12 * 60 + 30
    }
}

/// Shared URLSession with sane timeouts for the market layer.
nonisolated enum MarketHTTPSession {
    static let shared: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.waitsForConnectivity = true
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()
}

// MARK: - Binance WebSocket Provider (optional real streaming for crypto)

/// Real push ticks for Binance `*USDT` symbols via the public `miniTicker` stream.
/// Non-Binance symbols (indices, metals, Iran stocks) are skipped; run it alongside
/// `RESTMarketDataProvider` or merge both streams in `MarketDataService`.
///
/// Reconnects with exponential backoff (1s → 30s).
nonisolated final class BinanceWebSocketProvider: NSObject, @unchecked Sendable {
    private let session: URLSession
    private let queue = DispatchQueue(label: "market.binance.ws")
    private var task: URLSessionWebSocketTask?
    private var streams: String = ""
    private var continuation: AsyncStream<MarketTick>.Continuation?
    private var reconnectAttempt = 0
    private var isCancelled = false

    /// Called on the main queue with the current connection state.
    var onStateChange: ((Bool) -> Void)?

    override init() {
        self.session = URLSession(configuration: .default)
        super.init()
    }

    /// Start a reconnecting tick stream for `symbols`, e.g. `["BTCUSDT", "SOLUSDT"]`.
    func tickStream(symbols: [String]) -> AsyncStream<MarketTick> {
        self.streams = symbols
            .map { $0.uppercased() }
            .filter { $0.hasSuffix("USDT") && $0.count > 4 }
            .map { String($0.dropLast(4)).lowercased() + "usdt@miniTicker" }
            .joined(separator: "/")
        return AsyncStream { continuation in
            self.continuation = continuation
            self.isCancelled = false
            self.connect()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.disconnect() }
            }
        }
    }

    private func connect() {
        queue.async { [weak self] in
            guard let self, !self.isCancelled, !self.streams.isEmpty,
                  let url = URL(string: "wss://stream.binance.com:9443/stream?streams=\(self.streams)") else { return }
            self.task?.cancel(with: .goingAway, reason: nil)
            let socket = self.session.webSocketTask(with: url)
            self.task = socket
            socket.resume()
            self.receiveLoop()
        }
    }

    private func receiveLoop() {
        task?.receive { [weak self] result in
            guard let self, !self.isCancelled else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text): self.handle(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) { self.handle(text) }
                @unknown default: break
                }
                self.reconnectAttempt = 0
                DispatchQueue.main.async { self.onStateChange?(true) }
                self.receiveLoop()
            case .failure:
                DispatchQueue.main.async { self.onStateChange?(false) }
                self.scheduleReconnect()
            }
        }
    }

    private func handle(_ text: String) {
        struct Envelope: Decodable {
            struct Payload: Decodable {
                let s: String
                let c: String
                let v: String
            }
            let data: Payload
        }
        guard let data = text.data(using: .utf8),
              let env = try? JSONDecoder().decode(Envelope.self, from: data),
              let price = Double(env.data.c) else { return }
        continuation?.yield(MarketTick(symbol: env.data.s, price: price, volume: Double(env.data.v) ?? 0))
    }

    private func scheduleReconnect() {
        guard !isCancelled else { return }
        reconnectAttempt += 1
        let delay = min(pow(2, Double(max(0, reconnectAttempt - 1))), 30)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.connect() }
    }

    private func disconnect() {
        isCancelled = true
        continuation = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }
}

// MARK: - Mock / Replay Provider (offline testing & previews)

/// Deterministic in-memory provider with a seeded random walk. No network at all.
nonisolated final class MockReplayMarketProvider: MarketDataProvider {
    private let seed: UInt64
    private let basePrices: [String: Double]
    private let speed: Double

    init(seed: UInt64 = 42, basePrices: [String: Double] = [:], speed: Double = 1.0) {
        self.seed = seed
        self.basePrices = basePrices
        self.speed = speed
    }

    private func basePrice(for symbol: String) -> Double {
        if let custom = basePrices[symbol] { return custom }
        let u = symbol.uppercased()
        if u == "BTCUSDT" { return 48000 }
        if u.hasPrefix("TOTAL") { return 1790 }
        if u.hasSuffix(".D") { return 54 }
        if u == "XAUUSD" { return 3650 }
        if u == "XAGUSD" { return 42 }
        if u == "SOLUSDT" { return 60 }
        if u == "BNBUSDT" { return 310 }
        if ChartSymbolCatalog.isIranStock(symbol) { return 6180 }
        var hash = u.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        hash ^= seed
        return 1.0 + Double(hash % 10000) / 10000.0 * 500.0
    }

    private func intervalSeconds(_ interval: String) -> Double {
        guard let unit = interval.last, let value = Double(interval.dropLast()) else { return 900 }
        switch unit {
        case "m": return value * 60
        case "h": return value * 3600
        case "d": return value * 86400
        default: return 900
        }
    }

    func fetchCandles(symbol: String, interval: String, limit: Int) async throws -> [MarketCandle] {
        let step = intervalSeconds(interval)
        let now = Date().timeIntervalSince1970
        let roundedNow = (now / step).rounded(.down) * step
        // limit <= 0 means full available history; synthesize a deep series.
        let effectiveLimit = limit > 0 ? limit : (interval == "1d" ? 1500 : 1500)
        let start = roundedNow - Double(max(effectiveLimit, 1) - 1) * step
        var state = seed ^ UInt64(truncatingIfNeeded: symbol.unicodeScalars.reduce(0) { $0 + Int($1.value) })
        func nextRandom() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53) * 2.0 - 1.0
        }
        var price = basePrice(for: symbol)
        var candles: [MarketCandle] = []
        candles.reserveCapacity(max(effectiveLimit, 1))
        let vol = max(price * 0.012, 0.0001)
        for i in 0..<max(effectiveLimit, 1) {
            let drift = nextRandom() * vol + nextRandom() * vol * 0.4
            let open = price
            let close = max(open + drift, open * 0.5)
            let spread = abs(nextRandom()) * vol
            let high = max(open, close) + spread
            let low = max(min(open, close) - spread, 0.00000001)
            candles.append(MarketCandle(
                time: start + Double(i) * step, open: open, high: high, low: low,
                close: close, volume: abs(nextRandom()) * 10000
            ))
            price = close
        }
        return candles
    }

    func fetchQuote(symbol: String) async throws -> MarketQuote {
        let candles = try await fetchCandles(symbol: symbol, interval: "1d", limit: 8)
        guard let last = candles.last else { throw MarketDataError.empty(symbol) }
        let prev = candles.count >= 2 ? candles[candles.count - 2].close : last.open
        let change = last.close - prev
        return MarketQuote(
            symbol: symbol, price: last.close, change: change,
            changePercent: prev != 0 ? change / prev * 100 : 0,
            previousClose: prev, sparkline: candles.suffix(7).map(\.close), updatedAt: Date()
        )
    }

    func tickStream(symbols: [String]) -> AsyncStream<MarketTick> {
        let speed = self.speed
        let unique = Array(Set(symbols)).sorted()
        return AsyncStream { continuation in
            let task = Task {
                var prices: [String: Double] = [:]
                for s in unique { prices[s] = self.basePrice(for: s) }
                var rng: UInt64 = self.seed &+ 7
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(Int(650 / max(speed, 0.1))))
                    guard !Task.isCancelled else { break }
                    for s in unique {
                        rng = rng &* 6364136223846793005 &+ 1442695040888963407
                        let r = Double(rng >> 11) / Double(1 << 53) * 2.0 - 1.0
                        let current = prices[s] ?? self.basePrice(for: s)
                        let next = max(current * (1 + r * 0.0006), 0.00000001)
                        prices[s] = next
                        continuation.yield(MarketTick(symbol: s, price: next, timestamp: Date()))
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: - MarketDataService (coalescing engine + per-symbol reactive cells)

/// Root object for the TradingView-style market layer.
///
/// Responsibilities:
/// 1. Owns the active `MarketDataProvider`.
/// 2. Coalesces the high-frequency tick stream: incoming ticks are written into a
///    pending dictionary and flushed at most ~12 times per second (83ms). Each
///    flushed symbol updates only its own `SymbolQuoteCell`, so a tick for BTC
///    never invalidates the whole watchlist.
/// 3. Keeps a bounded in-memory OHLCV cache keyed by `symbol|interval|limit`,
///    so switching symbols/ranges back and forth is instant and in-flight chart
///    fetches can be cancelled on rapid switches.
@MainActor
final class MarketDataService: ObservableObject {
    /// Per-symbol observable cell. Views subscribe only to the symbol they show.
    final class SymbolQuoteCell: ObservableObject {
        @Published private(set) var quote: MarketQuote?
        /// Direction of the most recent tick; views use it for the flash animation.
        @Published private(set) var lastTickDirection: Int = 0
        @Published private(set) var flashToken: Int = 0

        init(quote: MarketQuote? = nil) { self.quote = quote }

        func apply(_ newQuote: MarketQuote) {
            let oldPrice = quote?.price
            if let oldPrice, newQuote.price != oldPrice {
                lastTickDirection = newQuote.price > oldPrice ? 1 : -1
                flashToken &+= 1
            }
            quote = newQuote
        }
    }

    /// Candle fetch state for the chart; separate object so ticking prices never
    /// invalidate the chart view's tree.
    final class ChartStore: ObservableObject {
        @Published fileprivate(set) var candles: [MarketCandle] = []
        @Published fileprivate(set) var isLoading = false
        @Published fileprivate(set) var errorMessage: String?
        @Published fileprivate(set) var loadedKey: String = ""
        /// True while the visible data belongs to a previous symbol/range (skeleton shutter).
        @Published fileprivate(set) var isTransitioning = false
    }

    static let shared = MarketDataService()

    private(set) var provider: MarketDataProvider
    let chart = ChartStore()

    private var cells: [String: SymbolQuoteCell] = [:]
    private var pendingTicks: [String: MarketTick] = [:]
    private var flushTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var subscribedSymbols: Set<String> = []
    private var chartTask: Task<Void, Never>?
    private var candleCache: [String: [MarketCandle]] = [:]
    private var cacheOrder: [String] = []
    private let maxCacheEntries = 24
    private let maxCacheCount = 6000

    /// Flush cadence: ~12 fps is smooth for prices and cheap on CPU/battery.
    private let flushInterval: Duration = .milliseconds(83)

    init(provider: MarketDataProvider = RESTMarketDataProvider(baseURL: MarketDefaults.baseURL)) {
        self.provider = provider
        flushTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: self?.flushInterval ?? .milliseconds(83))
                self?.flushPendingTicks()
            }
        }
    }

    /// Point the live provider at the user's configured Structura base URL.
    /// No-op when the URL is unchanged or when a mock provider is active.
    func configure(baseURL: String) {
        let normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        if let rest = provider as? RESTMarketDataProvider, rest.baseURL == normalized { return }
        guard provider is RESTMarketDataProvider else { return }
        provider = RESTMarketDataProvider(baseURL: normalized)
        restartTickStream()
    }

    // MARK: Quotes

    /// Returns the observable cell for `symbol`, creating it eagerly on first access.
    func cell(for symbol: String) -> SymbolQuoteCell {
        let key = Self.normalize(symbol)
        if let existing = cells[key] { return existing }
        let created = SymbolQuoteCell()
        cells[key] = created
        return created
    }

    /// Seed a cell with a quote fetched from REST or the legacy quote cache.
    func seedQuote(_ quote: MarketQuote) {
        let key = Self.normalize(quote.symbol)
        let cell = cell(for: quote.symbol)
        var normalized = quote
        normalized.symbol = key
        if cell.quote?.price == quote.price, cell.quote?.updatedAt == quote.updatedAt { return }
        cell.apply(normalized)
    }

    /// Fetch a quote once (no tick) for a symbol that has no value yet.
    func hydrateQuoteIfNeeded(symbol: String) async {
        let key = Self.normalize(symbol)
        if cells[key]?.quote != nil { return }
        if let quote = try? await provider.fetchQuote(symbol: symbol) {
            seedQuote(quote)
        }
    }

    /// Kick off bounded, deduplicated quote hydration for a batch of symbols.
    /// Fetches run in chunks of at most 4 in parallel; results are persisted to a
    /// tiny JSON cache so the next launch paints prices immediately.
    func hydrateQuotes(symbols: [String]) {
        let pending = symbols
            .map(Self.normalize)
            .filter { !$0.isEmpty && cells[$0]?.quote == nil && hydrationTasks[$0] == nil }
        guard !pending.isEmpty else { return }
        let batchID = UUID()
        for key in pending { hydrationTasks[key] = Task {} }
        hydrationTasks["batch-\(batchID.uuidString)"] = Task { [weak self] in
            guard let self else { return }
            defer {
                for key in pending { self.hydrationTasks.removeValue(forKey: key) }
                self.hydrationTasks.removeValue(forKey: "batch-\(batchID.uuidString)")
            }
            for start in stride(from: 0, to: pending.count, by: maxConcurrentHydrations) {
                if Task.isCancelled { return }
                let chunk = Array(pending[start..<min(start + maxConcurrentHydrations, pending.count)])
                await withTaskGroup(of: (String, MarketQuote?).self) { group in
                    for key in chunk {
                        group.addTask { [provider = self.provider] in
                            (key, try? await provider.fetchQuote(symbol: key))
                        }
                    }
                    for await (_, quote) in group {
                        if Task.isCancelled { return }
                        if let quote { self.seedQuote(quote) }
                    }
                }
            }
            self.persistQuotes()
        }
    }

    private static var quoteCacheURL: URL {
        URL.cachesDirectory
            .appending(path: "StructuraMarket", directoryHint: .isDirectory)
            .appending(path: "quotes_v1.json")
    }

    /// Load cached quotes synchronously at launch (tiny file, keeps rows instant).
    func loadCachedQuotes() {
        guard let data = try? Data(contentsOf: Self.quoteCacheURL),
              let decoded = try? JSONDecoder().decode([String: MarketQuote].self, from: data),
              !decoded.isEmpty else { return }
        for (key, quote) in decoded where cells[key]?.quote == nil {
            seedQuote(quote)
        }
    }

    private var persistTask: Task<Void, Never>?
    private func persistQuotes() {
        persistTask?.cancel()
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            let snapshot = cells.compactMapValues(\.quote)
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            let url = Self.quoteCacheURL
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: Tick subscription

    /// Ensure the tick stream covers `symbols` (incremental: existing symbols stay subscribed).
    func subscribe(symbols: [String]) {
        let normalized = symbols.map(Self.normalize).filter { !$0.isEmpty }
        let fresh = normalized.filter { !subscribedSymbols.contains($0) }
        guard !fresh.isEmpty else { return }
        for s in fresh { subscribedSymbols.insert(s) }
        restartTickStream()
    }

    /// Replace the subscription set entirely (e.g. when the active watchlist changes).
    func setSubscription(symbols: [String]) {
        let normalized = Set(symbols.map(Self.normalize).filter { !$0.isEmpty })
        guard normalized != subscribedSymbols else { return }
        subscribedSymbols = normalized
        restartTickStream()
    }

    private func restartTickStream() {
        tickTask?.cancel()
        let symbols = Array(subscribedSymbols)
        guard !symbols.isEmpty else { return }
        let stream = provider.tickStream(symbols: symbols)
        tickTask = Task { [weak self] in
            for await tick in stream {
                if Task.isCancelled { return }
                self?.enqueue(tick)
            }
        }
    }

    private func enqueue(_ tick: MarketTick) {
        let key = Self.normalize(tick.symbol)
        // Keep only the latest tick per symbol within this flush window.
        pendingTicks[key] = tick
    }

    private func flushPendingTicks() {
        guard !pendingTicks.isEmpty else { return }
        let ticks = pendingTicks
        pendingTicks.removeAll(keepingCapacity: true)
        for (key, tick) in ticks {
            guard let cell = cells[key] else { continue }
            var next: MarketQuote
            if let current = cell.quote {
                next = current.applyingPrice(tick.price, at: tick.timestamp)
            } else {
                next = MarketQuote(symbol: key, price: tick.price, updatedAt: tick.timestamp)
            }
            next.sparkline = updatedSparkline(cell.quote?.sparkline ?? [], price: tick.price)
            cell.apply(next)
        }
    }

    private var tickHistory: [String: [Double]] = [:]
    private func updatedSparkline(_ existing: [Double], price: Double) -> [Double] {
        var series = existing
        if series.isEmpty { series = [price] }
        else { series[series.count - 1] = price }
        return series
    }

    // MARK: Chart / OHLCV

    /// Load candles for the chart, cancelling any in-flight load for a previous symbol/range.
    /// Cancellation is what keeps rapid symbol switching from flashing stale data:
    /// we mark `isTransitioning` immediately, then publish only the latest result.
    /// Resolve the server interval for a symbol/range. Iran stocks only publish
    /// daily candles, so intraday ranges fall back to `1d` instead of failing.
    nonisolated static func interval(for symbol: String, range: MarketTimeRange) -> String {
        if ChartSymbolCatalog.isIranStock(symbol) { return "1d" }
        return range.serverInterval
    }

    /// Cache key: long ranges share one full-history entry per symbol/interval.
    nonisolated static func cacheKey(symbol: String, range: MarketTimeRange) -> String {
        let normalized = normalize(symbol)
        let interval = interval(for: symbol, range: range)
        return range.wantsFullHistory ? "\(normalized)|\(interval)|full" : "\(normalized)|\(range.rawValue)"
    }

    nonisolated static func chartKey(symbol: String, range: MarketTimeRange) -> String {
        "\(normalize(symbol))|\(range.rawValue)"
    }

    func loadChart(symbol: String, range: MarketTimeRange) {
        let chartKey = Self.chartKey(symbol: symbol, range: range)
        if chart.loadedKey == chartKey, !chart.candles.isEmpty { return }

        chartTask?.cancel()
        let requestID = UUID()
        chartLoadID = requestID

        let cacheKey = Self.cacheKey(symbol: symbol, range: range)
        let interval = Self.interval(for: symbol, range: range)

        if let cached = candleCache[cacheKey], !cached.isEmpty {
            // Instant paint from memory cache; no skeleton flash for back-navigation.
            let windowed = range.wantsFullHistory ? Self.applyWindow(range, to: cached) : cached
            chart.candles = windowed
            chart.loadedKey = chartKey
            chart.errorMessage = nil
            chart.isTransitioning = false
            chart.isLoading = false
            // Refresh in background if cache is older than the staleness window.
            if let last = cached.last, Date().timeIntervalSince1970 - last.time > Self.staleness(for: range) {
                refreshInBackground(symbol: symbol, range: range, interval: interval, cacheKey: cacheKey, chartKey: chartKey)
            }
            return
        }

        chart.isTransitioning = true
        chart.isLoading = true
        chart.errorMessage = nil
        chart.candles = []

        let requestLimit = range.requestLimit
        chartTask = Task { [weak self] in
            guard let self else { return }
            do {
                let fetched = try await provider.fetchCandles(symbol: symbol, interval: interval, limit: requestLimit)
                if Task.isCancelled || chartLoadID != requestID { return }
                // Store the full fetched series so panning far back works and so
                // YTD/1Y/5Y/All share one cached download.
                let fullSeries = fetched
                store(fullSeries, for: cacheKey)
                let windowed = range.wantsFullHistory ? Self.applyWindow(range, to: fullSeries) : fullSeries
                chart.candles = windowed
                chart.loadedKey = chartKey
                chart.isTransitioning = false
                chart.isLoading = false
            } catch is CancellationError {
                return
            } catch {
                if chartLoadID != requestID { return }
                chart.isTransitioning = false
                chart.isLoading = false
                chart.errorMessage = (error as? LocalizedError)?.errorDescription ?? "خطا در دریافت داده"
            }
        }
    }

    /// Pull-to-refresh / re-tap forced reload (e.g. after a failed load).
    func reloadChart(symbol: String, range: MarketTimeRange) {
        candleCache.removeValue(forKey: Self.cacheKey(symbol: symbol, range: range))
        chart.loadedKey = ""
        loadChart(symbol: symbol, range: range)
    }

    private var chartLoadID: UUID?
    private var hydrationTasks: [String: Task<Void, Never>] = [:]
    private let maxConcurrentHydrations = 4

    private func refreshInBackground(symbol: String, range: MarketTimeRange, interval: String, cacheKey: String, chartKey: String) {
        let requestLimit = range.requestLimit
        Task { [weak self] in
            guard let self else { return }
            guard let fetched = try? await provider.fetchCandles(symbol: symbol, interval: interval, limit: requestLimit) else { return }
            store(fetched, for: cacheKey)
            let windowed = range.wantsFullHistory ? Self.applyWindow(range, to: fetched) : fetched
            if chart.loadedKey == chartKey, !chart.candles.isEmpty {
                chart.candles = windowed
            }
        }
    }

    private static func staleness(for range: MarketTimeRange) -> TimeInterval {
        switch range {
        case .oneDay, .oneWeek: return 20
        case .oneMonth, .threeMonths: return 120
        case .yearToDate, .oneYear, .fiveYears, .all: return 300
        }
    }

    private func store(_ candles: [MarketCandle], for key: String) {
        let trimmed = candles.count > maxCacheCount ? Array(candles.suffix(maxCacheCount)) : candles
        candleCache[key] = trimmed
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > maxCacheEntries {
            let oldest = cacheOrder.removeFirst()
            candleCache.removeValue(forKey: oldest)
        }
    }

    /// Trim a fetched full-history series to the requested window.
    nonisolated static func applyWindow(_ range: MarketTimeRange, to candles: [MarketCandle]) -> [MarketCandle] {
        guard let last = candles.last else { return candles }
        let now = last.time
        switch range {
        case .yearToDate:
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
            let date = Date(timeIntervalSince1970: now)
            let comps = calendar.dateComponents([.year], from: date)
            let jan1 = calendar.date(from: DateComponents(year: comps.year, month: 1, day: 1))?.timeIntervalSince1970 ?? now - 365 * 86400
            let trimmed = candles.filter { $0.time >= jan1 }
            return trimmed.isEmpty ? candles : trimmed
        case .fiveYears:
            let cutoff = now - range.windowSeconds
            let trimmed = candles.filter { $0.time >= cutoff }
            return trimmed.isEmpty ? candles : trimmed
        case .all:
            // Keep the full fetched history (e.g. 15+ years of daily candles).
            return candles
        default:
            let cutoff = now - range.windowSeconds
            let trimmed = candles.filter { $0.time >= cutoff }
            return trimmed.isEmpty ? candles : trimmed
        }
    }

    nonisolated static func normalize(_ symbol: String) -> String {
        let cleaned = symbol.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "")
        return ChartSymbolCatalog.isIranStock(cleaned) ? cleaned : cleaned.uppercased()
    }
}
