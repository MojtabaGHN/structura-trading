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
    let activeSignals: [OteSignal]
    let symbolTrades: [ConfirmedTrade]
    let onOpenSignalChart: ((OteSignal) -> Void)?

    @State private var isFullscreen = false
    @State private var isChartInteracting = false
    @ObservedObject private var alertStore = PriceAlertStore.shared
    @State private var showAlertsSheet = false

    init(symbol: MarketSymbol,
         service: MarketDataService? = nil,
         switcherSymbols: [MarketSymbol] = [],
         onSwitchSymbol: ((MarketSymbol) -> Void)? = nil,
         onOpenFullscreenChart: ((MarketSymbol, MarketTimeRange) -> Void)? = nil,
         onTrade: ((MarketSymbol) -> Void)? = nil,
         activeSignals: [OteSignal] = [],
         symbolTrades: [ConfirmedTrade] = [],
         onOpenSignalChart: ((OteSignal) -> Void)? = nil) {
        _vm = StateObject(wrappedValue: SymbolDetailViewModel(symbol: symbol, service: service))
        self.switcherSymbols = switcherSymbols
        self.onSwitchSymbol = onSwitchSymbol
        self.onOpenFullscreenChart = onOpenFullscreenChart
        self.onTrade = onTrade
        self.activeSignals = activeSignals
        self.symbolTrades = symbolTrades
        self.onOpenSignalChart = onOpenSignalChart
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
        .sensoryFeedback(.selection, trigger: vm.range)
        .sensoryFeedback(.selection, trigger: vm.activeTab)
        .environment(\.layoutDirection, .rightToLeft)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { vm.onAppear() }
        .onDisappear { vm.onDisappear() }
        .fullScreenCover(isPresented: $isFullscreen) {
            MarketFullscreenChartScreen(symbol: vm.symbol, range: vm.range, chart: vm.chart, onRetry: { vm.retry() })
        }
        .sheet(isPresented: $showAlertsSheet) {
            SymbolPriceAlertsSheet(symbol: vm.symbol, currentPrice: vm.quoteCell.quote?.price)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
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

            HStack(spacing: 10) {
                WatchlistAssetLogoView(symbolID: vm.symbol.id, category: vm.symbol.assetClass.catalogCategory, size: 30)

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
                        HStack(spacing: 5) {
                            Text(vm.symbol.isIranStock ? vm.symbol.ticker : vm.symbol.name)
                                .font(.marketText(18, weight: .bold))
                                .foregroundStyle(MarketTheme.text)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(MarketTheme.secondaryText)
                        }
                    }
                    Text("\(vm.symbol.ticker) · \(vm.symbol.exchange)")
                        .font(.marketText(12, weight: .medium))
                        .foregroundStyle(MarketTheme.secondaryText)
                        .lineLimit(1)
                }
            }
            .environment(\.layoutDirection, vm.symbol.isIranStock ? .rightToLeft : .leftToRight)

            Spacer()

            let hasActiveAlerts = !alertStore.activeAlerts(for: vm.symbol.id).isEmpty
            Button {
                showAlertsSheet = true
            } label: {
                Image(systemName: hasActiveAlerts ? "bell.badge.fill" : "bell")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(hasActiveAlerts ? MarketTheme.accent : MarketTheme.text)
                    .frame(width: 34, height: 34)
            }
            .accessibilityLabel("هشدار قیمت محلی (بدون ارسال تلگرام)")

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
                        .font(.marketText(13.5, weight: selected ? .semibold : .medium))
                        .environment(\.layoutDirection, .leftToRight)
                        .foregroundStyle(selected ? MarketTheme.text : MarketTheme.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(selected ? MarketTheme.chip : Color.clear, in: RoundedRectangle(cornerRadius: 8))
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
                .font(.marketText(16.5, weight: .bold))
                .foregroundStyle(MarketTheme.ctaText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(MarketTheme.cta, in: Capsule())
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
                        HStack(spacing: 4) {
                            Text(tab.title)
                                .font(.marketText(15, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? MarketTheme.text : MarketTheme.secondaryText)
                            if tab == .signals && !activeSignals.isEmpty {
                                Text("\(activeSignals.count)")
                                    .font(.marketPrice(10, weight: .bold))
                                    .foregroundStyle(MarketTheme.bullish)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(MarketTheme.bullish.opacity(0.14), in: Capsule())
                            }
                        }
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
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    infoRow("نماد", vm.symbol.ticker)
                    infoRow("نام", vm.symbol.isIranStock ? vm.symbol.faName : (vm.symbol.faName.isEmpty ? vm.symbol.name : "\(vm.symbol.name) · \(vm.symbol.faName)"))
                    infoRow("بورس / منبع", vm.symbol.exchangeLocalizedName)
                    infoRow("واحد", unitLabel)
                }
                SymbolStatsSectionView(chart: vm.chart, symbol: vm.symbol, compact: true)
            }
        case .signals:
            if activeSignals.isEmpty {
                emptyTabState(icon: "waveform.path.ecg", text: "سیگنال فعال OTE برای این نماد ثبت نشده است.")
            } else {
                VStack(spacing: 8) {
                    ForEach(activeSignals) { sig in
                        Button {
                            onOpenSignalChart?(sig)
                        } label: {
                            signalCard(sig)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        case .journal:
            journalTabContent
        }
    }

    private func signalCard(_ sig: OteSignal) -> some View {
        let isLong = sig.direction == "long"
        let tint = isLong ? MarketTheme.bullish : MarketTheme.bearish
        return HStack(spacing: 10) {
            Image(systemName: isLong ? "arrow.up.right.circle.fill" : "arrow.down.right.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(sig.label)
                        .font(.marketText(13, weight: .semibold))
                        .foregroundStyle(MarketTheme.text)
                    Text(sig.tfLabel)
                        .font(.marketPrice(10.5, weight: .semibold))
                        .foregroundStyle(MarketTheme.secondaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(MarketTheme.chip, in: Capsule())
                }
                Text(isLong ? "جهت: خرید (Long)" : "جهت: فروش (Short)")
                    .font(.marketText(11.5))
                    .foregroundStyle(MarketTheme.secondaryText)
            }
            Spacer()
            if let price = sig.priceFormatted {
                Text(price)
                    .font(.marketPrice(12.5, weight: .semibold))
                    .foregroundStyle(MarketTheme.text)
            }
            Image(systemName: "chevron.left")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(MarketTheme.tertiaryText)
        }
        .padding(10)
        .background(MarketTheme.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var journalTabContent: some View {
        if symbolTrades.isEmpty && activeSignals.isEmpty {
            emptyTabState(icon: "list.clipboard", text: "هنوز سیگنال یا نتیجهٔ ثبت‌شده‌ای برای این نماد وجود ندارد.")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if !activeSignals.isEmpty {
                    sectionCaption("سیگنال فعال")
                    ForEach(activeSignals.prefix(3)) { sig in
                        Button {
                            onOpenSignalChart?(sig)
                        } label: {
                            signalCard(sig)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if symbolTrades.isEmpty {
                    Text("نتیجه‌ای از این نماد در فوروارد تست ثبت نشده است.")
                        .font(.marketText(12.5))
                        .foregroundStyle(MarketTheme.secondaryText)
                        .padding(.vertical, 2)
                } else {
                    let wins = symbolTrades.filter { $0.serverStatus != "unresolved" && $0.status == .target }
                    let stops = symbolTrades.filter { $0.serverStatus != "unresolved" && $0.status == .stop }
                    let closed = wins.count + stops.count
                    let netR = wins.reduce(0.0) { $0 + $1.rrRatio } - Double(stops.count)
                    let wr = closed > 0 ? "\(Int((Double(wins.count) / Double(closed) * 100).rounded()))٪" : "—"

                    sectionCaption("نتیجهٔ معاملات")
                    HStack(spacing: 10) {
                        summaryStat("معامله", "\(symbolTrades.count)")
                        summaryStat("وین‌ریت", wr)
                        summaryStat("مجموع R", "\(netR >= 0 ? "+" : "")\(netR.formatted(.number.precision(.fractionLength(1))))", color: netR >= 0 ? MarketTheme.bullish : MarketTheme.bearish)
                    }
                    .padding(.vertical, 2)

                    ForEach(symbolTrades.prefix(8)) { trade in
                        tradeRow(trade)
                    }
                }
            }
        }
    }

    private func sectionCaption(_ title: String) -> some View {
        Text(title)
            .font(.marketText(11, weight: .semibold))
            .foregroundStyle(MarketTheme.secondaryText)
    }

    private func summaryStat(_ title: String, _ value: String, color: Color = MarketTheme.text) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.marketText(10.5))
                .foregroundStyle(MarketTheme.secondaryText)
            Text(value)
                .font(.marketPrice(14, weight: .bold))
                .foregroundStyle(color)
                .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tradeRow(_ trade: ConfirmedTrade) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(trade.status == .target ? MarketTheme.bullish : (trade.status == .stop ? MarketTheme.bearish : MarketTheme.accent))
                .frame(width: 7, height: 7)
            Text(trade.label)
                .font(.marketText(12.5, weight: .medium))
                .foregroundStyle(MarketTheme.text)
                .lineLimit(1)
            Text(trade.tfLabel)
                .font(.marketPrice(10.5))
                .foregroundStyle(MarketTheme.tertiaryText)
            Spacer()
            Text(trade.status == .target ? "+\(trade.rrRatio.formatted(.number.precision(.fractionLength(1))))R" : (trade.status == .stop ? "−1.0R" : "باز"))
                .font(.marketPrice(12, weight: .semibold))
                .foregroundStyle(trade.status == .target ? MarketTheme.bullish : (trade.status == .stop ? MarketTheme.bearish : MarketTheme.accent))
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(MarketTheme.surface, in: RoundedRectangle(cornerRadius: 8))
    }

    private func emptyTabState(icon: String, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(MarketTheme.tertiaryText)
            Text(text)
                .font(.marketText(12.5))
                .foregroundStyle(MarketTheme.secondaryText)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(MarketTheme.surface, in: RoundedRectangle(cornerRadius: 10))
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
}

private struct SymbolStatsSectionView: View {
    @ObservedObject var chart: MarketDataService.ChartStore
    let symbol: MarketSymbol
    let compact: Bool

    var body: some View {
        if let stats = SymbolDetailViewModel.candleStats(from: chart.candles) {
            if compact {
                HStack(spacing: 12) {
                    compactStat("سقف بازه", MarketFormat.price(stats.high, symbol: symbol), MarketTheme.bullish)
                    compactStat("کف بازه", MarketFormat.price(stats.low, symbol: symbol), MarketTheme.bearish)
                    compactStat("تغییر بازه", MarketFormat.percent(stats.changePercent), stats.changePercent >= 0 ? MarketTheme.bullish : MarketTheme.bearish)
                }
                .padding(.top, 2)
            } else {
            VStack(alignment: .leading, spacing: 8) {
                if !compact {
                    HStack(spacing: 8) {
                        statCard("تغییر بازه", MarketFormat.percent(stats.changePercent), stats.changePercent >= 0 ? MarketTheme.bullish : MarketTheme.bearish)
                        statCard("نوسان میانگین", "\(stats.averageRangePercent.formatted(.number.precision(.fractionLength(2))))٪", MarketTheme.text)
                    }
                }
                HStack(spacing: 8) {
                    statCard("سقف بازه", MarketFormat.price(stats.high, symbol: symbol), MarketTheme.bullish)
                    statCard("کف بازه", MarketFormat.price(stats.low, symbol: symbol), MarketTheme.bearish)
                }
                if !compact {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("موقعیت قیمت در بازه")
                                .font(.marketText(11.5))
                                .foregroundStyle(MarketTheme.secondaryText)
                            Spacer()
                            Text("\(Int((stats.positionInRange * 100).rounded()))٪")
                                .font(.marketPrice(11.5, weight: .semibold))
                                .foregroundStyle(MarketTheme.text)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(MarketTheme.chip)
                                Capsule()
                                    .fill(MarketTheme.accent)
                                    .frame(width: max(8, geo.size.width * stats.positionInRange))
                            }
                        }
                        .frame(height: 6)
                        .environment(\.layoutDirection, .leftToRight)
                    }
                    .padding(10)
                    .background(MarketTheme.surface, in: RoundedRectangle(cornerRadius: 10))

                    HStack(spacing: 8) {
                        statCard("تعداد کندل", "\(stats.count)", MarketTheme.text)
                        if stats.averageVolume > 0 {
                            statCard("میانگین حجم", MarketFormat.compactVolume(stats.averageVolume), MarketTheme.text)
                        }
                    }
                }
            }
            }
        } else if !compact {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 14))
                    .foregroundStyle(MarketTheme.tertiaryText)
                Text("پس از دریافت کندل‌ها، آمار تکنیکال این بازه نمایش داده می‌شود.")
                    .font(.marketText(12.5))
                    .foregroundStyle(MarketTheme.secondaryText)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MarketTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func compactStat(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.marketText(10))
                .foregroundStyle(MarketTheme.secondaryText)
            Text(value)
                .font(.marketPrice(12.5, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statCard(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.marketText(10.5))
                .foregroundStyle(MarketTheme.secondaryText)
            Text(value)
                .font(.marketPrice(13.5, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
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
            priceAxisOnLeading: true,
            onExpand: onExpand,
            onInteractionChange: onInteractionChange
        )
        .frame(height: 330)
        // Keep LTR so candles flow left→right; overview places the price axis on the left like TradingView.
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
        VStack(alignment: .leading, spacing: 5) {
            if let quote = cell.quote {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(MarketFormat.price(quote.price, symbol: symbol))
                        .font(.marketPrice(36, weight: .bold))
                        .foregroundStyle(MarketTheme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .marketPriceFlash(token: cell.flashToken, direction: cell.lastTickDirection)
                    Text(symbol.unit)
                        .font(.marketText(14.5, weight: .semibold))
                        .foregroundStyle(MarketTheme.secondaryText)
                }
                .environment(\.layoutDirection, .leftToRight)

                VStack(alignment: .leading, spacing: 3) {
                    changeLine(delta: quote.change, percent: quote.changePercent, label: "امروز", primary: true)
                    if let allTime = allTimeChange, allTime.delta.isFinite, allTime.percent.isFinite {
                        changeLine(delta: allTime.delta, percent: allTime.percent, label: "کل تاریخچه", primary: false)
                    }
                }
            } else {
                Text("—")
                    .font(.marketPrice(36, weight: .bold))
                    .foregroundStyle(MarketTheme.tertiaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.layoutDirection, symbol.isIranStock ? .rightToLeft : .leftToRight)
    }

    private func changeLine(delta: Double, percent: Double, label: String, primary: Bool) -> some View {
        let positive = percent >= 0
        let color = positive ? MarketTheme.bullish : MarketTheme.bearish
        let numSize: CGFloat = primary ? 15 : 13.5
        let labelSize: CGFloat = primary ? 13 : 12.5
        return HStack(spacing: 6) {
            Text(MarketFormat.signed(delta, symbol: symbol))
                .font(.marketPrice(numSize, weight: primary ? .semibold : .medium))
                .foregroundStyle(color)
                .lineLimit(1)
                .environment(\.layoutDirection, .leftToRight)
            Text(MarketFormat.percent(percent))
                .font(.marketPrice(numSize, weight: primary ? .semibold : .medium))
                .foregroundStyle(color)
                .lineLimit(1)
                .environment(\.layoutDirection, .leftToRight)
            Text(label)
                .font(.marketText(labelSize, weight: .medium))
                .foregroundStyle(MarketTheme.secondaryText)
                .lineLimit(1)
        }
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
