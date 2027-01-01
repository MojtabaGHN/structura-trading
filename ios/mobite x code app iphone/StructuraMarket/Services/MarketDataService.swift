import Foundation
import Combine
import SwiftUI
import Network

extension Notification.Name {
    static let marketNetworkDidReconnect = Notification.Name("market.network.didReconnect")
}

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
/// each symbol and yields it as a tick with per-asset-class cadence:
/// ~6s for crypto/indices, ~15s for metals/forex, ~60s for Iran stocks during
/// Tehran trading hours.
nonisolated final class RESTMarketDataProvider: MarketDataProvider {
    let baseURL: String

    private static let tehranCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3 * 3600 + 1800) ?? .current
        return calendar
    }()

    private struct KlinesEnvelope: Decodable {
        let symbol: String?
        let interval: String?
        let candles: [Candle]?
        let error: String?
    }

    init(baseURL: String) {
        self.baseURL = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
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

        // For full-history requests (limit <= 0), try omitting `limit` first; if the backend
        // fails or returns a sparse default slice on daily bars, retry with explicit limit=2000.
        if limit <= 0 && interval == "1d" {
            let primary = try? await fetchRESTCandles(symbol: symbol, interval: interval, limit: 0)
            if let primary, primary.count >= 250 {
                return primary
            }
            if let fallback = try? await fetchRESTCandles(symbol: symbol, interval: interval, limit: 2000),
               fallback.count > (primary?.count ?? 0) {
                return fallback
            }
            if let primary, !primary.isEmpty {
                return primary
            }
        }
        return try await fetchRESTCandles(symbol: symbol, interval: interval, limit: limit)
    }

    private func fetchRESTCandles(symbol: String, interval: String, limit: Int) async throws -> [MarketCandle] {
        guard var comps = URLComponents(string: baseURL + "/api/klines") else { throw MarketDataError.invalidURL }
        var queryItems = [
            URLQueryItem(name: "symbol", value: symbol),
            URLQueryItem(name: "interval", value: interval)
        ]
        // limit <= 0 requests the provider's full available history (server omits the slice).
        if limit > 0 {
            queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        // Only bust caches on live/short intraday fetches; allow HTTP caching on full history.
        if limit > 0 && interval != "1d" {
            queryItems.append(URLQueryItem(name: "_t", value: String(Int64(Date().timeIntervalSince1970 * 1000))))
        }
        comps.queryItems = queryItems
        guard let url = comps.url else { throw MarketDataError.invalidURL }
        var req = URLRequest(url: url)
        req.cachePolicy = (limit <= 0 && interval == "1d") ? .useProtocolCachePolicy : .reloadIgnoringLocalCacheData
        req.timeoutInterval = 18
        if limit > 0 && interval != "1d" {
            req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        }

        let (data, response): (Data, URLResponse)
        let session = (limit == 1) ? MarketHTTPSession.tickSession : MarketHTTPSession.shared
        do {
            (data, response) = try await session.data(for: req)
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch {
            throw MarketDataError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw MarketDataError.transport("پاسخ نامعتبر") }

        let statusCode = http.statusCode
        // Decode off the main actor even when invoked from @MainActor under approachable concurrency.
        let decoded: KlinesEnvelope? = await Task.detached(priority: .userInitiated) {
            try? JSONDecoder().decode(KlinesEnvelope.self, from: data)
        }.value

        guard (200...299).contains(statusCode) else {
            if let msg = decoded?.error, msg.lowercased().contains("unsupported") {
                if msg.lowercased().contains("timeframe") {
                    throw MarketDataError.http(statusCode, msg)
                }
                throw MarketDataError.unsupportedSymbol(symbol)
            }
            throw MarketDataError.http(statusCode, decoded?.error)
        }
        if let err = decoded?.error, !err.isEmpty { throw MarketDataError.http(statusCode, err) }
        if let responseSymbol = decoded?.symbol, !responseSymbol.isEmpty,
           MarketDataService.normalize(responseSymbol) != MarketDataService.normalize(symbol) {
            throw MarketDataError.empty(symbol)
        }
        guard let list = decoded?.candles, !list.isEmpty else { throw MarketDataError.empty(symbol) }

        return await Task.detached(priority: .userInitiated) {
            var mapped: [MarketCandle] = []
            mapped.reserveCapacity(list.count)
            var isSorted = true
            var prevTime = -Double.infinity
            for c in list where !c.isEmptyTetherBar(symbol: symbol, interval: interval) {
                if c.time < prevTime { isSorted = false }
                prevTime = c.time
                mapped.append(MarketCandle(time: c.time, open: c.open, high: c.high, low: c.low, close: c.close, volume: c.volume))
            }
            let ordered = isSorted ? mapped : mapped.sorted { $0.time < $1.time }
            return MarketDataService.sanitizeCandles(ordered)
        }.value
    }

    nonisolated static func isSyntheticCryptoIndex(_ symbol: String) -> Bool {
        let u = symbol.uppercased()
        return u.hasSuffix(".D") || u.hasPrefix("TOTAL") || u == "OTHERS"
    }

    /// Reject degenerate flat index series (e.g. partial backend fallback where open==high==low==close).
    private static func isDegenerateIndexSeries(_ candles: [MarketCandle]) -> Bool {
        guard candles.count >= 2 else { return true }
        let tail = candles.suffix(min(3, candles.count))
        return tail.allSatisfy { abs($0.high - $0.low) < 1e-9 }
    }

    /// Aggregate market-cap / dominance indices cannot legitimately swing >35% in a single day.
    nonisolated static func isPlausibleIndexDailyMove(price: Double, previousClose: Double) -> Bool {
        guard price.isFinite, previousClose.isFinite, price > 0, previousClose > 0 else { return false }
        return abs(price - previousClose) / previousClose <= 0.35
    }

    /// Reject clearly corrupted/mismatched `previousClose` values (e.g. BTCUSDT +1088% from a stale bar).
    nonisolated static func isPlausibleDailyMove(for symbol: String, price: Double, previousClose: Double) -> Bool {
        guard price.isFinite, previousClose.isFinite, price > 0, previousClose > 0 else { return false }
        let ratio = abs(price - previousClose) / previousClose
        if isSyntheticCryptoIndex(symbol) { return ratio <= 0.35 }
        let upper = symbol.uppercased().replacingOccurrences(of: "/", with: "")
        if upper == "BTCUSDT" || upper == "ETHUSDT" || upper == "SOLUSDT" || upper == "BNBUSDT"
            || upper == "XRPUSDT" || upper == "ADAUSDT" || upper == "DOGEUSDT" || upper == "BCHUSDT"
            || upper.hasPrefix("XAU") || upper.hasPrefix("XAG")
            || upper == "EURUSD" || upper == "GBPUSD" || upper == "USDJPY" || upper == "USDCHF" {
            return ratio <= 0.50
        }
        return ratio <= 2.0
    }

    private static func sampleSparkline(from candles: [MarketCandle], points: Int = 7) -> [Double] {
        guard candles.count > points, points >= 2 else { return candles.map(\.close) }
        return (0..<points).map { i in
            let idx = Int((Double(i) / Double(points - 1)) * Double(candles.count - 1))
            return candles[idx].close
        }
    }

    func fetchQuote(symbol: String) async throws -> MarketQuote {
        // Synthetic crypto indices (BTC.D, USDT.D, TOTAL/TOTAL2/TOTAL3): the backend's
        // `1d` endpoint intermittently computes from a partial/corrupt coin basket
        // (causing flat bars or bogus +1000% daily deltas). Prefer a 24h `15m` window
        // that matches the live index tick basket, and guard against >35% anomalies.
        if Self.isSyntheticCryptoIndex(symbol) {
            if let intraday = try? await fetchCandles(symbol: symbol, interval: "15m", limit: 97),
               intraday.count >= 2,
               !Self.isDegenerateIndexSeries(intraday),
               let first = intraday.first,
               let last = intraday.last,
               Self.isPlausibleIndexDailyMove(price: last.close, previousClose: first.close) {
                let prev = first.close
                let change = last.close - prev
                let pct = change / prev * 100
                let now = Date()
                let barDate = Date(timeIntervalSince1970: last.time)
                let quoteTimestamp = now.timeIntervalSince(barDate) <= 6 * 3600 ? now : barDate
                return MarketQuote(
                    symbol: symbol,
                    price: last.close,
                    change: change,
                    changePercent: pct,
                    previousClose: prev,
                    sparkline: Self.sampleSparkline(from: intraday, points: 7),
                    updatedAt: quoteTimestamp
                )
            }
            let daily = try await fetchCandles(symbol: symbol, interval: "1d", limit: 8)
            guard let last = daily.last else { throw MarketDataError.empty(symbol) }
            let rawPrev = daily.count >= 2 ? daily[daily.count - 2].close : last.open
            let sane = !Self.isDegenerateIndexSeries(daily) && Self.isPlausibleIndexDailyMove(price: last.close, previousClose: rawPrev)
            let prev = sane ? rawPrev : last.close
            let change = sane ? (last.close - rawPrev) : 0
            let pct = sane ? (change / rawPrev * 100) : 0
            let now = Date()
            let barDate = Date(timeIntervalSince1970: last.time)
            let quoteTimestamp = now.timeIntervalSince(barDate) <= 48 * 3600 ? now : barDate
            return MarketQuote(
                symbol: symbol,
                price: last.close,
                change: change,
                changePercent: pct,
                previousClose: sane ? prev : nil,
                sparkline: sane ? daily.suffix(7).map(\.close) : [last.close],
                updatedAt: quoteTimestamp
            )
        }

        let candles = try await fetchCandles(symbol: symbol, interval: "1d", limit: 8)
        guard let last = candles.last, last.close.isFinite, last.close > 0 else {
            throw MarketDataError.empty(symbol)
        }
        let candidatePrev = candles.count >= 2 ? candles[candles.count - 2].close : last.open
        let prev: Double?
        if Self.isPlausibleDailyMove(for: symbol, price: last.close, previousClose: candidatePrev) {
            prev = candidatePrev
        } else if Self.isPlausibleDailyMove(for: symbol, price: last.close, previousClose: last.open) {
            prev = last.open
        } else {
            prev = nil
        }
        let change = prev.map { last.close - $0 } ?? 0
        let pct = prev.flatMap { $0 != 0 ? (last.close - $0) / $0 * 100 : nil } ?? 0
        // For the active daily bar, stamp with `Date()` rather than the bar's 00:00 UTC open time
        // so a stale cached quote from earlier today cannot overwrite this freshly fetched price.
        let now = Date()
        let barDate = Date(timeIntervalSince1970: last.time)
        let quoteTimestamp = now.timeIntervalSince(barDate) <= 48 * 3600 ? now : barDate
        return MarketQuote(
            symbol: symbol,
            price: last.close,
            change: change,
            changePercent: pct,
            previousClose: prev,
            sparkline: candles.suffix(7).map(\.close),
            updatedAt: quoteTimestamp
        )
    }

    private struct Binance24hrTicker: Decodable {
        let symbol: String
        let lastPrice: String
        let openPrice: String
        let priceChange: String
        let priceChangePercent: String
    }

    /// Batch-fetch 24hr quotes for all Binance-streamable crypto pairs in a single HTTP request.
    func fetchBinance24hrQuotes(symbols: [String]) async -> [MarketQuote] {
        var seen = Set<String>()
        let unique = symbols
            .map { $0.uppercased() }
            .filter { MarketDataService.isBinanceStreamable($0) && seen.insert($0).inserted }
        guard !unique.isEmpty,
              let jsonData = try? JSONSerialization.data(withJSONObject: unique),
              let symbolsJSON = String(data: jsonData, encoding: .utf8),
              var comps = URLComponents(string: "https://api.binance.com/api/v3/ticker/24hr") else {
            return []
        }
        comps.queryItems = [URLQueryItem(name: "symbols", value: symbolsJSON)]
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await MarketHTTPSession.tickSession.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode([Binance24hrTicker].self, from: data) else {
            return []
        }
        let now = Date()
        return decoded.compactMap { item -> MarketQuote? in
            let key = item.symbol.uppercased()
            guard let price = Double(item.lastPrice), price.isFinite, price > 0,
                  let open = Double(item.openPrice), open.isFinite, open > 0,
                  Self.isPlausibleDailyMove(for: key, price: price, previousClose: open) else { return nil }
            let change = Double(item.priceChange) ?? (price - open)
            let pct = Double(item.priceChangePercent) ?? ((price - open) / open * 100)
            return MarketQuote(
                symbol: key,
                price: price,
                change: change,
                changePercent: pct,
                previousClose: open,
                sparkline: [open, price],
                updatedAt: now
            )
        }
    }

    func tickStream(symbols: [String]) -> AsyncStream<MarketTick> {
        let provider = self
        let unique = Array(Set(symbols)).sorted()
        return AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                var lastPolledAt: [String: Date] = [:]
                while !Task.isCancelled {
                    if unique.isEmpty {
                        try? await Task.sleep(for: .seconds(2))
                        continue
                    }
                    let now = Date()
                    let tehranOpen = Self.isTehranMarketOpen(now: now)
                    // Enforce per-asset-class cadence so non-crypto symbols aren't polled every 6s.
                    let due = unique.filter { sym in
                        if ChartSymbolCatalog.isIranStock(sym) && !tehranOpen { return false }
                        let cadence = Self.pollCadence(for: sym)
                        if let last = lastPolledAt[sym], now.timeIntervalSince(last) < cadence {
                            return false
                        }
                        return true
                    }
                    if due.isEmpty {
                        try? await Task.sleep(for: .seconds(2))
                        continue
                    }
                    // Bound concurrency to 4 so the poll stays light on the backend.
                    for chunkStart in stride(from: 0, to: due.count, by: 4) {
                        if Task.isCancelled { return }
                        let chunk = Array(due[chunkStart..<min(chunkStart + 4, due.count)])
                        let pollTime = Date()
                        for sym in chunk { lastPolledAt[sym] = pollTime }
                        let results: [(String, Double)] = await withTaskGroup(of: (String, Double)?.self) { group in
                            for sym in chunk {
                                group.addTask {
                                    let interval = ChartSymbolCatalog.isIranStock(sym) ? "1d" : RESTMarketDataProvider.isSyntheticCryptoIndex(sym) ? "15m" : "5m"
                                    guard let candles = try? await provider.fetchCandles(symbol: sym, interval: interval, limit: 1),
                                          let last = candles.last else { return nil }
                                    let age = Date().timeIntervalSince1970 - last.time
                                    guard age >= 0, age < (interval == "1d" ? 86400 : interval == "15m" ? 900 : 300) else { return nil }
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
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func pollCadence(for symbol: String) -> TimeInterval {
        if ChartSymbolCatalog.isIranStock(symbol) { return 60 }
        let u = symbol.uppercased()
        if u.hasSuffix("USDT") || u.hasSuffix("BTC") || u.hasSuffix(".D") || u.hasPrefix("TOTAL") {
            return 8
        }
        return 20
    }

    /// Tehran Stock Exchange trades Saturday–Wednesday, roughly 09:00–12:30 IRST (+03:30).
    nonisolated static func isTehranMarketOpen(now: Date = Date()) -> Bool {
        let calendar = tehranCalendar
        let weekday = calendar.component(.weekday, from: now) // 1 Sun ... 7 Sat
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let minutes = hour * 60 + minute
        let isWeekday = weekday != 5 && weekday != 6 // Thu(5), Fri(6) closed
        return isWeekday && minutes >= 9 * 60 && minutes <= 12 * 60 + 30
    }
}

/// Shared URLSessions with isolated pools so background quote polls never stall chart loads.
nonisolated enum MarketHTTPSession {
    static let shared: URLSession = AppNetwork.session

    static let tickSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 4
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
    private let lock = NSLock()
    private let session: URLSession
    private let queue = DispatchQueue(label: "market.binance.ws")
    private let decoder = JSONDecoder()
    private var task: URLSessionWebSocketTask?
    private var streams: String = ""
    private var continuation: AsyncStream<MarketTick>.Continuation?
    private var reconnectAttempt = 0
    private var isCancelled = false
    private var lastReportedLive: Bool?

    private struct TickerEnvelope: Decodable {
        struct Payload: Decodable {
            let s: String
            /// `c` = miniTicker close price, `p` = aggTrade execution price.
            let c: String?
            let p: String?
            let o: String?
            let v: String?
            let q: String?
        }
        let data: Payload
    }

    /// Called on the main queue with the current connection state.
    var onStateChange: ((Bool) -> Void)?

    override init() {
        let opQueue = OperationQueue()
        opQueue.maxConcurrentOperationCount = 1
        opQueue.underlyingQueue = queue
        self.session = URLSession(configuration: .default, delegate: nil, delegateQueue: opQueue)
        super.init()
    }

    deinit {
        session.invalidateAndCancel()
    }

    /// Start a reconnecting tick stream for `symbols`, e.g. `["BTCUSDT", "SOLUSDT", "BNBBTC"]`.
    func tickStream(symbols: [String]) -> AsyncStream<MarketTick> {
        var seen = Set<String>()
        let validSymbols = symbols
            .map { $0.uppercased() }
            .filter { upper in
                guard !upper.contains("."), !upper.contains("TOTAL") else { return false }
                let validUSDT = upper.hasSuffix("USDT") && upper.count > 4
                let validBTC = upper.hasSuffix("BTC") && upper.count > 3 && upper != "BTC"
                guard validUSDT || validBTC else { return false }
                return seen.insert(upper).inserted
            }
        // Pair `@miniTicker` (24h open/change) with `@aggTrade` (sub-second real-time cents)
        // when comfortably under Binance's 1024-stream combined WebSocket limit.
        let includeAggTrade = validSymbols.count <= 200
        let nextStreams = validSymbols
            .flatMap { sym -> [String] in
                let lower = sym.lowercased()
                return includeAggTrade ? ["\(lower)@miniTicker", "\(lower)@aggTrade"] : ["\(lower)@miniTicker"]
            }
            .joined(separator: "/")

        return AsyncStream { continuation in
            let oldContinuation: AsyncStream<MarketTick>.Continuation? = lock.withLock {
                let prev = self.continuation
                self.streams = nextStreams
                self.continuation = continuation
                self.isCancelled = false
                self.reconnectAttempt = 0
                return prev
            }
            oldContinuation?.finish()
            self.connect()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.disconnect() }
            }
        }
    }

    private func connect() {
        queue.async { [weak self] in
            guard let self else { return }
            let snapshot: (cancelled: Bool, streams: String) = self.lock.withLock {
                (self.isCancelled, self.streams)
            }
            guard !snapshot.cancelled, !snapshot.streams.isEmpty,
                  let url = URL(string: "wss://stream.binance.com:9443/stream?streams=\(snapshot.streams)") else { return }
            let previousTask = self.lock.withLock { self.task }
            previousTask?.cancel(with: .goingAway, reason: nil)
            let socket = self.session.webSocketTask(with: url)
            self.lock.withLock { self.task = socket }
            socket.resume()
            self.receiveLoop(for: socket)
            self.schedulePing(for: socket)
        }
    }

    private func schedulePing(for socket: URLSessionWebSocketTask) {
        queue.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self else { return }
            let active = self.lock.withLock { !self.isCancelled && self.task === socket }
            guard active else { return }
            socket.sendPing { [weak self] error in
                guard let self else { return }
                let stillActive = self.lock.withLock { !self.isCancelled && self.task === socket }
                guard stillActive else { return }
                if error != nil {
                    let shouldNotifyDown: Bool = self.lock.withLock {
                        if self.lastReportedLive == false { return false }
                        self.lastReportedLive = false
                        return true
                    }
                    if shouldNotifyDown {
                        let callback = self.onStateChange
                        DispatchQueue.main.async { callback?(false) }
                    }
                    self.scheduleReconnect()
                } else {
                    self.schedulePing(for: socket)
                }
            }
        }
    }

    private func receiveLoop(for socket: URLSessionWebSocketTask) {
        socket.receive { [weak self] result in
            guard let self else { return }
            let active = self.lock.withLock { !self.isCancelled && self.task === socket }
            guard active else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text): self.handle(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) { self.handle(text) }
                @unknown default: break
                }
                let shouldNotifyLive: Bool = self.lock.withLock {
                    self.reconnectAttempt = 0
                    if self.lastReportedLive == true { return false }
                    self.lastReportedLive = true
                    return true
                }
                if shouldNotifyLive {
                    let callback = self.onStateChange
                    DispatchQueue.main.async { callback?(true) }
                }
                self.receiveLoop(for: socket)
            case .failure:
                let shouldNotifyDown: Bool = self.lock.withLock {
                    if self.lastReportedLive == false { return false }
                    self.lastReportedLive = false
                    return true
                }
                if shouldNotifyDown {
                    let callback = self.onStateChange
                    DispatchQueue.main.async { callback?(false) }
                }
                self.scheduleReconnect()
            }
        }
    }

    private func handle(_ text: String) {
        guard let data = text.data(using: .utf8),
              let env = try? decoder.decode(TickerEnvelope.self, from: data),
              let priceString = env.data.p ?? env.data.c,
              let price = Double(priceString),
              price.isFinite, price > 0 else { return }
        let cont = lock.withLock { continuation }
        cont?.yield(MarketTick(
            symbol: env.data.s,
            price: price,
            volume: (env.data.q ?? env.data.v).flatMap(Double.init) ?? 0,
            openPrice: env.data.o.flatMap(Double.init)
        ))
    }

    private func scheduleReconnect() {
        let state: (cancelled: Bool, attempt: Int) = lock.withLock {
            guard !isCancelled else { return (true, 0) }
            reconnectAttempt += 1
            return (false, reconnectAttempt)
        }
        guard !state.cancelled else { return }
        let delay = min(pow(2, Double(max(0, state.attempt - 1))), 10)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.connect() }
    }

    /// Immediately resets backoff and reconnects if a stream subscription is active (e.g. when VPN connects).
    func reconnectNow() {
        let shouldConnect = lock.withLock { () -> Bool in
            guard !isCancelled, !streams.isEmpty else { return false }
            reconnectAttempt = 0
            return true
        }
        guard shouldConnect else { return }
        session.reset { [weak self] in
            self?.connect()
        }
    }

    private func disconnect() {
        let (oldTask, oldCont): (URLSessionWebSocketTask?, AsyncStream<MarketTick>.Continuation?) = lock.withLock {
            isCancelled = true
            lastReportedLive = false
            let t = task
            let c = continuation
            task = nil
            continuation = nil
            return (t, c)
        }
        oldTask?.cancel(with: .goingAway, reason: nil)
        oldCont?.finish()
    }
}

// MARK: - Binance Live Kline WebSocket (`@kline_<interval>`)

/// Streams real-time forming OHLCV candles from Binance directly for an active chart.
/// Emits complete `Candle` snapshots so the chart updates open/high/low/close/volume
/// and rolls over to a new bar immediately when `k.t` advances.
nonisolated final class BinanceKlineWebSocket: NSObject, @unchecked Sendable {
    static let supportedIntervals: Set<String> = ["1m", "5m", "15m", "30m", "1h", "4h", "1d", "1w", "1M"]

    private let lock = NSLock()
    private let session: URLSession
    private let queue = DispatchQueue(label: "market.binance.kline.ws")
    private let decoder = JSONDecoder()
    private var task: URLSessionWebSocketTask?
    private var streamPath: String = ""
    private var continuation: AsyncStream<Candle>.Continuation?
    private var reconnectAttempt = 0
    private var isCancelled = false
    private var lastReportedLive: Bool?

    private struct KlineEnvelope: Decodable {
        struct Event: Decodable {
            struct Kline: Decodable {
                let t: Int64
                let o: String
                let h: String
                let l: String
                let c: String
                let v: String
            }
            let k: Kline
        }
        let data: Event
    }

    /// Called on the main queue when the kline socket transitions between live and down.
    var onStateChange: ((Bool) -> Void)?

    override init() {
        let opQueue = OperationQueue()
        opQueue.maxConcurrentOperationCount = 1
        opQueue.underlyingQueue = queue
        self.session = URLSession(configuration: .default, delegate: nil, delegateQueue: opQueue)
        super.init()
    }

    deinit {
        session.invalidateAndCancel()
    }

    static func canStream(symbol: String, interval: String) -> Bool {
        MarketDataService.isBinanceStreamable(symbol) && supportedIntervals.contains(interval == "1M" ? "1M" : interval.lowercased())
    }

    func klineStream(symbol: String, interval: String) -> AsyncStream<Candle> {
        let normalizedSym = MarketDataService.normalize(symbol).lowercased()
        let normalizedTF = interval == "1M" ? "1M" : interval.lowercased()
        let nextStream = Self.canStream(symbol: symbol, interval: interval)
            ? "\(normalizedSym)@kline_\(normalizedTF)"
            : ""

        return AsyncStream { continuation in
            let oldContinuation: AsyncStream<Candle>.Continuation? = lock.withLock {
                let prev = self.continuation
                self.streamPath = nextStream
                self.continuation = continuation
                self.isCancelled = false
                self.reconnectAttempt = 0
                return prev
            }
            oldContinuation?.finish()
            guard !nextStream.isEmpty else {
                continuation.finish()
                return
            }
            self.connect()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.disconnect() }
            }
        }
    }

    private func connect() {
        queue.async { [weak self] in
            guard let self else { return }
            let snapshot: (cancelled: Bool, stream: String) = self.lock.withLock {
                (self.isCancelled, self.streamPath)
            }
            guard !snapshot.cancelled, !snapshot.stream.isEmpty,
                  let url = URL(string: "wss://stream.binance.com:9443/stream?streams=\(snapshot.stream)") else { return }
            let previousTask = self.lock.withLock { self.task }
            previousTask?.cancel(with: .goingAway, reason: nil)
            let socket = self.session.webSocketTask(with: url)
            self.lock.withLock { self.task = socket }
            socket.resume()
            self.receiveLoop(for: socket)
            self.schedulePing(for: socket)
        }
    }

    private func schedulePing(for socket: URLSessionWebSocketTask) {
        queue.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self else { return }
            let active = self.lock.withLock { !self.isCancelled && self.task === socket }
            guard active else { return }
            socket.sendPing { [weak self] error in
                guard let self else { return }
                let stillActive = self.lock.withLock { !self.isCancelled && self.task === socket }
                guard stillActive else { return }
                if error != nil {
                    let shouldNotifyDown: Bool = self.lock.withLock {
                        if self.lastReportedLive == false { return false }
                        self.lastReportedLive = false
                        return true
                    }
                    if shouldNotifyDown {
                        let callback = self.onStateChange
                        DispatchQueue.main.async { callback?(false) }
                    }
                    self.scheduleReconnect()
                } else {
                    self.schedulePing(for: socket)
                }
            }
        }
    }

    private func receiveLoop(for socket: URLSessionWebSocketTask) {
        socket.receive { [weak self] result in
            guard let self else { return }
            let active = self.lock.withLock { !self.isCancelled && self.task === socket }
            guard active else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text): self.handle(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) { self.handle(text) }
                @unknown default: break
                }
                let shouldNotifyLive: Bool = self.lock.withLock {
                    self.reconnectAttempt = 0
                    if self.lastReportedLive == true { return false }
                    self.lastReportedLive = true
                    return true
                }
                if shouldNotifyLive {
                    let callback = self.onStateChange
                    DispatchQueue.main.async { callback?(true) }
                }
                self.receiveLoop(for: socket)
            case .failure:
                let shouldNotifyDown: Bool = self.lock.withLock {
                    if self.lastReportedLive == false { return false }
                    self.lastReportedLive = false
                    return true
                }
                if shouldNotifyDown {
                    let callback = self.onStateChange
                    DispatchQueue.main.async { callback?(false) }
                }
                self.scheduleReconnect()
            }
        }
    }

    private func handle(_ text: String) {
        guard let data = text.data(using: .utf8),
              let env = try? decoder.decode(KlineEnvelope.self, from: data) else { return }
        let k = env.data.k
        guard let open = Double(k.o),
              let high = Double(k.h),
              let low = Double(k.l),
              let close = Double(k.c),
              open.isFinite, high.isFinite, low.isFinite, close.isFinite,
              open > 0, high > 0, low > 0, close > 0 else { return }
        let volume = Double(k.v).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let candle = Candle(
            time: Double(k.t) / 1000.0,
            open: open,
            high: high,
            low: low,
            close: close,
            volume: volume
        )
        let cont = lock.withLock { continuation }
        cont?.yield(candle)
    }

    private func scheduleReconnect() {
        let state: (cancelled: Bool, attempt: Int) = lock.withLock {
            guard !isCancelled else { return (true, 0) }
            reconnectAttempt += 1
            return (false, reconnectAttempt)
        }
        guard !state.cancelled else { return }
        let delay = min(pow(2, Double(max(0, state.attempt - 1))), 10)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.connect() }
    }

    /// Immediately resets backoff and reconnects if a stream subscription is active (e.g. when VPN connects).
    func reconnectNow() {
        let shouldConnect = lock.withLock { () -> Bool in
            guard !isCancelled, !streamPath.isEmpty else { return false }
            reconnectAttempt = 0
            return true
        }
        guard shouldConnect else { return }
        session.reset { [weak self] in
            self?.connect()
        }
    }

    private func disconnect() {
        let (oldTask, oldCont): (URLSessionWebSocketTask?, AsyncStream<Candle>.Continuation?) = lock.withLock {
            isCancelled = true
            lastReportedLive = false
            let t = task
            let c = continuation
            task = nil
            continuation = nil
            return (t, c)
        }
        oldTask?.cancel(with: .goingAway, reason: nil)
        oldCont?.finish()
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
        let effectiveLimit = limit > 0 ? limit : 1500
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
            let task = Task.detached(priority: .utility) {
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
            if let existing = quote, existing.hasSameDisplayValues(as: newQuote) {
                return
            }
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

    private struct CachedSeries {
        let candles: [MarketCandle]
        let cachedAt: Date
    }

    /// Lightweight observable for live WebSocket health so price rows never re-render.
    final class ConnectionStore: ObservableObject {
        @Published fileprivate(set) var isWebSocketLive = false
    }

    /// Lightweight pulse bumped only when an auxiliary-streamed symbol (e.g. open Forward Test trades) ticks.
    final class LiveQuotePulse: ObservableObject {
        @Published fileprivate(set) var version: Int = 0
    }

    static let shared = MarketDataService()

    private(set) var provider: MarketDataProvider
    private let wsProvider = BinanceWebSocketProvider()
    private let auxWSProvider = BinanceWebSocketProvider()
    let chart = ChartStore()
    let connection = ConnectionStore()
    let auxPulse = LiveQuotePulse()

    private var cells: [String: SymbolQuoteCell] = [:]
    private var pendingTicks: [String: MarketTick] = [:]
    private var flushTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var wsTask: Task<Void, Never>?
    private var auxWSTask: Task<Void, Never>?
    private var auxStreamOwners: [String: Set<String>] = [:]
    private var activeAuxSymbols: Set<String> = []
    // Cache hydration never counts as a live tick. Read on a timer in the badge only.
    private var receivedAt: [String: Date] = [:]
    private var socketAt: [String: Date] = [:]
    private var pendingSocketKeys: Set<String> = []

    enum QuoteFreshness { case offline, waiting, delayed, current, live }

    func freshness(for symbols: Set<String>, at now: Date) -> QuoteFreshness {
        guard lastPathSatisfied != false else { return .offline }
        guard symbols.contains(where: { receivedAt[$0] != nil }) else { return .waiting }
        guard symbols.allSatisfy({ now.timeIntervalSince(receivedAt[$0] ?? .distantPast) < 75 }) else {
            return .delayed
        }
        let streaming = connection.isWebSocketLive && symbols.allSatisfy {
            now.timeIntervalSince(socketAt[$0] ?? .distantPast) < 15
        }
        return streaming ? .live : .current
    }

    private var subscribedSymbols: Set<String> = []
    private var isPollingActive = true
    private var chartTask: Task<Void, Never>?
    private var backgroundRefreshTask: Task<Void, Never>?
    private var candleCache: [String: CachedSeries] = [:]
    private var cacheOrder: [String] = []
    private let maxCacheEntries = 24
    private let maxCacheCount = 6000
    private var chartLoadID: UUID?
    private var hydratingSymbols: Set<String> = []
    private var hydrationBatchTasks: [UUID: Task<Void, Never>] = [:]
    private let maxConcurrentHydrations = 6
    /// Last REST quote hydration per symbol in this process. Persisted quotes are
    /// re-validated once per launch so a stale `previousClose` can't stick forever.
    private var lastQuoteHydrationAt: [String: Date] = [:]
    private let quoteHydrationTTL: TimeInterval = 60
    private var hasLoadedCache = false
    private var loadCacheTask: Task<Void, Never>?
    private var persistTask: Task<Void, Never>?
    private let pathMonitor = NWPathMonitor()
    private let pathMonitorQueue = DispatchQueue(label: "market.network.monitor")
    private var lastPathSignature = ""
    private var lastPathSatisfied: Bool?
    private var reconnectRetryTask: Task<Void, Never>?

    nonisolated private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }()

    /// Flush cadence: ~12 fps is smooth for prices and cheap on CPU/battery.
    private let flushInterval: Duration = .milliseconds(83)

    init(provider: MarketDataProvider = RESTMarketDataProvider(baseURL: MarketDefaults.baseURL)) {
        self.provider = provider
        self.wsProvider.onStateChange = { [weak self] connected in
            guard let self, self.connection.isWebSocketLive != connected else { return }
            self.connection.isWebSocketLive = connected
            self.updateRESTTickStream()
        }
        loadCachedQuotesSynchronously()
        startNetworkMonitor()
    }

    deinit {
        pathMonitor.cancel()
        reconnectRetryTask?.cancel()
        flushTask?.cancel()
        tickTask?.cancel()
        wsTask?.cancel()
        auxWSTask?.cancel()
        chartTask?.cancel()
        backgroundRefreshTask?.cancel()
        loadCacheTask?.cancel()
        persistTask?.cancel()
        for task in hydrationBatchTasks.values { task.cancel() }
    }

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let interfaces = path.availableInterfaces.map { "\($0.name):\($0.type)" }.sorted().joined(separator: ",")
            let gateways = path.gateways.map { "\($0)" }.sorted().joined(separator: ",")
            let usesOther = path.usesInterfaceType(.other)
            let signature = "\(path.status)|\(path.isExpensive)|\(path.isConstrained)|\(usesOther)|\(interfaces)|\(gateways)"
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let changed = self.lastPathSignature != signature
                let hadPrevious = !self.lastPathSignature.isEmpty
                let wasSatisfied = self.lastPathSatisfied
                self.lastPathSignature = signature
                self.lastPathSatisfied = satisfied
                guard satisfied else {
                    self.reconnectRetryTask?.cancel()
                    self.reconnectRetryTask = nil
                    return
                }
                if (changed && hadPrevious) || (wasSatisfied == false) {
                    self.triggerNetworkReconnect()
                }
                self.ensureReconnectRetryLoop()
            }
        }
        pathMonitor.start(queue: pathMonitorQueue)
    }

    /// Cancels any stalled in-flight quote hydrations so new requests start cleanly after VPN/interface changes.
    private func cancelPendingHydrations(clearTTL: Bool) {
        for task in hydrationBatchTasks.values {
            task.cancel()
        }
        hydrationBatchTasks.removeAll()
        hydratingSymbols.removeAll()
        if clearTTL {
            lastQuoteHydrationAt.removeAll()
        }
    }

    /// Immediately resets pooled connections, reconnects WebSockets, notifies all tabs, and re-hydrates Watchlist quotes (e.g. after VPN connects).
    func triggerNetworkReconnect() {
        refreshOnForegroundIfNeeded()
        NotificationCenter.default.post(name: .marketNetworkDidReconnect, object: nil)
    }

    /// Resets pooled sockets, reconnects WebSockets, and refreshes active Watchlist quotes on foreground resume
    /// without re-broadcasting `.marketNetworkDidReconnect`.
    func refreshOnForegroundIfNeeded() {
        AppNetwork.resetConnections(force: true)
        cancelPendingHydrations(clearTTL: true)
        wsProvider.reconnectNow()
        auxWSProvider.reconnectNow()
        if isPollingActive && !subscribedSymbols.isEmpty {
            restartTickStream()
            hydrateQuotes(symbols: Array(subscribedSymbols))
        }
    }

    /// Periodically retries while the WebSocket is disconnected so VPN activation always recovers even if the path signature stays identical.
    private func ensureReconnectRetryLoop() {
        guard reconnectRetryTask == nil else { return }
        reconnectRetryTask = Task { [weak self] in
            defer { Task { @MainActor [weak self] in self?.reconnectRetryTask = nil } }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, let self else { return }
                guard self.isPollingActive, !self.subscribedSymbols.isEmpty else { continue }
                if !self.connection.isWebSocketLive {
                    AppNetwork.resetConnections()
                    self.wsProvider.reconnectNow()
                    self.hydrateQuotes(symbols: Array(self.subscribedSymbols))
                }
            }
        }
    }

    /// Point the live provider at the user's configured Structura base URL.
    /// No-op when the URL is unchanged or when a mock provider is active.
    func configure(baseURL: String) {
        let normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !normalized.isEmpty else { return }
        if let rest = provider as? RESTMarketDataProvider, rest.baseURL == normalized { return }
        guard provider is RESTMarketDataProvider else { return }
        provider = RESTMarketDataProvider(baseURL: normalized)
        if isPollingActive {
            restartTickStream()
        }
    }

    /// Pause or resume the live polling stream (e.g. when switching tabs or backgrounding).
    func setPollingActive(_ active: Bool) {
        guard isPollingActive != active else { return }
        isPollingActive = active
        if active {
            cancelPendingHydrations(clearTTL: false)
            restartTickStream()
        } else {
            cancelPendingHydrations(clearTTL: false)
            tickTask?.cancel()
            tickTask = nil
            wsTask?.cancel()
            wsTask = nil
            if auxWSTask == nil {
                flushTask?.cancel()
                flushTask = nil
            }
            if connection.isWebSocketLive {
                connection.isWebSocketLive = false
            }
        }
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
        guard quote.price.isFinite, quote.price > 0 else { return }
        let key = Self.normalize(quote.symbol)
        guard !key.isEmpty else { return }
        let cell = cell(for: quote.symbol)
        var normalized = quote
        normalized.symbol = key
        cell.apply(normalized)
    }

    /// Seed a cell with a hydrated REST quote while preserving any fresher live tick price
    /// and any richer 7-day sparkline already loaded from cache or daily candles.
    func seedHydratedQuote(_ quote: MarketQuote) {
        guard quote.price.isFinite, quote.price > 0 else { return }
        let key = Self.normalize(quote.symbol)
        guard !key.isEmpty else { return }
        let targetCell = cell(for: quote.symbol)
        var normalized = quote
        normalized.symbol = key
        if let prev = normalized.previousClose,
           !RESTMarketDataProvider.isPlausibleDailyMove(for: key, price: normalized.price, previousClose: prev) {
            if let existing = targetCell.quote,
               let existingPrev = existing.previousClose,
               RESTMarketDataProvider.isPlausibleDailyMove(for: key, price: normalized.price, previousClose: existingPrev) {
                normalized.previousClose = existingPrev
                normalized.change = normalized.price - existingPrev
                normalized.changePercent = (normalized.price - existingPrev) / existingPrev * 100
            } else {
                normalized.previousClose = nil
                normalized.change = 0
                normalized.changePercent = 0
            }
        }
        if let existing = targetCell.quote {
            if normalized.sparkline.count < 3 && existing.sparkline.count >= 3 {
                normalized.sparkline = existing.sparkline
            }
            if existing.previousClose != nil,
               existing.updatedAt > normalized.updatedAt {
                let compatible = RESTMarketDataProvider.isPlausibleDailyMove(
                    for: key,
                    price: existing.price,
                    previousClose: normalized.previousClose ?? normalized.price
                )
                if compatible {
                    normalized = normalized.applyingPrice(existing.price, at: existing.updatedAt)
                }
            }
        }
        targetCell.apply(normalized)
        if quote.updatedAt > (receivedAt[key] ?? .distantPast) {
            receivedAt[key] = min(Date(), quote.updatedAt)
        }
        if activeAuxSymbols.contains(key) {
            auxPulse.version &+= 1
        }
    }

    /// Clear cached candles and persisted quotes (used by Settings cache reset).
    func clearCache() {
        candleCache.removeAll()
        cacheOrder.removeAll()
        let url = Self.quoteCacheURL
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Whether a symbol should be hydrated/refreshed from REST now.
    ///
    /// Cached quotes paint instantly, but their `previousClose` may come from an
    /// older session (or a stale server response). Live ticks only update the
    /// price, so a bad `previousClose` would otherwise corrupt the daily change
    /// percentage forever. Re-fetch on first use per process and at most once
    /// per `quoteHydrationTTL`.
    private func needsQuoteHydration(for key: String) -> Bool {
        guard let last = lastQuoteHydrationAt[key] else { return true }
        return Date().timeIntervalSince(last) >= quoteHydrationTTL
    }

    /// Fetch a quote once (no tick) for a symbol that has no fresh value yet.
    func hydrateQuoteIfNeeded(symbol: String) async {
        let key = Self.normalize(symbol)
        guard needsQuoteHydration(for: key) else { return }
        if let quote = try? await provider.fetchQuote(symbol: symbol) {
            lastQuoteHydrationAt[key] = Date()
            seedHydratedQuote(quote)
            persistQuotes()
        }
    }

    /// Kick off bounded, deduplicated quote hydration for a batch of symbols.
    /// Binance-streamable pairs are hydrated via a single 24hr batch call; remaining
    /// instruments run in bounded parallel chunks and are persisted for instant next launch.
    func hydrateQuotes(symbols: [String]) {
        var seen = Set<String>()
        var pending: [String] = []
        for raw in symbols {
            let key = Self.normalize(raw)
            guard !key.isEmpty,
                  seen.insert(key).inserted,
                  !hydratingSymbols.contains(key),
                  needsQuoteHydration(for: key) else { continue }
            pending.append(key)
        }
        guard !pending.isEmpty else { return }
        // Start the bulk endpoint and independent markets together.
        let bulk = pending.filter(Self.isBinanceStreamable)
        if provider is RESTMarketDataProvider, !bulk.isEmpty, bulk.count < pending.count {
            hydrateQuotes(symbols: bulk)
            pending.removeAll(where: Self.isBinanceStreamable)
        }
        let batchID = UUID()
        for key in pending {
            hydratingSymbols.insert(key)
        }
        hydrationBatchTasks[batchID] = Task { [weak self] in
            guard let self else { return }
            defer {
                for key in pending { self.hydratingSymbols.remove(key) }
                self.hydrationBatchTasks.removeValue(forKey: batchID)
            }
            var didSeed = false
            var remaining = pending

            if let restProvider = self.provider as? RESTMarketDataProvider {
                let binanceCandidates = pending.filter(Self.isBinanceStreamable)
                if !binanceCandidates.isEmpty {
                    let batchQuotes = await restProvider.fetchBinance24hrQuotes(symbols: binanceCandidates)
                    if Task.isCancelled { return }
                    if !batchQuotes.isEmpty {
                        var seededKeys = Set<String>()
                        let stampedAt = Date()
                        for quote in batchQuotes {
                            let normalizedKey = Self.normalize(quote.symbol)
                            self.lastQuoteHydrationAt[normalizedKey] = stampedAt
                            self.seedHydratedQuote(quote)
                            seededKeys.insert(normalizedKey)
                            didSeed = true
                        }
                        remaining.removeAll { seededKeys.contains($0) }
                    }
                }
            }

            for start in stride(from: 0, to: remaining.count, by: maxConcurrentHydrations) {
                if Task.isCancelled { return }
                let chunk = Array(remaining[start..<min(start + maxConcurrentHydrations, remaining.count)])
                await withTaskGroup(of: (String, MarketQuote?).self) { group in
                    for key in chunk {
                        group.addTask { [provider = self.provider] in
                            (key, try? await provider.fetchQuote(symbol: key))
                        }
                    }
                    for await (key, quote) in group {
                        if Task.isCancelled { return }
                        if let quote {
                            self.lastQuoteHydrationAt[key] = Date()
                            self.seedHydratedQuote(quote)
                            didSeed = true
                        }
                    }
                }
            }
            if didSeed { self.persistQuotes() }
        }
    }

    /// Lightweight one-shot quote refresh for arbitrary symbols (e.g. open Forward Test trades)
    /// without altering the active Watchlist tick subscription or polling state.
    func refreshQuotesNow(symbols: [String]) async {
        var seen = Set<String>()
        var remaining = symbols
            .map(Self.normalize)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !remaining.isEmpty else { return }

        if let restProvider = provider as? RESTMarketDataProvider {
            let binanceCandidates = remaining.filter(Self.isBinanceStreamable)
            if !binanceCandidates.isEmpty {
                let batchQuotes = await restProvider.fetchBinance24hrQuotes(symbols: binanceCandidates)
                if Task.isCancelled { return }
                var updatedKeys = Set<String>()
                for quote in batchQuotes {
                    seedHydratedQuote(quote)
                    updatedKeys.insert(Self.normalize(quote.symbol))
                }
                remaining.removeAll { updatedKeys.contains($0) }
            }
        }

        for start in stride(from: 0, to: remaining.count, by: maxConcurrentHydrations) {
            if Task.isCancelled { return }
            let chunk = Array(remaining[start..<min(start + maxConcurrentHydrations, remaining.count)])
            await withTaskGroup(of: MarketQuote?.self) { group in
                for key in chunk {
                    group.addTask { [provider = self.provider] in
                        try? await provider.fetchQuote(symbol: key)
                    }
                }
                for await quote in group {
                    if Task.isCancelled { return }
                    if let quote {
                        seedHydratedQuote(quote)
                    }
                }
            }
        }
    }

    private static var quoteCacheURL: URL {
        URL.cachesDirectory
            .appending(path: "StructuraMarket", directoryHint: .isDirectory)
            .appending(path: "quotes_v1.json")
    }

    /// Decode the small quote snapshot synchronously during `init` so Watchlist rows
    /// have prices, changes, and sparklines before the very first frame renders.
    private func loadCachedQuotesSynchronously() {
        guard !hasLoadedCache else { return }
        hasLoadedCache = true
        let url = Self.quoteCacheURL
        guard let data = try? Data(contentsOf: url),
              let decoded = try? AppMainCoders.decoder.decode([String: MarketQuote].self, from: data),
              !decoded.isEmpty else { return }
        applyCachedQuotes(decoded)
    }

    private func applyCachedQuotes(_ decoded: [String: MarketQuote]) {
        let now = Date()
        let maxCacheAge: TimeInterval = 24 * 3600
        for (dictKey, quote) in decoded {
            let key = Self.normalize(quote.symbol)
            guard !key.isEmpty,
                  Self.normalize(dictKey) == key,
                  quote.price.isFinite, quote.price > 0,
                  now.timeIntervalSince(quote.updatedAt) <= maxCacheAge else {
                continue
            }
            // Drop poisoned cache entries (e.g. from older mismatched 1d bars or partial index baskets).
            if let prev = quote.previousClose {
                guard prev.isFinite, prev > 0,
                      RESTMarketDataProvider.isPlausibleDailyMove(for: key, price: quote.price, previousClose: prev) else {
                    continue
                }
            }
            if RESTMarketDataProvider.isSyntheticCryptoIndex(key) && abs(quote.changePercent) > 35 {
                continue
            }
            if self.cells[key]?.quote == nil {
                self.seedQuote(quote)
            }
        }
    }

    /// Load cached quotes off the main actor once per service lifetime if not already decoded.
    func loadCachedQuotes() {
        guard !hasLoadedCache, loadCacheTask == nil else { return }
        let url = Self.quoteCacheURL
        loadCacheTask = Task { [weak self] in
            let decoded: [String: MarketQuote]? = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? JSONDecoder().decode([String: MarketQuote].self, from: data)
            }.value
            guard let self else { return }
            self.loadCacheTask = nil
            self.hasLoadedCache = true
            guard let decoded, !decoded.isEmpty else { return }
            self.applyCachedQuotes(decoded)
        }
    }

    func persistQuotes() {
        persistTask?.cancel()
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            let snapshot = cells.compactMapValues { cell -> MarketQuote? in
                guard let quote = cell.quote, quote.price.isFinite, quote.price > 0 else { return nil }
                return quote
            }
            guard !snapshot.isEmpty else { return }
            let url = Self.quoteCacheURL
            await Task.detached(priority: .utility) {
                guard let data = try? JSONEncoder().encode(snapshot) else { return }
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }.value
        }
    }

    // MARK: Tick subscription

    /// Ensure the tick stream covers `symbols` (incremental: existing symbols stay subscribed).
    func subscribe(symbols: [String]) {
        let normalized = symbols.map(Self.normalize).filter { !$0.isEmpty }
        let fresh = normalized.filter { !subscribedSymbols.contains($0) }
        guard !fresh.isEmpty else { return }
        for s in fresh { subscribedSymbols.insert(s) }
        if isPollingActive {
            restartTickStream()
        }
    }

    /// Replace the subscription set entirely (e.g. when the active watchlist changes).
    func setSubscription(symbols: [String]) {
        let normalized = Set(symbols.map(Self.normalize).filter { !$0.isEmpty })
        guard normalized != subscribedSymbols else { return }
        subscribedSymbols = normalized
        if isPollingActive {
            restartTickStream()
        }
    }

    nonisolated static func isBinanceStreamable(_ symbol: String) -> Bool {
        let upper = symbol.uppercased()
        guard !upper.contains("."), !upper.contains("TOTAL") else { return false }
        return (upper.hasSuffix("USDT") && upper.count > 4) || (upper.hasSuffix("BTC") && upper.count > 3 && upper != "BTC")
    }

    private func updateRESTTickStream() {
        tickTask?.cancel()
        tickTask = nil
        let symbols = Array(subscribedSymbols)
        guard !symbols.isEmpty, isPollingActive else { return }
        let restSymbols: [String]
        if provider is RESTMarketDataProvider, connection.isWebSocketLive {
            // Skip Binance-streamed crypto pairs while WebSocket is live; auto-resume on disconnect.
            restSymbols = symbols.filter { !Self.isBinanceStreamable($0) }
        } else {
            restSymbols = symbols
        }
        guard !restSymbols.isEmpty else { return }
        let stream = provider.tickStream(symbols: restSymbols)
        tickTask = Task { [weak self] in
            for await tick in stream {
                if Task.isCancelled { return }
                self?.enqueue(tick)
            }
        }
    }

    /// Reference-counted auxiliary Binance WebSocket stream for views outside Watchlist
    /// (e.g. Forward Test journal & open trade detail chart). Streams real-time `@miniTicker`
    /// + `@aggTrade` ticks directly into `SymbolQuoteCell` without altering Watchlist state.
    func setAuxiliaryStream(owner: String, symbols: [String]) {
        let normalized = Set(symbols.map(Self.normalize).filter { !$0.isEmpty })
        if normalized.isEmpty {
            auxStreamOwners.removeValue(forKey: owner)
        } else {
            auxStreamOwners[owner] = normalized
        }
        let merged = auxStreamOwners.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        guard merged != activeAuxSymbols else { return }
        let added = merged.subtracting(activeAuxSymbols)
        activeAuxSymbols = merged

        // Ensure cells exist eagerly for every streamed symbol so ticks update immediately.
        for sym in merged { _ = cell(for: sym) }

        auxWSTask?.cancel()
        auxWSTask = nil
        let cryptoSymbols = merged.filter(Self.isBinanceStreamable).sorted()
        guard !cryptoSymbols.isEmpty else { return }

        if provider is RESTMarketDataProvider {
            let wsStream = auxWSProvider.tickStream(symbols: cryptoSymbols)
            auxWSTask = Task { [weak self] in
                for await tick in wsStream {
                    if Task.isCancelled { return }
                    self?.enqueue(tick, socket: true)
                }
            }
        }
        if !added.isEmpty {
            hydrateQuotes(symbols: Array(added))
        }
    }

    private func restartTickStream() {
        tickTask?.cancel()
        tickTask = nil
        wsTask?.cancel()
        wsTask = nil
        let symbols = Array(subscribedSymbols)
        guard !symbols.isEmpty, isPollingActive else { return }
        updateRESTTickStream()
        if provider is RESTMarketDataProvider {
            let cryptoSymbols = symbols.filter(Self.isBinanceStreamable)
            if !cryptoSymbols.isEmpty {
                let wsStream = wsProvider.tickStream(symbols: cryptoSymbols)
                wsTask = Task { [weak self] in
                    for await tick in wsStream {
                        if Task.isCancelled { return }
                        self?.enqueue(tick, socket: true)
                    }
                }
            } else if connection.isWebSocketLive {
                connection.isWebSocketLive = false
            }
        } else if connection.isWebSocketLive {
            connection.isWebSocketLive = false
        }
    }

    private func enqueue(_ tick: MarketTick, socket: Bool = false) {
        let key = Self.normalize(tick.symbol)
        guard tick.price.isFinite, tick.price > 0,
              tick.timestamp >= (pendingTicks[key]?.timestamp ?? receivedAt[key] ?? .distantPast) else { return }
        if socket { pendingSocketKeys.insert(key) } else { pendingSocketKeys.remove(key) }
        pendingTicks[key] = tick
        scheduleFlushIfNeeded()
    }

    /// On-demand flush loop: only runs while ticks are waiting so idle/background CPU is zero.
    private func scheduleFlushIfNeeded() {
        guard flushTask == nil else { return }
        let interval = flushInterval
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: interval)
            guard !Task.isCancelled, let self else { return }
            self.flushTask = nil
            self.flushPendingTicks()
        }
    }

    private func flushPendingTicks() {
        guard !pendingTicks.isEmpty else { return }
        let ticks = pendingTicks
        let socketKeys = pendingSocketKeys
        pendingSocketKeys.removeAll(keepingCapacity: true)
        pendingTicks.removeAll(keepingCapacity: true)
        var didUpdateAux = false
        for (key, tick) in ticks {
            guard let cell = cells[key] else { continue }
            let next: MarketQuote
            if let current = cell.quote {
                let isMismatched = current.previousClose.map {
                    !RESTMarketDataProvider.isPlausibleDailyMove(for: key, price: tick.price, previousClose: $0)
                } ?? false
                let isOutlier = RESTMarketDataProvider.isSyntheticCryptoIndex(key)
                    && current.price > 0
                    && abs(tick.price - current.price) / current.price > 0.25
                if isMismatched || isOutlier {
                    // Basket/scale mismatch or poisoned previousClose —
                    // never display a bogus +1000% jump; throttle re-hydration to once per 15s.
                    if Date().timeIntervalSince(lastQuoteHydrationAt[key] ?? .distantPast) >= 15 {
                        lastQuoteHydrationAt[key] = nil
                        Task { [weak self] in
                            await self?.hydrateQuoteIfNeeded(symbol: key)
                        }
                    }
                    continue
                }
                next = current.applyingPrice(tick.price, openPrice: tick.openPrice, at: tick.timestamp)
            } else {
                if let openPrice = tick.openPrice, openPrice.isFinite, openPrice > 0 {
                    let change = tick.price - openPrice
                    let pct = (change / openPrice) * 100
                    next = MarketQuote(
                        symbol: key,
                        price: tick.price,
                        change: change,
                        changePercent: pct,
                        previousClose: openPrice,
                        sparkline: [openPrice, tick.price],
                        updatedAt: tick.timestamp
                    )
                } else {
                    next = MarketQuote(symbol: key, price: tick.price, updatedAt: tick.timestamp)
                }
            }
            cell.apply(next)
            if socketKeys.contains(key) { socketAt[key] = min(Date(), tick.timestamp) }
            receivedAt[key] = min(Date(), tick.timestamp)
            updateCurrentBar(key: key, tick: tick)
            if activeAuxSymbols.contains(key) { didUpdateAux = true }
            PriceAlertStore.shared.evaluate(symbol: key, price: tick.price)
        }
        if didUpdateAux {
            auxPulse.version &+= 1
        }
    }

    private func updateCurrentBar(key: String, tick: MarketTick) {
        guard chart.loadedKey.hasPrefix(key + "|"),
              let range = MarketTimeRange(rawValue: String(chart.loadedKey.dropFirst(key.count + 1))),
              let bar = chart.candles.last else { return }
        let interval = Self.interval(for: key, range: range)
        let duration: Double = interval == "15m" ? 900 : interval == "4h" ? 14400 : 86400
        let elapsed = tick.timestamp.timeIntervalSince1970 - bar.time
        guard elapsed >= 0 else { return }
        if elapsed >= duration {
            if !chart.isLoading && Date().timeIntervalSince(lastRolloverAttempt) > 30 {
                lastRolloverAttempt = Date()
                reloadChart(symbol: key, range: range)
            }
            return
        }
        guard tick.price != bar.close else { return }
        chart.candles[chart.candles.count - 1] = MarketCandle(
            time: bar.time, open: bar.open, high: max(bar.high, tick.price),
            low: min(bar.low, tick.price), close: tick.price, volume: bar.volume)
    }

    private var lastRolloverAttempt = Date.distantPast

    // MARK: Chart / OHLCV

    /// Resolve the server interval for a symbol/range. Iran stocks only publish
    /// daily candles, so intraday ranges fall back to `1d` instead of failing.
    nonisolated static func interval(for symbol: String, range: MarketTimeRange) -> String {
        if ChartSymbolCatalog.isIranStock(symbol) { return "1d" }
        return range.serverInterval
    }

    /// Cache key: share deep history across ranges that use the same symbol/interval.
    nonisolated static func cacheKey(symbol: String, range: MarketTimeRange) -> String {
        let normalized = normalize(symbol)
        let interval = interval(for: symbol, range: range)
        return range.wantsFullHistory ? "\(normalized)|\(interval)|full" : "\(normalized)|\(interval)|hist"
    }

    nonisolated static func chartKey(symbol: String, range: MarketTimeRange) -> String {
        "\(normalize(symbol))|\(range.rawValue)"
    }

    /// Fetch (or serve from memory cache) the full daily history for `symbol`.
    func loadFullDailyHistory(symbol: String) async -> [MarketCandle]? {
        let key = "\(Self.normalize(symbol))|1d|full"
        if let entry = candleCache[key], !entry.candles.isEmpty,
           Date().timeIntervalSince(entry.cachedAt) < Self.staleness(for: .all) {
            return entry.candles
        }
        guard let fetched = try? await provider.fetchCandles(symbol: symbol, interval: "1d", limit: 0),
              !fetched.isEmpty else {
            return candleCache[key]?.candles
        }
        store(fetched, for: key)
        return fetched
    }

    /// Expose fresh in-memory candles to `CandleFeed` so Live Chart / Signal sheets paint immediately.
    func cachedCandles(symbol: String, interval: String) -> (candles: [Candle], savedAt: Date)? {
        let targetSym = Self.normalize(symbol)
        let targetPrefix = targetSym + "|"
        let targetTF = interval == "1M" ? "1M" : interval.lowercased()
        var best: CachedSeries?
        for (key, entry) in candleCache where key.hasPrefix(targetPrefix) && !entry.candles.isEmpty {
            let parts = key.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count >= 2 else { continue }
            let keyTF: String
            if parts.count >= 3 && (parts[2] == "full" || parts[2] == "hist") {
                keyTF = String(parts[1])
            } else if let range = MarketTimeRange(rawValue: String(parts[1])) {
                keyTF = Self.interval(for: symbol, range: range)
            } else {
                continue
            }
            guard keyTF == targetTF else { continue }
            if best == nil || entry.cachedAt > best!.cachedAt {
                best = entry
            }
        }
        guard let best else { return nil }
        let mapped = best.candles.map {
            Candle(time: $0.time, open: $0.open, high: $0.high, low: $0.low, close: $0.close, volume: $0.volume)
        }
        return (mapped, best.cachedAt)
    }

    func loadChart(symbol: String, range: MarketTimeRange, clearExisting: Bool = true) {
        let chartKey = Self.chartKey(symbol: symbol, range: range)
        if chart.loadedKey == chartKey, !chart.candles.isEmpty, !chart.isTransitioning,
           chart.errorMessage == nil, let cached = candleCache[Self.cacheKey(symbol: symbol, range: range)],
           Date().timeIntervalSince(cached.cachedAt) <= Self.staleness(for: range) { return }

        chartTask?.cancel()
        backgroundRefreshTask?.cancel()
        let requestID = UUID()
        chartLoadID = requestID

        let cacheKey = Self.cacheKey(symbol: symbol, range: range)
        let interval = Self.interval(for: symbol, range: range)

        if let entry = candleCache[cacheKey], !entry.candles.isEmpty {
            // Instant paint from memory cache; keep all deeper historical bars for right-panning.
            chart.candles = entry.candles
            chart.loadedKey = chartKey
            chart.errorMessage = nil
            chart.isTransitioning = false
            chart.isLoading = false
            // Refresh in background based on when we fetched the cache entry, or if history is shallower than requested.
            let needsDeeperHistory = range.requestLimit > 0 && entry.candles.count < min(range.requestLimit, 500)
            if Date().timeIntervalSince(entry.cachedAt) > Self.staleness(for: range) || needsDeeperHistory {
                refreshInBackground(symbol: symbol, range: range, interval: interval, cacheKey: cacheKey, chartKey: chartKey, requestID: requestID)
            }
            return
        }

        // Reuse fresh candles already downloaded by the Live Chart / Signals tab.
        if clearExisting, !range.wantsFullHistory, !RESTMarketDataProvider.isSyntheticCryptoIndex(symbol),
           let shared = CandleFeed.cachedCandlesForMarket(symbol: symbol, interval: interval),
           shared.candles.count >= range.fetchLimit,
           Date().timeIntervalSince(shared.savedAt) <= Self.staleness(for: range) {
            store(shared.candles, for: cacheKey, savedAt: shared.savedAt)
            chart.candles = candleCache[cacheKey]?.candles ?? Self.sanitizeCandles(shared.candles)
            chart.loadedKey = chartKey
            chart.errorMessage = nil
            chart.isTransitioning = false
            chart.isLoading = false
            if shared.candles.count < range.requestLimit {
                refreshInBackground(symbol: symbol, range: range, interval: interval, cacheKey: cacheKey, chartKey: chartKey, requestID: requestID)
            }
            return
        }

        chart.isTransitioning = true
        chart.isLoading = clearExisting || chart.candles.isEmpty
        chart.errorMessage = nil
        if clearExisting {
            chart.loadedKey = ""
            chart.candles = []
        }

        let requestLimit = range.requestLimit
        chartTask = Task { [weak self] in
            guard let self else { return }
            do {
                let fetched = try await provider.fetchCandles(symbol: symbol, interval: interval, limit: requestLimit)
                if Task.isCancelled || chartLoadID != requestID { return }
                store(fetched, for: cacheKey)
                chart.candles = candleCache[cacheKey]?.candles ?? Self.sanitizeCandles(fetched)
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
        loadChart(symbol: symbol, range: range, clearExisting: false)
    }

    private func refreshInBackground(symbol: String, range: MarketTimeRange, interval: String, cacheKey: String, chartKey: String, requestID: UUID) {
        backgroundRefreshTask?.cancel()
        let requestLimit = range.requestLimit
        backgroundRefreshTask = Task { [weak self] in
            guard let self else { return }
            guard let fetched = try? await provider.fetchCandles(symbol: symbol, interval: interval, limit: requestLimit),
                  !Task.isCancelled,
                  self.chartLoadID == requestID else { return }
            store(fetched, for: cacheKey)
            let updated = candleCache[cacheKey]?.candles ?? Self.sanitizeCandles(fetched)
            if chart.loadedKey == chartKey, !chart.candles.isEmpty, chart.candles != updated {
                chart.candles = updated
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

    /// Drop invalid zero-close bars and repair partial upstream bars (e.g. Yahoo futures `open == 0` / `low == 0`
    /// on newly opened daily candles) so charts never render a giant bar from zero.
    nonisolated static func sanitizeCandles(_ raw: [MarketCandle]) -> [MarketCandle] {
        guard !raw.isEmpty else { return [] }
        let ordered = zip(raw, raw.dropFirst()).allSatisfy { $0.time <= $1.time }
            ? raw
            : raw.sorted { $0.time < $1.time }
        var out: [MarketCandle] = []
        out.reserveCapacity(ordered.count)
        for c in ordered {
            guard c.time.isFinite, c.close.isFinite, c.close > 0 else { continue }
            let prevClose = out.last?.close
            let refOpen = (c.open.isFinite && c.open > 0) ? c.open : (prevClose ?? c.close)
            var repairedOpen = refOpen
            var repairedHigh = max((c.high.isFinite && c.high > 0) ? c.high : repairedOpen, repairedOpen, c.close)
            var repairedLow = min((c.low.isFinite && c.low > 0) ? c.low : min(repairedOpen, c.close), repairedOpen, c.close)
            if let prevClose, prevClose > 0 {
                if repairedOpen < prevClose * 0.15 && c.close >= prevClose * 0.5 {
                    repairedOpen = prevClose
                }
                if repairedLow < prevClose * 0.15 && c.close >= prevClose * 0.5 {
                    repairedLow = min(repairedOpen, c.close)
                }
                if repairedHigh > prevClose * 6.0 && c.close <= prevClose * 2.0 {
                    repairedHigh = max(repairedOpen, c.close)
                }
            }
            out.append(MarketCandle(
                time: c.time,
                open: repairedOpen,
                high: max(repairedHigh, repairedOpen, c.close),
                low: min(repairedLow, repairedOpen, c.close),
                close: c.close,
                volume: c.volume
            ))
        }
        return out
    }

    private func store(_ candles: [MarketCandle], for key: String, savedAt: Date = Date()) {
        let clean = Self.sanitizeCandles(candles)
        let trimmed = clean.count > maxCacheCount ? Array(clean.suffix(maxCacheCount)) : clean
        candleCache[key] = CachedSeries(candles: trimmed, cachedAt: savedAt)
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
            let calendar = utcCalendar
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
            return candles
        default:
            let cutoff = now - range.windowSeconds
            let trimmed = candles.filter { $0.time >= cutoff }
            return trimmed.isEmpty ? candles : trimmed
        }
    }

    nonisolated static func normalize(_ symbol: String) -> String {
        let utf8 = symbol.utf8
        if !utf8.isEmpty {
            var isFastASCII = true
            var isFirst = true
            var lastByte: UInt8 = 0
            for byte in utf8 {
                if byte >= 0x80 || byte == 0x2F || (byte >= 0x61 && byte <= 0x7A) {
                    isFastASCII = false
                    break
                }
                if isFirst {
                    if byte <= 0x20 {
                        isFastASCII = false
                        break
                    }
                    isFirst = false
                }
                lastByte = byte
            }
            if isFastASCII && lastByte > 0x20 {
                return symbol
            }
        }
        let cleaned = symbol.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "")
        return ChartSymbolCatalog.isIranStock(cleaned) ? cleaned : cleaned.uppercased()
    }
}
