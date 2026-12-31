import SwiftUI
import UIKit

// MARK: - Native Interactive Pop Gesture Enabler (safe with hidden nav bar)

private struct InteractivePopGestureEnabler: UIViewControllerRepresentable {
    var isEnabled: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> Controller {
        let vc = Controller()
        vc.coordinator = context.coordinator
        vc.gestureEnabled = isEnabled
        return vc
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {
        uiViewController.gestureEnabled = isEnabled
        uiViewController.applyPopGesture()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var navigationController: UINavigationController?

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let nav = navigationController else { return false }
            return nav.viewControllers.count > 1
        }
    }

    final class Controller: UIViewController {
        weak var coordinator: Coordinator?
        var gestureEnabled: Bool = true

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applyPopGesture()
        }

        func applyPopGesture() {
            guard let nav = navigationController,
                  let pop = nav.interactivePopGestureRecognizer else { return }
            coordinator?.navigationController = nav
            pop.delegate = coordinator
            pop.isEnabled = gestureEnabled && nav.viewControllers.count > 1
        }
    }
}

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
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 16)
                                .onEnded { value in
                                    if value.translation.height > 44,
                                       value.translation.height > abs(value.translation.width) * 1.25 {
                                        dismiss()
                                        return
                                    }
                                    guard abs(value.translation.width) > abs(value.translation.height) * 1.3,
                                          abs(value.translation.width) > 45 else { return }
                                    let delta = value.translation.width < 0 ? 1 : -1
                                    if let next = adjacentSymbol(delta: delta) {
                                        onSwitchSymbol?(next)
                                    }
                                }
                        )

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
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 18)
                                .onEnded { value in
                                    guard !isChartInteracting,
                                          value.translation.height > 44,
                                          value.translation.height > abs(value.translation.width) * 1.25 else { return }
                                    dismiss()
                                }
                        )

                    if onTrade != nil {
                        tradeButton
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                    }

                    if !activeSignals.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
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
                        .padding(.horizontal, 16)
                        .padding(.bottom, 20)
                    }
                }
            }
            .scrollDisabled(isChartInteracting)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 28)
                .onEnded { value in
                    guard !isChartInteracting,
                          value.translation.height > 65,
                          value.translation.height > abs(value.translation.width) * 1.4 else { return }
                    dismiss()
                }
        )
        .background(MarketTheme.canvas)
        .background(InteractivePopGestureEnabler(isEnabled: !isChartInteracting))
        .sensoryFeedback(.selection, trigger: vm.range)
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

    private func adjacentSymbol(delta: Int) -> MarketSymbol? {
        guard switcherSymbols.count > 1,
              let idx = switcherSymbols.firstIndex(where: { $0.id == vm.symbol.id }) else { return nil }
        let nextIdx = (idx + delta + switcherSymbols.count) % switcherSymbols.count
        let target = switcherSymbols[nextIdx]
        return target.id == vm.symbol.id ? nil : target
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

            if switcherSymbols.count > 1 {
                HStack(spacing: 2) {
                    Button {
                        if let prev = adjacentSymbol(delta: -1) { onSwitchSymbol?(prev) }
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(MarketTheme.secondaryText)
                            .frame(width: 36, height: 42)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("نماد قبلی")

                    Button {
                        if let next = adjacentSymbol(delta: 1) { onSwitchSymbol?(next) }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(MarketTheme.secondaryText)
                            .frame(width: 36, height: 42)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("نماد بعدی")
                }
            }

            SymbolDetailAlertBellButton(symbolID: vm.symbol.id) {
                showAlertsSheet = true
            }

            ShareMenuButton(symbol: vm.symbol, cell: vm.quoteCell)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 18)
                .onEnded { value in
                    guard value.translation.height > 44,
                          abs(value.translation.height) > abs(value.translation.width) * 1.25 else { return }
                    dismiss()
                }
        )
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

    private func signalCard(_ sig: OteSignal) -> some View {
        let isLong = sig.isBuy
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

    private func sectionCaption(_ title: String) -> some View {
        Text(title)
            .font(.marketText(11, weight: .semibold))
            .foregroundStyle(MarketTheme.secondaryText)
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
            candles: chart.loadedKey == MarketDataService.chartKey(symbol: symbol.id, range: range) ? chart.candles : [],
            symbol: symbol,
            isLoading: chart.isTransitioning || chart.isLoading,
            resetKey: "\(symbol.id)|\(range.rawValue)",
            initialVisibleBars: range.fetchLimit,
            priceAxisOnLeading: false,
            onExpand: onExpand,
            onInteractionChange: onInteractionChange
        )
        .frame(height: 330)
        // Keep LTR so candles flow left→right; keep the price scale on the right in both chart sizes.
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
                    if !symbol.isDominanceIndex {
                        Text(symbol.unit)
                            .font(.marketText(14.5, weight: .semibold))
                            .foregroundStyle(MarketTheme.secondaryText)
                    }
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
        .environment(\.layoutDirection, .rightToLeft)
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
                candles: chart.loadedKey == MarketDataService.chartKey(symbol: symbol.id, range: range) ? chart.candles : [],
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

private struct SymbolDetailAlertBellButton: View {
    let symbolID: String
    let action: () -> Void
    @ObservedObject private var alertStore = PriceAlertStore.shared

    var body: some View {
        let hasActiveAlerts = !alertStore.activeAlerts(for: symbolID).isEmpty
        Button(action: action) {
            Image(systemName: hasActiveAlerts ? "bell.badge.fill" : "bell")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(hasActiveAlerts ? MarketTheme.accent : MarketTheme.text)
                .frame(width: 34, height: 34)
        }
        .accessibilityLabel("هشدار قیمت محلی")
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
