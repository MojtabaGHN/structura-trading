import SwiftUI
import Combine

// MARK: - Watchlist Models & Persistent Store

nonisolated enum WatchlistFlag: String, Codable, CaseIterable, Identifiable, Hashable {
    case none
    case red
    case green
    case blue
    case orange

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "بدون نشان"
        case .red: return "قرمز"
        case .green: return "سبز"
        case .blue: return "آبی"
        case .orange: return "نارنجی"
        }
    }

    var color: Color {
        switch self {
        case .none: return .secondary
        case .red: return .red
        case .green: return .green
        case .blue: return .blue
        case .orange: return .orange
        }
    }
}

nonisolated struct WatchlistItem: Codable, Identifiable, Hashable {
    let id: String
    var ticker: String
    var name: String
    var faName: String
    var category: ChartMarketCategory
    var flag: WatchlistFlag

    var isIranStock: Bool { category == .iranStocks || ChartSymbolCatalog.isIranStock(id) }

    init(entry: ChartSymbolEntry, flag: WatchlistFlag = .none) {
        self.id = entry.id.uppercased()
        self.ticker = entry.ticker
        self.name = entry.name
        self.faName = entry.faName
        self.category = entry.category
        self.flag = flag
    }

    init(id: String, ticker: String, name: String, faName: String, category: ChartMarketCategory, flag: WatchlistFlag = .none) {
        self.id = ChartSymbolCatalog.isIranStock(id) ? id : id.uppercased()
        self.ticker = ticker
        self.name = name
        self.faName = faName
        self.category = category
        self.flag = flag
    }

    enum CodingKeys: String, CodingKey {
        case id, ticker, name, faName, category, flag
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        ticker = try c.decode(String.self, forKey: .ticker)
        name = try c.decode(String.self, forKey: .name)
        faName = try c.decode(String.self, forKey: .faName)
        let rawCat = try c.decodeIfPresent(String.self, forKey: .category) ?? ChartMarketCategory.crypto.rawValue
        category = ChartMarketCategory(rawValue: rawCat) ?? ChartSymbolCatalog.category(for: id)
        flag = try c.decodeIfPresent(WatchlistFlag.self, forKey: .flag) ?? .none
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(ticker, forKey: .ticker)
        try c.encode(name, forKey: .name)
        try c.encode(faName, forKey: .faName)
        try c.encode(category.rawValue, forKey: .category)
        try c.encode(flag, forKey: .flag)
    }
}

nonisolated struct WatchlistCollection: Codable, Identifiable, Hashable {
    let id: String
    var title: String
    var items: [WatchlistItem]
}

@MainActor
final class WatchlistStore: ObservableObject {
    @Published var collections: [WatchlistCollection] = []
    @Published var selectedCollectionID: String = "main"
    @Published var quotes: [String: CandleFeed.DailyQuoteSnapshot] = [:]
    @Published var isRefreshing = false
    @Published var lastQuoteSync: Date?

    private static let collectionsStorageKey = "structura_watchlist_collections_v1"
    private static let selectedListStorageKey = "structura_watchlist_selected_id_v1"

    private static var quoteCacheURL: URL {
        URL.cachesDirectory
            .appending(path: "StructuraCache", directoryHint: .isDirectory)
            .appending(path: "watchlist_quotes_v1.json")
    }

    private var refreshTask: Task<Void, Never>?

    init() {
        loadCollections()
        loadCachedQuotes()
    }

    var currentCollectionIndex: Int {
        if let idx = collections.firstIndex(where: { $0.id == selectedCollectionID }) {
            return idx
        }
        return 0
    }

    var currentCollection: WatchlistCollection? {
        guard !collections.isEmpty else { return nil }
        return collections[currentCollectionIndex]
    }

    var currentItems: [WatchlistItem] {
        currentCollection?.items ?? []
    }

    func contains(symbol: String) -> Bool {
        let normalized = normalizedSymbolKey(symbol)
        return currentItems.contains { normalizedSymbolKey($0.id) == normalized }
    }

    func toggleSymbol(_ entry: ChartSymbolEntry) {
        if contains(symbol: entry.id) {
            removeSymbol(id: entry.id)
        } else {
            addSymbol(entry)
        }
    }

    func addSymbol(_ entry: ChartSymbolEntry) {
        ensureDefaultCollectionIfNeeded()
        let idx = currentCollectionIndex
        let key = normalizedSymbolKey(entry.id)
        guard !collections[idx].items.contains(where: { normalizedSymbolKey($0.id) == key }) else { return }
        collections[idx].items.insert(WatchlistItem(entry: entry), at: 0)
        persistCollections()
    }

    func removeSymbol(id: String) {
        guard !collections.isEmpty else { return }
        let idx = currentCollectionIndex
        let key = normalizedSymbolKey(id)
        collections[idx].items.removeAll { normalizedSymbolKey($0.id) == key }
        persistCollections()
    }

    func setFlag(_ flag: WatchlistFlag, forSymbolID id: String) {
        guard !collections.isEmpty else { return }
        let cIdx = currentCollectionIndex
        let key = normalizedSymbolKey(id)
        if let iIdx = collections[cIdx].items.firstIndex(where: { normalizedSymbolKey($0.id) == key }) {
            collections[cIdx].items[iIdx].flag = flag
            persistCollections()
        }
    }

    func moveItems(in category: ChartMarketCategory, from source: IndexSet, to destination: Int) {
        guard !collections.isEmpty else { return }
        let cIdx = currentCollectionIndex
        var catIndices: [Int] = []
        var catItems: [WatchlistItem] = []
        for (i, item) in collections[cIdx].items.enumerated() where item.category == category {
            catIndices.append(i)
            catItems.append(item)
        }
        catItems.move(fromOffsets: source, toOffset: destination)
        for (offset, originalIdx) in catIndices.enumerated() {
            collections[cIdx].items[originalIdx] = catItems[offset]
        }
        persistCollections()
    }

    func createCollection(title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let newList = WatchlistCollection(id: UUID().uuidString, title: trimmed, items: [])
        collections.append(newList)
        selectedCollectionID = newList.id
        persistCollections()
    }

    func deleteCurrentCollectionIfCustom() {
        guard collections.count > 1, let current = currentCollection, current.id != "main" else { return }
        collections.removeAll { $0.id == current.id }
        selectedCollectionID = collections.first?.id ?? "main"
        persistCollections()
    }

    func selectCollection(_ id: String) {
        selectedCollectionID = id
        UserDefaults.standard.set(id, forKey: Self.selectedListStorageKey)
    }

    func quote(for symbol: String) -> CandleFeed.DailyQuoteSnapshot? {
        quotes[normalizedSymbolKey(symbol)]
    }

    func refreshQuotes(baseURL: String, prioritySymbols: [String] = [], activeSignals: [OteSignal] = []) async {
        // Seed missing prices immediately from live signal prices if no quote exists yet.
        var seededAny = false
        for sig in activeSignals where sig.price > 0 {
            let key = normalizedSymbolKey(sig.symbol)
            if quotes[key] == nil {
                quotes[key] = CandleFeed.DailyQuoteSnapshot(price: sig.price, change: 0, changePct: 0, updatedAt: Date())
                seededAny = true
            }
        }
        if seededAny {
            persistQuotesCache()
        }

        let items = currentItems
        guard !items.isEmpty else { return }

        // Deduplicate preserving priority symbols first, then remaining watchlist items.
        var orderedIDs: [String] = []
        var seen = Set<String>()
        for raw in prioritySymbols + items.map(\.id) {
            let key = normalizedSymbolKey(raw)
            guard !key.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)
            orderedIDs.append(raw)
        }

        isRefreshing = true
        defer { isRefreshing = false }

        // Bounded concurrency (4 at a time) keeps /api/klines fast and avoids server timeouts.
        let batchSize = 4
        for start in stride(from: 0, to: orderedIDs.count, by: batchSize) {
            if Task.isCancelled { return }
            let slice = Array(orderedIDs[start..<min(start + batchSize, orderedIDs.count)])
            let batchResults: [(String, CandleFeed.DailyQuoteSnapshot)] = await withTaskGroup(of: (String, CandleFeed.DailyQuoteSnapshot)?.self) { group in
                for sym in slice {
                    group.addTask {
                        guard let snap = await CandleFeed.fetchDailyQuote(baseURL: baseURL, symbol: sym) else {
                            return nil
                        }
                        return (sym, snap)
                    }
                }
                var collected: [(String, CandleFeed.DailyQuoteSnapshot)] = []
                for await res in group {
                    if let res { collected.append(res) }
                }
                return collected
            }
            if Task.isCancelled { return }
            if !batchResults.isEmpty {
                for (sym, snap) in batchResults {
                    quotes[normalizedSymbolKey(sym)] = snap
                }
                lastQuoteSync = Date()
            }
        }
        persistQuotesCache()
    }

    private func normalizedSymbolKey(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "")
        return ChartSymbolCatalog.isIranStock(cleaned) ? cleaned : cleaned.uppercased()
    }

    private func ensureDefaultCollectionIfNeeded() {
        guard collections.isEmpty else { return }
        collections = [Self.defaultMainCollection()]
        selectedCollectionID = "main"
    }

    private func loadCollections() {
        if let data = UserDefaults.standard.data(forKey: Self.collectionsStorageKey),
           let decoded = try? JSONDecoder().decode([WatchlistCollection].self, from: data),
           !decoded.isEmpty {
            collections = decoded
            let savedID = UserDefaults.standard.string(forKey: Self.selectedListStorageKey) ?? "main"
            selectedCollectionID = decoded.contains(where: { $0.id == savedID }) ? savedID : decoded[0].id
            return
        }
        collections = [Self.defaultMainCollection()]
        selectedCollectionID = "main"
        persistCollections()
    }

    private func persistCollections() {
        if let encoded = try? JSONEncoder().encode(collections) {
            UserDefaults.standard.set(encoded, forKey: Self.collectionsStorageKey)
        }
        UserDefaults.standard.set(selectedCollectionID, forKey: Self.selectedListStorageKey)
    }

    private func loadCachedQuotes() {
        let url = Self.quoteCacheURL
        Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode([String: CandleFeed.DailyQuoteSnapshot].self, from: data),
                  !decoded.isEmpty else { return }
            await MainActor.run {
                for (k, v) in decoded where self.quotes[k] == nil {
                    self.quotes[k] = v
                }
            }
        }
    }

    private func persistQuotesCache() {
        let snapshot = quotes
        let url = Self.quoteCacheURL
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func defaultMainCollection() -> WatchlistCollection {
        let defaultIDs = [
            // Crypto USDT & Indices
            "BTCUSDT", "ETHUSDT", "SOLUSDT", "XRPUSDT", "TRXUSDT", "DOGEUSDT", "ADAUSDT", "BTC.D", "USDT.D",
            // BTC Pairs
            "ETHBTC", "SOLBTC", "TRXBTC", "XRPBTC",
            // Forex, Gold & Global Indices
            "XAUUSD", "EURUSD", "GBPUSD", "DXY", "SPX",
            // Iran Stocks
            "فولاد", "فملی", "شستا", "فارس", "وبملت"
        ]
        let items: [WatchlistItem] = defaultIDs.compactMap { id in
            guard let entry = ChartSymbolCatalog.entry(for: id) else { return nil }
            return WatchlistItem(entry: entry)
        }
        return WatchlistCollection(id: "main", title: "واچ‌لیست اصلی", items: items)
    }
}

// MARK: - Main Watchlist Tab (TradingView-Inspired)

struct WatchlistView: View {
    @ObservedObject var vm: SignalsViewModel
    @ObservedObject var store: WatchlistStore
    var isActive: Bool = true

    @Environment(\.scenePhase) private var scenePhase
    @State private var searchText = ""
    @State private var selectedFlagFilter: WatchlistFlag? = nil
    @State private var onlyWithSignals = false
    @State private var collapsedSections: Set<String> = []
    @State private var showAddSheet = false
    @State private var showSettings = false
    @State private var showNewListAlert = false
    @State private var newListTitle = ""
    @State private var selectedItem: WatchlistItem?
    @State private var editMode: EditMode = .inactive

    private enum WatchlistSectionKey: String, CaseIterable, Identifiable {
        case cryptoUSDT
        case cryptoBTC
        case indices
        case forex
        case iranStocks

        var id: String { rawValue }

        var title: String {
            switch self {
            case .cryptoUSDT: return "کریپتو (USDT)"
            case .cryptoBTC: return "جفت بیت‌کوین (BTC)"
            case .indices: return "شاخص‌های بازار"
            case .forex: return "فارکس و طلا"
            case .iranStocks: return "بورس ایران"
            }
        }

        static func key(for item: WatchlistItem) -> WatchlistSectionKey {
            if item.isIranStock { return .iranStocks }
            let upper = item.id.uppercased()
            if upper.hasSuffix(".D") || upper.hasPrefix("TOTAL") || upper == "OTHERS" || upper == "DXY" || upper == "SPX" || upper == "NDX" {
                return .indices
            }
            if upper.hasSuffix("BTC") { return .cryptoBTC }
            if item.category == .forex { return .forex }
            return .cryptoUSDT
        }
    }

    private var filteredItems: [WatchlistItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.currentItems.filter { item in
            if let flagFilter = selectedFlagFilter, item.flag != flagFilter {
                return false
            }
            if onlyWithSignals && vm.liveSignals(forSymbol: item.id).isEmpty {
                return false
            }
            guard !query.isEmpty else { return true }
            let normalizedQuery = query.replacingOccurrences(of: "/", with: "").replacingOccurrences(of: " ", with: "")
            return item.id.localizedCaseInsensitiveContains(normalizedQuery)
                || item.ticker.localizedCaseInsensitiveContains(query)
                || item.name.localizedCaseInsensitiveContains(query)
                || item.faName.localizedCaseInsensitiveContains(query)
        }
    }

    private var groupedSections: [(key: WatchlistSectionKey, items: [WatchlistItem])] {
        let items = filteredItems
        return WatchlistSectionKey.allCases.compactMap { section in
            let matches = items.filter { WatchlistSectionKey.key(for: $0) == section }
            return matches.isEmpty ? nil : (section, matches)
        }
    }

    private var signalMatchCountInList: Int {
        store.currentItems.filter { !vm.liveSignals(forSymbol: $0.id).isEmpty }.count
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterStrip

                if filteredItems.isEmpty {
                    Spacer()
                    ContentUnavailableView {
                        Label(
                            store.currentItems.isEmpty ? "واچ‌لیست خالی است" : "نمادی با این فیلتر نیست",
                            systemImage: "list.bullet.rectangle.portrait"
                        )
                    } description: {
                        Text(
                            store.currentItems.isEmpty
                                ? "با دکمهٔ + نمادهای کریپتو، فارکس، طلا یا بورس ایران را اضافه کنید."
                                : "جست‌وجو یا فیلتر نشان‌ها را تغییر دهید."
                        )
                    } actions: {
                        if store.currentItems.isEmpty {
                            Button {
                                showAddSheet = true
                            } label: {
                                Label("افزودن نماد", systemImage: "plus.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            Button("نمایش همه") {
                                selectedFlagFilter = nil
                                onlyWithSignals = false
                                searchText = ""
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(groupedSections, id: \.key) { section in
                            let isCollapsed = collapsedSections.contains(section.key.rawValue)
                            Section {
                                if !isCollapsed {
                                    ForEach(section.items) { item in
                                        let live = vm.liveSignals(forSymbol: item.id)
                                        let quote = store.quote(for: item.id)
                                        WatchlistRowView(
                                            item: item,
                                            quote: quote,
                                            liveSignals: live
                                        )
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            selectedItem = item
                                        }
                                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                            Button(role: .destructive) {
                                                withAnimation { store.removeSymbol(id: item.id) }
                                            } label: {
                                                Label("حذف", systemImage: "trash")
                                            }
                                        }
                                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                            Button {
                                                vm.openChart(
                                                    symbol: item.id,
                                                    timeframe: item.isIranStock ? "1d" : (live.first?.timeframe ?? "15m"),
                                                    signalID: live.first?.id
                                                )
                                            } label: {
                                                Label("چارت", systemImage: "chart.xyaxis.line")
                                            }
                                            .tint(.accentColor)
                                        }
                                        .contextMenu {
                                            Button {
                                                vm.openChart(
                                                    symbol: item.id,
                                                    timeframe: item.isIranStock ? "1d" : (live.first?.timeframe ?? "15m"),
                                                    signalID: live.first?.id
                                                )
                                            } label: {
                                                Label("باز کردن در تب چارت", systemImage: "chart.xyaxis.line")
                                            }

                                            Menu("نشان‌گذاری رنگی") {
                                                ForEach(WatchlistFlag.allCases) { flag in
                                                    Button {
                                                        store.setFlag(flag, forSymbolID: item.id)
                                                    } label: {
                                                        Label(
                                                            flag.title,
                                                            systemImage: item.flag == flag ? "checkmark.circle.fill" : "bookmark.fill"
                                                        )
                                                    }
                                                }
                                            }

                                            Divider()

                                            Button(role: .destructive) {
                                                store.removeSymbol(id: item.id)
                                            } label: {
                                                Label("حذف از واچ‌لیست", systemImage: "trash")
                                            }
                                        }
                                    }
                                }
                            } header: {
                                sectionHeaderButton(for: section.key, count: section.items.count, isCollapsed: isCollapsed)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .environment(\.editMode, $editMode)
                    .refreshable {
                        await store.refreshQuotes(baseURL: vm.cleanedBaseURL, activeSignals: vm.signals)
                    }
                }
            }
            .searchable(text: $searchText, prompt: "جست‌وجوی نماد (مثلاً BTC، طلا، فولاد)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 12) {
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        if store.isRefreshing && store.quotes.isEmpty {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }

                ToolbarItem(placement: .principal) {
                    Menu {
                        ForEach(store.collections) { list in
                            Button {
                                store.selectCollection(list.id)
                            } label: {
                                Label(
                                    "\(list.title) (\(list.items.count))",
                                    systemImage: store.selectedCollectionID == list.id ? "checkmark" : "list.bullet"
                                )
                            }
                        }
                        Divider()
                        Button {
                            newListTitle = ""
                            showNewListAlert = true
                        } label: {
                            Label("ساخت واچ‌لیست جدید", systemImage: "plus.rectangle.on.folder")
                        }
                        if let current = store.currentCollection, current.id != "main" {
                            Button(role: .destructive) {
                                store.deleteCurrentCollectionIfCustom()
                            } label: {
                                Label("حذف این واچ‌لیست", systemImage: "trash")
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(store.currentCollection?.title ?? "واچ‌لیست")
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Image(systemName: "chevron.down")
                                .font(.caption2.bold())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                    }
                }
            }
            .sheet(isPresented: $showAddSheet) {
                WatchlistAddSymbolSheet(vm: vm, store: store)
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showSettings) {
                SettingsSheet(vm: vm)
            }
            .sheet(item: $selectedItem) { item in
                WatchlistSymbolDetailSheet(item: item, vm: vm, store: store)
                    .presentationDragIndicator(.visible)
            }
            .alert("واچ‌لیست جدید", isPresented: $showNewListAlert) {
                TextField("نام لیست (مثلاً شورت‌ها)", text: $newListTitle)
                Button("ساختن") {
                    store.createCollection(title: newListTitle)
                }
                Button("انصراف", role: .cancel) {}
            }
            .task(id: "\(vm.cleanedBaseURL)|\(store.selectedCollectionID)|\(isActive)|\(scenePhase == .active)") {
                guard isActive && scenePhase == .active else { return }
                while !Task.isCancelled {
                    let priority = vm.signals.prefix(8).map(\.symbol)
                    await store.refreshQuotes(
                        baseURL: vm.cleanedBaseURL,
                        prioritySymbols: priority,
                        activeSignals: vm.signals
                    )
                    try? await Task.sleep(for: .seconds(10))
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    @ViewBuilder
    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                filterPill(
                    title: "همه (\(store.currentItems.count))",
                    isSelected: selectedFlagFilter == nil && !onlyWithSignals,
                    tint: .accentColor
                ) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selectedFlagFilter = nil
                        onlyWithSignals = false
                    }
                }

                filterPill(
                    title: "سیگنال‌دارها (\(signalMatchCountInList))",
                    dotColor: .green,
                    isSelected: onlyWithSignals,
                    tint: .green
                ) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        onlyWithSignals.toggle()
                    }
                }

                ForEach(WatchlistFlag.allCases.filter { $0 != .none }) { flag in
                    let count = store.currentItems.filter { $0.flag == flag }.count
                    if count > 0 {
                        filterPill(
                            title: "\(flag.title) (\(count))",
                            dotColor: flag.color,
                            isSelected: selectedFlagFilter == flag,
                            tint: flag.color
                        ) {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                selectedFlagFilter = (selectedFlagFilter == flag) ? nil : flag
                            }
                        }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .background(Color(.systemBackground))
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private func filterPill(
        title: String,
        dotColor: Color? = nil,
        isSelected: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .bold : .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                isSelected ? tint.opacity(0.16) : Color.secondary.opacity(0.10),
                in: Capsule()
            )
            .foregroundStyle(isSelected ? tint : .primary)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func sectionHeaderButton(for key: WatchlistSectionKey, count: Int, isCollapsed: Bool) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                if isCollapsed {
                    collapsedSections.remove(key.rawValue)
                } else {
                    collapsedSections.insert(key.rawValue)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isCollapsed ? "chevron.left" : "chevron.down")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                Text(key.title)
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Text("\(count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - TradingView-Style Row

private struct WatchlistRowView: View {
    let item: WatchlistItem
    let quote: CandleFeed.DailyQuoteSnapshot?
    let liveSignals: [OteSignal]

    private var primarySignal: OteSignal? { liveSignals.first }

    private var avatarGradient: [Color] {
        if item.isIranStock { return [.teal, .cyan] }
        let u = item.id.uppercased()
        if u.hasPrefix("BTC") { return [.orange, .yellow] }
        if u.hasPrefix("ETH") { return [.indigo, .purple] }
        if u.hasPrefix("SOL") { return [.purple, .mint] }
        if u.hasPrefix("XAU") || u.contains("GOLD") { return [.yellow, .orange] }
        if item.category == .forex { return [.blue, .indigo] }
        return [.accentColor, .blue]
    }

    private var badgeText: String {
        if item.isIranStock {
            return String(item.ticker.prefix(2))
        }
        let clean = item.ticker
            .replacingOccurrences(of: "/USDT", with: "")
            .replacingOccurrences(of: "/BTC", with: "")
            .replacingOccurrences(of: "/USD", with: "")
        return String(clean.prefix(3))
    }

    var body: some View {
        HStack(spacing: 11) {
            // Circular Monogram Avatar + Optional Flag Dot
            ZStack(alignment: .bottomTrailing) {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: avatarGradient,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 34, height: 34)
                    .overlay {
                        Text(badgeText)
                            .font(.system(size: item.isIranStock ? 11 : 10, weight: .bold, design: item.isIranStock ? .default : .monospaced))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }

                if item.flag != .none {
                    Circle()
                        .fill(item.flag.color)
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
                }
            }

            // Ticker + Subtitle + OTE Live Indicator
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.ticker)
                        .font(item.isIranStock ? .subheadline.bold() : .system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .environment(\.layoutDirection, item.isIranStock ? .rightToLeft : .leftToRight)

                    if let sig = primarySignal {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(sig.isBuy ? ChartPalette.up : ChartPalette.down)
                                .frame(width: 5, height: 5)
                            Text(sig.tfLabel)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background((sig.isBuy ? ChartPalette.up : ChartPalette.down).opacity(0.14), in: Capsule())
                        .foregroundStyle(sig.isBuy ? ChartPalette.up : ChartPalette.down)
                    }
                }

                Text(item.faName.isEmpty ? item.name : item.faName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            // Right-aligned Price + Daily Change %
            VStack(alignment: .trailing, spacing: 2) {
                if let quote {
                    Text(formattedPrice(quote.price))
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .environment(\.layoutDirection, .leftToRight)

                    let isUp = quote.change >= 0
                    let color = isUp ? ChartPalette.up : ChartPalette.down
                    let sign = isUp ? "+" : ""
                    let pctText = String(format: "%@%.2f%%", sign, quote.changePct)
                    let deltaText = formattedChange(quote.change)
                    Text("\(deltaText)  \(pctText)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .environment(\.layoutDirection, .leftToRight)
                } else {
                    Text("—")
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Text("در حال دریافت...")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func formattedPrice(_ value: Double) -> String {
        if item.isIranStock {
            return value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.automatic).precision(.fractionLength(0)))
        }
        return chartFormatPrice(value)
    }

    private func formattedChange(_ value: Double) -> String {
        let sign = value >= 0 ? "+" : "-"
        let mag = abs(value)
        if item.isIranStock {
            return sign + mag.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.automatic).precision(.fractionLength(0)))
        }
        return sign + chartFormatPrice(mag)
    }
}

// MARK: - Symbol Detail Sheet (TradingView Quick Chart + OTE Overlay)

private struct WatchlistSymbolDetailSheet: View {
    let item: WatchlistItem
    @ObservedObject var vm: SignalsViewModel
    @ObservedObject var store: WatchlistStore

    @Environment(\.dismiss) private var dismiss
    @State private var interval: String
    @State private var activeAnalysis: AnalysisGeometry?
    @State private var selectedSignalSheet: OteSignal?

    @AppStorage("trade_rr_ratio") private var rrRatio = 1.0
    @AppStorage("trade_wave_buffer_pct") private var waveBuffer = 2.0
    @AppStorage("trade_price_buffer_pct") private var priceBuffer = 0.05

    private let intervals: [(id: String, label: String)] = [
        ("5m", "5m"), ("15m", "15m"), ("30m", "30m"), ("4h", "4H"), ("1d", "1D")
    ]

    init(item: WatchlistItem, vm: SignalsViewModel, store: WatchlistStore) {
        self.item = item
        self.vm = vm
        self.store = store
        let firstSignal = vm.liveSignals(forSymbol: item.id).first
        let initialTF = item.isIranStock ? "1d" : (firstSignal?.timeframe ?? "1d")
        _interval = State(initialValue: initialTF)
    }

    private var effectiveInterval: String {
        item.isIranStock ? "1d" : interval
    }

    private var symbolSignals: [OteSignal] {
        vm.liveSignals(forSymbol: item.id)
    }

    private var activeSignal: OteSignal? {
        symbolSignals.first { $0.timeframe == effectiveInterval }
    }

    private var currentFlag: WatchlistFlag {
        store.currentItems.first(where: { $0.id.uppercased() == item.id.uppercased() })?.flag ?? item.flag
    }

    var body: some View {
        let quote = store.quote(for: item.id)
        let signal = activeSignal
        let trade = signal.flatMap { sig in vm.tradeStore.trades.first { $0.signalId == sig.id } }
        let previewPlan = signal.flatMap { sig in
            try? TradePlan.make(signal: sig, entry: sig.price, ratio: rrRatio, waveBuffer: waveBuffer, priceBuffer: priceBuffer)
        }
        let levels = trade.map { TradePositionLevels(trade: $0) } ?? previewPlan.map { TradePositionLevels(plan: $0) }

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Header Quote Block (TradingView style)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(item.name.isEmpty ? item.faName : "\(item.name) · \(item.faName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let sig = signal ?? symbolSignals.first {
                                Button {
                                    selectedSignalSheet = sig
                                } label: {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(sig.isBuy ? ChartPalette.up : ChartPalette.down)
                                            .frame(width: 6, height: 6)
                                        Text("سیگنال OTE \(sig.tfLabel)")
                                            .font(.caption2.bold())
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background((sig.isBuy ? ChartPalette.up : ChartPalette.down).opacity(0.14), in: Capsule())
                                    .foregroundStyle(sig.isBuy ? ChartPalette.up : ChartPalette.down)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if let quote {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(item.isIranStock
                                     ? quote.price.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.automatic).precision(.fractionLength(0)))
                                     : chartFormatPrice(quote.price))
                                    .font(.system(size: 30, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                                    .environment(\.layoutDirection, .leftToRight)

                                Text(item.isIranStock ? "ریال" : (item.id.hasSuffix("USDT") ? "USDT" : ""))
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)
                            }

                            let isUp = quote.change >= 0
                            let color = isUp ? ChartPalette.up : ChartPalette.down
                            let sign = isUp ? "+" : "-"
                            let absDelta = item.isIranStock
                                ? abs(quote.change).formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.automatic).precision(.fractionLength(0)))
                                : chartFormatPrice(abs(quote.change))
                            HStack(spacing: 6) {
                                Text("\(sign)\(absDelta)  (\(isUp ? "+" : "")\(quote.changePct, specifier: "%.2f")%)")
                                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(color)
                                    .environment(\.layoutDirection, .leftToRight)
                                Text("تغییر ۲۴ ساعته")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if let signal {
                        Button {
                            selectedSignalSheet = signal
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: signal.isBuy ? "arrow.up.right.circle.fill" : "arrow.down.right.circle.fill")
                                    .foregroundStyle(signal.isBuy ? ChartPalette.up : ChartPalette.down)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(signal.label) · \(signal.isBuy ? "خرید" : "فروش")")
                                        .font(.caption.bold())
                                    if let pct = signal.retracementPct {
                                        Text("اصلاح \(Int(pct.rounded()))% · جهت تأیید یا بررسی کلیک کنید")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.left")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .background((signal.isBuy ? ChartPalette.up : ChartPalette.down).opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }

                    // Live Chart Panel
                    LiveChartPanel(
                        baseURL: vm.cleanedBaseURL,
                        symbol: item.id,
                        interval: effectiveInterval,
                        overlay: signal?.chartOverlay,
                        fixedHeight: 350,
                        isActive: true,
                        analysis: activeAnalysis,
                        signal: signal,
                        tradeLevels: levels,
                        registeredTrade: trade,
                        usesServerStyle: false
                    )

                    // Timeframe Bar (Matching TradingView bottom bar)
                    HStack(spacing: 3) {
                        ForEach(intervals, id: \.id) { tf in
                            let isSelected = effectiveInterval == tf.id
                            let isEnabled = !item.isIranStock || tf.id == "1d"
                            let hasSig = symbolSignals.contains { $0.timeframe == tf.id }
                            Button {
                                guard isEnabled else { return }
                                interval = tf.id
                            } label: {
                                HStack(spacing: 4) {
                                    Text(tf.label)
                                        .font(.system(size: 13.5, weight: isSelected ? .bold : .semibold, design: .monospaced))
                                    if hasSig {
                                        Circle()
                                            .fill(isSelected ? Color.accentColor : Color.green)
                                            .frame(width: 5, height: 5)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill(isSelected ? Color(.systemBackground) : Color.clear)
                                        .shadow(color: isSelected ? .black.opacity(0.08) : .clear, radius: 1, y: 1)
                                )
                                .foregroundStyle(
                                    isEnabled
                                        ? (isSelected ? Color.primary : Color.secondary)
                                        : Color.secondary.opacity(0.35)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(!isEnabled)
                        }
                    }
                    .padding(3)
                    .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                    .environment(\.layoutDirection, .leftToRight)

                    Button {
                        vm.openChart(symbol: item.id, timeframe: effectiveInterval, signalID: signal?.id)
                        dismiss()
                    } label: {
                        Label("باز کردن در تب چارت تمام‌صفحه", systemImage: "chart.xyaxis.line")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
            }
            .navigationTitle(item.ticker)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        ForEach(WatchlistFlag.allCases) { flag in
                            Button {
                                store.setFlag(flag, forSymbolID: item.id)
                            } label: {
                                Label(
                                    flag.title,
                                    systemImage: currentFlag == flag ? "checkmark.circle.fill" : "bookmark.fill"
                                )
                            }
                        }
                        Divider()
                        Button(role: .destructive) {
                            store.removeSymbol(id: item.id)
                            dismiss()
                        } label: {
                            Label("حذف از واچ‌لیست", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: currentFlag == .none ? "bookmark" : "bookmark.fill")
                            .foregroundStyle(currentFlag == .none ? Color.accentColor : currentFlag.color)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("بستن") { dismiss() }
                }
            }
            .sheet(item: $selectedSignalSheet) { sig in
                SignalDetailSheet(
                    signal: sig,
                    vm: vm,
                    tradeStore: vm.tradeStore,
                    hasPrevious: false,
                    hasNext: false,
                    previous: {},
                    next: {},
                    onSelectSignal: { nextSig in
                        selectedSignalSheet = nextSig
                    }
                )
            }
            .task(id: "\(vm.cleanedBaseURL)|\(activeSignal?.id ?? "")") {
                guard let target = activeSignal else {
                    activeAnalysis = nil
                    return
                }
                if let cached = await SignalAnalysisService.cachedLive(baseURL: vm.cleanedBaseURL, signalID: target.id, wide: false) {
                    activeAnalysis = cached.signal.geometry
                } else if let fresh = try? await SignalAnalysisService.loadLive(
                    baseURL: vm.cleanedBaseURL,
                    signalID: target.id,
                    symbol: target.symbol,
                    timeframe: target.timeframe,
                    wide: false
                ) {
                    activeAnalysis = fresh.signal.geometry
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

// MARK: - Add Symbol Sheet

private struct WatchlistAddSymbolSheet: View {
    @ObservedObject var vm: SignalsViewModel
    @ObservedObject var store: WatchlistStore

    @Environment(\.dismiss) private var dismiss
    @State private var selectedCategory: ChartMarketCategory = .crypto
    @State private var searchText = ""

    private var sections: [(title: String, entries: [ChartSymbolEntry])] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filter: ([ChartSymbolEntry]) -> [ChartSymbolEntry] = { list in
            guard !query.isEmpty else { return list }
            return list.filter { $0.matches(query) }
        }
        switch selectedCategory {
        case .crypto:
            return [
                ("جفت‌های دلاری (USDT)", filter(ChartSymbolCatalog.cryptoUSDTSymbols)),
                ("شاخص‌های کریپتو", filter(ChartSymbolCatalog.indexSymbols)),
                ("جفت‌های بیت‌کوینی (BTC)", filter(ChartSymbolCatalog.cryptoBTCSymbols))
            ].filter { !$0.entries.isEmpty }
        case .forex:
            return [
                ("فارکس، طلا و کالاها", filter(ChartSymbolCatalog.forexSymbols)),
                ("سهام و شاخص‌های جهانی", filter(ChartSymbolCatalog.usStockSymbols))
            ].filter { !$0.entries.isEmpty }
        case .iranStocks:
            let items = filter(ChartSymbolCatalog.iranStockSymbols)
            return items.isEmpty ? [] : [("بورس ایران", items)]
        }
    }

    private var customEntry: ChartSymbolEntry? {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let isPersian = ChartSymbolCatalog.isIranStock(trimmed)
        let cleaned = isPersian ? trimmed : trimmed.uppercased().replacingOccurrences(of: "/", with: "").replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty, ChartSymbolCatalog.entry(for: cleaned) == nil else { return nil }
        let category: ChartMarketCategory = isPersian ? .iranStocks : (selectedCategory == .iranStocks ? ChartSymbolCatalog.category(for: cleaned) : selectedCategory)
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
                Picker("بازار", selection: $selectedCategory) {
                    ForEach(ChartMarketCategory.allCases) { cat in
                        Text(cat.title).tag(cat)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                List {
                    if let custom = customEntry {
                        let exists = store.contains(symbol: custom.id)
                        Section("افزودن نماد دلخواه") {
                            Button {
                                store.toggleSymbol(custom)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(custom.ticker).font(.headline)
                                        Text(custom.faName).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: exists ? "checkmark.circle.fill" : "plus.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(exists ? .green : Color.accentColor)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    ForEach(sections, id: \.title) { section in
                        Section(section.title) {
                            ForEach(section.entries) { entry in
                                let exists = store.contains(symbol: entry.id)
                                let hasLive = !vm.liveSignals(forSymbol: entry.id).isEmpty
                                Button {
                                    store.toggleSymbol(entry)
                                } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 5) {
                                                Text(entry.ticker)
                                                    .font(entry.isIranStock ? .subheadline.bold() : .system(.subheadline, design: .monospaced).bold())
                                                    .environment(\.layoutDirection, entry.isIranStock ? .rightToLeft : .leftToRight)
                                                if hasLive {
                                                    Circle().fill(Color.green).frame(width: 6, height: 6)
                                                }
                                            }
                                            Text(entry.faName)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: exists ? "checkmark.circle.fill" : "plus.circle")
                                            .font(.title3)
                                            .foregroundStyle(exists ? .green : Color.accentColor)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
            .searchable(text: $searchText, prompt: "جست‌وجوی نماد یا ارز (مثلاً SOL، طلا، فولاد)")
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
}
