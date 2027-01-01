import SwiftUI

// MARK: - TradingView-style Watchlist Screen

struct MarketWatchlistScreen: View {
    @ObservedObject var vm: WatchlistViewModel
    /// Symbols that have a live OTE signal; drives the `BUY` section.
    let signalSymbols: Set<String>
    var isActive: Bool = true
    /// Called when a row or the floating ticker is tapped.
    let onOpenSymbol: (MarketSymbol) -> Void
    /// When true the search field is shown inline under the top bar.
    @State private var isSearchVisible = false
    @FocusState private var isSearchFocused: Bool
    /// Called when the user opens settings from the trailing icon.
    var onOpenSettings: (() -> Void)? = nil

    @State private var showNewTagAlert = false
    @State private var newTagTitle = ""
    @State private var showAddSymbolSheet = false
    @State private var showBottomTickerPicker = false
    @ObservedObject private var alertStore = PriceAlertStore.shared
    @State private var showAlertsSheet = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 4)

            if isSearchVisible {
                searchField
                    .padding(.horizontal, 14)
                    .padding(.bottom, 4)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .onAppear { isSearchFocused = true }
            }

            tagStrip
                .padding(.bottom, 2)

            sectionList
        }
        .background(MarketTheme.canvas)
        .sensoryFeedback(.selection, trigger: vm.activeTag)
        .sensoryFeedback(.impact(weight: .light), trigger: vm.pinnedSymbolID)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let pinned = vm.pinnedSymbol {
                MarketFloatingTickerView(
                    symbol: pinned,
                    cell: vm.service.cell(for: pinned.id),
                    onTap: { onOpenSymbol(pinned) }
                )
                .contextMenu {
                    Button {
                        vm.setBottomTickerMode(.defaultBTC)
                    } label: {
                        Label("پیش‌فرض (BTC/USDT)", systemImage: vm.bottomTickerMode == .defaultBTC ? "checkmark.circle.fill" : "bitcoinsign.circle")
                    }
                    Button {
                        showBottomTickerPicker = true
                    } label: {
                        Label("انتخاب نماد دلخواه...", systemImage: "pin")
                    }
                    Button(role: .destructive) {
                        vm.setBottomTickerMode(.off)
                    } label: {
                        Label("مخفی کردن نوار پایین", systemImage: "eye.slash")
                    }
                }
                .padding(.bottom, 6)
                .background(Color.clear)
            }
        }
        .sheet(isPresented: $showAddSymbolSheet) {
            MarketAddSymbolSheet(vm: vm)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showBottomTickerPicker) {
            BottomTickerSymbolPickerSheet(vm: vm)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAlertsSheet) {
            AllPriceAlertsSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert("واچ‌لیست جدید", isPresented: $showNewTagAlert) {
            TextField("نام تگ (مثلاً شورت‌ها)", text: $newTagTitle)
            Button("ساختن") { vm.createTag(title: newTagTitle); newTagTitle = "" }
            Button("انصراف", role: .cancel) { newTagTitle = "" }
        }
    }

    // MARK: Inline search

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(MarketTheme.tertiaryText)
            TextField("جست‌وجوی نماد (BTC، طلا، فولاد)", text: $vm.searchText)
                .font(.marketText(14))
                .foregroundStyle(MarketTheme.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isSearchFocused)
            if !vm.searchText.isEmpty {
                Button {
                    vm.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(MarketTheme.tertiaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(MarketTheme.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isSearchVisible.toggle()
                    if !isSearchVisible {
                        isSearchFocused = false
                        vm.searchText = ""
                    }
                }
            } label: {
                Image(systemName: isSearchVisible ? "xmark" : "magnifyingglass")
                    .font(.system(size: 16.5, weight: .medium))
                    .foregroundStyle(MarketTheme.text)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel(isSearchVisible ? "بستن جست‌وجو" : "جست‌وجو")

            HStack(spacing: 6) {
                Text(vm.activeTagTitle)
                    .font(.marketText(15.5, weight: .semibold))
                    .foregroundStyle(MarketTheme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                LiveConnectionBadge(service: vm.service, symbols: Set(vm.visibleSymbols.map { MarketDataService.normalize($0.id) }))
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 2) {
                WatchlistAlertBellButton(showAlertsSheet: $showAlertsSheet)

                Button {
                    showAddSymbolSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(MarketTheme.text)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("افزودن نماد")

                Menu {
                    Section("نوار قیمت پایین") {
                        Button {
                            vm.setBottomTickerMode(.defaultBTC)
                        } label: {
                            Label("پیش‌فرض (BTC/USDT)", systemImage: vm.bottomTickerMode == .defaultBTC ? "checkmark" : "bitcoinsign.circle")
                        }
                        Button {
                            showBottomTickerPicker = true
                        } label: {
                            Label(
                                vm.bottomTickerMode == .custom
                                    ? "نماد دلخواه (\(vm.pinnedSymbol?.ticker ?? "انتخاب"))"
                                    : "انتخاب نماد دلخواه...",
                                systemImage: vm.bottomTickerMode == .custom ? "checkmark.circle" : "pin"
                            )
                        }
                        Button {
                            vm.setBottomTickerMode(.off)
                        } label: {
                            Label("مخفی", systemImage: vm.bottomTickerMode == .off ? "checkmark" : "eye.slash")
                        }
                    }
                    Divider()
                    Button {
                        onOpenSettings?()
                    } label: {
                        Label("تنظیمات کامل", systemImage: "gearshape")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(MarketTheme.text)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("گزینه‌های واچ‌لیست")
            }
        }
        .frame(height: 36)
    }

    // MARK: Tag chips

    private var tagStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(vm.tagChips, id: \.id) { chip in
                    let selected = vm.activeTag == chip.id
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { vm.activeTag = chip.id }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(chip.color)
                                .frame(width: 7, height: 7)
                            Text(chip.title)
                                .font(.marketText(13, weight: selected ? .semibold : .regular))
                            Text("\(chip.count)")
                                .font(.marketPrice(11, weight: .medium))
                                .opacity(0.65)
                        }
                        .foregroundStyle(selected ? MarketTheme.text : MarketTheme.secondaryText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(selected ? MarketTheme.chip : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if chip.id != "main" {
                            Button(role: .destructive) { vm.deleteTag(id: chip.id) } label: {
                                Label("حذف تگ", systemImage: "trash")
                            }
                        }
                    }
                }

                Button {
                    newTagTitle = ""
                    showNewTagAlert = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MarketTheme.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(MarketTheme.chip.opacity(0.6), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("ساخت تگ جدید")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
        }
    }

    // MARK: Section list

    private var sectionList: some View {
        let rows = vm.flatRows(signalSymbols: signalSymbols)
        let firstRowID = rows.first?.id
        return ScrollViewReader { proxy in
            List {
                if rows.isEmpty {
                    emptyState
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(MarketTheme.canvas)
                        .listRowSeparator(.hidden)
                } else {
                    ForEach(rows) { row in
                        switch row {
                        case .header(let kind, let count):
                            sectionHeader(kind: kind, count: count)
                                .id(row.id)
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(MarketTheme.canvas)
                                .listRowSeparator(.hidden)
                                .moveDisabled(true)
                        case .symbol(let symbol, _):
                            let pinnedNow = vm.isSymbolPinned(symbol.id)
                            let hasSignal = signalSymbols.contains(MarketDataService.normalize(symbol.id))
                            let hidesLogo = MarketWatchlistRow.shouldHideLogo(for: symbol.id)
                            MarketWatchlistRow(
                                symbol: symbol,
                                onTap: { onOpenSymbol(symbol) },
                                onTogglePin: { vm.pin(symbol.id) },
                                onRemove: { withAnimation { vm.removeSymbol(id: symbol.id) } },
                                isPinned: pinnedNow,
                                hasLiveSignal: hasSignal,
                                cell: vm.service.cell(for: symbol.id)
                            )
                            .id(row.id)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(MarketTheme.canvas)
                            .listRowSeparator(.visible)
                            .listRowSeparatorTint(MarketTheme.hairline)
                            .alignmentGuide(.listRowSeparatorLeading) { _ in hidesLogo ? 16 : 64 }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    withAnimation { vm.removeSymbol(id: symbol.id) }
                                } label: {
                                    Label("حذف", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button {
                                    vm.pin(symbol.id)
                                } label: {
                                    Label(
                                        pinnedNow ? "برداشتن" : "سنجاق",
                                        systemImage: pinnedNow ? "pin.slash" : "pin"
                                    )
                                }
                                .tint(MarketTheme.accent)
                            }
                        }
                    }
                    .onMove { source, destination in
                        withAnimation(.easeInOut(duration: 0.18)) {
                            vm.moveFlatItem(from: source, to: destination, rows: rows)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(MarketTheme.canvas)
            .contentMargins(.bottom, 8, for: .scrollContent)
            .environment(\.defaultMinListHeaderHeight, 0)
            .environment(\.defaultMinListRowHeight, 0)
            .scrollDismissesKeyboard(.immediately)
            .refreshable {
                await refreshAllQuotesConcurrently()
            }
            .onChange(of: isActive) { wasActive, nowActive in
                guard nowActive, !wasActive, let topID = firstRowID else { return }
                DispatchQueue.main.async {
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        proxy.scrollTo(topID, anchor: .top)
                    }
                }
            }
        }
    }

    private func refreshAllQuotesConcurrently() async {
        var symbolIDs = vm.symbols.map(\.id)
        if let pinnedID = vm.pinnedSymbol?.id,
           !symbolIDs.contains(where: { MarketDataService.normalize($0) == MarketDataService.normalize(pinnedID) }) {
            symbolIDs.append(pinnedID)
        }
        let provider = vm.service.provider
        var didUpdate = false

        if let restProvider = provider as? RESTMarketDataProvider {
            let binanceCandidates = symbolIDs.filter { MarketDataService.isBinanceStreamable($0) }
            if !binanceCandidates.isEmpty {
                let batch = await restProvider.fetchBinance24hrQuotes(symbols: binanceCandidates)
                if !batch.isEmpty {
                    var seededKeys = Set<String>()
                    for quote in batch {
                        vm.service.seedHydratedQuote(quote)
                        seededKeys.insert(MarketDataService.normalize(quote.symbol))
                        didUpdate = true
                    }
                    symbolIDs.removeAll { seededKeys.contains(MarketDataService.normalize($0)) }
                }
            }
        }

        for start in stride(from: 0, to: symbolIDs.count, by: 6) {
            if Task.isCancelled { break }
            let chunk = Array(symbolIDs[start..<min(start + 6, symbolIDs.count)])
            let fetched: [MarketQuote] = await withTaskGroup(of: MarketQuote?.self) { group in
                for id in chunk {
                    group.addTask {
                        try? await provider.fetchQuote(symbol: id)
                    }
                }
                var out: [MarketQuote] = []
                for await quote in group {
                    if let quote { out.append(quote) }
                }
                return out
            }
            for quote in fetched {
                vm.service.seedHydratedQuote(quote)
                didUpdate = true
            }
        }
        if didUpdate {
            vm.service.persistQuotes()
        }
    }

    private func sectionHeader(kind: MarketSectionKind, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(kind.title)
                .font(.marketText(12.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(kind == .buy ? MarketTheme.bullish : MarketTheme.tertiaryText)
            Text("\(count)")
                .font(.marketPrice(11.5, weight: .medium))
                .foregroundStyle(MarketTheme.tertiaryText)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .background(MarketTheme.canvas)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "list.bullet.rectangle.portrait")
                .font(.system(size: 28))
                .foregroundStyle(MarketTheme.tertiaryText)
            Text(vm.searchText.isEmpty ? "واچ‌لیست خالی است" : "نمادی پیدا نشد")
                .font(.marketText(15, weight: .semibold))
                .foregroundStyle(MarketTheme.text)
            Text("با دکمهٔ + نماد اضافه کنید.")
                .font(.marketText(12))
                .foregroundStyle(MarketTheme.secondaryText)
            Button {
                showAddSymbolSheet = true
            } label: {
                Text("افزودن نماد")
                    .font(.marketText(14, weight: .semibold))
                    .foregroundStyle(MarketTheme.ctaText)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(MarketTheme.cta, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }
}

// MARK: - Live connection badge (isolated observer so ticks never re-render the list)

private struct LiveConnectionBadge: View {
    let service: MarketDataService
    let symbols: Set<String>

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let status = service.freshness(for: symbols, at: context.date)
            let badge: (LocalizedStringKey, Color) = switch status {
            case .offline: ("قطع", .red)
            case .waiting: ("در انتظار", .secondary)
            case .delayed: ("با تأخیر", .orange)
            case .current: ("تازه", MarketTheme.bullish)
            case .live: ("زنده", MarketTheme.bullish)
            }
            Text(badge.0)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(badge.1)
                .lineLimit(1)
        }
    }
}

private struct WatchlistAlertBellButton: View {
    @Binding var showAlertsSheet: Bool
    @ObservedObject private var alertStore = PriceAlertStore.shared

    var body: some View {
        let activeAlertsCount = alertStore.activeCount
        Button {
            showAlertsSheet = true
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: activeAlertsCount > 0 ? "bell.badge.fill" : "bell")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(activeAlertsCount > 0 ? MarketTheme.accent : MarketTheme.text)
                    .frame(width: 32, height: 32)
                if activeAlertsCount > 0 {
                    Text("\(activeAlertsCount)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(MarketTheme.accent, in: Capsule())
                        .offset(x: -1, y: 2)
                }
            }
        }
        .accessibilityLabel("مدیریت هشدارهای قیمت")
    }
}

// MARK: - Add Symbol Sheet

struct MarketAddSymbolSheet: View {
    @ObservedObject var vm: WatchlistViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var tab: AddSymbolTab = .all

    enum AddSymbolTab: String, CaseIterable, Identifiable {
        case all = "تمام"
        case crypto = "کریپتو"
        case forex = "فارکس و طلا"
        case iranStocks = "بورس ایران"
        var id: String { rawValue }
    }

    private var allEntries: [ChartSymbolEntry] {
        switch tab {
        case .all: return ChartSymbolCatalog.allSymbols
        case .crypto: return ChartSymbolCatalog.entries(for: .crypto)
        case .forex: return ChartSymbolCatalog.entries(for: .forex)
        case .iranStocks: return ChartSymbolCatalog.entries(for: .iranStocks)
        }
    }

    private var entries: [ChartSymbolEntry] {
        let list = allEntries
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? list : list.filter { $0.matches(q) }
    }

    private var customEntry: ChartSymbolEntry? {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let isPersian = ChartSymbolCatalog.isIranStock(trimmed)
        let cleaned = isPersian ? trimmed : trimmed.uppercased().replacingOccurrences(of: "/", with: "").replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty, ChartSymbolCatalog.entry(for: cleaned) == nil else { return nil }
        let category: ChartMarketCategory
        switch tab {
        case .iranStocks: category = .iranStocks
        case .forex: category = .forex
        case .crypto: category = .crypto
        case .all: category = isPersian ? .iranStocks : ChartSymbolCatalog.category(for: cleaned)
        }
        return ChartSymbolEntry(
            id: cleaned,
            ticker: ChartSymbolCatalog.displayTicker(for: cleaned),
            name: cleaned,
            faName: isPersian ? "نماد بورس ایران" : "نماد دلخواه",
            category: category
        )
    }

    var body: some View {
        let existingIDs = vm.normalizedSymbolIDSet()
        NavigationStack {
            VStack(spacing: 0) {
                Picker("بازار", selection: $tab) {
                    ForEach(AddSymbolTab.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                List {
                    if let custom = customEntry {
                        entryRow(custom, exists: existingIDs.contains(MarketDataService.normalize(custom.id)))
                    }

                    ForEach(entries) { entry in
                        entryRow(entry, exists: existingIDs.contains(MarketDataService.normalize(entry.id)))
                    }
                }
                .listStyle(.plain)
            }
            .searchable(text: $searchText, prompt: "جست‌وجوی نماد")
            .navigationTitle("افزودن به واچ‌لیست")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("تمام") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func entryRow(_ entry: ChartSymbolEntry, exists: Bool) -> some View {
        Button {
            if exists { vm.removeSymbol(id: entry.id) } else { vm.addSymbol(entry.id) }
        } label: {
            HStack(spacing: 10) {
                WatchlistAssetLogoView(symbolID: entry.id, category: entry.category, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.ticker)
                        .font(.marketText(15, weight: .semibold))
                        .foregroundStyle(MarketTheme.text)
                        .environment(\.layoutDirection, .leftToRight)
                    Text(entry.faName)
                        .font(.marketText(12))
                        .foregroundStyle(MarketTheme.secondaryText)
                }
                Spacer()
                Image(systemName: exists ? "checkmark.circle.fill" : "plus.circle")
                    .font(.title3)
                    .foregroundStyle(exists ? MarketTheme.bullish : MarketTheme.accent)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(MarketTheme.canvas)
    }
}

struct BottomTickerSymbolPickerSheet: View {
    @ObservedObject var vm: WatchlistViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var entries: [ChartSymbolEntry] {
        var seen = Set<String>()
        var merged: [ChartSymbolEntry] = []

        for sym in vm.symbols {
            let key = MarketDataService.normalize(sym.id)
            if seen.insert(key).inserted {
                merged.append(
                    ChartSymbolEntry(
                        id: sym.id,
                        ticker: sym.ticker,
                        name: sym.name,
                        faName: sym.faName,
                        category: sym.assetClass.catalogCategory
                    )
                )
            }
        }
        for item in ChartSymbolCatalog.allSymbols {
            let key = MarketDataService.normalize(item.id)
            if seen.insert(key).inserted {
                merged.append(item)
            }
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return merged }
        return merged.filter { $0.matches(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(entries) { entry in
                    let isSelected = vm.bottomTickerMode == .custom && vm.isSymbolPinned(entry.id)
                    Button {
                        vm.setBottomTickerMode(.custom, customSymbolID: entry.id)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            WatchlistAssetLogoView(symbolID: entry.id, category: entry.category, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.ticker)
                                    .font(.marketText(15, weight: .semibold))
                                    .foregroundStyle(MarketTheme.text)
                                    .environment(\.layoutDirection, .leftToRight)
                                Text(entry.faName)
                                    .font(.marketText(12))
                                    .foregroundStyle(MarketTheme.secondaryText)
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(MarketTheme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(MarketTheme.canvas)
                }
            }
            .listStyle(.plain)
            .searchable(text: $searchText, prompt: "جست‌وجوی نماد برای نوار پایین")
            .navigationTitle("نماد نوار قیمت پایین")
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

// MARK: - Offline Preview (MockReplayMarketProvider, no network)

#Preview("Watchlist · Mock") {
    MarketWatchlistScreen(
        vm: WatchlistViewModel(
            service: MarketDataService(provider: MockReplayMarketProvider()),
            initialSymbols: ["BTCUSDT", "SOLUSDT", "BTC.D", "TOTAL", "XAUUSD", "فولاد"]
        ),
        signalSymbols: ["BTCUSDT"],
        onOpenSymbol: { _ in }
    )
    .environment(\.layoutDirection, .leftToRight)
    .preferredColorScheme(.light)
}
