import Foundation
import Combine
import SwiftUI

/// Content tabs under the chart.
nonisolated enum MarketDetailTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case signals = "Signals"
    case journal = "Journal"
    var id: String { rawValue }

    /// Persian tab title shown in the detail screen.
    var title: String {
        switch self {
        case .overview: return "نمای کلی"
        case .signals: return "سیگنال‌ها"
        case .journal: return "ژورنال"
        }
    }
}

nonisolated struct SymbolCandleStats: Sendable {
    let high: Double
    let low: Double
    let averageRangePercent: Double
    let averageVolume: Double
    let changePercent: Double
    let positionInRange: Double
    let count: Int
}

@MainActor
final class SymbolDetailViewModel: ObservableObject {
    let symbol: MarketSymbol
    let service: MarketDataService

    @Published var range: MarketTimeRange = .oneDay
    @Published var activeTab: MarketDetailTab = .overview
    @Published var allTimeChange: (delta: Double, percent: Double)?
    @Published var content: MarketDetailContent

    private var allTimeTask: Task<Void, Never>?
    private var hydrationTask: Task<Void, Never>?
    private var reconnectObserver: AnyCancellable?
    private var hasAppeared = false

    init(symbol: MarketSymbol, service: MarketDataService? = nil) {
        let service = service ?? .shared
        self.symbol = symbol
        self.service = service
        self.content = Self.fallbackContent(for: symbol)
    }

    var quoteCell: MarketDataService.SymbolQuoteCell {
        service.cell(for: symbol.id)
    }

    var chart: MarketDataService.ChartStore { service.chart }

    /// Start chart loading + quote hydration + all-time change computation.
    func onAppear() {
        service.subscribe(symbols: [symbol.id])
        hydrationTask?.cancel()
        hydrationTask = Task { [weak self] in
            guard let self else { return }
            await self.service.hydrateQuoteIfNeeded(symbol: self.symbol.id)
        }
        loadRange(hasAppeared ? range : .oneDay)
        hasAppeared = true
        if allTimeChange == nil {
            loadAllTimeChange()
        }
        reconnectObserver?.cancel()
        reconnectObserver = NotificationCenter.default.publisher(for: .marketNetworkDidReconnect)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                Task { await self.service.hydrateQuoteIfNeeded(symbol: self.symbol.id) }
                if self.chart.candles.isEmpty || self.chart.errorMessage != nil {
                    self.retry()
                }
                if self.allTimeChange == nil {
                    self.loadAllTimeChange()
                }
            }
    }

    func onDisappear() {
        reconnectObserver?.cancel()
        reconnectObserver = nil
        allTimeTask?.cancel()
        allTimeTask = nil
        hydrationTask?.cancel()
        hydrationTask = nil
    }

    func selectRange(_ newRange: MarketTimeRange) {
        guard newRange != range else { return }
        range = newRange
        service.loadChart(symbol: symbol.id, range: newRange)
    }

    func loadRange(_ newRange: MarketTimeRange) {
        range = newRange
        service.loadChart(symbol: symbol.id, range: newRange)
    }

    func retry() {
        service.reloadChart(symbol: symbol.id, range: range)
    }

    /// Compute "all time" % change from the shared full-history daily cache.
    /// Delayed briefly so the main chart request always finishes first.
    private func loadAllTimeChange() {
        allTimeTask?.cancel()
        let symbolID = self.symbol.id
        allTimeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled,
                  let self,
                  let candles = await self.service.loadFullDailyHistory(symbol: symbolID),
                  !Task.isCancelled,
                  let first = candles.first, let last = candles.last, first.open > 0 else { return }
            let delta = last.close - first.open
            let pct = delta / first.open * 100
            guard delta.isFinite, pct.isFinite else { return }
            self.allTimeChange = (delta: delta, percent: pct)
        }
    }

    nonisolated static func candleStats(from candles: [MarketCandle]) -> SymbolCandleStats? {
        guard candles.count >= 2, let first = candles.first, let last = candles.last else { return nil }
        var high = -Double.infinity
        var low = Double.infinity
        var rangePctSum = 0.0
        var volumeSum = 0.0
        var validRanges = 0
        for c in candles {
            if c.high > high { high = c.high }
            if c.low < low { low = c.low }
            if c.low > 0 {
                rangePctSum += (c.high - c.low) / c.low * 100
                validRanges += 1
            }
            if let v = c.volume, v.isFinite && v > 0 {
                volumeSum += v
            }
        }
        guard high.isFinite, low.isFinite, high >= low else { return nil }
        let span = high - low
        let pos = span > 0 ? min(max((last.close - low) / span, 0), 1) : 0.5
        let changePct = first.open > 0 ? (last.close - first.open) / first.open * 100 : 0
        let avgRange = validRanges > 0 ? rangePctSum / Double(validRanges) : 0
        let avgVol = volumeSum / Double(candles.count)
        return SymbolCandleStats(
            high: high,
            low: low,
            averageRangePercent: avgRange,
            averageVolume: avgVol,
            changePercent: changePct,
            positionInRange: pos,
            count: candles.count
        )
    }

    // MARK: Static editorial content (preview copy until a news endpoint is wired)

    static func fallbackContent(for symbol: MarketSymbol) -> MarketDetailContent {
        let now = Date()
        let displayName = symbol.isIranStock ? symbol.faName : (symbol.faName.isEmpty ? symbol.name : symbol.faName)
        let news: [MarketNewsItem] = [
            MarketNewsItem(id: "n1",
                           headline: "ساختار بازار \(displayName) بالای حمایت کلیدی سازنده باقی مانده است",
                           source: "تحلیل ساختار (پیش‌نمایش)", publishedAt: now.addingTimeInterval(-18 * 60), url: nil),
            MarketNewsItem(id: "n2",
                           headline: "معامله‌گران نواحی نقدینگی \(symbol.ticker) را تا پایان جلسه زیر نظر دارند",
                           source: "خبر بازار (پیش‌نمایش)", publishedAt: now.addingTimeInterval(-2 * 3600), url: nil),
            MarketNewsItem(id: "n3",
                           headline: "پروفایل حجمی نشان‌دهندهٔ تجمیع در اصلاح‌های \(symbol.ticker) است",
                           source: "تحلیل جریان سفارش (پیش‌نمایش)", publishedAt: now.addingTimeInterval(-5 * 3600), url: nil)
        ]
        let overview = "\(displayName) (\(symbol.ticker)) در \(symbol.exchangeLocalizedName) معامله می‌شود. نمای کلی، کنش قیمتی بازهٔ انتخاب‌شده، مومنتوم و سطوح کلیدی را از موتور بازار ساختارا نمایش می‌دهد."
        return MarketDetailContent(
            symbolID: symbol.id,
            news: news,
            overview: overview,
            ideas: [
                "پیش از افزایش موقعیت، منتظر بازآزمایی کف بازه بمانید.",
                "حد ابطال، زیر آخرین سقف/کف نوسانی در تایم‌فریم روزانه قرار دارد."
            ],
            minds: [
                "معامله‌گران مومنتومی \(symbol.ticker) را برای ادامهٔ روند زیر نظر دارند.",
                "معامله‌گران نوسانی تأیید بسته‌شدن کندل روزانه را ترجیح می‌دهند."
            ]
        )
    }
}
