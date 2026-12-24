import SwiftUI

// MARK: - Watchlist Row (TradingView-style)
//
// Each row subscribes ONLY to its own `SymbolQuoteCell`. When a tick arrives for
// another symbol, this row is not invalidated at all — the key to 120fps scroll.

struct MarketWatchlistRow: View {
    let symbol: MarketSymbol
    let onTap: () -> Void
    let onTogglePin: () -> Void
    let onRemove: () -> Void
    var isPinned: Bool = false
    /// True when the symbol has a live OTE signal; shows a small secondary badge.
    var hasLiveSignal: Bool = false

    /// Plain reference: the row does NOT observe tick changes, only `PriceCell` does.
    let cell: MarketDataService.SymbolQuoteCell

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                WatchlistAssetLogoView(symbolID: symbol.id, category: category, size: 36)
                    .overlay(alignment: .bottomTrailing) {
                        if hasLiveSignal {
                            Circle()
                                .fill(MarketTheme.bullish)
                                .frame(width: 11, height: 11)
                                .overlay(
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 5.5, weight: .bold))
                                        .foregroundStyle(.white)
                                )
                                .overlay(Circle().stroke(MarketTheme.canvas, lineWidth: 1.5))
                                .offset(x: 2, y: 2)
                        }
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(symbol.id)
                        .font(.marketText(15, weight: .semibold))
                        .foregroundStyle(MarketTheme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(subtitle)
                        .font(.marketText(12))
                        .foregroundStyle(MarketTheme.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                PriceCell(cell: cell, symbol: symbol)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        // Use a ButtonStyle for the pressed tint instead of a custom long-press
        // gesture: the system long press now belongs entirely to drag-to-reorder
        // (`onDrag`) and the context menu, so the two never fight each other.
        .buttonStyle(WatchlistRowButtonStyle())
        .contextMenu {
            Button(action: onTogglePin) {
                Label(isPinned ? "برداشتن از نوار قیمت" : "سنجاق به نوار قیمت", systemImage: isPinned ? "pin.slash" : "pin")
            }
            Button(role: .destructive, action: onRemove) {
                Label("حذف از واچ‌لیست", systemImage: "trash")
            }
        }
    }

    private var category: ChartMarketCategory {
        switch symbol.assetClass {
        case .crypto, .index: return .crypto
        case .metals, .forex: return .forex
        case .iranStock: return .iranStocks
        }
    }

    private var subtitle: String {
        if symbol.isIranStock { return symbol.faName.isEmpty ? "بورس ایران" : symbol.faName }
        switch symbol.assetClass {
        case .index: return symbol.name
        case .metals: return symbol.name
        case .forex: return symbol.name
        default: return symbol.name
        }
    }
}

/// Isolated price + delta cell so ticks repaint only these two lines.
private struct PriceCell: View {
    @ObservedObject var cell: MarketDataService.SymbolQuoteCell
    let symbol: MarketSymbol

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if let quote = cell.quote {
                Text(MarketFormat.price(quote.price, symbol: symbol))
                    .font(.marketPrice(15, weight: .semibold))
                    .foregroundStyle(MarketTheme.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .marketPriceFlash(token: cell.flashToken, direction: cell.lastTickDirection)

                Text(MarketFormat.percent(quote.changePercent))
                    .font(.marketPrice(12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(quote.isPositive ? MarketTheme.bullish : MarketTheme.bearish)
                    .lineLimit(1)
            } else {
                Text("—")
                    .font(.marketPrice(15, weight: .semibold))
                    .foregroundStyle(MarketTheme.tertiaryText)
                Text(" ")
                    .font(.marketPrice(12))
            }
        }
        .frame(minWidth: 84, alignment: .trailing)
    }
}


/// Pressed-state tint for watchlist rows (does not consume long-press gestures).
private struct WatchlistRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? MarketTheme.surface : Color.clear)
    }
}
