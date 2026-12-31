import Foundation
import Combine
import SwiftUI

// MARK: - Watchlist ViewModel (MVVM)
//
// Keeps the screen's grouping/filtering state separate from the service.
// The VM publishes only structural state (symbols, active tag, sections).
// Live prices are NOT published here — each row subscribes to its own
// `MarketDataService.SymbolQuoteCell`, so a tick never re-renders the list.

@MainActor
final class WatchlistViewModel: ObservableObject {
    struct Section: Identifiable {
        let kind: MarketSectionKind
        let items: [MarketSymbol]
        var id: String { kind.rawValue }
    }

    enum FlatRow: Identifiable {
        case header(MarketSectionKind, count: Int)
        case symbol(MarketSymbol, section: MarketSectionKind)

        var id: String {
            switch self {
            case .header(let kind, _):
                return "header-\(kind.rawValue)"
            case .symbol(let symbol, _):
                return "symbol-\(symbol.id)"
            }
        }
    }

    enum BottomTickerMode: String, CaseIterable, Identifiable, Codable {
        case defaultBTC
        case custom
        case off

        var id: String { rawValue }

        var title: String {
            switch self {
            case .defaultBTC: return "پیش‌فرض (BTC/USDT)"
            case .custom: return "نماد دلخواه"
            case .off: return "مخفی"
            }
        }
    }

    @Published var symbols: [MarketSymbol] = [] {
        didSet {
            symbolsVersion &+= 1
            rebuildSymbolLookup()
        }
    }
    @Published var activeTag: String = "main"
    @Published var searchText: String = ""
    @Published var pinnedSymbolID: String?
    @Published var bottomTickerMode: BottomTickerMode = .defaultBTC
    @Published var sectionOverrides: [String: MarketSectionKind] = [:] {
        didSet { overridesVersion &+= 1 }
    }

    /// User-defined tags/lists on top of the default `main` watchlist.
    @Published var tags: [MarketWatchlist] = [] {
        didSet { tagsVersion &+= 1 }
    }

    let service: MarketDataService
    private var hasStarted = false
    private var symbolsByNormalizedID: [String: MarketSymbol] = [:]
    private var normalizedSymbolIDSetCache: Set<String> = []
    private var symbolsVersion: Int = 0
    private var overridesVersion: Int = 0
    private var tagsVersion: Int = 0

    private struct FlatRowsCacheKey: Equatable {
        let symbolsVersion: Int
        let overridesVersion: Int
        let tagsVersion: Int
        let activeTag: String
        let searchText: String
        let signalSymbols: Set<String>
    }
    private var flatRowsCacheKey: FlatRowsCacheKey?
    private var cachedFlatRows: [FlatRow] = []

    init(service: MarketDataService? = nil, initialSymbols: [String] = WatchlistViewModel.defaultSymbolIDs) {
        let service = service ?? MarketDataService.shared
        self.service = service
        let stored = Self.restoreStoredSymbolIDs() ?? initialSymbols
        self.symbols = stored.map(MarketSymbol.resolve)
        self.rebuildSymbolLookup()
        self.restoreTags()
        self.restoreSectionOverrides()
        self.bottomTickerMode = Self.restoreBottomTickerMode()
        self.pinnedSymbolID = Self.restorePinnedSymbolID()
    }

    private func rebuildSymbolLookup() {
        var map: [String: MarketSymbol] = Dictionary(minimumCapacity: symbols.count)
        for sym in symbols {
            let norm = MarketDataService.normalize(sym.id)
            if map[norm] == nil { map[norm] = sym }
        }
        symbolsByNormalizedID = map
        normalizedSymbolIDSetCache = Set(map.keys)
    }

    /// Ordered symbol ids persisted for the `main` list (custom drag order).
    private static let mainSymbolsKey = "structura_market_symbols_v1"
    private static let pinnedSymbolKey = "structura_market_pinned_v1"
    static let bottomTickerModeKey = "structura_bottom_ticker_mode_v1"
    private static let sectionOverridesKey = "structura_market_section_overrides_v1"

    private static func restoreStoredSymbolIDs() -> [String]? {
        guard let data = UserDefaults.standard.data(forKey: mainSymbolsKey),
              let decoded = try? AppMainCoders.decoder.decode([String].self, from: data),
              !decoded.isEmpty else { return nil }
        return decoded
    }

    private static func restorePinnedSymbolID() -> String? {
        UserDefaults.standard.string(forKey: pinnedSymbolKey)
    }

    private static func restoreBottomTickerMode() -> BottomTickerMode {
        guard let raw = UserDefaults.standard.string(forKey: bottomTickerModeKey),
              let mode = BottomTickerMode(rawValue: raw) else {
            return .defaultBTC
        }
        return mode
    }

    func persistSymbols() {
        if let data = try? AppMainCoders.encoder.encode(symbols.map(\.id)) {
            UserDefaults.standard.set(data, forKey: Self.mainSymbolsKey)
        }
    }

    private func persistPinned() {
        UserDefaults.standard.set(pinnedSymbolID, forKey: Self.pinnedSymbolKey)
        UserDefaults.standard.set(bottomTickerMode.rawValue, forKey: Self.bottomTickerModeKey)
    }

    // MARK: Default content

    /// Default watchlist aligned with the TradingView-style reference.
    nonisolated static let defaultSymbolIDs: [String] = [
        "BTCUSDT", "ETHUSDT", "SOLUSDT", "XRPUSDT", "BNBUSDT", "DOGEUSDT", "ADAUSDT",
        "BTC.D", "USDT.D", "TOTAL", "TOTAL2", "TOTAL3",
        "XAUUSD", "XAGUSD",
        "BNBBTC", "LDOUSDT",
        "فولاد", "فملی", "شستا", "فارس", "وبملت"
    ]

    // MARK: Derived data

    /// Symbols in the currently selected tag (the `main` tag shows the full list).
    var activeTagSymbolIDs: Set<String>? {
        guard activeTag != "main" else { return nil }
        guard let tag = tags.first(where: { $0.id == activeTag }) else { return nil }
        return Set(tag.symbolIDs.map { MarketDataService.normalize($0) })
    }

    var visibleSymbols: [MarketSymbol] {
        let allowed = activeTagSymbolIDs
        let all: [MarketSymbol]
        if let allowed {
            all = symbols.filter { allowed.contains(MarketDataService.normalize($0.id)) }
        } else {
            all = symbols
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return all }
        let normalized = query.replacingOccurrences(of: "/", with: "").replacingOccurrences(of: " ", with: "")
        return all.filter {
            $0.id.localizedCaseInsensitiveContains(normalized)
                || $0.ticker.localizedCaseInsensitiveContains(query)
                || $0.name.localizedCaseInsensitiveContains(query)
                || $0.faName.localizedCaseInsensitiveContains(query)
        }
    }

    /// Dynamic sections: MARKET / BUY / NOBITEX, honoring manual cross-section drag overrides.
    func sections(signalSymbols: Set<String>) -> [Section] {
        let items = visibleSymbols
        var buy: [MarketSymbol] = []
        var nobitex: [MarketSymbol] = []
        var market: [MarketSymbol] = []

        for item in items {
            let norm = MarketDataService.normalize(item.id)
            let kind: MarketSectionKind
            if let override = sectionOverrides[norm] {
                kind = override
            } else {
                let upper = item.id.uppercased()
                let isCryptoMajor = item.assetClass == .crypto && (upper.hasSuffix("USDT") || upper.hasSuffix("BTC"))
                let nobitexMarkets = NobitexStore.shared.markets
                if isCryptoMajor && signalSymbols.contains(upper) {
                    kind = .buy
                } else if !nobitexMarkets.isEmpty {
                    // Use the live Nobitex USDT-margin market list instead of a hard-coded coin list.
                    if VenueRoute.nobitexMarginSymbol(for: item.id, markets: nobitexMarkets) != nil {
                        kind = .nobitex
                    } else {
                        kind = .market
                    }
                } else if isCryptoMajor && (upper == "BTCUSDT" || upper == "ETHUSDT" || upper == "SOLUSDT" || upper == "XRPUSDT" || upper == "BNBUSDT" || upper == "ADAUSDT" || upper == "DOGEUSDT" || upper == "LDOUSDT") {
                    kind = .nobitex
                } else {
                    kind = .market
                }
            }
            switch kind {
            case .market: market.append(item)
            case .buy: buy.append(item)
            case .nobitex: nobitex.append(item)
            }
        }
        return [
            Section(kind: .market, items: market),
            Section(kind: .buy, items: buy),
            Section(kind: .nobitex, items: nobitex)
        ].filter { !$0.items.isEmpty }
    }

    func flatRows(signalSymbols: Set<String>) -> [FlatRow] {
        let key = FlatRowsCacheKey(
            symbolsVersion: symbolsVersion,
            overridesVersion: overridesVersion,
            tagsVersion: tagsVersion,
            activeTag: activeTag,
            searchText: searchText,
            signalSymbols: signalSymbols
        )
        if flatRowsCacheKey == key {
            return cachedFlatRows
        }
        var rows: [FlatRow] = []
        for section in sections(signalSymbols: signalSymbols) {
            rows.append(.header(section.kind, count: section.items.count))
            for item in section.items {
                rows.append(.symbol(item, section: section.kind))
            }
        }
        flatRowsCacheKey = key
        cachedFlatRows = rows
        return rows
    }

    /// Title shown in the top bar.
    var activeTagTitle: String {
        if activeTag == "main" { return "Watchlist" }
        return tags.first(where: { $0.id == activeTag })?.title ?? "Watchlist"
    }

    /// Tag chips shown in the horizontal strip.
    var tagChips: [(id: String, title: String, count: Int, color: Color)] {
        var chips: [(id: String, title: String, count: Int, color: Color)] = [
            (id: "main", title: "Main", count: symbols.count, color: MarketTheme.accent)
        ]
        for tag in tags {
            let color = Color(hex: tag.colorHex) ?? MarketTheme.accent
            chips.append((id: tag.id, title: tag.title, count: tag.symbolIDs.count, color: color))
        }
        return chips
    }

    func createTag(title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let palette = ["#2962FF", "#16A34A", "#DC2626", "#F59E0B", "#8B5CF6", "#0EA5E9"]
        let tag = MarketWatchlist(
            id: UUID().uuidString,
            title: trimmed,
            symbolIDs: symbols.map(\.id),
            colorHex: palette[tags.count % palette.count]
        )
        tags.append(tag)
        activeTag = tag.id
        persistTags()
    }

    func deleteTag(id: String) {
        guard id != "main" else { return }
        tags.removeAll { $0.id == id }
        if activeTag == id { activeTag = "main" }
        persistTags()
    }

    // MARK: Watchlist mutations

    func addSymbol(_ rawID: String) {
        let symbol = MarketSymbol.resolve(rawID)
        guard !containsSymbol(symbol.id) else { return }
        symbols.insert(symbol, at: 0)
        if activeTag != "main", let idx = tags.firstIndex(where: { $0.id == activeTag }) {
            tags[idx].symbolIDs.append(symbol.id)
            persistTags()
        }
        persistSymbols()
        syncSubscription()
    }

    func containsSymbol(_ rawID: String) -> Bool {
        normalizedSymbolIDSetCache.contains(MarketDataService.normalize(rawID))
    }

    func normalizedSymbolIDSet() -> Set<String> {
        normalizedSymbolIDSetCache
    }

    func removeSymbol(id: String) {
        let key = MarketDataService.normalize(id)
        symbols.removeAll { MarketDataService.normalize($0.id) == key }
        // Prune removed IDs from custom tags so chip counts stay accurate.
        var tagsChanged = false
        for idx in tags.indices {
            let before = tags[idx].symbolIDs.count
            tags[idx].symbolIDs.removeAll { MarketDataService.normalize($0) == key }
            if tags[idx].symbolIDs.count != before { tagsChanged = true }
        }
        if tagsChanged { persistTags() }
        if sectionOverrides.removeValue(forKey: key) != nil {
            persistSectionOverrides()
        }
        if pinnedSymbolID.map(MarketDataService.normalize) == key {
            pinnedSymbolID = nil
            if bottomTickerMode == .custom {
                bottomTickerMode = .defaultBTC
            }
            persistPinned()
        }
        persistSymbols()
        syncSubscription()
    }

    /// Move symbol rows freely inside the flattened list, including across section headers.
    /// Persists both the new symbol order and any cross-section override.
    func moveFlatItem(from source: IndexSet, to destination: Int, rows: [FlatRow]) {
        guard !rows.isEmpty, !source.isEmpty else { return }
        var moved = rows
        let movedSymbolIDs = Set(source.compactMap { idx -> String? in
            guard moved.indices.contains(idx), case .symbol(let sym, _) = moved[idx] else { return nil }
            return sym.id
        })
        guard !movedSymbolIDs.isEmpty else { return }
        moved.move(fromOffsets: source, toOffset: destination)

        let firstHeaderSection: MarketSectionKind? = moved.compactMap { row in
            if case .header(let kind, _) = row { return kind }
            return nil
        }.first

        var currentSection: MarketSectionKind? = nil
        var orderedVisible: [MarketSymbol] = []
        var overridesChanged = false

        for row in moved {
            switch row {
            case .header(let kind, _):
                currentSection = kind
            case .symbol(let sym, let oldSection):
                orderedVisible.append(sym)
                if movedSymbolIDs.contains(sym.id) {
                    let targetSection = currentSection ?? firstHeaderSection ?? oldSection
                    let norm = MarketDataService.normalize(sym.id)
                    if sectionOverrides[norm] != targetSection {
                        sectionOverrides[norm] = targetSection
                        overridesChanged = true
                    }
                }
            }
        }

        let visibleSet = Set(orderedVisible.map(\.id))
        var iterator = orderedVisible.makeIterator()
        var rebuilt: [MarketSymbol] = []
        rebuilt.reserveCapacity(symbols.count)
        for symbol in symbols {
            if visibleSet.contains(symbol.id) {
                if let next = iterator.next() {
                    rebuilt.append(next)
                }
            } else {
                rebuilt.append(symbol)
            }
        }
        while let next = iterator.next() {
            rebuilt.append(next)
        }
        symbols = rebuilt
        if overridesChanged { persistSectionOverrides() }
        persistSymbols()
    }

    /// Move rows within a section (e.g. MARKET / BUY / NOBITEX). Set `persist: false`
    /// while actively dragging and call `persistSymbols()` on drop completion.
    func moveInSection(_ kind: MarketSectionKind, signalSymbols: Set<String>, from source: IndexSet, to destination: Int, persist: Bool = true) {
        let section = sections(signalSymbols: signalSymbols).first { $0.kind == kind }
        guard let section, !section.items.isEmpty else { return }
        var ids = section.items.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        let sectionByID = Dictionary(section.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var iterator = ids.makeIterator()
        var rebuilt: [MarketSymbol] = []
        rebuilt.reserveCapacity(symbols.count)
        for symbol in symbols {
            if sectionByID[symbol.id] != nil {
                if let nextID = iterator.next(), let nextSym = sectionByID[nextID] {
                    rebuilt.append(nextSym)
                }
            } else {
                rebuilt.append(symbol)
            }
        }
        while let nextID = iterator.next(), let nextSym = sectionByID[nextID] {
            rebuilt.append(nextSym)
        }
        symbols = rebuilt
        if persist { persistSymbols() }
    }

    /// Fast O(n) direct move for drag-and-drop without recomputing section groups.
    func moveSymbol(id sourceID: String, toTargetID targetID: String, persist: Bool = false) {
        guard sourceID != targetID,
              let from = symbols.firstIndex(where: { $0.id == sourceID }),
              let to = symbols.firstIndex(where: { $0.id == targetID }) else { return }
        var copy = symbols
        copy.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        symbols = copy
        if persist { persistSymbols() }
    }

    func pin(_ id: String) {
        if isSymbolPinned(id) {
            bottomTickerMode = .off
        } else {
            pinnedSymbolID = id
            bottomTickerMode = .custom
        }
        persistPinned()
        syncSubscription()
    }

    func setBottomTickerMode(_ mode: BottomTickerMode, customSymbolID: String? = nil) {
        bottomTickerMode = mode
        if let customSymbolID {
            pinnedSymbolID = customSymbolID
        } else if mode == .custom, pinnedSymbolID == nil {
            pinnedSymbolID = symbols.first?.id ?? "BTCUSDT"
        }
        persistPinned()
        syncSubscription()
        if let pinnedID = pinnedSymbol?.id {
            service.hydrateQuotes(symbols: [pinnedID])
        }
    }

    func reloadBottomTickerPreferences() {
        let nextMode = Self.restoreBottomTickerMode()
        let nextID = Self.restorePinnedSymbolID()
        if bottomTickerMode != nextMode { bottomTickerMode = nextMode }
        if pinnedSymbolID != nextID { pinnedSymbolID = nextID }
        syncSubscription()
        if let pinnedID = pinnedSymbol?.id {
            service.hydrateQuotes(symbols: [pinnedID])
        }
    }

    func isSymbolPinned(_ id: String) -> Bool {
        guard let activeKey = pinnedNormalizedID else { return false }
        return activeKey == MarketDataService.normalize(id)
    }

    private var pinnedNormalizedID: String? {
        switch bottomTickerMode {
        case .off:
            return nil
        case .defaultBTC:
            return "BTCUSDT"
        case .custom:
            if let pinnedSymbolID {
                return MarketDataService.normalize(pinnedSymbolID)
            }
            return "BTCUSDT"
        }
    }

    var pinnedSymbol: MarketSymbol? {
        guard let key = pinnedNormalizedID else { return nil }
        return symbolsByNormalizedID[key] ?? MarketSymbol.resolve(key)
    }

    /// Load cached quotes once, then request ticks + bounded hydration.
    func start() {
        if !hasStarted {
            hasStarted = true
            service.loadCachedQuotes()
        }
        syncSubscription()
        var hydrateIDs = symbols.map(\.id)
        if let pinnedID = pinnedSymbol?.id {
            hydrateIDs.append(pinnedID)
        }
        service.hydrateQuotes(symbols: hydrateIDs)
    }

    private func syncSubscription() {
        var subIDs = symbols.map(\.id)
        if let pinnedID = pinnedSymbol?.id {
            subIDs.append(pinnedID)
        }
        service.setSubscription(symbols: subIDs)
    }

    // MARK: Persistence

    private static let tagsKey = "structura_market_tags_v1"

    private func persistTags() {
        if let data = try? AppMainCoders.encoder.encode(tags) {
            UserDefaults.standard.set(data, forKey: Self.tagsKey)
        }
    }

    private func restoreTags() {
        guard let data = UserDefaults.standard.data(forKey: Self.tagsKey),
              let decoded = try? AppMainCoders.decoder.decode([MarketWatchlist].self, from: data) else { return }
        tags = decoded
    }

    private func persistSectionOverrides() {
        if let data = try? AppMainCoders.encoder.encode(sectionOverrides) {
            UserDefaults.standard.set(data, forKey: Self.sectionOverridesKey)
        }
    }

    private func restoreSectionOverrides() {
        guard let data = UserDefaults.standard.data(forKey: Self.sectionOverridesKey),
              let decoded = try? AppMainCoders.decoder.decode([String: MarketSectionKind].self, from: data) else { return }
        sectionOverrides = decoded
    }
}

// MARK: - Color hex helper

extension Color {
    /// Parse `#RRGGBB` strings used by tag metadata.
    init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let rgb = UInt64(value, radix: 16) else { return nil }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
