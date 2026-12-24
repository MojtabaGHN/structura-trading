import Foundation
import Combine
import SwiftUI

/// Content tabs under the chart.
nonisolated enum MarketDetailTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case news = "News"
    case minds = "Minds"
    case ideas = "Ideas"
    var id: String { rawValue }

    /// Persian tab title shown in the detail screen.
    var title: String {
        switch self {
        case .overview: return "نمای کلی"
        case .news: return "اخبار"
        case .minds: return "دیدگاه‌ها"
        case .ideas: return "ایده‌ها"
        }
    }
}

@MainActor
final class SymbolDetailViewModel: ObservableObject {
    let symbol: MarketSymbol
    let service: MarketDataService

    @Published var range: MarketTimeRange = .oneMonth
    @Published var activeTab: MarketDetailTab = .overview
    @Published var allTimeChange: (delta: Double, percent: Double)?
    @Published var content: MarketDetailContent

    private var allTimeTask: Task<Void, Never>?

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
        Task { await service.hydrateQuoteIfNeeded(symbol: symbol.id) }
        loadRange(.oneMonth)
        loadAllTimeChange()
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

    /// Compute "all time" % change from the earliest available daily candle to now.
    private func loadAllTimeChange() {
        allTimeTask?.cancel()
        let symbol = self.symbol
        let provider = service.provider
        allTimeTask = Task { [weak self] in
            // limit 0 requests the provider's full available daily history.
            guard let candles = try? await provider.fetchCandles(symbol: symbol.id, interval: "1d", limit: 0),
                  let first = candles.first, let last = candles.last, first.open > 0 else { return }
            if Task.isCancelled { return }
            let delta = last.close - first.open
            let pct = delta / first.open * 100
            self?.allTimeChange = (delta: delta, percent: pct)
        }
    }

    // MARK: Static editorial content
    //
    // The backend does not expose symbol news yet. This deterministic content is
    // clearly labeled as preview copy and can be swapped by a real news endpoint
    // via `MarketDataProvider` (see README in this folder).

    static func fallbackContent(for symbol: MarketSymbol) -> MarketDetailContent {
        let now = Date()
        let displayName = symbol.isIranStock ? symbol.faName : (symbol.faName.isEmpty ? symbol.name : symbol.faName)
        let news: [MarketNewsItem] = [
            MarketNewsItem(id: "n1",
                           headline: "ساختار بازار \(displayName) بالای حمایت کلیدی سازنده باقی مانده است",
                           source: "تحلیل ساختار", publishedAt: now.addingTimeInterval(-18 * 60), url: nil),
            MarketNewsItem(id: "n2",
                           headline: "معامله‌گران نواحی نقدینگی \(symbol.ticker) را تا پایان جلسه زیر نظر دارند",
                           source: "خبر بازار", publishedAt: now.addingTimeInterval(-2 * 3600), url: nil),
            MarketNewsItem(id: "n3",
                           headline: "پروفایل حجمی نشان‌دهندهٔ تجمیع در اصلاح‌های \(symbol.ticker) است",
                           source: "تحلیل جریان سفارش", publishedAt: now.addingTimeInterval(-5 * 3600), url: nil)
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
