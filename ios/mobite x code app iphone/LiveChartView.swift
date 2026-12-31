import SwiftUI
import JavaScriptCore
import CoreText
import CryptoKit
import Observation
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
    var referenceStart: Double?

    static func reference(for leg: AnalysisCallout) -> ChartOverlay? {
        let delta = leg.startPrice - leg.endPrice
        guard leg.startTime < leg.endTime, leg.startPrice > 0, leg.endPrice > 0,
              delta.isFinite, delta != 0 else { return nil }
        let first = leg.endPrice + delta * 0.618
        let last = leg.endPrice + delta * 0.786
        return ChartOverlay(zoneLow: min(first, last), zoneHigh: max(first, last),
                            fib618: first, fib786: last, isBuy: delta < 0, referenceStart: leg.endTime)
    }
}

extension OteSignal {
    var chartOverlay: ChartOverlay {
        ChartOverlay(zoneLow: zoneLow, zoneHigh: zoneHigh, fib618: fib618, fib786: fib786, isBuy: isBuy)
    }
}

nonisolated private let chartPOSIXLocale = Locale(identifier: "en_US_POSIX")
nonisolated private let chartIntegerStyle = FloatingPointFormatStyle<Double>(locale: chartPOSIXLocale)
    .grouping(.automatic)
    .precision(.fractionLength(0))

nonisolated func chartTrimTrailingZeros(_ raw: String) -> String {
    guard raw.contains("."), !raw.contains("e"), !raw.contains("E") else { return raw }
    var out = raw
    while out.last == "0" { out.removeLast() }
    if out.last == "." { out.removeLast() }
    return out == "-0" ? "0" : out
}

nonisolated func chartTrimTrailingZerosInText(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if let space = trimmed.firstIndex(of: " ") {
        let head = chartTrimTrailingZeros(String(trimmed[..<space]))
        let tail = String(trimmed[space...])
        return head + tail
    }
    return chartTrimTrailingZeros(trimmed)
}

nonisolated func chartFormatPrice(_ value: Double) -> String {
    guard value.isFinite else { return "—" }
    let a = abs(value)
    if a == 0 { return "0" }
    if a >= 1000 {
        let formatted = value.formatted(.number.locale(chartPOSIXLocale).grouping(.automatic).precision(.fractionLength(0...2)))
        return formatted == "-0" ? "0" : formatted
    }
    let raw: String
    if a >= 1 { raw = String(format: "%.4f", value) }
    else if a >= 0.01 { raw = String(format: "%.5f", value) }
    else if a >= 0.0001 { raw = String(format: "%.7f", value) }
    else if a >= 0.00000001 { raw = String(format: "%.9f", value) }
    else { return String(format: "%.2e", value) }
    return chartTrimTrailingZeros(raw)
}

nonisolated func chartIntervalLabel(_ interval: String) -> String {
    switch interval {
    case "4h": return "4H"
    case "1d": return "1D"
    case "1w": return "1W"
    default: return interval
    }
}

// MARK: - Live Candle Feed (polls /api/klines + free direct Iran stock feeds)

private actor MofidGatewayState {
    static let shared = MofidGatewayState()

    private var clockOffsetMs: Int64 = 0
    private var tickerToISIN: [String: String] = [:]
    private var tickersLoadedAt: Date?
    private var tickersInFlight: Task<[String: String]?, Never>?

    func currentAcceptInfoHeader() -> String {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let adjustedMs = UInt64(max(0, nowMs + clockOffsetMs))
        let scaled = adjustedMs * 4_564_567
        return "\(scaled).3094776426"
    }

    func setClockOffset(serverEpochMs: Int64) {
        let localMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        clockOffsetMs = serverEpochMs - localMs
    }

    func cachedISIN(for normalizedSymbol: String) -> String? {
        guard let loaded = tickersLoadedAt, Date().timeIntervalSince(loaded) < 3600 else {
            return nil
        }
        return tickerToISIN[normalizedSymbol]
    }

    func storeTickers(_ mapping: [String: String]) {
        guard !mapping.isEmpty else { return }
        tickerToISIN = mapping
        tickersLoadedAt = Date()
    }

    func resolveOrLoadISIN(for normalizedSymbol: String, loader: @escaping @Sendable () async -> [String: String]?) async -> String? {
        if let cached = cachedISIN(for: normalizedSymbol) {
            return cached
        }
        let task: Task<[String: String]?, Never>
        if let existing = tickersInFlight {
            task = existing
        } else {
            let newTask = Task<[String: String]?, Never> {
                await loader()
            }
            tickersInFlight = newTask
            task = newTask
        }
        let mapping = await task.value
        if tickersInFlight == task {
            tickersInFlight = nil
        }
        if let mapping, !mapping.isEmpty {
            storeTickers(mapping)
            return mapping[normalizedSymbol]
        }
        return tickerToISIN[normalizedSymbol]
    }
}

@MainActor
final class CandleFeed: ObservableObject {
    @Published var candles: [Candle] = [] {
        didSet { localAnalysisCache = nil }
    }

    // A nil analysis is also a valid result. Invalidate on every mutation, including live ticks.
    private struct LocalAnalysisCache {
        let geometry: AnalysisGeometry?
    }
    private var localAnalysisCache: LocalAnalysisCache?

    func localAnalysis() -> AnalysisGeometry? {
        guard candles.count >= 40 else { return nil }
        if let localAnalysisCache { return localAnalysisCache.geometry }
        let geometry = LocalStructureOverlay.analyze(candles: candles)
        localAnalysisCache = LocalAnalysisCache(geometry: geometry)
        return geometry
    }
    @Published var errorMessage: String?
    @Published var isDisplayingCached = false
    private var hasLoadedFreshNetworkData = false
    private var loadedCacheKey: String?

    nonisolated private struct CachedCandles: Codable, Sendable {
        let candles: [Candle]
        let savedAt: Date
    }

    private static var recentCandles: [String: CachedCandles] = [:]
    private static var lastDiskWriteAt: [String: Date] = [:]
    private static var inFlightLoads: [String: Task<Result<[Candle], CandleLoadFailure>, Never>] = [:]
    private static var lastPrefetchAttempt: [String: Date] = [:]
    nonisolated private static let session: URLSession = AppNetwork.session

    nonisolated private enum CandleLoadFailure: Error {
        case message(String)
        case staleCrypto
        case cancelled
    }

    nonisolated private static func intervalSeconds(_ interval: String) -> TimeInterval? {
        guard let unit = interval.last, let value = Double(interval.dropLast()), value > 0 else { return nil }
        switch unit {
        case "m": return value * 60
        case "h": return value * 3600
        case "d": return value * 86400
        case "w": return value * 604800
        case "M": return value * 2592000
        default: return nil
        }
    }

    nonisolated private static func diskCacheURL(for cacheKey: String) -> URL {
        let digest = SHA256.hash(data: Data(cacheKey.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return URL.cachesDirectory
            .appending(path: "CandleCache", directoryHint: .isDirectory)
            .appending(path: "\(hex).json")
    }

    nonisolated static func sanitizeCandles(_ raw: [Candle]) -> [Candle] {
        guard !raw.isEmpty else { return [] }
        let ordered = zip(raw, raw.dropFirst()).allSatisfy { $0.time <= $1.time }
            ? raw
            : raw.sorted { $0.time < $1.time }
        var out: [Candle] = []
        out.reserveCapacity(ordered.count)
        for c in ordered {
            guard c.time.isFinite, c.close.isFinite, c.close > 0 else { continue }
            let prevClose = out.last?.close
            var repairedOpen = (c.open.isFinite && c.open > 0) ? c.open : (prevClose ?? c.close)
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
            out.append(Candle(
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

    private static func filterCached(_ entry: CachedCandles?, interval: String, requiresFreshCrypto: Bool) -> CachedCandles? {
        guard let entry, !entry.candles.isEmpty else { return nil }
        let clean = sanitizeCandles(entry.candles)
        guard !clean.isEmpty else { return nil }
        if let duration = intervalSeconds(interval) {
            if requiresFreshCrypto, let last = clean.last {
                let maxDisplayAge = max(duration * 4, 900)
                if Date().timeIntervalSince1970 - last.time > maxDisplayAge {
                    return nil
                }
            } else if duration < 14400, Date().timeIntervalSince(entry.savedAt) > 12 * 3600 {
                // Intraday cached bars older than 12h (e.g. from a weekend/holiday session) should not flash before fresh 500 bars arrive.
                return nil
            }
        }
        return CachedCandles(candles: clean, savedAt: entry.savedAt)
    }

    private static func readCachedMemory(for cacheKey: String, interval: String, requiresFreshCrypto: Bool) -> CachedCandles? {
        filterCached(recentCandles[cacheKey], interval: interval, requiresFreshCrypto: requiresFreshCrypto)
    }

    /// Share fresh in-memory candles with the Watchlist/Market detail chart to avoid duplicate fetches.
    static func cachedCandlesForMarket(symbol: String, interval: String) -> (candles: [MarketCandle], savedAt: Date)? {
        let targetSym = MarketDataService.normalize(symbol)
        let targetTF = interval
        var best: CachedCandles?
        for (key, entry) in recentCandles {
            let parts = key.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count >= 4,
                  MarketDataService.normalize(String(parts[1])) == targetSym,
                  String(parts[2]) == targetTF,
                  !entry.candles.isEmpty else { continue }
            if best == nil || entry.savedAt > best!.savedAt {
                best = entry
            }
        }
        guard let best else { return nil }
        let mapped = best.candles.map {
            MarketCandle(time: $0.time, open: $0.open, high: $0.high, low: $0.low, close: $0.close, volume: $0.volume)
        }
        return (mapped, best.savedAt)
    }

    private static func readCachedAsync(for cacheKey: String, interval: String, requiresFreshCrypto: Bool) async -> CachedCandles? {
        if let mem = recentCandles[cacheKey] {
            return filterCached(mem, interval: interval, requiresFreshCrypto: requiresFreshCrypto)
        }
        let url = diskCacheURL(for: cacheKey)
        let disk: CachedCandles? = await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(CachedCandles.self, from: data)
        }.value
        if let disk, recentCandles[cacheKey] == nil {
            recentCandles[cacheKey] = disk
        }
        return filterCached(disk ?? recentCandles[cacheKey], interval: interval, requiresFreshCrypto: requiresFreshCrypto)
    }

    private static func writeCached(_ candles: [Candle], for cacheKey: String) {
        let now = Date()
        let entry = CachedCandles(candles: candles, savedAt: now)
        recentCandles[cacheKey] = entry
        if recentCandles.count > 40,
           let oldest = recentCandles.min(by: { $0.value.savedAt < $1.value.savedAt })?.key {
            recentCandles.removeValue(forKey: oldest)
            lastDiskWriteAt.removeValue(forKey: oldest)
        }
        if let lastWrite = lastDiskWriteAt[cacheKey], now.timeIntervalSince(lastWrite) < 20 {
            return
        }
        lastDiskWriteAt[cacheKey] = now
        if lastDiskWriteAt.count > 64 {
            lastDiskWriteAt = lastDiskWriteAt.filter { now.timeIntervalSince($0.value) < 180 }
        }
        let url = diskCacheURL(for: cacheKey)
        Task.detached(priority: .utility) {
            guard let encoded = try? JSONEncoder().encode(entry) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? encoded.write(to: url, options: .atomic)
        }
    }

    private static func mergeCandles(existing: [Candle], incoming: [Candle], maxCount: Int, intervalSeconds: TimeInterval? = nil) -> [Candle] {
        guard !existing.isEmpty else {
            return incoming.count > maxCount ? Array(incoming.suffix(maxCount)) : incoming
        }
        guard let firstIncomingTime = incoming.first?.time else { return existing }
        if firstIncomingTime <= existing.first!.time && incoming.count >= existing.count {
            return incoming.count > maxCount ? Array(incoming.suffix(maxCount)) : incoming
        }
        // Binary search the first index where existing[i].time >= firstIncomingTime (O(log n)).
        var lo = 0
        var hi = existing.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if existing[mid].time < firstIncomingTime {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        if lo > 0 {
            let seamGap = firstIncomingTime - existing[lo - 1].time
            let barDuration = intervalSeconds ?? 300
            let maxAllowedGap = barDuration < 14400 ? max(barDuration * 96, 72 * 3600) : max(barDuration * 60, 30 * 86400)
            if seamGap > maxAllowedGap {
                return incoming.count > maxCount ? Array(incoming.suffix(maxCount)) : incoming
            }
        }
        let combined = existing[..<lo] + incoming
        return combined.count > maxCount ? Array(combined.suffix(maxCount)) : Array(combined)
    }

    static func prefetch(baseURL: String, symbol: String, interval: String, requiresFreshCrypto: Bool = false) async {
        let isIran = ChartSymbolCatalog.isIranStock(symbol)
        guard isIran || !baseURL.isEmpty else { return }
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
        if inFlightLoads["\(cacheKey)|lim=500"] != nil { return }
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

    nonisolated private static func decodeAndValidateCandles(
        data: Data,
        statusCode: Int,
        symbol: String,
        interval: String,
        requiresFreshCrypto: Bool
    ) -> Result<[Candle], CandleLoadFailure> {
        let decoded = try? JSONDecoder().decode(KlinesResponse.self, from: data)
        guard (200...299).contains(statusCode) else {
            if let serverError = decoded?.error, !serverError.isEmpty {
                let lower = serverError.lowercased()
                if lower.contains("brsapi") {
                    return .failure(.message("دریافت دادهٔ بورس ایران از سرور با خطای دسترسی سرویس BrsApi متوقف شد (\(serverError)). اشتراک یا کلید BrsApi در سرور AI Studio باید بررسی شود."))
                }
                return .failure(.message("دریافت کندل‌ها ناموفق بود (HTTP \(statusCode)): \(serverError)"))
            }
            return .failure(.message("دریافت کندل‌ها ناموفق بود (HTTP \(statusCode))."))
        }
        guard let decoded else {
            return .failure(.message("خطا در خواندن پاسخ کندل‌های سرور."))
        }
        if let err = decoded.error {
            let lower = err.lowercased()
            if lower.contains("brsapi") {
                return .failure(.message("دریافت دادهٔ بورس ایران از سرور با خطای دسترسی سرویس BrsApi متوقف شد (\(err)). اشتراک یا کلید BrsApi در سرور AI Studio باید بررسی شود."))
            }
            return .failure(.message("سرور کندل‌ها را برنگرداند: \(err)"))
        }
        guard (decoded.symbol == nil || decoded.symbol?.uppercased() == symbol.uppercased()),
              (decoded.interval == nil || decoded.interval == interval) else {
            return .failure(.message("نماد یا تایم‌فریم دادهٔ سرور با چارت مطابقت ندارد."))
        }
        guard let list = decoded.candles, !list.isEmpty else {
            return .failure(.message("داده‌ای برای این نماد/تایم‌فریم نیست."))
        }
        let sorted = sanitizeCandles(list)
        guard !sorted.isEmpty else {
            return .failure(.message("داده‌ای برای این نماد/تایم‌فریم نیست."))
        }
        if requiresFreshCrypto, let last = sorted.last,
           let duration = intervalSeconds(interval),
           Date().timeIntervalSince1970 - last.time > max(duration * 2, 300) {
            return .failure(.staleCrypto)
        }
        return .success(sorted)
    }

    nonisolated private static let knownIranStockISINs: [String: String] = [
        "فولاد": "IRO1FOLD0001",
        "فملی": "IRO1MSMI0001",
        "شستا": "IRO1TAMN0001",
        "فارس": "IRO1PKLJ0001",
        "شبندر": "IRO1PNBA0001",
        "شپنا": "IRO1PNES0001",
        "وبملت": "IRO1BMLT0001",
        "وتجارت": "IRO1BTEJ0001",
        "خودرو": "IRO1IKCO0001",
        "خساپا": "IRO1SIPA0001"
    ]

    nonisolated private static let browserUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    nonisolated private struct MofidHistoryResponse: Decodable {
        let s: String?
        let t: [Double]?
        let o: [Double]?
        let h: [Double]?
        let l: [Double]?
        let c: [Double]?
        let v: [Double]?
    }

    nonisolated private struct MofidTickerRow: Decodable {
        let i: String?
        let s: String?
        let t: String?
    }

    nonisolated private struct MofidTickersWrapper: Decodable {
        let data: [MofidTickerRow]?
    }

    nonisolated private struct TsetmcSearchWrapper: Decodable {
        let instrumentSearch: [TsetmcSearchRow]?
    }

    nonisolated private struct TsetmcSearchRow: Decodable {
        let insCode: String?
        let lVal18AFC: String?

        enum CodingKeys: String, CodingKey {
            case insCode, lVal18AFC
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            lVal18AFC = try? c.decode(String.self, forKey: .lVal18AFC)
            if let s = try? c.decode(String.self, forKey: .insCode) {
                insCode = s
            } else if let n = try? c.decode(Int64.self, forKey: .insCode) {
                insCode = String(n)
            } else {
                insCode = nil
            }
        }
    }

    nonisolated private struct TsetmcDailyWrapper: Decodable {
        let closingPriceDaily: [TsetmcDailyRow]?
    }

    nonisolated private struct TsetmcDailyRow: Decodable {
        let dEven: Int?
        let priceFirst: Double?
        let priceMax: Double?
        let priceMin: Double?
        let pDrCotVal: Double?
        let pClosing: Double?
        let qTotTran5J: Double?
    }

    nonisolated private static func normalizeIranSymbol(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["TSE:", "IR:", "TSE_", "tse:", "ir:", "tse_"] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
                break
            }
        }
        return s
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "\u{200C}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func mofidResolution(for interval: String) -> String {
        switch interval.lowercased() {
        case "5m": return "5"
        case "15m": return "15"
        case "30m": return "30"
        case "1h": return "60"
        case "1w": return "1W"
        default: return "1D"
        }
    }

    nonisolated private static func resolveIranISIN(for rawSymbol: String) async -> String? {
        let clean = normalizeIranSymbol(rawSymbol)
        guard !clean.isEmpty else { return nil }
        if clean.hasPrefix("IR"), clean.count >= 10, clean.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
            return clean.uppercased()
        }
        if let known = knownIranStockISINs[clean] {
            return known
        }
        return await MofidGatewayState.shared.resolveOrLoadISIN(for: clean) {
            guard let url = URL(string: "https://bv.emofid.com/gateway/stockTickers") else { return nil }
            var req = URLRequest(url: url)
            req.timeoutInterval = 12
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("https://bv.emofid.com/market", forHTTPHeaderField: "Referer")
            req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            req.setValue(await MofidGatewayState.shared.currentAcceptInfoHeader(), forHTTPHeaderField: "accept-info")

            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                return nil
            }
            return await Task.detached(priority: .userInitiated) {
                let rows: [MofidTickerRow]?
                if let direct = try? JSONDecoder().decode([MofidTickerRow].self, from: data) {
                    rows = direct
                } else {
                    rows = (try? JSONDecoder().decode(MofidTickersWrapper.self, from: data))?.data
                }
                guard let rows, !rows.isEmpty else { return nil }
                let preferredOrder: [String: Int] = [
                    "CommonStock": 0,
                    "IndexOverall": 1,
                    "etfstock": 2,
                    "etfgold": 2,
                    "LeveragedEtf": 2,
                    "etffixedincome": 3,
                    "Right": 4
                ]
                var bestBySymbol: [String: (rank: Int, isin: String)] = [:]
                bestBySymbol.reserveCapacity(rows.count)
                for row in rows {
                    guard let isin = row.i, !isin.isEmpty,
                          let sym = row.s else { continue }
                    let key = normalizeIranSymbol(sym)
                    guard !key.isEmpty else { continue }
                    let rank = preferredOrder[row.t ?? ""] ?? 5
                    if let existing = bestBySymbol[key], existing.rank <= rank { continue }
                    bestBySymbol[key] = (rank, isin)
                }
                return bestBySymbol.mapValues(\.isin)
            }.value
        }
    }

    nonisolated private static func fetchIranCandlesFromMofid(
        symbol: String,
        interval: String,
        limitCount: Int
    ) async -> [Candle]? {
        guard let isin = await resolveIranISIN(for: symbol) else { return nil }
        let resolution = mofidResolution(for: interval)
        let lookbackDays: Int
        switch resolution {
        case "1D":
            lookbackDays = limitCount <= 150 ? 280 : (limitCount <= 550 ? 1050 : 2900)
        case "1W":
            lookbackDays = limitCount <= 150 ? 1200 : 3650
        default:
            lookbackDays = max(14, min(90, limitCount / 4))
        }
        let toSec = Int64(Date().timeIntervalSince1970)
        let fromSec = toSec - Int64(lookbackDays) * 86_400

        var comps = URLComponents(string: "https://bv.emofid.com/gateway/quotes/history")
        comps?.queryItems = [
            URLQueryItem(name: "symbol", value: isin),
            URLQueryItem(name: "resolution", value: resolution),
            URLQueryItem(name: "from_time", value: String(fromSec)),
            URLQueryItem(name: "to_time", value: String(toSec)),
            URLQueryItem(name: "adjusted", value: "true")
        ]
        guard let url = comps?.url else { return nil }

        for attempt in 0..<2 {
            if Task.isCancelled { return nil }
            var req = URLRequest(url: url)
            req.timeoutInterval = 12
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("https://bv.emofid.com/market", forHTTPHeaderField: "Referer")
            req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            req.setValue(await MofidGatewayState.shared.currentAcceptInfoHeader(), forHTTPHeaderField: "accept-info")

            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse else {
                return nil
            }
            if http.statusCode == 401 && attempt == 0 {
                if let epochURL = URL(string: "https://bv.emofid.com/gateway/epoch") {
                    var epochReq = URLRequest(url: epochURL)
                    epochReq.timeoutInterval = 8
                    epochReq.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
                    epochReq.setValue("https://bv.emofid.com/market", forHTTPHeaderField: "Referer")
                    if let (epochData, epochResp) = try? await session.data(for: epochReq),
                       let epochHTTP = epochResp as? HTTPURLResponse,
                       (200...299).contains(epochHTTP.statusCode),
                       let raw = String(data: epochData, encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: "\"", with: ""),
                       let serverMs = Int64(raw) {
                        await MofidGatewayState.shared.setClockOffset(serverEpochMs: serverMs)
                        continue
                    }
                }
                return nil
            }
            guard (200...299).contains(http.statusCode) else { return nil }

            let parsed: [Candle]? = await Task.detached(priority: .userInitiated) {
                guard let decoded = try? JSONDecoder().decode(MofidHistoryResponse.self, from: data),
                      decoded.s == "ok",
                      let ts = decoded.t, let os = decoded.o, let hs = decoded.h, let ls = decoded.l, let cs = decoded.c else {
                    return nil
                }
                let vs = decoded.v
                let count = min(ts.count, os.count, hs.count, ls.count, cs.count)
                var out: [Candle] = []
                out.reserveCapacity(count)
                for idx in 0..<count {
                    let t = ts[idx]
                    let o = os[idx]
                    let h = hs[idx]
                    let l = ls[idx]
                    let c = cs[idx]
                    guard t.isFinite, o.isFinite, h.isFinite, l.isFinite, c.isFinite,
                          o > 0, h > 0, l > 0, c > 0 else { continue }
                    let vol = (vs != nil && idx < vs!.count && vs![idx].isFinite && vs![idx] >= 0) ? vs![idx] : nil
                    out.append(Candle(time: t, open: o, high: max(h, o, c), low: min(l, o, c), close: c, volume: vol))
                }
                guard !out.isEmpty else { return nil }
                out.sort { $0.time < $1.time }
                return out.count > limitCount ? Array(out.suffix(limitCount)) : out
            }.value
            if let parsed, !parsed.isEmpty {
                return parsed
            }
            return nil
        }
        return nil
    }

    nonisolated private static let tehranGregorianCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 12_600) ?? .current
        return cal
    }()

    nonisolated private static func tehranOpenTimestamp(dEven: Int) -> Double? {
        let year = dEven / 10_000
        let month = (dEven / 100) % 100
        let day = dEven % 100
        guard year >= 1990, (1...12).contains(month), (1...31).contains(day) else { return nil }
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = 9
        comps.minute = 0
        comps.second = 0
        return tehranGregorianCalendar.date(from: comps)?.timeIntervalSince1970
    }

    nonisolated private static func fetchIranCandlesFromTSETMC(
        symbol: String,
        limitCount: Int
    ) async -> [Candle]? {
        let clean = normalizeIranSymbol(symbol)
        guard !clean.isEmpty,
              let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let searchURL = URL(string: "https://cdn.tsetmc.com/api/Instrument/GetInstrumentSearch/\(encoded)") else {
            return nil
        }
        var searchReq = URLRequest(url: searchURL)
        searchReq.timeoutInterval = 8
        searchReq.cachePolicy = .reloadIgnoringLocalCacheData
        searchReq.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        searchReq.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")

        guard let (searchData, searchResp) = try? await session.data(for: searchReq),
              let searchHTTP = searchResp as? HTTPURLResponse,
              (200...299).contains(searchHTTP.statusCode) else {
            return nil
        }
        let insCode: String? = await Task.detached(priority: .userInitiated) {
            let rows = (try? JSONDecoder().decode(TsetmcSearchWrapper.self, from: searchData))?.instrumentSearch ?? []
            if let exact = rows.first(where: {
                guard let name = $0.lVal18AFC else { return false }
                return normalizeIranSymbol(name) == clean
            }) {
                return exact.insCode
            }
            return rows.first?.insCode
        }.value
        guard let insCode, !insCode.isEmpty,
              let histURL = URL(string: "https://cdn.tsetmc.com/api/ClosingPrice/GetClosingPriceDailyList/\(insCode)/0") else {
            return nil
        }

        var histReq = URLRequest(url: histURL)
        histReq.timeoutInterval = 10
        histReq.cachePolicy = .reloadIgnoringLocalCacheData
        histReq.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        histReq.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")

        guard let (histData, histResp) = try? await session.data(for: histReq),
              let histHTTP = histResp as? HTTPURLResponse,
              (200...299).contains(histHTTP.statusCode) else {
            return nil
        }
        return await Task.detached(priority: .userInitiated) {
            guard let rows = (try? JSONDecoder().decode(TsetmcDailyWrapper.self, from: histData))?.closingPriceDaily else {
                return nil
            }
            var out: [Candle] = []
            out.reserveCapacity(rows.count)
            for row in rows {
                guard let dEven = row.dEven,
                      let ts = tehranOpenTimestamp(dEven: dEven),
                      let rawClose = row.pDrCotVal ?? row.pClosing,
                      rawClose.isFinite, rawClose > 0 else { continue }
                let rawOpen = (row.priceFirst ?? rawClose) > 0 ? (row.priceFirst ?? rawClose) : rawClose
                let rawHigh = max(row.priceMax ?? rawClose, rawOpen, rawClose)
                let rawLow = min((row.priceMin ?? rawClose) > 0 ? (row.priceMin ?? rawClose) : rawClose, rawOpen, rawClose)
                let vol = (row.qTotTran5J ?? -1) >= 0 ? row.qTotTran5J : nil
                out.append(Candle(time: ts, open: rawOpen, high: rawHigh, low: rawLow, close: rawClose, volume: vol))
            }
            guard !out.isEmpty else { return nil }
            out.sort { $0.time < $1.time }
            return out.count > limitCount ? Array(out.suffix(limitCount)) : out
        }.value
    }

    nonisolated private static func fetchIranStockCandlesDirectly(
        symbol: String,
        interval: String,
        limitCount: Int
    ) async -> [Candle]? {
        guard interval == "1d" else {
            return await fetchIranCandlesFromMofid(symbol: symbol, interval: interval, limitCount: limitCount)
        }
        return await withTaskGroup(of: [Candle]?.self) { group in
            group.addTask {
                let rows = await fetchIranCandlesFromMofid(symbol: symbol, interval: interval, limitCount: limitCount)
                return (rows?.isEmpty == false) ? rows : nil
            }
            group.addTask {
                let rows = await fetchIranCandlesFromTSETMC(symbol: symbol, limitCount: limitCount)
                return (rows?.isEmpty == false) ? rows : nil
            }
            for await result in group {
                if let result, !result.isEmpty {
                    group.cancelAll()
                    return result
                }
            }
            return nil
        }
    }

    /// Internal bridge for the StructuraMarket layer so it reuses the same direct
    /// Iran-stock candle source (Mofid / TSETMC) as the rest of the app.
    nonisolated static func fetchIranCandlesDirectly(symbol: String, interval: String, limit: Int) async -> [Candle]? {
        await fetchIranStockCandlesDirectly(symbol: symbol, interval: interval, limitCount: limit)
    }

    private static func fetchSharedCandles(
        baseURL: String,
        symbol: String,
        interval: String,
        requestLimit: String,
        cacheKey: String,
        requiresFreshCrypto: Bool
    ) async -> Result<[Candle], CandleLoadFailure> {
        let inFlightKey = "\(cacheKey)|lim=\(requestLimit)"
        if let existingTask = inFlightLoads[inFlightKey] {
            return await existingTask.value
        }
        let isIran = ChartSymbolCatalog.isIranStock(symbol)
        let limitCount = Int(requestLimit) ?? 500
        let task = Task<Result<[Candle], CandleLoadFailure>, Never> {
            if isIran {
                if let direct = await Self.fetchIranStockCandlesDirectly(
                    symbol: symbol,
                    interval: interval,
                    limitCount: limitCount
                ), !direct.isEmpty {
                    return .success(direct)
                }
                if Task.isCancelled { return .failure(.cancelled) }
                if baseURL.isEmpty {
                    return .failure(.message("دریافت مستقیم کندل‌های بورس ایران از منبع رایگان (مفید / TSETMC) ناموفق بود."))
                }
            }
            guard var comps = URLComponents(string: baseURL) else {
                return .failure(.message("آدرس سرور معتبر نیست."))
            }
            let prefix = comps.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            comps.percentEncodedPath = (prefix.isEmpty ? "" : "/" + prefix) + "/api/klines"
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
                    let statusCode = http.statusCode
                    return await Task.detached(priority: .userInitiated) {
                        Self.decodeAndValidateCandles(
                            data: data,
                            statusCode: statusCode,
                            symbol: symbol,
                            interval: interval,
                            requiresFreshCrypto: requiresFreshCrypto
                        )
                    }.value
                } catch let urlError as URLError where urlError.code == .cancelled {
                    return .failure(.cancelled)
                } catch let urlError as URLError where attempt == 0 && (
                    urlError.code == .networkConnectionLost ||
                    urlError.code == .cannotConnectToHost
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
        inFlightLoads[inFlightKey] = task
        let result = await task.value
        inFlightLoads.removeValue(forKey: inFlightKey)
        return result
    }

    func reset() {
        candles = []
        errorMessage = nil
        isDisplayingCached = false
        hasLoadedFreshNetworkData = false
        loadedCacheKey = nil
    }

    static func cancelInFlightLoads() {
        for task in inFlightLoads.values {
            task.cancel()
        }
        inFlightLoads.removeAll()
    }

    /// Clear in-memory and disk candle caches (used by Settings cache reset).
    static func clearCache() {
        recentCandles.removeAll()
        let dir = URL.cachesDirectory.appending(path: "CandleCache", directoryHint: .isDirectory)
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    /// Patch the forming candle's close/high/low with a live WebSocket tick price.
    func applyLivePrice(_ price: Double) {
        guard price.isFinite, price > 0, !candles.isEmpty else { return }
        let idx = candles.count - 1
        let last = candles[idx]
        let prevClose = candles.count >= 2 ? candles[candles.count - 2].close : price
        let safeOpen = (last.open.isFinite && last.open > 0) ? last.open : prevClose
        let safeHigh = max((last.high.isFinite && last.high > 0) ? last.high : safeOpen, safeOpen, price)
        let safeLow = min((last.low.isFinite && last.low > 0) ? last.low : min(safeOpen, price), safeOpen, price)
        guard last.close != price || safeOpen != last.open || safeHigh != last.high || safeLow != last.low else { return }
        candles[idx] = Candle(
            time: last.time,
            open: safeOpen,
            high: safeHigh,
            low: safeLow,
            close: price,
            volume: last.volume
        )
    }

    /// Apply a live Binance `@kline` snapshot: updates the forming bar in place or appends a new bar on rollover.
    func applyLiveKline(_ kline: Candle) {
        guard kline.open.isFinite, kline.high.isFinite, kline.low.isFinite, kline.close.isFinite,
              kline.open > 0, kline.high > 0, kline.low > 0, kline.close > 0,
              !candles.isEmpty else { return }
        let idx = candles.count - 1
        let last = candles[idx]
        if kline.time == last.time {
            guard last != kline else { return }
            candles[idx] = kline
        } else if kline.time > last.time {
            candles.append(kline)
            if candles.count > 2500 {
                candles.removeFirst(candles.count - 2500)
            }
        }
    }

    func hydrateFromCache(baseURL: String, symbol: String, interval: String, includeHistory: Bool = false, requiresFreshCrypto: Bool = false) {
        let cacheKey = "\(baseURL)|\(symbol)|\(interval)|\(includeHistory)"
        if loadedCacheKey != cacheKey {
            loadedCacheKey = cacheKey
            hasLoadedFreshNetworkData = false
        }
        errorMessage = nil
        // Paint immediately from memory or shared MarketDataService cache (stale-while-revalidate);
        // freshness is validated asynchronously during `load(...)`.
        if let cached = Self.readCachedMemory(for: cacheKey, interval: interval, requiresFreshCrypto: false) {
            candles = cached.candles
            isDisplayingCached = Date().timeIntervalSince(cached.savedAt) >= 6
        } else if !includeHistory,
                  let shared = MarketDataService.shared.cachedCandles(symbol: symbol, interval: interval),
                  let filtered = Self.filterCached(CachedCandles(candles: shared.candles, savedAt: shared.savedAt), interval: interval, requiresFreshCrypto: false) {
            candles = filtered.candles
            isDisplayingCached = Date().timeIntervalSince(filtered.savedAt) >= 6
        } else {
            candles = []
            isDisplayingCached = false
        }
    }

    func load(baseURL: String, symbol: String, interval: String, includeHistory: Bool = false, requiresFreshCrypto: Bool = false) async {
        guard ChartSymbolCatalog.isIranStock(symbol) || !baseURL.isEmpty else {
            errorMessage = "آدرس سرور معتبر نیست."
            return
        }
        let cacheKey = "\(baseURL)|\(symbol)|\(interval)|\(includeHistory)"
        if loadedCacheKey != cacheKey {
            loadedCacheKey = cacheKey
            hasLoadedFreshNetworkData = false
        }
        if candles.isEmpty,
           let cached = await Self.readCachedAsync(for: cacheKey, interval: interval, requiresFreshCrypto: false) {
            if Task.isCancelled { return }
            candles = cached.candles
            isDisplayingCached = Date().timeIntervalSince(cached.savedAt) >= 6
        }
        // Skip immediate duplicate network hit if prefetched within the last 5 seconds
        if !includeHistory,
           let mem = Self.recentCandles[cacheKey],
           Date().timeIntervalSince(mem.savedAt) < 5,
           mem.candles.count >= 120 {
            if candles != mem.candles { candles = mem.candles }
            hasLoadedFreshNetworkData = true
            isDisplayingCached = false
            if errorMessage != nil { errorMessage = nil }
            return
        }

        let isDeltaRefresh = hasLoadedFreshNetworkData && !includeHistory && candles.count >= 200
        let requestLimit = includeHistory ? "1500" : (isDeltaRefresh ? "120" : "500")
        let result = await Self.fetchSharedCandles(
            baseURL: baseURL, symbol: symbol, interval: interval,
            requestLimit: requestLimit, cacheKey: cacheKey, requiresFreshCrypto: requiresFreshCrypto
        )
        if Task.isCancelled { return }
        switch result {
        case .success(let sorted):
            let updated: [Candle]
            if includeHistory || !isDeltaRefresh {
                updated = sorted
            } else {
                updated = Self.mergeCandles(
                    existing: candles,
                    incoming: sorted,
                    maxCount: 1500,
                    intervalSeconds: Self.intervalSeconds(interval)
                )
            }
            hasLoadedFreshNetworkData = true
            let didChange = candles != updated
            if didChange {
                candles = updated
                Self.writeCached(updated, for: cacheKey)
            } else {
                // Keep savedAt fresh in RAM without redundant disk encode/write.
                Self.recentCandles[cacheKey] = CachedCandles(candles: updated, savedAt: Date())
            }
            isDisplayingCached = false
            if errorMessage != nil { errorMessage = nil }
        case .failure(.staleCrypto):
            candles = []
            isDisplayingCached = false
            Self.recentCandles.removeValue(forKey: cacheKey)
            Self.lastDiskWriteAt.removeValue(forKey: cacheKey)
            let removeURL = Self.diskCacheURL(for: cacheKey)
            Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: removeURL)
            }
            errorMessage = "کندل‌های دریافتی قدیمی هستند؛ چارت زنده قابل نمایش نیست."
        case .failure(.message(let message)):
            errorMessage = message
        case .failure(.cancelled):
            return
        }
    }

    struct DailyQuoteSnapshot: Codable, Hashable {
        let price: Double
        let change: Double
        let changePct: Double
        let updatedAt: Date
    }

    private static var quoteSnapshots: [String: DailyQuoteSnapshot] = [:]
    private static let tehranCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tehran") ?? TimeZone(secondsFromGMT: 12_600) ?? .current
        return cal
    }()

    private static func isTehranMarketHours(now: Date = Date()) -> Bool {
        let comps = tehranCalendar.dateComponents([.weekday, .hour, .minute], from: now)
        guard let weekday = comps.weekday, let hour = comps.hour, let minute = comps.minute else { return true }
        // TSE is open Saturday (7) through Wednesday (4), 09:00–12:30 Tehran time.
        let isTradingDay = weekday == 7 || (1...4).contains(weekday)
        guard isTradingDay else { return false }
        let minutes = hour * 60 + minute
        return minutes >= 8 * 60 + 45 && minutes <= 13 * 60
    }

    private static func quoteFromCandles(_ candles: [Candle], timestamp: Date = Date()) -> DailyQuoteSnapshot? {
        guard let last = candles.last else { return nil }
        let prev = candles.count >= 2 ? candles[candles.count - 2].close : last.open
        let change = last.close - prev
        let pct = prev != 0 ? (change / prev) * 100 : 0
        return DailyQuoteSnapshot(price: last.close, change: change, changePct: pct, updatedAt: timestamp)
    }

    static func fetchDailyQuote(baseURL: String, symbol: String) async -> DailyQuoteSnapshot? {
        let quoteKey = "quote|\(baseURL)|\(symbol)"
        let cacheKey = "\(baseURL)|\(symbol)|1d|false"
        let isIran = ChartSymbolCatalog.isIranStock(symbol)
        let now = Date()
        let quoteTTL: TimeInterval = isIran ? (isTehranMarketHours(now: now) ? 60 : 600) : 8

        if let mem = recentCandles[cacheKey],
           now.timeIntervalSince(mem.savedAt) < quoteTTL,
           let snap = quoteFromCandles(mem.candles, timestamp: mem.savedAt) {
            quoteSnapshots[quoteKey] = snap
            return snap
        }
        if let cachedQuote = quoteSnapshots[quoteKey],
           now.timeIntervalSince(cachedQuote.updatedAt) < quoteTTL {
            return cachedQuote
        }

        if isIran {
            let result = await fetchSharedCandles(
                baseURL: baseURL,
                symbol: symbol,
                interval: "1d",
                requestLimit: "10",
                cacheKey: quoteKey,
                requiresFreshCrypto: false
            )
            if case .success(let candles) = result, let snap = quoteFromCandles(candles) {
                quoteSnapshots[quoteKey] = snap
                if quoteSnapshots.count > 128 {
                    quoteSnapshots = quoteSnapshots.filter { now.timeIntervalSince($0.value.updatedAt) < 900 }
                }
                return snap
            }
            return quoteSnapshots[quoteKey]
        }

        guard !baseURL.isEmpty else { return nil }
        let result = await fetchSharedCandles(
            baseURL: baseURL,
            symbol: symbol,
            interval: "1d",
            requestLimit: "2",
            cacheKey: quoteKey,
            requiresFreshCrypto: false
        )
        if case .success(let candles) = result, let snap = quoteFromCandles(candles) {
            quoteSnapshots[quoteKey] = snap
            if quoteSnapshots.count > 128 {
                quoteSnapshots = quoteSnapshots.filter { now.timeIntervalSince($0.value.updatedAt) < 900 }
            }
            return snap
        }
        return quoteSnapshots[quoteKey]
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
            var minCandleLow = candles[0].low
            var maxCandleHigh = candles[0].high
            for c in candles.dropFirst() {
                if c.low < minCandleLow { minCandleLow = c.low }
                if c.high > maxCandleHigh { maxCandleHigh = c.high }
            }
            let low = min(minCandleLow, position.entry, position.stop, position.target)
            let high = max(maxCandleHigh, position.entry, position.stop, position.target)
            let margin = max((high - low) * 0.12, 1e-12)
            let labels = stride(from: candles.count - 1, through: 0, by: -max(1, candles.count / 5)).map { index in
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
    private static var isCrystalLight: Bool {
        AppAppearanceCache.isCrystalLight
    }

    static let background = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.075, green: 0.09, blue: 0.133, alpha: 1)
        }
        return isCrystalLight ? .white : .systemBackground
    })
    static let grid = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor.white.withAlphaComponent(0.09)
        }
        return isCrystalLight
            ? UIColor(red: 0.05, green: 0.09, blue: 0.16, alpha: 0.08)
            : UIColor.label.withAlphaComponent(0.10)
    })
    static let up = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.031, green: 0.6, blue: 0.506, alpha: 1)
        }
        return isCrystalLight
            ? UIColor(red: 0.02, green: 0.588, blue: 0.412, alpha: 1)
            : UIColor(red: 0.031, green: 0.6, blue: 0.506, alpha: 1)
    })
    static let down = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.949, green: 0.212, blue: 0.271, alpha: 1)
        }
        return isCrystalLight
            ? UIColor(red: 0.851, green: 0.176, blue: 0.125, alpha: 1)
            : UIColor(red: 0.949, green: 0.212, blue: 0.271, alpha: 1)
    })
    static let text = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor.white.withAlphaComponent(0.72)
        }
        return isCrystalLight
            ? UIColor(red: 0.18, green: 0.24, blue: 0.32, alpha: 0.90)
            : UIColor.label.withAlphaComponent(0.65)
    })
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
    var isTargetDraggable = false
    var isStopDraggable = false
    var showsTPStopBands = true
    var isLongSide: Bool? = nil
    var entryBadgeLabel: String? = nil
    var exitBadgeLabel: String? = nil
    var isProfitExit: Bool? = nil
    var drawExecutionSpan = false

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

nonisolated enum ChartPriceAxis {
    static func ticks(low: Double, high: Double, logarithmic: Bool) -> [Double] {
        guard low.isFinite, high.isFinite, high > low else { return [] }
        let target = (high - low) / 7
        let magnitude = pow(10.0, floor(log10(target)))
        guard magnitude > 0, magnitude.isFinite else { return [] }
        let ratio = target / magnitude
        let step = magnitude * (ratio < 1.5 ? 1 : ratio < 3.5 ? 2 : ratio < 7.5 ? 5 : 10)
        let first = ceil(low / step)
        if logarithmic, low > 0, high / low > 3 {
            // Round in each local price range so the bottom of a log axis stays populated.
            let start = log10(low)
            let span = log10(high) - start
            var result = [Double]()
            for i in 0...7 {
                let value = pow(10, start + span * Double(i) / 7)
                let unit = pow(10, floor(log10(value)) - (span < 2 ? 1 : 0))
                let tick = (value / unit).rounded() * unit
                guard tick >= low, tick <= high else { continue }
                if let last = result.last, log10(tick / last) < span / 12 { continue }
                result.append(tick)
            }
            return result
        }
        return (0...14).compactMap { index in
            let value = (first + Double(index)) * step
            return value >= low && value <= high ? value : nil
        }
    }

    static func compact(_ price: Double, span: Double) -> String {
        guard price.isFinite, span.isFinite, span > 0 else { return "—" }
        let size = abs(price)
        let (unit, suffix): (Double, String) = size >= 1e9 ? (1e9, "B") :
            size >= 1e6 ? (1e6, "M") : size >= 1e3 ? (1e3, "K") : (1, "")
        let scaled = price / unit
        let decimals = min(8, max(0, ceil(-log10(max(span / unit / 14, 1e-8)))))
        let digits = min(12, max(5, Int(decimals) + Int(floor(log10(max(abs(scaled), 1)))) + 1))
        if size > 0 && size < 0.0001 { return String(format: "%.4g", price) }
        return scaled.formatted(.number.grouping(.never).precision(.significantDigits(1...digits))) + suffix
    }
}

nonisolated struct ChartLayout {
    var slice: [Candle]
    /// Fractional slot offset before the first candle: enables continuous,
    /// 1:1 panning without re-slicing or rescaling the candles.
    var pad: Double
    var slots: Int
    var lo: Double
    var hi: Double
    var lastPrice: Double
    var lastIsUp: Bool
    var timeLabels: [ChartTimeLabel]
    var overlay: ChartOverlay?
    var position: ForwardChartPosition? = nil
    var analysis: AnalysisGeometry? = nil
    var approachPower: Double? = nil
    var originHunt: OriginHunt? = nil
    var returnHunt: Bool = false
    var intervalSeconds: Double = 300
    var serverStyle = false
    var isLogScale = false
    var priceReference: String?
    var compactAxis = false

    func axisText(_ value: Double) -> String {
        compactAxis ? ChartPriceAxis.compact(value, span: hi - lo) : priceText(value)
    }

    func yFraction(for price: Double) -> Double {
        if isLogScale, lo > 0, hi > 0, price > 0 {
            let lLo = log(lo)
            let lHi = log(hi)
            let span = max(lHi - lLo, 1e-12)
            return 1.0 - (log(price) - lLo) / span
        }
        let span = max(hi - lo, 1e-12)
        return 1.0 - (price - lo) / span
    }

    func price(atYFraction fraction: Double) -> Double {
        let clamped = 1.0 - fraction
        if isLogScale, lo > 0, hi > 0 {
            let lLo = log(lo)
            let lHi = log(hi)
            return exp(lLo + clamped * (lHi - lLo))
        }
        return lo + clamped * (hi - lo)
    }

    private static let fastFormatCache: [Int: String] = (0...15).reduce(into: [:]) { $0[$1] = "%.\($1)f" }

    func priceText(_ price: Double) -> String {
        guard serverStyle, let priceReference, let dot = priceReference.firstIndex(of: ".") else {
            return chartFormatPrice(price)
        }
        var decimals = 0
        var idx = priceReference.index(after: dot)
        while idx < priceReference.endIndex, priceReference[idx].isNumber, decimals < 15 {
            decimals += 1
            idx = priceReference.index(after: idx)
        }
        let raw = chartTrimTrailingZeros(String(format: Self.fastFormatCache[decimals] ?? "%.4f", price))
        if decimals >= 6 || abs(price) < 1000 || !price.isFinite {
            return raw
        }
        return Self.insertPOSIXGrouping(raw)
    }

    private static func insertPOSIXGrouping(_ raw: String) -> String {
        let isNegative = raw.hasPrefix("-")
        let body = isNegative ? raw.dropFirst() : raw[...]
        let intPart: Substring
        let fracPart: Substring
        if let dot = body.firstIndex(of: ".") {
            intPart = body[..<dot]
            fracPart = body[dot...]
        } else {
            intPart = body
            fracPart = ""
        }
        let intCount = intPart.count
        guard intCount > 3 else { return raw }
        var out = String()
        out.reserveCapacity(raw.count + (intCount - 1) / 3)
        if isNegative { out.append("-") }
        var remaining = intCount
        for ch in intPart {
            out.append(ch)
            remaining -= 1
            if remaining > 0 && remaining % 3 == 0 {
                out.append(",")
            }
        }
        out.append(contentsOf: fracPart)
        return out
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

    init(size: CGSize, serverStyle: Bool, compact: Bool = false) {
        if serverStyle {
            scale = max(size.width / 1280, 0.001)
            let logicalHeight = max(720, size.height / scale)
            origin = CGPoint(x: 16, y: 68)
            self.size = CGSize(width: 1264, height: logicalHeight - 68)
            axisWidth = min(250, max(compact ? 84 : 112, (compact ? 48 : 62) / scale))
            axisHeight = max(44, 44 / scale)
        } else {
            scale = 1
            origin = .zero
            self.size = size
            axisWidth = compact ? 48 : 58
            axisHeight = 44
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
    let axisFontSize = serverStyle ? max(10.5, 8 / frame.scale) : 8
    func priceFont(_ label: String, bold: Bool = false) -> Font {
        let size = min(axisFontSize, (axisW - 10) / (0.63 * CGFloat(max(1, label.count))))
        return serverStyle ? ServerChartFonts.mono(size, bold: bold)
            : Font.system(size: size, weight: bold ? .bold : .regular, design: .monospaced)
    }
    let axisText = serverStyle ? ServerChartStyle.axis : ChartPalette.text


    // Compute the scale bounds once per frame, shared by candles and overlays.
    let useLog = layout.isLogScale && layout.lo > 0 && layout.hi > 0
    let logLow = useLog ? log(layout.lo) : 0
    let logSpan = useLog ? max(log(layout.hi) - logLow, 1e-12) : 1
    let linearSpan = max(span, 1e-12)
    func yPos(_ price: Double) -> CGFloat {
        let fraction = useLog && price > 0
            ? (log(price) - logLow) / logSpan
            : (price - layout.lo) / linearSpan
        return plot.height * CGFloat(1 - fraction)
    }

    var reservedAxisYs: [CGFloat] = []
    if (serverStyle || layout.position == nil || layout.analysis != nil),
       layout.lastPrice >= layout.lo, layout.lastPrice <= layout.hi {
        reservedAxisYs.append(yPos(layout.lastPrice))
    }
    if let zone = layout.analysis?.oteZone {
        for price in [zone.fib618, zone.fib786] where price.isFinite {
            reservedAxisYs.append(yPos(price))
        }
    }
    if let pos = layout.position {
        reservedAxisYs.append(yPos(pos.entry))
        if pos.showsTPStopBands {
            reservedAxisYs.append(contentsOf: [pos.stop, pos.target].map(yPos))
        }
        if let exitPrice = pos.exitPrice, exitPrice.isFinite, exitPrice > 0 {
            reservedAxisYs.append(yPos(exitPrice))
        }
    }

    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(serverStyle ? .white : ChartPalette.background))

    // Horizontal grid + price axis (batched into a single Path draw call)
    var hGrid = Path()
    for price in ChartPriceAxis.ticks(low: layout.lo, high: layout.hi, logarithmic: layout.isLogScale) {
        let y = yPos(price)
        hGrid.move(to: CGPoint(x: 0, y: y))
        hGrid.addLine(to: CGPoint(x: plot.width, y: y))
        if reservedAxisYs.contains(where: { abs($0 - y) < (serverStyle ? max(18, 13 / frame.scale) : 11) }) { continue }
        let axisLabel = layout.axisText(price)
        ctx.draw(
            Text(axisLabel).font(priceFont(axisLabel)).foregroundColor(axisText),
            at: CGPoint(x: plot.width + 5, y: y),
            anchor: .leading
        )
    }
    ctx.stroke(hGrid, with: .color(grid), lineWidth: serverStyle ? 1 : 0.5)

    // Vertical grid (batched into a single Path draw call)
    let gridStep = plot.width / CGFloat(max(layout.slots, 1))
    var vGrid = Path()
    for label in layout.timeLabels {
        let gx = (CGFloat(Double(label.index) + layout.pad) + 0.5) * gridStep
        guard gx > 0, gx < plot.width else { continue }
        vGrid.move(to: CGPoint(x: gx, y: 0))
        vGrid.addLine(to: CGPoint(x: gx, y: plot.height))
    }
    ctx.stroke(vGrid, with: .color(grid.opacity(0.6)), lineWidth: serverStyle ? 1 : 0.5)
    if layout.analysis?.oteZone == nil, let o = layout.overlay,
       (o.referenceStart ?? -.infinity) <= (layout.slice.last?.time ?? -.infinity) {
        let overlayFont = serverStyle ? ServerChartFonts.mono(9, bold: true) : Font.system(size: 7, weight: .semibold, design: .monospaced)
        let purple = Color(red: 0.576, green: 0.2, blue: 0.918)
        let purpleText = Color(red: 0.494, green: 0.133, blue: 0.808)
        let startX: CGFloat
        if let time = o.referenceStart {
            let i = layout.slice.firstIndex { $0.time >= time } ?? layout.slice.count
            startX = max(0, (CGFloat(Double(i) + layout.pad) + 0.5) * gridStep)
        } else {
            startX = serverStyle ? plot.width * 0.42 : 0
        }
        let rightReserve: CGFloat = serverStyle ? 20 : 4
        let endX = max(startX + 20, plot.width - rightReserve)
        if let zl = o.zoneLow, let zh = o.zoneHigh, zh >= zl {
            let top = min(max(yPos(zh), 0), plot.height)
            let bottom = min(max(yPos(zl), 0), plot.height)
            if bottom - top > 0.5 {
                let rect = CGRect(x: startX, y: top, width: endX - startX, height: bottom - top)
                ctx.fill(Path(rect), with: .color(purple.opacity(0.11)))
                ctx.stroke(Path(rect), with: .color(purple), style: StrokeStyle(lineWidth: serverStyle ? 1.4 : 0.9, dash: [4, 3]))
                let arrow = o.isBuy ? "\u{2197}" : "\u{2198}"
                let tagText = ctx.resolve(Text(verbatim: o.referenceStart == nil ? "\(arrow) OTE" : "Fib 61.8–78.6%").font(overlayFont).foregroundColor(purpleText))
                let tagSize = tagText.measure(in: CGSize(width: 120, height: 24))
                let pillRect = CGRect(x: max(0, min(startX + 6, plot.width - tagSize.width - 14)), y: (top + bottom) / 2 - (tagSize.height + 4) / 2, width: tagSize.width + 10, height: tagSize.height + 4)
                ctx.fill(Path(roundedRect: pillRect, cornerRadius: 4), with: .color(ChartPalette.background.opacity(0.92)))
                ctx.stroke(Path(roundedRect: pillRect, cornerRadius: 4), with: .color(purple.opacity(0.8)), lineWidth: 0.8)
                ctx.draw(tagText, at: CGPoint(x: pillRect.midX, y: pillRect.midY), anchor: .center)
            }
        }
        let mid: Double? = {
            if let f6 = o.fib618, let f7 = o.fib786, f6.isFinite, f7.isFinite {
                return f6 + (f7 - f6) * (0.705 - 0.618) / (0.786 - 0.618)
            }
            return nil
        }()
        let fibs: [(Double?, String, Bool)] = [(o.fib618, "0.618", false), (mid, "0.705", true), (o.fib786, "0.786", false)]
        for (value, _, isMid) in fibs {
            guard let v = value, v >= layout.lo, v <= layout.hi else { continue }
            let y = yPos(v)
            var line = Path()
            line.move(to: CGPoint(x: startX, y: y))
            line.addLine(to: CGPoint(x: endX, y: y))
            ctx.stroke(
                line,
                with: .color(purple.opacity(isMid ? 0.65 : 0.9)),
                style: StrokeStyle(lineWidth: isMid ? 0.8 : 1.0, dash: isMid ? [4, 3] : [])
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
        let x = (CGFloat(Double(i) + layout.pad) + 0.5) * step
        if x + bodyW < -2 || x - bodyW > plot.width + 2 { continue }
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
                           intervalSeconds: layout.intervalSeconds, priceY: yPos, aboveCandles: true,
                           originHunt: layout.originHunt, returnHunt: layout.returnHunt)
    } else if let hunt = layout.originHunt {
        var occupied: [CGRect] = []
        drawOriginHuntOverlay(&ctx, hunt: hunt, geometry: nil, layout: layout, plot: plot, step: step,
                              intervalSeconds: layout.intervalSeconds, priceY: yPos, occupiedLabels: &occupied,
                              returnHuntFlag: layout.returnHunt)
    }
    if let position = layout.position {
        drawForwardPosition(&ctx, position: position, layout: layout, plot: plot, step: step, axisWidth: axisW, priceY: yPos)
    }

    // Last price line + tag
    let hideLastTagForClosedExecution = layout.position?.drawExecutionSpan == true && layout.position?.exitPrice != nil
    if !hideLastTagForClosedExecution,
       (serverStyle || layout.position == nil || layout.analysis != nil),
       layout.lastPrice >= layout.lo, layout.lastPrice <= layout.hi {
        let y = yPos(layout.lastPrice)
        let tint = layout.lastIsUp ? up : down
        var line = Path()
        line.move(to: CGPoint(x: 0, y: y))
        line.addLine(to: CGPoint(x: plot.width, y: y))
        ctx.stroke(line, with: .color(tint.opacity(0.8)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 3]))
        let halfTagH: CGFloat = serverStyle ? max(11, 7 / frame.scale) : 7
        let tagY = min(max(y, halfTagH), max(halfTagH, plot.height - halfTagH))
        let tagH: CGFloat = halfTagH * 2
        let tag = CGRect(x: plot.width + (serverStyle ? 1 : 0), y: tagY - tagH / 2,
                         width: axisW - (serverStyle ? 4 : 1), height: tagH)
        ctx.fill(Path(roundedRect: tag, cornerRadius: serverStyle ? 3 : 2), with: .color(tint))
        let lastLabel = layout.axisText(layout.lastPrice)
        ctx.draw(
            Text(lastLabel)
                .font(priceFont(lastLabel, bold: true))
                .foregroundColor(.white),
            at: CGPoint(x: serverStyle ? tag.minX + 7 : tag.midX, y: tagY),
            anchor: serverStyle ? .leading : .center
        )
    }

    // Keep time labels readable when the device is narrow or the chart is panned.
    let timeSize: CGFloat = serverStyle ? max(15, 10.5 / frame.scale) : 10.5
    let timeFont = serverStyle ? ServerChartFonts.mono(timeSize) : Font.system(size: timeSize, design: .monospaced)
    var lastTimeEdge = plot.width
    for label in layout.timeLabels {
        let x = (CGFloat(Double(label.index) + layout.pad) + 0.5) * step
        let halfWidth = CGFloat(label.text.count) * timeSize * 0.32
        guard x >= 0, x <= plot.width, plot.width >= 2 * halfWidth else { continue }
        let labelX = min(max(x, halfWidth), plot.width - halfWidth)
        guard labelX + halfWidth <= lastTimeEdge + 0.01 else { continue }
        lastTimeEdge = labelX - halfWidth - 6
        ctx.draw(
            Text(label.text).font(timeFont).foregroundColor(axisText),
            at: CGPoint(x: labelX, y: plot.height + axisH / 2),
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

private nonisolated func forwardPositionRightEdge(
    position: ForwardChartPosition,
    layout: ChartLayout,
    plot: CGRect,
    step: CGFloat
) -> CGFloat? {
    let candles = layout.slice
    guard let firstCandle = candles.first, let lastCandle = candles.last,
          !position.isProjection || position.entryTime < lastCandle.time + position.candleDuration else { return nil }
    let entryX: CGFloat? = position.candleIndex(at: position.entryTime, in: candles).map { index in
        let candle = candles[index]
        let fraction = (position.entryTime - candle.time) / position.candleDuration
        return (CGFloat(Double(index) + layout.pad + Double(fraction))) * step
    }
    let exitX = position.exitTime.flatMap { position.candleIndex(at: $0, in: candles) }
        .map { (CGFloat(Double($0) + layout.pad) + 0.5) * step }
    let anchoredX: CGFloat? = entryX ?? (position.entryTime >= firstCandle.time
        ? candles.firstIndex(where: { $0.time >= position.entryTime }).map { CGFloat(Double($0) + layout.pad) * step }
        : nil)
    let lastVisibleEdge = min(plot.maxX, CGFloat(layout.pad + Double(candles.count)) * step)
    let entryNearSnapshotEnd = position.keepsEntryFrame && position.entryTime >= lastCandle.time
        && position.entryTime < lastCandle.time + 2 * position.candleDuration
    let left = anchoredX ?? (entryNearSnapshotEnd ? lastVisibleEdge
                             : position.entryTime < firstCandle.time ? plot.minX : plot.maxX)
    if position.isProjection || position.keepsEntryFrame {
        let minProjW: CGFloat = layout.serverStyle ? 104 : 62
        return min(plot.maxX - (layout.serverStyle ? 4 : 2), max(lastVisibleEdge + minProjW, left + step * 12))
    }
    return exitX ?? (position.exitTime.map { $0 < firstCandle.time } == true ? plot.minX : lastVisibleEdge)
}

private nonisolated func forwardPositionHandleRect(
    right: CGFloat,
    y: CGFloat,
    plot: CGRect,
    serverStyle: Bool
) -> CGRect {
    let handleW: CGFloat = serverStyle ? 86 : 52
    let handleH: CGFloat = serverStyle ? 34 : 22
    let handleX = max(plot.minX, min(right - handleW, plot.maxX - handleW - (serverStyle ? 4 : 2)))
    let handleY = min(max(y - handleH / 2, plot.minY), plot.maxY - handleH)
    return CGRect(x: handleX, y: handleY, width: handleW, height: handleH)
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
        return (CGFloat(Double(index) + layout.pad + Double(fraction))) * step
    }

    let entryX = x(for: position.entryTime)
    let rawExitX = position.exitTime.flatMap { position.candleIndex(at: $0, in: candles) }
        .map { (CGFloat(Double($0) + layout.pad) + 0.5) * step }
    let exitX: CGFloat? = rawExitX ?? (position.drawExecutionSpan
        ? position.exitTime.flatMap { t -> CGFloat? in
            guard t >= firstCandle.time, t <= lastCandle.time + position.candleDuration * 1.5,
                  let idx = candles.lastIndex(where: { $0.time <= t }) else { return nil }
            return (CGFloat(Double(idx) + layout.pad) + 0.5) * step
        }
        : nil)
    // The entry candle can be missing from the feed; anchor to the next available candle instead of hiding the tool.
    let anchoredX: CGFloat? = entryX ?? (position.entryTime >= firstCandle.time
        ? candles.firstIndex(where: { $0.time >= position.entryTime }).map { CGFloat(Double($0) + layout.pad) * step }
        : nil)
    let lastVisibleEdge = min(plot.maxX, CGFloat(layout.pad + Double(candles.count)) * step)
    // A confirmation can follow the final candle in its frozen analysis.
    let entryNearSnapshotEnd = position.keepsEntryFrame && position.entryTime >= lastCandle.time
        && position.entryTime < lastCandle.time + 2 * position.candleDuration
    let left = anchoredX ?? (entryNearSnapshotEnd ? lastVisibleEdge
                             : position.entryTime < firstCandle.time ? plot.minX : plot.maxX)
    let right: CGFloat
    if position.isProjection || position.keepsEntryFrame {
        let minProjW: CGFloat = layout.serverStyle ? 104 : 62
        right = min(plot.maxX - (layout.serverStyle ? 4 : 2), max(lastVisibleEdge + minProjW, left + step * 12))
    } else if position.drawExecutionSpan && position.exitPrice == nil {
        right = max(lastVisibleEdge, left)
    } else {
        right = exitX ?? (position.exitTime.map { $0 < firstCandle.time } == true ? plot.minX : lastVisibleEdge)
    }
    var plotContext = context
    plotContext.clip(to: Path(plot))

    var levels: [(price: Double, color: Color)] = [(position.entry, .blue)]
    if position.showsTPStopBands {
        levels = [
            (position.stop, ChartPalette.down),
            (position.target, ChartPalette.up),
            (position.entry, .blue)
        ]
    }
    let entryY = priceY(position.entry)
    if position.showsTPStopBands && right > left && (position.entryTime < lastCandle.time + position.candleDuration || entryNearSnapshotEnd) {
        for level in levels.prefix(2) {
            let y = priceY(level.price)
            let rect = CGRect(x: left, y: min(entryY, y), width: right - left, height: abs(entryY - y))
            plotContext.fill(Path(rect), with: .color(level.color.opacity(0.16)))
        }
    }

    let isProfit = position.isProfitExit ?? (position.exitPrice == position.target)
    let outcomeColor: Color = position.exitPrice != nil
        ? (isProfit ? ChartPalette.up : ChartPalette.down)
        : .blue

    if position.drawExecutionSpan, let exitPrice = position.exitPrice, exitPrice.isFinite, exitPrice > 0 {
        let exitY = priceY(exitPrice)
        if right > left {
            let spanRect = CGRect(x: left, y: min(entryY, exitY), width: right - left, height: max(abs(entryY - exitY), 1.5))
            plotContext.fill(Path(spanRect), with: .color(outcomeColor.opacity(0.13)))

            var exitLine = Path()
            exitLine.move(to: CGPoint(x: left, y: exitY))
            exitLine.addLine(to: CGPoint(x: right, y: exitY))
            plotContext.stroke(exitLine, with: .color(outcomeColor.opacity(0.92)), style: StrokeStyle(lineWidth: layout.serverStyle ? 1.5 : 1.0, dash: [4, 3]))
        }
        let startGuideX = entryX ?? anchoredX
        if let startGuideX, startGuideX >= plot.minX, startGuideX <= plot.maxX {
            var vEntry = Path()
            vEntry.move(to: CGPoint(x: startGuideX, y: plot.minY))
            vEntry.addLine(to: CGPoint(x: startGuideX, y: plot.maxY))
            plotContext.stroke(vEntry, with: .color(Color.blue.opacity(0.32)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        if let exitX, exitX >= plot.minX, exitX <= plot.maxX {
            var vExit = Path()
            vExit.move(to: CGPoint(x: exitX, y: plot.minY))
            vExit.addLine(to: CGPoint(x: exitX, y: plot.maxY))
            plotContext.stroke(vExit, with: .color(outcomeColor.opacity(0.38)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        let diagStart = startGuideX ?? left
        let diagEnd = exitX ?? right
        if diagEnd >= diagStart {
            var diag = Path()
            diag.move(to: CGPoint(x: diagStart, y: entryY))
            diag.addLine(to: CGPoint(x: diagEnd, y: exitY))
            plotContext.stroke(diag, with: .color(outcomeColor), style: StrokeStyle(lineWidth: layout.serverStyle ? 2.2 : 1.4, dash: [6, 4]))
        }
    } else if position.drawExecutionSpan, let startGuideX = entryX ?? anchoredX, startGuideX >= plot.minX, startGuideX <= plot.maxX {
        var vEntry = Path()
        vEntry.move(to: CGPoint(x: startGuideX, y: plot.minY))
        vEntry.addLine(to: CGPoint(x: startGuideX, y: plot.maxY))
        plotContext.stroke(vEntry, with: .color(Color.blue.opacity(0.32)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
    }

    if right > left {
        for level in levels {
            let y = priceY(level.price)
            let line = Path { path in
                path.move(to: CGPoint(x: left, y: y))
                path.addLine(to: CGPoint(x: right, y: y))
            }
            let isTP = position.showsTPStopBands && level.price == position.target
            let isSL = position.showsTPStopBands && level.price == position.stop
            let isDraggableLine = (isTP && position.isTargetDraggable) || (isSL && position.isStopDraggable)
            if position.drawExecutionSpan && level.price == position.entry {
                plotContext.stroke(line, with: .color(level.color.opacity(0.95)), style: StrokeStyle(lineWidth: layout.serverStyle ? 1.5 : 1.0, dash: [4, 3]))
            } else {
                plotContext.stroke(line, with: .color(level.color), lineWidth: isDraggableLine ? 1.6 : 1)
            }
        }
    }

    func drawMarker(x: CGFloat, y: CGFloat, color: Color, radius: CGFloat? = nil) {
        let r: CGFloat = radius ?? (layout.serverStyle ? 4 : 2.5)
        let dot = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        plotContext.fill(dot, with: .color(color))
        plotContext.stroke(dot, with: .color(ChartPalette.background), lineWidth: layout.serverStyle ? 1.6 : 1)
    }

    func drawBadge(_ text: String, anchorX: CGFloat, anchorY: CGFloat, placeAbove: Bool, fill: Color) {
        let badgeFont = Font.system(size: layout.serverStyle ? 15 : 8.5, weight: .bold)
        let resolved = plotContext.resolve(Text(verbatim: text).font(badgeFont).foregroundColor(.white))
        let measured = resolved.measure(in: CGSize(width: 180, height: 40))
        let padH: CGFloat = layout.serverStyle ? 14 : 6
        let padV: CGFloat = layout.serverStyle ? 6 : 2.5
        let w = measured.width + padH
        let h = measured.height + padV
        let offsetY: CGFloat = (layout.serverStyle ? 14 : 9) + h / 2
        let rawY = placeAbove ? (anchorY - offsetY) : (anchorY + offsetY)
        let rectX = min(max(anchorX - w / 2, plot.minX + 4), max(plot.minX + 4, plot.maxX - w - 4))
        let rectY = min(max(rawY - h / 2, plot.minY + 4), max(plot.minY + 4, plot.maxY - h - 4))
        let rect = CGRect(x: rectX, y: rectY, width: w, height: h)
        let shape = Path(roundedRect: rect, cornerRadius: layout.serverStyle ? 7 : 3.5)
        plotContext.fill(shape, with: .color(fill.opacity(0.95)))
        plotContext.stroke(shape, with: .color(Color.white.opacity(0.9)), lineWidth: layout.serverStyle ? 1.3 : 0.8)
        plotContext.draw(resolved, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
    }

    let entryPointX = entryX ?? (position.drawExecutionSpan ? anchoredX : nil)
    if let entryPointX {
        let markerColor = position.drawExecutionSpan ? Color(red: 0.14, green: 0.45, blue: 0.92) : Color.blue
        drawMarker(x: entryPointX, y: entryY, color: markerColor, radius: position.drawExecutionSpan ? (layout.serverStyle ? 5.5 : 3.2) : nil)
        if let entryBadge = position.entryBadgeLabel, !entryBadge.isEmpty {
            let exitYValue = position.exitPrice.map(priceY)
            let placeEntryAbove = exitYValue.map { entryY <= $0 } ?? true
            drawBadge(entryBadge, anchorX: entryPointX, anchorY: entryY, placeAbove: placeEntryAbove, fill: markerColor)
        }
    }
    if !position.keepsEntryFrame, let exitX, let exitPrice = position.exitPrice {
        let exitY = priceY(exitPrice)
        let dotColor = position.drawExecutionSpan ? outcomeColor : (exitPrice == position.target ? ChartPalette.up : ChartPalette.down)
        drawMarker(x: exitX, y: exitY, color: dotColor, radius: position.drawExecutionSpan ? (layout.serverStyle ? 5.5 : 3.2) : nil)
        if let exitBadge = position.exitBadgeLabel, !exitBadge.isEmpty {
            let placeExitAbove = exitY <= entryY
            drawBadge(exitBadge, anchorX: exitX, anchorY: exitY, placeAbove: placeExitAbove, fill: dotColor)
        }
    }

    // Labels on the lines plus price tags on the axis, so entry, stop and target are identifiable.
    let isLong = position.isLongSide ?? (position.target > position.entry)
    let font = layout.serverStyle ? ServerChartFonts.mono(22, bold: true) : Font.system(size: 8.5, weight: .bold, design: .monospaced)
    var labels: [(price: Double, color: Color, name: String, above: Bool)] = []
    if position.showsTPStopBands {
        labels = [
            (position.target, ChartPalette.up, "TP", isLong),
            (position.stop, ChartPalette.down, "SL", !isLong),
            (position.entry, .blue, "", true)
        ]
    } else {
        labels = [(position.entry, Color(red: 0.14, green: 0.45, blue: 0.92), "", true)]
        if position.drawExecutionSpan, let exitPrice = position.exitPrice, exitPrice.isFinite, exitPrice > 0 {
            labels.append((exitPrice, outcomeColor, "", false))
        }
    }
    for item in labels {
        let y = priceY(item.price)
        guard y >= 0, y <= plot.height else { continue }
        if right > left {
            let wasHit = !position.keepsEntryFrame && position.reportedExitPrice == item.price && !item.name.isEmpty
            if wasHit {
                let badgeText = plotContext.resolve(Text(verbatim: item.name + " HIT")
                    .font(layout.serverStyle ? ServerChartFonts.mono(28, bold: true) : font)
                    .foregroundColor(.white))
                let badgeSize = badgeText.measure(in: CGSize(width: 260, height: 60))
                let width = badgeSize.width + (layout.serverStyle ? 24 : 8)
                let height = badgeSize.height + (layout.serverStyle ? 12 : 4)
                let badgeX = max(plot.minX, min(right - width, plot.maxX - width))
                let badgeY = min(max(y - height / 2, plot.minY), plot.maxY - height)
                let badge = CGRect(x: badgeX, y: badgeY, width: width, height: height)
                plotContext.fill(Path(roundedRect: badge, cornerRadius: layout.serverStyle ? 8 : 3), with: .color(item.color))
                plotContext.draw(badgeText, at: CGPoint(x: badge.midX, y: badge.midY))
            } else {
                let isTPHandle = item.price == position.target && position.isTargetDraggable
                let isSLHandle = item.price == position.stop && position.isStopDraggable
                if !item.name.isEmpty && !(isTPHandle || isSLHandle) {
                    let x = min(max(left, plot.minX) + (layout.serverStyle ? 8 : 4), plot.maxX - (layout.serverStyle ? 210 : 62))
                    plotContext.draw(Text(item.name).font(font).foregroundColor(item.color),
                                     at: CGPoint(x: max(plot.minX, x), y: y + (item.above ? (layout.serverStyle ? -14 : -6) : (layout.serverStyle ? 14 : 6))), anchor: .leading)
                }
                if isTPHandle || isSLHandle {
                    let handleRect = forwardPositionHandleRect(right: right, y: y, plot: plot, serverStyle: layout.serverStyle)
                    let handlePath = Path(roundedRect: handleRect, cornerRadius: handleRect.height / 2)
                    plotContext.fill(handlePath, with: .color(isTPHandle ? ChartPalette.up : ChartPalette.down))
                    plotContext.stroke(handlePath, with: .color(Color.white.opacity(0.95)), lineWidth: layout.serverStyle ? 1.8 : 1.1)
                    plotContext.draw(
                        Text(verbatim: isTPHandle ? "⇅ TP" : "⇅ SL")
                            .font(layout.serverStyle ? ServerChartFonts.mono(17, bold: true) : Font.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(.white),
                        at: CGPoint(x: handleRect.midX, y: handleRect.midY),
                        anchor: .center
                    )
                }
            }
        }
        // Position labels stay on the plot so the original price tags remain unobstructed,
        // except real trade execution charts where Entry/Exit price tags belong on the axis.
        if layout.serverStyle && !position.drawExecutionSpan { continue }
        if layout.serverStyle && position.drawExecutionSpan && position.exitPrice == nil &&
            abs(y - priceY(layout.lastPrice)) < 24 {
            continue
        }
        let halfH: CGFloat = layout.serverStyle ? max(11, axisWidth * 0.11) : 6
        let tagY = min(max(y, halfH + 0.5), max(halfH + 0.5, plot.height - halfH - 0.5))
        let tag = CGRect(
            x: plot.maxX + (layout.serverStyle ? 1 : 1),
            y: tagY - halfH,
            width: axisWidth - (layout.serverStyle ? 4 : 2),
            height: halfH * 2
        )
        context.fill(Path(roundedRect: tag, cornerRadius: layout.serverStyle ? 3 : 2), with: .color(item.color))
        let tagLabel = layout.compactAxis || layout.serverStyle ? layout.axisText(item.price) : chartFormatPrice(item.price)
        let tagFont: Font = if layout.serverStyle {
            ServerChartFonts.mono(min(max(10.5, halfH * 1.1), (axisWidth - 10) / (0.63 * CGFloat(max(1, tagLabel.count)))), bold: true)
        } else {
            .system(size: 7.2, weight: .semibold, design: .monospaced)
        }
        context.draw(
            Text(tagLabel).font(tagFont).foregroundColor(.white),
            at: CGPoint(x: layout.serverStyle ? tag.minX + 7 : tag.midX, y: tagY),
            anchor: layout.serverStyle ? .leading : .center
        )
    }
}

// Drawing anchors are stored in market coordinates, not screen coordinates.
nonisolated struct DrawingAnchor: Codable {
    let time: Double
    let price: Double
}

nonisolated enum DrawingTool: String, Codable, CaseIterable {
    case pan, trend, horizontal, vertical, rectangle, fibonacci, fibonacciExtension, longPosition, shortPosition, ruler, brush, eraser

    /// Curated toolbar order (keeps `vertical` and `fibonacciExtension` for saved-data Codable compatibility).
    static let toolbarTools: [DrawingTool] = [
        .pan,
        .trend,
        .horizontal,
        .rectangle,
        .fibonacci,
        .longPosition,
        .shortPosition,
        .ruler,
        .brush,
        .eraser
    ]

    var title: LocalizedStringResource {
        switch self {
        case .pan: return "جابجایی"
        case .trend: return "خط روند"
        case .horizontal: return "خط افقی"
        case .vertical: return "خط عمودی"
        case .rectangle: return "مستطیل"
        case .fibonacci: return "فیبوناچی OTE"
        case .fibonacciExtension: return "فیبوناچی گسترشی"
        case .longPosition: return "پوزیشن خرید (Long)"
        case .shortPosition: return "پوزیشن فروش (Short)"
        case .ruler: return "متر (اندازه‌گیری)"
        case .brush: return "قلم آزاد (رسم دستی)"
        case .eraser: return "پاک کردن یک رسم"
        }
    }

    var systemImage: String {
        switch self {
        case .pan: return "cursorarrow"
        case .trend: return "line.diagonal"
        case .horizontal: return "minus"
        case .vertical: return "poweron"
        case .rectangle: return "rectangle"
        case .fibonacci: return "list.number"
        case .fibonacciExtension: return "arrow.up.right"
        case .longPosition: return "arrow.up.right.square"
        case .shortPosition: return "arrow.down.right.square"
        case .ruler: return "ruler"
        case .brush: return "scribble.variable"
        case .eraser: return "eraser"
        }
    }
}

nonisolated struct ChartDrawing: Codable, Identifiable {
    var id = UUID()
    let tool: DrawingTool
    let first: DrawingAnchor
    let second: DrawingAnchor
    /// Extra trail points for freehand brush strokes (nil for 2-point tools).
    var points: [DrawingAnchor]? = nil
    /// Optional explicit TP price for manual Long/Short position tools.
    var targetPrice: Double? = nil

    func manualPositionPrices() -> (entry: Double, stop: Double, target: Double, isLong: Bool) {
        let isLong = tool == .longPosition
        let entry = first.price
        let minRisk = max(abs(entry) * 0.002, 1e-8)
        let rawDiff = abs(second.price - entry)
        let fallbackRisk = max(rawDiff, minRisk)
        let stop: Double
        if isLong {
            stop = second.price < entry ? second.price : max(entry * 0.02, entry - fallbackRisk)
        } else {
            stop = second.price > entry ? second.price : entry + fallbackRisk
        }
        let actualRisk = max(abs(entry - stop), minRisk)
        let defaultTarget = isLong ? entry + 2.0 * actualRisk : max(entry * 0.02, entry - 2.0 * actualRisk)
        let target: Double
        if let saved = targetPrice, saved.isFinite, saved > 0 {
            if isLong && saved > entry {
                target = saved
            } else if !isLong && saved < entry {
                target = saved
            } else {
                target = defaultTarget
            }
        } else {
            target = defaultTarget
        }
        return (entry, stop, target, isLong)
    }
}

// MARK: - Interactive Candle Chart (pinch zoom + pan)

@Observable
final class ChartCrosshairState {
    var location: CGPoint? = nil
}

private struct ChartCrosshairOverlay<ZoomControls: View>: View {
    let crosshairState: ChartCrosshairState
    let frame: CandleChartFrame
    let layout: ChartLayout?
    let serverStyle: Bool
    let timeText: (Double) -> String
    @ViewBuilder let zoomControls: () -> ZoomControls

    var body: some View {
        let snap: (candle: Candle, x: CGFloat, y: CGFloat, price: Double, timeText: String)? = {
            guard let loc = crosshairState.location, let layout else { return nil }
            let plot = frame.plotSize
            guard plot.width > 0, plot.height > 0, !layout.slice.isEmpty else { return nil }
            let clampedX = min(max(loc.x, 0), plot.width)
            let clampedY = min(max(loc.y, 0), plot.height)
            let step = plot.width / CGFloat(max(layout.slots, 1))
            let rawIndex = Int((Double(clampedX / step) - layout.pad).rounded(.down))
            let index = min(max(rawIndex, 0), layout.slice.count - 1)
            let candle = layout.slice[index]
            let snappedX = (CGFloat(Double(index) + layout.pad) + 0.5) * step
            let price = layout.price(atYFraction: Double(clampedY / plot.height))
            return (candle, min(max(snappedX, 0), plot.width), clampedY, price, timeText(candle.time))
        }()

        ZStack(alignment: .topLeading) {
            if let snap, let layout {
                Canvas { ctx, _ in
                    ctx.scaleBy(x: frame.scale, y: frame.scale)
                    ctx.translateBy(x: frame.origin.x, y: frame.origin.y)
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
                    let priceTagY = min(max(snap.y - 8, 0), max(0, plot.height - 16))
                    let priceTag = CGRect(x: plot.width, y: priceTagY, width: frame.axisWidth, height: 16)
                    ctx.fill(Path(roundedRect: priceTag, cornerRadius: 2), with: .color(badgeBg))
                    ctx.draw(
                        Text(layout.axisText(snap.price)).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(.white),
                        at: CGPoint(x: priceTag.midX, y: priceTagY + 8),
                        anchor: .center
                    )

                    let timeW: CGFloat = min(plot.width, 76 / frame.scale)
                    let timeX = min(max(snap.x - timeW / 2, 0), max(0, plot.width - timeW))
                    let timeTag = CGRect(x: timeX, y: plot.height + 1, width: timeW, height: frame.axisHeight - 2)
                    ctx.fill(Path(roundedRect: timeTag, cornerRadius: 3), with: .color(badgeBg))
                    ctx.draw(
                        Text(snap.timeText).font(.system(size: 10 / frame.scale, weight: .bold, design: .monospaced)).foregroundColor(.white),
                        at: CGPoint(x: timeTag.midX, y: timeTag.midY),
                        anchor: .center
                    )
                }
                .allowsHitTesting(false)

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
                EmptyView()
            }
        }
    }
}

private nonisolated struct ChartHunt: Decodable, Sendable {
    let start: Double
    let end: Double
    let price: Double
    let kind: String

    // Only evaluate the bundled engine, with market data passed as arguments.
    static func load(_ bars: [Candle], interval: String) -> [ChartHunt] {
        guard bars.count >= 15,
              let url = Bundle.main.url(forResource: "ChartHunts", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let context = JSContext(),
              let data = try? JSONEncoder().encode(bars),
              let input = try? JSONSerialization.jsonObject(with: data) else { return [] }
        context.evaluateScript(source)
        guard let output = context.objectForKeyedSubscript("chartHunts")?
            .call(withArguments: [input, interval])?.toString() else { return [] }
        return (try? JSONDecoder().decode([ChartHunt].self, from: Data(output.utf8))) ?? []
    }
}

private enum CandleChartPanTarget {
    case panBody, verticalAxis, horizontalAxis, directHandle, ignore
}

/// UIKit pan overlay so unzoomed vertical drags on the chart body return `false`
/// from `gestureRecognizerShouldBegin(_:)` and immediately hand the live touch to
/// the enclosing `ScrollView` / `UISheetPresentationController` pull-to-dismiss gesture.
private struct CandleChartPanOverlay: UIViewRepresentable {
    let isDisabled: Bool
    let isPriceScaleModified: Bool
    let classifyTarget: (CGPoint) -> CandleChartPanTarget
    let onBeganOrChanged: (CGPoint, CGPoint, CGSize) -> Void
    let onEnded: (CGPoint, CGPoint, CGSize) -> Void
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
        var parent: CandleChartPanOverlay
        private var startLocation: CGPoint = .zero

        init(parent: CandleChartPanOverlay) {
            self.parent = parent
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view,
                  !parent.isDisabled else { return false }
            let loc = pan.location(in: view)
            let tr = pan.translation(in: view)
            let vel = pan.velocity(in: view)
            let start = CGPoint(x: loc.x - tr.x, y: loc.y - tr.y)
            let useTranslation = abs(tr.x) >= 2 || abs(tr.y) >= 2
            let dx = useTranslation ? tr.x : vel.x
            let dy = useTranslation ? tr.y : vel.y

            switch parent.classifyTarget(start) {
            case .directHandle:
                startLocation = start
                return true
            case .verticalAxis:
                guard abs(dy) >= abs(dx) else { return false }
                startLocation = start
                return true
            case .horizontalAxis:
                guard abs(dx) >= abs(dy) else { return false }
                startLocation = start
                return true
            case .panBody:
                guard abs(dx) > abs(dy) || parent.isPriceScaleModified else { return false }
                startLocation = start
                return true
            case .ignore:
                return false
            }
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
            let translation = CGSize(width: tr.x, height: tr.y)
            switch pan.state {
            case .began:
                startLocation = CGPoint(x: location.x - tr.x, y: location.y - tr.y)
                parent.onBeganOrChanged(startLocation, location, translation)
            case .changed:
                parent.onBeganOrChanged(startLocation, location, translation)
            case .ended:
                parent.onEnded(startLocation, location, translation)
            case .cancelled, .failed:
                parent.onCancelled()
            default:
                break
            }
        }
    }
}

struct CandleChartCanvas: View {
    let candles: [Candle]
    let interval: String
    let symbol: String
    var overlay: ChartOverlay?
    var position: ForwardChartPosition? = nil
    var focusTime: TimeInterval? = nil
    var analysis: AnalysisGeometry? = nil
    var approachPower: Double? = nil
    var originHunt: OriginHunt? = nil
    var returnHunt: Bool = false
    /// The signals screen frames the server viewport; the forward chart frames the trade time instead.
    var framesAnalysisViewport = true
    var drawingContext: String? = nil
    var snapshotEndTime: Double? = nil
    var wideServerViewport = false
    var serverHeader: ServerTradeChartHeader? = nil
    var latestCandles: [Candle]? = nil
    var initialVisibleBars: Int? = nil
    var synchronizedVisibleBars: Binding<Double>? = nil
    var useLogScale = false
    var hidesControlsBar = false
    /// Notifies the host (e.g. a ScrollView) while a chart pan/pinch is active so
    /// vertical scrolling can be paused and never hijack the gesture.
    var onInteractionChange: ((Bool) -> Void)? = nil
    var onTargetPriceDrag: ((Double) -> Void)? = nil
    var onStopPriceDrag: ((Double) -> Void)? = nil

    private var serverStyle: Bool { serverHeader != nil }

    @State private var hunts: [ChartHunt] = []

    private func drawHunts(_ context: inout GraphicsContext, layout: ChartLayout, plot: CGSize) {
        guard !hunts.isEmpty, let first = layout.slice.first, let last = layout.slice.last else { return }
        var layer = context
        layer.clip(to: Path(CGRect(origin: .zero, size: plot)))
        for hunt in hunts where hunt.end >= first.time && hunt.start <= last.time {
            let left = max(0, plotX(for: hunt.start, plotWidth: plot.width, layout: layout))
            let right = min(plot.width, plotX(for: hunt.end, plotWidth: plot.width, layout: layout))
            let y = plot.height * CGFloat(layout.yFraction(for: hunt.price))
            guard right > left, y >= 0, y <= plot.height else { continue }
            var line = Path()
            line.move(to: CGPoint(x: left, y: y))
            line.addLine(to: CGPoint(x: right, y: y))
            layer.stroke(line, with: .color(.orange), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
            if right - left > 65 {
                let label = Text(verbatim: "Liq · " + hunt.kind).font(.caption2.bold()).foregroundColor(.orange)
                layer.draw(label, at: CGPoint(x: (left + right) / 2, y: max(10, y - 10)))
            }
        }
    }

    @State private var viewportAdjusted = false
    @State private var isBrowsingTime = false
    @State private var followsLatest = false
    @State private var showsLatestCandles = false

    private var chartCandles: [Candle] {
        showsLatestCandles ? latestCandles ?? candles : candles
    }
    @State private var drawings: [ChartDrawing] = []
    @State private var activeBrushPoints: [DrawingAnchor] = []
    @State private var lastBrushPoint: CGPoint? = nil
    @State private var selectedTool: DrawingTool = .pan
    @State private var firstAnchor: DrawingAnchor?
    @State private var showClearDrawingsDialog = false
    @State private var isDrawingRailExpanded = false
    @State private var isServerDrawingBarExpanded = false
    @State private var logScaleOverride: Bool? = nil
    private var effectiveLogScale: Bool { logScaleOverride ?? useLogScale }
    private func liveMargin(_ count: Double) -> Int {
        max(4, Int((count.rounded() * 0.30).rounded()))
    }

    // Preserve the candle under the gesture as the right margin changes with zoom.
    private func zoomShift(from base: Double, to updated: Double, anchor: Double) -> Double {
        let shift = (1 - anchor) * (base.rounded() - updated.rounded())
        guard !serverStyle else { return shift }
        return shift - anchor * Double(liveMargin(base) - liveMargin(updated))
    }

    private var trailingSlots: Int {
        guard serverStyle else { return liveMargin(visibleCount) }
        let basePad = min(50, max(12, analysis?.viewport?.rightPadBars ?? 14))
        if initialVisibleBars != nil { return max(14, basePad) }
        if wideServerViewport, analysis?.viewport?.zoom != "out" { return 24 }
        if position != nil {
            // Keep enough trailing margin on the right so ⇅ TP / ⇅ SL sit beside candles, not over them.
            let projectionPad = Int((max(visibleCount, 15) * 0.22).rounded(.up))
            return min(80, max(basePad, projectionPad, 14))
        }
        return basePad
    }

    @State private var visibleCount: Double = 100
    @State private var pinchBase: Double?
    @State private var pinchScrollBackBase: Double?
    @State private var pinchAnchorU: Double?
    @State private var scrollBack: Double = 0
    @State private var dragBase: Double?
    @State private var priceScale: Double = 1
    @State private var priceScaleBase: Double?
    @State private var priceOffset: Double = 0
    @State private var priceOffsetBase: Double?
    @State private var dragSpanBase: Double?
    @State private var timeScaleBase: Double?
    @State private var timeScaleScrollBackBase: Double?
    @State private var activeDrag: ChartDragMode?
    @State private var longPressCrosshairActive = false
    @State private var crosshairEnabled = false
    @State private var crosshairState = ChartCrosshairState()
    @State private var lastTargetHapticAt: Date = .distantPast

    private enum ChartDragMode: Equatable {
        case pan, drawing, priceAxis, timeAxis, crosshair, dragTarget, dragStop, dragManualTarget(UUID), dragManualStop(UUID), ignored
    }

    private func dragMode(at point: CGPoint, frame: CandleChartFrame, layout: ChartLayout?) -> ChartDragMode {
        let location = frame.local(point)
        guard location.x >= 0, location.y >= 0 else { return .ignored }
        if location.y >= frame.plotSize.height {
            return location.x < frame.plotSize.width ? .timeAxis : .ignored
        }
        if location.x >= frame.plotSize.width { return .priceAxis }
        if crosshairEnabled { return .crosshair }
        if selectedTool == .pan, let layout {
            let plotRect = CGRect(origin: .zero, size: frame.plotSize)
            let step = frame.plotSize.width / CGFloat(max(layout.slots, 1))
            if let pos = layout.position,
               pos.isProjection,
               (pos.isTargetDraggable && onTargetPriceDrag != nil) || (pos.isStopDraggable && onStopPriceDrag != nil),
               let rightEdge = forwardPositionRightEdge(position: pos, layout: layout, plot: plotRect, step: step) {
                let targetY = frame.plotSize.height * CGFloat(layout.yFraction(for: pos.target))
                let stopY = frame.plotSize.height * CGFloat(layout.yFraction(for: pos.stop))
                let hitPad: CGFloat = layout.serverStyle ? 48 : 20
                let tpRect = forwardPositionHandleRect(right: rightEdge, y: targetY, plot: plotRect, serverStyle: layout.serverStyle)
                    .insetBy(dx: -hitPad, dy: -hitPad)
                let slRect = forwardPositionHandleRect(right: rightEdge, y: stopY, plot: plotRect, serverStyle: layout.serverStyle)
                    .insetBy(dx: -hitPad, dy: -hitPad)
                let hitTP = pos.isTargetDraggable && onTargetPriceDrag != nil && tpRect.contains(location)
                let hitSL = pos.isStopDraggable && onStopPriceDrag != nil && slRect.contains(location)
                if hitTP && hitSL {
                    return abs(location.y - targetY) <= abs(location.y - stopY) ? .dragTarget : .dragStop
                }
                if hitTP { return .dragTarget }
                if hitSL { return .dragStop }
            }

            // Manual Long/Short drawing TP/SL handle hit testing
            if layout.slice.count > 1 {
                for drawing in drawings.reversed() where drawing.tool == .longPosition || drawing.tool == .shortPosition {
                    let levels = drawing.manualPositionPrices()
                    let xRange = manualPositionXRange(
                        drawing: drawing,
                        plotWidth: frame.plotSize.width,
                        layout: layout
                    )
                    let tpY = frame.plotSize.height * CGFloat(layout.yFraction(for: levels.target))
                    let slY = frame.plotSize.height * CGFloat(layout.yFraction(for: levels.stop))
                    let hitPad: CGFloat = layout.serverStyle ? 48 : 20
                    let tpRect = forwardPositionHandleRect(right: xRange.right, y: tpY, plot: plotRect, serverStyle: layout.serverStyle)
                        .insetBy(dx: -hitPad, dy: -hitPad)
                    let slRect = forwardPositionHandleRect(right: xRange.right, y: slY, plot: plotRect, serverStyle: layout.serverStyle)
                        .insetBy(dx: -hitPad, dy: -hitPad)
                    let hitTP = tpRect.contains(location)
                    let hitSL = slRect.contains(location)
                    if hitTP && hitSL {
                        return abs(location.y - tpY) <= abs(location.y - slY)
                            ? .dragManualTarget(drawing.id)
                            : .dragManualStop(drawing.id)
                    }
                    if hitTP { return .dragManualTarget(drawing.id) }
                    if hitSL { return .dragManualStop(drawing.id) }
                }
            }
        }
        return selectedTool == .pan ? .pan : .drawing
    }

    var body: some View {
        if serverStyle {
            if hidesControlsBar {
                ZStack(alignment: .bottomTrailing) {
                    chartCanvas
                        .aspectRatio(ServerChartStyle.aspectRatio, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: 12))
                    HStack(spacing: 5) {
                        if (abs(scrollBack) > 2 || snapshotEndTime != nil || !followsLatest), (latestCandles ?? candles).count >= 2 {
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    showsLatestCandles = true
                                    isBrowsingTime = true
                                    viewportAdjusted = true
                                    followsLatest = true
                                    scrollBack = 0
                                    priceScale = 1
                                    priceOffset = 0
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(followsLatest ? Color.green : Color.accentColor)
                                        .frame(width: 6, height: 6)
                                    Text(followsLatest ? "زنده" : "آخرین کندل")
                                }
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(.black.opacity(0.68), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Button(action: handleResetButtonTap) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 22)
                                .background(
                                    isViewportModified ? Color.accentColor : Color.black.opacity(0.68),
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("بازنشانی نمای چارت")
                    }
                    .padding(.trailing, 6)
                    .padding(.bottom, 23)
                    .environment(\.layoutDirection, .rightToLeft)
                }
            } else {
                VStack(spacing: 8) {
                    chartCanvas
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(.rect(cornerRadius: 12))
                    if drawingContext != nil { historyControls }
                }
            }
        } else {
            chartCanvas
        }
    }

    private func panTarget(at point: CGPoint, frame: CandleChartFrame, layout: ChartLayout?) -> CandleChartPanTarget {
        switch dragMode(at: point, frame: frame, layout: layout) {
        case .dragTarget, .dragStop, .dragManualTarget, .dragManualStop:
            return .directHandle
        case .priceAxis:
            return .verticalAxis
        case .timeAxis:
            return .horizontalAxis
        case .pan:
            return .panBody
        case .ignored, .drawing, .crosshair:
            return .ignore
        }
    }

    private func handleChartDragChanged(
        startLocation: CGPoint,
        location: CGPoint,
        translation: CGSize,
        frame: CandleChartFrame,
        layout: ChartLayout?
    ) {
        guard pinchBase == nil else { return }
        let mode: ChartDragMode = longPressCrosshairActive
            ? .crosshair
            : (activeDrag ?? dragMode(at: startLocation, frame: frame, layout: layout))
        if activeDrag == nil && !longPressCrosshairActive {
            activeDrag = mode
            if mode != .ignored {
                onInteractionChange?(true)
            }
        }
        switch mode {
        case .crosshair:
            let local = frame.local(location)
            crosshairState.location = CGPoint(
                x: min(max(local.x, 0), frame.plotSize.width),
                y: min(max(local.y, 0), frame.plotSize.height)
            )
        case .priceAxis:
            viewportAdjusted = true
            let base = priceScaleBase ?? priceScale
            priceScaleBase = base
            // Dragging the price axis DOWN expands the price range (compresses candles / zooms out).
            // In makeLayout(), halfRange scales linearly with priceScale, so positive translation increases scale.
            let factor = exp(Double(translation.height) / 180)
            let updated = min(max(base * factor, 0.2), 5)
            if priceScale != updated { priceScale = updated }
        case .timeAxis:
            // Horizontal drag on the time axis scales the candle count around the viewport center.
            viewportAdjusted = true
            let base = timeScaleBase ?? visibleCount
            let startSB = timeScaleScrollBackBase ?? scrollBack
            if timeScaleBase == nil { timeScaleBase = base }
            if timeScaleScrollBackBase == nil { timeScaleScrollBackBase = startSB }
            let factor = exp(Double(translation.width) / 180)
            let updated = visibleBarsForZoom(base * factor)
            if visibleCount != updated {
                visibleCount = updated
                if abs(startSB) > 0.5 {
                    let rawSB = startSB + zoomShift(from: base, to: updated, anchor: 0.5)
                    scrollBack = min(max(rawSB, -futureLimit), maximumScrollBack)
                }
            }
        case .pan:
            viewportAdjusted = true
            let base = dragBase ?? scrollBack
            dragBase = base
            let slots = Double(max(layout?.slots ?? 1, 1))
            let plotScreenWidth = max(1.0, Double(frame.plotSize.width * frame.scale))
            let step = max(0.5, plotScreenWidth / slots)
            let proposed = base + Double(translation.width) / step
            moveViewport(to: proposed)

            let plotScreenHeight = max(1.0, Double(frame.plotSize.height * frame.scale))
            let baseY = priceOffsetBase ?? priceOffset
            priceOffsetBase = baseY
            if effectiveLogScale, let lo = layout?.lo, let hi = layout?.hi, lo > 0, hi > 0 {
                let lSpan = dragSpanBase ?? max(log(hi) - log(lo), 1e-6)
                dragSpanBase = lSpan
                let deltaLog = Double(translation.height) / plotScreenHeight * lSpan
                let clampedOffset = min(max(baseY + deltaLog, -lSpan * 4), lSpan * 4)
                if priceOffset != clampedOffset { priceOffset = clampedOffset }
            } else {
                let span = dragSpanBase ?? max((layout?.hi ?? 1) - (layout?.lo ?? 0), 1e-12)
                dragSpanBase = span
                let deltaPrice = Double(translation.height) / plotScreenHeight * span
                let clampedOffset = min(max(baseY + deltaPrice, -span * 4), span * 4)
                if priceOffset != clampedOffset { priceOffset = clampedOffset }
            }
        case .drawing:
            if selectedTool == .brush, let layout {
                appendBrushPoint(at: frame.local(location), plot: frame.plotSize, layout: layout)
            }
        case .dragTarget:
            if let pos = position, let layout, let onTargetPriceDrag {
                let localY = min(max(frame.local(location).y, 0), frame.plotSize.height)
                let rawTarget = layout.price(atYFraction: Double(localY / max(frame.plotSize.height, 1)))
                let risk = abs(pos.entry - pos.stop)
                let isLong = pos.entry >= pos.stop
                let minSpan = max(risk * 0.25, abs(pos.entry) * 0.0005)
                let maxSpan = max(risk * 25.0, abs(pos.entry) * 0.9)
                let clamped: Double
                if isLong {
                    clamped = min(max(rawTarget, pos.entry + minSpan), pos.entry + maxSpan)
                } else {
                    clamped = max(min(rawTarget, pos.entry - minSpan), max(pos.entry * 0.02, pos.entry - maxSpan))
                }
                if clamped.isFinite && clamped > 0 {
                    onTargetPriceDrag(clamped)
                    let now = Date()
                    if now.timeIntervalSince(lastTargetHapticAt) > 0.14 {
                        lastTargetHapticAt = now
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                }
            }
        case .dragStop:
            if let pos = position, let layout, let onStopPriceDrag {
                let localY = min(max(frame.local(location).y, 0), frame.plotSize.height)
                let rawStop = layout.price(atYFraction: Double(localY / max(frame.plotSize.height, 1)))
                let isLong = pos.target >= pos.entry
                let minSpan = max(abs(pos.entry) * 0.0005, 1e-8)
                let maxSpan = max(abs(pos.entry) * 0.8, minSpan * 20)
                let clamped: Double
                if isLong {
                    clamped = max(min(rawStop, pos.entry - minSpan), max(pos.entry * 0.02, pos.entry - maxSpan))
                } else {
                    clamped = min(max(rawStop, pos.entry + minSpan), pos.entry + maxSpan)
                }
                if clamped.isFinite && clamped > 0 {
                    onStopPriceDrag(clamped)
                    let now = Date()
                    if now.timeIntervalSince(lastTargetHapticAt) > 0.14 {
                        lastTargetHapticAt = now
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                }
            }
        case .dragManualTarget(let drawingID):
            if let idx = drawings.firstIndex(where: { $0.id == drawingID }),
               let layout {
                let levels = drawings[idx].manualPositionPrices()
                let localY = min(max(frame.local(location).y, 0), frame.plotSize.height)
                let rawTarget = layout.price(atYFraction: Double(localY / max(frame.plotSize.height, 1)))
                let minSpan = max(abs(levels.entry) * 0.0005, 1e-8)
                let maxSpan = max(abs(levels.entry) * 5.0, minSpan * 50)
                let clamped: Double
                if levels.isLong {
                    clamped = min(max(rawTarget, levels.entry + minSpan), levels.entry + maxSpan)
                } else {
                    clamped = max(min(rawTarget, levels.entry - minSpan), max(levels.entry * 0.02, levels.entry - maxSpan))
                }
                if clamped.isFinite && clamped > 0 {
                    drawings[idx].targetPrice = clamped
                    let now = Date()
                    if now.timeIntervalSince(lastTargetHapticAt) > 0.14 {
                        lastTargetHapticAt = now
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                }
            }
        case .dragManualStop(let drawingID):
            if let idx = drawings.firstIndex(where: { $0.id == drawingID }),
               let layout {
                let old = drawings[idx]
                let levels = old.manualPositionPrices()
                let localY = min(max(frame.local(location).y, 0), frame.plotSize.height)
                let rawStop = layout.price(atYFraction: Double(localY / max(frame.plotSize.height, 1)))
                let minSpan = max(abs(levels.entry) * 0.0005, 1e-8)
                let maxSpan = max(abs(levels.entry) * 0.9, minSpan * 20)
                let clamped: Double
                if levels.isLong {
                    clamped = max(min(rawStop, levels.entry - minSpan), max(levels.entry * 0.02, levels.entry - maxSpan))
                } else {
                    clamped = min(max(rawStop, levels.entry + minSpan), levels.entry + maxSpan)
                }
                if clamped.isFinite && clamped > 0 {
                    drawings[idx] = ChartDrawing(
                        id: old.id,
                        tool: old.tool,
                        first: old.first,
                        second: DrawingAnchor(time: old.second.time, price: clamped),
                        points: old.points,
                        targetPrice: old.targetPrice ?? levels.target
                    )
                    let now = Date()
                    if now.timeIntervalSince(lastTargetHapticAt) > 0.14 {
                        lastTargetHapticAt = now
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                }
            }
        case .ignored:
            break
        }
    }

    private func handleChartDragEnded(
        startLocation: CGPoint,
        location: CGPoint,
        translation: CGSize,
        frame: CandleChartFrame,
        layout: ChartLayout?
    ) {
        guard pinchBase == nil, activeDrag != nil || longPressCrosshairActive else { return }
        let mode: ChartDragMode = longPressCrosshairActive
            ? .crosshair
            : (activeDrag ?? dragMode(at: startLocation, frame: frame, layout: layout))
        if mode == .drawing, let layout {
            if selectedTool == .brush {
                finishBrushStroke(at: frame.local(location), plot: frame.plotSize, layout: layout)
            } else if selectedTool == .eraser {
                eraseDrawing(at: frame.local(location), plot: frame.plotSize, layout: layout)
            } else {
                let end = frame.local(location)
                let start = frame.local(startLocation)
                if selectedTool == .trend, firstAnchor == nil,
                   hypot(translation.width, translation.height) >= 6,
                   anchor(at: end, plot: frame.plotSize, layout: layout) != nil {
                    firstAnchor = anchor(at: start, plot: frame.plotSize, layout: layout)
                }
                addAnchor(at: end, plot: frame.plotSize, layout: layout)
            }
        } else if case .dragManualTarget = mode {
            saveDrawings()
        } else if case .dragManualStop = mode {
            saveDrawings()
        }
        if mode != .ignored {
            onInteractionChange?(false)
        }
        activeDrag = nil
        dragBase = nil
        priceOffsetBase = nil
        dragSpanBase = nil
        priceScaleBase = nil
        timeScaleBase = nil
        timeScaleScrollBackBase = nil
        if longPressCrosshairActive {
            longPressCrosshairActive = false
            if !crosshairEnabled { crosshairState.location = nil }
        }
        if mode == .timeAxis {
            // Snap once after the axis drag ends; mid-drag stays continuous.
            visibleCount = min(max(visibleCount.rounded(), 15), visibleLimit)
            pushSynchronizedVisibleBars()
        }
    }

    private func handleChartDragCancelled() {
        let wasActive = activeDrag != nil && activeDrag != .ignored
        activeDrag = nil
        dragBase = nil
        priceOffsetBase = nil
        dragSpanBase = nil
        priceScaleBase = nil
        timeScaleBase = nil
        timeScaleScrollBackBase = nil
        activeBrushPoints = []
        lastBrushPoint = nil
        if wasActive {
            onInteractionChange?(false)
        }
    }

    private var chartCanvas: some View {
        GeometryReader { geo in
            let layout = makeLayout()
            let frame = CandleChartFrame(size: geo.size, serverStyle: serverStyle, compact: layout?.compactAxis == true)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    guard let layout else { return }
                    ctx.scaleBy(x: frame.scale, y: frame.scale)
                    if let serverHeader {
                        let logicalH = max(720, frame.origin.y + frame.size.height)
                        serverHeader.draw(in: &ctx, layout: layout, canvasHeight: logicalH)
                    }
                    ctx.translateBy(x: frame.origin.x, y: frame.origin.y)
                    drawCandleChart(&ctx, frame: frame, layout: layout)
                    drawHunts(&ctx, layout: layout, plot: frame.plotSize)
                    drawAnnotations(&ctx, plot: frame.plotSize, layout: layout)
                }
                CandleChartPanOverlay(
                    isDisabled: selectedTool != .pan || crosshairEnabled || longPressCrosshairActive || pinchBase != nil,
                    isPriceScaleModified: abs(priceScale - 1) > 0.02 || abs(priceOffset) > 1e-12,
                    classifyTarget: { start in
                        panTarget(at: start, frame: frame, layout: layout)
                    },
                    onBeganOrChanged: { start, location, translation in
                        handleChartDragChanged(
                            startLocation: start,
                            location: location,
                            translation: translation,
                            frame: frame,
                            layout: layout
                        )
                    },
                    onEnded: { start, location, translation in
                        handleChartDragEnded(
                            startLocation: start,
                            location: location,
                            translation: translation,
                            frame: frame,
                            layout: layout
                        )
                    },
                    onCancelled: {
                        handleChartDragCancelled()
                    }
                )
            }
            .task(id: "\(symbol)|\(interval)|\(chartCandles.first?.time ?? 0)|\(chartCandles.last?.time ?? 0)|\(chartCandles.count)|\(analysis != nil)|\(originHunt != nil)") {
                hunts = []
                guard analysis == nil, originHunt == nil, position == nil else { return }
                let bars = chartCandles
                let timeframe = interval
                let result = await Task.detached(priority: .utility) {
                    ChartHunt.load(bars, interval: timeframe)
                }.value
                if !Task.isCancelled { hunts = result }
            }
            .accessibilityHidden(position != nil)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                crosshairState.location = nil
                crosshairEnabled = false
                withAnimation(.easeOut(duration: 0.2)) {
                    resetViewport()
                    pushSynchronizedVisibleBars()
                }
            }
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.35)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .onChanged { value in
                        // Long-press crosshair is for pan mode only; drawing tools
                        // (especially the freehand brush) must not be hijacked mid-stroke.
                        guard selectedTool == .pan || crosshairEnabled else { return }
                        switch value {
                        case .second(true, let drag):
                            if !longPressCrosshairActive {
                                longPressCrosshairActive = true
                                onInteractionChange?(true)
                            }
                            if let drag {
                                let local = frame.local(drag.location)
                                crosshairState.location = CGPoint(
                                    x: min(max(local.x, 0), frame.plotSize.width),
                                    y: min(max(local.y, 0), frame.plotSize.height)
                                )
                            }
                        default:
                            break
                        }
                    }
                    .onEnded { _ in
                        if longPressCrosshairActive {
                            longPressCrosshairActive = false
                            onInteractionChange?(false)
                        }
                        if !crosshairEnabled {
                            crosshairState.location = nil
                        }
                    }
            )
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        handleChartDragChanged(
                            startLocation: value.startLocation,
                            location: value.location,
                            translation: value.translation,
                            frame: frame,
                            layout: layout
                        )
                    }
                    .onEnded { value in
                        handleChartDragEnded(
                            startLocation: value.startLocation,
                            location: value.location,
                            translation: value.translation,
                            frame: frame,
                            layout: layout
                        )
                    },
                including: (selectedTool != .pan || crosshairEnabled) ? .all : .none
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        guard !longPressCrosshairActive else { return }
                        viewportAdjusted = true
                        if pinchBase == nil {
                            onInteractionChange?(true)
                            activeDrag = nil
                            dragBase = nil
                            priceOffsetBase = nil
                            dragSpanBase = nil
                            pinchScrollBackBase = scrollBack
                            let anchorX = Double(value.startAnchor.x * geo.size.width - frame.origin.x * frame.scale)
                            let plotW = max(1.0, Double(frame.plotSize.width * frame.scale))
                            let plotFrac = min(max(anchorX / plotW, 0), 1)
                            pinchAnchorU = plotFrac
                            activeBrushPoints = []
                            lastBrushPoint = nil
                            priceScaleBase = nil
                            timeScaleBase = nil
                            timeScaleScrollBackBase = nil
                        }
                        let base = pinchBase ?? visibleCount
                        let startSB = pinchScrollBackBase ?? scrollBack
                        let u = pinchAnchorU ?? 0.5
                        if pinchBase == nil { pinchBase = base }
                        // Spreading fingers (magnification > 1) zooms IN by showing fewer candles.
                        let updated = visibleBarsForZoom(base / Double(max(value.magnification, 0.05)))
                        if visibleCount != updated {
                            visibleCount = updated
                            // Keep the bar under the fingers fixed even at the live edge.
                            let rawSB = startSB + zoomShift(from: base, to: updated, anchor: u)
                            scrollBack = min(max(rawSB, -futureLimit), maximumScrollBack)
                        }
                    }
                    .onEnded { _ in
                        visibleCount = min(max(visibleCount.rounded(), 15), visibleLimit)
                        pinchBase = nil
                        pinchScrollBackBase = nil
                        pinchAnchorU = nil
                        pushSynchronizedVisibleBars()
                        onInteractionChange?(false)
                    }
            )
            .overlay(alignment: .topLeading) {
                ChartCrosshairOverlay(
                    crosshairState: crosshairState,
                    frame: frame,
                    layout: layout,
                    serverStyle: serverStyle,
                    timeText: timeText
                ) {
                    EmptyView()
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if hidesControlsBar {
                    Button {
                        priceOffset = 0
                        viewportAdjusted = true
                        logScaleOverride = !effectiveLogScale
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Text("Log")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(effectiveLogScale ? .white : .primary)
                            .padding(.horizontal, 6)
                            .frame(height: 18)
                            .background(
                                effectiveLogScale ? Color.accentColor : Color(.secondarySystemBackground).opacity(0.92),
                                in: RoundedRectangle(cornerRadius: 4)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(effectiveLogScale ? Color.clear : Color.primary.opacity(0.16), lineWidth: 0.6)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(effectiveLogScale ? "غیرفعال کردن مقیاس لگاریتمی" : "فعال کردن مقیاس لگاریتمی")
                    .padding(.trailing, 4)
                    .padding(.bottom, 2)
                } else {
                    Button(action: handleResetButtonTap) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(
                                isViewportModified
                                    ? Color.white
                                    : (serverStyle ? ServerChartStyle.axis : .primary)
                            )
                            .frame(width: 28, height: 28)
                            .background(
                                isViewportModified
                                    ? Color.accentColor
                                    : (serverStyle ? Color(white: 0.94) : Color(.secondarySystemBackground).opacity(0.92)),
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(
                                        isViewportModified
                                            ? Color.clear
                                            : (serverStyle ? ServerChartStyle.border : Color.primary.opacity(0.16)),
                                        lineWidth: 0.7
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("بازنشانی نمای چارت")
                    .padding(.trailing, 8)
                    .padding(.bottom, 8)
                }
            }
            .onAppear {
                loadDrawings()
                resetViewport()
            }
            .onChange(of: analysisFrameKey, initial: true) {
                if (framesAnalysisViewport || position != nil || !serverStyle), !viewportAdjusted { resetViewport() }
            }
            .onChange(of: chartCandles.count) { oldCount, newCount in
                if (position != nil || ((framesAnalysisViewport || !serverStyle) && analysis != nil)),
                   !viewportAdjusted, newCount >= 2, (oldCount < 2 || newCount > oldCount + 10) {
                    resetViewport()
                }
            }
            .onChange(of: initialVisibleBars) {
                resetViewport()
            }
            .onChange(of: visibleCount) {
                // Only propagate immediately for button taps (not mid-pinch/drag).
                if pinchBase == nil && activeDrag == nil {
                    pushSynchronizedVisibleBars()
                }
            }
            .onChange(of: synchronizedVisibleBars?.wrappedValue) {
                guard let value = synchronizedVisibleBars?.wrappedValue, value.isFinite else { return }
                let bounded = min(max(value, 15), visibleLimit).rounded()
                if abs(visibleCount - bounded) > 0.5 {
                    viewportAdjusted = true
                    visibleCount = bounded
                }
            }
            .onDisappear { handleChartDisappear() }
            .onChange(of: snapshotEndTime) {
                if !viewportAdjusted { resetViewport() }
            }
            .onChange(of: chartCandles.last?.time) { oldTime, _ in
                guard !followsLatest, scrollBack > 0.5 || focusTime != nil,
                      let oldTime, let index = chartCandles.lastIndex(where: { $0.time <= oldTime }) else { return }
                if viewportAdjusted || !serverStyle {
                    let delta = max(0, chartCandles.count - index - 1)
                    if delta > 0 {
                        scrollBack = min(maximumScrollBack, scrollBack + Double(delta))
                    }
                } else {
                    resetViewport()
                }
            }
            .onChange(of: storageKey) {
                loadDrawings()
                if !serverStyle { resetViewport() }
            }
            .onChange(of: useLogScale) {
                priceOffset = 0
                priceOffsetBase = nil
                priceScale = 1
            }
            .onChange(of: selectedTool) {
                firstAnchor = nil
                activeBrushPoints = []
                lastBrushPoint = nil
            }
        }
        .overlay(alignment: .bottomLeading) {
            if !serverStyle {
                floatingGlassDrawingRail
                    .padding(.leading, 6)
                    .padding(.bottom, 34)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if !serverStyle && selectedTool != .pan {
                Text(toolPromptText)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassEffect(.regular, in: Capsule())
                    .environment(\.layoutDirection, .rightToLeft)
                    .padding(.leading, 44)
                    .padding(.bottom, 26)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if serverStyle && !hidesControlsBar {
                serverGlassDrawingBar
                    .padding(.leading, 8)
                    .padding(.bottom, 22)
            }
        }
        .confirmationDialog("حذف رسم‌ها", isPresented: $showClearDrawingsDialog, titleVisibility: .visible) {
            Button("پاک کردن همه رسم‌ها (\(drawings.count))", role: .destructive) {
                clearAllDrawings()
            }
            if !drawings.isEmpty {
                Button("حذف آخرین رسم") {
                    removeLastDrawing()
                    collapseDrawingToolbars()
                }
            }
            Button("انصراف", role: .cancel) {}
        }
    }

    private var analysisFrameKey: String {
        guard let analysis else { return "" }
        let barCount = analysis.viewport?.visibleBarCount.map(String.init) ?? ""
        let zoneId = analysis.oteZone?.stableZoneId ?? ""
        let originTime = analysis.wave.map { String(Int64($0.origin.time)) } ?? ""
        let triggerTime = analysis.triggerBreak.map { String(Int64($0.startTime)) } ?? ""
        return "\(barCount)|\(zoneId)|\(originTime)|\(triggerTime)"
    }

    private func handleChartDisappear() {
        isDrawingRailExpanded = false
        isServerDrawingBarExpanded = false
        selectedTool = .pan
        firstAnchor = nil
        let wasInteracting = activeDrag != nil || pinchBase != nil || longPressCrosshairActive
        activeDrag = nil
        pinchBase = nil
        pinchScrollBackBase = nil
        pinchAnchorU = nil
        longPressCrosshairActive = false
        dragBase = nil
        priceOffsetBase = nil
        dragSpanBase = nil
        priceScaleBase = nil
        timeScaleBase = nil
        timeScaleScrollBackBase = nil
        activeBrushPoints = []
        lastBrushPoint = nil
        if wasInteracting {
            onInteractionChange?(false)
        }
    }

    private func pushSynchronizedVisibleBars() {
        if let synchronizedVisibleBars,
           abs(synchronizedVisibleBars.wrappedValue - visibleCount) > 0.5 {
            synchronizedVisibleBars.wrappedValue = visibleCount
        }
    }

    private var zoomControls: some View {
        HStack(spacing: serverStyle ? 6 : 4) {
            Button {
                priceOffset = 0
                viewportAdjusted = true
                logScaleOverride = !effectiveLogScale
            } label: {
                Text("Log")
                    .font(.system(size: serverStyle ? 11 : 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, serverStyle ? 7 : 6)
                    .frame(height: serverStyle ? 30 : 24)
                    .background(
                        effectiveLogScale ? Color.accentColor : Color.black.opacity(serverStyle ? 0.55 : 0.45),
                        in: RoundedRectangle(cornerRadius: serverStyle ? 7 : 6)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(effectiveLogScale ? "غیرفعال کردن مقیاس لگاریتمی" : "فعال کردن مقیاس لگاریتمی")

            zoomButton(crosshairEnabled ? "scope" : "plus", title: "نشانگر قیمت (Crosshair)", active: crosshairEnabled) {
                crosshairEnabled.toggle()
                if !crosshairEnabled { crosshairState.location = nil }
            }
            if !serverStyle && abs(scrollBack) > 0.5 {
                zoomButton("forward.end.fill", title: "آخرین کندل") {
                    scrollBack = 0
                    viewportAdjusted = true
                }
            }
        }
    }

    /// Button-driven zoom: rounded, anchored around the viewport center when inspecting history, kept in sync with comparison charts.
    private func zoomChart(by factor: Double) {
        viewportAdjusted = true
        let base = visibleCount
        let updated = min(max((base * factor).rounded(), 15), visibleLimit)
        guard abs(updated - base) > 0.01 else { return }
        visibleCount = updated
        if abs(scrollBack) > 0.5 {
            let rawSB = scrollBack + zoomShift(from: base, to: updated, anchor: 0.5)
            scrollBack = min(max(rawSB, -futureLimit), maximumScrollBack)
        } else {
            scrollBack = min(max(scrollBack, -futureLimit), maximumScrollBack)
        }
        pushSynchronizedVisibleBars()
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

    /// Never allow the window to shrink below the visible slot count: scrolling past
    /// the oldest data used to produce a shorter slice, which changed `slots`/`step`
    /// mid-drag and stretched the candles (rubber-band look). With this clamp the
    /// slice keeps a constant width, so `step` never changes while panning.
    private var maximumScrollBack: Double {
        let visibleSlots = Int(min(max(visibleCount, 15), 2500).rounded())
        return Double(max(0, chartCandles.count - min(visibleSlots, chartCandles.count)))
    }

    /// Upper bound for how many candles can be visible at once.
    private var visibleLimit: Double { 2500 }

    // Layout uses whole candle slots. Ignore sub-slot zoom updates while keeping pan fractional.
    private func visibleBarsForZoom(_ proposed: Double) -> Double {
        min(max(proposed, 15), visibleLimit).rounded()
    }

    private func moveViewport(to barsBack: Double) {
        // Continuous (no rounding) so panning follows the finger smoothly; the
        // renderer rounds the slice boundaries and the chart never jumps.
        let updated = min(max(barsBack, -futureLimit), maximumScrollBack)
        guard abs(scrollBack - updated) > 0.0001 else { return }
        scrollBack = updated
        if drawingContext != nil {
            viewportAdjusted = true
            isBrowsingTime = true
            followsLatest = updated == 0 && (latestCandles == nil || showsLatestCandles)
        }
    }

    private struct SignalBoundingBox {
        let minTime: Double
        let maxTime: Double
        let minPrice: Double
        let maxPrice: Double
    }

    /// Computes a bounding box spanning every drawn signal anchor (origin, Fib start/end & levels,
    /// BOS/CHoCH breaks, trigger break, power callouts, and optional Forward Trade Entry/SL/TP).
    private func computeSignalBoundingBox(analysis: AnalysisGeometry?, position: ForwardChartPosition?) -> SignalBoundingBox? {
        var minT = Double.infinity
        var maxT = -Double.infinity
        var minP = Double.infinity
        var maxP = -Double.infinity

        func includeTime(_ t: Double?) {
            guard let t, t.isFinite else { return }
            if t < minT { minT = t }
            if t > maxT { maxT = t }
        }
        func includePrice(_ p: Double?) {
            guard let p, p.isFinite, p > 0 else { return }
            if p < minP { minP = p }
            if p > maxP { maxP = p }
        }

        if let analysis {
            let hasWave = analysis.wave != nil
            var coreStartLimit = Double.infinity
            if let wave = analysis.wave {
                includeTime(wave.origin.time); includePrice(wave.origin.price)
                includeTime(wave.extreme.time); includePrice(wave.extreme.price)
                coreStartLimit = min(coreStartLimit, wave.origin.time)
                if wave.origin.hasLiquiditySweep == true {
                    includePrice(wave.origin.sweepPrice)
                    if let swt = wave.origin.sweepTime,
                       abs(wave.origin.time - swt) <= intervalDuration * 65 {
                        includeTime(swt)
                    }
                }
            }
            if let zone = analysis.oteZone {
                includeTime(zone.boxStartTime)
                includeTime(zone.boxEndTime)
                includePrice(zone.fib618)
                includePrice(zone.fib705)
                includePrice(zone.fib786)
                if zone.hasOriginLiquiditySweep == true {
                    includePrice(zone.originSweepPrice)
                }
                if zone.returnHunt == true {
                    includeTime(zone.returnTurnTime)
                    includePrice(zone.returnPrice)
                }
                if let levels = zone.levels {
                    for level in levels { includePrice(level.price) }
                }
            }
            if let trig = analysis.triggerBreak {
                includeTime(trig.startTime)
                includeTime(trig.endTime)
                includePrice(trig.level)
                coreStartLimit = min(coreStartLimit, trig.startTime)
            }
            if let tl = analysis.trendlineBreak {
                includeTime(tl.startTime); includePrice(tl.startPrice)
                includeTime(tl.endTime); includePrice(tl.endPrice)
            }
            if let breaks = analysis.breaks {
                let breakFloor = hasWave && coreStartLimit.isFinite
                    ? coreStartLimit - intervalDuration * 28
                    : -Double.infinity
                for brk in breaks where brk.startTime >= breakFloor {
                    includeTime(brk.startTime)
                    includeTime(brk.endTime)
                    includePrice(brk.level)
                }
            }
            if let callouts = analysis.powerCallouts {
                for callout in [callouts.impulse, callouts.pullback].compactMap({ $0 }) {
                    includeTime(callout.startTime); includePrice(callout.startPrice)
                    includeTime(callout.endTime); includePrice(callout.endPrice)
                }
            }
            if let legs = analysis.waveLegs {
                for leg in legs where leg.isSignalImpulse == true || leg.isSignalPullback == true {
                    includeTime(leg.startTime); includePrice(leg.startPrice)
                    includeTime(leg.endTime); includePrice(leg.endPrice)
                }
            }
            if let live = analysis.liveCandle {
                includeTime(live.time)
                includePrice(live.close)
            }
            // Only fall back to broad server viewport bounds when there is no specific wave OTE setup.
            if !hasWave, let vp = analysis.viewport {
                includeTime(vp.fromTime)
                includeTime(vp.toTime)
            }
        }
        if let hunt = originHunt {
            if hunt.time.isFinite, hunt.time > 0 {
                includeTime(hunt.time)
            }
            if hunt.pivotTime.isFinite, hunt.pivotTime > 0, hunt.time.isFinite,
               abs(hunt.time - hunt.pivotTime) <= intervalDuration * 65 {
                includeTime(hunt.pivotTime)
            }
            includePrice(hunt.level)
        }
        if let position {
            includeTime(position.entryTime)
            includeTime(position.exitTime)
            includePrice(position.entry)
            if position.showsTPStopBands {
                includePrice(position.stop)
                includePrice(position.target)
            }
            if let exitPrice = position.exitPrice, exitPrice.isFinite, exitPrice > 0 {
                includePrice(exitPrice)
            }
        }
        guard minT.isFinite, maxT.isFinite, maxT >= minT else { return nil }
        return SignalBoundingBox(
            minTime: minT,
            maxTime: maxT,
            minPrice: minP.isFinite ? minP : 0,
            maxPrice: maxP.isFinite ? maxP : 0
        )
    }

    private var isViewportModified: Bool {
        viewportAdjusted || abs(priceScale - 1) > 0.01 || abs(priceOffset) > 1e-12 || showsLatestCandles || crosshairEnabled
    }

    private func handleResetButtonTap() {
        crosshairState.location = nil
        crosshairEnabled = false
        selectedTool = .pan
        firstAnchor = nil
        activeDrag = nil
        pinchBase = nil
        pinchScrollBackBase = nil
        pinchAnchorU = nil
        longPressCrosshairActive = false
        dragBase = nil
        priceOffsetBase = nil
        dragSpanBase = nil
        priceScaleBase = nil
        timeScaleBase = nil
        timeScaleScrollBackBase = nil
        activeBrushPoints = []
        lastBrushPoint = nil
        onInteractionChange?(false)
        withAnimation(.easeOut(duration: 0.2)) {
            resetViewport()
            pushSynchronizedVisibleBars()
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func resetViewport() {
        showsLatestCandles = false
        followsLatest = drawingContext != nil && snapshotEndTime == nil && focusTime == nil
        isBrowsingTime = false
        viewportAdjusted = false
        priceScale = 1
        priceOffset = 0
        scrollBack = 0

        // Smart framing for Forward Trade charts so BOS/CHoCH/OTE structure + full SL/TP box fit immediately.
        if serverStyle, let pos = position, chartCandles.count >= 2 {
            let lastIdx = chartCandles.count - 1
            let entryIdx = chartCandles.lastIndex(where: { $0.time <= pos.entryTime }) ?? lastIdx
            let box = computeSignalBoundingBox(analysis: analysis, position: pos)
            let structureTime = box?.minTime
            let structureIdx: Int
            if let structureTime, let found = chartCandles.firstIndex(where: { $0.time >= structureTime }) {
                structureIdx = max(0, min(found, entryIdx))
            } else {
                structureIdx = max(0, entryIdx - 38)
            }

            let rightIdx: Int
            if let snapshotEndTime, let snapIdx = chartCandles.lastIndex(where: { $0.time <= snapshotEndTime }) {
                rightIdx = min(lastIdx, max(snapIdx, entryIdx + 12))
            } else if let focusTime, let focIdx = chartCandles.lastIndex(where: { $0.time <= focusTime }) {
                rightIdx = min(lastIdx, focIdx + 14)
            } else if let exitTime = pos.exitTime, let exitIdx = chartCandles.lastIndex(where: { $0.time <= exitTime }) {
                rightIdx = min(lastIdx, max(exitIdx + 10, entryIdx + 18))
            } else {
                let desiredLive = lastIdx - structureIdx + 1 <= 260 ? lastIdx : min(lastIdx, entryIdx + 90)
                rightIdx = max(entryIdx + 12, desiredLive)
            }

            let rawSpan = max(1, rightIdx - structureIdx + 1)
            let padLeft = max(10, min(40, Int((Double(rawSpan) * 0.20).rounded(.up))))
            let paddedLeft = max(0, structureIdx - padLeft)
            let paddedRight = min(lastIdx, rightIdx)
            let targetVisible = min(2500, max(62, paddedRight - paddedLeft + 1))
            visibleCount = Double(targetVisible)
            scrollBack = min(maximumScrollBack, Double(max(0, lastIdx - paddedRight)))
            return
        }

        // Smart auto-fit framing for Signal Detail charts covering origin, Fib anchors/levels,
        // BOS/CHoCH breaks, trigger reason, and callouts tightly so candles fill the frame.
        if serverStyle, framesAnalysisViewport, position == nil, !wideServerViewport,
           initialVisibleBars == nil, snapshotEndTime == nil, focusTime == nil,
           let analysis, chartCandles.count >= 2 {
            let lastIdx = chartCandles.count - 1
            if let box = computeSignalBoundingBox(analysis: analysis, position: nil),
               let minIdx = chartCandles.firstIndex(where: { $0.time >= box.minTime }),
               let maxIdx = chartCandles.lastIndex(where: { $0.time <= box.maxTime }) {
                let coreStart = min(minIdx, maxIdx)
                let coreEnd = max(minIdx, maxIdx)
                let rawSpan = max(1, coreEnd - coreStart + 1)
                let padLeft = max(8, min(28, Int((Double(rawSpan) * 0.12).rounded(.up))))
                let padRight = max(4, min(14, Int((Double(rawSpan) * 0.08).rounded(.up))))
                let paddedLeft = max(0, coreStart - padLeft)
                let paddedRight = min(lastIdx, coreEnd + padRight)
                let targetVisible = min(2500, max(62, paddedRight - paddedLeft + 1))
                visibleCount = Double(targetVisible)
                let desiredBack = max(0, lastIdx - paddedRight)
                scrollBack = min(maximumScrollBack, Double(desiredBack))
                return
            }
        }

        // Also auto-frame the full Fib wave (origin + break peak + OTE zone) on mobile live charts.
        if !serverStyle, let analysis, chartCandles.count >= 2 {
            let lastIdx = chartCandles.count - 1
            if let box = computeSignalBoundingBox(analysis: analysis, position: position),
               let minIdx = chartCandles.firstIndex(where: { $0.time >= box.minTime }) {
                let coreEnd = max(minIdx, chartCandles.lastIndex(where: { $0.time <= box.maxTime }) ?? lastIdx)
                let rightIdx = max(coreEnd, lastIdx)
                let rawSpan = max(1, rightIdx - minIdx + 1)
                let padLeft = max(8, Int((Double(rawSpan) * 0.13).rounded(.up)))
                let paddedLeft = max(0, minIdx - padLeft)
                let targetVisible = min(2500, max(130, rightIdx - paddedLeft + 1))
                visibleCount = Double(targetVisible)
                scrollBack = 0
                return
            }
        }

        let viewport = framesAnalysisViewport ? analysis?.viewport : nil
        let usualCount = initialVisibleBars ?? viewport?.visibleBarCount ?? 105
        var count = wideServerViewport && viewport?.zoom != "out" ? max(220, usualCount * 2) : usualCount
        if !serverStyle && initialVisibleBars == nil {
            count = max(count, 130)
        }
        visibleCount = Double(min(2500, max(15, count)))
        if snapshotEndTime == nil, focusTime == nil,
           framesAnalysisViewport, position == nil,
           let viewport,
           let toIndex = chartCandles.lastIndex(where: { $0.time <= viewport.toTime }) {
            // Frame the exact server analysis window (fromTime...toTime) instead
            // of slamming back to the latest candle, so reset always brings the
            // OTE zone / wave back into view.
            if let fromIndex = chartCandles.firstIndex(where: { $0.time >= viewport.fromTime }) {
                let span = max(1, toIndex - fromIndex + 1)
                if span > Int(visibleCount) {
                    visibleCount = Double(min(2500, max(15, span)))
                }
            }
            let desiredBack = max(0, chartCandles.count - toIndex - 1)
            scrollBack = min(maximumScrollBack, Double(desiredBack))
        } else if let snapshotEndTime, let index = chartCandles.lastIndex(where: { $0.time <= snapshotEndTime }) {
            scrollBack = min(maximumScrollBack, Double(chartCandles.count - index - 1))
        } else if let focusTime, let index = chartCandles.lastIndex(where: { $0.time <= focusTime }) {
            let afterFocus = serverStyle ? max(8, Int(visibleCount * 0.24)) : 35
            scrollBack = min(maximumScrollBack, Double(max(0, chartCandles.count - min(chartCandles.count, index + afterFocus))))
        }
    }

    private var storageKey: String {
        if let drawingContext { return "trade_chart_drawings_v1_" + drawingContext }
        return "chart_drawings_v1_" + symbol.uppercased()
    }

    /// How far (in candle slots) the chart can be dragged past the latest candle to reveal empty space.
    private var futureLimit: Double { min(max(visibleCount, 15), 400) * 0.5 }

    private var toolPromptText: String {
        switch selectedTool {
        case .eraser:
            return "روی رسم بزنید"
        case .horizontal:
            return "روی قیمت بزنید"
        case .brush:
            return "روی نمودار بکشید"
        case .longPosition, .shortPosition:
            return firstAnchor == nil ? "نقطه ورود (Entry)" : "نقطه حد ضرر (SL)"
        case .ruler:
            return firstAnchor == nil ? "شروع متر" : "پایان متر"
        case .fibonacci:
            return firstAnchor == nil ? "شروع فیبو (0)" : "پایان فیبو (1)"
        default:
            return firstAnchor == nil ? "نقطه اول" : "نقطه دوم"
        }
    }

    private var floatingGlassDrawingRail: some View {
        VStack(spacing: 4) {
            if isDrawingRailExpanded {
                VStack(spacing: 4) {
                    Divider()
                        .frame(width: 18)
                        .opacity(0.45)

                    ForEach(DrawingTool.toolbarTools, id: \.self) { tool in
                        let isSelected = selectedTool == tool
                        Button {
                            selectDrawingTool(tool)
                        } label: {
                            Image(systemName: tool.systemImage)
                                .font(.system(size: 11.5, weight: isSelected ? .bold : .medium))
                                .foregroundStyle(isSelected ? .white : .primary)
                                .frame(width: 28, height: 26)
                                .background(
                                    isSelected ? Color.accentColor : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: tool.title))
                    }

                    Divider()
                        .frame(width: 18)
                        .opacity(0.45)

                    Button {
                        crosshairEnabled.toggle()
                        isDrawingRailExpanded = false
                        if !crosshairEnabled { crosshairState.location = nil }
                    } label: {
                        Image(systemName: "scope")
                            .font(.system(size: 11.5, weight: crosshairEnabled ? .bold : .medium))
                            .foregroundStyle(crosshairEnabled ? .white : .primary)
                            .frame(width: 28, height: 26)
                            .background(
                                crosshairEnabled ? Color.accentColor : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("نشانگر قیمت (Crosshair)")

                    if !drawings.isEmpty {
                        Button {
                            removeLastDrawing()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.orange)
                                .frame(width: 28, height: 26)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("حذف آخرین رسم")

                        Button {
                            showClearDrawingsDialog = true
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.red)
                                .frame(width: 28, height: 26)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("پاک کردن رسم‌ها")
                    }
                }
                .transition(.opacity)
            }
            if !isDrawingRailExpanded && selectedTool != .pan {
                Button {
                    selectDrawingTool(.pan)
                } label: {
                    Image(systemName: DrawingTool.pan.systemImage)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 26)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: DrawingTool.pan.title))
            }
            Button {
                withAnimation(.snappy(duration: 0.14)) {
                    isDrawingRailExpanded.toggle()
                }
            } label: {
                Image(systemName: isDrawingRailExpanded ? "chevron.left" : "pencil.tip.crop.circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isDrawingRailExpanded ? .secondary : Color.accentColor)
                    .frame(width: 28, height: 26)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isDrawingRailExpanded ? "بستن ابزارهای رسم" : "باز کردن ابزارهای رسم")
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 3)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
    }

    /// Compact horizontal Liquid Glass drawing bar for Signal Detail (`serverStyle`) charts.
    private var serverGlassDrawingBar: some View {
        VStack(alignment: .leading, spacing: 5) {
            if selectedTool != .pan {
                Text(toolPromptText)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .glassEffect(.regular, in: Capsule())
                    .environment(\.layoutDirection, .rightToLeft)
            }

            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 3) {
                    Button {
                        withAnimation(.snappy(duration: 0.14)) {
                            isServerDrawingBarExpanded.toggle()
                        }
                    } label: {
                        Image(systemName: isServerDrawingBarExpanded ? "xmark" : (selectedTool == .pan ? "pencil.tip.crop.circle" : selectedTool.systemImage))
                            .font(.system(size: isServerDrawingBarExpanded ? 11 : 13, weight: .semibold))
                            .foregroundStyle(isServerDrawingBarExpanded ? .secondary : (selectedTool == .pan ? Color.primary : Color.accentColor))
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isServerDrawingBarExpanded ? "بستن ابزارهای رسم" : "ابزارهای رسم")

                    if isServerDrawingBarExpanded {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 2) {
                                ForEach(DrawingTool.toolbarTools, id: \.self) { tool in
                                    let isSelected = selectedTool == tool
                                    Button {
                                        selectDrawingTool(tool)
                                    } label: {
                                        Image(systemName: tool.systemImage)
                                            .font(.system(size: 11.5, weight: isSelected ? .bold : .medium))
                                            .foregroundStyle(isSelected ? .white : .primary)
                                            .frame(width: 28, height: 28)
                                            .background(
                                                isSelected ? Color.accentColor : Color.clear,
                                                in: Circle()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(String(localized: tool.title))
                                }

                                Divider()
                                    .frame(height: 16)
                                    .opacity(0.4)
                                    .padding(.horizontal, 2)

                                Button {
                                    crosshairEnabled.toggle()
                                    if !crosshairEnabled { crosshairState.location = nil }
                                } label: {
                                    Image(systemName: "scope")
                                        .font(.system(size: 11.5, weight: crosshairEnabled ? .bold : .medium))
                                        .foregroundStyle(crosshairEnabled ? .white : .primary)
                                        .frame(width: 28, height: 28)
                                        .background(
                                            crosshairEnabled ? Color.accentColor : Color.clear,
                                            in: Circle()
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("نشانگر قیمت (Crosshair)")

                                if !drawings.isEmpty {
                                    Button {
                                        removeLastDrawing()
                                    } label: {
                                        Image(systemName: "arrow.uturn.backward")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(.orange)
                                            .frame(width: 28, height: 28)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("حذف آخرین رسم")

                                    Button {
                                        showClearDrawingsDialog = true
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(.red)
                                            .frame(width: 28, height: 28)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("پاک کردن رسم‌ها")
                                }
                            }
                        }
                        .frame(maxWidth: 300)
                    } else {
                        if selectedTool != .pan {
                            Button {
                                selectDrawingTool(.pan)
                            } label: {
                                Image(systemName: DrawingTool.pan.systemImage)
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 26, height: 26)
                                    .background(Color.accentColor, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: DrawingTool.pan.title))
                        }
                        if crosshairEnabled {
                            Button {
                                crosshairEnabled = false
                                crosshairState.location = nil
                            } label: {
                                Image(systemName: "scope")
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 26, height: 26)
                                    .background(Color.accentColor, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("خاموش کردن نشانگر قیمت")
                        }
                    }
                }
                .padding(.horizontal, isServerDrawingBarExpanded ? 5 : 2)
                .padding(.vertical, 2)
                .glassEffect(.regular, in: Capsule())
            }
        }
    }

    private var drawingControls: some View {
        HStack(spacing: serverStyle ? 8 : 6) {
            Menu {
                ForEach(DrawingTool.toolbarTools, id: \.self) { tool in
                    Button(String(localized: tool.title)) {
                        selectDrawingTool(tool)
                    }
                }
            } label: {
                Label { Text(selectedTool.title) } icon: { Image(systemName: "pencil.tip.crop.circle") }
            }
            if selectedTool != .pan {
                Text(toolPromptText)
            }
            if !drawings.isEmpty {
                Button("حذف آخرین رسم", systemImage: "arrow.uturn.backward") {
                    removeLastDrawing()
                }
                .labelStyle(.iconOnly)

                Button("پاک کردن رسم‌ها", systemImage: "trash", role: .destructive) {
                    showClearDrawingsDialog = true
                }
                .labelStyle(.iconOnly)
                .foregroundStyle(.red)
            }
        }
        .font(serverStyle ? .caption : .caption2)
        .foregroundStyle(.white)
        .padding(.horizontal, serverStyle ? 8 : 6)
        .padding(.vertical, serverStyle ? 8 : 4)
        .background(.black.opacity(serverStyle ? 0.75 : 0.65), in: RoundedRectangle(cornerRadius: serverStyle ? 8 : 6))
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func loadDrawings() {
        isDrawingRailExpanded = false
        isServerDrawingBarExpanded = false
        selectedTool = .pan
        firstAnchor = nil
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let saved = try? AppMainCoders.decoder.decode([ChartDrawing].self, from: data) else {
            drawings = []
            return
        }
        drawings = saved
    }

    private func saveDrawings() {
        guard let data = try? AppMainCoders.encoder.encode(drawings) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    private func removeLastDrawing() {
        guard !drawings.isEmpty else { return }
        drawings.removeLast()
        saveDrawings()
    }

    private func collapseDrawingToolbars() {
        withAnimation(.easeOut(duration: 0.15)) {
            isDrawingRailExpanded = false
            isServerDrawingBarExpanded = false
        }
    }

    private func selectDrawingTool(_ tool: DrawingTool) {
        crosshairEnabled = false
        firstAnchor = nil
        let nextTool: DrawingTool = selectedTool == tool ? .pan : tool
        selectedTool = nextTool
        if nextTool == .pan {
            collapseDrawingToolbars()
        }
    }

    private func clearAllDrawings() {
        drawings.removeAll()
        firstAnchor = nil
        activeBrushPoints = []
        lastBrushPoint = nil
        saveDrawings()
        if selectedTool == .eraser {
            selectedTool = .pan
        }
        collapseDrawingToolbars()
    }

    private func distanceFromPoint(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        guard lenSq > 1e-6 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq, 0), 1)
        let projX = a.x + t * dx
        let projY = a.y + t * dy
        return hypot(p.x - projX, p.y - projY)
    }

    private func plotX(for time: Double, plotWidth: CGFloat, layout: ChartLayout) -> CGFloat {
        guard let first = layout.slice.first, let last = layout.slice.last, layout.slice.count > 1 else { return 0 }
        let step = plotWidth / CGFloat(max(layout.slots, 1))
        let slice = layout.slice
        let clampedIndex: Double
        if time < first.time {
            let dt = max(slice[1].time - slice[0].time, 1)
            clampedIndex = (time - first.time) / dt
        } else if time > last.time {
            let dt = max(slice[slice.count - 1].time - slice[slice.count - 2].time, 1)
            clampedIndex = Double(slice.count - 1) + (time - last.time) / dt
        } else {
            var lower = 0
            var upper = slice.count - 1
            while upper - lower > 1 {
                let middle = (lower + upper) / 2
                if slice[middle].time <= time { lower = middle } else { upper = middle }
            }
            let duration = slice[upper].time - slice[lower].time
            guard duration > 0 else { return 0 }
            clampedIndex = Double(lower) + (time - slice[lower].time) / duration
        }
        let rawX = (CGFloat(clampedIndex) + CGFloat(layout.pad) + 0.5) * step
        guard rawX.isFinite else { return 0 }
        return min(max(rawX, -plotWidth * 4), plotWidth * 5)
    }

    private func manualPositionXRange(drawing: ChartDrawing, plotWidth: CGFloat, layout: ChartLayout) -> (left: CGFloat, right: CGFloat) {
        let step = plotWidth / CGFloat(max(layout.slots, 1))
        let xA = plotX(for: drawing.first.time, plotWidth: plotWidth, layout: layout)
        let xB = plotX(for: drawing.second.time, plotWidth: plotWidth, layout: layout)
        let left = min(xA, xB)
        let minWidth = max(step * 12, 92)
        let right = max(max(xA, xB), left + minWidth)
        return (left, right)
    }

    private func intervalDurationSeconds(layout: ChartLayout) -> Double {
        let slice = layout.slice
        if slice.count >= 3 {
            let sample = slice.suffix(min(slice.count, 30))
            let diffs = zip(sample, sample.dropFirst()).map { $1.time - $0.time }.filter { $0 > 0 }.sorted()
            if !diffs.isEmpty { return diffs[diffs.count / 2] }
        }
        if slice.count >= 2, slice[1].time > slice[0].time {
            return slice[1].time - slice[0].time
        }
        return 300
    }

    private func formatElapsedDuration(_ seconds: Double) -> String {
        let totalMinutes = max(0, Int((seconds / 60.0).rounded()))
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    private func eraseDrawing(at point: CGPoint, plot: CGSize, layout: ChartLayout) {
        guard !drawings.isEmpty, plot.width > 0, plot.height > 0, layout.slice.count > 1 else { return }
        func x(_ time: Double) -> CGFloat {
            plotX(for: time, plotWidth: plot.width, layout: layout)
        }
        func y(_ price: Double) -> CGFloat {
            plot.height * CGFloat(layout.yFraction(for: price))
        }

        let threshold: CGFloat = 22
        var bestIndex: Int?
        var bestDistance: CGFloat = threshold

        for (idx, drawing) in drawings.enumerated().reversed() {
            let a = drawing.first
            let b = drawing.second
            let dist: CGFloat
            switch drawing.tool {
            case .pan, .eraser:
                continue
            case .horizontal:
                dist = abs(point.y - y(a.price))
            case .vertical:
                dist = abs(point.x - x(a.time))
            case .trend:
                dist = distanceFromPoint(point, toSegment: CGPoint(x: x(a.time), y: y(a.price)), CGPoint(x: x(b.time), y: y(b.price)))
            case .rectangle, .ruler:
                let x1 = min(x(a.time), x(b.time)), x2 = max(x(a.time), x(b.time))
                let y1 = min(y(a.price), y(b.price)), y2 = max(y(a.price), y(b.price))
                let box = CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
                dist = box.insetBy(dx: -8, dy: -8).contains(point) ? 0 : .infinity
            case .longPosition, .shortPosition:
                let levels = drawing.manualPositionPrices()
                let xRange = manualPositionXRange(drawing: drawing, plotWidth: plot.width, layout: layout)
                let yValues = [y(levels.entry), y(levels.stop), y(levels.target)]
                let y1 = yValues.min() ?? 0
                let y2 = yValues.max() ?? 0
                let box = CGRect(x: xRange.left, y: y1, width: xRange.right - xRange.left, height: y2 - y1)
                dist = box.insetBy(dx: -8, dy: -8).contains(point) ? 0 : .infinity
            case .fibonacci, .fibonacciExtension:
                let left = min(x(a.time), x(b.time))
                let right = max(x(a.time), x(b.time))
                let levels = drawing.tool == .fibonacci
                    ? [0.0, 0.618, 0.705, 0.786, 1.0]
                    : [0.0, 1.0, 1.272, 1.618, 2.0, 2.618]
                dist = levels.map { level in
                    let py = y(a.price + (b.price - a.price) * level)
                    return distanceFromPoint(point, toSegment: CGPoint(x: left, y: py), CGPoint(x: right, y: py))
                }.min() ?? .infinity
            case .brush:
                let anchors = drawing.points ?? [a, b]
                let pts = anchors.map { CGPoint(x: x($0.time), y: y($0.price)) }
                if pts.count < 2 {
                    dist = pts.first.map { hypot(point.x - $0.x, point.y - $0.y) } ?? .infinity
                } else {
                    var minSeg = CGFloat.infinity
                    for i in 0..<(pts.count - 1) {
                        minSeg = min(minSeg, distanceFromPoint(point, toSegment: pts[i], pts[i + 1]))
                    }
                    dist = minSeg
                }
            }
            if dist <= bestDistance {
                bestDistance = dist
                bestIndex = idx
                if dist == 0 { break }
            }
        }
        if let bestIndex {
            drawings.remove(at: bestIndex)
            saveDrawings()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func anchor(at point: CGPoint, plot: CGSize, layout: ChartLayout) -> DrawingAnchor? {
        let plotWidth = plot.width
        let plotHeight = plot.height
        guard plotWidth > 0, plotHeight > 0, point.x >= 0, point.x <= plotWidth,
              point.y >= 0, point.y <= plotHeight,
              layout.slice.count >= 2 else { return nil }
        let step = plotWidth / CGFloat(max(layout.slots, 1))
        let fractionalIndex = Double(point.x / step) - layout.pad - 0.5
        let slice = layout.slice
        let lastIndex = slice.count - 1

        let time: Double
        if fractionalIndex <= 0 {
            let dt = max(slice[1].time - slice[0].time, 1)
            time = slice[0].time + fractionalIndex * dt
        } else if fractionalIndex >= Double(lastIndex) {
            let dt = max(slice[lastIndex].time - slice[lastIndex - 1].time, 1)
            time = slice[lastIndex].time + (fractionalIndex - Double(lastIndex)) * dt
        } else {
            let lower = Int(fractionalIndex.rounded(.down))
            let upper = min(lower + 1, lastIndex)
            let frac = fractionalIndex - Double(lower)
            time = slice[lower].time + frac * (slice[upper].time - slice[lower].time)
        }

        let price = layout.price(atYFraction: Double(point.y / plotHeight))
        return DrawingAnchor(time: time, price: price)
    }

    private func addAnchor(at point: CGPoint, plot: CGSize, layout: ChartLayout) {
        guard let anchor = anchor(at: point, plot: plot, layout: layout) else { return }
        if selectedTool == .horizontal || selectedTool == .vertical {
            drawings.append(ChartDrawing(tool: selectedTool, first: anchor, second: anchor))
            saveDrawings()
        } else if let firstAnchor {
            if selectedTool == .longPosition || selectedTool == .shortPosition {
                let isLong = selectedTool == .longPosition
                let entry = firstAnchor.price
                let minRisk = max(abs(entry) * 0.002, 1e-8)
                let rawDiff = abs(anchor.price - entry)
                let safeRisk = max(rawDiff, minRisk)
                let stopPrice: Double
                if isLong {
                    stopPrice = anchor.price < entry ? anchor.price : max(entry * 0.02, entry - safeRisk)
                } else {
                    stopPrice = anchor.price > entry ? anchor.price : entry + safeRisk
                }
                let actualRisk = max(abs(entry - stopPrice), minRisk)
                let defaultTarget = isLong ? entry + 2.0 * actualRisk : max(entry * 0.02, entry - 2.0 * actualRisk)
                let drawing = ChartDrawing(
                    tool: selectedTool,
                    first: firstAnchor,
                    second: DrawingAnchor(time: anchor.time, price: stopPrice),
                    targetPrice: defaultTarget
                )
                drawings.append(drawing)
                self.firstAnchor = nil
                selectedTool = .pan
                saveDrawings()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } else {
                if selectedTool == .trend {
                    let dx = plotX(for: firstAnchor.time, plotWidth: plot.width, layout: layout) - point.x
                    let dy = plot.height * CGFloat(layout.yFraction(for: firstAnchor.price)) - point.y
                    guard hypot(dx, dy) >= 3 else { return }
                }
                drawings.append(ChartDrawing(tool: selectedTool, first: firstAnchor, second: anchor))
                if selectedTool == .trend { selectedTool = .pan }
                self.firstAnchor = nil
                saveDrawings()
            }
        } else {
            firstAnchor = anchor
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func appendBrushPoint(at point: CGPoint, plot: CGSize, layout: ChartLayout) {
        guard selectedTool == .brush else { return }
        if let last = lastBrushPoint {
            let dx = point.x - last.x
            let dy = point.y - last.y
            guard dx * dx + dy * dy >= 6 else { return } // sample roughly every 2.5pt
        }
        guard let next = anchor(at: point, plot: plot, layout: layout) else { return }
        if let lastAnchor = activeBrushPoints.last,
           abs(lastAnchor.price - next.price) < 1e-12, lastAnchor.time == next.time { return }
        activeBrushPoints.append(next)
        lastBrushPoint = point
    }

    private func finishBrushStroke(at point: CGPoint, plot: CGSize, layout: ChartLayout) {
        appendBrushPoint(at: point, plot: plot, layout: layout)
        defer {
            activeBrushPoints = []
            lastBrushPoint = nil
        }
        guard activeBrushPoints.count >= 2,
              let first = activeBrushPoints.first,
              let last = activeBrushPoints.last else { return }
        drawings.append(ChartDrawing(tool: .brush, first: first, second: last, points: activeBrushPoints))
        saveDrawings()
    }

    /// Smooth quadratic curve through freehand points.
    private func smoothStrokePath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            for p in points.dropFirst() { path.addLine(to: p) }
            return path
        }
        for i in 1..<(points.count - 1) {
            let current = points[i]
            let next = points[i + 1]
            let mid = CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2)
            path.addQuadCurve(to: mid, control: current)
        }
        if let last = points.last { path.addLine(to: last) }
        return path
    }

    private func drawAnnotations(_ context: inout GraphicsContext, plot: CGSize, layout: ChartLayout) {
        guard !drawings.isEmpty || activeBrushPoints.count >= 2 || firstAnchor != nil else { return }
        let width = plot.width
        let height = plot.height
        guard width > 0, height > 0, layout.slice.count > 1 else { return }
        let plotRect = CGRect(x: 0, y: 0, width: width, height: height)
        func x(_ time: Double) -> CGFloat {
            plotX(for: time, plotWidth: width, layout: layout)
        }
        func y(_ price: Double) -> CGFloat {
            height * CGFloat(layout.yFraction(for: price))
        }
        lazy var barSeconds = intervalDurationSeconds(layout: layout)
        var clipped = context
        clipped.clip(to: Path(plotRect))
        for drawing in drawings {
            let a = drawing.first
            let b = drawing.second
            switch drawing.tool {
            case .pan, .eraser: break
            case .horizontal:
                let py = y(a.price)
                var line = Path()
                line.move(to: CGPoint(x: 0, y: py))
                line.addLine(to: CGPoint(x: width, y: py))
                clipped.stroke(line, with: .color(.cyan), lineWidth: 1.1)
                let label = clipped.resolve(
                    Text(verbatim: layout.priceText(a.price))
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                )
                let size = label.measure(in: CGSize(width: 90, height: 14))
                let tag = CGRect(x: max(2, width - size.width - 10), y: min(max(py - 8, 2), height - 16), width: size.width + 6, height: 14)
                clipped.fill(Path(roundedRect: tag, cornerRadius: 3), with: .color(Color.cyan.opacity(0.85)))
                clipped.draw(label, at: CGPoint(x: tag.midX, y: tag.midY), anchor: .center)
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
            case .fibonacci:
                let left = min(x(a.time), x(b.time))
                let right = max(x(a.time), x(b.time))
                let y618 = y(a.price + (b.price - a.price) * 0.618)
                let y786 = y(a.price + (b.price - a.price) * 0.786)
                if right > left {
                    let oteRect = CGRect(
                        x: left,
                        y: min(y618, y786),
                        width: right - left,
                        height: abs(y786 - y618)
                    )
                    clipped.fill(Path(oteRect), with: .color(.purple.opacity(0.14)))
                }
                let levels: [Double] = [0.0, 0.618, 0.705, 0.786, 1.0]
                for level in levels {
                    let price = a.price + (b.price - a.price) * level
                    let py = y(price)
                    let isMidOTE = level == 0.705
                    let isOTEEdge = level == 0.618 || level == 0.786
                    let color: Color = isMidOTE ? .orange : (isOTEEdge ? .purple : .yellow.opacity(0.92))
                    var line = Path()
                    line.move(to: CGPoint(x: left, y: py))
                    line.addLine(to: CGPoint(x: right, y: py))
                    if isMidOTE {
                        clipped.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
                    } else {
                        clipped.stroke(line, with: .color(color), lineWidth: isOTEEdge ? 1.2 : 1.05)
                    }
                    let levelText = isMidOTE
                        ? "0.705 OTE"
                        : level.formatted(.number.precision(.fractionLength(0...3)))
                    let label = clipped.resolve(
                        Text(verbatim: "\(levelText)  \(layout.priceText(price))")
                            .font(.system(size: 8.5, weight: (isMidOTE || isOTEEdge) ? .bold : .semibold, design: .monospaced))
                            .foregroundColor(color)
                    )
                    let size = label.measure(in: CGSize(width: 150, height: 14))
                    let tagX = min(max(left + 3, 2), max(2, width - size.width - 8))
                    let tagY = min(max(py - size.height - 2, 2), height - size.height - 2)
                    let tag = CGRect(x: tagX, y: tagY, width: size.width + 6, height: size.height + 1)
                    clipped.fill(Path(roundedRect: tag, cornerRadius: 3), with: .color(Color.black.opacity(0.55)))
                    clipped.draw(label, at: CGPoint(x: tag.midX, y: tag.midY), anchor: .center)
                }
            case .fibonacciExtension:
                let left = min(x(a.time), x(b.time))
                let right = max(x(a.time), x(b.time))
                let levels = [0.0, 1.0, 1.272, 1.618, 2.0, 2.618]
                for level in levels {
                    let price = a.price + (b.price - a.price) * level
                    let py = y(price)
                    var line = Path()
                    line.move(to: CGPoint(x: left, y: py))
                    line.addLine(to: CGPoint(x: right, y: py))
                    clipped.stroke(line, with: .color(.yellow.opacity(0.9)), lineWidth: 1)
                    clipped.draw(
                        Text(level.formatted(.number.precision(.fractionLength(0...3))))
                            .font(.caption2)
                            .foregroundColor(.yellow),
                        at: CGPoint(x: left + 3, y: py - 6),
                        anchor: .leading
                    )
                }
            case .longPosition, .shortPosition:
                let levels = drawing.manualPositionPrices()
                let xRange = manualPositionXRange(drawing: drawing, plotWidth: width, layout: layout)
                let left = xRange.left
                let right = xRange.right
                let boxWidth = max(0, right - left)
                let entryY = y(levels.entry)
                let tpY = y(levels.target)
                let slY = y(levels.stop)

                // Shaded TP & SL zones
                if boxWidth > 0 {
                    let tpRect = CGRect(x: left, y: min(entryY, tpY), width: boxWidth, height: abs(tpY - entryY))
                    let slRect = CGRect(x: left, y: min(entryY, slY), width: boxWidth, height: abs(slY - entryY))
                    clipped.fill(Path(tpRect), with: .color(ChartPalette.up.opacity(0.16)))
                    clipped.fill(Path(slRect), with: .color(ChartPalette.down.opacity(0.16)))

                    for (lineY, color, lineWidth) in [(tpY, ChartPalette.up, CGFloat(1.4)), (slY, ChartPalette.down, CGFloat(1.4)), (entryY, Color.blue, CGFloat(1.3))] {
                        var line = Path()
                        line.move(to: CGPoint(x: left, y: lineY))
                        line.addLine(to: CGPoint(x: right, y: lineY))
                        clipped.stroke(line, with: .color(color), lineWidth: lineWidth)
                    }
                }

                // Entry dot on left
                let dotR: CGFloat = layout.serverStyle ? 3.5 : 2.8
                let dot = Path(ellipseIn: CGRect(x: left - dotR, y: entryY - dotR, width: dotR * 2, height: dotR * 2))
                clipped.fill(dot, with: .color(.blue))
                clipped.stroke(dot, with: .color(ChartPalette.background), lineWidth: 1)

                let risk = max(abs(levels.entry - levels.stop), 1e-12)
                let reward = abs(levels.target - levels.entry)
                let rr = reward / risk
                let rrText = rr.formatted(.number.precision(.fractionLength(1...2)))
                let tpPct = abs(levels.target - levels.entry) / max(abs(levels.entry), 1e-12) * 100
                let slPct = abs(levels.entry - levels.stop) / max(abs(levels.entry), 1e-12) * 100

                // Entry header badge (LONG 1:X / SHORT 1:X)
                let entryLabel = clipped.resolve(
                    Text(verbatim: "\(levels.isLong ? "LONG" : "SHORT") 1:\(rrText)")
                        .font(.system(size: layout.serverStyle ? 9.5 : 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                )
                let entrySize = entryLabel.measure(in: CGSize(width: 140, height: 16))
                let entryTagX = max(2, min(left + 4, width - entrySize.width - 10))
                let entryTagY = min(max(entryY - entrySize.height * 0.5, 2), height - entrySize.height - 2)
                let entryTag = CGRect(x: entryTagX, y: entryTagY, width: entrySize.width + 8, height: entrySize.height + 2)
                clipped.fill(Path(roundedRect: entryTag, cornerRadius: 3), with: .color(Color.blue.opacity(0.88)))
                clipped.draw(entryLabel, at: CGPoint(x: entryTag.midX, y: entryTag.midY), anchor: .center)

                // TP / SL % labels on left
                let pctFont = Font.system(size: layout.serverStyle ? 9 : 8, weight: .bold, design: .monospaced)
                let textX = max(2, min(left + 4, width - 90))
                if tpY >= 0 && tpY <= height {
                    let tpText = String(format: "TP +%.2f%%", tpPct)
                    clipped.draw(
                        Text(verbatim: tpText).font(pctFont).foregroundColor(ChartPalette.up),
                        at: CGPoint(x: textX, y: levels.isLong ? tpY - 7 : tpY + 7),
                        anchor: .leading
                    )
                    let handleRect = forwardPositionHandleRect(right: right, y: tpY, plot: plotRect, serverStyle: layout.serverStyle)
                    let handlePath = Path(roundedRect: handleRect, cornerRadius: handleRect.height / 2)
                    clipped.fill(handlePath, with: .color(ChartPalette.up))
                    clipped.stroke(handlePath, with: .color(Color.white.opacity(0.95)), lineWidth: layout.serverStyle ? 1.8 : 1.1)
                    clipped.draw(
                        Text(verbatim: "⇅ TP")
                            .font(layout.serverStyle ? ServerChartFonts.mono(17, bold: true) : Font.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(.white),
                        at: CGPoint(x: handleRect.midX, y: handleRect.midY),
                        anchor: .center
                    )
                }
                if slY >= 0 && slY <= height {
                    let slText = String(format: "SL -%.2f%%", slPct)
                    clipped.draw(
                        Text(verbatim: slText).font(pctFont).foregroundColor(ChartPalette.down),
                        at: CGPoint(x: textX, y: levels.isLong ? slY + 7 : slY - 7),
                        anchor: .leading
                    )
                    let handleRect = forwardPositionHandleRect(right: right, y: slY, plot: plotRect, serverStyle: layout.serverStyle)
                    let handlePath = Path(roundedRect: handleRect, cornerRadius: handleRect.height / 2)
                    clipped.fill(handlePath, with: .color(ChartPalette.down))
                    clipped.stroke(handlePath, with: .color(Color.white.opacity(0.95)), lineWidth: layout.serverStyle ? 1.8 : 1.1)
                    clipped.draw(
                        Text(verbatim: "⇅ SL")
                            .font(layout.serverStyle ? ServerChartFonts.mono(17, bold: true) : Font.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(.white),
                        at: CGPoint(x: handleRect.midX, y: handleRect.midY),
                        anchor: .center
                    )
                }
            case .ruler:
                let x1 = x(a.time), x2 = x(b.time)
                let y1 = y(a.price), y2 = y(b.price)
                let isUp = b.price >= a.price
                let tint = isUp ? ChartPalette.up : ChartPalette.down
                let box = CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1))
                clipped.fill(Path(box), with: .color(tint.opacity(0.14)))
                clipped.stroke(Path(box), with: .color(tint.opacity(0.75)), lineWidth: 1)

                var diag = Path()
                diag.move(to: CGPoint(x: x1, y: y1))
                diag.addLine(to: CGPoint(x: x2, y: y2))
                clipped.stroke(diag, with: .color(tint), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))

                for pt in [CGPoint(x: x1, y: y1), CGPoint(x: x2, y: y2)] {
                    let dot = Path(ellipseIn: CGRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6))
                    clipped.fill(dot, with: .color(tint))
                    clipped.stroke(dot, with: .color(.white), lineWidth: 0.8)
                }

                let delta = b.price - a.price
                let sign = delta >= 0 ? "+" : "-"
                let absDeltaText = layout.priceText(abs(delta))
                let pct = abs(a.price) > 1e-12 ? (delta / abs(a.price)) * 100 : 0
                let elapsed = abs(b.time - a.time)
                let bars = max(0, Int((elapsed / max(barSeconds, 1)).rounded()))
                let line1 = "\(sign)\(absDeltaText) (\(String(format: "%+.2f%%", pct)))"
                let line2 = "\(bars) bars · \(formatElapsedDuration(elapsed))"
                let pillText = clipped.resolve(
                    Text(verbatim: "\(line1)\n\(line2)")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                )
                let pillSize = pillText.measure(in: CGSize(width: 190, height: 40))
                let pillW = pillSize.width + 12
                let pillH = pillSize.height + 6
                let pillX = min(max(box.midX - pillW / 2, 4), max(4, width - pillW - 4))
                let preferredY = isUp ? box.minY - pillH - 6 : box.maxY + 6
                let pillY: CGFloat
                if preferredY < 4 {
                    pillY = min(height - pillH - 4, box.maxY + 6)
                } else if preferredY + pillH > height - 4 {
                    pillY = max(4, box.minY - pillH - 6)
                } else {
                    pillY = preferredY
                }
                let pillRect = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
                clipped.fill(Path(roundedRect: pillRect, cornerRadius: 6), with: .color(tint.opacity(0.92)))
                clipped.stroke(Path(roundedRect: pillRect, cornerRadius: 6), with: .color(Color.white.opacity(0.35)), lineWidth: 0.75)
                clipped.draw(pillText, at: CGPoint(x: pillRect.midX, y: pillRect.midY), anchor: .center)
            case .brush:
                let anchors = drawing.points ?? [a, b]
                let pts = anchors.map { CGPoint(x: x($0.time), y: y($0.price)) }
                clipped.stroke(
                    smoothStrokePath(pts),
                    with: .color(.cyan),
                    style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
                )
            }
        }
        // In-progress freehand stroke.
        if activeBrushPoints.count >= 2 {
            let pts = activeBrushPoints.map { CGPoint(x: x($0.time), y: y($0.price)) }
            clipped.stroke(
                smoothStrokePath(pts),
                with: .color(.cyan.opacity(0.85)),
                style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            )
        }
        // First anchor visual preview marker while awaiting the second tap.
        if let firstAnchor {
            let pt = CGPoint(x: x(firstAnchor.time), y: y(firstAnchor.price))
            let ring = Path(ellipseIn: CGRect(x: pt.x - 6, y: pt.y - 6, width: 12, height: 12))
            let dot = Path(ellipseIn: CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7))
            clipped.fill(ring, with: .color(Color.accentColor.opacity(0.28)))
            clipped.fill(dot, with: .color(Color.accentColor))
            clipped.stroke(dot, with: .color(.white), lineWidth: 1.2)
        }
    }

    private func zoomButton(_ icon: String, title: LocalizedStringKey, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: serverStyle ? 13 : 11.5, weight: .semibold))
                .foregroundStyle(active ? Color.white : .primary)
                .frame(width: serverStyle ? 32 : 28, height: serverStyle ? 30 : 26)
                .background(active ? Color.accentColor : Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: serverStyle ? 7 : 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func makeLayout() -> ChartLayout? {
        guard chartCandles.count >= 2 else { return nil }
        let visibleSlots = Int(min(max(visibleCount, 15), 2500).rounded())
        // Continuous (fractional) scroll position, clamped to bounds.
        // `scrollBack > 0` = looking back in history (dragging content RIGHT);
        // `scrollBack < 0` = dragging past the latest candle into empty future space.
        let backC = min(max(scrollBack, -futureLimit), maximumScrollBack)
        let futureC = max(0, -backC)
        // Positive scroll-back splits into whole bars (re-slices the window) plus a
        // fractional pad so the whole plot slides 1:1 with the finger. When the fraction
        // wraps 1 → 0 the slice advances exactly one bar and the pad resets with no jump.
        let wholeBack: Int
        let fracShift: Double
        if backC >= 0 {
            let floored = floor(backC)
            wholeBack = Int(floored)
            fracShift = backC - floored       // [0, 1) – shifts content right
        } else {
            wholeBack = 0
            fracShift = 0                     // negative shift handled by -futureC below
        }
        let end = chartCandles.count - wholeBack
        let start = max(0, end - visibleSlots)
        // A pan moves candles into the right margin before they leave the screen.
        // Keep the slot count fixed so dragging one bar cannot erase the latest candle.
        let margin = trailingSlots
        let visibleEnd = min(chartCandles.count, end + margin)
        let slice = Array(chartCandles[start..<visibleEnd])
        guard slice.count >= 2 else { return nil }
        let hiddenLeft = min(Int(floor(futureC)), slice.count - 2)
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
            let allowance = (analysis == nil || analysis?.oteZone == nil) ? 1.5 : 0.6
            let minAllowed = lo - range * allowance
            let maxAllowed = hi + range * allowance
            for v in values where v >= minAllowed && v <= maxAllowed {
                lo = min(lo, v)
                hi = max(hi, v)
            }
            range = max(hi - lo, 1e-12)
        }
        if let hunt = originHunt, hunt.level.isFinite, hunt.level > 0 {
            let firstTime = slice[hiddenLeft].time
            let lastTime = slice[slice.count - 1].time
            let isHuntInRange = hunt.time >= firstTime - intervalDuration && hunt.pivotTime <= lastTime + intervalDuration
            let minAllowed = lo - range * 1.2
            let maxAllowed = hi + range * 1.2
            if isHuntInRange && hunt.level >= minAllowed && hunt.level <= maxAllowed {
                lo = min(lo, hunt.level)
                hi = max(hi, hunt.level)
                range = max(hi - lo, 1e-12)
            }
        }
        if let analysis {
            let firstTime = slice[hiddenLeft].time
            let lastTime = slice[slice.count - 1].time
            func extendPrice(_ value: Double?) {
                guard let value, value.isFinite, value > 0 else { return }
                if value < lo { lo = value }
                if value > hi { hi = value }
            }
            if let wave = analysis.wave {
                for anchor in [wave.origin, wave.extreme] where !serverStyle || (firstTime...lastTime).contains(anchor.time) {
                    extendPrice(anchor.price)
                }
            }
            if let zone = analysis.oteZone, !serverStyle || (zone.boxStartTime <= lastTime && (analysis.liveCandle?.time ?? zone.boxEndTime) >= firstTime) {
                extendPrice(zone.fib618)
                extendPrice(zone.fib705)
                extendPrice(zone.fib786)
                if let levels = zone.levels {
                    for level in levels { extendPrice(level.price) }
                }
                if zone.returnHunt == true {
                    extendPrice(zone.returnPrice)
                }
                if let oh = zone.originHunt, oh.level.isFinite, oh.level > 0,
                   !serverStyle || (oh.time >= firstTime - intervalDuration && oh.pivotTime <= lastTime + intervalDuration) {
                    extendPrice(oh.level)
                }
            }
            if let trig = analysis.triggerBreak, !serverStyle || (trig.startTime <= lastTime && trig.endTime >= firstTime) {
                extendPrice(trig.level)
            }
            if let breaks = analysis.breaks {
                for brk in breaks where !serverStyle || (brk.startTime <= lastTime && brk.endTime >= firstTime) {
                    extendPrice(brk.level)
                }
            }
            if let callouts = analysis.powerCallouts {
                for callout in [callouts.impulse, callouts.pullback].compactMap({ $0 })
                where !serverStyle || (callout.startTime <= lastTime && callout.endTime >= firstTime) {
                    extendPrice(callout.startPrice)
                    extendPrice(callout.endPrice)
                }
            }
            range = max(hi - lo, 1e-12)
        }
        if let visiblePosition {
            lo = min(lo, visiblePosition.entry)
            hi = max(hi, visiblePosition.entry)
            if visiblePosition.showsTPStopBands {
                lo = min(lo, visiblePosition.stop, visiblePosition.target)
                hi = max(hi, visiblePosition.stop, visiblePosition.target)
            }
            if let exitPrice = visiblePosition.exitPrice, exitPrice.isFinite, exitPrice > 0 {
                lo = min(lo, exitPrice)
                hi = max(hi, exitPrice)
            }
            range = max(hi - lo, 1e-12)
        }
        let viewport = analysis?.viewport
        let applyLogScale = effectiveLogScale && lo > 0 && hi > 0
        if serverStyle, !viewportAdjusted, position == nil, futureC == 0,
           !wideServerViewport || viewport?.zoom == "out",
           viewport?.fromTime == slice.first?.time, viewport?.toTime == slice.last?.time,
           let low = viewport?.paddedMinPrice, let high = viewport?.paddedMaxPrice,
           low.isFinite, high.isFinite, high > low {
            // Expand server bounds if any drawn Fib/BOS/CHoCH anchor sits outside them.
            lo = min(low, lo)
            hi = max(high, hi)
            let span = max(hi - lo, 1e-12)
            let pad = span * 0.04
            lo -= pad
            hi += pad
        } else if applyLogScale {
            let lLo = log(lo)
            let lHi = log(hi)
            let lMid = (lLo + lHi) / 2
            let padRatio = min(0.35, max(serverStyle ? 0.13 : 0.19, position != nil ? 0.20 : (viewport?.yPaddingRatio ?? 0.13)))
            let lHalf = max((lHi - lLo) / 2, 1e-6) * (1.0 + 2.0 * padRatio) * priceScale
            lo = exp(lMid - lHalf + priceOffset)
            hi = exp(lMid + lHalf + priceOffset)
        } else {
            let midpoint = (lo + hi) / 2
            let serverPadding = min(0.5, max(0.13, position != nil ? 0.20 : (viewport?.yPaddingRatio ?? 0.13)))
            let halfRange = range * (serverStyle ? 0.5 + serverPadding : 0.69) * priceScale
            lo = midpoint - halfRange + priceOffset
            hi = midpoint + halfRange + priceOffset
        }

        var labels: [ChartTimeLabel] = []
        let candlePad = Double(serverStyle ? 0 : max(0, visibleSlots - slice.count)) - futureC + fracShift
        let slotCount = (serverStyle ? end - start : visibleSlots) + margin
        // Reserve the rightmost visible candle's date before spacing older labels.
        let right = min(slice.count - 1, Int(floor(Double(slotCount) - candlePad - 0.5)))
        if right >= hiddenLeft {
            let step = max(1, (right - hiddenLeft) / (serverStyle ? 7 : 4))
            for idx in stride(from: right, through: hiddenLeft, by: -step) {
                labels.append(ChartTimeLabel(index: idx, text: timeText(slice[idx].time)))
            }
        }

        let latest = serverStyle ? slice[slice.count - 1] : chartCandles[chartCandles.count - 1]
        return ChartLayout(
            slice: slice,
            pad: candlePad,
            slots: slotCount,
            lo: lo,
            hi: hi,
            lastPrice: latest.close,
            lastIsUp: latest.isUp,
            timeLabels: labels,
            overlay: overlay,
            position: visiblePosition,
            analysis: analysis,
            approachPower: approachPower,
            originHunt: originHunt,
            returnHunt: returnHunt,
            intervalSeconds: intervalDuration,
            serverStyle: serverStyle,
            isLogScale: applyLogScale && lo > 0 && hi > 0,
            priceReference: serverHeader?.priceReference,
            compactAxis: symbol.hasSuffix("IR") || symbol.hasSuffix("IRR") || symbol.hasSuffix("TMN")
        )
    }

    private var intervalDuration: Double {
        switch interval {
        case "1m": 60
        case "5m": 300
        case "15m": 900
        case "30m": 1800
        case "1h": 3600
        case "4h": 14400
        case "1d": 86400
        case "1w": 604800
        case "1M": 2592000
        default: 300
        }
    }

    private static let timeTextCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 1024
        return cache
    }()

    private func timeText(_ t: Double) -> String {
        let bucket = Int64(t.rounded())
        let styleTag = serverStyle ? "S" : "L"
        let mode = ["1d", "1w", "1M"].contains(interval) ? "D" : ((interval == "4h" && !serverStyle) ? "4" : "I")
        let key = "\(styleTag)\(mode)|\(bucket)" as NSString
        if let cached = Self.timeTextCache.object(forKey: key) {
            return cached as String
        }
        let date = Date(timeIntervalSince1970: t)
        let formatted: String
        if serverStyle {
            formatted = ["1d", "1w", "1M"].contains(interval)
                ? Self.serverDailyFormatter.string(from: date)
                : Self.serverIntradayFormatter.string(from: date)
        } else {
            switch interval {
            case "1d", "1w", "1M":
                formatted = Self.dailyFormatter.string(from: date)
            case "4h":
                formatted = Self.fourHourFormatter.string(from: date)
            default:
                formatted = Self.intradayFormatter.string(from: date)
            }
        }
        Self.timeTextCache.setObject(formatted as NSString, forKey: key)
        return formatted
    }

    private static let serverDailyFormatter = serverChartDateFormatter("MMM dd")
    private static let serverIntradayFormatter = serverChartDateFormatter("dd HH:mm")

    private static let dailyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "dd/MM"
        return formatter
    }()

    private static let fourHourFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "dd/MM HH:mm"
        return formatter
    }()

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
    var originHunt: OriginHunt? = nil
    var returnHunt: Bool = false
    var signal: OteSignal? = nil
    var tradeLevels: TradePositionLevels? = nil
    var registeredTrade: ConfirmedTrade? = nil
    var usesServerStyle = true
    var customServerHeader: ServerTradeChartHeader? = nil
    var allowLocalStructureFallback: Bool = false
    var comparisonVisibleBars: Int? = nil
    var synchronizedVisibleBars: Binding<Double>? = nil
    var onChartInteractionChange: ((Bool) -> Void)? = nil
    var onTargetPriceDrag: ((Double) -> Void)? = nil
    var onStopPriceDrag: ((Double) -> Void)? = nil
    var onTrendlineResolved: ((AnalysisTrendlineBreak?) -> Void)? = nil

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var feed = CandleFeed()
    @State private var retryCount = 0
    @State private var needsFullHistory = false
    @State private var didAttemptFullHistory = false
    @State private var isKlineLive = false
    @State private var lastKlineAt: Date? = nil
    @State private var panelLogScaleOverride: Bool? = nil
    @AppStorage("show_local_reference_fib") private var showReferenceFib = false

    private func referenceFib(_ geometry: AnalysisGeometry?) -> ChartOverlay? {
        guard !usesServerStyle, signal == nil, overlay == nil, geometry?.oteZone == nil,
              let impulse = geometry?.powerCallouts?.impulse else { return nil }
        return ChartOverlay.reference(for: impulse)
    }

    private var position: ForwardChartPosition? {
        guard let tradeLevels, let last = feed.candles.last else { return nil }
        let duration: TimeInterval = switch interval {
        case "1m": 60
        case "15m": 900
        case "30m": 1800
        case "1h": 3600
        case "4h": 14400
        case "1d": 86400
        case "1w": 604800
        case "1M": 2592000
        default: 300
        }
        return ForwardChartPosition(
            entryTime: registeredTrade?.confirmedAt.timeIntervalSince1970 ?? last.time,
            entry: tradeLevels.entry, stop: tradeLevels.stop, target: tradeLevels.target,
            exitTime: registeredTrade?.serverCandleAt?.timeIntervalSince1970,
            exitPrice: nil, candleDuration: duration, isProjection: registeredTrade == nil,
            isTargetDraggable: registeredTrade == nil && onTargetPriceDrag != nil,
            isStopDraggable: registeredTrade == nil && onStopPriceDrag != nil
        )
    }

    @ViewBuilder
    private func waveValues(_ calls: AnalysisCallouts, approach: Double?, trendlineBreak: AnalysisTrendlineBreak?) -> some View {
        if let value = calls.impulse?.value {
            Text("موج اصلی \(value, specifier: "%.1f")")
        }
        if let approach {
            Text("تا هانت \(approach, specifier: "%.1f")").foregroundStyle(.indigo)
        }
        if let value = calls.pullback?.value {
            if analysis?.oteZone?.returnHunt == true {
                Text("پس از هانت \(value, specifier: "%.1f")")
            } else {
                Text("اصلاح \(value, specifier: "%.1f")")
            }
        }
        if let tl = trendlineBreak {
            Text("✓ خط روند \(tl.direction == "bearish" ? "↘" : "↗")")
                .font(.caption.bold())
                .foregroundStyle(Color(red: 0.008, green: 0.518, blue: 0.780))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color(red: 0.878, green: 0.949, blue: 0.996), in: Capsule())
        }
    }

    private var intervalSecondsValue: Double {
        switch interval {
        case "1m": return 60
        case "15m": return 900
        case "30m": return 1800
        case "1h": return 3600
        case "4h": return 14400
        case "1d": return 86400
        case "1w": return 604800
        case "1M": return 2592000
        default: return 300
        }
    }

    private func resolvedServerHeader(for effectiveAnalysis: AnalysisGeometry?) -> ServerTradeChartHeader? {
        if let customServerHeader { return customServerHeader }
        guard usesServerStyle, let signal else { return nil }
        return ServerTradeChartHeader(
            ticker: signal.ticker,
            timeframe: signal.tfLabel,
            priceReference: signal.priceFormatted,
            label: signal.strategyDisplayTitle,
            direction: signal.direction,
            analysis: effectiveAnalysis
        )
    }

    @ViewBuilder
    private func trendlinePill(_ tl: AnalysisTrendlineBreak) -> some View {
        Text("✓ خط روند \(tl.direction == "bearish" ? "↘" : "↗")")
            .font(.caption.bold())
            .foregroundStyle(Color(red: 0.008, green: 0.518, blue: 0.780))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color(red: 0.878, green: 0.949, blue: 0.996), in: Capsule())
    }

    @ViewBuilder
    private func panelLogToggleButton(isOn: Bool) -> some View {
        Button {
            panelLogScaleOverride = !isOn
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            HStack(spacing: 3) {
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                }
                Text("Log")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
            }
            .foregroundStyle(isOn ? .white : .primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                isOn ? Color.accentColor : Color.secondary.opacity(0.14),
                in: RoundedRectangle(cornerRadius: 7)
            )
        }
        .buttonStyle(.plain)
        .environment(\.layoutDirection, .leftToRight)
    }

    @ViewBuilder
    private func panelTopWaveHeader(
        effectiveAnalysis: AnalysisGeometry?,
        approach: Double?,
        tlBreak: AnalysisTrendlineBreak?,
        panelUseLog: Bool
    ) -> some View {
        if usesServerStyle && (signal != nil || customServerHeader != nil) {
            HStack(alignment: .center, spacing: 8) {
                if let calls = effectiveAnalysis?.powerCallouts {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { waveValues(calls, approach: approach, trendlineBreak: tlBreak) }
                        VStack(alignment: .leading, spacing: 3) { waveValues(calls, approach: approach, trendlineBreak: tlBreak) }
                    }
                    .font(.subheadline.bold().monospacedDigit())
                } else if let tlBreak {
                    trendlinePill(tlBreak)
                }
                Spacer(minLength: 4)
                panelLogToggleButton(isOn: panelUseLog)
            }
            .environment(\.layoutDirection, .rightToLeft)
        } else if signal != nil, let calls = effectiveAnalysis?.powerCallouts {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { waveValues(calls, approach: approach, trendlineBreak: tlBreak) }
                VStack(alignment: .leading, spacing: 3) { waveValues(calls, approach: approach, trendlineBreak: tlBreak) }
            }
            .font(.subheadline.bold().monospacedDigit())
            .environment(\.layoutDirection, .rightToLeft)
        }
    }

    @ViewBuilder
    private func panelChartPlot(
        effectiveAnalysis: AnalysisGeometry?,
        approach: Double?,
        panelUseLog: Bool
    ) -> some View {
        ZStack {
            ChartPalette.background
            if feed.candles.count >= 2 {
                CandleChartCanvas(
                    candles: feed.candles,
                    interval: interval,
                    symbol: symbol,
                    overlay: overlay ?? (showReferenceFib ? referenceFib(effectiveAnalysis) : nil),
                    position: position,
                    analysis: effectiveAnalysis,
                    approachPower: approach,
                    originHunt: originHunt ?? signal?.originHunt,
                    returnHunt: returnHunt || (signal?.returnHunt == true),
                    serverHeader: resolvedServerHeader(for: effectiveAnalysis),
                    initialVisibleBars: comparisonVisibleBars,
                    synchronizedVisibleBars: synchronizedVisibleBars,
                    useLogScale: panelUseLog,
                    onInteractionChange: onChartInteractionChange,
                    onTargetPriceDrag: onTargetPriceDrag,
                    onStopPriceDrag: onStopPriceDrag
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
                .environment(\.layoutDirection, .rightToLeft)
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

    @ViewBuilder
    private func panelHistoryNotice(effectiveAnalysis: AnalysisGeometry?) -> some View {
        if let first = feed.candles.first {
            let effectiveHunt = originHunt ?? signal?.originHunt
            let times = [
                effectiveAnalysis?.wave?.origin.time,
                effectiveAnalysis?.wave?.extreme.time,
                effectiveAnalysis?.triggerBreak?.startTime,
                effectiveHunt?.pivotTime,
                effectiveHunt?.time
            ].compactMap { $0 }.filter { $0 > 0 }
            if let earliest = times.min(), earliest < first.time {
                if !didAttemptFullHistory {
                    Color.clear
                        .frame(height: 0)
                        .onAppear { needsFullHistory = true }
                } else {
                    Text("بخشی از تاریخچهٔ تحلیل در کندل‌های دریافت‌شده نیست.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .environment(\.layoutDirection, .rightToLeft)
                }
            }
        }
    }

    var body: some View {
        let effectiveAnalysis: AnalysisGeometry? = analysis ?? (allowLocalStructureFallback ? feed.localAnalysis() : nil)
        let tlBreak = effectiveAnalysis?.resolvedTrendlineBreak(in: feed.candles, intervalSeconds: intervalSecondsValue)
        let panelUseLog = panelLogScaleOverride ?? !usesServerStyle
        let approach = effectiveAnalysis?.approachPower(in: feed.candles)
        VStack(alignment: .leading, spacing: 4) {
            panelTopWaveHeader(
                effectiveAnalysis: effectiveAnalysis,
                approach: approach,
                tlBreak: tlBreak,
                panelUseLog: panelUseLog
            )
            if (signal == nil || !usesServerStyle) && customServerHeader == nil {
                HStack(spacing: 6) {
                    header
                    if referenceFib(effectiveAnalysis) != nil {
                        Button("فیبوی محلی") { showReferenceFib.toggle() }
                            .font(.caption2.bold())
                            .buttonStyle(.bordered)
                            .tint(showReferenceFib ? Color.purple : Color.secondary)
                            .fixedSize()
                            .accessibilityValue(showReferenceFib ? "روشن" : "خاموش")
                    }
                    panelLogToggleButton(isOn: panelUseLog)
                }
            }
            panelChartPlot(
                effectiveAnalysis: effectiveAnalysis.map { geometry in
                    var resolved = geometry
                    resolved.trendlineBreak = tlBreak
                    return resolved
                },
                approach: approach,
                panelUseLog: panelUseLog
            )
            .onChange(of: tlBreak, initial: true) { _, newValue in
                onTrendlineResolved?(newValue)
            }
            if feed.isDisplayingCached || (feed.errorMessage != nil && !feed.candles.isEmpty) {
                Text(feed.errorMessage == nil ? "در حال به‌روزرسانی کندل‌ها…" : "به‌روزرسانی کندل‌ها ناموفق بود؛ آخرین دادهٔ دریافت‌شده نمایش داده می‌شود.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .rightToLeft)
            }
            panelHistoryNotice(effectiveAnalysis: effectiveAnalysis)
        }
        .environment(\.layoutDirection, .leftToRight)
        .onChange(of: "\(baseURL)|\(symbol)|\(interval)", initial: true) {
            needsFullHistory = false
            didAttemptFullHistory = false
            let upper = symbol.uppercased()
            let crypto = signal?.category == "crypto" || signal?.category == "crypto_btc"
                || (signal?.category == nil && (upper.hasSuffix("USDT") || upper.hasSuffix("BTC")))
            feed.hydrateFromCache(baseURL: baseURL, symbol: symbol, interval: interval, requiresFreshCrypto: crypto)
        }
        .task(id: "\(baseURL)|\(symbol)|\(interval)|\(isActive)|\(scenePhase == .active)|\(retryCount)|\(needsFullHistory)") {
            guard isActive && scenePhase == .active else { return }
            let upper = symbol.uppercased()
            let isIran = ChartSymbolCatalog.isIranStock(symbol)
            while !Task.isCancelled {
                let crypto = signal?.category == "crypto" || signal?.category == "crypto_btc"
                    || (signal?.category == nil && (upper.hasSuffix("USDT") || upper.hasSuffix("BTC")))
                await feed.load(
                    baseURL: baseURL,
                    symbol: symbol,
                    interval: interval,
                    includeHistory: needsFullHistory,
                    requiresFreshCrypto: crypto
                )
                if needsFullHistory {
                    didAttemptFullHistory = true
                }
                let sleepSeconds: Int
                let hasFreshKline = isKlineLive && lastKlineAt.map { Date().timeIntervalSince($0) < 25 } == true
                if feed.errorMessage != nil && feed.candles.isEmpty {
                    sleepSeconds = 4
                } else if isIran {
                    sleepSeconds = 60
                } else if hasFreshKline {
                    sleepSeconds = 60
                } else if MarketDataService.isBinanceStreamable(symbol) && MarketDataService.shared.connection.isWebSocketLive {
                    sleepSeconds = 15
                } else {
                    sleepSeconds = 5
                }
                do { try await Task.sleep(for: .seconds(sleepSeconds)) }
                catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .marketNetworkDidReconnect)) { _ in
            guard isActive && scenePhase == .active else { return }
            CandleFeed.cancelInFlightLoads()
            retryCount &+= 1
        }
        .task(id: "kline|\(symbol)|\(interval)|\(isActive)|\(scenePhase == .active)|\(retryCount)") {
            isKlineLive = false
            lastKlineAt = nil
            guard isActive && scenePhase == .active,
                  BinanceKlineWebSocket.canStream(symbol: symbol, interval: interval) else { return }
            let socket = BinanceKlineWebSocket()
            defer {
                socket.onStateChange = nil
                isKlineLive = false
                lastKlineAt = nil
            }
            for await kline in socket.klineStream(symbol: symbol, interval: interval) {
                if Task.isCancelled { return }
                lastKlineAt = Date()
                if !isKlineLive { isKlineLive = true }
                feed.applyLiveKline(kline)
            }
        }
        .task(id: "\(symbol)|\(isActive)|\(scenePhase == .active)") {
            guard isActive && scenePhase == .active,
                  MarketDataService.isBinanceStreamable(symbol) else { return }
            let cell = MarketDataService.shared.cell(for: symbol)
            for await quote in cell.$quote.values {
                if Task.isCancelled { return }
                if isKlineLive && lastKlineAt.map({ Date().timeIntervalSince($0) < 25 }) == true { continue }
                guard let quote,
                      Date().timeIntervalSince(quote.updatedAt) < 15 else { continue }
                feed.applyLivePrice(quote.price)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Circle()
                    .fill(feed.errorMessage == nil && !feed.candles.isEmpty ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)
                Text("\(ChartSymbolCatalog.displayTicker(for: symbol)) · \(chartIntervalLabel(interval))")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                Spacer()
                if let last = feed.candles.last {
                    let prev = feed.candles.count >= 2 ? feed.candles[feed.candles.count - 2].close : last.open
                    let pct = prev != 0 ? (last.close - prev) / prev * 100 : 0
                    Text("\(chartFormatPrice(last.close))  \(String(format: "%+.2f%%", pct))")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(pct >= 0 ? ChartPalette.up : ChartPalette.down)
                }
            }
            if let last = feed.candles.last {
                Text("O \(chartFormatPrice(last.open))  H \(chartFormatPrice(last.high))  L \(chartFormatPrice(last.low))  C \(chartFormatPrice(last.close))")
                    .font(.system(size: 9.5, design: .monospaced))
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

// MARK: - Chart Symbol Catalog

nonisolated enum ChartMarketCategory: String, CaseIterable, Identifiable, Hashable {
    case all
    case crypto
    case rial
    case forex
    case iranStocks

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "همه"
        case .rial: return "ریالی"
        case .crypto: return "کریپتو"
        case .forex: return "فارکس و طلا"
        case .iranStocks: return "بورس ایران"
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .rial: return "banknote"
        case .crypto: return "bitcoinsign.circle"
        case .forex: return "globe"
        case .iranStocks: return "building.columns"
        }
    }
}

nonisolated struct ChartSymbolEntry: Identifiable, Hashable {
    let id: String
    private let originalTicker: String
    var ticker: String {
        if id.hasSuffix("TMN") || id.hasSuffix("IRR") {
            return String(id.dropLast(3)) + "IR"
        }
        return originalTicker
    }
    init(id: String, ticker: String, name: String, faName: String, category: ChartMarketCategory) {
        self.id = id
        originalTicker = ticker
        self.name = name
        self.faName = faName
        self.category = category
    }
    let name: String
    let faName: String
    let category: ChartMarketCategory

    var isIranStock: Bool { category == .iranStocks }

    func matches(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let normalizedQuery = trimmed.replacingOccurrences(of: "/", with: "").replacingOccurrences(of: " ", with: "")
        let normalizedID = id.replacingOccurrences(of: "/", with: "").replacingOccurrences(of: " ", with: "")
        return id.localizedCaseInsensitiveContains(trimmed)
            || ticker.localizedCaseInsensitiveContains(normalizedQuery)
            || originalTicker.localizedCaseInsensitiveContains(trimmed)
            || normalizedID.localizedCaseInsensitiveContains(normalizedQuery)
            || name.localizedCaseInsensitiveContains(trimmed)
            || faName.localizedCaseInsensitiveContains(trimmed)
    }
}

nonisolated enum ChartSymbolCatalog {
    static let cryptoUSDTSymbols: [ChartSymbolEntry] = [
        ChartSymbolEntry(id: "BTCUSDT", ticker: "BTC/USDT", name: "Bitcoin", faName: "بیت‌کوین", category: .crypto),
        ChartSymbolEntry(id: "ETHUSDT", ticker: "ETH/USDT", name: "Ethereum", faName: "اتریوم", category: .crypto),
        ChartSymbolEntry(id: "BNBUSDT", ticker: "BNB/USDT", name: "BNB", faName: "بایننس کوین", category: .crypto),
        ChartSymbolEntry(id: "XRPUSDT", ticker: "XRP/USDT", name: "XRP", faName: "ریپل", category: .crypto),
        ChartSymbolEntry(id: "SOLUSDT", ticker: "SOL/USDT", name: "Solana", faName: "سولانا", category: .crypto),
        ChartSymbolEntry(id: "TRXUSDT", ticker: "TRX/USDT", name: "TRON", faName: "ترون", category: .crypto),
        ChartSymbolEntry(id: "DOGEUSDT", ticker: "DOGE/USDT", name: "Dogecoin", faName: "دوج‌کوین", category: .crypto),
        ChartSymbolEntry(id: "ADAUSDT", ticker: "ADA/USDT", name: "Cardano", faName: "کاردانو", category: .crypto),
        ChartSymbolEntry(id: "BCHUSDT", ticker: "BCH/USDT", name: "Bitcoin Cash", faName: "بیت‌کوین کش", category: .crypto),
        ChartSymbolEntry(id: "LINKUSDT", ticker: "LINK/USDT", name: "Chainlink", faName: "چین‌لینک", category: .crypto),
        ChartSymbolEntry(id: "AVAXUSDT", ticker: "AVAX/USDT", name: "Avalanche", faName: "آوالانچ", category: .crypto),
        ChartSymbolEntry(id: "XLMUSDT", ticker: "XLM/USDT", name: "Stellar", faName: "استلار", category: .crypto),
        ChartSymbolEntry(id: "SUIUSDT", ticker: "SUI/USDT", name: "Sui", faName: "سویی", category: .crypto),
        ChartSymbolEntry(id: "HBARUSDT", ticker: "HBAR/USDT", name: "Hedera", faName: "هدرا", category: .crypto),
        ChartSymbolEntry(id: "LTCUSDT", ticker: "LTC/USDT", name: "Litecoin", faName: "لایت‌کوین", category: .crypto),
        ChartSymbolEntry(id: "SHIBUSDT", ticker: "SHIB/USDT", name: "Shiba Inu", faName: "شیبا اینو", category: .crypto),
        ChartSymbolEntry(id: "DOTUSDT", ticker: "DOT/USDT", name: "Polkadot", faName: "پولکادات", category: .crypto),
        ChartSymbolEntry(id: "UNIUSDT", ticker: "UNI/USDT", name: "Uniswap", faName: "یونی‌سواپ", category: .crypto),
        ChartSymbolEntry(id: "AAVEUSDT", ticker: "AAVE/USDT", name: "Aave", faName: "آوه", category: .crypto),
        ChartSymbolEntry(id: "PEPEUSDT", ticker: "PEPE/USDT", name: "Pepe", faName: "پپه", category: .crypto),
        ChartSymbolEntry(id: "NEARUSDT", ticker: "NEAR/USDT", name: "NEAR Protocol", faName: "نیر پروتکل", category: .crypto),
        ChartSymbolEntry(id: "APTUSDT", ticker: "APT/USDT", name: "Aptos", faName: "آپتوس", category: .crypto),
        ChartSymbolEntry(id: "ICPUSDT", ticker: "ICP/USDT", name: "Internet Computer", faName: "اینترنت کامپیوتر", category: .crypto),
        ChartSymbolEntry(id: "ETCUSDT", ticker: "ETC/USDT", name: "Ethereum Classic", faName: "اتریوم کلاسیک", category: .crypto),
        ChartSymbolEntry(id: "POLUSDT", ticker: "POL/USDT", name: "Polygon", faName: "پالیگان", category: .crypto),
        ChartSymbolEntry(id: "RENDERUSDT", ticker: "RENDER/USDT", name: "Render", faName: "رندر", category: .crypto),
        ChartSymbolEntry(id: "TAOUSDT", ticker: "TAO/USDT", name: "Bittensor", faName: "بیت‌تنسور", category: .crypto),
        ChartSymbolEntry(id: "FETUSDT", ticker: "FET/USDT", name: "ASI Alliance", faName: "فچ‌ای‌آی", category: .crypto),
        ChartSymbolEntry(id: "ARBUSDT", ticker: "ARB/USDT", name: "Arbitrum", faName: "آربیتروم", category: .crypto),
        ChartSymbolEntry(id: "OPUSDT", ticker: "OP/USDT", name: "Optimism", faName: "آپتیمیزم", category: .crypto),
        ChartSymbolEntry(id: "ATOMUSDT", ticker: "ATOM/USDT", name: "Cosmos", faName: "کازماس", category: .crypto),
        ChartSymbolEntry(id: "FILUSDT", ticker: "FIL/USDT", name: "Filecoin", faName: "فایل‌کوین", category: .crypto),
        ChartSymbolEntry(id: "ALGOUSDT", ticker: "ALGO/USDT", name: "Algorand", faName: "الگورند", category: .crypto),
        ChartSymbolEntry(id: "VETUSDT", ticker: "VET/USDT", name: "VeChain", faName: "وی‌چین", category: .crypto),
        ChartSymbolEntry(id: "INJUSDT", ticker: "INJ/USDT", name: "Injective", faName: "اینجکتیو", category: .crypto),
        ChartSymbolEntry(id: "STXUSDT", ticker: "STX/USDT", name: "Stacks", faName: "استکس", category: .crypto),
        ChartSymbolEntry(id: "IMXUSDT", ticker: "IMX/USDT", name: "Immutable", faName: "ایمیوتبل", category: .crypto),
        ChartSymbolEntry(id: "WLDUSDT", ticker: "WLD/USDT", name: "Worldcoin", faName: "ورلدکوین", category: .crypto),
        ChartSymbolEntry(id: "GRTUSDT", ticker: "GRT/USDT", name: "The Graph", faName: "د گراف", category: .crypto),
        ChartSymbolEntry(id: "TIAUSDT", ticker: "TIA/USDT", name: "Celestia", faName: "سلستیا", category: .crypto),
        ChartSymbolEntry(id: "SEIUSDT", ticker: "SEI/USDT", name: "Sei", faName: "سی", category: .crypto),
        ChartSymbolEntry(id: "RUNEUSDT", ticker: "RUNE/USDT", name: "THORChain", faName: "تورچین", category: .crypto),
        ChartSymbolEntry(id: "THETAUSDT", ticker: "THETA/USDT", name: "Theta Network", faName: "تتا", category: .crypto),
        ChartSymbolEntry(id: "BONKUSDT", ticker: "BONK/USDT", name: "Bonk", faName: "بونک", category: .crypto),
        ChartSymbolEntry(id: "FLOKIUSDT", ticker: "FLOKI/USDT", name: "Floki", faName: "فلوکی", category: .crypto),
        ChartSymbolEntry(id: "WIFUSDT", ticker: "WIF/USDT", name: "dogwifhat", faName: "ویف", category: .crypto),
        ChartSymbolEntry(id: "LDOUSDT", ticker: "LDO/USDT", name: "Lido DAO", faName: "لیدو دائو", category: .crypto),
        ChartSymbolEntry(id: "PENDLEUSDT", ticker: "PENDLE/USDT", name: "Pendle", faName: "پندل", category: .crypto)
    ]

    static let indexSymbols: [ChartSymbolEntry] = [
        ChartSymbolEntry(id: "BTC.D", ticker: "BTC.D", name: "Bitcoin Dominance", faName: "دامیننس بیت‌کوین", category: .crypto),
        ChartSymbolEntry(id: "USDT.D", ticker: "USDT.D", name: "Tether Dominance", faName: "دامیننس تتر", category: .crypto),
        ChartSymbolEntry(id: "TOTAL", ticker: "TOTAL", name: "Total Crypto Cap", faName: "توتال · کل کریپتو", category: .crypto),
        ChartSymbolEntry(id: "TOTAL1", ticker: "TOTAL1", name: "Total ex-Stables", faName: "توتال ۱ · بدون استیبل", category: .crypto),
        ChartSymbolEntry(id: "TOTAL2", ticker: "TOTAL2", name: "Total ex-BTC", faName: "توتال ۲ · بدون بیت‌کوین", category: .crypto),
        ChartSymbolEntry(id: "TOTAL3", ticker: "TOTAL3", name: "Total ex-BTC & ETH", faName: "توتال ۳ · آلت‌ها", category: .crypto),
        ChartSymbolEntry(id: "OTHERS", ticker: "OTHERS", name: "Market Cap ex-Top 10", faName: "آدرز · بدون ۱۰ برتر", category: .crypto)
    ]

    static let cryptoBTCSymbols: [ChartSymbolEntry] = cryptoUSDTSymbols
        .filter { $0.id != "BTCUSDT" }
        .map { item in
            let base = String(item.id.dropLast(4))
            return ChartSymbolEntry(
                id: "\(base)BTC",
                ticker: "\(base)/BTC",
                name: "\(item.name) / BTC",
                faName: "\(item.faName) (جفت BTC)",
                category: .crypto
            )
        }

    static let forexSymbols: [ChartSymbolEntry] = [
        ChartSymbolEntry(id: "XAUUSD", ticker: "XAU/USD", name: "Gold / US Dollar", faName: "طلا / دلار", category: .forex),
        ChartSymbolEntry(id: "GOLD18IRR", ticker: "GOLD18/IRR", name: "Iran 18K Gold Gram", faName: "گرم طلای ۱۸ عیار", category: .forex),
        ChartSymbolEntry(id: "XAGUSD", ticker: "XAG/USD", name: "Silver / US Dollar", faName: "نقره / دلار", category: .forex),
        ChartSymbolEntry(id: "DXY", ticker: "DXY", name: "US Dollar Index", faName: "شاخص دلار آمریکا", category: .forex),
        ChartSymbolEntry(id: "EURUSD", ticker: "EUR/USD", name: "Euro / US Dollar", faName: "یورو / دلار", category: .forex),
        ChartSymbolEntry(id: "GBPUSD", ticker: "GBP/USD", name: "Pound / US Dollar", faName: "پوند / دلار", category: .forex),
        ChartSymbolEntry(id: "USDJPY", ticker: "USD/JPY", name: "US Dollar / Yen", faName: "دلار / ین ژاپن", category: .forex),
        ChartSymbolEntry(id: "USDCHF", ticker: "USD/CHF", name: "US Dollar / Franc", faName: "دلار / فرانک سوئیس", category: .forex),
        ChartSymbolEntry(id: "USDCAD", ticker: "USD/CAD", name: "US Dollar / CAD", faName: "دلار / دلار کانادا", category: .forex),
        ChartSymbolEntry(id: "AUDUSD", ticker: "AUD/USD", name: "AUD / US Dollar", faName: "دلار استرالیا / دلار", category: .forex),
        ChartSymbolEntry(id: "NZDUSD", ticker: "NZD/USD", name: "NZD / US Dollar", faName: "دلار نیوزیلند / دلار", category: .forex),
        ChartSymbolEntry(id: "EURGBP", ticker: "EUR/GBP", name: "Euro / Pound", faName: "یورو / پوند", category: .forex),
        ChartSymbolEntry(id: "EURJPY", ticker: "EUR/JPY", name: "Euro / Yen", faName: "یورو / ین ژاپن", category: .forex),
        ChartSymbolEntry(id: "GBPJPY", ticker: "GBP/JPY", name: "Pound / Yen", faName: "پوند / ین ژاپن", category: .forex),
        ChartSymbolEntry(id: "EURCHF", ticker: "EUR/CHF", name: "Euro / Franc", faName: "یورو / فرانک سوئیس", category: .forex),
        ChartSymbolEntry(id: "AUDJPY", ticker: "AUD/JPY", name: "AUD / Yen", faName: "دلار استرالیا / ین", category: .forex),
        ChartSymbolEntry(id: "CADJPY", ticker: "CAD/JPY", name: "CAD / Yen", faName: "دلار کانادا / ین", category: .forex),
        ChartSymbolEntry(id: "EURAUD", ticker: "EUR/AUD", name: "Euro / AUD", faName: "یورو / دلار استرالیا", category: .forex)
    ]

    static let usStockSymbols: [ChartSymbolEntry] = [
        ChartSymbolEntry(id: "NVDA", ticker: "NVDA", name: "NVIDIA", faName: "سهام انویدیا", category: .forex),
        ChartSymbolEntry(id: "AAPL", ticker: "AAPL", name: "Apple", faName: "سهام اپل", category: .forex),
        ChartSymbolEntry(id: "TSLA", ticker: "TSLA", name: "Tesla", faName: "سهام تسلا", category: .forex),
        ChartSymbolEntry(id: "MSFT", ticker: "MSFT", name: "Microsoft", faName: "سهام مایکروسافت", category: .forex),
        ChartSymbolEntry(id: "AMZN", ticker: "AMZN", name: "Amazon", faName: "سهام آمازون", category: .forex),
        ChartSymbolEntry(id: "GOOGL", ticker: "GOOGL", name: "Alphabet", faName: "سهام گوگل", category: .forex),
        ChartSymbolEntry(id: "META", ticker: "META", name: "Meta Platforms", faName: "سهام متا", category: .forex),
        ChartSymbolEntry(id: "AMD", ticker: "AMD", name: "AMD", faName: "سهام ای‌ام‌دی", category: .forex),
        ChartSymbolEntry(id: "SPX", ticker: "S&P 500", name: "S&P 500 Index", faName: "شاخص S&P 500", category: .forex),
        ChartSymbolEntry(id: "NDX", ticker: "NASDAQ 100", name: "Nasdaq 100 Index", faName: "شاخص نزدک ۱۰۰", category: .forex)
    ]

    static let iranStockSymbols: [ChartSymbolEntry] = [
        // Existing top 10
        ChartSymbolEntry(id: "فولاد", ticker: "فولاد", name: "Mobarakeh Steel", faName: "فولاد مبارکه اصفهان", category: .iranStocks),
        ChartSymbolEntry(id: "فملی", ticker: "فملی", name: "National Copper", faName: "ملی صنایع مس ایران", category: .iranStocks),
        ChartSymbolEntry(id: "شستا", ticker: "شستا", name: "Shasta", faName: "سرمایه‌گذاری تأمین اجتماعی", category: .iranStocks),
        ChartSymbolEntry(id: "فارس", ticker: "فارس", name: "Persian Gulf Petro", faName: "هلدینگ خلیج فارس", category: .iranStocks),
        ChartSymbolEntry(id: "شبندر", ticker: "شبندر", name: "Bandar Abbas Oil", faName: "پالایش نفت بندرعباس", category: .iranStocks),
        ChartSymbolEntry(id: "شپنا", ticker: "شپنا", name: "Isfahan Oil", faName: "پالایش نفت اصفهان", category: .iranStocks),
        ChartSymbolEntry(id: "وبملت", ticker: "وبملت", name: "Bank Mellat", faName: "بانک ملت", category: .iranStocks),
        ChartSymbolEntry(id: "وتجارت", ticker: "وتجارت", name: "Bank Tejarat", faName: "بانک تجارت", category: .iranStocks),
        ChartSymbolEntry(id: "خودرو", ticker: "خودرو", name: "Iran Khodro", faName: "ایران خودرو", category: .iranStocks),
        ChartSymbolEntry(id: "خساپا", ticker: "خساپا", name: "SAIPA", faName: "سایپا", category: .iranStocks),
        // Metals & Mining
        ChartSymbolEntry(id: "کگل", ticker: "کگل", name: "Golgohar Mining", faName: "معدنی و صنعتی گل‌گهر", category: .iranStocks),
        ChartSymbolEntry(id: "کچاد", ticker: "کچاد", name: "Chadormalu Mining", faName: "معدنی و صنعتی چادرملو", category: .iranStocks),
        ChartSymbolEntry(id: "فخوز", ticker: "فخوز", name: "Khuzestan Steel", faName: "فولاد خوزستان", category: .iranStocks),
        ChartSymbolEntry(id: "ذوب", ticker: "ذوب", name: "Esfahan Steel", faName: "ذوب‌آهن اصفهان", category: .iranStocks),
        ChartSymbolEntry(id: "کاوه", ticker: "کاوه", name: "Kaveh South Steel", faName: "فولاد کاوه جنوب کیش", category: .iranStocks),
        ChartSymbolEntry(id: "فخاس", ticker: "فخاس", name: "Khorasan Steel", faName: "فولاد خراسان", category: .iranStocks),
        ChartSymbolEntry(id: "کگهر", ticker: "کگهر", name: "Gohar Zamin Iron Ore", faName: "سنگ‌آهن گهرزمین", category: .iranStocks),
        ChartSymbolEntry(id: "ارفع", ticker: "ارفع", name: "Arfa Iron & Steel", faName: "آهن و فولاد ارفع", category: .iranStocks),
        // Oil Refining & Lubricants
        ChartSymbolEntry(id: "شتران", ticker: "شتران", name: "Tehran Oil Refining", faName: "پالایش نفت تهران", category: .iranStocks),
        ChartSymbolEntry(id: "شبریز", ticker: "شبریز", name: "Tabriz Oil Refining", faName: "پالایش نفت تبریز", category: .iranStocks),
        ChartSymbolEntry(id: "شراز", ticker: "شراز", name: "Shiraz Oil Refining", faName: "پالایش نفت شیراز", category: .iranStocks),
        ChartSymbolEntry(id: "شبهرن", ticker: "شبهرن", name: "Behran Oil", faName: "نفت بهران", category: .iranStocks),
        // Petrochemicals
        ChartSymbolEntry(id: "نوری", ticker: "نوری", name: "Nouri Petrochemical", faName: "پتروشیمی نوری", category: .iranStocks),
        ChartSymbolEntry(id: "شپدیس", ticker: "شپدیس", name: "Pardis Petrochemical", faName: "پتروشیمی پردیس", category: .iranStocks),
        ChartSymbolEntry(id: "زاگرس", ticker: "زاگرس", name: "Zagros Petrochemical", faName: "پتروشیمی زاگرس", category: .iranStocks),
        ChartSymbolEntry(id: "پارس", ticker: "پارس", name: "Pars Petrochemical", faName: "پتروشیمی پارس", category: .iranStocks),
        ChartSymbolEntry(id: "آریا", ticker: "آریا", name: "Arya Sasol Polymer", faName: "پلیمر آریا ساسول", category: .iranStocks),
        ChartSymbolEntry(id: "بوعلی", ticker: "بوعلی", name: "Bu-Ali Sina Petrochemical", faName: "پتروشیمی بوعلی سینا", category: .iranStocks),
        ChartSymbolEntry(id: "جم", ticker: "جم", name: "Jam Petrochemical", faName: "پتروشیمی جم", category: .iranStocks),
        ChartSymbolEntry(id: "شگویا", ticker: "شگویا", name: "Shahid Tondgooyan Petro", faName: "پتروشیمی شهید تندگویان", category: .iranStocks),
        ChartSymbolEntry(id: "مارون", ticker: "مارون", name: "Marun Petrochemical", faName: "پتروشیمی مارون", category: .iranStocks),
        ChartSymbolEntry(id: "کرماشا", ticker: "کرماشا", name: "Kermanshah Petrochemical", faName: "پتروشیمی کرمانشاه", category: .iranStocks),
        // Banks & Major Holdings
        ChartSymbolEntry(id: "وبصادر", ticker: "وبصادر", name: "Bank Saderat Iran", faName: "بانک صادرات ایران", category: .iranStocks),
        ChartSymbolEntry(id: "وپاسار", ticker: "وپاسار", name: "Bank Pasargad", faName: "بانک پاسارگاد", category: .iranStocks),
        ChartSymbolEntry(id: "وکار", ticker: "وکار", name: "Karafarin Bank", faName: "بانک کارآفرین", category: .iranStocks),
        ChartSymbolEntry(id: "وسینا", ticker: "وسینا", name: "Sina Bank", faName: "بانک سینا", category: .iranStocks),
        ChartSymbolEntry(id: "وغدیر", ticker: "وغدیر", name: "Ghadir Investment", faName: "سرمایه‌گذاری غدیر", category: .iranStocks),
        ChartSymbolEntry(id: "تاپیکو", ticker: "تاپیکو", name: "Tapico Holding", faName: "سرمایه‌گذاری نفت و گاز تأمین", category: .iranStocks),
        ChartSymbolEntry(id: "ومعادن", ticker: "ومعادن", name: "Metals & Mining Inv", faName: "سرمایه‌گذاری توسعه معادن و فلزات", category: .iranStocks),
        ChartSymbolEntry(id: "ومپنا", ticker: "ومپنا", name: "MAPNA Investment", faName: "سرمایه‌گذاری مپنا", category: .iranStocks),
        // Auto, Telecom, Industrial, Cement, Pharma
        ChartSymbolEntry(id: "خگستر", ticker: "خگستر", name: "IKCO Investment", faName: "گسترش سرمایه‌گذاری ایران خودرو", category: .iranStocks),
        ChartSymbolEntry(id: "رمپنا", ticker: "رمپنا", name: "MAPNA Group", faName: "گروه مپنا", category: .iranStocks),
        ChartSymbolEntry(id: "اخابر", ticker: "اخابر", name: "TCI Telecom", faName: "مخابرات ایران", category: .iranStocks),
        ChartSymbolEntry(id: "همراه", ticker: "همراه", name: "MCI Mobile", faName: "ارتباطات سیار ایران", category: .iranStocks),
        ChartSymbolEntry(id: "تایرا", ticker: "تایرا", name: "Iran Tractor Mfg", faName: "تراکتورسازی ایران", category: .iranStocks),
        ChartSymbolEntry(id: "سفارس", ticker: "سفارس", name: "Fars & Khuzestan Cement", faName: "سیمان فارس و خوزستان", category: .iranStocks),
        ChartSymbolEntry(id: "برکت", ticker: "برکت", name: "Barkat Pharmaceutical", faName: "گروه دارویی برکت", category: .iranStocks),
        // Liquid Gold & Leveraged ETFs
        ChartSymbolEntry(id: "عیار", ticker: "عیار", name: "Ayar Gold ETF", faName: "صندوق طلای عیار مفید", category: .iranStocks),
        ChartSymbolEntry(id: "طلا", ticker: "طلا", name: "Lotus Gold ETF", faName: "صندوق طلای لوتوس", category: .iranStocks),
        ChartSymbolEntry(id: "اهرم", ticker: "اهرم", name: "Ahrom Leveraged ETF", faName: "صندوق اهرمی کاریزما", category: .iranStocks),
        ChartSymbolEntry(id: "شتاب", ticker: "شتاب", name: "Shetab Leveraged ETF", faName: "صندوق اهرمی شتاب آگاه", category: .iranStocks)
    ]

    static let rialSymbols: [ChartSymbolEntry] = [
        ChartSymbolEntry(id: "USDTTMN", ticker: "USDT/TMN", name: "Tether / Iranian Toman", faName: "تتر / تومان", category: .rial),
        ChartSymbolEntry(id: "USDTMN", ticker: "USD/TMN", name: "US Dollar / Iranian Toman", faName: "دلار آزاد / تومان", category: .rial),
        ChartSymbolEntry(id: "BTCIRR", ticker: "BTC/IRR", name: "Bitcoin / Rial", faName: "بیت‌کوین (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "ETHIRR", ticker: "ETH/IRR", name: "Ethereum / Rial", faName: "اتریوم (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "SOLIRR", ticker: "SOL/IRR", name: "Solana / Rial", faName: "سولانا (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "XRPIRR", ticker: "XRP/IRR", name: "XRP / Rial", faName: "ریپل (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "BNBIRR", ticker: "BNB/IRR", name: "BNB / Rial", faName: "بایننس کوین (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "TRXIRR", ticker: "TRX/IRR", name: "TRON / Rial", faName: "ترون (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "DOGEIRR", ticker: "DOGE/IRR", name: "Dogecoin / Rial", faName: "دوج‌کوین (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "ADAIRR", ticker: "ADA/IRR", name: "Cardano / Rial", faName: "کاردانو (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "TONIRR", ticker: "TON/IRR", name: "Toncoin / Rial", faName: "تون‌کوین (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "SHIBIRR", ticker: "SHIB/IRR", name: "Shiba Inu / Rial", faName: "شیبا اینو (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "LTCIRR", ticker: "LTC/IRR", name: "Litecoin / Rial", faName: "لایت‌کوین (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "BCHIRR", ticker: "BCH/IRR", name: "Bitcoin Cash / Rial", faName: "بیت‌کوین کش (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "LINKIRR", ticker: "LINK/IRR", name: "Chainlink / Rial", faName: "چین‌لینک (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "AVAXIRR", ticker: "AVAX/IRR", name: "Avalanche / Rial", faName: "آوالانچ (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "DOTIRR", ticker: "DOT/IRR", name: "Polkadot / Rial", faName: "پولکادات (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "XLMIRR", ticker: "XLM/IRR", name: "Stellar / Rial", faName: "استلار (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "SUIIRR", ticker: "SUI/IRR", name: "Sui / Rial", faName: "سویی (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "NEARIRR", ticker: "NEAR/IRR", name: "NEAR Protocol / Rial", faName: "نیر پروتکل (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "UNIIRR", ticker: "UNI/IRR", name: "Uniswap / Rial", faName: "یونی‌سواپ (ریال محاسباتی)", category: .rial),
        ChartSymbolEntry(id: "AAVEIRR", ticker: "AAVE/IRR", name: "Aave / Rial", faName: "آوه (ریال محاسباتی)", category: .rial),
    ]

    static let cryptoAllSymbols: [ChartSymbolEntry] = cryptoUSDTSymbols + indexSymbols + cryptoBTCSymbols
    static let forexAllSymbols: [ChartSymbolEntry] = forexSymbols + usStockSymbols

    static let allSymbols: [ChartSymbolEntry] =
        cryptoAllSymbols + forexAllSymbols + iranStockSymbols + rialSymbols

    private static let byID: [String: ChartSymbolEntry] = Dictionary(
        uniqueKeysWithValues: allSymbols.map { ($0.id.uppercased(), $0) }
    )

    static func entries(for category: ChartMarketCategory) -> [ChartSymbolEntry] {
        switch category {
        case .all: return allSymbols
        case .rial: return rialSymbols
        case .crypto: return cryptoAllSymbols
        case .forex: return forexAllSymbols
        case .iranStocks: return iranStockSymbols
        }
    }

    static func entry(for symbol: String) -> ChartSymbolEntry? {
        let key = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "")
            .uppercased()
        if let entry = byID[key] { return entry }
        guard key.hasSuffix("IR") else { return nil }
        return byID[key + "R"] ?? byID[String(key.dropLast(2)) + "TMN"]
    }

    static func displayTicker(for symbol: String) -> String {
        if let known = entry(for: symbol) { return known.ticker }
        let upper = symbol.uppercased()
        if upper.hasSuffix("USDT"), upper.count > 4 {
            return "\(upper.dropLast(4))/USDT"
        }
        if upper.hasSuffix("BTC"), upper.count > 3 {
            return "\(upper.dropLast(3))/BTC"
        }
        return symbol
    }

    static func category(for symbol: String) -> ChartMarketCategory {
        if let known = entry(for: symbol) { return known.category }
        if isIranStock(symbol) { return .iranStocks }
        let upper = symbol.uppercased()
        if upper.hasSuffix("IRR") || upper.hasSuffix("TMN") { return .rial }
        if upper.hasSuffix("BTC") || upper.hasSuffix("USDT") || upper.hasSuffix("USDC")
            || upper.contains("TOTAL") || upper.hasSuffix(".D") || upper == "OTHERS" {
            return .crypto
        }
        if upper.contains("USD") || upper.contains("EUR") || upper.contains("GBP")
            || upper.contains("JPY") || upper.contains("CHF") || upper.contains("CAD")
            || upper.contains("AUD") || upper.contains("NZD") || upper.contains("XAU")
            || upper.contains("XAG") || upper == "DXY" || upper == "SPX" || upper == "NDX" {
            return .forex
        }
        return .crypto
    }

    static func isIranStock(_ symbol: String) -> Bool {
        if entry(for: symbol)?.category == .iranStocks { return true }
        let upper = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if upper.hasPrefix("TSE:") || upper.hasPrefix("IR:") || upper.hasPrefix("TSE_") { return true }
        return symbol.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
    }

    static func pairedSymbol(for symbol: String) -> String? {
        let upper = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "")
            .uppercased()
        if upper == "BTCUSDT" { return "USDT.D" }
        if upper == "USDT.D" { return "BTCUSDT" }
        if upper.hasSuffix("USDT"), upper.count > 4 {
            let base = String(upper.dropLast(4))
            guard base != "BTC" else { return nil }
            return "\(base)BTC"
        }
        if upper.hasSuffix("BTC"), upper.count > 3 {
            let base = String(upper.dropLast(3))
            guard !base.isEmpty else { return nil }
            return "\(base)USDT"
        }
        return nil
    }
}

private struct NativeChartsView: View {
    @ObservedObject var vm: SignalsViewModel
    @ObservedObject var tradeStore: TradeStore
    var isActive = true

    @Environment(\.scenePhase) private var scenePhase
    // Session-scoped chart selection so launching the app always opens Crypto -> BTCUSDT (1D)
    // unless the user picks another symbol/category or jumps from a signal.
    @State private var showManualDemo = false
    @State private var showNobitex = false
    @State private var showVenueCenter = false
    @State private var symbol: String = "BTCUSDT"
    @State private var interval: String = "1d"
    @State private var lastNonIranInterval: String = "1d"
    @State private var selectedCategory: ChartMarketCategory = .crypto
    @State private var hasManualSymbolSelection = false
    @AppStorage("chart_show_analysis_layers") private var showAnalysisLayers = true
    @AppStorage("chart_show_alignment_layers") private var showAlignmentLayers = true
    @State private var selectedSignalID: String?
    @AppStorage("chart_show_quick_strip") private var showQuickStrip = true
    @State private var showSymbolPicker = false

    @AppStorage("trade_rr_ratio") private var rrRatio = 1.0
    @AppStorage("trade_wave_buffer_pct") private var waveBuffer = 2.0
    @AppStorage("trade_price_buffer_pct") private var priceBuffer = 0.05
    @State private var customRRRatioBySignalID: [String: Double] = [:]
    @State private var customStopPriceBySignalID: [String: Double] = [:]
    @State private var cachedPositionSignals: [OteSignal] = []

    @State private var activeAnalysis: AnalysisGeometry?
    @State private var analysisWitness: AnalysisWitness?
    @State private var isAnalysisLoaded = false
    @State private var isAnalysisFailed = false
    @State private var analysisError: String?
    @State private var isExpiredOnServer = false
    @State private var allowLocalStructureFallback = false
    @State private var analysisReconnectCount = 0

    @State private var confirmError: String?
    @State private var isPreparingTrade = false
    @State private var isCancellingConfirmation = false
    @State private var showCancelConfirmation = false
    @State private var detailSignalSheetItem: OteSignal?
    @State private var showFullSignalDetails = false
    @State private var isChartInteracting = false
    @State private var cachedQuickStripEntries: [ChartSymbolEntry] = []
    @State private var currentStripIndex: Int?

    private let intervals: [(id: String, label: String)] = [
        ("5m", "5m"), ("15m", "15m"), ("30m", "30m"), ("4h", "4H"), ("1d", "1D"), ("1w", "1W"), ("1M", "1M")
    ]

    private var currentEntry: ChartSymbolEntry? {
        ChartSymbolCatalog.entry(for: symbol)
    }

    private var isIranStock: Bool {
        ChartSymbolCatalog.isIranStock(symbol)
    }

    private var effectiveInterval: String {
        isIranStock ? "1d" : interval
    }

    private var pairedSymbol: String? {
        ChartSymbolCatalog.pairedSymbol(for: symbol)
    }

    /// Keep persisted symbol/timeframe/category consistent after relaunch.
    private func sanitizePersistedChartState() {
        let validIntervals = Set(intervals.map(\.id))
        if !validIntervals.contains(lastNonIranInterval) {
            lastNonIranInterval = "1d"
        }
        if ChartSymbolCatalog.isIranStock(symbol) {
            interval = "1d"
        } else if !validIntervals.contains(interval) {
            interval = validIntervals.contains(lastNonIranInterval) ? lastNonIranInterval : "1d"
        }
        if selectedCategory != .all {
            let resolvedCategory = ChartSymbolCatalog.category(for: symbol)
            if resolvedCategory != selectedCategory {
                selectedCategory = resolvedCategory
            }
        }
    }

    private func effectiveRRRatio(for signal: OteSignal) -> Double {
        customRRRatioBySignalID[signal.id] ?? rrRatio
    }

    private func liveSignals(for sym: String) -> [OteSignal] {
        vm.liveSignals(forSymbol: sym)
    }

    private var currentSymbolSignals: [OteSignal] {
        liveSignals(for: symbol)
    }

    private var activeSignal: OteSignal? {
        let matches = currentSymbolSignals.filter { $0.timeframe == effectiveInterval }
        return matches.first { $0.id == selectedSignalID } ?? matches.first
    }

    private func selectSymbol(_ nextSymbol: String, forcedInterval: String? = nil, signalID: String? = nil) {
        let wasIran = isIranStock
        let nextIsIran = ChartSymbolCatalog.isIranStock(nextSymbol)
        if !wasIran && nextIsIran && interval != "1d" {
            lastNonIranInterval = interval
        }

        if symbol != nextSymbol || (forcedInterval ?? interval) != interval {
            activeAnalysis = nil
            analysisWitness = nil
            isAnalysisLoaded = false
            allowLocalStructureFallback = false
        }
        selectedSignalID = signalID
        confirmError = nil
        symbol = nextSymbol

        if nextIsIran {
            interval = "1d"
        } else if let forcedInterval {
            interval = forcedInterval
            lastNonIranInterval = forcedInterval
        } else if wasIran {
            interval = lastNonIranInterval
        }
    }

    private var positionSignals: [OteSignal] {
        cachedPositionSignals
    }

    private func recomputePositionSignals() {
        let tradeSignalIDs = Set(tradeStore.trades.map(\.signalId))
        cachedPositionSignals = vm.signals.filter { signal in
            vm.effectiveDecision(for: signal) != "reject" &&
                (tradeSignalIDs.contains(signal.id) ||
                 (try? TradePlan.make(signal: signal, entry: signal.price, ratio: rrRatio,
                                      waveBuffer: waveBuffer, priceBuffer: priceBuffer)) != nil)
        }
    }

    private func signalCategory(for signal: OteSignal) -> ChartMarketCategory {
        if signal.isIranStock { return .iranStocks }
        if ChartSymbolCatalog.category(for: signal.symbol) == .rial { return .rial }
        if let cat = signal.category?.lowercased(),
           ["forex", "indices", "index", "commodities", "stocks"].contains(cat) {
            return .forex
        }
        return ChartSymbolCatalog.category(for: signal.symbol)
    }

    private static let usStockIDSet: Set<String> = Set(ChartSymbolCatalog.usStockSymbols.map { $0.id.uppercased() })

    private func preferredActiveSignal(in category: ChartMarketCategory) -> OteSignal? {
        let candidates = vm.signals.filter { signal in
            vm.effectiveDecision(for: signal) != "reject" &&
            signal.hasSlowPullbackPower &&
            (category == .all || signalCategory(for: signal) == category)
        }
        return candidates.enumerated().min { left, right in
            if category == .forex {
                let lIsUSStock = Self.usStockIDSet.contains(left.element.symbol.uppercased())
                let rIsUSStock = Self.usStockIDSet.contains(right.element.symbol.uppercased())
                if lIsUSStock != rIsUSStock { return !lIsUSStock }
            }
            let lGold = vm.isGoldenPairSignal(left.element)
            let rGold = vm.isGoldenPairSignal(right.element)
            if lGold != rGold { return lGold }
            let lStrong = left.element.hasStrongAlignedPair
            let rStrong = right.element.hasStrongAlignedPair
            if lStrong != rStrong { return lStrong }
            let lTime = left.element.arrivedTimestampMs.flatMap { $0.isFinite ? $0 : nil } ?? -.infinity
            let rTime = right.element.arrivedTimestampMs.flatMap { $0.isFinite ? $0 : nil } ?? -.infinity
            if lTime != rTime { return lTime > rTime }
            let lScore = left.element.score ?? 0
            let rScore = right.element.score ?? 0
            if lScore != rScore { return lScore > rScore }
            return left.offset < right.offset
        }?.element
    }

    private func syncSmartDefaultSymbol(in category: ChartMarketCategory, force: Bool = false) {
        guard force || !hasManualSymbolSelection else { return }
        if !force && category == .crypto {
            let btcSignal = liveSignals(for: "BTCUSDT").first(where: { $0.timeframe == "1d" })
                ?? liveSignals(for: "BTCUSDT").first
            let targetTF = btcSignal?.timeframe ?? "1d"
            if symbol.uppercased() != "BTCUSDT" || effectiveInterval != targetTF || selectedSignalID != btcSignal?.id {
                selectSymbol("BTCUSDT", forcedInterval: targetTF, signalID: btcSignal?.id)
            }
            return
        }
        if let top = preferredActiveSignal(in: category) {
            let targetTF = top.isIranStock ? "1d" : top.timeframe
            if force || symbol.uppercased() != top.symbol.uppercased() || effectiveInterval != targetTF || selectedSignalID != top.id {
                selectSymbol(top.symbol, forcedInterval: targetTF, signalID: top.id)
            }
        } else if force || (category != .all && ChartSymbolCatalog.category(for: symbol) != category) {
            if let fallback = ChartSymbolCatalog.entries(for: category).first {
                let matchingSignal = liveSignals(for: fallback.id).first
                let targetTF = matchingSignal.map { $0.isIranStock ? "1d" : $0.timeframe }
                selectSymbol(fallback.id, forcedInterval: targetTF, signalID: matchingSignal?.id)
            }
        }
    }

    private func recomputeQuickStripEntries() {
        var entries = ChartSymbolCatalog.entries(for: selectedCategory)
        var seen = Set(entries.map { $0.id.uppercased() })

        // Include any active live signal symbols in this category even if not in the static catalog.
        var dynamicSignalEntries: [ChartSymbolEntry] = []
        for sig in vm.signals where vm.effectiveDecision(for: sig) != "reject" && sig.hasSlowPullbackPower {
            let sigCat = signalCategory(for: sig)
            guard selectedCategory == .all || sigCat == selectedCategory else { continue }
            let key = sig.symbol.uppercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            dynamicSignalEntries.append(ChartSymbolEntry(
                id: sig.symbol,
                ticker: sig.ticker,
                name: sig.symbol,
                faName: sig.faName ?? (sig.isIranStock ? "بورس ایران" : sig.ticker),
                category: sigCat
            ))
        }
        entries = dynamicSignalEntries + entries

        // Include custom symbol if user is currently viewing one inside this category.
        let currentCat = ChartSymbolCatalog.category(for: symbol)
        if (selectedCategory == .all || currentCat == selectedCategory),
           !seen.contains(symbol.uppercased()) {
            let custom = ChartSymbolEntry(
                id: symbol,
                ticker: ChartSymbolCatalog.displayTicker(for: symbol),
                name: symbol,
                faName: isIranStock ? "بورس ایران" : "نماد انتخابی",
                category: currentCat
            )
            entries.insert(custom, at: 0)
            seen.insert(symbol.uppercased())
        }

        // Prioritize symbols in this category that currently have active live signals, sorted by signal priority.
        var ranked: [(entry: ChartSymbolEntry, stock: Bool, gold: Bool, strong: Bool, time: Double)] = []
        var withoutSignals: [ChartSymbolEntry] = []
        for entry in entries {
            if let top = liveSignals(for: entry.id).first {
                ranked.append((entry, selectedCategory == .forex && Self.usStockIDSet.contains(entry.id.uppercased()),
                               vm.isGoldenPairSignal(top), top.hasStrongAlignedPair, top.arrivedTimestampMs ?? -.infinity))
            } else {
                withoutSignals.append(entry)
            }
        }
        ranked.sort { left, right in
            if left.stock != right.stock { return !left.stock }
            if left.gold != right.gold { return left.gold }
            if left.strong != right.strong { return left.strong }
            return left.time > right.time
        }
        let next = ranked.map(\.entry) + withoutSignals
        let key = symbol.uppercased()
        currentStripIndex = next.firstIndex { $0.id.uppercased() == key }
        if cachedQuickStripEntries != next {
            cachedQuickStripEntries = next
        }
    }

    private func selectChartEntry(_ entry: ChartSymbolEntry) {
        let live = liveSignals(for: entry.id).first
        hasManualSymbolSelection = true
        selectSymbol(entry.id, forcedInterval: live?.timeframe, signalID: live?.id)
    }

    private var chartNavigation: some View {
        HStack(spacing: 8) {
            ForEach([1, -1], id: \.self) { offset in
                let index = currentStripIndex.map { $0 + offset } ?? -1
                Button {
                    guard cachedQuickStripEntries.indices.contains(index) else { return }
                    selectChartEntry(cachedQuickStripEntries[index])
                } label: {
                    Label(offset > 0 ? "بعدی" : "قبلی", systemImage: offset > 0 ? "chevron.left" : "chevron.right")
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .disabled(!cachedQuickStripEntries.indices.contains(index))
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .buttonStyle(.bordered)
        .font(.caption.weight(.semibold))
        .disabled(isPreparingTrade || isCancellingConfirmation || vm.isSubmitting)
    }

    var body: some View {
        let signal = activeSignal
        let trade = tradeStore.trades.first { $0.signalId == signal?.id }
        let previewPlan = signal.map { sig in
            Result {
                try TradePlan.make(signal: sig, entry: sig.price, ratio: effectiveRRRatio(for: sig),
                                   waveBuffer: waveBuffer, priceBuffer: priceBuffer,
                                   manualStop: customStopPriceBySignalID[sig.id])
            }
        }
        let levels = trade.map { TradePositionLevels(trade: $0) }
            ?? (try? previewPlan?.get()).map { TradePositionLevels(plan: $0) }

        Group {
            if let signal {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        controlsHeader
                        activeSignalSummaryBanner(signal: signal)
                        if showAlignmentLayers, let levels {
                            TradePositionLevelsView(levels: levels, reference: signal.priceFormatted, compact: true)
                        }
                        LiveChartPanel(
                            baseURL: vm.cleanedBaseURL,
                            symbol: symbol,
                            interval: effectiveInterval,
                            overlay: showAnalysisLayers ? signal.chartOverlay : nil,
                            fixedHeight: 375,
                            isActive: isActive,
                            analysis: showAnalysisLayers ? activeAnalysis : nil,
                            signal: signal,
                            tradeLevels: showAlignmentLayers ? levels : nil,
                            registeredTrade: trade,
                            usesServerStyle: false,
                            allowLocalStructureFallback: showAnalysisLayers && allowLocalStructureFallback,
                            onChartInteractionChange: { isChartInteracting = $0 },
                            onTargetPriceDrag: trade == nil ? { newTarget in
                                guard let refLevels = levels else { return }
                                let risk = abs(refLevels.entry - refLevels.stop)
                                guard risk > 0 else { return }
                                let validTarget = signal.isBuy
                                    ? max(newTarget, refLevels.entry + risk * 0.25)
                                    : min(newTarget, refLevels.entry - risk * 0.25)
                                let newRatio = max(0.25, min(25.0, abs(validTarget - refLevels.entry) / risk))
                                if customRRRatioBySignalID[signal.id] != newRatio {
                                    customRRRatioBySignalID[signal.id] = newRatio
                                }
                            } : nil,
                            onStopPriceDrag: trade == nil ? { newStop in
                                guard let refLevels = levels else { return }
                                let minSpan = max(abs(refLevels.entry) * 0.0005, 1e-8)
                                let validStop = signal.isBuy
                                    ? min(newStop, refLevels.entry - minSpan)
                                    : max(newStop, refLevels.entry + minSpan)
                                guard validStop.isFinite, validStop > 0 else { return }
                                let newRisk = abs(refLevels.entry - validStop)
                                guard newRisk > 0 else { return }
                                let pinnedReward = abs(refLevels.target - refLevels.entry)
                                let updatedRatio = max(0.25, min(25.0, pinnedReward / newRisk))
                                if customStopPriceBySignalID[signal.id] != validStop {
                                    customStopPriceBySignalID[signal.id] = validStop
                                }
                                if customRRRatioBySignalID[signal.id] != updatedRatio {
                                    customRRRatioBySignalID[signal.id] = updatedRatio
                                }
                            } : nil
                        )
                        chartNavigation
                        if showAnalysisLayers, let analysisError {
                            Text(isExpiredOnServer ? analysisError : "\(analysisError) محدودهٔ OTE ثبت‌شده نمایش داده می‌شود.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        signalDetailsSection(signal: signal, previewPlan: previewPlan, levels: levels, trade: trade)
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
                .scrollDisabled(isChartInteracting)
            } else {
                VStack(spacing: 5) {
                    controlsHeader
                    noSignalStatusBanner
                    LiveChartPanel(
                        baseURL: vm.cleanedBaseURL,
                        symbol: symbol,
                        interval: effectiveInterval,
                        overlay: nil,
                        fixedHeight: nil,
                        isActive: isActive,
                        analysis: showAnalysisLayers ? activeAnalysis : nil,
                        signal: nil,
                        tradeLevels: nil,
                        registeredTrade: nil,
                        usesServerStyle: false,
                        allowLocalStructureFallback: showAnalysisLayers && allowLocalStructureFallback
                    )
                    chartNavigation
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
        }
        .sheet(isPresented: $showNobitex) {
            NavigationStack {
                NobitexPanel(initialSymbol: symbol)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("بستن") { showNobitex = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showManualDemo) {
            ManualDemoSheet(baseURL: vm.cleanedBaseURL, initialSymbol: symbol)
        }
        .sheet(isPresented: $showVenueCenter) {
            VenueCenterView(initialSymbol: symbol)
        }
        .onAppear {
            sanitizePersistedChartState()
        }
        .task(id: "\(selectedCategory.rawValue)|\(symbol)|\(isActive)") {
            guard isActive else { return }
            let targets = ([pairedSymbol].compactMap { $0 } + cachedQuickStripEntries.prefix(3).map(\.id))
            var seen = Set([symbol.uppercased()])
            for target in targets {
                let key = target.uppercased()
                guard seen.insert(key).inserted else { continue }
                if Task.isCancelled { return }
                let isIran = ChartSymbolCatalog.isIranStock(target)
                let tf = isIran ? "1d" : (liveSignals(for: target).first?.timeframe ?? effectiveInterval)
                let isCrypto = !isIran && (key.hasSuffix("USDT") || key.hasSuffix("BTC"))
                await CandleFeed.prefetch(baseURL: vm.cleanedBaseURL, symbol: target, interval: tf, requiresFreshCrypto: isCrypto)
            }
        }
        .sheet(isPresented: $showSymbolPicker) {
            ChartSymbolPickerSheet(
                vm: vm,
                selectedSymbol: symbol,
                initialCategory: selectedCategory,
                onSelect: { picked in
                    let live = liveSignals(for: picked.id).first
                    if selectedCategory != .all {
                        selectedCategory = picked.category
                    }
                    hasManualSymbolSelection = true
                    selectSymbol(picked.id, forcedInterval: live?.timeframe, signalID: live?.id)
                    showSymbolPicker = false
                }
            )
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $detailSignalSheetItem) { target in
            SignalDetailSheet(
                signal: target,
                vm: vm,
                tradeStore: tradeStore,
                hasPrevious: false,
                hasNext: false,
                previous: {},
                next: {},
                onSelectSignal: { nextSignal in
                    selectedCategory = signalCategory(for: nextSignal)
                    hasManualSymbolSelection = true
                    selectSymbol(
                        nextSignal.symbol,
                        forcedInterval: nextSignal.isIranStock ? "1d" : nextSignal.timeframe,
                        signalID: nextSignal.id
                    )
                    detailSignalSheetItem = nextSignal
                }
            )
        }
        .confirmationDialog("لغو تأیید سیگنال؟", isPresented: $showCancelConfirmation, titleVisibility: .visible) {
            Button("لغو تأیید و حذف معامله", role: .destructive) {
                if let signal = activeSignal {
                    Task { await cancelConfirmation(for: signal) }
                }
            }
            Button("انصراف", role: .cancel) {}
        } message: {
            Text("معامله مرتبط از فوروارد تست حذف و سیگنال به حالت انتظار برمی‌گردد.")
        }
        .onChange(of: vm.chartNavigationRequest, initial: true) { _, request in
            guard let request else { return }
            selectedCategory = ChartSymbolCatalog.category(for: request.symbol)
            hasManualSymbolSelection = true
            selectSymbol(
                request.symbol,
                forcedInterval: request.timeframe,
                signalID: request.signalID
            )
            vm.chartNavigationRequest = nil
        }
        .onChange(of: "\(vm.signals.count)|\(vm.signals.first?.id ?? "")|\(vm.lastUpdated?.timeIntervalSince1970 ?? 0)|\(tradeStore.trades.count)|\(rrRatio)|\(waveBuffer)|\(priceBuffer)", initial: true) { _, _ in
            recomputePositionSignals()
            syncSmartDefaultSymbol(in: selectedCategory)
            recomputeQuickStripEntries()
        }
        .onChange(of: "\(selectedCategory.rawValue)|\(symbol)", initial: true) { _, _ in
            recomputeQuickStripEntries()
        }
        .onChange(of: isActive) { _, active in
            if active {
                syncSmartDefaultSymbol(in: selectedCategory)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .marketNetworkDidReconnect)) { _ in
            guard isActive && scenePhase == .active else { return }
            if isAnalysisFailed || analysisError != nil || activeAnalysis == nil {
                analysisReconnectCount &+= 1
            }
        }
        .task(id: "\(vm.cleanedBaseURL)|\(symbol)|\(effectiveInterval)|\(activeSignal?.id ?? "")|\(isActive)|\(scenePhase == .active)|\(analysisReconnectCount)") {
            guard isActive && scenePhase == .active else { return }
            guard let target = activeSignal else {
                analysisWitness = nil
                isAnalysisLoaded = false
                isAnalysisFailed = false
                analysisError = nil
                isExpiredOnServer = false
                if let cachedStruct = await SignalAnalysisService.cachedSymbolStructure(
                    baseURL: vm.cleanedBaseURL, symbol: symbol, timeframe: effectiveInterval, allowActiveOte: true
                ) {
                    guard !Task.isCancelled else { return }
                    activeAnalysis = cachedStruct
                    allowLocalStructureFallback = false
                } else {
                    guard !Task.isCancelled else { return }
                    activeAnalysis = nil
                    allowLocalStructureFallback = false
                }
                var structPoll = 0
                while !Task.isCancelled {
                    if let geom = await SignalAnalysisService.loadSymbolStructure(
                        baseURL: vm.cleanedBaseURL, symbol: symbol, timeframe: effectiveInterval,
                        allowActiveOte: true, bypassCache: structPoll > 0
                    ) {
                        guard !Task.isCancelled else { return }
                        activeAnalysis = geom
                        allowLocalStructureFallback = false
                    } else if !Task.isCancelled, activeAnalysis == nil {
                        allowLocalStructureFallback = true
                    }
                    structPoll += 1
                    do { try await Task.sleep(for: .seconds(20)) }
                    catch { return }
                }
                return
            }

            allowLocalStructureFallback = false
            if let cached = await SignalAnalysisService.cachedLive(baseURL: vm.cleanedBaseURL, signalID: target.id, wide: false) {
                guard !Task.isCancelled else { return }
                activeAnalysis = cached.signal.geometry
                analysisWitness = cached.witness
                isAnalysisLoaded = true
                isAnalysisFailed = false
                analysisError = nil
                isExpiredOnServer = false
            } else if let known = await SignalAnalysisService.lastKnownLive(baseURL: vm.cleanedBaseURL, signalID: target.id, wide: false) {
                guard !Task.isCancelled else { return }
                activeAnalysis = known.signal.geometry
                analysisWitness = known.witness
                isAnalysisLoaded = false
                isAnalysisFailed = false
                analysisError = nil
                isExpiredOnServer = false
            } else {
                guard !Task.isCancelled else { return }
                activeAnalysis = nil
                analysisWitness = nil
                isAnalysisLoaded = false
                isAnalysisFailed = false
                analysisError = nil
                isExpiredOnServer = false
            }

            var pollCount = 0
            while !Task.isCancelled {
                do {
                    let response = try await SignalAnalysisService.loadLive(
                        baseURL: vm.cleanedBaseURL,
                        signalID: target.id,
                        symbol: target.symbol,
                        timeframe: target.timeframe,
                        wide: false,
                        bypassCache: pollCount > 0
                    )
                    pollCount += 1
                    guard !Task.isCancelled else { return }
                    activeAnalysis = response.signal.geometry
                    analysisWitness = response.witness
                    vm.recordWitnessPower(for: target.id, signalDirection: target.direction, witness: response.witness)
                    isAnalysisLoaded = true
                    isAnalysisFailed = false
                    analysisError = nil
                    isExpiredOnServer = false
                    allowLocalStructureFallback = false
                } catch {
                    pollCount += 1
                    guard !Task.isCancelled else { return }
                    if activeAnalysis == nil,
                       let known = await SignalAnalysisService.lastKnownLive(baseURL: vm.cleanedBaseURL, signalID: target.id, wide: false) {
                        activeAnalysis = known.signal.geometry
                        analysisWitness = known.witness
                    }
                    if activeAnalysis == nil {
                        if let fallbackStruct = await SignalAnalysisService.loadSymbolStructure(
                            baseURL: vm.cleanedBaseURL, symbol: target.symbol, timeframe: target.timeframe,
                            allowActiveOte: false, bypassCache: false
                        ) {
                            guard !Task.isCancelled else { return }
                            activeAnalysis = fallbackStruct
                            allowLocalStructureFallback = false
                        } else {
                            allowLocalStructureFallback = true
                        }
                    }
                    isAnalysisLoaded = false
                    isAnalysisFailed = true
                    let typedError = error as? SignalAnalysisService.AnalysisError
                    isExpiredOnServer = (typedError == .expiredOnServer)
                    if isExpiredOnServer && (activeAnalysis != nil || allowLocalStructureFallback) {
                        analysisError = "این سیگنال هم‌اکنون از لیست فعال OTE سرور خارج شده است؛ ساختار زنده بازار و محدودهٔ OTE ثبت‌شده روی چارت نمایش داده می‌شود."
                    } else {
                        analysisError = typedError?.errorDescription
                            ?? "ارتباط با سرویس تحلیل برقرار نشد."
                    }
                    if isExpiredOnServer {
                        await vm.fetchSignals(bypassInFlight: true)
                        return
                    }
                }
                do { try await Task.sleep(for: .seconds(analysisError == nil ? 10 : 4)) }
                catch { return }
            }
        }
    }

    private var marketCategoryPickerBinding: Binding<ChartMarketCategory> {
        Binding(
            get: { selectedCategory == .all ? .crypto : selectedCategory },
            set: { newCategory in
                guard newCategory != selectedCategory else { return }
                selectedCategory = newCategory
                hasManualSymbolSelection = false
                syncSmartDefaultSymbol(in: newCategory, force: true)
                // Persist the auto-picked symbol/timeframe for this category so the
                // tab reopens stably instead of jumping on every signal refresh.
                hasManualSymbolSelection = true
            }
        )
    }

    /// Live "where can I trade this chart symbol?" strip across all three venues.
    @ViewBuilder
    private var venueStrip: some View {
        let ctx = VenueContext.current(nobitex: NobitexStore.shared, mt5: MT5Store.shared)
        let venues = ctx.visibleVenues(for: symbol)
        if !venues.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(venues) { kind in
                        let avail = ctx.availability(kind: kind, symbol: symbol)
                        Button {
                            showVenueCenter = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: kind.systemImage)
                                    .font(.system(size: 9.5, weight: .bold))
                                Text(kind.shortTitle)
                                    .font(.system(size: 10.5, weight: .bold))
                                Image(systemName: avail.isTradeable ? "checkmark.circle.fill" : (avail == .unsupported ? "minus.circle" : "circle.dashed"))
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                            .foregroundStyle(avail.isTradeable ? kind.tint : (avail == .unsupported ? Color.secondary : kind.tint.opacity(0.8)))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(avail.isTradeable ? kind.tint.opacity(0.14) : Color.secondary.opacity(0.08), in: Capsule())
                            .overlay(Capsule().stroke(avail.isTradeable ? kind.tint.opacity(0.45) : Color.secondary.opacity(0.2), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(kind.title): \(avail.isTradeable ? "آماده" : (avail == .unsupported ? "ناموجود" : "غیرفعال"))")
                    }
                    Spacer(minLength: 0)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    @ViewBuilder
    private var controlsHeader: some View {
        VStack(spacing: 5) {
            // Top Compact Symbol & Actions Bar
            HStack(spacing: 6) {
                Button {
                    showSymbolPicker = true
                } label: {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 0.5) {
                            HStack(spacing: 5) {
                                Text(ChartSymbolCatalog.displayTicker(for: symbol))
                                    .font(isIranStock ? .subheadline.bold() : .system(.subheadline, design: .monospaced).bold())
                                    .environment(\.layoutDirection, isIranStock ? .rightToLeft : .leftToRight)
                                if !currentSymbolSignals.isEmpty {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 6, height: 6)
                                }
                            }
                            Text(currentEntry?.faName ?? (isIranStock ? "بورس ایران · روزانه" : "نماد انتخابی"))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "magnifyingglass")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)

                if let pair = pairedSymbol {
                    let pairLive = liveSignals(for: pair).first(where: { $0.timeframe == effectiveInterval }) ?? liveSignals(for: pair).first
                    Button {
                        hasManualSymbolSelection = true
                        selectSymbol(
                            pair,
                            forcedInterval: pairLive?.timeframe,
                            signalID: pairLive?.id
                        )
                        selectedCategory = ChartSymbolCatalog.category(for: pair)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.left.arrow.right")
                            Text(ChartSymbolCatalog.displayTicker(for: pair))
                                .lineLimit(1)
                            if pairLive != nil {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }

                if !positionSignals.isEmpty {
                    Menu {
                        ForEach(positionSignals) { signal in
                            Button {
                                hasManualSymbolSelection = true
                                selectSymbol(
                                    signal.symbol,
                                    forcedInterval: signal.isIranStock ? "1d" : signal.timeframe,
                                    signalID: signal.id
                                )
                                selectedCategory = signalCategory(for: signal)
                            } label: {
                                Label(
                                    "\(signal.ticker) · \(signal.tfLabel) · \(signal.isBuy ? "خرید" : "فروش")",
                                    systemImage: signal.isBuy ? "arrow.up.right" : "arrow.down.right"
                                )
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.caption)
                            Text("\(positionSignals.count)")
                                .font(.caption2.bold().monospacedDigit())
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(.green)
                    }
                }

                // Layer toggles (persisted): analysis/OTE overlays and alignment/power UI.
                Menu {
                    Toggle(isOn: $showAnalysisLayers) {
                        Label("لایه‌های تحلیل و OTE", systemImage: "chart.xyaxis.line")
                    }
                    Toggle(isOn: $showAlignmentLayers) {
                        Label("همسویی بازار و قدرت موج", systemImage: "waveform.path.ecg")
                    }
                } label: {
                    Image(systemName: "square.3.layers.3d")
                        .font(.caption.weight(.semibold))
                        .padding(7)
                        .background(
                            Color.secondary.opacity(showAnalysisLayers || showAlignmentLayers ? 0.11 : 0.05),
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .foregroundStyle(showAnalysisLayers || showAlignmentLayers ? Color.primary : Color.secondary)
                }
                .accessibilityLabel("لایه‌های چارت")
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showQuickStrip.toggle()
                    }
                } label: {
                    Image(systemName: showQuickStrip ? "rectangle.compress.vertical" : "square.grid.2x2")
                        .font(.caption.weight(.semibold))
                        .padding(7)
                        .background(Color.secondary.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
            }

            HStack {
                Button { showManualDemo = true } label: {
                    Label("بروکر • دمو", systemImage: "desktopcomputer")
                        .frame(maxWidth: .infinity)
                }
                Button { showNobitex = true } label: {
                    Label("نوبیتکس • تعهدی", systemImage: "chart.bar.xaxis")
                        .frame(maxWidth: .infinity)
                }
            }
            .font(.subheadline.bold())
            .buttonStyle(.bordered)

            venueStrip

            // Always-Visible 3-Tab Category Picker (Zero Horizontal Scroll) + Collapsible Quick Symbol Strip
            Picker("بازار", selection: marketCategoryPickerBinding) {
                ForEach(ChartMarketCategory.allCases.filter { $0 != .all }) { category in
                    Text(category.title).tag(category)
                }
            }
            .pickerStyle(.segmented)

            if showQuickStrip {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 6) {
                            ForEach(cachedQuickStripEntries) { entry in
                                let isSelected = entry.id.uppercased() == symbol.uppercased()
                                let hasLive = !liveSignals(for: entry.id).isEmpty
                                Button {
                                    selectChartEntry(entry)
                                } label: {
                                    HStack(spacing: 5) {
                                        if hasLive {
                                            Circle()
                                                .fill(isSelected ? Color.white : Color.green)
                                                .frame(width: 6, height: 6)
                                        }
                                        Text(entry.ticker)
                                            .font(entry.isIranStock ? .caption.bold() : .system(.caption, design: .monospaced).bold())
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
                                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: symbol, initial: true) {
                        proxy.scrollTo(symbol, anchor: .center)
                    }
                }
            }

            // Timeframe Bar (5m, 15m, 30m, 4H grayed out & disabled for Iran Stocks; 1D selected by default)
            HStack(spacing: 3) {
                ForEach(intervals, id: \.id) { item in
                    let isSelected = effectiveInterval == item.id
                    let isEnabled = !isIranStock || item.id == "1d"
                    let hasSignal = currentSymbolSignals.contains { $0.timeframe == item.id }
                    Button {
                        guard isEnabled else { return }
                        interval = item.id
                        lastNonIranInterval = item.id
                        hasManualSymbolSelection = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(item.label)
                                .font(.system(size: 13.5, weight: isSelected ? .bold : .semibold, design: .monospaced))
                            if hasSignal {
                                Circle()
                                    .fill(isSelected ? Color.accentColor : Color.green)
                                    .frame(width: 5, height: 5)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isSelected ? Color(.systemBackground) : Color.clear)
                                .shadow(color: isSelected ? .black.opacity(0.08) : .clear, radius: 1, y: 1)
                        )
                        .foregroundStyle(
                            isEnabled
                                ? (isSelected ? Color.primary : Color.secondary)
                                : Color.secondary.opacity(0.35)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!isEnabled)
                }
            }
            .padding(3)
            .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
            .environment(\.layoutDirection, .leftToRight)

            // Quick switch pills when this symbol has active signal(s) on any timeframe
            if !currentSymbolSignals.isEmpty {
                let hasOtherTimeframeSignal = currentSymbolSignals.contains { $0.timeframe != effectiveInterval } || currentSymbolSignals.count > 1
                if hasOtherTimeframeSignal {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text("سیگنال‌های فعال این نماد:")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            ForEach(currentSymbolSignals) { sig in
                                let isCurrent = activeSignal?.id == sig.id
                                Button {
                                    hasManualSymbolSelection = true
                                    selectSymbol(sig.symbol, forcedInterval: sig.isIranStock ? "1d" : sig.timeframe, signalID: sig.id)
                                } label: {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(sig.isBuy ? Color.green : Color.red)
                                            .frame(width: 6, height: 6)
                                        Text("\(sig.tfLabel) · \(sig.isBuy ? "لانگ" : "شورت")")
                                    }
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(isCurrent ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
                                    .foregroundStyle(isCurrent ? Color.white : Color.primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var noSignalStatusBanner: some View {
        let alternative = currentSymbolSignals.first
        let liveOte = showAnalysisLayers ? activeAnalysis?.oteZone : nil
        let isBearishOte = liveOte?.direction == "bearish"
        let hasLiveOte = liveOte != nil
        let message: String = {
            if let liveOte {
                let dirLabel = liveOte.direction == "bearish" ? "شورت" : "لانگ"
                return "محدودهٔ OTE زنده روی چارت (\(dirLabel) · خارج از صف ارسال)"
            }
            return currentSymbolSignals.isEmpty
                ? "تحلیل OTE فعال برای این نماد ثبت نشده"
                : "در تایم‌فریم \(effectiveInterval.uppercased()) سیگنال فعال نیست"
        }()
        let iconName = hasLiveOte ? "waveform.path.ecg" : "info.circle"
        let tintColor: Color = hasLiveOte ? (isBearishOte ? .red : .green) : .secondary
        HStack(spacing: 8) {
            Image(systemName: iconName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tintColor)
            Text(message)
                .font(.caption2.weight(.medium))
                .foregroundStyle(hasLiveOte ? tintColor : .secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let alternative, alternative.timeframe != effectiveInterval {
                Button {
                    hasManualSymbolSelection = true
                    selectSymbol(
                        alternative.symbol,
                        forcedInterval: alternative.isIranStock ? "1d" : alternative.timeframe,
                        signalID: alternative.id
                    )
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text("سیگنال \(alternative.tfLabel)")
                            .lineLimit(1)
                    }
                    .font(.caption2.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.green.opacity(0.14), in: Capsule())
                    .foregroundStyle(.green)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background((hasLiveOte ? tintColor : Color.secondary).opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func activeSignalSummaryBanner(signal: OteSignal) -> some View {
        HStack(spacing: 6) {
            Label(
                signal.isBuy ? "لانگ (خرید)" : "شورت (فروش)",
                systemImage: signal.isBuy ? "arrow.up.right" : "arrow.down.right"
            )
            .font(.system(size: 11, weight: .bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background((signal.isBuy ? Color.green : Color.red).opacity(0.15), in: Capsule())
            .foregroundStyle(signal.isBuy ? .green : .red)

            Text(signal.strategyDisplayTitle)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
                .foregroundStyle(Color.accentColor)
                .environment(\.layoutDirection, .leftToRight)

            Spacer(minLength: 4)

            DecisionBadge(decision: vm.effectiveDecision(for: signal))
        }
    }

    @ViewBuilder
    private func signalDetailsSection(
        signal: OteSignal,
        previewPlan: Result<TradePlan, Error>?,
        levels: TradePositionLevels?,
        trade: ConfirmedTrade?
    ) -> some View {
        let decision = vm.effectiveDecision(for: signal)
        let isDecisionReady = isAnalysisLoaded
        let canReject = isDecisionReady || isAnalysisFailed || vm.chartURL(for: signal) == nil
        let isConfirmDisabled = !isDecisionReady || isPreparingTrade || vm.isSubmitting || decision == "reject" || vm.hasConfirmation(for: signal) || !tradeStore.canRegister(signalID: signal.id)

        VStack(alignment: .leading, spacing: 10) {
            if let confirmError {
                Text(confirmError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            // Primary action buttons immediately below the chart for fast access.
            HStack(spacing: 8) {
                Button {
                    Task { await confirmTrade(for: signal) }
                } label: {
                    let confirmLabel = decision == "confirm"
                        ? "قبلاً تأیید شده"
                        : (decision == "reject" ? "قبلاً رد شده" : "تأیید معامله")
                    Label(confirmLabel, systemImage: "checkmark.circle.fill")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(isConfirmDisabled || levels == nil)

                Button {
                    Task {
                        guard canReject else { return }
                        confirmError = nil
                        if !(await vm.submitDecision(for: signal, decision: "reject")) {
                            confirmError = vm.errorMessage ?? "ثبت رد سیگنال ناموفق بود."
                        }
                    }
                } label: {
                    Label("رد (Reject)", systemImage: "xmark.circle.fill")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(vm.isSubmitting || isPreparingTrade || !canReject || tradeStore.lastServerSync == nil || decision != "pending")
            }

            if decision == "confirm" {
                Button(role: .destructive) {
                    showCancelConfirmation = true
                } label: {
                    Label("لغو تأیید", systemImage: "arrow.uturn.backward.circle")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .disabled(isCancellingConfirmation || isPreparingTrade || vm.isSubmitting || tradeStore.lastServerSync == nil)
            }

            // Compact high-signal levels summary (Entry / SL / TP / R:R)
            if let trade {
                VStack(alignment: .leading, spacing: 6) {
                    detailInfoRow("نقطه ورود", PriceFormatterHelper.format(trade.entryPrice, reference: trade.priceReference), monospaced: true)
                    detailInfoRow("حد ضرر (SL)", PriceFormatterHelper.format(trade.stopLoss, reference: trade.priceReference), valueColor: ChartPalette.down, monospaced: true)
                    detailInfoRow("تارگت (TP)", PriceFormatterHelper.format(trade.takeProfit, reference: trade.priceReference), valueColor: ChartPalette.up, monospaced: true)
                    detailInfoRow("R:R", "1 : \(trade.rrRatio.formatted(.number.precision(.fractionLength(0...2))))", monospaced: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            } else if let levels {
                VStack(alignment: .leading, spacing: 6) {
                    if customRRRatioBySignalID[signal.id] != nil || customStopPriceBySignalID[signal.id] != nil {
                        HStack {
                            Text("TP / SL سفارشی (کشیده شده روی چارت)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("بازنشانی TP / SL") {
                                customRRRatioBySignalID.removeValue(forKey: signal.id)
                                customStopPriceBySignalID.removeValue(forKey: signal.id)
                            }
                            .font(.caption2.bold())
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    detailInfoRow("نقطه ورود", PriceFormatterHelper.format(levels.entry, reference: signal.priceFormatted), monospaced: true)
                    detailInfoRow("حد ضرر (SL)", PriceFormatterHelper.format(levels.stop, reference: signal.priceFormatted), valueColor: ChartPalette.down, monospaced: true)
                    detailInfoRow("تارگت (TP)", PriceFormatterHelper.format(levels.target, reference: signal.priceFormatted), valueColor: ChartPalette.up, monospaced: true)
                    detailInfoRow("R:R", "1 : \(levels.ratio.formatted(.number.precision(.fractionLength(0...2))))", monospaced: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            } else if case .failure(let error) = previewPlan {
                Text(error.localizedDescription)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }

            if let levels, !ChartSymbolCatalog.isIranStock(signal.symbol) {
                SignalExecutionCard(
                    signal: signal,
                    entryPrice: levels.entry,
                    stopLoss: levels.stop,
                    rrRatio: effectiveRRRatio(for: signal),
                    onOrderSubmitted: nil
                )
            }

            // Secondary Signal Navigation & Full Sheet Actions
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        detailSignalSheetItem = signal
                    } label: {
                        Label("جزئیات کامل و مقایسه", systemImage: "rectangle.expand.vertical")
                    }

                    if let pairedLive = vm.pairedLiveSignal(for: signal) {
                        Button {
                            selectedCategory = signalCategory(for: pairedLive)
                            selectSymbol(
                                pairedLive.symbol,
                                forcedInterval: pairedLive.isIranStock ? "1d" : pairedLive.timeframe,
                                signalID: pairedLive.id
                            )
                        } label: {
                            Label("سیگنال \(pairedLive.ticker)", systemImage: "arrow.left.arrow.right.circle.fill")
                        }
                        .tint(.green)
                    }

                    if decision == "reject" && tradeStore.lastServerSync != nil &&
                        !tradeStore.hasTrade(signalID: signal.id) {
                        Button {
                            Task { await vm.submitDecision(for: signal, decision: "pending") }
                        } label: {
                            Label("بازگشت به انتظار", systemImage: "arrow.uturn.backward")
                        }
                        .disabled(isPreparingTrade || vm.isSubmitting || !isDecisionReady)
                    }
                }
                .buttonStyle(.bordered)
                .font(.caption.weight(.semibold))
            }

            if tradeStore.lastServerSync == nil {
                Text("برای ثبت یا بررسی سابقهٔ معامله، اتصال ژورنال لازم است.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func detailInfoRow(_ title: String, _ value: String, valueColor: Color = .primary, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if monospaced {
                Text(value)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(valueColor)
                    .environment(\.layoutDirection, .leftToRight)
                    .multilineTextAlignment(.trailing)
            } else {
                Text(value)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(valueColor)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private func confirmTrade(for signal: OteSignal) async {
        guard !isPreparingTrade, !vm.isSubmitting,
              vm.effectiveDecision(for: signal) != "reject", !vm.hasConfirmation(for: signal),
              tradeStore.canRegister(signalID: signal.id) else { return }
        isPreparingTrade = true
        defer { isPreparingTrade = false }
        confirmError = nil
        do {
            let price = try await TradePriceService.latestPrice(
                baseURL: vm.cleanedBaseURL,
                symbol: signal.symbol,
                isIranStock: signal.isIranStock
            )
            let freshPlan = try TradePlan.make(
                signal: signal,
                entry: price,
                ratio: effectiveRRRatio(for: signal),
                waveBuffer: waveBuffer,
                priceBuffer: priceBuffer,
                manualStop: customStopPriceBySignalID[signal.id]
            )
            let format: (Double) -> String = { PriceFormatterHelper.format($0, reference: signal.priceFormatted) }
            let risk = freshPlan.riskPercent.formatted(.number.precision(.fractionLength(2)))
            let reward = freshPlan.rewardPercent.formatted(.number.precision(.fractionLength(2)))
            let summary = "Entry: \(format(freshPlan.entryPrice)) | SL: \(format(freshPlan.stopLoss)) (-\(risk)%) | TP: \(format(freshPlan.takeProfit)) (+\(reward)%) | R:R 1:\(freshPlan.rrRatio)"
            let frozenAnalysis = await SignalAnalysisService.cachedLive(baseURL: vm.cleanedBaseURL, signalID: signal.id, wide: false)
            if !(await vm.submitDecision(for: signal, decision: "confirm", note: summary, plan: freshPlan, frozenAnalysis: frozenAnalysis)) {
                confirmError = vm.errorMessage ?? "ثبت معامله ناموفق بود."
            }
        } catch {
            confirmError = error.localizedDescription
        }
    }

    private func cancelConfirmation(for signal: OteSignal) async {
        guard !isCancellingConfirmation, tradeStore.lastServerSync != nil else { return }
        isCancellingConfirmation = true
        defer { isCancellingConfirmation = false }
        confirmError = nil
        guard await tradeStore.refresh() else {
            confirmError = "دریافت وضعیت ژورنال ناموفق بود؛ دوباره تلاش کنید."
            return
        }
        if let trade = tradeStore.trades.first(where: { $0.signalId == signal.id }),
           let error = await tradeStore.delete(trade) {
            confirmError = "حذف معامله از فوروارد تست انجام نشد: \(error)"
            return
        }
        if let error = await vm.resetDeletedTradeSignal(signal.id) {
            confirmError = error
        }
    }
}

private struct ChartSymbolPickerSheet: View {
    @ObservedObject var vm: SignalsViewModel
    let selectedSymbol: String
    let initialCategory: ChartMarketCategory
    let onSelect: (ChartSymbolEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedCategory: ChartMarketCategory
    @State private var searchText = ""

    init(
        vm: SignalsViewModel,
        selectedSymbol: String,
        initialCategory: ChartMarketCategory,
        onSelect: @escaping (ChartSymbolEntry) -> Void
    ) {
        self.vm = vm
        self.selectedSymbol = selectedSymbol
        self.initialCategory = initialCategory
        self.onSelect = onSelect
        _selectedCategory = State(initialValue: initialCategory)
    }

    private var searchPrompt: String {
        switch selectedCategory {
        case .all: return "جست‌وجوی تمام نمادها (کریپتو، طلا، فارکس، بورس)"
        case .rial: return "جست‌وجوی تتر، دلار و رمزارز ریالی"
        case .crypto: return "جست‌وجوی کریپتو (مثلاً BTC، DOGEBTC، USDT.D)"
        case .forex: return "جست‌وجوی فارکس، طلا و سهام (مثلاً XAUUSD، AAPL)"
        case .iranStocks: return "جست‌وجوی نماد بورس ایران (مثلاً فولاد، فارس)"
        }
    }

    private func filtered(_ entries: [ChartSymbolEntry]) -> [ChartSymbolEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return entries }
        return entries.filter { $0.matches(query) }
    }

    @State private var regional = ChartSymbolCatalog.rialSymbols

    private struct Catalog: Decodable {
        struct Item: Decodable {
            let id, ticker, name, faName, provider: String
        }
        let symbols: [Item]
    }

    private static var regionalCache: (base: String, date: Date, entries: [ChartSymbolEntry])?

    private func refreshRegionalSymbols() async {
        let base = vm.cleanedBaseURL
        if let cached = Self.regionalCache, cached.base == base,
           Date().timeIntervalSince(cached.date) < 300 {
            regional = cached.entries
            return
        }
        guard let url = URL(string: base + "/api/v1/symbols?scope=regional"),
              let (data, _) = try? await AppNetwork.session.data(from: url),
              let list = try? JSONDecoder().decode(Catalog.self, from: data) else { return }
        let entries = list.symbols.filter { ["iran_crypto", "iran_fx"].contains($0.provider) }.map {
            ChartSymbolEntry(id: $0.id, ticker: $0.ticker, name: $0.name,
                faName: $0.faName.replacingOccurrences(of: "ریال نوبیتکس", with: "ریال محاسباتی"), category: .rial)
        }
        guard !Task.isCancelled, !entries.isEmpty, base == vm.cleanedBaseURL else { return }
        Self.regionalCache = (base, Date(), entries)
        regional = entries
    }

    private var groupedSections: [(title: String, entries: [ChartSymbolEntry])] {
        switch selectedCategory {
        case .rial:
            return [
                ("تتر و دلار به تومان", filtered(regional.filter { $0.id.hasSuffix("TMN") })),
                ("رمزارزها به ریال محاسباتی", filtered(regional.filter { $0.id.hasSuffix("IRR") }))
            ].filter { !$0.entries.isEmpty }
        case .all:
            return [
                ("بازار ریال و تومان", filtered(regional)),
                ("جفت‌های دلاری (USDT)", filtered(ChartSymbolCatalog.cryptoUSDTSymbols)),
                ("فارکس، طلا و کالاها", filtered(ChartSymbolCatalog.forexSymbols)),
                ("سهام و شاخص‌های جهانی", filtered(ChartSymbolCatalog.usStockSymbols)),
                ("سهام بورس ایران (روزانه 1D)", filtered(ChartSymbolCatalog.iranStockSymbols)),
                ("شاخص‌های کریپتو", filtered(ChartSymbolCatalog.indexSymbols)),
                ("جفت‌های بیت‌کوینی (BTC)", filtered(ChartSymbolCatalog.cryptoBTCSymbols))
            ].filter { !$0.entries.isEmpty }
        case .crypto:
            return [
                ("جفت‌های دلاری (USDT)", filtered(ChartSymbolCatalog.cryptoUSDTSymbols)),
                ("شاخص‌های کریپتو", filtered(ChartSymbolCatalog.indexSymbols)),
                ("جفت‌های بیت‌کوینی (BTC)", filtered(ChartSymbolCatalog.cryptoBTCSymbols))
            ].filter { !$0.entries.isEmpty }
        case .forex:
            return [
                ("فارکس، طلا و کالاها", filtered(ChartSymbolCatalog.forexSymbols)),
                ("سهام و شاخص‌های جهانی", filtered(ChartSymbolCatalog.usStockSymbols))
            ].filter { !$0.entries.isEmpty }
        case .iranStocks:
            let items = filtered(ChartSymbolCatalog.iranStockSymbols)
            return items.isEmpty ? [] : [("سهام بورس ایران (روزانه 1D)", items)]
        }
    }

    private var customSymbolEntry: ChartSymbolEntry? {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let isPersian = ChartSymbolCatalog.isIranStock(trimmed)
        let cleaned = isPersian
            ? trimmed
            : trimmed.uppercased().replacingOccurrences(of: "/", with: "").replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty else { return nil }
        if !isPersian {
            let valid = cleaned.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "=" || $0 == ":" || $0 == "_" }
            guard valid else { return nil }
        }
        if ChartSymbolCatalog.entry(for: cleaned) != nil { return nil }
        let targetCategory: ChartMarketCategory = isPersian ? .iranStocks : ((selectedCategory == .iranStocks || selectedCategory == .all) ? ChartSymbolCatalog.category(for: cleaned) : selectedCategory)
        return ChartSymbolEntry(
            id: cleaned,
            ticker: ChartSymbolCatalog.displayTicker(for: cleaned),
            name: cleaned,
            faName: isPersian ? "نماد بورس ایران (روزانه)" : "نماد دلخواه",
            category: targetCategory
        )
    }

    private func liveSignals(for symbol: String) -> [OteSignal] {
        vm.liveSignals(forSymbol: symbol)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("بازار", selection: $selectedCategory) {
                    ForEach(ChartMarketCategory.allCases) { cat in
                        Text(cat.title).tag(cat)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                List {
                    if let custom = customSymbolEntry {
                        Section("افزودن نماد دلخواه") {
                            Button {
                                onSelect(custom)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(custom.ticker)
                                            .font(custom.isIranStock ? .headline : .system(.headline, design: .monospaced))
                                        Text(custom.faName)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Label("باز کردن چارت", systemImage: "plus.circle.fill")
                                        .font(.caption.bold())
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if groupedSections.isEmpty {
                        Section(selectedCategory.title) {
                            ContentUnavailableView(
                                "نمادی پیدا نشد",
                                systemImage: "magnifyingglass",
                                description: Text("عبارت دیگری جست‌وجو کنید یا نماد را بدون فاصله وارد کنید (مثل DOGEBTC یا فولاد).")
                            )
                        }
                    } else {
                        ForEach(groupedSections, id: \.title) { section in
                            Section(section.title) {
                                ForEach(section.entries) { entry in
                                    let live = liveSignals(for: entry.id).first
                                    let selected = entry.id.uppercased() == selectedSymbol.uppercased()
                                    Button {
                                        onSelect(entry)
                                    } label: {
                                        HStack(spacing: 8) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    Text(entry.ticker)
                                                        .font(entry.isIranStock ? .subheadline.bold() : .system(.subheadline, design: .monospaced).bold())
                                                        .environment(\.layoutDirection, entry.isIranStock ? .rightToLeft : .leftToRight)
                                                    if entry.isIranStock {
                                                        Text("1D")
                                                            .font(.caption2.bold())
                                                            .padding(.horizontal, 5)
                                                            .padding(.vertical, 1)
                                                            .background(Color.teal.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                                                            .foregroundStyle(.teal)
                                                    }
                                                    if selected {
                                                        Image(systemName: "checkmark.circle.fill")
                                                            .font(.caption)
                                                            .foregroundStyle(Color.accentColor)
                                                    }
                                                }
                                                Text(entry.faName)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            if let live {
                                                HStack(spacing: 4) {
                                                    Circle()
                                                        .fill(Color.green)
                                                        .frame(width: 6, height: 6)
                                                    Text("\(live.isBuy ? "خرید" : "فروش") · \(live.tfLabel)")
                                                }
                                                .font(.caption2.bold())
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3)
                                                .background(Color.green.opacity(0.14), in: Capsule())
                                                .foregroundStyle(.green)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
            .searchable(text: $searchText, prompt: searchPrompt)
            .task(id: vm.cleanedBaseURL) { await refreshRegionalSymbols() }
            .navigationTitle("انتخاب نماد چارت")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("بستن") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}
