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

    static func shouldHideLogo(for symbolID: String) -> Bool {
        false
    }

    var body: some View {
        let hidesLogo = Self.shouldHideLogo(for: symbol.id)
        Button(action: onTap) {
            HStack(spacing: hidesLogo ? 8 : 12) {
                if !hidesLogo {
                    WatchlistAssetLogoView(symbolID: symbol.id, category: symbol.assetClass.catalogCategory, size: 36)
                        .overlay(Circle().stroke(MarketTheme.hairline, lineWidth: 0.6))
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
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(symbol.ticker)
                            .font(.marketText(16.5, weight: .semibold))
                            .foregroundStyle(MarketTheme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        if hidesLogo && hasLiveSignal {
                            Circle()
                                .fill(MarketTheme.bullish)
                                .frame(width: 7, height: 7)
                        }
                    }
                    Text(subtitle)
                        .font(.marketText(12.5, weight: .regular))
                        .foregroundStyle(MarketTheme.secondaryText)
                        .lineLimit(1)
                    VenueChipsView(symbol: symbol.id, category: symbol.isIranStock ? "iran_stocks" : nil, compact: true, maxCount: 3)
                }

                Spacer(minLength: 10)

                PriceCell(cell: cell, symbol: symbol)
            }
            .environment(\.layoutDirection, symbol.isIranStock ? .rightToLeft : .leftToRight)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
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
                    .font(.marketPrice(17.5, weight: .bold))
                    .foregroundStyle(MarketTheme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .marketPriceFlash(token: cell.flashToken, direction: cell.lastTickDirection)

                HStack(spacing: 6) {
                    Text(MarketFormat.signed(quote.change, symbol: symbol))
                    Text(MarketFormat.percent(quote.changePercent))
                }
                .font(.marketPrice(13.5, weight: .semibold))
                .foregroundStyle(quote.isPositive ? MarketTheme.bullish : MarketTheme.bearish)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .environment(\.layoutDirection, .leftToRight)
            } else {
                Text("—")
                    .font(.marketPrice(17.5, weight: .bold))
                    .foregroundStyle(MarketTheme.tertiaryText)
                Text(" ")
                    .font(.marketPrice(13.5, weight: .semibold))
            }
        }
        .frame(minWidth: 132, alignment: .trailing)
    }
}

/// Pressed-state tint for watchlist rows (does not consume long-press gestures).
private struct WatchlistRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? MarketTheme.surface : Color.clear)
    }
}
