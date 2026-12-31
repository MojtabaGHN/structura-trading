import Foundation
import SwiftUI

// MARK: - Market Data Domain Models
//
// These types are intentionally independent from the app's legacy `Candle` and
// `WatchlistItem` models so the TradingView-style layer can evolve on its own
// and be fed from any endpoint (REST, WebSocket, replay, mock).

/// A single OHLCV bar. `time` is the bar open time in Unix seconds (UTC).
nonisolated struct MarketCandle: Codable, Hashable, Identifiable, Sendable {
    let time: Double
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    let volume: Double?

    var id: Double { time }
    var isBullish: Bool { close >= open }
    var body: Range<Double> { min(open, close)..<max(open, close) }
    var range: Double { max(high - low, .ulpOfOne) }

    init(time: Double, open: Double, high: Double, low: Double, close: Double, volume: Double? = nil) {
        self.time = time
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = volume
    }

    /// Merge a live trade tick into this bar. Used for the forming candle.
    func applyingTick(price: Double, volumeDelta: Double = 0) -> MarketCandle {
        let updatedVolume: Double? = {
            if let volume { return volume + volumeDelta }
            return volumeDelta > 0 ? volumeDelta : nil
        }()
        return MarketCandle(
            time: time,
            open: open,
            high: max(high, price),
            low: min(low, price),
            close: price,
            volume: updatedVolume
        )
    }

    func updating(close price: Double) -> MarketCandle {
        MarketCandle(time: time, open: open, high: max(high, price), low: min(low, price), close: price, volume: volume)
    }
}

/// A real-time trade tick delivered by the market data service.
nonisolated struct MarketTick: Codable, Hashable, Sendable {
    let symbol: String
    let price: Double
    let volume: Double
    let openPrice: Double?
    let timestamp: Date

    init(symbol: String, price: Double, volume: Double = 0, openPrice: Double? = nil, timestamp: Date = Date()) {
        self.symbol = symbol
        self.price = price
        self.volume = volume
        self.openPrice = openPrice
        self.timestamp = timestamp
    }
}

/// Live quote for a watchlist row: last price, day change and session state.
nonisolated struct MarketQuote: Codable, Hashable, Sendable {
    var symbol: String
    var price: Double
    var change: Double
    var changePercent: Double
    var updatedAt: Date
    /// Previous session close, used to compute change when the price ticks.
    var previousClose: Double?
    /// 7-day close series (oldest → newest) for the row sparkline / floating ticker.
    var sparkline: [Double]

    var isPositive: Bool { changePercent >= 0 }

    init(symbol: String, price: Double, change: Double = 0, changePercent: Double = 0,
         previousClose: Double? = nil, sparkline: [Double] = [], updatedAt: Date = Date()) {
        self.symbol = symbol
        self.price = price
        self.change = change
        self.changePercent = changePercent
        self.previousClose = previousClose
        self.sparkline = sparkline
        self.updatedAt = updatedAt
    }

    /// Apply a new trade price and recompute absolute + percentage change.
    func applyingPrice(_ newPrice: Double, openPrice: Double? = nil, at date: Date = Date()) -> MarketQuote {
        guard newPrice.isFinite, newPrice > 0 else { return self }
        var copy = self
        copy.price = newPrice
        copy.updatedAt = date
        if let openPrice, openPrice.isFinite, openPrice > 0, copy.previousClose == nil {
            copy.previousClose = openPrice
        }
        if let prev = copy.previousClose, prev > 0 {
            copy.change = newPrice - prev
            copy.changePercent = (newPrice - prev) / prev * 100
        }
        if !copy.sparkline.isEmpty {
            copy.sparkline[copy.sparkline.count - 1] = newPrice
        } else {
            copy.sparkline = [newPrice]
        }
        return copy
    }

    /// True when the visually displayed quote values match another quote.
    func hasSameDisplayValues(as other: MarketQuote) -> Bool {
        price == other.price &&
        change == other.change &&
        changePercent == other.changePercent &&
        previousClose == other.previousClose &&
        sparkline == other.sparkline
    }
}

// MARK: - Symbols, Markets and Asset Classes

nonisolated enum MarketAssetClass: String, Codable, CaseIterable, Sendable {
    case crypto
    case index
    case metals
    case forex
    case iranStock

    var exchangeLabel: String {
        switch self {
        case .crypto: return "BINANCE"
        case .index: return "CRYPTOCAP"
        case .metals: return "GLOBAL"
        case .forex: return "FOREX"
        case .iranStock: return "TSE"
        }
    }

    var catalogCategory: ChartMarketCategory {
        switch self {
        case .crypto, .index: return .crypto
        case .metals, .forex: return .forex
        case .iranStock: return .iranStocks
        }
    }
}

/// Describes one tradeable instrument in the new market layer.
nonisolated struct MarketSymbol: Codable, Hashable, Identifiable, Sendable {
    /// Canonical server symbol, e.g. `BTCUSDT`, `BTC.D`, `TOTAL`, `XAUUSD`, `فولاد`.
    let id: String
    /// Display ticker, e.g. `BTCUSDT` or `BTC.D`.
    let ticker: String
    /// Short English/market name shown under the ticker.
    let name: String
    /// Persian display name.
    let faName: String
    let assetClass: MarketAssetClass
    /// Currency/unit suffix shown next to the price, e.g. `USDT`, `USD`, `%`.
    let unit: String
    /// Exchange/source subtitle shown on the detail screen, e.g. `BINANCE`.
    let exchange: String

    var isIranStock: Bool { assetClass == .iranStock }
    var isRialOrToman: Bool {
        if isIranStock { return true }
        if unit == "تومان" || unit == "ریال" || unit == "IRR" { return true }
        let upper = id.uppercased()
        return upper.hasSuffix("IRR") || upper.hasSuffix("IRT") || upper.hasSuffix("TMN")
    }

    /// Persian label for the exchange/source shown in the detail header and metadata.
    var exchangeLocalizedName: String {
        switch exchange.uppercased() {
        case "BINANCE": return "بایننس"
        case "CRYPTOCAP": return "کریپ‌کپ"
        case "GLOBAL": return "بازار جهانی"
        case "FOREX": return "فارکس"
        case "TSE": return "بورس تهران"
        default: return exchange
        }
    }
    var isMarketCapIndex: Bool { ["TOTAL", "TOTAL1", "TOTAL2", "TOTAL3", "OTHERS"].contains(id.uppercased()) }
    var isDominanceIndex: Bool { id.uppercased().hasSuffix(".D") }

    /// Resolve from a raw symbol id using the app's existing catalog conventions.
    static func resolve(_ rawID: String) -> MarketSymbol {
        let raw = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        if ChartSymbolCatalog.isIranStock(raw) {
            let entry = ChartSymbolCatalog.entry(for: raw)
            return MarketSymbol(
                id: raw,
                ticker: raw,
                name: entry?.name ?? raw,
                faName: entry?.faName ?? "بورس ایران",
                assetClass: .iranStock,
                unit: "IRR",
                exchange: "TSE"
            )
        }
        let upper = raw.uppercased().replacingOccurrences(of: "/", with: "")
        if let entry = ChartSymbolCatalog.entry(for: raw) {
            let assetClass: MarketAssetClass
            let unit: String
            if ["XAUUSD", "XAGUSD", "GOLD18IRR"].contains(upper) {
                assetClass = .metals; unit = upper.contains("IRR") ? "IRR" : "USD"
            } else if upper.hasSuffix(".D") || ["TOTAL", "TOTAL1", "TOTAL2", "TOTAL3", "OTHERS"].contains(upper) {
                assetClass = .index; unit = upper.hasSuffix(".D") ? "%" : "USD"
            } else if entry.category == .rial {
                assetClass = .crypto
                unit = entry.id.hasSuffix("TMN") ? "تومان" : "ریال"
            } else if entry.category == .forex {
                assetClass = .forex; unit = upper.hasSuffix("USD") ? "USD" : ""
            } else {
                assetClass = .crypto
                if upper.hasSuffix("USDT") { unit = "USDT" }
                else if upper.hasSuffix("BTC") { unit = "BTC" }
                else { unit = "USD" }
            }
            return MarketSymbol(
                id: entry.id.uppercased(),
                ticker: entry.ticker,
                name: entry.name,
                faName: entry.faName,
                assetClass: assetClass,
                unit: unit,
                exchange: entry.category == .rial ? "بازار ایران" : assetClass.exchangeLabel
            )
        }
        let assetClass: MarketAssetClass
        let unit: String
        if upper.hasSuffix(".D") || upper.hasPrefix("TOTAL") { assetClass = .index; unit = upper.hasSuffix(".D") ? "%" : "USD" }
        else if upper.hasSuffix("USDT") { assetClass = .crypto; unit = "USDT" }
        else if upper.hasSuffix("BTC") { assetClass = .crypto; unit = "BTC" }
        else { assetClass = .forex; unit = "" }
        return MarketSymbol(
            id: upper, ticker: ChartSymbolCatalog.displayTicker(for: upper),
            name: upper, faName: upper, assetClass: assetClass, unit: unit,
            exchange: assetClass.exchangeLabel
        )
    }
}

// MARK: - Chart Time Ranges

/// The 8 TradingView-style ranges shown under the chart.
nonisolated enum MarketTimeRange: String, CaseIterable, Identifiable, Codable, Sendable {
    case oneDay = "1D"
    case oneWeek = "1W"
    case oneMonth = "1M"
    case threeMonths = "3M"
    case yearToDate = "YTD"
    case oneYear = "1Y"
    case fiveYears = "5Y"
    case all = "All"

    var id: String { rawValue }

    /// Persian/code title shown on the timeframe bar (codes stay legible; "All" becomes «همه»).
    var displayTitle: String {
        switch self {
        case .all: return "همه"
        default: return rawValue
        }
    }

    /// True when the range should pull the provider's full available history
    /// (server `limit` omitted).
    var wantsFullHistory: Bool {
        switch self {
        case .oneDay, .oneWeek, .oneMonth: return false
        case .threeMonths, .yearToDate, .oneYear, .fiveYears, .all: return true
        }
    }

    /// Limit sent to `/api/klines`; `0` means "omit limit = full history".
    /// Always fetches deep history so users can pan right back into older candles on every timeframe.
    var requestLimit: Int {
        wantsFullHistory ? 0 : max(fetchLimit, 1500)
    }

    /// Server interval used to fetch the base series for this range.
    /// The backend currently supports `5m`, `15m`, `30m`, `4h`, `1d`.
    var serverInterval: String {
        switch self {
        case .oneDay, .oneWeek: return "15m"
        case .oneMonth: return "4h"
        case .threeMonths: return "1d"
        case .yearToDate, .oneYear, .fiveYears, .all: return "1d"
        }
    }

    /// Number of initial visible bars framed for the selected range (while keeping full deeper history off-screen for right-panning).
    var fetchLimit: Int {
        switch self {
        case .oneDay: return 96       // 24h of 15m bars
        case .oneWeek: return 672     // 7d of 15m bars
        case .oneMonth: return 186    // 31d of 4h bars
        case .threeMonths: return 95
        case .yearToDate:
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
            return max(30, cal.ordinality(of: .day, in: .year, for: Date()) ?? 180)
        case .oneYear: return 366
        case .fiveYears: return 730
        case .all: return 400
        }
    }

    /// Seconds to keep from the fetched series (0 = keep everything).
    var windowSeconds: TimeInterval {
        switch self {
        case .oneDay: return 24 * 3600
        case .oneWeek: return 7 * 24 * 3600
        case .oneMonth: return 31 * 24 * 3600
        case .threeMonths: return 92 * 24 * 3600
        case .yearToDate: return 0 // computed from Jan 1
        case .oneYear: return 366 * 24 * 3600
        case .fiveYears: return 5 * 366 * 24 * 3600
        case .all: return 0
        }
    }
}

// MARK: - Display Formatting

nonisolated enum MarketFormat {
    static let posix = Locale(identifier: "en_US_POSIX")
    private static let groupingLocale = Locale(identifier: "en_US")
    private static let integerStyle = FloatingPointFormatStyle<Double>(locale: groupingLocale)
        .grouping(.automatic)
        .precision(.fractionLength(0))
    private static let twoDecimalGrouped = FloatingPointFormatStyle<Double>(locale: groupingLocale)
        .grouping(.automatic)
        .precision(.fractionLength(2))
    private static let upToTwoDecimalGrouped = FloatingPointFormatStyle<Double>(locale: groupingLocale)
        .grouping(.automatic)
        .precision(.fractionLength(0...2))
    private static let upToOneDecimalGrouped = FloatingPointFormatStyle<Double>(locale: groupingLocale)
        .grouping(.automatic)
        .precision(.fractionLength(0...1))
    private static let upToThreeDecimalGrouped = FloatingPointFormatStyle<Double>(locale: groupingLocale)
        .grouping(.automatic)
        .precision(.fractionLength(0...3))

    /// Remove trailing decimal zeros (e.g. `304,111.00` -> `304,111`, `2.5000` -> `2.5`).
    static func trimTrailingDecimalZeros(_ raw: String) -> String {
        guard raw.contains("."), !raw.contains("e"), !raw.contains("E") else { return raw }
        var out = raw
        while out.last == "0" { out.removeLast() }
        if out.last == "." { out.removeLast() }
        return out == "-0" ? "0" : out
    }

    /// TradingView-style grouped decimal formatting without trailing decimal zeros.
    private static func groupedPrice(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        let a = abs(value)
        if a == 0 { return "0" }
        if a >= 100 {
            let formatted = upToTwoDecimalGrouped.format(value)
            return formatted == "-0" ? "0" : formatted
        }
        let raw: String
        if a >= 1 { raw = String(format: "%.4f", value) }
        else if a >= 0.01 { raw = String(format: "%.5f", value) }
        else if a >= 0.0001 { raw = String(format: "%.7f", value) }
        else if a >= 0.00000001 { raw = String(format: "%.9f", value) }
        else { return String(format: "%.2e", value) }
        return trimTrailingDecimalZeros(raw)
    }

    /// Format a price with the right precision and thousand separators for its asset class.
    static func price(_ value: Double, symbol: MarketSymbol) -> String {
        if symbol.isIranStock || (symbol.isRialOrToman && abs(value) >= 10) {
            return integerStyle.format(value)
        }
        if symbol.isMarketCapIndex {
            return value >= 1000
                ? trimTrailingDecimalZeros(String(format: "%.3f", value / 1000)) + " T"
                : trimTrailingDecimalZeros(String(format: "%.3f", value)) + " B"
        }
        if symbol.isDominanceIndex {
            return trimTrailingDecimalZeros(String(format: "%.2f", value)) + "%"
        }
        return groupedPrice(value)
    }

    static func signed(_ value: Double, symbol: MarketSymbol) -> String {
        let mag = abs(value)
        let integerQuoted = symbol.isIranStock || symbol.isRialOrToman
        let isTinyZero = integerQuoted ? mag < 0.5 : mag < 1e-8
        let normalized = isTinyZero ? 0.0 : value
        let sign = normalized >= 0 ? "+" : "−"
        let displayMag = abs(normalized)
        if integerQuoted {
            return sign + integerStyle.format(displayMag)
        }
        if symbol.isMarketCapIndex {
            return sign + (displayMag >= 1000
                ? trimTrailingDecimalZeros(String(format: "%.3f", displayMag / 1000)) + " T"
                : trimTrailingDecimalZeros(String(format: "%.3f", displayMag)) + " B")
        }
        if symbol.isDominanceIndex {
            return sign + trimTrailingDecimalZeros(String(format: "%.2f", displayMag))
        }
        return sign + groupedPrice(displayMag)
    }

    static func percent(_ value: Double) -> String {
        let normalized = abs(value) < 0.005 ? 0.0 : value
        let sign = normalized >= 0 ? "+" : "−"
        return sign + twoDecimalGrouped.format(abs(normalized)) + "%"
    }

    /// Axis label for candle prices (with TradingView-style thousand separators).
    static func axisPrice(_ value: Double, symbol: MarketSymbol) -> String {
        if symbol.isIranStock || (symbol.isRialOrToman && abs(value) >= 10) {
            return integerStyle.format(value)
        }
        if symbol.isMarketCapIndex {
            return value >= 1000
                ? trimTrailingDecimalZeros(String(format: "%.2f", value / 1000)) + "T"
                : trimTrailingDecimalZeros(String(format: "%.1f", value)) + "B"
        }
        if symbol.isDominanceIndex { return trimTrailingDecimalZeros(String(format: "%.2f", value)) + "%" }
        let a = abs(value)
        if a == 0 { return "0" }
        if a >= 1000 {
            return abs(value - value.rounded()) < 0.05 ? integerStyle.format(value) : upToOneDecimalGrouped.format(value)
        }
        if a >= 100 { return upToTwoDecimalGrouped.format(value) }
        if a >= 1 { return upToThreeDecimalGrouped.format(value) }
        if a >= 0.01 { return trimTrailingDecimalZeros(String(format: "%.4f", value)) }
        if a >= 0.0001 { return trimTrailingDecimalZeros(String(format: "%.5f", value)) }
        return a > 0 && a < 0.000001 ? String(format: "%.4g", value) : trimTrailingDecimalZeros(String(format: "%.7f", value))
    }

    /// Compact volume label (e.g. 1.2B, 45.3M, 12.4K).
    static func compactVolume(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "—" }
        if value >= 1_000_000_000 { return String(format: "%.2fB", value / 1_000_000_000) }
        if value >= 1_000_000 { return String(format: "%.2fM", value / 1_000_000) }
        if value >= 1_000 { return String(format: "%.1fK", value / 1_000) }
        return String(format: "%.0f", value)
    }
}

// MARK: - Section & Watchlist Tag Models

nonisolated enum MarketSectionKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case market
    case buy
    case nobitex

    var id: String { rawValue }

    var title: String {
        switch self {
        case .market: return "MARKET"
        case .buy: return "BUY"
        case .nobitex: return "NOBITEX"
        }
    }
}

nonisolated struct MarketWatchlist: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var title: String
    var symbolIDs: [String]
    var colorHex: String
}

// MARK: - News & Detail Content

nonisolated struct MarketNewsItem: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let headline: String
    let source: String
    let publishedAt: Date
    let url: URL?
}

nonisolated struct MarketDetailContent: Codable, Hashable, Sendable {
    let symbolID: String
    let news: [MarketNewsItem]
    let overview: String
    let ideas: [String]
    let minds: [String]
}
