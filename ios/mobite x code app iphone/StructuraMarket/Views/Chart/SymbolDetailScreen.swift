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

                    chartSection
                        .padding(.horizontal, 0)

                    timeframeBar
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .padding(.bottom, 10)

                    tradeButton
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)

                    detailTabs
                        .padding(.horizontal, 16)

                    Divider().overlay(MarketTheme.hairline)

                    tabContent
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .padding(.bottom, 24)
                }
            }
        }
        .background(MarketTheme.canvas)
        .environment(\.layoutDirection, .rightToLeft)
        .preferredColorScheme(.light)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { vm.onAppear() }
        .fullScreenCover(isPresented: $isFullscreen) {
            MarketFullscreenChartScreen(symbol: vm.symbol, range: vm.range, candles: vm.chart.candles)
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
                        Text(vm.symbol.id)
                            .font(.marketText(16, weight: .semibold))
                            .foregroundStyle(MarketTheme.text)
                            .environment(\.layoutDirection, .leftToRight)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(MarketTheme.secondaryText)
                    }
                }
                Text("\(vm.symbol.id) · \(vm.symbol.exchangeLocalizedName)")
                    .font(.marketText(11, weight: .medium))
                    .foregroundStyle(MarketTheme.secondaryText)
                    .lineLimit(1)
                    .environment(\.layoutDirection, .leftToRight)
            }

            Spacer()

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
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var shareText: String {
        if let quote = vm.quoteCell.quote {
            return "\(vm.symbol.id) \(MarketFormat.price(quote.price, symbol: vm.symbol)) (\(MarketFormat.percent(quote.changePercent)))"
        }
        return vm.symbol.id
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

    // MARK: Chart

    private var chartSection: some View {
        MarketCandleChartView(
            candles: vm.chart.candles,
            symbol: vm.symbol,
            isLoading: vm.chart.isTransitioning || vm.chart.isLoading,
            resetKey: "\(vm.symbol.id)|\(vm.range.rawValue)",
            onExpand: {
                if let callback = onOpenFullscreenChart {
                    callback(vm.symbol, vm.range)
                } else {
                    isFullscreen = true
                }
            }
        )
        .frame(height: 300)
        // The chart keeps LTR layout so the price axis stays on the right and the
        // expand control stays bottom-right, as in TradingView.
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 4)
        .overlay(alignment: .center) {
            if let error = vm.chart.errorMessage, !vm.chart.isLoading {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.marketText(12))
                        .foregroundStyle(MarketTheme.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                    Button("تلاش دوباره") { vm.retry() }
                        .font(.marketText(13, weight: .semibold))
                        .foregroundStyle(MarketTheme.accent)
                }
            }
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
                ForEach(vm.content.news) { item in
                    newsRow(item)
                }
            }
        case .minds:
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(vm.content.minds.enumerated()), id: \.offset) { _, line in
                    textCard(line, icon: "bubble.left.and.bubble.right")
                }
            }
        case .ideas:
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(vm.content.ideas.enumerated()), id: \.offset) { _, line in
                    textCard(line, icon: "lightbulb")
                }
            }
        }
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
                Text(relativeTime(item.publishedAt))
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

    private func relativeTime(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "fa_IR")
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - Isolated Price Header

/// Subscribes to the quote cell only, so ticks update the header without
/// invalidating the chart or the rest of the detail screen.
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
                HStack(spacing: 6) {
                    deltaPill(title: "امروز", delta: quote.change, percent: quote.changePercent)
                    if let allTime = allTimeChange, allTime.percent.isFinite {
                        deltaPill(title: "کل تاریخچه", delta: allTime.delta, percent: allTime.percent)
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
                .monospacedDigit()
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
    let candles: [MarketCandle]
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
            MarketCandleChartView(candles: candles, symbol: symbol, isLoading: candles.isEmpty)
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(6)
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
