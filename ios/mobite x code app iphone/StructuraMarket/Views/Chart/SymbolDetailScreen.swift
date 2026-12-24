import SwiftUI

// MARK: - Symbol Detail & Chart Screen

struct MarketSymbolDetailScreen: View {
    @StateObject private var vm: SymbolDetailViewModel
    @Environment(\.dismiss) private var dismiss
    let onOpenFullscreenChart: ((MarketSymbol, MarketTimeRange) -> Void)?
    let onTrade: ((MarketSymbol) -> Void)?
    /// Other symbols offered by the title dropdown (usually the watchlist).
    let switcherSymbols: [MarketSymbol]
    let onSwitchSymbol: ((MarketSymbol) -> Void)?

    @State private var isFullscreen = false
    @State private var isChartInteracting = false

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "fa_IR")
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    init(symbol: MarketSymbol,
         service: MarketDataService? = nil,
         switcherSymbols: [MarketSymbol] = [],
         onSwitchSymbol: ((MarketSymbol) -> Void)? = nil,
         onOpenFullscreenChart: ((MarketSymbol, MarketTimeRange) -> Void)? = nil,
         onTrade: ((MarketSymbol) -> Void)? = nil) {
        _vm = StateObject(wrappedValue: SymbolDetailViewModel(symbol: symbol, service: service))
        self.switcherSymbols = switcherSymbols
        self.onSwitchSymbol = onSwitchSymbol
        self.onOpenFullscreenChart = onOpenFullscreenChart
        self.onTrade = onTrade
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(MarketTheme.hairline)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PriceHeaderView(symbol: vm.symbol, cell: vm.quoteCell, allTimeChange: vm.allTimeChange)
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 10)

                    // Isolated observer for ChartStore so async candle loads ALWAYS repaint.
                    ChartSectionView(
                        chart: vm.chart,
                        symbol: vm.symbol,
                        range: vm.range,
                        onRetry: { vm.retry() },
                        onExpand: {
                            if let callback = onOpenFullscreenChart {
                                callback(vm.symbol, vm.range)
                            } else {
                                isFullscreen = true
                            }
                        },
                        onInteractionChange: { interacting in
                            isChartInteracting = interacting
                        }
                    )

                    timeframeBar
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .padding(.bottom, 10)

                    if onTrade != nil {
                        tradeButton
                            .padding(.horizontal, 16)
                            .padding(.bottom, 14)
                    }

                    detailTabs
                        .padding(.horizontal, 16)

                    Divider().overlay(MarketTheme.hairline)

                    tabContent
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .padding(.bottom, 24)
                }
            }
            .scrollDisabled(isChartInteracting)
        }
        .background(MarketTheme.canvas)
        .environment(\.layoutDirection, .rightToLeft)
        .preferredColorScheme(.light)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { vm.onAppear() }
        .onDisappear { vm.onDisappear() }
        .fullScreenCover(isPresented: $isFullscreen) {
            MarketFullscreenChartScreen(symbol: vm.symbol, range: vm.range, chart: vm.chart, onRetry: { vm.retry() })
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MarketTheme.text)
                    .frame(width: 34, height: 34)
            }
            .accessibilityLabel("بازگشت")

            VStack(alignment: .leading, spacing: 1) {
                Menu {
                    ForEach(switcherSymbols) { candidate in
                        Button {
                            guard candidate.id != vm.symbol.id else { return }
                            onSwitchSymbol?(candidate)
                        } label: {
                            if candidate.id == vm.symbol.id {
                                Label(candidate.id, systemImage: "checkmark")
                            } else {
                                Text(candidate.id)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(vm.symbol.ticker)
                            .font(.marketText(16, weight: .semibold))
                            .foregroundStyle(MarketTheme.text)
                            .environment(\.layoutDirection, vm.symbol.isIranStock ? .rightToLeft : .leftToRight)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(MarketTheme.secondaryText)
                    }
                }
                Text("\(vm.symbol.ticker) · \(vm.symbol.exchangeLocalizedName)")
                    .font(.marketText(11, weight: .medium))
                    .foregroundStyle(MarketTheme.secondaryText)
                    .lineLimit(1)
                    .environment(\.layoutDirection, .leftToRight)
            }

            Spacer()

            ShareMenuButton(symbol: vm.symbol, cell: vm.quoteCell)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    /// Persian label for the price unit.
    private var unitLabel: String {
        switch vm.symbol.unit.uppercased() {
        case "USDT": return "تتر (USDT)"
        case "USD": return "دلار (USD)"
        case "BTC": return "بیت‌کوین (BTC)"
        case "IRR": return "ریال"
        case "%": return "درصد"
        default: return vm.symbol.unit
        }
    }

    // MARK: Timeframes

    private var timeframeBar: some View {
        HStack(spacing: 2) {
            ForEach(MarketTimeRange.allCases) { range in
                let selected = vm.range == range
                Button {
                    vm.selectRange(range)
                } label: {
                    Text(range.displayTitle)
                        .font(.marketText(12.5, weight: selected ? .semibold : .regular))
                        .environment(\.layoutDirection, .leftToRight)
                        .foregroundStyle(selected ? MarketTheme.text : MarketTheme.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(selected ? MarketTheme.chip : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(MarketTheme.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Trade CTA

    private var tradeButton: some View {
        Button {
            onTrade?(vm.symbol)
        } label: {
            Text("معامله")
                .font(.marketText(16, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(MarketTheme.cta, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    // MARK: Detail tabs

    private var detailTabs: some View {
        HStack(spacing: 18) {
            ForEach(MarketDetailTab.allCases) { tab in
                let selected = vm.activeTab == tab
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { vm.activeTab = tab }
                } label: {
                    VStack(spacing: 5) {
                        Text(tab.title)
                            .font(.marketText(13.5, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? MarketTheme.text : MarketTheme.secondaryText)
                        Rectangle()
                            .fill(selected ? MarketTheme.text : Color.clear)
                            .frame(height: 2)
                    }
                    .fixedSize()
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch vm.activeTab {
        case .overview:
            VStack(alignment: .leading, spacing: 8) {
                infoRow("نماد", vm.symbol.ticker)
                infoRow("نام", vm.symbol.isIranStock ? vm.symbol.faName : (vm.symbol.faName.isEmpty ? vm.symbol.name : "\(vm.symbol.name) · \(vm.symbol.faName)"))
                infoRow("بورس / منبع", vm.symbol.exchangeLocalizedName)
                infoRow("واحد", unitLabel)
                Text(vm.content.overview)
                    .font(.marketText(12.5))
                    .foregroundStyle(MarketTheme.secondaryText)
                    .padding(.top, 4)
            }
        case .news:
            VStack(alignment: .leading, spacing: 12) {
                previewBadge
                ForEach(vm.content.news) { item in
                    newsRow(item)
                }
            }
        case .minds:
            VStack(alignment: .leading, spacing: 10) {
                previewBadge
                ForEach(Array(vm.content.minds.enumerated()), id: \.offset) { _, line in
                    textCard(line, icon: "bubble.left.and.bubble.right")
                }
            }
        case .ideas:
            VStack(alignment: .leading, spacing: 10) {
                previewBadge
                ForEach(Array(vm.content.ideas.enumerated()), id: \.offset) { _, line in
                    textCard(line, icon: "lightbulb")
                }
            }
        }
    }

    private var previewBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
            Text("محتوای نمونه تا زمان اتصال به سرویس اخبار زنده")
                .font(.marketText(11, weight: .medium))
        }
        .foregroundStyle(MarketTheme.tertiaryText)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.marketText(12.5))
                .foregroundStyle(MarketTheme.secondaryText)
            Spacer()
            Text(value)
                .font(.marketText(12.5, weight: .medium))
                .foregroundStyle(MarketTheme.text)
        }
    }

    private func newsRow(_ item: MarketNewsItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(item.source)
                    .font(.marketText(11, weight: .semibold))
                    .foregroundStyle(MarketTheme.secondaryText)
                Text("·")
                    .foregroundStyle(MarketTheme.tertiaryText)
                Text(Self.relativeFormatter.localizedString(for: item.publishedAt, relativeTo: Date()))
                    .font(.marketPrice(11))
                    .foregroundStyle(MarketTheme.tertiaryText)
            }
            Text(item.headline)
                .font(.marketText(13.5, weight: .medium))
                .foregroundStyle(MarketTheme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private func textCard(_ line: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(MarketTheme.accent)
                .padding(.top, 1)
            Text(line)
                .font(.marketText(13))
                .foregroundStyle(MarketTheme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(MarketTheme.surface, in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Isolated Chart Section (observes ChartStore only)

private struct ChartSectionView: View {
    @ObservedObject var chart: MarketDataService.ChartStore
    let symbol: MarketSymbol
    let range: MarketTimeRange
    let onRetry: () -> Void
    let onExpand: () -> Void
    let onInteractionChange: (Bool) -> Void

    var body: some View {
        MarketCandleChartView(
            candles: chart.candles,
            symbol: symbol,
            isLoading: chart.isTransitioning || chart.isLoading,
            resetKey: "\(symbol.id)|\(range.rawValue)",
            initialVisibleBars: range.fetchLimit,
            onExpand: onExpand,
            onInteractionChange: onInteractionChange
        )
        .frame(height: 300)
        // Keep LTR so the price axis stays on the right and expand stays bottom-right.
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 4)
        .overlay(alignment: .center) {
            if let error = chart.errorMessage, !chart.isLoading {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.marketText(12))
                        .foregroundStyle(MarketTheme.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                    Button("تلاش دوباره", action: onRetry)
                        .font(.marketText(13, weight: .semibold))
                        .foregroundStyle(MarketTheme.accent)
                }
            }
        }
    }
}

// MARK: - Isolated Share Menu (observes quoteCell for fresh share price)

private struct ShareMenuButton: View {
    let symbol: MarketSymbol
    @ObservedObject var cell: MarketDataService.SymbolQuoteCell

    private var shareText: String {
        if let quote = cell.quote {
            return "\(symbol.id) \(MarketFormat.price(quote.price, symbol: symbol)) (\(MarketFormat.percent(quote.changePercent)))"
        }
        return symbol.id
    }

    var body: some View {
        Menu {
            ShareLink(item: shareText) {
                Label("اشتراک‌گذاری", systemImage: "square.and.arrow.up")
            }
            Button {
                UIPasteboard.general.string = shareText
            } label: {
                Label("کپی قیمت", systemImage: "doc.on.doc")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(MarketTheme.text)
                .frame(width: 34, height: 34)
        }
        .accessibilityLabel("بیشتر")
    }
}

// MARK: - Isolated Price Header

private struct PriceHeaderView: View {
    let symbol: MarketSymbol
    @ObservedObject var cell: MarketDataService.SymbolQuoteCell
    let allTimeChange: (delta: Double, percent: Double)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let quote = cell.quote {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(MarketFormat.price(quote.price, symbol: symbol))
                        .font(.marketPrice(30, weight: .bold))
                        .foregroundStyle(MarketTheme.text)
                        .marketPriceFlash(token: cell.flashToken, direction: cell.lastTickDirection)
                    Text(symbol.unit)
                        .font(.marketText(12, weight: .semibold))
                        .foregroundStyle(MarketTheme.secondaryText)
                }
                .environment(\.layoutDirection, .leftToRight)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        deltaPill(title: "امروز", delta: quote.change, percent: quote.changePercent)
                        if let allTime = allTimeChange, allTime.delta.isFinite, allTime.percent.isFinite {
                            deltaPill(title: "کل تاریخچه", delta: allTime.delta, percent: allTime.percent)
                        }
                    }
                }
            } else {
                Text("—")
                    .font(.marketPrice(30, weight: .bold))
                    .foregroundStyle(MarketTheme.tertiaryText)
            }
        }
    }

    private func deltaPill(title: String, delta: Double, percent: Double) -> some View {
        let positive = percent >= 0
        let color = positive ? MarketTheme.bullish : MarketTheme.bearish
        return HStack(spacing: 4) {
            Text(title)
                .font(.marketText(11, weight: .medium))
                .foregroundStyle(MarketTheme.secondaryText)
            Text("\(MarketFormat.signed(delta, symbol: symbol)) (\(MarketFormat.percent(percent)))")
                .font(.marketPrice(11.5, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .environment(\.layoutDirection, .leftToRight)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.10), in: Capsule())
    }
}

// MARK: - Fullscreen chart

struct MarketFullscreenChartScreen: View {
    let symbol: MarketSymbol
    let range: MarketTimeRange
    @ObservedObject var chart: MarketDataService.ChartStore
    var onRetry: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MarketTheme.text)
                        .frame(width: 36, height: 36)
                }
                Text("\(symbol.id) · \(range.displayTitle)")
                    .font(.marketText(15, weight: .semibold))
                    .foregroundStyle(MarketTheme.text)
                    .environment(\.layoutDirection, .leftToRight)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            Divider().overlay(MarketTheme.hairline)
            MarketCandleChartView(
                candles: chart.candles,
                symbol: symbol,
                isLoading: chart.isTransitioning || chart.isLoading,
                initialVisibleBars: range.fetchLimit
            )
            .environment(\.layoutDirection, .leftToRight)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(6)
            .overlay {
                if let error = chart.errorMessage, !chart.isLoading, chart.candles.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.marketText(12))
                            .foregroundStyle(MarketTheme.secondaryText)
                        if let onRetry {
                            Button("تلاش دوباره", action: onRetry)
                                .font(.marketText(13, weight: .semibold))
                                .foregroundStyle(MarketTheme.accent)
                        }
                    }
                }
            }
        }
        .background(MarketTheme.canvas)
        .environment(\.layoutDirection, .rightToLeft)
        .preferredColorScheme(.light)
    }
}

// MARK: - Offline Preview (MockReplayMarketProvider, no network)

#Preview("Symbol Detail · Mock") {
    NavigationStack {
        MarketSymbolDetailScreen(
            symbol: MarketSymbol.resolve("BTCUSDT"),
            service: MarketDataService(provider: MockReplayMarketProvider()),
            switcherSymbols: [MarketSymbol.resolve("BTCUSDT"), MarketSymbol.resolve("SOLUSDT")]
        )
    }
    .preferredColorScheme(.light)
}
