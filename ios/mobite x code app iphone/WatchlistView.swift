import SwiftUI
import Combine

// MARK: - TradingView Palette

nonisolated enum WatchlistPalette {
    /// TradingView bull green (#089981)
    static let up = Color(red: 8.0 / 255.0, green: 153.0 / 255.0, blue: 129.0 / 255.0)
    /// TradingView bear red (#F23645)
    static let down = Color(red: 242.0 / 255.0, green: 54.0 / 255.0, blue: 69.0 / 255.0)
    /// TradingView blue accent (#2962FF)
    static let accent = Color(red: 41.0 / 255.0, green: 98.0 / 255.0, blue: 255.0 / 255.0)
    static let divider = Color.primary.opacity(0.08)
}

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
        case .red: return WatchlistPalette.down
        case .green: return WatchlistPalette.up
        case .blue: return WatchlistPalette.accent
        case .orange: return Color(red: 1.0, green: 152.0 / 255.0, blue: 0.0)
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

    /// Symbol shown on the leading line (TradingView displays e.g. BTC/USDT).
    var displaySymbol: String {
        let t = ticker.trimmingCharacters(in: .whitespacesAndNewlines)
        if isIranStock { return t.isEmpty ? id : t }
        return t.isEmpty ? id.uppercased() : t.uppercased()
    }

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

    private static let collectionsStorageKey = "structura_watchlist_collections_v1"
    private static let selectedListStorageKey = "structura_watchlist_selected_id_v1"
    private static let defaultMigrationKey = "structura_watchlist_default_v2_migrated"

    private static var quoteCacheURL: URL {
        URL.cachesDirectory
            .appending(path: "StructuraCache", directoryHint: .isDirectory)
            .appending(path: "watchlist_quotes_v1.json")
    }

    private var hasLoadedCachedQuotes = false
    private var isRefreshInFlight = false

    init() {
        loadCollections()
        Task { [weak self] in
            await self?.loadCachedQuotesAsync()
        }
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
        guard !isRefreshInFlight else { return }
        isRefreshInFlight = true
        defer { isRefreshInFlight = false }

        var nextQuotes = quotes
        // Seed missing prices immediately from live signal prices if no quote exists yet.
        var seededAny = false
        for sig in activeSignals where sig.price > 0 {
            let key = normalizedSymbolKey(sig.symbol)
            if nextQuotes[key] == nil {
                nextQuotes[key] = CandleFeed.DailyQuoteSnapshot(price: sig.price, change: 0, changePct: 0, updatedAt: Date())
                seededAny = true
            }
        }
        if seededAny {
            quotes = nextQuotes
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

        var updatedAny = false
        // Bounded concurrency (4 at a time) keeps /api/klines fast and avoids server timeouts.
        let batchSize = 4
        for start in stride(from: 0, to: orderedIDs.count, by: batchSize) {
            if Task.isCancelled { break }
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
            if Task.isCancelled { break }
            for (sym, snap) in batchResults {
                nextQuotes[normalizedSymbolKey(sym)] = snap
                updatedAny = true
            }
        }

        // Prune quotes no longer belonging to any collection or active signal.
        var activeKeys = Set<String>()
        for col in collections {
            for item in col.items {
                activeKeys.insert(normalizedSymbolKey(item.id))
            }
        }
        for sig in activeSignals {
            activeKeys.insert(normalizedSymbolKey(sig.symbol))
        }
        let pruned = nextQuotes.filter { activeKeys.contains($0.key) }
        if updatedAny || pruned.count != quotes.count {
            quotes = pruned
            persistQuotesCache()
        }
    }

    func normalizedKey(for raw: String) -> String {
        normalizedSymbolKey(raw)
    }

    private func normalizedSymbolKey(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "")
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "\u{200C}", with: "")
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
            migrateDefaultCollectionIfNeeded()
            return
        }
        collections = [Self.defaultMainCollection()]
        selectedCollectionID = "main"
        UserDefaults.standard.set(true, forKey: Self.defaultMigrationKey)
        persistCollections()
    }

    /// One-time upgrade of the untouched old default list to the new TradingView-style default list.
    private func migrateDefaultCollectionIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.defaultMigrationKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.defaultMigrationKey)
        guard let mainIdx = collections.firstIndex(where: { $0.id == "main" }) else { return }
        let legacyIDs = Set(Self.legacyDefaultIDsForMigration)
        let storedIDs = Set(collections[mainIdx].items.map { normalizedSymbolKey($0.id) })
        guard storedIDs == legacyIDs else { return }
        collections[mainIdx] = Self.defaultMainCollection()
        persistCollections()
    }

    private func persistCollections() {
        if let encoded = try? JSONEncoder().encode(collections) {
            UserDefaults.standard.set(encoded, forKey: Self.collectionsStorageKey)
        }
        UserDefaults.standard.set(selectedCollectionID, forKey: Self.selectedListStorageKey)
    }

    private func loadCachedQuotesAsync() async {
        guard !hasLoadedCachedQuotes else { return }
        hasLoadedCachedQuotes = true
        let url = Self.quoteCacheURL
        let decoded: [String: CandleFeed.DailyQuoteSnapshot]? = await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode([String: CandleFeed.DailyQuoteSnapshot].self, from: data)
        }.value
        guard let decoded, !decoded.isEmpty else { return }
        var merged = quotes
        var changed = false
        for (k, v) in decoded {
            let key = normalizedSymbolKey(k)
            if merged[key] == nil {
                merged[key] = v
                changed = true
            }
        }
        if changed {
            quotes = merged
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

    /// Default watchlist aligned with the TradingView reference video.
    private static let defaultMainIDs: [String] = [
        "BTCUSDT", "BTC.D", "USDT.D", "TOTAL", "TOTAL2", "TOTAL3",
        "XAUUSD", "XAGUSD",
        "BNBBTC", "BNBUSDT", "ADAUSDT", "SOLUSDT", "DOGEUSDT", "XRPUSDT", "LDOUSDT",
        "فولاد", "فملی", "شستا", "فارس", "وبملت"
    ]

    private static let legacyDefaultIDsForMigration: [String] = [
        "BTCUSDT", "ETHUSDT", "SOLUSDT", "XRPUSDT", "TRXUSDT", "DOGEUSDT", "ADAUSDT", "BTC.D", "USDT.D",
        "ETHBTC", "SOLBTC", "TRXBTC", "XRPBTC",
        "XAUUSD", "EURUSD", "GBPUSD", "DXY", "SPX",
        "فولاد", "فملی", "شستا", "فارس", "وبملت"
    ]

    private static func defaultMainCollection() -> WatchlistCollection {
        let items: [WatchlistItem] = defaultMainIDs.compactMap { id in
            if let entry = ChartSymbolCatalog.entry(for: id) {
                return WatchlistItem(entry: entry)
            }
            // Fallback for Iran stocks not present in the catalog.
            if ChartSymbolCatalog.isIranStock(id) {
                return WatchlistItem(
                    id: id,
                    ticker: id,
                    name: id,
                    faName: "بورس ایران",
                    category: .iranStocks
                )
            }
            return nil
        }
        return WatchlistCollection(id: "main", title: "واچ‌لیست اصلی", items: items)
    }
}

// MARK: - Vector Asset Logos (pure paths, no text glyphs)

nonisolated enum WatchlistLogoKind: Equatable, Sendable {
    case bitcoin
    case bitcoinCash
    case ethereum
    case ethereumClassic
    case bnb
    case solana
    case xrp
    case dogecoin
    case cardano
    case tron
    case lido
    case avalanche
    case chainlink
    case polkadot
    case uniswap
    case litecoin
    case shiba
    case pepe
    case sui
    case near
    case cosmos
    case tether
    case usdCoin
    case total
    case total2
    case total3
    case btcDominance
    case usdtDominance
    case dominance
    case gold
    case silver
    case forex(String, String)
    case stockIndex
    case usStock
    case iranStock
    case generic

    private static let cryptoBaseMap: [String: WatchlistLogoKind] = [
        "BTC": .bitcoin, "BCH": .bitcoinCash, "ETH": .ethereum, "ETC": .ethereumClassic,
        "BNB": .bnb, "SOL": .solana, "XRP": .xrp, "DOGE": .dogecoin, "ADA": .cardano,
        "TRX": .tron, "LDO": .lido, "AVAX": .avalanche, "LINK": .chainlink, "DOT": .polkadot,
        "UNI": .uniswap, "LTC": .litecoin, "SHIB": .shiba, "PEPE": .pepe, "SUI": .sui,
        "NEAR": .near, "ATOM": .cosmos, "USDT": .tether, "USDC": .usdCoin
    ]

    private static let currencies: Set<String> = ["USD", "EUR", "GBP", "JPY", "CHF", "CAD", "AUD", "NZD", "CNY"]

    private static let usStocks: Set<String> = ["NVDA", "AAPL", "TSLA", "MSFT", "AMZN", "GOOGL", "META", "AMD"]

    static func resolve(symbolID raw: String, category: ChartMarketCategory) -> WatchlistLogoKind {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if category == .iranStocks || ChartSymbolCatalog.isIranStock(id) { return .iranStock }
        let upper = id.uppercased().replacingOccurrences(of: "/", with: "")
        switch upper {
        case "TOTAL", "TOTAL1": return .total
        case "TOTAL2", "OTHERS": return .total2
        case "TOTAL3": return .total3
        case "BTC.D": return .btcDominance
        case "USDT.D", "USDC.D": return .usdtDominance
        case "XAUUSD", "GOLD18IRR": return .gold
        case "XAGUSD": return .silver
        case "DXY", "SPX", "NDX": return .stockIndex
        default: break
        }
        if upper.hasSuffix(".D") { return .dominance }

        var base = upper
        if base.hasSuffix("USDT") && base.count > 4 { base = String(base.dropLast(4)) }
        else if base.hasSuffix("USDC") && base.count > 4 { base = String(base.dropLast(4)) }
        else if base.hasSuffix("BTC") && base.count > 3 { base = String(base.dropLast(3)) }
        if let known = cryptoBaseMap[base] { return known }
        if upper.hasSuffix("USDT") || upper.hasSuffix("USDC") || upper.hasSuffix("BTC") { return .generic }

        if upper.count == 6 {
            let b = String(upper.prefix(3))
            let q = String(upper.suffix(3))
            if currencies.contains(b) && currencies.contains(q) { return .forex(b, q) }
        }
        if category == .forex {
            return usStocks.contains(upper) ? .usStock : .stockIndex
        }
        return .generic
    }

    var backgroundStyle: AnyShapeStyle {
        switch self {
        case .bitcoin, .btcDominance:
            return AnyShapeStyle(Color(red: 0.969, green: 0.576, blue: 0.102)) // #F7931A
        case .bitcoinCash:
            return AnyShapeStyle(Color(red: 0.553, green: 0.765, blue: 0.318)) // #8DC351
        case .ethereum, .ethereumClassic:
            return AnyShapeStyle(Color(red: 0.384, green: 0.494, blue: 0.918)) // #627EEA
        case .bnb:
            return AnyShapeStyle(Color(red: 0.953, green: 0.729, blue: 0.184)) // #F3BA2F
        case .solana:
            return AnyShapeStyle(LinearGradient(
                colors: [Color(red: 0.6, green: 0.27, blue: 1.0), Color(red: 0.08, green: 0.95, blue: 0.58)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        case .xrp:
            return AnyShapeStyle(Color(red: 0.137, green: 0.161, blue: 0.184)) // #23292F
        case .dogecoin:
            return AnyShapeStyle(Color(red: 0.761, green: 0.651, blue: 0.2)) // #C2A633
        case .cardano:
            return AnyShapeStyle(Color(red: 0.0, green: 0.2, blue: 0.678)) // #0033AD
        case .tron:
            return AnyShapeStyle(Color(red: 0.937, green: 0.0, blue: 0.153)) // #EF0027
        case .lido:
            return AnyShapeStyle(Color(red: 0.0, green: 0.639, blue: 1.0)) // #00A3FF
        case .avalanche:
            return AnyShapeStyle(Color(red: 0.91, green: 0.255, blue: 0.259)) // #E84142
        case .chainlink:
            return AnyShapeStyle(Color(red: 0.165, green: 0.353, blue: 0.855)) // #2A5ADA
        case .polkadot:
            return AnyShapeStyle(Color(red: 0.902, green: 0.0, blue: 0.478)) // #E6007A
        case .uniswap:
            return AnyShapeStyle(Color(red: 1.0, green: 0.0, blue: 0.478)) // #FF007A
        case .litecoin:
            return AnyShapeStyle(Color(red: 0.204, green: 0.365, blue: 0.616)) // #345D9D
        case .shiba:
            return AnyShapeStyle(Color(red: 0.941, green: 0.02, blue: 0.0)) // #F00500
        case .pepe:
            return AnyShapeStyle(Color(red: 0.271, green: 0.545, blue: 0.227)) // #458B3A
        case .sui:
            return AnyShapeStyle(Color(red: 0.302, green: 0.635, blue: 1.0)) // #4DA2FF
        case .near:
            return AnyShapeStyle(Color(red: 0.035, green: 0.035, blue: 0.035))
        case .cosmos:
            return AnyShapeStyle(Color(red: 0.18, green: 0.192, blue: 0.282)) // #2E3148
        case .tether, .usdtDominance:
            return AnyShapeStyle(Color(red: 0.149, green: 0.631, blue: 0.482)) // #26A17B
        case .usdCoin:
            return AnyShapeStyle(Color(red: 0.153, green: 0.459, blue: 0.792)) // #2775CA
        case .total:
            return AnyShapeStyle(Color(red: 0.16, green: 0.38, blue: 1.0)) // #2962FF
        case .total2:
            return AnyShapeStyle(Color(red: 0.42, green: 0.36, blue: 0.91))
        case .total3:
            return AnyShapeStyle(Color(red: 0.05, green: 0.65, blue: 0.91))
        case .dominance:
            return AnyShapeStyle(Color(red: 0.392, green: 0.455, blue: 0.545))
        case .gold:
            return AnyShapeStyle(LinearGradient(
                colors: [Color(red: 1.0, green: 0.85, blue: 0.42), Color(red: 0.79, green: 0.59, blue: 0.0)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        case .silver:
            return AnyShapeStyle(LinearGradient(
                colors: [Color(red: 0.91, green: 0.92, blue: 0.94), Color(red: 0.6, green: 0.63, blue: 0.67)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        case .forex:
            return AnyShapeStyle(Color(red: 0.12, green: 0.17, blue: 0.24))
        case .stockIndex:
            return AnyShapeStyle(Color(red: 0.2, green: 0.255, blue: 0.333))
        case .usStock:
            return AnyShapeStyle(Color(red: 0.118, green: 0.227, blue: 0.541))
        case .iranStock:
            return AnyShapeStyle(LinearGradient(
                colors: [Color(red: 0.06, green: 0.64, blue: 0.5), Color(red: 0.05, green: 0.45, blue: 0.56)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        case .generic:
            return AnyShapeStyle(Color(red: 0.392, green: 0.455, blue: 0.545))
        }
    }

    /// Flat color used for cut-outs inside a mark.
    var cutColor: Color {
        switch self {
        case .solana: return Color(red: 0.42, green: 0.49, blue: 0.95)
        case .gold: return Color(red: 0.87, green: 0.68, blue: 0.13)
        case .silver: return Color(red: 0.68, green: 0.7, blue: 0.74)
        case .iranStock: return Color(red: 0.055, green: 0.55, blue: 0.52)
        case .lido: return Color(red: 0.0, green: 0.639, blue: 1.0)
        case .sui: return Color(red: 0.302, green: 0.635, blue: 1.0)
        case .shiba: return Color(red: 0.941, green: 0.02, blue: 0.0)
        case .pepe: return Color(red: 0.271, green: 0.545, blue: 0.227)
        default: return Color(red: 0.392, green: 0.455, blue: 0.545)
        }
    }
}

// MARK: Path helpers (100x100 design space)

private func wlPoly(_ pts: [(CGFloat, CGFloat)]) -> Path {
    var p = Path()
    guard let first = pts.first else { return p }
    p.move(to: CGPoint(x: first.0, y: first.1))
    for pt in pts.dropFirst() {
        p.addLine(to: CGPoint(x: pt.0, y: pt.1))
    }
    p.closeSubpath()
    return p
}

private func wlCircle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
}

private func wlRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
    Path(CGRect(x: x, y: y, width: w, height: h))
}

private func wlRound(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
}

private func wlPath(_ body: (inout Path) -> Void) -> Path {
    var p = Path()
    body(&p)
    return p
}

private func wlRotateAboutCenter(_ degrees: CGFloat) -> CGAffineTransform {
    CGAffineTransform(translationX: 50, y: 50)
        .rotated(by: degrees * .pi / 180)
        .translatedBy(x: -50, y: -50)
}

// MARK: Asset Logo View

struct WatchlistAssetLogoView: View {
    let symbolID: String
    let category: ChartMarketCategory
    var size: CGFloat = 36

    private static let indexBadgeStyles: [String: (text: String, bg: AnyShapeStyle)] = [
        "TOTAL": ("T", AnyShapeStyle(LinearGradient(colors: [Color(red: 0.16, green: 0.38, blue: 1.0), Color(red: 0.10, green: 0.25, blue: 0.78)], startPoint: .topLeading, endPoint: .bottomTrailing))),
        "TOTAL1": ("T1", AnyShapeStyle(LinearGradient(colors: [Color(red: 0.25, green: 0.44, blue: 0.96), Color(red: 0.18, green: 0.30, blue: 0.72)], startPoint: .topLeading, endPoint: .bottomTrailing))),
        "TOTAL2": ("T2", AnyShapeStyle(LinearGradient(colors: [Color(red: 0.48, green: 0.36, blue: 0.95), Color(red: 0.32, green: 0.22, blue: 0.72)], startPoint: .topLeading, endPoint: .bottomTrailing))),
        "TOTAL3": ("T3", AnyShapeStyle(LinearGradient(colors: [Color(red: 0.06, green: 0.65, blue: 0.91), Color(red: 0.02, green: 0.44, blue: 0.70)], startPoint: .topLeading, endPoint: .bottomTrailing))),
        "OTHERS": ("OTH", AnyShapeStyle(LinearGradient(colors: [Color(red: 0.36, green: 0.41, blue: 0.52), Color(red: 0.20, green: 0.25, blue: 0.33)], startPoint: .topLeading, endPoint: .bottomTrailing))),
        "XAUUSD": ("Au", AnyShapeStyle(LinearGradient(colors: [Color(red: 0.99, green: 0.80, blue: 0.28), Color(red: 0.76, green: 0.52, blue: 0.02)], startPoint: .topLeading, endPoint: .bottomTrailing))),
        "GOLD18IRR": ("Au", AnyShapeStyle(LinearGradient(colors: [Color(red: 0.99, green: 0.80, blue: 0.28), Color(red: 0.76, green: 0.52, blue: 0.02)], startPoint: .topLeading, endPoint: .bottomTrailing))),
        "XAGUSD": ("Ag", AnyShapeStyle(LinearGradient(colors: [Color(red: 0.82, green: 0.85, blue: 0.89), Color(red: 0.48, green: 0.52, blue: 0.58)], startPoint: .topLeading, endPoint: .bottomTrailing)))
    ]

    private static let iranStockBadgeStyles: [String: AnyShapeStyle] = [
        "فولاد": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.14, green: 0.39, blue: 0.66), Color(red: 0.08, green: 0.24, blue: 0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "فملی": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.78, green: 0.39, blue: 0.14), Color(red: 0.55, green: 0.23, blue: 0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "شستا": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.05, green: 0.58, blue: 0.53), Color(red: 0.04, green: 0.38, blue: 0.40)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "فارس": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.08, green: 0.52, blue: 0.70), Color(red: 0.04, green: 0.33, blue: 0.52)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "وبملت": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.76, green: 0.16, blue: 0.22), Color(red: 0.52, green: 0.08, blue: 0.13)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "وتجارت": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.15, green: 0.36, blue: 0.74), Color(red: 0.09, green: 0.21, blue: 0.50)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "شبندر": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.40, green: 0.30, blue: 0.68), Color(red: 0.26, green: 0.18, blue: 0.48)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "شپنا": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.62, green: 0.26, blue: 0.52), Color(red: 0.42, green: 0.15, blue: 0.36)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "خودرو": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.10, green: 0.46, blue: 0.80), Color(red: 0.06, green: 0.28, blue: 0.56)], startPoint: .topLeading, endPoint: .bottomTrailing)),
        "خساپا": AnyShapeStyle(LinearGradient(colors: [Color(red: 0.84, green: 0.45, blue: 0.06), Color(red: 0.62, green: 0.28, blue: 0.02)], startPoint: .topLeading, endPoint: .bottomTrailing))
    ]

    private static let defaultIranStockStyle = AnyShapeStyle(LinearGradient(
        colors: [Color(red: 0.06, green: 0.64, blue: 0.5), Color(red: 0.05, green: 0.45, blue: 0.56)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    ))

    var body: some View {
        let trimmed = symbolID.trimmingCharacters(in: .whitespacesAndNewlines)
        let isIran = category == .iranStocks || ChartSymbolCatalog.isIranStock(trimmed)
        let upperID = isIran ? "" : trimmed.replacingOccurrences(of: "/", with: "").uppercased()
        let kind = WatchlistLogoKind.resolve(symbolID: trimmed, category: category)
        let isBTCQuotePair = !isIran && upperID.hasSuffix("BTC") && upperID.count > 3

        Group {
            if case .forex(let base, let quote) = kind {
                ForexPairLogo(base: base, quote: quote, size: size)
            } else if let badge = Self.indexBadgeStyles[upperID] {
                ZStack {
                    Circle().fill(badge.bg)
                    Text(badge.text)
                        .font(.system(size: size * (badge.text.count >= 3 ? 0.29 : 0.38), weight: .bold))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.65)
                        .lineLimit(1)
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
            } else if isIran {
                ZStack {
                    Circle().fill(Self.iranStockBadgeStyles[trimmed] ?? Self.defaultIranStockStyle)
                    Text(String(trimmed.prefix(2)))
                        .font(.system(size: size * 0.36, weight: .bold))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.65)
                        .lineLimit(1)
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
            } else {
                ZStack {
                    Circle().fill(kind.backgroundStyle)
                    WatchlistLogoMark(kind: kind)
                        .frame(width: size * 0.68, height: size * 0.68)
                        .drawingGroup()
                    if kind == .btcDominance || kind == .usdtDominance {
                        Text(kind == .btcDominance ? "₿" : "₮")
                            .font(.system(size: size * 0.30, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay(alignment: .bottomTrailing) {
                    if isBTCQuotePair {
                        ZStack {
                            Circle()
                                .fill(Color(red: 0.969, green: 0.576, blue: 0.102))
                            Text("₿")
                                .font(.system(size: size * 0.24, weight: .heavy))
                                .foregroundStyle(.white)
                        }
                        .frame(width: size * 0.42, height: size * 0.42)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .offset(x: 2, y: 2)
                    }
                }
            }
        }
        .frame(width: size, height: size)
    }
}

private struct WatchlistLogoMark: View {
    let kind: WatchlistLogoKind

    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 100.0
            let t = CGAffineTransform(scaleX: s, y: s)
            let solidWhite = Color.white
            let cut = kind.cutColor

            switch kind {
            case .bitcoin:
                drawBitcoinMark(context, transform: t, rotation: 0)
            case .bitcoinCash:
                drawBitcoinMark(context, transform: t, rotation: 14)
            case .ethereum, .ethereumClassic:
                let top = wlPoly([(50, 6), (80, 50), (50, 62), (20, 50)])
                let low = wlPoly([(50, 70), (78, 56), (50, 94), (22, 56)])
                context.fill(top.applying(t), with: .color(solidWhite))
                context.fill(low.applying(t), with: .color(solidWhite.opacity(0.82)))
            case .bnb:
                let dark = Color(red: 0.12, green: 0.13, blue: 0.15)
                context.fill(wlPoly([(50, 32), (66, 48), (50, 64), (34, 48)]).applying(t), with: .color(dark))
                context.fill(wlPoly([(50, 6), (60, 16), (50, 26), (40, 16)]).applying(t), with: .color(dark))
                context.fill(wlPoly([(50, 70), (60, 80), (50, 90), (40, 80)]).applying(t), with: .color(dark))
                context.fill(wlPoly([(8, 48), (18, 38), (28, 48), (18, 58)]).applying(t), with: .color(dark))
                context.fill(wlPoly([(72, 48), (82, 38), (92, 48), (82, 58)]).applying(t), with: .color(dark))
            case .solana:
                context.fill(wlPoly([(30, 20), (80, 20), (70, 34), (20, 34)]).applying(t), with: .color(solidWhite))
                context.fill(wlPoly([(20, 44), (70, 44), (80, 58), (30, 58)]).applying(t), with: .color(solidWhite))
                context.fill(wlPoly([(30, 68), (80, 68), (70, 82), (20, 82)]).applying(t), with: .color(solidWhite))
            case .xrp:
                let arc1 = wlPath { p in
                    p.move(to: CGPoint(x: 24, y: 26))
                    p.addQuadCurve(to: CGPoint(x: 76, y: 26), control: CGPoint(x: 50, y: 62))
                }
                let arc2 = wlPath { p in
                    p.move(to: CGPoint(x: 24, y: 74))
                    p.addQuadCurve(to: CGPoint(x: 76, y: 74), control: CGPoint(x: 50, y: 38))
                }
                let stroke = StrokeStyle(lineWidth: 11 * s, lineCap: .round, lineJoin: .round)
                context.stroke(arc1.applying(t), with: .color(solidWhite), style: stroke)
                context.stroke(arc2.applying(t), with: .color(solidWhite), style: stroke)
            case .dogecoin:
                var outer = wlPath { p in
                    p.move(to: CGPoint(x: 34, y: 20))
                    p.addLine(to: CGPoint(x: 52, y: 20))
                    p.addCurve(to: CGPoint(x: 52, y: 80), control1: CGPoint(x: 88, y: 20), control2: CGPoint(x: 88, y: 80))
                    p.addLine(to: CGPoint(x: 34, y: 80))
                    p.closeSubpath()
                }
                outer.addPath(wlPath { p in
                    p.move(to: CGPoint(x: 48, y: 32))
                    p.addLine(to: CGPoint(x: 54, y: 32))
                    p.addCurve(to: CGPoint(x: 54, y: 68), control1: CGPoint(x: 74, y: 32), control2: CGPoint(x: 74, y: 68))
                    p.addLine(to: CGPoint(x: 48, y: 68))
                    p.closeSubpath()
                })
                context.fill(outer.applying(t), with: .color(solidWhite), style: FillStyle(eoFill: true))
                context.fill(wlRound(22, 45, 44, 10, 3).applying(t), with: .color(solidWhite))
            case .cardano:
                var dots = wlCircle(50, 50, 9)
                for i in 0..<6 {
                    let a = Double(i) * Double.pi / 3.0 + Double.pi / 6.0
                    dots.addPath(wlCircle(50 + CGFloat(cos(a)) * 27, 50 + CGFloat(sin(a)) * 27, 5.5))
                }
                context.fill(dots.applying(t), with: .color(solidWhite))
            case .tron:
                let tri = wlPoly([(50, 16), (86, 80), (14, 80)])
                context.stroke(tri.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 11 * s, lineJoin: .round))
            case .lido:
                var drop = wlCircle(50, 62, 25)
                drop.addPath(wlPoly([(50, 8), (28, 58), (72, 58)]))
                context.fill(drop.applying(t), with: .color(solidWhite))
                context.fill(wlCircle(50, 62, 12).applying(t), with: .color(cut))
            case .avalanche:
                var tri = wlPoly([(50, 14), (90, 84), (10, 84)])
                tri.addPath(wlPoly([(50, 46), (70, 82), (30, 82)]))
                context.fill(tri.applying(t), with: .color(solidWhite), style: FillStyle(eoFill: true))
            case .chainlink:
                var hex = wlPoly([(50, 10), (84, 30), (84, 70), (50, 90), (16, 70), (16, 30)])
                hex.addPath(wlPoly([(50, 28), (68, 38), (68, 62), (50, 72), (32, 62), (32, 38)]))
                context.fill(hex.applying(t), with: .color(solidWhite), style: FillStyle(eoFill: true))
            case .polkadot:
                var dots = Path()
                for i in 0..<6 {
                    let a = Double(i) * Double.pi / 3.0 - Double.pi / 2.0
                    dots.addPath(wlCircle(50 + CGFloat(cos(a)) * 27, 50 + CGFloat(sin(a)) * 27, 11))
                }
                context.fill(dots.applying(t), with: .color(solidWhite))
            case .uniswap:
                let arc = wlPath { p in
                    p.move(to: CGPoint(x: 24, y: 36))
                    p.addCurve(to: CGPoint(x: 76, y: 36), control1: CGPoint(x: 26, y: 94), control2: CGPoint(x: 74, y: 94))
                }
                context.stroke(arc.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 15 * s, lineCap: .round))
                context.fill(wlCircle(50, 24, 7).applying(t), with: .color(solidWhite))
            case .litecoin:
                let stroke = StrokeStyle(lineWidth: 13 * s, lineCap: .round, lineJoin: .round)
                let stem = wlPath { p in
                    p.move(to: CGPoint(x: 40, y: 18))
                    p.addLine(to: CGPoint(x: 40, y: 80))
                    p.addLine(to: CGPoint(x: 76, y: 80))
                }
                let slash = wlPath { p in
                    p.move(to: CGPoint(x: 24, y: 62))
                    p.addLine(to: CGPoint(x: 66, y: 50))
                }
                context.stroke(stem.applying(t), with: .color(solidWhite), style: stroke)
                context.stroke(slash.applying(t), with: .color(solidWhite), style: stroke)
            case .shiba:
                var mark = wlCircle(50, 58, 26)
                mark.addPath(wlPoly([(26, 44), (36, 14), (48, 40)]))
                mark.addPath(wlPoly([(74, 44), (64, 14), (52, 40)]))
                context.fill(mark.applying(t), with: .color(solidWhite))
                var eyes = wlCircle(40, 56, 4.5)
                eyes.addPath(wlCircle(60, 56, 4.5))
                eyes.addPath(wlRound(42, 66, 16, 8, 4))
                context.fill(eyes.applying(t), with: .color(cut))
            case .pepe:
                var head = wlCircle(50, 62, 26)
                head.addPath(wlCircle(36, 38, 14))
                head.addPath(wlCircle(64, 38, 14))
                context.fill(head.applying(t), with: .color(solidWhite))
                var pupils = wlCircle(36, 38, 5)
                pupils.addPath(wlCircle(64, 38, 5))
                pupils.addPath(wlRound(30, 68, 40, 7, 3.5))
                context.fill(pupils.applying(t), with: .color(cut))
            case .sui:
                var drop = wlCircle(50, 62, 26)
                drop.addPath(wlPoly([(50, 8), (26, 60), (74, 60)]))
                context.fill(drop.applying(t), with: .color(solidWhite))
                var wave = wlPath { p in
                    p.move(to: CGPoint(x: 32, y: 60))
                    p.addQuadCurve(to: CGPoint(x: 50, y: 60), control: CGPoint(x: 41, y: 52))
                    p.addQuadCurve(to: CGPoint(x: 68, y: 60), control: CGPoint(x: 59, y: 68))
                }
                wave.addPath(wlPath { p in
                    p.move(to: CGPoint(x: 32, y: 74))
                    p.addQuadCurve(to: CGPoint(x: 50, y: 74), control: CGPoint(x: 41, y: 66))
                    p.addQuadCurve(to: CGPoint(x: 68, y: 74), control: CGPoint(x: 59, y: 82))
                })
                context.stroke(wave.applying(t), with: .color(cut), style: StrokeStyle(lineWidth: 6 * s, lineCap: .round))
            case .near:
                var bars = wlRound(18, 16, 16, 68, 8)
                bars.addPath(wlRound(66, 16, 16, 68, 8))
                context.fill(bars.applying(t), with: .color(solidWhite))
                context.fill(wlPoly([(26, 24), (44, 24), (74, 76), (56, 76)]).applying(t), with: .color(solidWhite))
            case .cosmos:
                let stroke = StrokeStyle(lineWidth: 7 * s, lineCap: .round)
                for deg in [0.0, 60.0, 120.0] {
                    let orbit = Path(ellipseIn: CGRect(x: 14, y: 34, width: 72, height: 32))
                    let rot = wlRotateAboutCenter(CGFloat(deg))
                    context.stroke(orbit.applying(rot).applying(t), with: .color(solidWhite), style: stroke)
                }
                context.fill(wlCircle(50, 50, 9).applying(t), with: .color(solidWhite))
            case .tether:
                context.fill(wlRound(20, 22, 60, 14, 4).applying(t), with: .color(solidWhite))
                context.fill(wlRound(43, 22, 14, 60, 4).applying(t), with: .color(solidWhite))
                let ring = Path(ellipseIn: CGRect(x: 16, y: 38, width: 68, height: 26))
                context.stroke(ring.applying(t), with: .color(cut), style: StrokeStyle(lineWidth: 7 * s))
            case .usdCoin:
                let ring = Path(ellipseIn: CGRect(x: 16, y: 16, width: 68, height: 68))
                context.stroke(ring.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 9 * s))
                let curve = wlPath { p in
                    p.move(to: CGPoint(x: 62, y: 34))
                    p.addQuadCurve(to: CGPoint(x: 38, y: 50), control: CGPoint(x: 32, y: 34))
                    p.addQuadCurve(to: CGPoint(x: 62, y: 66), control: CGPoint(x: 68, y: 50))
                }
                context.stroke(curve.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 8 * s, lineCap: .round))
            case .total, .total2, .total3:
                var bars = wlRound(18, 62, 16, 24, 4)
                bars.addPath(wlRound(42, 46, 16, 40, 4))
                bars.addPath(wlRound(66, 28, 16, 58, 4))
                context.fill(bars.applying(t), with: .color(solidWhite))
                let arrow = wlPath { p in
                    p.move(to: CGPoint(x: 66, y: 16))
                    p.addLine(to: CGPoint(x: 82, y: 16))
                    p.addLine(to: CGPoint(x: 82, y: 32))
                }
                context.stroke(arrow.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 6 * s, lineCap: .round, lineJoin: .round))
            case .btcDominance, .usdtDominance, .dominance:
                let track = Path(ellipseIn: CGRect(x: 10, y: 10, width: 80, height: 80))
                context.stroke(track.applying(t), with: .color(solidWhite.opacity(0.32)), style: StrokeStyle(lineWidth: 11 * s))
                var arc = Path()
                arc.addArc(center: CGPoint(x: 50, y: 50), radius: 40, startAngle: .degrees(-90), endAngle: .degrees(145), clockwise: false)
                context.stroke(arc.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 11 * s, lineCap: .round))
                if kind == .dominance {
                    context.fill(wlCircle(50, 50, 10).applying(t), with: .color(solidWhite))
                }
            case .gold, .silver:
                let ingotColor: Color = kind == .gold
                    ? Color(red: 1.0, green: 0.95, blue: 0.72)
                    : Color(red: 0.96, green: 0.97, blue: 0.99)
                let ingot = wlPoly([(14, 76), (86, 76), (72, 40), (28, 40)])
                context.fill(ingot.applying(t), with: .color(ingotColor))
                let line = wlPath { p in
                    p.move(to: CGPoint(x: 26, y: 52))
                    p.addLine(to: CGPoint(x: 74, y: 52))
                }
                context.stroke(line.applying(t), with: .color(cut.opacity(0.55)), style: StrokeStyle(lineWidth: 5 * s, lineCap: .round))
                context.fill(wlPoly([(40, 44), (50, 44), (50, 48), (40, 48)]).applying(t), with: .color(cut.opacity(0.5)))
            case .stockIndex:
                let zig = wlPath { p in
                    p.move(to: CGPoint(x: 14, y: 70))
                    p.addLine(to: CGPoint(x: 36, y: 48))
                    p.addLine(to: CGPoint(x: 52, y: 60))
                    p.addLine(to: CGPoint(x: 80, y: 26))
                }
                context.stroke(zig.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 9 * s, lineCap: .round, lineJoin: .round))
                context.fill(wlCircle(80, 26, 8).applying(t), with: .color(solidWhite))
            case .usStock:
                var bars = wlRound(20, 54, 14, 30, 3)
                bars.addPath(wlRound(43, 40, 14, 44, 3))
                bars.addPath(wlRound(66, 24, 14, 60, 3))
                context.fill(bars.applying(t), with: .color(solidWhite))
            case .iranStock:
                let st = StrokeStyle(lineWidth: 13 * s, lineCap: .round, lineJoin: .round)
                let c1 = wlPath { p in
                    p.move(to: CGPoint(x: 20, y: 54))
                    p.addLine(to: CGPoint(x: 50, y: 26))
                    p.addLine(to: CGPoint(x: 80, y: 54))
                }
                let c2 = wlPath { p in
                    p.move(to: CGPoint(x: 20, y: 80))
                    p.addLine(to: CGPoint(x: 50, y: 52))
                    p.addLine(to: CGPoint(x: 80, y: 80))
                }
                context.stroke(c1.applying(t), with: .color(solidWhite), style: st)
                context.stroke(c2.applying(t), with: .color(solidWhite.opacity(0.78)), style: st)
            case .forex, .generic:
                let hex = wlPoly([(50, 14), (82, 50), (50, 86), (18, 50)])
                context.stroke(hex.applying(t), with: .color(solidWhite), style: StrokeStyle(lineWidth: 9 * s, lineJoin: .round))
                context.fill(wlCircle(50, 50, 9).applying(t), with: .color(solidWhite))
            }
        }
    }
}

private func drawBitcoinMark(_ context: GraphicsContext, transform t: CGAffineTransform, rotation: CGFloat) {
    let rot = wlRotateAboutCenter(rotation).concatenating(t)
    var body = wlRound(31, 20, 16, 60, 5)
    body.addPath(wlRound(31, 20, 38, 28, 14))
    body.addPath(wlRound(31, 50, 44, 30, 15))
    var holes = wlRound(47, 28, 14, 12, 4)
    holes.addPath(wlRound(47, 58, 18, 12, 4))
    body.addPath(holes)
    context.fill(body.applying(rot), with: .color(.white), style: FillStyle(eoFill: true))
    var ticks = wlRound(38, 10, 7, 14, 3)
    ticks.addPath(wlRound(52, 10, 7, 14, 3))
    ticks.addPath(wlRound(38, 76, 7, 14, 3))
    ticks.addPath(wlRound(52, 76, 7, 14, 3))
    context.fill(ticks.applying(rot), with: .color(.white))
}

// MARK: Forex Pair Logo (two overlapping vector flags)

private struct ForexPairLogo: View {
    let base: String
    let quote: String
    var size: CGFloat = 36

    var body: some View {
        let flagSize = size * 0.66
        ZStack {
            Circle().fill(Color(red: 0.12, green: 0.17, blue: 0.24))
            CurrencyFlagView(code: base)
                .frame(width: flagSize, height: flagSize)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 1.5))
                .offset(x: -size * 0.13, y: -size * 0.13)
            CurrencyFlagView(code: quote)
                .frame(width: flagSize, height: flagSize)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 1.5))
                .offset(x: size * 0.13, y: size * 0.13)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .drawingGroup()
    }
}

private struct CurrencyFlagView: View {
    let code: String

    private var upper: String { code.uppercased() }

    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 100.0
            let t = CGAffineTransform(scaleX: s, y: s)
            let full = wlRect(0, 0, 100, 100)

            switch upper {
            case "USD":
                context.fill(full.applying(t), with: .color(.white))
                for i in stride(from: 0, to: 7, by: 2) {
                    context.fill(wlRect(0, CGFloat(i) * 100 / 7, 100, 100 / 7).applying(t), with: .color(Color(red: 0.72, green: 0.12, blue: 0.2)))
                }
                context.fill(wlRect(0, 0, 52, 44).applying(t), with: .color(Color(red: 0.1, green: 0.19, blue: 0.42)))
                for r in 0..<2 {
                    for c in 0..<3 {
                        context.fill(wlCircle(12 + CGFloat(c) * 14, 12 + CGFloat(r) * 16, 3.2).applying(t), with: .color(.white))
                    }
                }
            case "EUR":
                context.fill(full.applying(t), with: .color(Color(red: 0.0, green: 0.2, blue: 0.6)))
                for i in 0..<8 {
                    let a = Double(i) * Double.pi / 4.0
                    context.fill(wlCircle(50 + CGFloat(cos(a)) * 27, 50 + CGFloat(sin(a)) * 27, 5).applying(t), with: .color(Color(red: 1.0, green: 0.82, blue: 0.16)))
                }
            case "GBP":
                context.fill(full.applying(t), with: .color(Color(red: 0.0, green: 0.13, blue: 0.4)))
                let diagStroke = StrokeStyle(lineWidth: 17 * s)
                let d1 = wlPath { p in
                    p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 100, y: 100))
                }
                let d2 = wlPath { p in
                    p.move(to: CGPoint(x: 100, y: 0)); p.addLine(to: CGPoint(x: 0, y: 100))
                }
                context.stroke(d1.applying(t), with: .color(.white), style: diagStroke)
                context.stroke(d2.applying(t), with: .color(.white), style: diagStroke)
                let thinRed = StrokeStyle(lineWidth: 8 * s)
                context.stroke(d1.applying(t), with: .color(Color(red: 0.78, green: 0.07, blue: 0.18)), style: thinRed)
                context.stroke(d2.applying(t), with: .color(Color(red: 0.78, green: 0.07, blue: 0.18)), style: thinRed)
                context.fill(wlRect(38, 0, 24, 100).applying(t), with: .color(.white))
                context.fill(wlRect(0, 38, 100, 24).applying(t), with: .color(.white))
                context.fill(wlRect(43, 0, 14, 100).applying(t), with: .color(Color(red: 0.78, green: 0.07, blue: 0.18)))
                context.fill(wlRect(0, 43, 100, 14).applying(t), with: .color(Color(red: 0.78, green: 0.07, blue: 0.18)))
            case "JPY":
                context.fill(full.applying(t), with: .color(.white))
                context.fill(wlCircle(50, 50, 28).applying(t), with: .color(Color(red: 0.74, green: 0.0, blue: 0.16)))
            case "CHF":
                context.fill(full.applying(t), with: .color(Color(red: 0.84, green: 0.08, blue: 0.12)))
                context.fill(wlRect(42, 22, 16, 56).applying(t), with: .color(.white))
                context.fill(wlRect(22, 42, 56, 16).applying(t), with: .color(.white))
            case "CAD":
                context.fill(full.applying(t), with: .color(.white))
                context.fill(wlRect(0, 0, 26, 100).applying(t), with: .color(Color(red: 0.85, green: 0.1, blue: 0.15)))
                context.fill(wlRect(74, 0, 26, 100).applying(t), with: .color(Color(red: 0.85, green: 0.1, blue: 0.15)))
                context.fill(wlPoly([(50, 26), (58, 42), (70, 38), (64, 54), (72, 62), (56, 62), (52, 78), (50, 84), (48, 78), (44, 62), (28, 62), (36, 54), (30, 38), (42, 42)]).applying(t), with: .color(Color(red: 0.85, green: 0.1, blue: 0.15)))
            case "AUD", "NZD":
                context.fill(full.applying(t), with: .color(Color(red: 0.0, green: 0.14, blue: 0.49)))
                let jk = StrokeStyle(lineWidth: 9 * s)
                var c1 = wlPath { p in p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 46, y: 46)) }
                var c2 = wlPath { p in p.move(to: CGPoint(x: 46, y: 0)); p.addLine(to: CGPoint(x: 0, y: 46)) }
                context.stroke(c1.applying(t), with: .color(.white), style: jk)
                context.stroke(c2.applying(t), with: .color(.white), style: jk)
                c1 = wlPath { p in p.move(to: CGPoint(x: 23, y: 0)); p.addLine(to: CGPoint(x: 23, y: 46)) }
                c2 = wlPath { p in p.move(to: CGPoint(x: 0, y: 23)); p.addLine(to: CGPoint(x: 46, y: 23)) }
                context.stroke(c1.applying(t), with: .color(.white), style: jk)
                context.stroke(c2.applying(t), with: .color(.white), style: jk)
                let starColor: Color = upper == "AUD" ? .white : Color(red: 0.8, green: 0.1, blue: 0.15)
                context.fill(wlCircle(72, 22, 6).applying(t), with: .color(starColor))
                context.fill(wlCircle(82, 42, 4.5).applying(t), with: .color(starColor))
                context.fill(wlCircle(72, 62, 4.5).applying(t), with: .color(starColor))
                context.fill(wlCircle(56, 78, 5).applying(t), with: .color(starColor))
            case "CNY":
                context.fill(full.applying(t), with: .color(Color(red: 0.87, green: 0.16, blue: 0.06)))
                context.fill(wlCircle(28, 30, 15).applying(t), with: .color(Color(red: 1.0, green: 0.87, blue: 0.26)))
                context.fill(wlCircle(56, 16, 5).applying(t), with: .color(Color(red: 1.0, green: 0.87, blue: 0.26)))
                context.fill(wlCircle(64, 30, 5).applying(t), with: .color(Color(red: 1.0, green: 0.87, blue: 0.26)))
                context.fill(wlCircle(60, 46, 5).applying(t), with: .color(Color(red: 1.0, green: 0.87, blue: 0.26)))
                context.fill(wlCircle(50, 60, 5).applying(t), with: .color(Color(red: 1.0, green: 0.87, blue: 0.26)))
            default:
                context.fill(full.applying(t), with: .color(Color(red: 0.39, green: 0.45, blue: 0.55)))
                context.fill(wlCircle(50, 50, 30).applying(t), with: .color(.white.opacity(0.85)))
                context.fill(Path(ellipseIn: CGRect(x: 38, y: 20, width: 24, height: 60)).applying(t), with: .color(Color(red: 0.39, green: 0.45, blue: 0.55)))
                context.fill(wlRect(20, 46, 60, 8).applying(t), with: .color(Color(red: 0.39, green: 0.45, blue: 0.55)))
            }
        }
    }
}

// MARK: - Main Watchlist Tab (TradingView-Style, LTR)

struct WatchlistView: View {
    @ObservedObject var vm: SignalsViewModel
    @ObservedObject var store: WatchlistStore
    var isActive: Bool = true

    @Environment(\.scenePhase) private var scenePhase
    @State private var searchText = ""
    @State private var selectedFlagFilter: WatchlistFlag? = nil
    @State private var onlyWithSignals = false
    @State private var showAddSheet = false
    @State private var showSettings = false
    @State private var showNewListAlert = false
    @State private var newListTitle = ""
    @State private var selectedItem: WatchlistItem?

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

    private var signalMatchCountInList: Int {
        store.currentItems.filter { !vm.liveSignals(forSymbol: $0.id).isEmpty }.count
    }

    private var flagCounts: [(flag: WatchlistFlag, count: Int)] {
        WatchlistFlag.allCases.filter { $0 != .none }.map { flag in
            (flag, store.currentItems.filter { $0.flag == flag }.count)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterStrip

                if filteredItems.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(filteredItems) { item in
                            let live = vm.liveSignals(forSymbol: item.id)
                            Button {
                                selectedItem = item
                            } label: {
                                WatchlistRowView(
                                    item: item,
                                    quote: store.quote(for: item.id),
                                    liveSignals: live
                                )
                            }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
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
                                .tint(WatchlistPalette.accent)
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

                                Menu {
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
                                } label: {
                                    Label("نشان‌گذاری رنگی", systemImage: "bookmark")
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
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .refreshable {
                        await store.refreshQuotes(baseURL: vm.cleanedBaseURL, activeSignals: vm.signals)
                    }
                }
            }
            .background(Color(.systemBackground))
            .searchable(text: $searchText, prompt: "جست‌وجوی نماد")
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
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.primary)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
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
        .environment(\.layoutDirection, .leftToRight)
    }

    @ViewBuilder
    private var emptyState: some View {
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
    }

    @ViewBuilder
    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(
                    title: "همه",
                    count: store.currentItems.count,
                    isSelected: selectedFlagFilter == nil && !onlyWithSignals
                ) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selectedFlagFilter = nil
                        onlyWithSignals = false
                    }
                }

                filterPill(
                    title: "سیگنال",
                    count: signalMatchCountInList,
                    dotColor: WatchlistPalette.up,
                    isSelected: onlyWithSignals
                ) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        onlyWithSignals.toggle()
                    }
                }

                ForEach(flagCounts, id: \.flag) { entry in
                    bookmarkFilterButton(flag: entry.flag, count: entry.count)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color(.systemBackground))
        .overlay(alignment: .bottom) {
            Rectangle().fill(WatchlistPalette.divider).frame(height: 0.5)
        }
    }

    @ViewBuilder
    private func filterPill(
        title: String,
        count: Int,
        dotColor: Color? = nil,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                Text("\(count)")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .opacity(0.65)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                isSelected ? WatchlistPalette.accent.opacity(0.14) : Color.secondary.opacity(0.08),
                in: Capsule()
            )
            .foregroundStyle(isSelected ? WatchlistPalette.accent : Color.primary)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func bookmarkFilterButton(flag: WatchlistFlag, count: Int) -> some View {
        let isSelected = selectedFlagFilter == flag
        let isAvailable = count > 0 || isSelected
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selectedFlagFilter = isSelected ? nil : flag
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isSelected ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(flag.color)
                Text("\(count)")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? flag.color : Color.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                isSelected ? flag.color.opacity(0.14) : Color.secondary.opacity(0.08),
                in: Capsule()
            )
            .opacity(isAvailable ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable)
    }
}

// MARK: - TradingView-Style Row

private struct WatchlistRowView: View {
    let item: WatchlistItem
    let quote: CandleFeed.DailyQuoteSnapshot?
    let liveSignals: [OteSignal]

    private var primarySignal: OteSignal? { liveSignals.first }

    private static let posix = Locale(identifier: "en_US_POSIX")
    private static let integerStyle = FloatingPointFormatStyle<Double>(locale: posix)
        .grouping(.automatic)
        .precision(.fractionLength(0))

    private var isMarketCapIndex: Bool {
        let u = item.id.uppercased()
        return u == "TOTAL" || u == "TOTAL1" || u == "TOTAL2" || u == "TOTAL3" || u == "OTHERS"
    }

    private var isDominanceIndex: Bool {
        let u = item.id.uppercased()
        return u.hasSuffix(".D")
    }

    var body: some View {
        HStack(spacing: 10) {
            WatchlistAssetLogoView(symbolID: item.id, category: item.category, size: 36)
                .overlay(alignment: .bottomTrailing) {
                    if item.flag != .none {
                        Circle()
                            .fill(item.flag.color)
                            .frame(width: 11, height: 11)
                            .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
                            .offset(x: 2, y: 2)
                    }
                }

            // Symbol + company / asset name
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.displaySymbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .environment(\.layoutDirection, item.isIranStock ? .rightToLeft : .leftToRight)

                    if let sig = primarySignal {
                        Circle()
                            .fill(sig.isBuy ? WatchlistPalette.up : WatchlistPalette.down)
                            .frame(width: 6, height: 6)
                    }
                }

                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .environment(\.layoutDirection, .leftToRight)
            }

            Spacer(minLength: 8)

            // Price + daily change %
            VStack(alignment: .trailing, spacing: 2) {
                if let quote {
                    Text(formattedPrice(quote.price))
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .environment(\.layoutDirection, .leftToRight)

                    let isUp = quote.changePct >= 0
                    let color = isUp ? WatchlistPalette.up : WatchlistPalette.down
                    Text(formattedPct(quote.changePct))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .environment(\.layoutDirection, .leftToRight)
                } else {
                    Text("—")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text(" ")
                        .font(.system(size: 12))
                }
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        if item.isIranStock {
            return item.faName.isEmpty ? item.name : item.faName
        }
        let display = item.name.isEmpty ? item.faName : item.name
        // TradingView shows e.g. "Bitcoin · Crypto" — keep it short and English-first.
        return display
    }

    private func formattedPrice(_ value: Double) -> String {
        if item.isIranStock {
            return value.formatted(Self.integerStyle)
        }
        if isMarketCapIndex {
            // Server returns billions USD: >= 1000B shown as T (e.g. 1.790T), below as B (e.g. 824.02B)
            if value >= 1000 {
                return String(format: "%.3fT", value / 1000.0)
            }
            return String(format: "%.2fB", value)
        }
        if isDominanceIndex {
            return String(format: "%.2f%%", value)
        }
        return chartFormatPrice(value)
    }

    private func formattedPct(_ value: Double) -> String {
        let sign = value >= 0 ? "+" : "-"
        return sign + String(format: "%.2f%%", abs(value))
    }
}

// MARK: - Symbol Detail Sheet (TradingView-Style Quick Chart + OTE Overlay)

private struct WatchlistSymbolDetailSheet: View {
    let item: WatchlistItem
    @ObservedObject var vm: SignalsViewModel
    @ObservedObject var store: WatchlistStore

    @Environment(\.dismiss) private var dismiss
    @State private var interval: String
    @State private var activeAnalysis: AnalysisGeometry?
    @State private var selectedSignalSheet: OteSignal?
    @State private var showFlagMenu = false

    @AppStorage("trade_rr_ratio") private var rrRatio = 1.0
    @AppStorage("trade_wave_buffer_pct") private var waveBuffer = 2.0
    @AppStorage("trade_price_buffer_pct") private var priceBuffer = 0.05

    private static let posix = Locale(identifier: "en_US_POSIX")
    private static let integerStyle = FloatingPointFormatStyle<Double>(locale: posix)
        .grouping(.automatic)
        .precision(.fractionLength(0))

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

    private var isMarketCapIndex: Bool {
        let u = item.id.uppercased()
        return u == "TOTAL" || u == "TOTAL1" || u == "TOTAL2" || u == "TOTAL3" || u == "OTHERS"
    }

    private var isDominanceIndex: Bool {
        item.id.uppercased().hasSuffix(".D")
    }

    var body: some View {
        let quote = store.quote(for: item.id)
        let signal = activeSignal
        let trade = signal.flatMap { sig in vm.tradeStore.trades.first { $0.signalId == sig.id } }
        let previewPlan = signal.flatMap { sig in
            try? TradePlan.make(signal: sig, entry: sig.price, ratio: rrRatio, waveBuffer: waveBuffer, priceBuffer: priceBuffer)
        }
        let levels = trade.map { TradePositionLevels(trade: $0) } ?? previewPlan.map { TradePositionLevels(plan: $0) }

        VStack(spacing: 0) {
            header
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    quoteBlock(quote: quote, signal: signal)

                    if let signal {
                        signalRow(signal)
                    }

                    LiveChartPanel(
                        baseURL: vm.cleanedBaseURL,
                        symbol: item.id,
                        interval: effectiveInterval,
                        overlay: signal?.chartOverlay,
                        fixedHeight: 340,
                        isActive: true,
                        analysis: activeAnalysis,
                        signal: signal,
                        tradeLevels: levels,
                        registeredTrade: trade,
                        usesServerStyle: false
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(WatchlistPalette.divider, lineWidth: 0.5))

                    intervalBar
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    vm.openChart(symbol: item.id, timeframe: effectiveInterval, signalID: signal?.id)
                    dismiss()
                } label: {
                    Text("باز کردن چارت")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .background(WatchlistPalette.accent, in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 6)
                .background(.bar)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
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
                guard !Task.isCancelled else { return }
                activeAnalysis = cached.signal.geometry
            } else if let fresh = try? await SignalAnalysisService.loadLive(
                baseURL: vm.cleanedBaseURL,
                signalID: target.id,
                symbol: target.symbol,
                timeframe: target.timeframe,
                wide: false
            ) {
                guard !Task.isCancelled else { return }
                activeAnalysis = fresh.signal.geometry
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            WatchlistAssetLogoView(symbolID: item.id, category: item.category, size: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.displaySymbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .environment(\.layoutDirection, item.isIranStock ? .rightToLeft : .leftToRight)
                Text(item.name.isEmpty ? item.faName : item.name)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                showFlagMenu = true
            } label: {
                Image(systemName: currentFlag == .none ? "bookmark" : "bookmark.fill")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(currentFlag == .none ? Color.secondary : currentFlag.color)
                    .frame(width: 34, height: 34)
            }
            .confirmationDialog("نشان‌گذاری نماد", isPresented: $showFlagMenu, titleVisibility: .visible) {
                ForEach(WatchlistFlag.allCases) { flag in
                    Button(flag.title) {
                        store.setFlag(flag, forSymbolID: item.id)
                    }
                }
                Button("حذف از واچ‌لیست", role: .destructive) {
                    store.removeSymbol(id: item.id)
                    dismiss()
                }
                Button("انصراف", role: .cancel) {}
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Color.secondary.opacity(0.12), in: Circle())
            }
            .accessibilityLabel("بستن")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: Quote Block

    @ViewBuilder
    private func quoteBlock(quote: CandleFeed.DailyQuoteSnapshot?, signal: OteSignal?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let quote {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(formattedPrice(quote.price))
                        .font(.system(size: 30, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    Text(unitLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let sig = signal ?? symbolSignals.first {
                        Button {
                            selectedSignalSheet = sig
                        } label: {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(sig.isBuy ? WatchlistPalette.up : WatchlistPalette.down)
                                    .frame(width: 6, height: 6)
                                Text("OTE \(sig.tfLabel)")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background((sig.isBuy ? WatchlistPalette.up : WatchlistPalette.down).opacity(0.12), in: Capsule())
                            .foregroundStyle(sig.isBuy ? WatchlistPalette.up : WatchlistPalette.down)
                        }
                        .buttonStyle(.plain)
                    }
                }

                let isUp = quote.changePct >= 0
                let color = isUp ? WatchlistPalette.up : WatchlistPalette.down
                HStack(spacing: 6) {
                    Text(formattedDelta(quote.change))
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(color)
                    Text("(\(formattedPct(quote.changePct)))")
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(color)
                    Text(periodLabel)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            } else {
                Text("—")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.tertiary)
                Text("در حال دریافت قیمت…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var unitLabel: String {
        if item.isIranStock { return "ریال" }
        let u = item.id.uppercased()
        if u.hasSuffix("USDT") { return "USDT" }
        if u.hasSuffix("BTC") { return "BTC" }
        if isMarketCapIndex { return "USD" }
        if isDominanceIndex { return "" }
        if u.hasSuffix("USD") { return "USD" }
        return ""
    }

    private var periodLabel: String {
        item.isIranStock ? "امروز" : "۲۴ ساعته"
    }

    private func formattedPrice(_ value: Double) -> String {
        if item.isIranStock {
            return value.formatted(Self.integerStyle)
        }
        if isMarketCapIndex {
            return value >= 1000 ? String(format: "%.3fT", value / 1000.0) : String(format: "%.2fB", value)
        }
        if isDominanceIndex {
            return String(format: "%.2f%%", value)
        }
        return chartFormatPrice(value)
    }

    private func formattedDelta(_ value: Double) -> String {
        let sign = value >= 0 ? "+" : "-"
        let mag = abs(value)
        let body: String
        if item.isIranStock {
            body = mag.formatted(Self.integerStyle)
        } else if isMarketCapIndex {
            body = mag >= 1000 ? String(format: "%.3fT", mag / 1000.0) : String(format: "%.2fB", mag)
        } else if isDominanceIndex {
            body = String(format: "%.2f%%", mag)
        } else {
            body = chartFormatPrice(mag)
        }
        return sign + body
    }

    private func formattedPct(_ value: Double) -> String {
        let sign = value >= 0 ? "+" : "-"
        return sign + String(format: "%.2f%%", abs(value))
    }

    @ViewBuilder
    private func signalRow(_ signal: OteSignal) -> some View {
        Button {
            selectedSignalSheet = signal
        } label: {
            HStack(spacing: 8) {
                Image(systemName: signal.isBuy ? "arrow.up.right.circle.fill" : "arrow.down.right.circle.fill")
                    .foregroundStyle(signal.isBuy ? WatchlistPalette.up : WatchlistPalette.down)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(signal.label) · \(signal.isBuy ? "خرید" : "فروش")")
                        .font(.system(size: 13, weight: .semibold))
                    if let pct = signal.retracementPct {
                        Text("اصلاح \(Int(pct.rounded()))%")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(10)
            .background((signal.isBuy ? WatchlistPalette.up : WatchlistPalette.down).opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private var intervalBar: some View {
        HStack(spacing: 4) {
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
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        if hasSig {
                            Circle()
                                .fill(WatchlistPalette.up)
                                .frame(width: 5, height: 5)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(isSelected ? Color.secondary.opacity(0.14) : Color.clear)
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
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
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
        guard !cleaned.isEmpty else { return nil }
        if !isPersian {
            let valid = cleaned.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "=" || $0 == ":" || $0 == "_" }
            guard valid else { return nil }
        }
        guard ChartSymbolCatalog.entry(for: cleaned) == nil else { return nil }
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
        let existingKeys = Set(store.currentItems.map { store.normalizedKey(for: $0.id) })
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
                        let exists = existingKeys.contains(store.normalizedKey(for: custom.id))
                        Section("افزودن نماد دلخواه") {
                            Button {
                                store.toggleSymbol(custom)
                            } label: {
                                HStack(spacing: 10) {
                                    WatchlistAssetLogoView(symbolID: custom.id, category: custom.category, size: 32)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(custom.ticker).font(.system(size: 15, weight: .semibold))
                                        Text(custom.faName).font(.system(size: 12)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: exists ? "checkmark.circle.fill" : "plus.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(exists ? WatchlistPalette.up : WatchlistPalette.accent)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    ForEach(sections, id: \.title) { section in
                        Section(section.title) {
                            ForEach(section.entries) { entry in
                                let exists = existingKeys.contains(store.normalizedKey(for: entry.id))
                                let hasLive = !vm.liveSignals(forSymbol: entry.id).isEmpty
                                Button {
                                    store.toggleSymbol(entry)
                                } label: {
                                    HStack(spacing: 10) {
                                        WatchlistAssetLogoView(symbolID: entry.id, category: entry.category, size: 32)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 5) {
                                                Text(entry.ticker)
                                                    .font(.system(size: 15, weight: .semibold))
                                                    .environment(\.layoutDirection, entry.isIranStock ? .rightToLeft : .leftToRight)
                                                if hasLive {
                                                    Circle().fill(WatchlistPalette.up).frame(width: 6, height: 6)
                                                }
                                            }
                                            Text(entry.faName)
                                                .font(.system(size: 12))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: exists ? "checkmark.circle.fill" : "plus.circle")
                                            .font(.title3)
                                            .foregroundStyle(exists ? WatchlistPalette.up : WatchlistPalette.accent)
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
