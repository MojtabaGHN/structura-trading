import SwiftUI
import UniformTypeIdentifiers

// MARK: - TradingView-style Watchlist Screen

struct MarketWatchlistScreen: View {
    @ObservedObject var vm: WatchlistViewModel
    /// Symbols that have a live OTE signal; drives the `BUY` section.
    let signalSymbols: Set<String>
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
    @State private var draggingSymbolID: String? = nil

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
            }

            tagStrip
                .padding(.bottom, 2)

            sectionList
        }
        .background(MarketTheme.canvas)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let pinned = vm.pinnedSymbol {
                MarketFloatingTickerView(
                    symbol: pinned,
                    cell: vm.service.cell(for: pinned.id),
                    onTap: { onOpenSymbol(pinned) }
                )
                .padding(.bottom, 6)
                .background(Color.clear)
            }
        }
        .sheet(isPresented: $showAddSymbolSheet) {
            MarketAddSymbolSheet(vm: vm)
                .presentationDragIndicator(.visible)
        }
        .alert("واچ‌لیست جدید", isPresented: $showNewTagAlert) {
            TextField("نام تگ (مثلاً شورت‌ها)", text: $newTagTitle)
            Button("ساختن") { vm.createTag(title: newTagTitle); newTagTitle = "" }
            Button("انصراف", role: .cancel) { newTagTitle = "" }
        }
        .task { vm.start() }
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
        ZStack {
            // Centered list title (replaces the removed Upgrade pill).
            Text(vm.activeTagTitle)
                .font(.marketText(15, weight: .semibold))
                .foregroundStyle(MarketTheme.text)
                .lineLimit(1)

            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isSearchVisible.toggle()
                        if isSearchVisible { isSearchFocused = true }
                        else { vm.searchText = "" }
                    }
                } label: {
                    Image(systemName: isSearchVisible ? "xmark" : "magnifyingglass")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(MarketTheme.text)
                        .frame(width: 34, height: 34)
                }
                .accessibilityLabel(isSearchVisible ? "بستن جست‌وجو" : "جست‌وجو")
                Spacer()
                HStack(spacing: 4) {
                    Button {
                        showAddSymbolSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(MarketTheme.text)
                            .frame(width: 34, height: 34)
                    }
                    .accessibilityLabel("افزودن نماد")

                    Button {
                        onOpenSettings?()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(MarketTheme.text)
                            .frame(width: 34, height: 34)
                    }
                    .accessibilityLabel("تنظیمات")
                }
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
        let sections = vm.sections(signalSymbols: signalSymbols)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                if sections.isEmpty {
                    emptyState
                } else {
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.items) { symbol in
                                MarketWatchlistRow(
                                    symbol: symbol,
                                    onTap: { onOpenSymbol(symbol) },
                                    onTogglePin: { vm.pin(symbol.id) },
                                    onRemove: { withAnimation { vm.removeSymbol(id: symbol.id) } },
                                    isPinned: vm.pinnedSymbolID == symbol.id,
                                    hasLiveSignal: signalSymbols.contains(symbol.id.uppercased()),
                                    cell: vm.service.cell(for: symbol.id)
                                )
                                .opacity(draggingSymbolID == symbol.id ? 0.45 : 1)
                                .onDrag {
                                    draggingSymbolID = symbol.id
                                    return NSItemProvider(object: symbol.id as NSString)
                                }
                                .onDrop(
                                    of: [UTType.text],
                                    delegate: WatchlistRowDropDelegate(
                                        target: symbol,
                                        section: section.kind,
                                        vm: vm,
                                        signalSymbols: signalSymbols,
                                        draggingSymbolID: $draggingSymbolID
                                    )
                                )
                                Divider()
                                    .overlay(MarketTheme.hairline)
                                    .padding(.leading, 64)
                            }
                        } header: {
                            sectionHeader(section)
                        }
                    }
                }
            }
            .padding(.bottom, 8)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable {
            for symbol in vm.symbols {
                if let quote = try? await vm.service.provider.fetchQuote(symbol: symbol.id) {
                    vm.service.seedQuote(quote)
                }
            }
        }
    }

    private func sectionHeader(_ section: WatchlistViewModel.Section) -> some View {
        HStack(spacing: 6) {
            Text(section.kind.title)
                .font(.marketText(11, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(section.kind == .buy ? MarketTheme.bullish : MarketTheme.tertiaryText)
            Text("\(section.items.count)")
                .font(.marketPrice(10, weight: .medium))
                .foregroundStyle(MarketTheme.tertiaryText)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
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
                    .foregroundStyle(.white)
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

// MARK: - Add Symbol Sheet

struct MarketAddSymbolSheet: View {
    @ObservedObject var vm: WatchlistViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var tab: AddSymbolTab = .all

    /// Tabs shown in the add sheet, including a combined «همه» tab so every
    /// catalog symbol (crypto, indices, BTC pairs, forex, metals, US stocks,
    /// Iran stocks) is reachable from one place.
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

    /// Allow adding a symbol that is not in the bundled catalog (typing its id).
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
                        let exists = vm.containsSymbol(custom.id)
                        Button {
                            if exists { vm.removeSymbol(id: custom.id) } else { vm.addSymbol(custom.id) }
                        } label: {
                            HStack(spacing: 10) {
                                WatchlistAssetLogoView(symbolID: custom.id, category: custom.category, size: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(custom.ticker)
                                        .font(.marketText(15, weight: .semibold))
                                        .foregroundStyle(MarketTheme.text)
                                    Text(custom.faName)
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

                    ForEach(entries) { entry in
                    let exists = vm.containsSymbol(entry.id)
                    Button {
                        if exists { vm.removeSymbol(id: entry.id) } else { vm.addSymbol(entry.id) }
                    } label: {
                        HStack(spacing: 10) {
                            WatchlistAssetLogoView(symbolID: entry.id, category: entry.category, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.ticker)
                                    .font(.marketText(15, weight: .semibold))
                                    .foregroundStyle(MarketTheme.text)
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
        .environment(\.layoutDirection, .leftToRight)
        .preferredColorScheme(.light)
    }
}

// MARK: - Drag & Drop Reorder Delegate

/// Handles live reordering within one section while a row is dragged.
private struct WatchlistRowDropDelegate: DropDelegate {
    let target: MarketSymbol
    let section: MarketSectionKind
    let vm: WatchlistViewModel
    let signalSymbols: Set<String>
    @Binding var draggingSymbolID: String?

    func dropEntered(info: DropInfo) {
        guard let draggingID = draggingSymbolID, draggingID != target.id else { return }
        let sections = vm.sections(signalSymbols: signalSymbols)
        guard let current = sections.first(where: { $0.kind == section }) else { return }
        let items = current.items
        guard let from = items.firstIndex(where: { $0.id == draggingID }),
              let to = items.firstIndex(where: { $0.id == target.id }) else { return }
        guard items[from].id != items[to].id else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            vm.moveInSection(section, signalSymbols: signalSymbols, from: IndexSet(integer: from), to: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingSymbolID = nil
        return true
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
