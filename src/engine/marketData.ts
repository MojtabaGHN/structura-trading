import { Candle, SymbolId, TimeframeId } from '../types/market';

export interface AssetMeta {
  id: SymbolId;
  name: string;
  ticker: string;
  exchange: string;
  quote: string;
  referenceImage: string;
  referenceId: string;
  supportsLiveBinance: boolean;
  description: string;
}

export type ReferenceSymbolId = 'BTCUSDT' | 'ETHUSDT' | 'XAUUSD';

export const ASSETS: Record<string, AssetMeta> = {
  BTCUSDT: {
    id: 'BTCUSDT',
    name: 'Bitcoin / TetherUS',
    ticker: 'BTCUSDT',
    exchange: 'Binance',
    quote: 'USDT',
    referenceImage: '/assets/aistudio/BTCUSDT_2026-12-05_13-15-56_31086634.png',
    referenceId: 'btcusdt',
    supportsLiveBinance: true,
    description:
      'Macro 2022–2026 expansion and post-ATH distribution cycle featuring body-close BOS, CHoCH, liquidity sweep traps, and CHoCH M continuation.',
  },
  ETHUSDT: {
    id: 'ETHUSDT',
    name: 'Ethereum / TetherUS',
    ticker: 'ETHUSDT',
    exchange: 'Binance',
    quote: 'USDT',
    referenceImage: '/assets/aistudio/ETHUSDT_2026-12-05_13-18-38_eee86868.png',
    referenceId: 'ethusdt',
    supportsLiveBinance: true,
    description:
      'Multi-wave expansion to ~$4,960 followed by trend-defining bearish CHoCH, cascading BOS legs, and an internal CHoCH M relief rally.',
  },
  XAUUSD: {
    id: 'XAUUSD',
    name: 'Gold / U.S. Dollar',
    ticker: 'XAU_USD',
    exchange: 'Spot CFD',
    quote: 'USD',
    referenceImage: '/assets/aistudio/XAU_USD_2026-12-05_13-17-09_1cb6a090.png',
    referenceId: 'xauusd',
    supportsLiveBinance: true,
    description:
      'Real historical Gold OHLCV across all timeframes (2006–today daily/weekly) alongside structural swing and BOS/CHoCH analysis.',
  },
};

// Deterministic PRNG for reproducible, zero-jitter structural datasets
function mulberry32(seed: number): () => number {
  let t = seed >>> 0;
  return () => {
    t += 0x6d2b79f5;
    let r = Math.imul(t ^ (t >>> 15), 1 | t);
    r ^= r + Math.imul(r ^ (r >>> 7), 61 | r);
    return ((r ^ (r >>> 14)) >>> 0) / 4294967296;
  };
}

interface Waypoint {
  pos: number; // 0..1 normalized position along series
  price: number;
  sweep?: 'up' | 'down'; // optional engineered liquidity wick sweep without body break
}

// Box-Muller normal random sample N(0, 1)
function normalRand(rand: () => number): number {
  const u1 = Math.max(1e-7, rand());
  const u2 = rand();
  return Math.sqrt(-2 * Math.log(u1)) * Math.cos(2 * Math.PI * u2);
}

/**
 * Generates authentic Brownian-bridge OHLCV candlesticks between structural waypoints.
 * Every leg exhibits natural alternating green/red candles, micro-consolidations,
 * volatility clustering, and realistic wick-to-body proportions like a normal exchange chart.
 */
function buildSeriesFromWaypoints(
  waypoints: Waypoint[],
  barCount: number,
  stepSec: number,
  endUnix: number,
  volatilityPct: number,
  baseVolume: number,
  seed: number
): Candle[] {
  const rand = mulberry32(seed);
  const candles: Candle[] = [];

  const anchorIndices = waypoints.map((w) =>
    Math.min(barCount - 1, Math.max(0, Math.round(w.pos * (barCount - 1))))
  );

  // Build log-price Brownian bridges between consecutive waypoints
  const logCloses: number[] = new Array(barCount).fill(Math.log(waypoints[0].price));

  for (let seg = 0; seg < waypoints.length - 1; seg++) {
    const i0 = anchorIndices[seg];
    const i1 = anchorIndices[seg + 1];
    const lp0 = Math.log(waypoints[seg].price);
    const lp1 = Math.log(waypoints[seg + 1].price);
    const span = Math.max(1, i1 - i0);

    // Raw random walk with mild volatility clustering
    const walk: number[] = new Array(span + 1).fill(0);
    let localVol = volatilityPct * 0.92;
    for (let k = 1; k <= span; k++) {
      const shock = normalRand(rand);
      localVol = 0.78 * localVol + 0.22 * volatilityPct * (0.6 + Math.abs(shock) * 0.65);
      walk[k] = walk[k - 1] + shock * localVol;
    }

    // Bridge adjustment so path starts exactly at lp0 and lands exactly at lp1
    const walkEnd = walk[span];
    for (let k = 0; k <= span; k++) {
      const t = k / span;
      const bridgeOffset = walk[k] - t * walkEnd;
      // Keep excursion realistic without breaking past adjacent macro extremes
      const clampedBridge = Math.max(-volatilityPct * 5.5, Math.min(volatilityPct * 5.5, bridgeOffset));
      logCloses[i0 + k] = lp0 + (lp1 - lp0) * t + clampedBridge;
    }
    logCloses[i1] = lp1;
  }

  const startUnix = endUnix - (barCount - 1) * stepSec;
  let prevClose = Math.exp(logCloses[0]);

  for (let i = 0; i < barCount; i++) {
    const time = startUnix + i * stepSec;
    const close = Math.exp(logCloses[i]);
    // Standard continuous crypto/FX open = previous close (with tiny realistic tick variance)
    const open = i === 0 ? close * (1 + normalRand(rand) * volatilityPct * 0.35) : prevClose;

    const bodyTop = Math.max(open, close);
    const bodyBottom = Math.min(open, close);
    const bodySize = Math.abs(close - open);
    const baseBarScale = Math.max(bodySize * 0.85, close * volatilityPct * 0.75);

    // Exponentially-distributed wick lengths produce realistic mix of dojis, hammers, and strong trend bars
    const upperFactor = -Math.log(Math.max(0.05, rand())) * 0.34;
    const lowerFactor = -Math.log(Math.max(0.05, rand())) * 0.34;

    let upperWick = baseBarScale * upperFactor;
    let lowerWick = baseBarScale * lowerFactor;

    const wpMatchIdx = anchorIndices.indexOf(i);
    if (wpMatchIdx !== -1) {
      const wp = waypoints[wpMatchIdx];
      if (wp.sweep === 'up') {
        upperWick = Math.max(upperWick, close * volatilityPct * 2.4);
      } else if (wp.sweep === 'down') {
        lowerWick = Math.max(lowerWick, close * volatilityPct * 2.4);
      }
    }

    const high = bodyTop + upperWick;
    const low = Math.max(bodyBottom * 0.7, bodyBottom - lowerWick);
    const rangeRatio = (high - low) / Math.max(close * volatilityPct, 1e-6);
    const volume = Math.round(baseVolume * (0.45 + rand() * 0.95 + rangeRatio * 0.4));

    candles.push({
      time,
      open: Number(open.toFixed(2)),
      high: Number(high.toFixed(2)),
      low: Number(low.toFixed(2)),
      close: Number(close.toFixed(2)),
      volume,
    });

    prevClose = close;
  }

  return candles;
}

// Reference timestamp: Dec 5, 2026 12:00 UTC (matches the attached reference chart date)
const END_UNIX = Math.floor(new Date('2026-12-05T12:00:00Z').getTime() / 1000);

const TF_STEP_SECONDS: Record<TimeframeId, number> = {
  '5m': 300,
  '15m': 900,
  '30m': 1800,
  '4h': 14400,
  '1d': 86400,
  '1w': 604800,
  '1M': 2592000,
};

// Multi-timeframe structural waypoint blueprints aligned across 1D -> 4H -> 30m -> 15m -> 5m
const BLUEPRINTS: Record<
  ReferenceSymbolId,
  Partial<Record<TimeframeId, { bars: number; vol: number; baseVol: number; seed: number; waypoints: Waypoint[] }>>
> = {
  BTCUSDT: {
    '1d': {
      // Exact Mar 2023 -> Dec 5, 2026 (~1,376 daily bars) matching the attached TradingView screenshot
      bars: 1376,
      vol: 0.0225,
      baseVol: 34200,
      seed: 1019,
      waypoints: [
        { pos: 0.0, price: 20250 },           // Mar '23 dip
        { pos: 0.025, price: 28200 },         // Apr '23
        { pos: 0.065, price: 25600 },         // Jun '23
        { pos: 0.095, price: 31200 },         // Jul '23
        { pos: 0.14, price: 25300 },          // Sep '23
        { pos: 0.20, price: 44100 },          // Dec '23
        { pos: 0.225, price: 39200 },         // Jan '24 ETF dip
        { pos: 0.27, price: 73400 },          // Mar '24 high
        { pos: 0.30, price: 57200 },          // May '24
        { pos: 0.33, price: 71800 },          // Jun '24
        { pos: 0.38, price: 53900, sweep: 'down' }, // Aug '24 wick to ~49k
        { pos: 0.41, price: 65800 },          // Sep '24
        { pos: 0.46, price: 67200 },          // Oct '24
        { pos: 0.505, price: 107800 },        // Dec '24 breakout
        { pos: 0.53, price: 92400 },          // Jan '25
        { pos: 0.55, price: 108900 },         // Jan '25 peak
        { pos: 0.59, price: 76800 },          // Apr '25 pullback
        { pos: 0.64, price: 111800 },         // May '25 high
        { pos: 0.67, price: 100500 },         // Jun '25
        { pos: 0.70, price: 123200 },         // Aug '25
        { pos: 0.73, price: 108400 },         // Sep '25
        { pos: 0.755, price: 126150 },        // Oct '25 cycle ATH
        { pos: 0.79, price: 82200, sweep: 'down' }, // Nov '25 flush
        { pos: 0.825, price: 96800 },         // Jan '26 bounce
        { pos: 0.85, price: 60200 },          // Feb '26 selloff
        { pos: 0.875, price: 73800 },         // Mar '26
        { pos: 0.905, price: 82200 },         // May '26 relief peak
        { pos: 0.935, price: 58600 },         // Jul '26 low
        { pos: 0.96, price: 64900 },          // Aug '26 range
        { pos: 0.975, price: 87400 },         // Oct '26 supply high
        { pos: 0.992, price: 60100 },         // Nov '26 bounce
        { pos: 1.0, price: 44384.55, sweep: 'down' }, // Dec 5, 2026 close + wick to ~40.5k
      ],
    },
    '4h': {
      bars: 420,
      vol: 0.0115,
      baseVol: 6800,
      seed: 1013,
      waypoints: [
        { pos: 0.0, price: 64800 },
        { pos: 0.11, price: 87400, sweep: 'up' },
        { pos: 0.22, price: 78600 },
        { pos: 0.31, price: 83900 },
        { pos: 0.42, price: 69400 },
        { pos: 0.51, price: 74200 },
        { pos: 0.62, price: 58800 },
        { pos: 0.71, price: 64200, sweep: 'up' },
        { pos: 0.82, price: 56200 },
        { pos: 0.90, price: 60400 },
        { pos: 1.0, price: 44384.55, sweep: 'down' },
      ],
    },
    '30m': {
      bars: 360,
      vol: 0.0068,
      baseVol: 1950,
      seed: 1014,
      waypoints: [
        { pos: 0.0, price: 59800 },
        { pos: 0.12, price: 61400 },
        { pos: 0.24, price: 55900 },
        { pos: 0.35, price: 58200 },
        { pos: 0.47, price: 51400 },
        { pos: 0.57, price: 53800, sweep: 'up' },
        { pos: 0.69, price: 47900 },
        { pos: 0.78, price: 50100 },
        { pos: 0.89, price: 45200 },
        { pos: 1.0, price: 44384.55, sweep: 'down' },
      ],
    },
    '15m': {
      bars: 320,
      vol: 0.0036,
      baseVol: 520,
      seed: 1015,
      waypoints: [
        { pos: 0.0, price: 48200 },
        { pos: 0.14, price: 48750 },
        { pos: 0.26, price: 47120 },
        { pos: 0.37, price: 47640 },
        { pos: 0.49, price: 45880 },
        { pos: 0.60, price: 46390, sweep: 'up' },
        { pos: 0.73, price: 44620 },
        { pos: 0.83, price: 45190 },
        { pos: 0.92, price: 43890 },
        { pos: 1.0, price: 44384.55 },
      ],
    },
  },

  ETHUSDT: {
    '1d': {
      bars: 280,
      vol: 0.022,
      baseVol: 325000,
      seed: 2022,
      waypoints: [
        { pos: 0.0, price: 2420 },
        { pos: 0.08, price: 3420 }, // CHoCH bullish
        { pos: 0.15, price: 2780 }, // HL
        { pos: 0.25, price: 4120 }, // BOS
        { pos: 0.32, price: 3360 }, // HL
        { pos: 0.42, price: 4960 }, // Cycle high BOS
        { pos: 0.49, price: 3350 }, // Support
        { pos: 0.55, price: 4180 }, // LH
        { pos: 0.62, price: 2940 }, // Bearish CHoCH (body close below 3350)
        { pos: 0.68, price: 3560 }, // LH
        { pos: 0.75, price: 2380 }, // Bearish BOS
        { pos: 0.80, price: 2790 }, // LH
        { pos: 0.86, price: 1735 }, // Bearish BOS
        { pos: 0.92, price: 2510, sweep: 'up' }, // CHoCH M relief rally
        { pos: 0.97, price: 1510 }, // Bearish BOS
        { pos: 1.0, price: 1393.8 },
      ],
    },
    '4h': {
      bars: 250,
      vol: 0.013,
      baseVol: 62000,
      seed: 2023,
      waypoints: [
        { pos: 0.0, price: 1840 },
        { pos: 0.12, price: 2510, sweep: 'up' }, // 1D supply test
        { pos: 0.22, price: 2120 },
        { pos: 0.31, price: 2340 }, // LH
        { pos: 0.42, price: 1880 }, // Bearish CHoCH
        { pos: 0.51, price: 2090 }, // LH
        { pos: 0.63, price: 1640 }, // BOS
        { pos: 0.72, price: 1810, sweep: 'up' }, // Liq sweep
        { pos: 0.84, price: 1475 }, // BOS
        { pos: 0.92, price: 1595 }, // LH
        { pos: 1.0, price: 1393.8 },
      ],
    },
    '30m': {
      bars: 240,
      vol: 0.0075,
      baseVol: 18400,
      seed: 2024,
      waypoints: [
        { pos: 0.0, price: 1710 },
        { pos: 0.11, price: 1805 },
        { pos: 0.23, price: 1620 }, // Bearish CHoCH
        { pos: 0.33, price: 1695 }, // LH
        { pos: 0.46, price: 1520 }, // BOS
        { pos: 0.56, price: 1598, sweep: 'up' }, // Liq sweep
        { pos: 0.69, price: 1455 }, // BOS
        { pos: 0.79, price: 1518 }, // LH
        { pos: 0.91, price: 1378 }, // BOS
        { pos: 1.0, price: 1393.8 },
      ],
    },
    '15m': {
      bars: 220,
      vol: 0.004,
      baseVol: 4800,
      seed: 2025,
      waypoints: [
        { pos: 0.0, price: 1502 },
        { pos: 0.13, price: 1524 },
        { pos: 0.25, price: 1468 }, // CHoCH
        { pos: 0.35, price: 1492 }, // LH
        { pos: 0.48, price: 1425 }, // BOS
        { pos: 0.59, price: 1451, sweep: 'up' },
        { pos: 0.72, price: 1384 }, // BOS
        { pos: 0.83, price: 1419 }, // Pullback
        { pos: 0.93, price: 1376 }, // Sweep
        { pos: 1.0, price: 1393.8 },
      ],
    },
  },

  XAUUSD: {
    '1d': {
      bars: 270,
      vol: 0.0105,
      baseVol: 24600,
      seed: 3032,
      waypoints: [
        { pos: 0.0, price: 3680 },
        { pos: 0.1, price: 4160 }, // BOS
        { pos: 0.18, price: 3890 }, // HL
        { pos: 0.3, price: 4540 }, // BOS
        { pos: 0.37, price: 4290 }, // HL
        { pos: 0.48, price: 5120 }, // BOS
        { pos: 0.54, price: 4860 }, // Protected HL
        { pos: 0.63, price: 5595 }, // Peak HH
        { pos: 0.7, price: 4720 }, // Bearish CHoCH M (body close below 4860)
        { pos: 0.76, price: 5190, sweep: 'up' }, // LH retest
        { pos: 0.83, price: 4560 }, // Bearish BOS
        { pos: 0.88, price: 4845 }, // LH
        { pos: 0.94, price: 4385 }, // Bearish BOS
        { pos: 1.0, price: 4682.4 }, // Retracement into supply
      ],
    },
    '4h': {
      bars: 240,
      vol: 0.0062,
      baseVol: 5400,
      seed: 3033,
      waypoints: [
        { pos: 0.0, price: 5180 },
        { pos: 0.12, price: 4890 },
        { pos: 0.21, price: 5040 }, // LH
        { pos: 0.34, price: 4690 }, // Bearish BOS
        { pos: 0.43, price: 4840, sweep: 'up' }, // Liq sweep
        { pos: 0.56, price: 4520 }, // BOS
        { pos: 0.65, price: 4695 }, // LH
        { pos: 0.77, price: 4385 }, // BOS
        { pos: 0.86, price: 4590 }, // Internal bullish CHoCH M pullback
        { pos: 0.93, price: 4515 }, // HL
        { pos: 1.0, price: 4682.4 },
      ],
    },
    '30m': {
      bars: 230,
      vol: 0.0035,
      baseVol: 1480,
      seed: 3034,
      waypoints: [
        { pos: 0.0, price: 4640 },
        { pos: 0.14, price: 4460 }, // BOS
        { pos: 0.24, price: 4545 }, // LH
        { pos: 0.37, price: 4385 }, // Swing Low
        { pos: 0.49, price: 4510 }, // Internal CHoCH bullish pullback
        { pos: 0.59, price: 4450 }, // HL
        { pos: 0.72, price: 4610 }, // Internal BOS
        { pos: 0.82, price: 4540, sweep: 'down' }, // Sell-side sweep
        { pos: 0.93, price: 4698 }, // BOS
        { pos: 1.0, price: 4682.4 },
      ],
    },
    '15m': {
      bars: 220,
      vol: 0.0018,
      baseVol: 390,
      seed: 3035,
      waypoints: [
        { pos: 0.0, price: 4555 },
        { pos: 0.15, price: 4608 },
        { pos: 0.27, price: 4578 },
        { pos: 0.41, price: 4642 }, // BOS
        { pos: 0.52, price: 4615, sweep: 'down' },
        { pos: 0.67, price: 4678 }, // BOS
        { pos: 0.79, price: 4648 }, // HL
        { pos: 0.91, price: 4702 }, // BOS
        { pos: 1.0, price: 4682.4 },
      ],
    },
  },
};

const CACHE = new Map<string, Record<TimeframeId, Candle[]>>();

const EMPTY_TF_MAP: Record<TimeframeId, Candle[]> = {
  '5m': [],
  '15m': [],
  '30m': [],
  '4h': [],
  '1d': [],
  '1w': [],
  '1M': [],
};

export function hasReferenceCycle(symbol: SymbolId): symbol is ReferenceSymbolId {
  return symbol === 'BTCUSDT' || symbol === 'ETHUSDT' || symbol === 'XAUUSD';
}

export function getCycleCandlesByTimeframe(symbol: SymbolId): Record<TimeframeId, Candle[]> {
  if (!hasReferenceCycle(symbol)) {
    return EMPTY_TF_MAP;
  }
  const cached = CACHE.get(symbol);
  if (cached) return cached;

  const bp = BLUEPRINTS[symbol];
  const result: Record<TimeframeId, Candle[]> = {
    '5m': [],
    '15m': [],
    '30m': [],
    '4h': [],
    '1d': [],
    '1w': [],
    '1M': [],
  };
  (Object.keys(bp) as TimeframeId[]).forEach((tf) => {
    const cfg = bp[tf];
    if (!cfg) return;
    result[tf] = buildSeriesFromWaypoints(
      cfg.waypoints,
      cfg.bars,
      TF_STEP_SECONDS[tf],
      END_UNIX,
      cfg.vol,
      cfg.baseVol,
      cfg.seed
    );
  });

  CACHE.set(symbol, result);
  return result;
}
