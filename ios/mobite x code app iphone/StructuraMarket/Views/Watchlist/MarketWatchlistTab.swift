import SwiftUI

// MARK: - Watchlist Tab Host
//
// Bridges the TradingView-style watchlist layer into the app's TabView:
//  - Owns `WatchlistViewModel` (single source of truth for this tab).
//  - Pushes `MarketSymbolDetailScreen` on row / floating-ticker tap.
//  - Keeps the tab strictly LTR while the rest of the app stays RTL.
//  - Pauses live polling when the tab is hidden or the app is backgrounded.

struct MarketWatchlistTab: View {
    let vm: SignalsViewModel
    let isActive: Bool
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var watchlistVM = WatchlistViewModel()
    @State private var selectedSymbol: MarketSymbol?
    @State private var showingDetail = false
    @State private var switcherSymbols: [MarketSymbol] = []
    @State private var showSettings = false
    /// Only updated when the set of symbols with live signals actually changes,
    /// so periodic signal polling does not re-render the whole watchlist.
    @State private var signalSymbols: Set<String> = []

    private var shouldPoll: Bool { isActive && scenePhase == .active }

    private func deriveSignalSymbols() -> Set<String> {
        Set(
            vm.signals
                .filter { vm.effectiveDecision(for: $0) != "reject" }
                .map { $0.symbol.uppercased().replacingOccurrences(of: "/", with: "") }
        )
    }

    var body: some View {
        NavigationStack {
            MarketWatchlistScreen(
                vm: watchlistVM,
                signalSymbols: signalSymbols,
                isActive: isActive,
                onOpenSymbol: { symbol in
                    // Freeze the visible order while browsing, even when a signal arrives.
                    let visible = watchlistVM.sections(signalSymbols: signalSymbols).flatMap(\.items)
                    switcherSymbols = visible.contains(where: { $0.id == symbol.id }) ? visible : [symbol] + visible
                    selectedSymbol = symbol
                    showingDetail = true
                },
                onOpenSettings: { showSettings = true }
            )
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(isPresented: $showingDetail, onDismiss: { selectedSymbol = nil }) {
            if let symbol = selectedSymbol {
                let normalizedID = MarketDataService.normalize(symbol.id)
                let matchingTrades = vm.tradeStore.trades.filter {
                    MarketDataService.normalize($0.symbol) == normalizedID
                }
                MarketSymbolDetailScreen(
                    symbol: symbol,
                    service: watchlistVM.service,
                    switcherSymbols: switcherSymbols,
                    onSwitchSymbol: { next in
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { selectedSymbol = next }
                    },
                    onOpenFullscreenChart: nil,
                    onTrade: { target in
                        showingDetail = false
                        vm.openChart(symbol: target.id, timeframe: vm.preferredChartTimeframe(for: target.id))
                    },
                    activeSignals: vm.liveSignals(forSymbol: symbol.id),
                    symbolTrades: matchingTrades,
                    onOpenSignalChart: { sig in
                        showingDetail = false
                        vm.openChart(symbol: sig.symbol, timeframe: sig.timeframe, signalID: sig.id)
                    }
                )
                .id(symbol.id)
                .presentationDragIndicator(.visible)
                .presentationDetents([.large])
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .sheet(isPresented: $showSettings, onDismiss: {
            watchlistVM.reloadBottomTickerPreferences()
        }) {
            SettingsSheet(vm: vm)
        }
        .task(id: shouldPoll) {
            watchlistVM.service.setPollingActive(shouldPoll)
            guard shouldPoll else { return }
            watchlistVM.reloadBottomTickerPreferences()
            watchlistVM.service.configure(baseURL: vm.cleanedBaseURL)
            watchlistVM.start()
        }
        .onReceive(vm.$signals) { _ in
            let updated = deriveSignalSymbols()
            if updated != signalSymbols { signalSymbols = updated }
        }
        .onAppear {
            let initial = deriveSignalSymbols()
            if initial != signalSymbols { signalSymbols = initial }
        }
    }
}
