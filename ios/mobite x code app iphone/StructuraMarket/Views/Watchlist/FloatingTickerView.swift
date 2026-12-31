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
    @AppStorage("watchlist.ticker.minimized") private var minimized = false

    var body: some View {
        HStack(spacing: 0) {
            if minimized {
                Spacer()
                Button { minimized = false } label: {
                    Image(systemName: "chart.line.uptrend.xyaxis").frame(width: 44, height: 44)
                        .background(.regularMaterial, in: Circle())
                }.accessibilityLabel("نمایش نوار قیمت")
            } else {
                Button(action: onTap) {
                    HStack(spacing: 10) {
                        WatchlistAssetLogoView(symbolID: symbol.id, category: symbol.assetClass.catalogCategory, size: 30)
                        FloatingTickerQuoteFields(symbol: symbol, cell: cell)
                    }
                    .padding(.leading, 12).padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                Button { minimized = true } label: {
                    Image(systemName: "chevron.down").frame(width: 44, height: 44)
                }.accessibilityLabel("جمع کردن نوار قیمت")
            }
        }
        .buttonStyle(.plain)
        .background(minimized ? Color.clear : MarketTheme.canvas, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(minimized ? 0 : 0.08), radius: 10, y: 3)
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
            if value.translation.height > 20 || abs(value.translation.width) > 40 { minimized = true }
        })
        .animation(.snappy, value: minimized)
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
