import SwiftUI

// MARK: - Floating Mini Ticker
//
// Docked above the tab bar. Shows the pinned symbol, live price, today's % and a
// mini sparkline. Isolates `@ObservedObject` inside `FloatingTickerQuoteFields`
// so ticks do not redraw the logo, border, or shadow.

struct MarketFloatingTickerView: View {
    let symbol: MarketSymbol
    let cell: MarketDataService.SymbolQuoteCell
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                WatchlistAssetLogoView(symbolID: symbol.id, category: symbol.assetClass.catalogCategory, size: 30)
                FloatingTickerQuoteFields(symbol: symbol, cell: cell)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(MarketTheme.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(MarketTheme.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
    }
}

private struct FloatingTickerQuoteFields: View {
    let symbol: MarketSymbol
    @ObservedObject var cell: MarketDataService.SymbolQuoteCell

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(symbol.ticker)
                    .font(.marketText(15, weight: .bold))
                    .foregroundStyle(MarketTheme.text)
                    .lineLimit(1)
                    .environment(\.layoutDirection, symbol.isIranStock ? .rightToLeft : .leftToRight)
                if let quote = cell.quote {
                    Text(MarketFormat.percent(quote.changePercent))
                        .font(.marketPrice(13.5, weight: .semibold))
                        .foregroundStyle(quote.isPositive ? MarketTheme.bullish : MarketTheme.bearish)
                } else {
                    Text("—")
                        .font(.marketPrice(13.5, weight: .semibold))
                        .foregroundStyle(MarketTheme.tertiaryText)
                }
            }
            Spacer(minLength: 4)
            if let quote = cell.quote {
                MarketSparkline(
                    values: quote.sparkline,
                    color: quote.isPositive ? MarketTheme.bullish : MarketTheme.bearish,
                    lineWidth: 1.6
                )
                .frame(width: 54, height: 24)
                .accessibilityHidden(true)

                Text(MarketFormat.price(quote.price, symbol: symbol))
                    .font(.marketPrice(17.5, weight: .bold))
                    .foregroundStyle(MarketTheme.text)
                    .lineLimit(1)
                    .marketPriceFlash(token: cell.flashToken, direction: cell.lastTickDirection)
            }
        }
        .environment(\.layoutDirection, symbol.isIranStock ? .rightToLeft : .leftToRight)
    }
}
