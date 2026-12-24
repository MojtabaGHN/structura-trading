# StructuraMarket — TradingView-style Watchlist + Chart

A self-contained, light-mode market UI layer that plugs into the existing app
(`ContentView` → `MarketWatchlistTab`). It does **not** touch the legacy
`WatchlistView.swift` / `CandleFeed` code; it only reuses two small bridges
(`CandleFeed.fetchIranCandlesDirectly`, `SignalsViewModel.cleanedBaseURL`).

## File organization

| Path | Responsibility |
| --- | --- |
| `Models/MarketModels.swift` | `MarketCandle`, `MarketTick`, `MarketQuote`, `MarketSymbol`, `MarketTimeRange`, `MarketFormat` |
| `Services/MarketDataService.swift` | `MarketDataProvider` protocol, `RESTMarketDataProvider`, `BinanceWebSocketProvider`, `MockReplayMarketProvider`, coalescing `MarketDataService` + per-symbol `SymbolQuoteCell` + `ChartStore` |
| `ViewModels/WatchlistViewModel.swift` | Watchlist state, tag chips, MARKET/BUY/NOBITEX sections, add/remove/pin |
| `ViewModels/SymbolDetailViewModel.swift` | Timeframe selection, all-time change, chart loading, Overview/News/Minds/Ideas content |
| `Views/Watchlist/MarketWatchlistScreen.swift` | Top bar, search, tag chips, promo banner, grouped list, floating ticker |
| `Views/Watchlist/WatchlistRowView.swift` | Row + isolated `PriceCell` (flash on change) |
| `Views/Watchlist/FloatingTickerView.swift` | Docked mini ticker with sparkline |
| `Views/Watchlist/MarketWatchlistTab.swift` | Host that bridges the new screen into the app's `TabView` |
| `Views/Chart/SymbolDetailScreen.swift` | Header, `PriceHeaderView`, chart, timeframe bar, Trade CTA, tabs, fullscreen chart |
| `Components/MarketCandleChartView.swift` | Canvas candlestick chart: pan, pinch zoom, long-press crosshair, expand button |
| `Components/MarketTheme.swift` | Light theme palette (`#16A34A` / `#DC2626` / black CTA) and price flash modifier |
| `Components/MarketSkeleton.swift` | Shimmer skeleton for rows and chart |
| `Components/MarketSparkline.swift` | Sparkline used by the floating ticker |

## Data flow & performance model

```
Provider (REST / WS / Mock)
   └─ tickStream ──► MarketDataService.enqueue(tick)      // latest tick per symbol only
                        └─ flush every 83 ms (~12 fps) ──► SymbolQuoteCell[symbol]
                                                              └─ only PriceCell / PriceHeaderView / TickerView observe it
```

* **Coalescing**: `MarketDataService` keeps one pending tick per symbol and flushes
  at ~12 fps, so a burst of ticks never maps to a burst of SwiftUI invalidations.
* **Per-row isolation**: `MarketWatchlistRow` holds the cell as a plain reference;
  only the nested `PriceCell` uses `@ObservedObject`, so a BTC tick repaints one
  row (and the ticker if pinned), not the list.
* **Chart load cancellation**: `loadChart` cancels the previous `Task` and checks
  a request UUID before publishing; a rapid symbol switch can never paint stale candles.
* **Caching**: in-memory OHLCV cache (24 entries × 1500 candles) plus instant
  paint from cache and a background refresh when stale. The REST provider's
  quote hydration also runs once per symbol.
* **Skeleton**: `isTransitioning` is set synchronously on a cache miss so the
  chart area shows `MarketChartSkeleton` instead of the previous symbol's candles.

## Wiring real endpoints

### REST candles (already wired)
`RESTMarketDataProvider.fetchCandles` calls `GET {baseURL}/api/klines?symbol=…&interval=…&limit=…`
and decodes `{ symbol, interval, candles: [{ time, open, high, low, close, volume }] }`.
`MarketDataService.configure(baseURL:)` is called from `MarketWatchlistTab` with
`vm.cleanedBaseURL` whenever the Watchlist tab becomes active.

### Live ticks
The default `RESTMarketDataProvider.tickStream` polls the forming `5m` candle
(`limit=1`) with bounded concurrency (4) and adaptive cadence (6 s crypto / 15 s
others; Iran stocks skipped outside Tehran session hours).

To use a push feed:
1. Implement `MarketDataProvider.tickStream(symbols:)` with your WebSocket (or
   compose `BinanceWebSocketProvider` for `*USDT` + `RESTMarketDataProvider` for
   the rest).
2. Pass it to `MarketDataService(provider:)` in `MarketWatchlistTab`.

`BinanceWebSocketProvider` is included as a complete reference implementation
(`wss://stream.binance.com:9443/stream?streams=…@miniTicker`, auto-reconnect
with exponential backoff 1 s → 30 s).

### News / Minds / Ideas
`SymbolDetailViewModel.fallbackContent(for:)` returns clearly labeled preview
copy. Replace it by decoding your news endpoint inside `SymbolDetailViewModel`
(or extend `MarketDataProvider` with `fetchDetailContent(symbol:)`).

## Offline / previews
Use `MockReplayMarketProvider` (deterministic seeded random walk, zero network):

```swift
let service = MarketDataService(provider: MockReplayMarketProvider())
let vm = WatchlistViewModel(service: service)
MarketWatchlistScreen(vm: vm, signalSymbols: ["BTCUSDT"], onOpenSymbol: { _ in })
```

Both `MarketWatchlistScreen` and `MarketSymbolDetailScreen` include `#Preview`s
that use the mock provider.
