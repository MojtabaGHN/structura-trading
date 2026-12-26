import SwiftUI
import UIKit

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
                WatchlistAssetLogoView(symbolID: symbol.id, category: symbol.assetClass.catalogCategory, size: 40)
                    .overlay(Circle().stroke(MarketTheme.hairline, lineWidth: 0.75))
                    .overlay(alignment: .bottomTrailing) {
                        if hasLiveSignal {
                            Circle()
                                .fill(MarketTheme.bullish)
                                .frame(width: 12, height: 12)
                                .overlay(
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 6, weight: .bold))
                                        .foregroundStyle(.white)
                                )
                                .overlay(Circle().stroke(MarketTheme.canvas, lineWidth: 1.5))
                                .offset(x: 2, y: 2)
                        }
                    }

                VStack(alignment: .leading, spacing: 3) {
                    Text(symbol.ticker)
                        .font(.marketText(16.5, weight: symbol.isIranStock ? .bold : .semibold))
                        .foregroundStyle(MarketTheme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(subtitle)
                        .font(.marketText(13))
                        .foregroundStyle(MarketTheme.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 10)

                PriceCell(cell: cell, symbol: symbol)
            }
            .environment(\.layoutDirection, symbol.isIranStock ? .rightToLeft : .leftToRight)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(WatchlistRowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
        .contextMenu {
            Button(action: onTogglePin) {
                Label(isPinned ? "برداشتن از نوار قیمت" : "سنجاق به نوار قیمت", systemImage: isPinned ? "pin.slash" : "pin")
            }
            Button(role: .destructive, action: onRemove) {
                Label("حذف از واچ‌لیست", systemImage: "trash")
            }
        }
    }

    private var subtitle: String {
        if symbol.isIranStock { return symbol.faName.isEmpty ? "بورس ایران" : symbol.faName }
        return symbol.name
    }

    private var accessibilitySummary: String {
        guard UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning else {
            return symbol.ticker
        }
        var parts = [symbol.id, subtitle]
        if let quote = cell.quote {
            parts.append(MarketFormat.price(quote.price, symbol: symbol))
            parts.append(MarketFormat.percent(quote.changePercent))
        }
        if hasLiveSignal { parts.append("سیگنال فعال") }
        return parts.joined(separator: "، ")
    }
}

/// Isolated price + delta cell (TradingView-style: crisp price, signed change + percent).
private struct PriceCell: View {
    @ObservedObject var cell: MarketDataService.SymbolQuoteCell
    let symbol: MarketSymbol

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            if let quote = cell.quote {
                Text(MarketFormat.price(quote.price, symbol: symbol))
                    .font(.marketPrice(17, weight: .semibold))
                    .foregroundStyle(MarketTheme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .marketPriceFlash(token: cell.flashToken, direction: cell.lastTickDirection)

                HStack(spacing: 5) {
                    Text(MarketFormat.signed(quote.change, symbol: symbol))
                    Text(MarketFormat.percent(quote.changePercent))
                }
                .font(.marketPrice(13, weight: .medium))
                .foregroundStyle(quote.isPositive ? MarketTheme.bullish : MarketTheme.bearish)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .environment(\.layoutDirection, .leftToRight)
            } else {
                Text("—")
                    .font(.marketPrice(17, weight: .semibold))
                    .foregroundStyle(MarketTheme.tertiaryText)
                Text(" ")
                    .font(.marketPrice(13))
            }
        }
        .frame(minWidth: 112, alignment: .trailing)
    }
}

/// Pressed-state tint for watchlist rows (does not consume long-press gestures).
private struct WatchlistRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? MarketTheme.surface : Color.clear)
    }
}
