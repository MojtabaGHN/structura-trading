import Foundation
import Combine
import SwiftUI

// MARK: - Watchlist ViewModel (MVVM)
//
// Keeps the screen's grouping/filtering state separate from the service.
// The VM publishes only structural state (symbols, active tag, sections, banner
// visibility). Live prices are NOT published here — each row subscribes to its
// own `MarketDataService.SymbolQuoteCell`, so a tick never re-renders the list.

@MainActor
final class WatchlistViewModel: ObservableObject {
    struct Section: Identifiable {
        let kind: MarketSectionKind
        let items: [MarketSymbol]
        var id: String { kind.rawValue }
    }

    @Published var symbols: [MarketSymbol] = []
    @Published var activeTag: String = "main"
    @Published var searchText: String = ""
    @Published var pinnedSymbolID: String?

    /// User-defined tags/lists on top of the default `main` watchlist.
    @Published var tags: [MarketWatchlist] = []

    let service: MarketDataService

    init(service: MarketDataService? = nil, initialSymbols: [String] = WatchlistViewModel.defaultSymbolIDs) {
        let service = service ?? MarketDataService.shared
        self.service = service
        let stored = Self.restoreStoredSymbolIDs() ?? initialSymbols
        self.symbols = stored.map(MarketSymbol.resolve)
        self.restoreTags()
        self.pinnedSymbolID = Self.restorePinnedSymbolID() ?? symbols.first?.id
    }

    /// Ordered symbol ids persisted for the `main` list (custom drag order).
    private static let mainSymbolsKey = "structura_market_symbols_v1"
    private static let pinnedSymbolKey = "structura_market_pinned_v1"

    private static func restoreStoredSymbolIDs() -> [String]? {
        guard let data = UserDefaults.standard.data(forKey: mainSymbolsKey),
              let decoded = try? JSONDecoder().decode([String].self, from: data),
              !decoded.isEmpty else { return nil }
        return decoded
    }

    private static func restorePinnedSymbolID() -> String? {
        UserDefaults.standard.string(forKey: pinnedSymbolKey)
    }

    private func persistSymbols() {
        if let data = try? JSONEncoder().encode(symbols.map(\.id)) {
            UserDefaults.standard.set(data, forKey: Self.mainSymbolsKey)
        }
    }

    private func persistPinned() {
        UserDefaults.standard.set(pinnedSymbolID, forKey: Self.pinnedSymbolKey)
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
        let all = symbols.filter { symbol in
            guard let allowed = activeTagSymbolIDs else { return true }
            return allowed.contains(MarketDataService.normalize(symbol.id))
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

    /// Dynamic sections: MARKET / BUY / NOBITEX. Each symbol appears in exactly
    /// one section; BUY holds crypto majors with live signals, NOBITEX holds
    /// Iranian retail exchange pairs, MARKET holds everything else.
    func sections(signalSymbols: Set<String>) -> [Section] {
        let items = visibleSymbols
        var buy: [MarketSymbol] = []
        var nobitex: [MarketSymbol] = []
        var market: [MarketSymbol] = []

        for item in items {
            let upper = item.id.uppercased()
            let isCryptoMajor = item.assetClass == .crypto && (upper.hasSuffix("USDT") || upper.hasSuffix("BTC"))
            if isCryptoMajor && signalSymbols.contains(upper) {
                buy.append(item)
            } else if isCryptoMajor && (upper == "BTCUSDT" || upper == "ETHUSDT" || upper == "SOLUSDT" || upper == "XRPUSDT" || upper == "BNBUSDT" || upper == "ADAUSDT" || upper == "DOGEUSDT" || upper == "LDOUSDT") {
                nobitex.append(item)
            } else {
                market.append(item)
            }
        }
        return [
            Section(kind: .market, items: market),
            Section(kind: .buy, items: buy),
            Section(kind: .nobitex, items: nobitex)
        ].filter { !$0.items.isEmpty }
    }

    /// Title shown in the top bar (replaces the removed Upgrade pill).
    var activeTagTitle: String {
        if activeTag == "main" { return "واچ‌لیست" }
        return tags.first(where: { $0.id == activeTag })?.title ?? "واچ‌لیست"
    }

    /// Tag chips shown in the horizontal strip.
    var tagChips: [(id: String, title: String, count: Int, color: Color)] {
        var chips: [(String, String, Int, Color)] = [
            ("main", "Main", symbols.count, MarketTheme.accent)
        ]
        for tag in tags {
            let color = Color(hex: tag.colorHex) ?? MarketTheme.accent
            chips.append((tag.id, tag.title, tag.symbolIDs.count, color))
        }
        return chips.map { (id: $0.0, title: $0.1, count: $0.2, color: $0.3) }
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
        let normalized = MarketDataService.normalize(rawID)
        return symbols.contains { MarketDataService.normalize($0.id) == normalized }
    }

    func removeSymbol(id: String) {
        let key = MarketDataService.normalize(id)
        symbols.removeAll { MarketDataService.normalize($0.id) == key }
        if pinnedSymbolID.map(MarketDataService.normalize) == key {
            pinnedSymbolID = symbols.first?.id
            persistPinned()
        }
        persistSymbols()
        syncSubscription()
    }

    /// Move rows within a section (e.g. MARKET / BUY / NOBITEX) and persist the
    /// resulting custom order to `symbols`.
    func moveInSection(_ kind: MarketSectionKind, signalSymbols: Set<String>, from source: IndexSet, to destination: Int) {
        let section = sections(signalSymbols: signalSymbols).first { $0.kind == kind }
        guard let section, !section.items.isEmpty else { return }
        var ids = section.items.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        // Rebuild the global ordered list by replacing that section's positions.
        let sectionSet = Set(section.items.map(\.id))
        var iterator = ids.makeIterator()
        var rebuilt: [MarketSymbol] = []
        rebuilt.reserveCapacity(symbols.count)
        let sectionByID = Dictionary(uniqueKeysWithValues: section.items.map { ($0.id, $0) })
        for symbol in symbols {
            if sectionSet.contains(symbol.id) {
                if let nextID = iterator.next(), let nextSym = sectionByID[nextID] {
                    rebuilt.append(nextSym)
                }
            } else {
                rebuilt.append(symbol)
            }
        }
        // Append any section items not represented in `symbols` (defensive).
        while let nextID = iterator.next(), let nextSym = section.items.first(where: { $0.id == nextID }) {
            rebuilt.append(nextSym)
        }
        symbols = rebuilt
        persistSymbols()
    }

    func pin(_ id: String) {
        pinnedSymbolID = id
        persistPinned()
    }

    var pinnedSymbol: MarketSymbol? {
        if let pinnedSymbolID, let match = symbols.first(where: { $0.id == pinnedSymbolID }) {
            return match
        }
        return symbols.first
    }

    /// Load cached quotes synchronously, then request ticks + bounded hydration.
    func start() {
        service.loadCachedQuotes()
        syncSubscription()
        service.hydrateQuotes(symbols: symbols.map(\.id))
    }

    private func syncSubscription() {
        service.setSubscription(symbols: symbols.map(\.id))
    }

    // MARK: Persistence (tags only; symbols stay in-memory for now)

    private static let tagsKey = "structura_market_tags_v1"

    private func persistTags() {
        if let data = try? JSONEncoder().encode(tags) {
            UserDefaults.standard.set(data, forKey: Self.tagsKey)
        }
    }

    private func restoreTags() {
        guard let data = UserDefaults.standard.data(forKey: Self.tagsKey),
              let decoded = try? JSONDecoder().decode([MarketWatchlist].self, from: data) else { return }
        tags = decoded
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
        let b = Double(Double(rgb & 0xFF) / 255.0)
        self.init(red: r, green: g, blue: b)
    }
}
