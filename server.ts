import 'dotenv/config';
import express from 'express';
import { createSignalAlertTracker } from './src/engine/signal-alerts.mjs';
import fs from 'fs';
import path from 'path';
import { fileURLToPath } from 'url';
import { GoogleGenAI, Type } from '@google/genai';
import {
  getRelatedPairInfo,
  getWitnessSymbols,
  SYMBOL_CATALOG,
  SYMBOL_MAP,
  type SymbolDefinition,
} from './src/engine/symbolCatalog.ts';
import {
  analyzeMarketStructure,
  evaluateWitnessOte,
  formatPrice,
  TIMEFRAME_LABELS,
} from './src/engine/marketStructure.ts';
import { renderOteChartPng, renderOteChartSnapshot } from './src/engine/chartSnapshot.ts';
import {
  buildChartAnalysisGeometry,
  buildWitnessPairAnalysis,
  computeSmartSnapshotWindow,
  findTriggerBreak,
  matchOteZoneStrictly,
  METADATA_TIMESTAMP_UNIT,
  parseStableZoneId,
  SIGNAL_ANALYSIS_SCHEMA_VERSION,
  TIMESTAMP_UNIT,
  type ChartAnchorName,
  type ChartFramingOptions,
  type ChartZoomMode,
  type SignalAnalysisResponse,
  type SmartSnapshotWindowResult,
} from './src/engine/signalAnalysis.ts';
import {
  buildCanonicalSignalId,
  normalizeFeedQueryFilters,
  SIGNAL_FEED_SCHEMA_VERSION,
  SignalFeedStore,
  type FeedDecisionSource,
  type FeedScannerFilters,
  type FeedSignalItem,
  type PersistedSignalState,
} from './src/engine/signalFeed.ts';
import {
  buildAnalysisCacheKey,
  SignalAnalysisCacheManager,
  type AnalysisCacheEntry,
  type DecisionOverlay,
} from './src/engine/analysisCache.ts';
import {
  buildSignalReasonInfo,
  buildSignalStrategyInfo,
} from './src/engine/signalStrategy.ts';
import type {
  MarketConfluenceSnapshot,
  OteMarketScope,
  OtePairConfluence,
  OteScanHit,
  OteZone,
  SensitivityMode,
  StructureAnalysisResult,
  TelegramScannerConfig,
  TelegramSignalLog,
  TimeframeId,
  TrendDirection,
  WitnessChartSummary,
  WitnessOteSnapshot,
  WitnessPendingOte,
} from './src/types/market.ts';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const app = express();
const PORT = Number(process.env.PORT) || 3000;

app.use(express.json({ limit: '15mb' }));

// Enable CORS on /api/*, /signals*, and /health so iOS Simulator / Xcode / external clients can call the API cleanly
app.use(['/api', '/signals', '/health'], (req, res, next) => {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization, If-None-Match');
  res.setHeader(
    'Access-Control-Expose-Headers',
    'ETag, X-Snapshot-Version, X-Chart-Zoom, X-Chart-Visible-Bars, X-Chart-Total-Bars, X-Chart-From-Time, X-Chart-To-Time, X-Chart-All-Anchors-In-Frame, X-Chart-History-Status, X-Chart-Signal-Id, X-Chart-Render-Ms, X-Analysis-Cache, X-Analysis-Computed-At, X-Analysis-Age-Ms'
  );
  if (req.method === 'OPTIONS') {
    res.sendStatus(204);
    return;
  }
  next();
});

// Allowed reference chart paths (strict allowlist prevents path traversal)
const REFERENCE_CHARTS: Record<string, { file: string; symbol: string; timeframe: string }> = {
  btcusdt: {
    file: 'BTCUSDT_2026-12-05_13-15-56_31086634.png',
    symbol: 'BTCUSDT',
    timeframe: '1D',
  },
  ethusdt: {
    file: 'ETHUSDT_2026-12-05_13-18-38_eee86868.png',
    symbol: 'ETHUSDT',
    timeframe: '1D',
  },
  xauusd: {
    file: 'XAU_USD_2026-12-05_13-17-09_1cb6a090.png',
    symbol: 'XAU_USD',
    timeframe: '1D',
  },
};

function getGeminiClient(): GoogleGenAI {
  const apiKey = process.env.GEMINI_API_KEY;
  if (!apiKey) {
    throw new Error(
      'GEMINI_API_KEY is not configured. Add your key in the Settings > Secrets panel.'
    );
  }
  return new GoogleGenAI({
    apiKey,
    httpOptions: {
      headers: {
        'User-Agent': 'aistudio-build',
      },
    },
  });
}

interface CandleRecord {
  time: number;
  open: number;
  high: number;
  low: number;
  close: number;
  volume: number;
}

const VALID_INTERVALS = new Set(['5m', '15m', '30m', '4h', '1d']);

const INTERVAL_MS: Record<string, number> = {
  '5m': 5 * 60 * 1000,
  '15m': 15 * 60 * 1000,
  '30m': 30 * 60 * 1000,
  '4h': 4 * 60 * 60 * 1000,
  '1d': 24 * 60 * 60 * 1000,
};

// In-memory cache: keep historical archive and refresh live tail every 60s
const klineCache = new Map<string, { fetchedAt: number; source: string; candles: CandleRecord[] }>();
const CACHE_TTL_MS = 60_000;
const INDEX_CACHE_TTL_MS = 90_000;

async function fetchJsonWithFallback(urls: string[], timeoutMs = 10000): Promise<unknown> {
  let lastError = 'Network request failed';
  for (const url of urls) {
    try {
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), timeoutMs);
      const res = await fetch(url, {
        signal: controller.signal,
        headers: {
          Accept: 'application/json',
          'User-Agent': 'Mozilla/5.0',
        },
      });
      clearTimeout(timer);
      if (!res.ok) {
        lastError = `HTTP ${res.status}`;
        continue;
      }
      return await res.json();
    } catch (err) {
      lastError = err instanceof Error ? err.message : 'Network error';
    }
  }
  throw new Error(lastError);
}

async function fetchBinanceRange(
  symbol: string,
  interval: string,
  startTimeMs: number,
  endTimeMs: number
): Promise<CandleRecord[]> {
  const stepMs = INTERVAL_MS[interval] || 86_400_000;
  const pageSpanMs = 1000 * stepMs;
  const pageStarts: number[] = [];

  for (let t = startTimeMs; t <= endTimeMs; t += pageSpanMs) {
    pageStarts.push(t);
  }

  const allRows: CandleRecord[] = [];
  for (let i = 0; i < pageStarts.length; i += 6) {
    const batch = pageStarts.slice(i, i + 6);
    const pages = await Promise.all(
      batch.map((st) =>
        fetchJsonWithFallback([
          `https://data-api.binance.vision/api/v3/klines?symbol=${encodeURIComponent(symbol)}&interval=${encodeURIComponent(interval)}&startTime=${st}&limit=1000`,
          `https://api.binance.com/api/v3/klines?symbol=${encodeURIComponent(symbol)}&interval=${encodeURIComponent(interval)}&startTime=${st}&limit=1000`,
        ]).catch(() => [])
      )
    );
    for (const page of pages) {
      if (!Array.isArray(page)) continue;
      for (const row of page as Array<Array<string | number>>) {
        allRows.push({
          time: Math.floor(Number(row[0]) / 1000),
          open: Number(row[1]),
          high: Number(row[2]),
          low: Number(row[3]),
          close: Number(row[4]),
          volume: Number(row[5]),
        });
      }
    }
  }

  return allRows;
}

async function fetchBitstampBtcPreBinanceDaily(): Promise<CandleRecord[]> {
  // Bitstamp BTC/USD starts 2011-08-18 (1313625600) up to Binance launch 2017-08-17 (1502928000)
  const starts = [1313625600, 1313625600 + 1000 * 86400, 1313625600 + 2000 * 86400];
  const pages = await Promise.all(
    starts.map((s) =>
      fetchJsonWithFallback([
        `https://www.bitstamp.net/api/v2/ohlc/btcusd/?step=86400&start=${s}&limit=1000`,
      ]).catch(() => null)
    )
  );

  const out: CandleRecord[] = [];
  for (const p of pages) {
    const ohlc = (p as { data?: { ohlc?: Array<Record<string, string>> } } | null)?.data?.ohlc;
    if (!Array.isArray(ohlc)) continue;
    for (const row of ohlc) {
      const time = Number(row.timestamp);
      if (time >= 1502928000) continue;
      const open = Number(row.open);
      const high = Number(row.high);
      const low = Number(row.low);
      const close = Number(row.close);
      const volume = Number(row.volume);
      if (Number.isFinite(open) && Number.isFinite(close) && close > 0) {
        out.push({ time, open, high, low, close, volume });
      }
    }
  }
  return out;
}

async function fetchBitfinexEthPreBinanceDaily(): Promise<CandleRecord[]> {
  // Bitfinex tETHUSD starts 2016-03-09 up to Binance ETHUSDT launch 2017-08-17 (1502928000)
  const raw = await fetchJsonWithFallback([
    'https://api-pub.bitfinex.com/v2/candles/trade:1D:tETHUSD/hist?sort=1&limit=1000&end=1502928000000',
  ]).catch(() => null);

  if (!Array.isArray(raw)) return [];
  const out: CandleRecord[] = [];
  for (const row of raw as number[][]) {
    const time = Math.floor(Number(row[0]) / 1000);
    if (time >= 1502928000) continue;
    // Bitfinex candle format: [MTS, OPEN, CLOSE, HIGH, LOW, VOLUME]
    const open = Number(row[1]);
    const close = Number(row[2]);
    const high = Number(row[3]);
    const low = Number(row[4]);
    const volume = Number(row[5]) || 0;
    if (Number.isFinite(open) && Number.isFinite(close) && close > 0) {
      out.push({ time, open, high, low, close, volume });
    }
  }
  return out;
}

async function fetchYahooSymbolCandles(
  upstreamSymbol: string,
  interval: string,
  precision: number
): Promise<CandleRecord[]> {
  const yahooConfig: Record<string, { range: string; yInterval: string; agg4h?: boolean }> = {
    '1d': { range: '20y', yInterval: '1d' },
    '4h': { range: '1y', yInterval: '1h', agg4h: true },
    '30m': { range: '60d', yInterval: '30m' },
    '15m': { range: '1mo', yInterval: '15m' },
    '5m': { range: '1mo', yInterval: '5m' },
  };
  const cfg = yahooConfig[interval] ?? yahooConfig['1d'];
  const encoded = encodeURIComponent(upstreamSymbol);
  const urls = [
    `https://query1.finance.yahoo.com/v8/finance/chart/${encoded}?range=${cfg.range}&interval=${cfg.yInterval}`,
    `https://query2.finance.yahoo.com/v8/finance/chart/${encoded}?range=${cfg.range}&interval=${cfg.yInterval}`,
  ];
  const data = (await fetchJsonWithFallback(urls)) as {
    chart?: {
      result?: Array<{
        timestamp?: number[];
        indicators?: {
          quote?: Array<{
            open?: Array<number | null>;
            high?: Array<number | null>;
            low?: Array<number | null>;
            close?: Array<number | null>;
            volume?: Array<number | null>;
          }>;
        };
      }>;
    };
  };

  const result = data.chart?.result?.[0];
  const timestamps = result?.timestamp ?? [];
  const quote = result?.indicators?.quote?.[0];
  if (!timestamps.length || !quote) return [];

  const dp = Math.min(8, Math.max(2, precision));
  const rawCandles: CandleRecord[] = [];
  for (let i = 0; i < timestamps.length; i++) {
    const o = quote.open?.[i];
    const h = quote.high?.[i];
    const l = quote.low?.[i];
    const c = quote.close?.[i];
    const v = quote.volume?.[i] ?? 0;
    if (o == null || h == null || l == null || c == null) continue;
    if (!Number.isFinite(o) || !Number.isFinite(c) || c <= 0) continue;
    let time = Number(timestamps[i]);
    if (interval === '1d') {
      const d = new Date(time * 1000);
      time = Math.floor(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()) / 1000);
    }
    const normHigh = Math.max(o, h, c);
    const normLow = Math.min(o, l, c);
    rawCandles.push({
      time,
      open: Number(o.toFixed(dp)),
      high: Number(normHigh.toFixed(dp)),
      low: Number(normLow.toFixed(dp)),
      close: Number(c.toFixed(dp)),
      volume: Number(v) || 0,
    });
  }

  if (!cfg.agg4h) {
    return dedupeAndSort(rawCandles);
  }

  // Aggregate 1h bars cleanly into 4h blocks
  const by4h = new Map<number, CandleRecord>();
  for (const bar of dedupeAndSort(rawCandles)) {
    const bucket = Math.floor(bar.time / 14400) * 14400;
    const ex = by4h.get(bucket);
    if (!ex) {
      by4h.set(bucket, { ...bar, time: bucket });
    } else {
      ex.high = Math.max(ex.high, bar.high);
      ex.low = Math.min(ex.low, bar.low);
      ex.close = bar.close;
      ex.volume += bar.volume;
    }
  }
  return [...by4h.values()].sort((a, b) => a.time - b.time);
}

async function fetchBinanceSymbolCandles(
  symbol: string,
  interval: string
): Promise<{ candles: CandleRecord[]; source: string }> {
  const nowMs = Date.now();
  const binanceLaunchMs = 1502928000000; // 2017-08-17T00:00:00Z

  if (interval === '1d') {
    const binanceCandles = await fetchBinanceRange(symbol, interval, binanceLaunchMs, nowMs);

    if (symbol === 'BTCUSDT' || symbol === 'ETHUSDT') {
      const preDaily =
        symbol === 'BTCUSDT'
          ? await fetchBitstampBtcPreBinanceDaily()
          : await fetchBitfinexEthPreBinanceDaily();

      return {
        candles: dedupeAndSort([...preDaily, ...binanceCandles]),
        source: symbol === 'BTCUSDT' ? 'bitstamp-binance-live' : 'bitfinex-binance-live',
      };
    }

    return {
      candles: dedupeAndSort(binanceCandles),
      source: 'binance-live',
    };
  }

  const stepMs = INTERVAL_MS[interval];
  const lookbackBars = interval === '4h' ? 2500 : interval === '30m' ? 2000 : 1500;
  const startMs = Math.max(binanceLaunchMs, nowMs - lookbackBars * stepMs);
  return {
    candles: dedupeAndSort(await fetchBinanceRange(symbol, interval, startMs, nowMs)),
    source: 'binance-live',
  };
}

// ─── Crypto Market Cap & Dominance Index Engine (BTC.D, USDT.D, TOTAL/1/2/3, OTHERS) ───

interface CryptoMarketMeta {
  fetchedAt: number;
  totalMarketCapUsd: number;
  usdtCapUsd: number;
  allStablesCapUsd: number;
  supplies: Record<string, number>; // Binance symbol -> circulating supply
  usdtDailyHistory: Map<string, number>; // YYYY-MM-DD -> USD
  stablesDailyHistory: Map<string, number>; // YYYY-MM-DD -> USD
}

const DEFAULT_SUPPLIES: Record<string, number> = {
  BTCUSDT: 20_119_925,
  ETHUSDT: 122_282_198,
  BNBUSDT: 131_508_972,
  XRPUSDT: 63_516_606_953,
  SOLUSDT: 593_811_510,
  TRXUSDT: 95_076_253_815,
  DOGEUSDT: 157_061_952_859,
  ADAUSDT: 36_800_000_000,
  LINKUSDT: 657_099_970,
  AVAXUSDT: 414_000_000,
  LTCUSDT: 75_600_000,
  BCHUSDT: 19_850_000,
  DOTUSDT: 1_550_000_000,
  UNIUSDT: 600_500_000,
  AAVEUSDT: 15_080_000,
  NEARUSDT: 1_190_000_000,
};

const TOP_NON_STABLE_BASKET = [
  'BTCUSDT',
  'ETHUSDT',
  'BNBUSDT',
  'XRPUSDT',
  'SOLUSDT',
  'TRXUSDT',
  'DOGEUSDT',
  'ADAUSDT',
];

const OTHERS_PROXY_BASKET = [
  'LINKUSDT',
  'AVAXUSDT',
  'LTCUSDT',
  'BCHUSDT',
  'DOTUSDT',
  'UNIUSDT',
  'AAVEUSDT',
  'NEARUSDT',
];

const CG_SYMBOL_TO_BINANCE: Record<string, string> = {
  btc: 'BTCUSDT',
  eth: 'ETHUSDT',
  bnb: 'BNBUSDT',
  xrp: 'XRPUSDT',
  sol: 'SOLUSDT',
  trx: 'TRXUSDT',
  doge: 'DOGEUSDT',
  ada: 'ADAUSDT',
  link: 'LINKUSDT',
  avax: 'AVAXUSDT',
  ltc: 'LTCUSDT',
  bch: 'BCHUSDT',
  dot: 'DOTUSDT',
  uni: 'UNIUSDT',
  aave: 'AAVEUSDT',
  near: 'NEARUSDT',
};

let cryptoMetaCache: CryptoMarketMeta | null = null;
const META_TTL_MS = 10 * 60_000;
const indexBuildInFlight = new Map<string, Promise<void>>();

function utcDateKey(unixSec: number): string {
  const d = new Date(unixSec * 1000);
  const y = d.getUTCFullYear();
  const m = String(d.getUTCMonth() + 1).padStart(2, '0');
  const day = String(d.getUTCDate()).padStart(2, '0');
  return `${y}-${m}-${day}`;
}

function parseLlamaHistory(raw: unknown): Map<string, number> {
  const out = new Map<string, number>();
  if (!Array.isArray(raw)) return out;
  for (const row of raw as Array<{ date?: string | number; totalCirculatingUSD?: { peggedUSD?: number } }>) {
    const ts = Number(row.date);
    const val = Number(row.totalCirculatingUSD?.peggedUSD);
    if (Number.isFinite(ts) && Number.isFinite(val) && val > 0) {
      out.set(utcDateKey(ts), val);
    }
  }
  return out;
}

function lookupHistoryCap(map: Map<string, number>, unixSec: number, fallback: number): number {
  if (map.size === 0) return fallback;
  // Walk back up to 5 days for exact match (handles intraday / today lag)
  for (let offset = 0; offset <= 5; offset++) {
    const val = map.get(utcDateKey(unixSec - offset * 86400));
    if (val !== undefined) return val;
  }
  // Pre-history fallback (before Nov 2017): scale gently
  if (unixSec < 1511913600) {
    return Math.min(fallback, 700_000_000);
  }
  return fallback;
}

function estimateBtcSupplyAt(unixSec: number, liveBtcSupply: number): number {
  const nowSec = Math.floor(Date.now() / 1000);
  const milestones: Array<[number, number]> = [
    [1313625600, 7_050_000], // Aug 2011
    [1354060800, 10_500_000], // Nov 2012 halving
    [1468022400, 15_750_000], // Jul 2016 halving
    [1502928000, 16_500_000], // Aug 2017
    [1589155200, 18_375_000], // May 2020 halving
    [1713571200, 19_687_500], // Apr 2024 halving
    [nowSec, liveBtcSupply],
  ];
  if (unixSec <= milestones[0][0]) return milestones[0][1];
  for (let i = 1; i < milestones.length; i++) {
    const [t0, s0] = milestones[i - 1];
    const [t1, s1] = milestones[i];
    if (unixSec <= t1) {
      const frac = Math.max(0, Math.min(1, (unixSec - t0) / Math.max(1, t1 - t0)));
      return s0 + (s1 - s0) * frac;
    }
  }
  return liveBtcSupply;
}

async function getCryptoMarketMeta(): Promise<CryptoMarketMeta> {
  if (cryptoMetaCache && Date.now() - cryptoMetaCache.fetchedAt < META_TTL_MS) {
    return cryptoMetaCache;
  }

  const [globalRes, marketsRes, usdtHistRes, allStablesHistRes] = await Promise.all([
    fetchJsonWithFallback(['https://api.coingecko.com/api/v3/global'], 7000).catch(() => null),
    fetchJsonWithFallback(
      ['https://api.coingecko.com/api/v3/coins/markets?vs_currency=usd&order=market_cap_desc&per_page=35&page=1'],
      7000
    ).catch(() => null),
    fetchJsonWithFallback(['https://stablecoins.llama.fi/stablecoincharts/all?stablecoin=1'], 9000).catch(
      () => null
    ),
    fetchJsonWithFallback(['https://stablecoins.llama.fi/stablecoincharts/all'], 9000).catch(() => null),
  ]);

  const supplies: Record<string, number> = { ...DEFAULT_SUPPLIES };
  let totalMarketCapUsd = cryptoMetaCache?.totalMarketCapUsd ?? 1_752_090_000_000;
  let usdtCapUsd = cryptoMetaCache?.usdtCapUsd ?? 172_610_000_000;
  let usdcCapUsd = 69_260_000_000;

  const globalData = (globalRes as { data?: { total_market_cap?: { usd?: number } } } | null)?.data;
  if (globalData?.total_market_cap?.usd && Number.isFinite(globalData.total_market_cap.usd)) {
    totalMarketCapUsd = globalData.total_market_cap.usd;
  }

  if (Array.isArray(marketsRes)) {
    for (const coin of marketsRes as Array<{
      symbol?: string;
      circulating_supply?: number;
      market_cap?: number;
    }>) {
      const sym = String(coin.symbol ?? '').toLowerCase();
      if (sym === 'usdt' && Number.isFinite(coin.market_cap) && (coin.market_cap ?? 0) > 0) {
        usdtCapUsd = coin.market_cap!;
      } else if (sym === 'usdc' && Number.isFinite(coin.market_cap) && (coin.market_cap ?? 0) > 0) {
        usdcCapUsd = coin.market_cap!;
      }
      const bSym = CG_SYMBOL_TO_BINANCE[sym];
      if (bSym && Number.isFinite(coin.circulating_supply) && (coin.circulating_supply ?? 0) > 0) {
        supplies[bSym] = coin.circulating_supply!;
      }
    }
  }

  const usdtDailyHistory = parseLlamaHistory(usdtHistRes);
  const stablesDailyHistory = parseLlamaHistory(allStablesHistRes);

  // Latest DefiLlama total stables if available, else USDT + USDC + ~10% minor stables
  let allStablesCapUsd = usdtCapUsd + usdcCapUsd + usdtCapUsd * 0.14;
  if (stablesDailyHistory.size > 0) {
    const vals = [...stablesDailyHistory.values()];
    const latestLlama = vals[vals.length - 1];
    if (Number.isFinite(latestLlama) && latestLlama > usdtCapUsd) {
      allStablesCapUsd = latestLlama;
    }
  }

  cryptoMetaCache = {
    fetchedAt: Date.now(),
    totalMarketCapUsd,
    usdtCapUsd,
    allStablesCapUsd,
    supplies,
    usdtDailyHistory,
    stablesDailyHistory,
  };
  return cryptoMetaCache;
}

async function getCachedBinanceSeries(symbol: string, interval: string): Promise<CandleRecord[]> {
  const key = `${symbol}-${interval}`;
  const cached = klineCache.get(key);
  if (cached && Date.now() - cached.fetchedAt < INDEX_CACHE_TTL_MS) {
    return cached.candles;
  }
  const nowMs = Date.now();
  const binanceLaunchMs = 1502928000000;
  let candles: CandleRecord[];
  if (interval === '1d') {
    candles = dedupeAndSort(await fetchBinanceRange(symbol, interval, binanceLaunchMs, nowMs));
  } else {
    const stepMs = INTERVAL_MS[interval];
    const lookbackBars = interval === '4h' ? 2000 : interval === '30m' ? 1600 : 1200;
    const startMs = Math.max(binanceLaunchMs, nowMs - lookbackBars * stepMs);
    candles = dedupeAndSort(await fetchBinanceRange(symbol, interval, startMs, nowMs));
  }
  if (candles.length > 0 && symbol !== 'BTCUSDT' && symbol !== 'ETHUSDT') {
    klineCache.set(key, { fetchedAt: Date.now(), source: 'binance-live', candles });
  }
  return candles;
}

async function buildAndCacheAllCryptoIndices(interval: string): Promise<void> {
  const existingBuild = indexBuildInFlight.get(interval);
  if (existingBuild) {
    await existingBuild;
    return;
  }

  const job = (async () => {
    const allBasket = [...TOP_NON_STABLE_BASKET, ...OTHERS_PROXY_BASKET];
    const [meta, ...seriesList] = await Promise.all([
      getCryptoMarketMeta(),
      ...allBasket.map((sym) => getCachedBinanceSeries(sym, interval).catch(() => [] as CandleRecord[])),
    ]);

    const seriesMap = new Map<string, Map<number, CandleRecord>>();
    const latestCloseMap = new Map<string, number>();

    allBasket.forEach((sym, idx) => {
      const rows = seriesList[idx] ?? [];
      const m = new Map<number, CandleRecord>();
      for (const c of rows) m.set(c.time, c);
      seriesMap.set(sym, m);
      if (rows.length > 0) {
        latestCloseMap.set(sym, rows[rows.length - 1].close);
      }
    });

    const btcRows = seriesList[0] ?? [];
    if (btcRows.length === 0) {
      throw new Error('Unable to load BTC constituent timeline for market cap indices.');
    }

    // Latest market cap weights for the OTHERS proxy basket to prevent step-jumps on earlier listings
    const othersLatestCaps = new Map<string, number>();
    let fullOthersProxyLatestCap = 0;
    for (const sym of OTHERS_PROXY_BASKET) {
      const cap = (latestCloseMap.get(sym) ?? 0) * (meta.supplies[sym] ?? 0);
      othersLatestCaps.set(sym, cap);
      fullOthersProxyLatestCap += cap;
    }

    // Calibrate OTHERS multiplier at latest bar so TOTAL aligns cleanly with live global crypto market cap
    let topLatestCap = 0;
    for (const sym of TOP_NON_STABLE_BASKET) {
      topLatestCap += (latestCloseMap.get(sym) ?? 0) * (meta.supplies[sym] ?? 0);
    }
    const targetOthersLatestUsd = Math.max(
      fullOthersProxyLatestCap * 1.15,
      meta.totalMarketCapUsd - topLatestCap - meta.allStablesCapUsd
    );
    const othersScale =
      fullOthersProxyLatestCap > 0 ? targetOthersLatestUsd / fullOthersProxyLatestCap : 4.2;

    const totalCandles: CandleRecord[] = [];
    const total1Candles: CandleRecord[] = [];
    const total2Candles: CandleRecord[] = [];
    const total3Candles: CandleRecord[] = [];
    const othersCandles: CandleRecord[] = [];
    const btcdCandles: CandleRecord[] = [];
    const usdtdCandles: CandleRecord[] = [];

    const liveBtcSupply = meta.supplies.BTCUSDT ?? DEFAULT_SUPPLIES.BTCUSDT;
    const round2 = (v: number) => Number(v.toFixed(2));

    for (const btcBar of btcRows) {
      const t = btcBar.time;
      const btcSupply = estimateBtcSupplyAt(t, liveBtcSupply);
      const btcO = btcBar.open * btcSupply;
      const btcH = btcBar.high * btcSupply;
      const btcL = btcBar.low * btcSupply;
      const btcC = btcBar.close * btcSupply;

      const ethBar = seriesMap.get('ETHUSDT')?.get(t);
      const ethSup = meta.supplies.ETHUSDT ?? DEFAULT_SUPPLIES.ETHUSDT;
      const ethO = ethBar ? ethBar.open * ethSup : 0;
      const ethH = ethBar ? ethBar.high * ethSup : 0;
      const ethL = ethBar ? ethBar.low * ethSup : 0;
      const ethC = ethBar ? ethBar.close * ethSup : 0;

      let topRestO = 0;
      let topRestH = 0;
      let topRestL = 0;
      let topRestC = 0;
      for (let i = 2; i < TOP_NON_STABLE_BASKET.length; i++) {
        const sym = TOP_NON_STABLE_BASKET[i];
        const bar = seriesMap.get(sym)?.get(t);
        if (!bar) continue;
        const sup = meta.supplies[sym] ?? 0;
        topRestO += bar.open * sup;
        topRestH += bar.high * sup;
        topRestL += bar.low * sup;
        topRestC += bar.close * sup;
      }

      let rawOthersO = 0;
      let rawOthersH = 0;
      let rawOthersL = 0;
      let rawOthersC = 0;
      let activeOthersWeight = 0;
      for (const sym of OTHERS_PROXY_BASKET) {
        const bar = seriesMap.get(sym)?.get(t);
        if (!bar) continue;
        const sup = meta.supplies[sym] ?? 0;
        rawOthersO += bar.open * sup;
        rawOthersH += bar.high * sup;
        rawOthersL += bar.low * sup;
        rawOthersC += bar.close * sup;
        activeOthersWeight += othersLatestCaps.get(sym) ?? 0;
      }

      const weightAdj =
        activeOthersWeight > 0 && fullOthersProxyLatestCap > 0
          ? Math.min(3.5, fullOthersProxyLatestCap / activeOthersWeight)
          : 1;
      const effScale = othersScale * weightAdj;

      const othO = rawOthersO > 0 ? rawOthersO * effScale : (ethO + topRestO) * 0.55;
      const othH = rawOthersH > 0 ? rawOthersH * effScale : (ethH + topRestH) * 0.55;
      const othL = rawOthersL > 0 ? rawOthersL * effScale : (ethL + topRestL) * 0.55;
      const othC = rawOthersC > 0 ? rawOthersC * effScale : (ethC + topRestC) * 0.55;

      const usdtCap = lookupHistoryCap(meta.usdtDailyHistory, t, meta.usdtCapUsd);
      const stablesCap = Math.max(
        usdtCap * 1.15,
        lookupHistoryCap(meta.stablesDailyHistory, t, meta.allStablesCapUsd)
      );

      // Cap indices in USD Billions
      const t1O = (btcO + ethO + topRestO + othO) / 1e9;
      const t1C = (btcC + ethC + topRestC + othC) / 1e9;
      const t1H = Math.max(t1O, t1C, (btcH + ethH + topRestH + othH) / 1e9);
      const t1L = Math.min(t1O, t1C, (btcL + ethL + topRestL + othL) / 1e9);

      const stB = stablesCap / 1e9;
      const totO = t1O + stB;
      const totC = t1C + stB;
      const totH = Math.max(totO, totC, t1H + stB);
      const totL = Math.min(totO, totC, t1L + stB);

      const t2O = (ethO + topRestO + othO) / 1e9 + stB;
      const t2C = (ethC + topRestC + othC) / 1e9 + stB;
      const t2H = Math.max(t2O, t2C, (ethH + topRestH + othH) / 1e9 + stB);
      const t2L = Math.min(t2O, t2C, (ethL + topRestL + othL) / 1e9 + stB);

      const t3O = (topRestO + othO) / 1e9 + stB;
      const t3C = (topRestC + othC) / 1e9 + stB;
      const t3H = Math.max(t3O, t3C, (topRestH + othH) / 1e9 + stB);
      const t3L = Math.min(t3O, t3C, (topRestL + othL) / 1e9 + stB);

      const oO = othO / 1e9;
      const oC = othC / 1e9;
      const oH = Math.max(oO, oC, othH / 1e9);
      const oL = Math.min(oO, oC, othL / 1e9);

      const vol = Math.round(btcBar.volume);

      totalCandles.push({ time: t, open: round2(totO), high: round2(totH), low: round2(totL), close: round2(totC), volume: vol });
      total1Candles.push({ time: t, open: round2(t1O), high: round2(t1H), low: round2(t1L), close: round2(t1C), volume: vol });
      total2Candles.push({ time: t, open: round2(t2O), high: round2(t2H), low: round2(t2L), close: round2(t2C), volume: vol });
      total3Candles.push({ time: t, open: round2(t3O), high: round2(t3H), low: round2(t3L), close: round2(t3C), volume: vol });
      othersCandles.push({ time: t, open: round2(oO), high: round2(oH), low: round2(oL), close: round2(oC), volume: vol });

      // BTC.D (%)
      const nonBtcMid = ((t2O + t2C) / 2) * 1e9;
      const btcdO = totO > 0 ? (100 * btcO) / (totO * 1e9) : 50;
      const btcdC = totC > 0 ? (100 * btcC) / (totC * 1e9) : 50;
      const btcdHighEst = btcH + nonBtcMid > 0 ? (100 * btcH) / (btcH + nonBtcMid) : btcdO;
      const btcdLowEst = btcL + nonBtcMid > 0 ? (100 * btcL) / (btcL + nonBtcMid) : btcdO;
      const btcdH = Math.min(99.9, Math.max(btcdO, btcdC, btcdHighEst));
      const btcdL = Math.max(1, Math.min(btcdO, btcdC, btcdLowEst));
      btcdCandles.push({
        time: t,
        open: round2(btcdO),
        high: round2(btcdH),
        low: round2(btcdL),
        close: round2(btcdC),
        volume: vol,
      });

      // USDT.D (%) — exact inverse of TOTAL
      const usdtB = usdtCap / 1e9;
      const usdtO = totO > 0 ? (100 * usdtB) / totO : 5;
      const usdtC = totC > 0 ? (100 * usdtB) / totC : 5;
      const usdtH = Math.min(99.9, Math.max(usdtO, usdtC, totL > 0 ? (100 * usdtB) / totL : usdtO));
      const usdtL = Math.max(0.05, Math.min(usdtO, usdtC, totH > 0 ? (100 * usdtB) / totH : usdtO));
      usdtdCandles.push({
        time: t,
        open: round2(usdtO),
        high: round2(usdtH),
        low: round2(usdtL),
        close: round2(usdtC),
        volume: vol,
      });
    }

    const fetchedAt = Date.now();
    const indexMap: Record<string, CandleRecord[]> = {
      TOTAL: totalCandles,
      TOTAL1: total1Candles,
      TOTAL2: total2Candles,
      TOTAL3: total3Candles,
      OTHERS: othersCandles,
      'BTC.D': btcdCandles,
      'USDT.D': usdtdCandles,
    };
    for (const [sym, rows] of Object.entries(indexMap)) {
      if (rows.length > 0) {
        klineCache.set(`${sym}-${interval}`, {
          fetchedAt,
          source: 'cryptocap-index-live',
          candles: rows,
        });
      }
    }
  })();

  indexBuildInFlight.set(interval, job);
  try {
    await job;
  } finally {
    indexBuildInFlight.delete(interval);
  }
}

function dedupeAndSort(candles: CandleRecord[]): CandleRecord[] {
  const map = new Map<number, CandleRecord>();
  for (const c of candles) {
    map.set(c.time, c);
  }
  return [...map.values()].sort((a, b) => a.time - b.time);
}

// ─── Iranian 18K Gold Gram (Rial / IRR) Live OHLCV Engine (TGJU + PAXGUSDT × USDTTMN) ───

const GRAM18_PER_TROY_OZ = 0.75 / 31.1034768;

let tgjuLiveCache: {
  fetchedAt: number;
  price: number;
  high: number;
  low: number;
  dateUtcSec: number;
} | null = null;

function parseIranNumber(raw: unknown): number {
  if (typeof raw === 'number') return Number.isFinite(raw) ? raw : NaN;
  if (typeof raw !== 'string') return NaN;
  const cleaned = raw.replace(/[^\d.-]/g, '');
  const val = Number(cleaned);
  return Number.isFinite(val) ? val : NaN;
}

async function fetchTgjuLiveGeram18(): Promise<{
  price: number;
  high: number;
  low: number;
  dateUtcSec: number;
} | null> {
  if (tgjuLiveCache && Date.now() - tgjuLiveCache.fetchedAt < 60_000) {
    return tgjuLiveCache;
  }
  try {
    const raw = (await fetchJsonWithFallback(['https://call1.tgju.org/ajax.json'], 8000)) as {
      current?: {
        geram18?: { p?: string; h?: string; l?: string; ts?: string };
      };
    };
    const g = raw?.current?.geram18;
    const price = parseIranNumber(g?.p);
    if (!Number.isFinite(price) || price <= 0) return tgjuLiveCache;
    const high = parseIranNumber(g?.h);
    const low = parseIranNumber(g?.l);
    let dateUtcSec = Math.floor(
      Date.UTC(new Date().getUTCFullYear(), new Date().getUTCMonth(), new Date().getUTCDate()) /
        1000
    );
    if (typeof g?.ts === 'string') {
      const m = g.ts.match(/^(\d{4})-(\d{2})-(\d{2})/);
      if (m) {
        dateUtcSec = Math.floor(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])) / 1000);
      }
    }
    tgjuLiveCache = {
      fetchedAt: Date.now(),
      price,
      high: Number.isFinite(high) && high > 0 ? Math.max(high, price) : price,
      low: Number.isFinite(low) && low > 0 ? Math.min(low, price) : price,
      dateUtcSec,
    };
    return tgjuLiveCache;
  } catch {
    return tgjuLiveCache;
  }
}

async function fetchIranUsdtTomanSeries(
  fromSec: number,
  toSec: number,
  resolution: '15' | '60' | '240' | '1D'
): Promise<Array<{ time: number; close: number }>> {
  try {
    const url = `https://api.wallex.ir/v1/udf/history?symbol=USDTTMN&resolution=${resolution}&from=${Math.floor(fromSec)}&to=${Math.floor(toSec)}`;
    const data = (await fetchJsonWithFallback([url], 9000)) as {
      s?: string;
      t?: number[];
      c?: number[];
    };
    if (data?.s === 'ok' && Array.isArray(data.t) && Array.isArray(data.c) && data.t.length > 0) {
      const pts: Array<{ time: number; close: number }> = [];
      for (let i = 0; i < data.t.length; i++) {
        const t = Number(data.t[i]);
        const c = Number(data.c[i]);
        if (Number.isFinite(t) && Number.isFinite(c) && c > 0) {
          pts.push({ time: t, close: c });
        }
      }
      pts.sort((a, b) => a.time - b.time);
      if (pts.length > 0) return pts;
    }
  } catch {
    // Fall through to Nobitex spot fallback
  }

  try {
    const stats = (await fetchJsonWithFallback(
      ['https://apiv2.nobitex.ir/market/stats?srcCurrency=usdt&dstCurrency=rls'],
      7000
    )) as { stats?: { 'usdt-rls'?: { latest?: string } } };
    const rls = parseIranNumber(stats?.stats?.['usdt-rls']?.latest);
    if (Number.isFinite(rls) && rls > 0) {
      return [{ time: Math.floor(toSec), close: rls / 10 }];
    }
  } catch {
    // Ignore
  }
  return [];
}

async function fetchIranGold18Candles(
  interval: string
): Promise<{ candles: CandleRecord[]; source: string }> {
  // 1. Daily (1d): Official TGJU 18K Gold Gram daily OHLC archive + live today candle
  if (interval === '1d') {
    const [histRaw, liveSpot] = await Promise.all([
      fetchJsonWithFallback(
        ['https://api.tgju.org/v1/market/indicator/summary-table-data/geram18?length=1500&start=0'],
        10_000
      ),
      fetchTgjuLiveGeram18(),
    ]);

    const rows = (histRaw as { data?: string[][] } | null)?.data;
    const out: CandleRecord[] = [];
    if (Array.isArray(rows)) {
      for (const row of rows) {
        if (!Array.isArray(row) || row.length < 7) continue;
        // TGJU summary-table columns: [open, low, high, close, diff, pct, YYYY/MM/DD, jalali]
        const o = parseIranNumber(row[0]);
        const l = parseIranNumber(row[1]);
        const h = parseIranNumber(row[2]);
        const c = parseIranNumber(row[3]);
        const dateStr = String(row[6] ?? '');
        const m = dateStr.match(/^(\d{4})\/(\d{2})\/(\d{2})$/);
        if (!m || !Number.isFinite(o) || !Number.isFinite(c) || c <= 0) continue;
        const time = Math.floor(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])) / 1000);
        const normHigh = Math.max(o, Number.isFinite(h) ? h : c, c);
        const normLow = Math.min(o, Number.isFinite(l) ? l : c, c);
        out.push({
          time,
          open: Math.round(o),
          high: Math.round(normHigh),
          low: Math.round(normLow),
          close: Math.round(c),
          volume: 0,
        });
      }
    }

    const sorted = dedupeAndSort(out);
    if (liveSpot && sorted.length > 0) {
      const lastBar = sorted[sorted.length - 1];
      if (liveSpot.dateUtcSec > lastBar.time) {
        const open = lastBar.close;
        sorted.push({
          time: liveSpot.dateUtcSec,
          open,
          high: Math.round(Math.max(open, liveSpot.high, liveSpot.price)),
          low: Math.round(Math.min(open, liveSpot.low, liveSpot.price)),
          close: Math.round(liveSpot.price),
          volume: 0,
        });
      } else if (liveSpot.dateUtcSec === lastBar.time) {
        lastBar.high = Math.round(Math.max(lastBar.high, liveSpot.high, liveSpot.price));
        lastBar.low = Math.round(Math.min(lastBar.low, liveSpot.low, liveSpot.price));
        lastBar.close = Math.round(liveSpot.price);
      }
    }

    if (sorted.length >= 20) {
      return { candles: sorted, source: 'tgju-geram18-live' };
    }
  }

  // 2. Intraday (4h, 30m, 15m, 5m): Liquid Binance PAXGUSDT × real Iranian USDTTMN (Wallex)
  //    calibrated to live Tehran TGJU 18K Gold Gram spot in Rials.
  const nowMs = Date.now();
  const stepMs = INTERVAL_MS[interval] || 1_800_000;
  const lookbackBars = interval === '4h' ? 1400 : interval === '30m' ? 1200 : 1000;
  const startMs = nowMs - lookbackBars * stepMs;

  const fxRes: '15' | '60' | '240' | '1D' =
    interval === '4h' ? '240' : interval === '30m' ? '60' : '15';

  const [paxgBars, fxSeries, liveSpot] = await Promise.all([
    fetchBinanceRange('PAXGUSDT', interval, startMs, nowMs).then(dedupeAndSort),
    fetchIranUsdtTomanSeries(Math.floor(startMs / 1000) - 86400, Math.floor(nowMs / 1000), fxRes),
    fetchTgjuLiveGeram18(),
  ]);

  if (paxgBars.length === 0) {
    throw new Error('Unable to load gold reference candles for GOLD18/IRR.');
  }

  // Match each gold candle timestamp to the latest known Iranian USDT/Toman rate (two-pointer scan)
  const fallbackToman = fxSeries.length > 0 ? fxSeries[fxSeries.length - 1].close : 296_000;
  const latestPaxg = paxgBars[paxgBars.length - 1].close;
  const rawLatestIrr = latestPaxg * (fallbackToman * 10) * GRAM18_PER_TROY_OZ;
  const parityMult =
    liveSpot && rawLatestIrr > 0
      ? Math.max(0.78, Math.min(1.22, liveSpot.price / rawLatestIrr))
      : 1.0;

  let fxIdx = 0;
  const roundIrr = (v: number): number => Math.round(v / 1000) * 1000;
  const candles: CandleRecord[] = [];

  for (const bar of paxgBars) {
    while (fxIdx + 1 < fxSeries.length && fxSeries[fxIdx + 1].time <= bar.time) {
      fxIdx++;
    }
    const toman = fxSeries.length > 0 ? fxSeries[fxIdx].close : fallbackToman;
    const scale = toman * 10 * GRAM18_PER_TROY_OZ * parityMult;
    const o = roundIrr(bar.open * scale);
    const h = roundIrr(bar.high * scale);
    const l = roundIrr(bar.low * scale);
    const c = roundIrr(bar.close * scale);
    candles.push({
      time: bar.time,
      open: o,
      high: Math.max(o, h, c),
      low: Math.min(o, l, c),
      close: c,
      volume: bar.volume,
    });
  }

  return { candles, source: 'tgju-paxg-usdtirr-live' };
}

// Proxy real historical + live OHLCV candles for all 74 allowlisted symbols across all timeframes
app.get('/api/klines', async (req, res) => {
  const rawSymbol = String(req.query.symbol ?? 'BTCUSDT').trim().toUpperCase();
  const rawInterval = String(req.query.interval ?? '1d').trim().toLowerCase();

  const symDef: SymbolDefinition | undefined = SYMBOL_MAP[rawSymbol];
  if (!symDef) {
    res.status(400).json({
      error: `Unsupported symbol: ${rawSymbol}.`,
    });
    return;
  }

  if (!VALID_INTERVALS.has(rawInterval)) {
    res.status(400).json({
      error: `Unsupported timeframe interval: ${rawInterval}.`,
    });
    return;
  }

  const forceRefresh = req.query.refresh === '1';
  const cacheKey = `${rawSymbol}-${rawInterval}`;
  const ttl = symDef.provider === 'index' ? INDEX_CACHE_TTL_MS : CACHE_TTL_MS;
  const cached = klineCache.get(cacheKey);
  if (!forceRefresh && cached && Date.now() - cached.fetchedAt < ttl) {
    res.json({
      symbol: rawSymbol,
      interval: rawInterval,
      source: cached.source,
      candles: cached.candles,
    });
    return;
  }

  try {
    let candles: CandleRecord[] = [];
    let source = 'live';

    if (symDef.provider === 'yahoo') {
      if (!symDef.upstreamSymbol) {
        throw new Error(`Missing upstream mapping for ${rawSymbol}`);
      }
      candles = await fetchYahooSymbolCandles(symDef.upstreamSymbol, rawInterval, symDef.precision);
      source = 'yahoo-live';
    } else if (symDef.provider === 'binance') {
      const binRes = await fetchBinanceSymbolCandles(rawSymbol, rawInterval);
      candles = binRes.candles;
      source = binRes.source;
    } else if (symDef.provider === 'btc_cross' && symDef.upstreamSymbol) {
      const crossRes = await fetchBtcCrossCandles(symDef.upstreamSymbol, rawInterval, 'full');
      candles = crossRes.candles;
      source = crossRes.source;
    } else if (symDef.provider === 'index') {
      await buildAndCacheAllCryptoIndices(rawInterval);
      const built = klineCache.get(cacheKey);
      if (!built || built.candles.length === 0) {
        throw new Error(`Unable to compute ${rawSymbol} index series.`);
      }
      candles = built.candles;
      source = built.source;
    } else if (symDef.provider === 'iran_gold') {
      const goldRes = await fetchIranGold18Candles(rawInterval);
      candles = goldRes.candles;
      source = goldRes.source;
    }

    if (candles.length === 0) {
      throw new Error('Exchange returned empty candle series.');
    }

    klineCache.set(cacheKey, { fetchedAt: Date.now(), source, candles });

    res.json({
      symbol: rawSymbol,
      interval: rawInterval,
      source,
      candles,
    });
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'Network error fetching market klines';
    res.status(502).json({
      error: `Live market data unavailable for ${symDef.ticker} (${msg}).`,
    });
  }
});

const STRUCTURE_ANALYSIS_SCHEMA = {
  type: Type.OBJECT,
  properties: {
    headline: {
      type: Type.STRING,
      description: 'Single sharp institutional summary sentence describing the current structural state.',
    },
    marketBias: {
      type: Type.STRING,
      description: 'One of: Bullish, Bearish, or Transition.',
    },
    wavePhase: {
      type: Type.STRING,
      description: 'Current wave cycle phase, e.g., Bearish Impulse, Bullish Retracement, Distribution Shift.',
    },
    swingEvaluation: {
      type: Type.OBJECT,
      properties: {
        summary: {
          type: Type.STRING,
          description: 'Evaluation of major swing highs and lows with minor internal noise filtered out.',
        },
        majorHighs: {
          type: Type.ARRAY,
          items: { type: Type.STRING },
          description: 'Top 2-4 structural swing highs with approximate price and role (e.g. Strong High, LH).',
        },
        majorLows: {
          type: Type.ARRAY,
          items: { type: Type.STRING },
          description: 'Top 2-4 structural swing lows with approximate price and role (e.g. Protected Low, LL).',
        },
        noiseFiltered: {
          type: Type.STRING,
          description: 'What minor internal consolidation or sub-wave pullbacks were intentionally ignored.',
        },
      },
      required: ['summary', 'majorHighs', 'majorLows', 'noiseFiltered'],
    },
    breakValidation: {
      type: Type.OBJECT,
      properties: {
        summary: {
          type: Type.STRING,
          description: 'Assessment of candle body-close breaks (BOS / CHoCH / CHoCH M) versus wick sweeps.',
        },
        confirmedBreaks: {
          type: Type.ARRAY,
          items: {
            type: Type.OBJECT,
            properties: {
              type: { type: Type.STRING, description: 'BOS, CHoCH, CHoCH M, or CHoCH / Liq' },
              level: { type: Type.STRING, description: 'Exact or approximate structural price level.' },
              validation: { type: Type.STRING, description: 'Body-close confirmation or wick sweep explanation.' },
            },
            required: ['type', 'level', 'validation'],
          },
        },
        liquidityTraps: {
          type: Type.STRING,
          description: 'Specific wick-only sweeps or failed breaks where the candle body closed back inside range.',
        },
      },
      required: ['summary', 'confirmedBreaks', 'liquidityTraps'],
    },
    mtfAlignment: {
      type: Type.OBJECT,
      properties: {
        summary: {
          type: Type.STRING,
          description: 'How the active timeframe pivots align with higher-timeframe trend and broader wave cycles.',
        },
        htfBias: { type: Type.STRING, description: 'Higher timeframe directional bias (e.g. Weekly & Daily Bearish).' },
        ltfExecutionContext: { type: Type.STRING, description: 'How lower timeframes relate to the active leg.' },
        cyclePosition: { type: Type.STRING, description: 'Position within the broader expansion/distribution wave cycle.' },
      },
      required: ['summary', 'htfBias', 'ltfExecutionContext', 'cyclePosition'],
    },
    keyLevels: {
      type: Type.ARRAY,
      items: {
        type: Type.OBJECT,
        properties: {
          label: { type: Type.STRING },
          price: { type: Type.STRING },
          role: { type: Type.STRING },
        },
        required: ['label', 'price', 'role'],
      },
    },
    invalidation: {
      type: Type.STRING,
      description: 'Exact candle-body close level that would trigger a Change of Character and invalidate the current bias.',
    },
  },
  required: [
    'headline',
    'marketBias',
    'wavePhase',
    'swingEvaluation',
    'breakValidation',
    'mtfAlignment',
    'keyLevels',
    'invalidation',
  ],
};

const SYSTEM_INSTRUCTION = `You are a senior institutional market structure analyst specializing in Smart Money Concepts, pure price action, and multi-timeframe wave cycles.

You MUST strictly follow these three analytical pillars:
1. Major Swing Highs & Lows (Noise Filtering): Identify only true structural swing highs and swing lows that define external range legs. Explicitly filter out minor inside bars, shallow pullbacks, and internal noise.
2. Strict Break Validation (Candle Body Close vs. Liquidity Sweeps):
   - A valid Break of Structure (BOS) or Change of Character (CHoCH / CHoCH M) MUST be confirmed by a decisive candle BODY CLOSE beyond the prior structural swing level.
   - A wick piercing a level followed by a body close back inside the range is a Liquidity Sweep (CHoCH / Liq), NOT a confirmed structural break.
   - Distinguish clearly between trend continuation (BOS) and trend-defining reversal (CHoCH / CHoCH M).
3. Multi-Timeframe Awareness & Wave Cycles: Ensure every pivot and break is interpreted within the broader higher-timeframe trend and macro wave cycle (expansion, distribution, retracement, accumulation).

Write concisely, objectively, and with institutional precision. Cite concrete price levels. Never invent fictional data not present in the chart or payload.`;

app.post('/api/analyze-structure', async (req, res) => {
  try {
    const ai = getGeminiClient();
    const body = req.body ?? {};
    const mode = body.mode;

    if (mode === 'data') {
      const {
        symbol,
        timeframe,
        sensitivity,
        summary,
        pivots,
        breaks,
        mtfMatrix,
        recentCandles,
      } = body;

      if (!symbol || !timeframe) {
        res.status(400).json({ error: 'Missing required symbol or timeframe for data analysis.' });
        return;
      }

      const prompt = `Analyze the following multi-timeframe market structure dataset for ${symbol} on the ${timeframe} timeframe (swing filter: ${sensitivity ?? 'balanced'}).

STRUCTURAL SUMMARY:
${JSON.stringify(summary ?? {}, null, 2)}

MAJOR SWING PIVOTS (noise-filtered):
${JSON.stringify((pivots ?? []).slice(-16), null, 2)}

STRUCTURAL BREAKS & LIQUIDITY SWEEPS:
${JSON.stringify((breaks ?? []).slice(-14), null, 2)}

MULTI-TIMEFRAME ALIGNMENT MATRIX:
${JSON.stringify(mtfMatrix ?? [], null, 2)}

MOST RECENT 20 OHLC CANDLES (${timeframe}):
${JSON.stringify((recentCandles ?? []).slice(-20), null, 2)}

Deliver a complete institutional market structure evaluation following all three pillars (major swings & noise filtering, body-close BOS/CHoCH vs wick sweeps, and multi-timeframe wave cycle alignment).`;

      const response = await ai.models.generateContent({
        model: 'gemini-4-hydrogen',
        contents: prompt,
        config: {
          systemInstruction: SYSTEM_INSTRUCTION,
          responseMimeType: 'application/json',
          responseSchema: STRUCTURE_ANALYSIS_SCHEMA,
        },
      });

      const rawText = (response.text ?? '').trim();
      const parsed = JSON.parse(rawText);
      res.json({ analysis: parsed, model: 'gemini-4-hydrogen' });
      return;
    }

    if (mode === 'image') {
      let base64Data = '';
      let mimeType = 'image/png';
      let labelSymbol = String(body.symbolLabel ?? 'Chart');
      let labelTf = String(body.timeframeLabel ?? '1D');

      if (body.referenceId && typeof body.referenceId === 'string') {
        const ref = REFERENCE_CHARTS[body.referenceId.toLowerCase()];
        if (!ref) {
          res.status(400).json({ error: 'Unknown reference chart identifier.' });
          return;
        }
        const imgPath = path.join(__dirname, 'public', 'assets', 'aistudio', ref.file);
        if (!fs.existsSync(imgPath)) {
          res.status(404).json({ error: 'Reference chart image file not found on disk.' });
          return;
        }
        base64Data = fs.readFileSync(imgPath).toString('base64');
        mimeType = 'image/png';
        labelSymbol = ref.symbol;
        labelTf = ref.timeframe;
      } else if (body.imageBase64 && typeof body.imageBase64 === 'string') {
        base64Data = body.imageBase64.replace(/^data:image\/\w+;base64,/, '');
        mimeType =
          typeof body.mimeType === 'string' && body.mimeType.startsWith('image/')
            ? body.mimeType
            : 'image/png';
      } else {
        res.status(400).json({ error: 'Provide either referenceId or imageBase64 for vision analysis.' });
        return;
      }

      const notes = typeof body.notes === 'string' && body.notes.trim() ? `\nAdditional trader notes: ${body.notes.trim()}` : '';

      const response = await ai.models.generateContent({
        model: 'gemini-4-hydrogen',
        contents: {
          parts: [
            {
              inlineData: {
                mimeType,
                data: base64Data,
              },
            },
            {
              text: `Analyze this ${labelSymbol} (${labelTf}) candlestick chart image in detail.
Read the visible price axis, swing high/low markers, annotated or unannotated BOS, CHoCH, CHoCH M, and CHoCH /liq liquidity levels, and macro wave cycles directly from the chart.${notes}
Apply the three structural pillars rigorously: major swings vs minor noise, strict candle body-close validation vs wick liquidity grabs, and multi-timeframe wave cycle alignment.`,
            },
          ],
        },
        config: {
          systemInstruction: SYSTEM_INSTRUCTION,
          responseMimeType: 'application/json',
          responseSchema: STRUCTURE_ANALYSIS_SCHEMA,
        },
      });

      const rawText = (response.text ?? '').trim();
      const parsed = JSON.parse(rawText);
      res.json({ analysis: parsed, model: 'gemini-4-hydrogen' });
      return;
    }

    res.status(400).json({ error: 'Invalid mode. Expected "data" or "image".' });
  } catch (err) {
    const message = err instanceof Error ? err.message : 'Unexpected server error analyzing market structure.';
    const status =
      message.includes('API_KEY_INVALID') || message.includes('PERMISSION_DENIED')
        ? 403
        : message.includes('RESOURCE_EXHAUSTED')
          ? 429
          : 500;
    res.status(status).json({ error: message });
  }
});

// ============================================================================
// Market-Wide OTE Scanner & Telegram Bot Notification Service (v27)
// ============================================================================

const ALL_SCAN_TIMEFRAMES: TimeframeId[] = ['1d', '4h', '30m', '15m', '5m'];
const TF_PRIORITY: Record<TimeframeId, number> = {
  '1d': 5,
  '4h': 4,
  '30m': 3,
  '15m': 2,
  '5m': 1,
};
const VALID_SENSITIVITIES = new Set<SensitivityMode>(['strict', 'balanced', 'internal']);
const TELEGRAM_TOKEN_RE = /^\d{5,15}:[A-Za-z0-9_-]{25,64}$/;
const TELEGRAM_CHAT_ID_RE = /^(-?\d{5,20}|@[A-Za-z0-9_]{5,32})$/;
const SCANNER_CACHE_TTL_MS = 45_000;
const SCAN_CONCURRENCY = 10;

const scannerCandleCache = new Map<string, { fetchedAt: number; candles: CandleRecord[] }>();
const scannerCandleInFlight = new Map<string, Promise<CandleRecord[]>>();

const signalAnalysisCache = new SignalAnalysisCacheManager({
  maxFreshAgeMs: 120_000,
  softRefreshAgeMs: 60_000,
  maxStaleFallbackAgeMs: 10 * 60_000,
  maxForegroundConcurrency: 3,
  maxPrewarmConcurrency: 2,
  maxEntries: 180,
});

class AnalysisUpstreamError extends Error {
  readonly reason: string;
  constructor(reason: string, message?: string) {
    super(message ?? 'Upstream market data temporarily unavailable');
    this.name = 'AnalysisUpstreamError';
    this.reason = reason;
  }
}

interface TelegramRuntimeState {
  botToken: string;
  chatId: string;
  autoScanEnabled: boolean;
  intervalSec: number;
  timeframes: TimeframeId[];
  marketScope: OteMarketScope;
  includeBos: boolean;
  includeChoch: boolean;
  sensitivity: SensitivityMode;
  isScanning: boolean;
  lastScanAt: number | null;
  lastScanDurationMs: number | null;
  scannedPairs: number;
  sentCount: number;
  lastTelegramError: string | null;
  lastHits: OteScanHit[];
}

function readValidEnvToken(): string {
  const raw = String(process.env.TELEGRAM_BOT_TOKEN ?? '').trim();
  return TELEGRAM_TOKEN_RE.test(raw) ? raw : '';
}

function readValidEnvChatId(): string {
  const raw = String(process.env.TELEGRAM_CHAT_ID ?? '').trim();
  return TELEGRAM_CHAT_ID_RE.test(raw) ? raw : '';
}

const initialEnvToken = readValidEnvToken();
const initialEnvChatId = readValidEnvChatId();

const telegramState: TelegramRuntimeState = {
  botToken: initialEnvToken,
  chatId: initialEnvChatId,
  autoScanEnabled: Boolean(initialEnvToken && initialEnvChatId),
  intervalSec: 60,
  timeframes: ['1d', '4h', '30m', '15m', '5m'],
  marketScope: 'all',
  includeBos: true,
  includeChoch: true,
  sensitivity: 'balanced',
  isScanning: false,
  lastScanAt: null,
  lastScanDurationMs: null,
  scannedPairs: 0,
  sentCount: 0,
  lastTelegramError: null,
  lastHits: [],
};

// Track highest notified OTE touch level per zone (1 = 0.618, 2 = 0.705, 3 = 0.786)
// so each symbol alerts strictly ONCE on first touch of each level — never repeated spam!
const NOTIFIED_CACHE_PATH = path.join(__dirname, '.ote_notified_cache.json');
const notifiedOteLevelMap = new Map<string, number>();

function loadNotifiedOteCache(): void {
  try {
    if (!fs.existsSync(NOTIFIED_CACHE_PATH)) return;
    const raw = JSON.parse(fs.readFileSync(NOTIFIED_CACHE_PATH, 'utf8')) as Record<string, unknown>;
    for (const [k, v] of Object.entries(raw)) {
      if (typeof v === 'number' && Number.isFinite(v) && v >= 1 && v <= 3) {
        notifiedOteLevelMap.set(k, v);
      }
    }
  } catch {
    // Ignore malformed or missing cache file
  }
}

function saveNotifiedOteCache(): void {
  try {
    const obj: Record<string, number> = {};
    for (const [k, v] of notifiedOteLevelMap.entries()) {
      obj[k] = v;
    }
    fs.writeFileSync(NOTIFIED_CACHE_PATH, JSON.stringify(obj), 'utf8');
  } catch {
    // Ignore transient disk write errors
  }
}

const SIGNALS_HISTORY_PATH = path.join(__dirname, '.ote_signals_history.json');
const MAX_SIGNAL_HISTORY = 150;
let recentSignals: TelegramSignalLog[] = [];

function loadSignalsHistory(): void {
  try {
    if (!fs.existsSync(SIGNALS_HISTORY_PATH)) return;
    const raw = JSON.parse(fs.readFileSync(SIGNALS_HISTORY_PATH, 'utf8'));
    if (Array.isArray(raw)) {
      recentSignals = (raw as TelegramSignalLog[])
        .filter(
          (s) =>
            s &&
            typeof s.dedupeKey === 'string' &&
            s.dedupeKey.length > 0 &&
            typeof s.symbol === 'string' &&
            typeof s.timeframe === 'string' &&
            typeof s.sentAt === 'number' &&
            typeof s.impulsePower === 'number' &&
            typeof s.pullbackPower === 'number' &&
            s.impulsePower > s.pullbackPower
        )
        .sort((a, b) => {
          if (b.sentAt !== a.sentAt) return b.sentAt - a.sentAt;
          const confA = a.confluence?.status === 'strong_ote' ? 1 : 0;
          const confB = b.confluence?.status === 'strong_ote' ? 1 : 0;
          if (confB !== confA) return confB - confA;
          if ((b.powerRatio ?? 0) !== (a.powerRatio ?? 0)) {
            return (b.powerRatio ?? 0) - (a.powerRatio ?? 0);
          }
          return a.dedupeKey.localeCompare(b.dedupeKey);
        })
        .slice(0, MAX_SIGNAL_HISTORY);
    }
  } catch {
    // Ignore malformed or missing history file
  }
}

function saveSignalsHistory(): void {
  try {
    fs.writeFileSync(SIGNALS_HISTORY_PATH, JSON.stringify(recentSignals), 'utf8');
  } catch {
    // Ignore transient disk write errors
  }
}

function recordTelegramSignal(hit: OteScanHit, touchLevel: 1 | 2 | 3): void {
  const entry: TelegramSignalLog = {
    id: `${hit.dedupeKey}:L${touchLevel}:${Date.now()}`,
    dedupeKey: hit.dedupeKey,
    symbol: hit.symbol,
    ticker: hit.ticker,
    faName: hit.faName,
    timeframe: hit.timeframe,
    tfLabel: hit.tfLabel,
    kind: hit.kind,
    label: hit.label,
    direction: hit.direction,
    touchLevel,
    retracementPct: Number(hit.retracementPct.toFixed(1)),
    price: hit.price,
    sentAt: hit.detectedAt,
    impulsePower: hit.comparison?.impulsePower,
    pullbackPower: hit.comparison?.pullbackPower,
    powerRatio: hit.comparison?.powerRatio,
    grade: hit.comparison?.grade,
    confluence: hit.confluence,
  };
  const updated = [entry, ...recentSignals.filter((s) => s.dedupeKey !== hit.dedupeKey)];
  updated.sort((a, b) => {
    if (b.sentAt !== a.sentAt) return b.sentAt - a.sentAt;
    const confA = a.confluence?.status === 'strong_ote' ? 1 : 0;
    const confB = b.confluence?.status === 'strong_ote' ? 1 : 0;
    if (confB !== confA) return confB - confA;
    if ((b.powerRatio ?? 0) !== (a.powerRatio ?? 0)) {
      return (b.powerRatio ?? 0) - (a.powerRatio ?? 0);
    }
    return a.dedupeKey.localeCompare(b.dedupeKey);
  });
  recentSignals = updated.slice(0, MAX_SIGNAL_HISTORY);
  saveSignalsHistory();
}

loadNotifiedOteCache();
loadSignalsHistory();

// Immutable confirmation snapshots: once a signal is confirmed, its exact primary + witness
// chart analysis is frozen and persisted so later price movements NEVER overwrite or mutate it.
const CONFIRMED_SNAPSHOTS_PATH = path.join(__dirname, '.ote_confirmed_snapshots.json');
const MAX_CONFIRMED_SNAPSHOTS = 500;
const confirmedAnalysisSnapshots = new Map<string, SignalAnalysisResponse>();
const confirmedSnapshotIdByZone = new Map<string, string>();

function loadConfirmedSnapshots(): void {
  try {
    if (!fs.existsSync(CONFIRMED_SNAPSHOTS_PATH)) return;
    const raw = JSON.parse(fs.readFileSync(CONFIRMED_SNAPSHOTS_PATH, 'utf8'));
    if (!Array.isArray(raw)) return;
    for (const item of raw) {
      if (
        item &&
        typeof item === 'object' &&
        item.ok === true &&
        typeof item.schemaVersion === 'string' &&
        item.signal &&
        typeof item.signal.signalId === 'string' &&
        typeof item.signal.stableZoneId === 'string'
      ) {
        const snap = item as SignalAnalysisResponse;
        confirmedAnalysisSnapshots.set(snap.signal.signalId, snap);
        confirmedSnapshotIdByZone.set(snap.signal.stableZoneId, snap.signal.signalId);
      }
    }
  } catch {
    // Ignore malformed or missing snapshot file
  }
}

function saveConfirmedSnapshots(): void {
  try {
    const list = Array.from(confirmedAnalysisSnapshots.values());
    fs.writeFileSync(CONFIRMED_SNAPSHOTS_PATH, JSON.stringify(list), 'utf8');
  } catch {
    // Ignore transient disk write errors
  }
}

function findConfirmedSnapshot(
  idOrZoneId: string,
  stableZoneId?: string | null
): SignalAnalysisResponse | null {
  const direct = confirmedAnalysisSnapshots.get(idOrZoneId);
  if (direct) return direct;
  const byZoneKey = confirmedSnapshotIdByZone.get(idOrZoneId);
  if (byZoneKey) {
    const snap = confirmedAnalysisSnapshots.get(byZoneKey);
    if (snap) return snap;
  }
  if (stableZoneId) {
    const mappedId = confirmedSnapshotIdByZone.get(stableZoneId);
    if (mappedId) {
      const snap = confirmedAnalysisSnapshots.get(mappedId);
      if (snap) return snap;
    }
  }
  return null;
}

function saveImmutableConfirmedSnapshot(snapshot: SignalAnalysisResponse): SignalAnalysisResponse {
  // Immutability guarantee: never overwrite an already-frozen snapshot for the same signal/zone.
  const existing = findConfirmedSnapshot(snapshot.signal.signalId, snapshot.signal.stableZoneId);
  if (existing) return existing;

  const frozenCopy = JSON.parse(JSON.stringify(snapshot)) as SignalAnalysisResponse;
  frozenCopy.source = 'confirmed_snapshot';
  frozenCopy.isFrozenSnapshot = true;

  confirmedAnalysisSnapshots.set(frozenCopy.signal.signalId, frozenCopy);
  confirmedSnapshotIdByZone.set(frozenCopy.signal.stableZoneId, frozenCopy.signal.signalId);

  while (confirmedAnalysisSnapshots.size > MAX_CONFIRMED_SNAPSHOTS) {
    const oldestKey = confirmedAnalysisSnapshots.keys().next().value;
    if (!oldestKey) break;
    const oldest = confirmedAnalysisSnapshots.get(oldestKey);
    confirmedAnalysisSnapshots.delete(oldestKey);
    if (oldest) {
      confirmedSnapshotIdByZone.delete(oldest.signal.stableZoneId);
    }
  }

  saveConfirmedSnapshots();
  return frozenCopy;
}

loadConfirmedSnapshots();

// Persistent decision + journal + telegram delivery state shared across devices & server reloads
const SIGNAL_DECISIONS_PATH = path.join(__dirname, '.ote_signal_decisions.json');
let scanSequenceCounter = 0;

function getCurrentScannerFilters(): FeedScannerFilters {
  return {
    marketScope: telegramState.marketScope,
    timeframes: [...telegramState.timeframes],
    includeBos: telegramState.includeBos,
    includeChoch: telegramState.includeChoch,
    sensitivity: telegramState.sensitivity,
    impulseGreaterThanPullback: true,
  };
}

function saveSignalDecisionsToDisk(states: PersistedSignalState[]): void {
  try {
    fs.writeFileSync(SIGNAL_DECISIONS_PATH, JSON.stringify(states), 'utf8');
  } catch {
    // Ignore transient disk write errors
  }
}

const signalFeedStore = new SignalFeedStore({
  initialScannerFilters: getCurrentScannerFilters(),
  hasConfirmedSnapshotFn: (signalId, stableZoneId) =>
    Boolean(findConfirmedSnapshot(signalId, stableZoneId)),
  notifiedLevelFn: (stableZoneId) => notifiedOteLevelMap.get(stableZoneId) ?? 0,
  onPersistState: saveSignalDecisionsToDisk,
});

function loadSignalDecisionsFromDisk(): void {
  try {
    if (!fs.existsSync(SIGNAL_DECISIONS_PATH)) return;
    const raw = JSON.parse(fs.readFileSync(SIGNAL_DECISIONS_PATH, 'utf8'));
    signalFeedStore.loadPersistedStates(raw);
  } catch {
    // Ignore malformed or missing decisions file
  }
}

loadSignalDecisionsFromDisk();

const TOUCH_LEVEL_FA: Record<1 | 2 | 3, string> = {
  1: 'سطح ۱ · 0.618 (ورود OTE)',
  2: 'سطح ۲ · 0.705 (وسط OTE)',
  3: 'سطح ۳ · 0.786 (انتهای OTE)',
};

// 0.705 middle-OTE alert is strictly enabled ONLY for higher timeframes (4H & 1D).
// Lower timeframes (5m, 15m, 30m) alert strictly on Level 1 (0.618) and Level 3 (0.786).
function isMidOteTimeframe(tf: TimeframeId): boolean {
  return tf === '4h' || tf === '1d';
}

function getBarRetracePct(bar: CandleRecord, zone: OteZone, span: number): number {
  if (span <= 0) return 0;
  return zone.direction === 'bullish'
    ? ((zone.endPrice - bar.low) / span) * 100
    : ((bar.high - zone.endPrice) / span) * 100;
}

function pctToTouchLevel(pct: number, tf: TimeframeId): 0 | 1 | 2 | 3 {
  if (pct >= 77.5) return 3;
  if (isMidOteTimeframe(tf) && pct >= 69.5) return 2;
  if (pct >= 61.5) return 1;
  return 0;
}

function computeRelativeWaveStrength(
  candles: CandleRecord[],
  i0: number,
  i1: number,
  p0: number,
  p1: number
): number {
  const bars = Math.max(1, i1 - i0);
  const safe0 = Math.max(Math.abs(p0), 1e-12);
  const safe1 = Math.max(Math.abs(p1), 1e-12);
  const logDist = Math.abs(Math.log(safe1 / safe0));
  if (logDist <= 1e-12) return 0;
  const netMove = Math.abs(p1 - p0);
  let totalPath = 0;
  const lo = Math.max(0, Math.min(i0, i1));
  const hi = Math.min(candles.length - 1, Math.max(i0, i1));
  for (let k = lo + 1; k <= hi; k++) {
    totalPath += Math.abs(candles[k].close - candles[k - 1].close);
  }
  const eff = totalPath <= 1e-12 ? 1 : Math.max(0.08, Math.min(1, netMove / totalPath));
  return (logDist / Math.pow(bars, 0.85)) * Math.pow(eff, 0.75);
}

function isImpulseFasterAtBar(
  candles: CandleRecord[],
  zone: OteZone,
  barIdx: number,
  zoneLow: number,
  zoneHigh: number
): boolean {
  if (barIdx <= zone.endIndex) return false;
  const bar = candles[barIdx];
  const isInside = bar.close >= zoneLow && bar.close <= zoneHigh;
  const targetPrice = isInside
    ? bar.close
    : zone.direction === 'bullish'
      ? Math.min(zoneHigh, Math.max(zoneLow, bar.low))
      : Math.max(zoneLow, Math.min(zoneHigh, bar.high));
  const imp = computeRelativeWaveStrength(
    candles,
    zone.startIndex,
    zone.endIndex,
    zone.startPrice,
    zone.endPrice
  );
  const pb = computeRelativeWaveStrength(
    candles,
    zone.endIndex,
    barIdx,
    zone.endPrice,
    targetPrice
  );
  return imp > pb;
}

// Automatic signal notifications use their own durable at-most-once ledger.
let signalAlertTracker: ReturnType<typeof createSignalAlertTracker> | null = null;
if (process.env.SIGNAL_ALERT_DB_PATH) {
  try {
    signalAlertTracker = createSignalAlertTracker(process.env.SIGNAL_ALERT_DB_PATH);
  } catch (error) {
    console.error('Automatic signal alerts disabled: durable ledger unavailable', error);
  }
}
let autoScanTimer: ReturnType<typeof setInterval> | null = null;
let lastScanCoverage: { scanAtMs: number; successfulPairs: string[] } | null = null;
let activeScanPromise: Promise<{
  hits: OteScanHit[];
  scannedPairs: number;
  durationMs: number;
  notifiedNow: number;
}> | null = null;

function maskBotToken(token: string): string {
  if (!token) return '';
  const colonIdx = token.indexOf(':');
  if (colonIdx <= 0) return '••••••••';
  const botId = token.slice(0, colonIdx);
  const secret = token.slice(colonIdx + 1);
  const tail = secret.length >= 4 ? secret.slice(-4) : '';
  return `${botId}:••••••••${tail}`;
}

function isTelegramConfigured(): boolean {
  return TELEGRAM_TOKEN_RE.test(telegramState.botToken) && TELEGRAM_CHAT_ID_RE.test(telegramState.chatId);
}

function getPublicTelegramConfig(): TelegramScannerConfig {
  return {
    configured: isTelegramConfigured(),
    maskedToken: maskBotToken(telegramState.botToken),
    chatId: telegramState.chatId,
    autoScanEnabled: telegramState.autoScanEnabled,
    intervalSec: telegramState.intervalSec,
    timeframes: [...telegramState.timeframes],
    marketScope: telegramState.marketScope,
    includeBos: telegramState.includeBos,
    includeChoch: telegramState.includeChoch,
    sensitivity: telegramState.sensitivity,
    isScanning: telegramState.isScanning,
    lastScanAt: telegramState.lastScanAt,
    lastScanDurationMs: telegramState.lastScanDurationMs,
    scannedPairs: telegramState.scannedPairs,
    sentCount: telegramState.sentCount,
    lastTelegramError: telegramState.lastTelegramError,
  };
}

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

interface TelegramInlineKeyboardMarkup {
  inline_keyboard: Array<Array<{ text: string; callback_data: string }>>;
}

function buildConfirmRejectKeyboard(actionKey = 'signal'): TelegramInlineKeyboardMarkup {
  const safeKey = actionKey.replace(/[^A-Za-z0-9:_-]/g, '').slice(0, 52) || 'signal';
  return {
    inline_keyboard: [
      [
        { text: '✅ Confirm', callback_data: `confirm:${safeKey}` },
        { text: '❌ Reject', callback_data: `reject:${safeKey}` },
      ],
    ],
  };
}

function buildHitActionKey(hit: OteScanHit, level: 1 | 2 | 3): string {
  const sym = hit.symbol.replace(/[^A-Za-z0-9_-]/g, '').slice(0, 20);
  const dir = hit.direction === 'bullish' ? 'B' : 'S';
  const kind = hit.kind === 'BOS' ? 'BOS' : 'CH';
  return `${sym}:${hit.timeframe}:${kind}:${dir}:L${level}`;
}

async function sendTelegramMessage(
  botToken: string,
  chatId: string,
  htmlText: string,
  replyMarkup: TelegramInlineKeyboardMarkup = buildConfirmRejectKeyboard('msg'),
  attempt = 0
): Promise<{ ok: true } | { ok: false; error: string; fatal?: boolean }> {
  if (!TELEGRAM_TOKEN_RE.test(botToken)) {
    return { ok: false, error: 'فرمت توکن ربات تلگرام معتبر نیست.', fatal: true };
  }
  if (!TELEGRAM_CHAT_ID_RE.test(chatId)) {
    return { ok: false, error: 'فرمت Chat ID تلگرام معتبر نیست (عدد یا @کانال).', fatal: true };
  }

  // Strictly hardcoded official Telegram Bot API host (prevents SSRF)
  const endpoint = `https://api.telegram.org/bot${encodeURIComponent(botToken)}/sendMessage`;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 10_000);
  try {
    const response = await fetch(endpoint, {
      method: 'POST',
      signal: controller.signal,
      headers: {
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        chat_id: chatId,
        text: htmlText,
        parse_mode: 'HTML',
        disable_web_page_preview: true,
        reply_markup: replyMarkup,
      }),
    });
    const payload = (await response.json().catch(() => ({}))) as {
      ok?: boolean;
      description?: string;
      parameters?: { retry_after?: number };
    };
    if (response.status === 429 && attempt < 2) {
      const retryAfter = Number(payload.parameters?.retry_after ?? 2);
      const waitMs = Math.min(12_000, Math.max(1000, (Number.isFinite(retryAfter) ? retryAfter + 1 : 3) * 1000));
      clearTimeout(timer);
      await new Promise((r) => setTimeout(r, waitMs));
      return sendTelegramMessage(botToken, chatId, htmlText, replyMarkup, attempt + 1);
    }
    if (!response.ok || !payload.ok) {
      const desc = typeof payload.description === 'string' ? payload.description : `HTTP ${response.status}`;
      const fatal = response.status === 401 || response.status === 403 || /chat not found|blocked/i.test(desc);
      return { ok: false, error: `خطای تلگرام: ${desc}`, fatal };
    }
    return { ok: true };
  } catch (err) {
    const msg = err instanceof Error && err.name === 'AbortError'
      ? 'زمان پاسخ‌گویی سرور تلگرام به پایان رسید.'
      : 'خطا در اتصال به سرور تلگرام.';
    return { ok: false, error: msg, fatal: false };
  } finally {
    clearTimeout(timer);
  }
}

function formatComparisonTelegramLine(hit: OteScanHit): string {
  const c = hit.comparison;
  if (!c) return '';
  const rankEmoji =
    c.grade === 'A+' ? '🏆' : c.grade === 'A' ? '⭐' : c.grade === 'B' ? '⚖️' : '⚠️';
  const verdict =
    c.dominantSide === 'impulse'
      ? `ایمپالس ${c.powerRatio.toFixed(1)}× قوی‌تر`
      : c.dominantSide === 'pullback'
        ? `اصلاح قوی‌تر (${c.powerRatio.toFixed(1)}× · احتیاط)`
        : `تقریباً برابر (${c.powerRatio.toFixed(1)}×)`;
  return (
    `<b>${rankEmoji} رتبه OTE:</b> <b>${escapeHtml(c.grade)}</b> (امتیاز <code>${c.score}/100</code>)\n` +
    `<b>⚡ مقایسه قدرت:</b> ایمپالس <code>${c.impulsePower.toFixed(1)}</code> در برابر اصلاح <code>${c.pullbackPower.toFixed(1)}</code> (${escapeHtml(verdict)})`
  );
}

async function sendTelegramPhoto(
  botToken: string,
  chatId: string,
  pngBuffer: Buffer,
  captionHtml: string,
  filename: string,
  replyMarkup: TelegramInlineKeyboardMarkup = buildConfirmRejectKeyboard('signal'),
  attempt = 0
): Promise<{ ok: true } | { ok: false; error: string; fatal?: boolean }> {
  if (!TELEGRAM_TOKEN_RE.test(botToken)) {
    return { ok: false, error: 'فرمت توکن ربات تلگرام معتبر نیست.', fatal: true };
  }
  if (!TELEGRAM_CHAT_ID_RE.test(chatId)) {
    return { ok: false, error: 'فرمت Chat ID تلگرام معتبر نیست (عدد یا @کانال).', fatal: true };
  }

  // Strictly hardcoded official Telegram Bot API host (prevents SSRF)
  const endpoint = `https://api.telegram.org/bot${encodeURIComponent(botToken)}/sendPhoto`;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 15_000);
  try {
    const form = new FormData();
    form.append('chat_id', chatId);
    form.append('caption', captionHtml.slice(0, 1020));
    form.append('parse_mode', 'HTML');
    form.append('reply_markup', JSON.stringify(replyMarkup));
    form.append('photo', new Blob([new Uint8Array(pngBuffer)], { type: 'image/png' }), filename);

    const response = await fetch(endpoint, {
      method: 'POST',
      signal: controller.signal,
      body: form,
    });
    const payload = (await response.json().catch(() => ({}))) as {
      ok?: boolean;
      description?: string;
      parameters?: { retry_after?: number };
    };
    if (response.status === 429 && attempt < 2) {
      const retryAfter = Number(payload.parameters?.retry_after ?? 2);
      const waitMs = Math.min(12_000, Math.max(1000, (Number.isFinite(retryAfter) ? retryAfter + 1 : 3) * 1000));
      clearTimeout(timer);
      await new Promise((r) => setTimeout(r, waitMs));
      return sendTelegramPhoto(botToken, chatId, pngBuffer, captionHtml, filename, replyMarkup, attempt + 1);
    }
    if (!response.ok || !payload.ok) {
      const desc = typeof payload.description === 'string' ? payload.description : `HTTP ${response.status}`;
      const fatal = response.status === 401 || response.status === 403 || /chat not found|blocked/i.test(desc);
      return { ok: false, error: `خطای تلگرام: ${desc}`, fatal };
    }
    return { ok: true };
  } catch (err) {
    const msg = err instanceof Error && err.name === 'AbortError'
      ? 'زمان پاسخ‌گویی سرور تلگرام به پایان رسید.'
      : 'خطا در اتصال به سرور تلگرام.';
    return { ok: false, error: msg, fatal: false };
  } finally {
    clearTimeout(timer);
  }
}

interface TelegramCallbackQueryPayload {
  id: string;
  data?: string;
  message?: {
    message_id: number;
    chat?: { id: number | string };
  };
}

const telegramDecisions = new Map<
  string,
  { decision: 'confirm' | 'reject'; at: number; note?: string; source?: 'telegram' | 'ios' | 'api' }
>();
let telegramUpdateOffset = 0;
let callbackPollTimer: ReturnType<typeof setInterval> | null = null;
let callbackPollBusy = false;

async function handleTelegramCallbackQuery(
  botToken: string,
  cq: TelegramCallbackQueryPayload
): Promise<void> {
  if (!TELEGRAM_TOKEN_RE.test(botToken) || !cq.id) return;
  const data = typeof cq.data === 'string' ? cq.data : '';
  const isConfirm = data.startsWith('confirm:');
  const isReject = data.startsWith('reject:');
  if (!isConfirm && !isReject) {
    // Acknowledge unknown callback cleanly to stop spinner
    await fetch(
      `https://api.telegram.org/bot${encodeURIComponent(botToken)}/answerCallbackQuery`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ callback_query_id: cq.id }),
      }
    ).catch(() => {});
    return;
  }

  const decision: 'confirm' | 'reject' = isConfirm ? 'confirm' : 'reject';
  const key = data.slice(isConfirm ? 'confirm:'.length : 'reject:'.length) || 'signal';
  const decisionRecord = { decision, at: Date.now(), source: 'telegram' as const };
  const matchedHit =
    telegramState.lastHits.find(
      (h) =>
        h.id === key ||
        h.dedupeKey === key ||
        buildHitActionKey(h, h.touchLevel ?? 1) === key
    ) ?? null;

  let blockedByJournal = false;
  if (matchedHit) {
    const mutation = signalFeedStore.setDecision({
      idOrZoneId: matchedHit.dedupeKey,
      decision,
      source: 'telegram',
      nowMs: decisionRecord.at,
    });
    if (!mutation.ok) {
      blockedByJournal = true;
    } else {
      telegramDecisions.set(key, decisionRecord);
      telegramDecisions.set(matchedHit.id, decisionRecord);
      telegramDecisions.set(matchedHit.dedupeKey, decisionRecord);
      if (isConfirm && !findConfirmedSnapshot(matchedHit.id, matchedHit.dedupeKey)) {
        void captureAndFreezeConfirmedSnapshot(matchedHit, decisionRecord).catch(() => {});
      }
    }
  } else {
    telegramDecisions.set(key, decisionRecord);
  }
  if (telegramDecisions.size > 1000) {
    const firstKey = telegramDecisions.keys().next().value;
    if (firstKey) telegramDecisions.delete(firstKey);
  }

  const statusText = blockedByJournal
    ? '⚠️ ثبت‌شده در ژورنال (قابل رد نیست)'
    : isConfirm
      ? '✅ Confirmed'
      : '❌ Rejected';
  await fetch(
    `https://api.telegram.org/bot${encodeURIComponent(botToken)}/answerCallbackQuery`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        callback_query_id: cq.id,
        text: statusText,
      }),
    }
  ).catch(() => {});

  const msgChatId = cq.message?.chat?.id;
  const msgId = cq.message?.message_id;
  if (msgChatId !== undefined && typeof msgId === 'number') {
    await fetch(
      `https://api.telegram.org/bot${encodeURIComponent(botToken)}/editMessageReplyMarkup`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          chat_id: msgChatId,
          message_id: msgId,
          reply_markup: {
            inline_keyboard: [[{ text: statusText, callback_data: `done:${decision}:${key}`.slice(0, 64) }]],
          },
        }),
      }
    ).catch(() => {});
  }
}

async function pollTelegramCallbacks(): Promise<void> {
  if (callbackPollBusy || !isTelegramConfigured()) return;
  callbackPollBusy = true;
  const botToken = telegramState.botToken;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 8_000);
  try {
    const endpoint = `https://api.telegram.org/bot${encodeURIComponent(botToken)}/getUpdates`;
    const response = await fetch(endpoint, {
      method: 'POST',
      signal: controller.signal,
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        offset: telegramUpdateOffset,
        limit: 20,
        timeout: 0,
        allowed_updates: ['callback_query'],
      }),
    });
    if (response.status === 409) {
      // Webhook or external poller is active — stop local polling gracefully
      if (callbackPollTimer) {
        clearInterval(callbackPollTimer);
        callbackPollTimer = null;
      }
      return;
    }
    const payload = (await response.json().catch(() => ({}))) as {
      ok?: boolean;
      result?: Array<{ update_id: number; callback_query?: TelegramCallbackQueryPayload }>;
    };
    if (!payload.ok || !Array.isArray(payload.result)) return;
    for (const upd of payload.result) {
      if (typeof upd.update_id === 'number' && upd.update_id >= telegramUpdateOffset) {
        telegramUpdateOffset = upd.update_id + 1;
      }
      if (upd.callback_query) {
        await handleTelegramCallbackQuery(botToken, upd.callback_query);
      }
    }
  } catch {
    // Ignore transient network errors during background callback poll
  } finally {
    clearTimeout(timer);
    callbackPollBusy = false;
  }
}

function rescheduleCallbackPoller() {
  if (callbackPollTimer) {
    clearInterval(callbackPollTimer);
    callbackPollTimer = null;
  }
  if (!isTelegramConfigured()) return;
  callbackPollTimer = setInterval(() => {
    void pollTelegramCallbacks();
  }, 4_000);
}

const CATEGORY_FA_LABEL: Record<OteScanHit['category'], string> = {
  crypto: 'کریپتو (USDT)',
  crypto_btc: 'کریپتو (BTC)',
  stocks: 'سهام / شاخص آمریکا',
  forex: 'طلا و فارکس',
  indices: 'شاخص بازار',
};

function formatSingleHitTelegramHtml(hit: OteScanHit): string {
  const dirIcon = hit.direction === 'bullish' ? '🟢 خرید (BUY ↗)' : '🔴 فروش (SELL ↘)';
  const scopeTag =
    hit.kind === 'CHoCH'
      ? hit.scope === 'major'
        ? ' (ماژور)'
        : ' (مینور)'
      : hit.scope === 'sub'
        ? ' (زیرموج)'
        : '';
  const catLabel = CATEGORY_FA_LABEL[hit.category] ?? 'بازار';
  const lvlText = hit.touchLevelLabel ?? TOUCH_LEVEL_FA[hit.touchLevel ?? 1];
  const priceStr = formatPrice(hit.price, hit.symbol);
  const lowStr = formatPrice(hit.zoneLow, hit.symbol);
  const highStr = formatPrice(hit.zoneHigh, hit.symbol);
  const fib705Str = formatPrice((hit.fib618 + hit.fib786) / 2, hit.symbol);
  const compLine = formatComparisonTelegramLine(hit);
  const levelsLine = isMidOteTimeframe(hit.timeframe)
    ? `<b>سطوح OTE:</b> <code>${escapeHtml(lowStr)}</code> | وسط <code>${escapeHtml(fib705Str)}</code> | <code>${escapeHtml(highStr)}</code>`
    : `<b>محدوده OTE:</b> <code>${escapeHtml(lowStr)}</code> تا <code>${escapeHtml(highStr)}</code>`;
  const confluenceLine = hit.confluence
    ? hit.confluence.relation === 'inverse'
      ? `<b>🔄 رابطه معکوس (USDT.D ⇄ BTC):</b> ${escapeHtml(hit.confluence.noteFa)}`
      : `<b>🔗 گواه جفت‌ارز (${escapeHtml(hit.confluence.pairTicker)}):</b> ${escapeHtml(hit.confluence.noteFa)}`
    : '';
  const marketLine = hit.confluence?.marketSummaryFa
    ? `<b>🌐 هم‌ترازی بازار:</b> ${escapeHtml(hit.confluence.marketSummaryFa)}`
    : '';

  return [
    `<b>🎯 سیگنال لایو ${escapeHtml(hit.label)} · ${escapeHtml(hit.ticker)} [${escapeHtml(hit.tfLabel)}]</b>`,
    ``,
    `<b>نماد:</b> <code>${escapeHtml(hit.ticker)}</code> (${escapeHtml(hit.faName)} · ${escapeHtml(catLabel)})`,
    `<b>تایم‌فریم:</b> <code>${escapeHtml(hit.tfLabel)}</code>`,
    `<b>نوع ناحیه:</b> <b>${escapeHtml(hit.label)}${escapeHtml(scopeTag)}</b>`,
    `<b>جهت:</b> ${dirIcon}`,
    `<b>برخورد اول:</b> <b>${escapeHtml(lvlText)}</b>`,
    ...(compLine ? [compLine] : []),
    ...(confluenceLine ? [confluenceLine] : []),
    ...(marketLine ? [marketLine] : []),
    `<b>قیمت فعلی:</b> <code>${escapeHtml(priceStr)}</code>`,
    levelsLine,
    `<b>عمق اصلاح فیبوناچی:</b> <code>${hit.retracementPct.toFixed(1)}%</code>`,
  ].join('\n');
}

function combineUsdtBtcCrossCandles(
  coinRows: CandleRecord[],
  btcRows: CandleRecord[]
): CandleRecord[] {
  if (coinRows.length === 0 || btcRows.length === 0) return [];
  const btcByTime = new Map<number, CandleRecord>();
  for (const b of btcRows) {
    if (b.close > 0 && b.open > 0 && b.high > 0 && b.low > 0) {
      btcByTime.set(b.time, b);
    }
  }
  const out: CandleRecord[] = [];
  for (const c of coinRows) {
    const b = btcByTime.get(c.time);
    if (!b) continue;
    const open = c.open / b.open;
    const close = c.close / b.close;
    const rawHigh = c.high / b.high;
    const rawLow = c.low / b.low;
    const high = Math.max(open, close, rawHigh, rawLow);
    const low = Math.min(open, close, rawHigh, rawLow);
    if (
      Number.isFinite(open) &&
      Number.isFinite(close) &&
      Number.isFinite(high) &&
      Number.isFinite(low) &&
      close > 0 &&
      low > 0
    ) {
      out.push({ time: c.time, open, high, low, close, volume: c.volume });
    }
  }
  return out;
}

async function fetchBtcCrossCandles(
  coinUsdtSymbol: string,
  interval: string,
  mode: 'full' | 'scanner'
): Promise<{ candles: CandleRecord[]; source: string }> {
  if (mode === 'full') {
    const [coinRes, btcRes] = await Promise.all([
      (async () => {
        const cached = klineCache.get(`${coinUsdtSymbol}-${interval}`);
        if (cached && Date.now() - cached.fetchedAt < CACHE_TTL_MS && cached.candles.length >= 40) {
          return cached.candles;
        }
        const r = await fetchBinanceSymbolCandles(coinUsdtSymbol, interval);
        if (r.candles.length >= 40) {
          klineCache.set(`${coinUsdtSymbol}-${interval}`, {
            fetchedAt: Date.now(),
            source: r.source,
            candles: r.candles,
          });
        }
        return r.candles;
      })(),
      (async () => {
        const cached = klineCache.get(`BTCUSDT-${interval}`);
        if (cached && Date.now() - cached.fetchedAt < CACHE_TTL_MS && cached.candles.length >= 40) {
          return cached.candles;
        }
        const r = await fetchBinanceSymbolCandles('BTCUSDT', interval);
        if (r.candles.length >= 40) {
          klineCache.set(`BTCUSDT-${interval}`, {
            fetchedAt: Date.now(),
            source: r.source,
            candles: r.candles,
          });
        }
        return r.candles;
      })(),
    ]);
    return {
      candles: combineUsdtBtcCrossCandles(coinRes, btcRes),
      source: 'binance-btc-cross',
    };
  }

  // Scanner fast path: reuse cached COINUSDT and BTCUSDT 1000-bar series (0 duplicate HTTP calls!)
  const coinDef = SYMBOL_MAP[coinUsdtSymbol];
  const btcDef = SYMBOL_MAP['BTCUSDT'];
  if (!coinDef || !btcDef) return { candles: [], source: 'binance-btc-cross' };
  const [coinRows, btcRows] = await Promise.all([
    fetchScannerCandles(coinDef, interval as TimeframeId),
    fetchScannerCandles(btcDef, interval as TimeframeId),
  ]);
  return {
    candles: combineUsdtBtcCrossCandles(coinRows, btcRows),
    source: 'binance-btc-cross',
  };
}

async function fetchScannerCandles(symDef: SymbolDefinition, interval: TimeframeId): Promise<CandleRecord[]> {
  const cacheKey = `${symDef.id}-${interval}`;
  const now = Date.now();

  // Prefer fresh chart cache if available
  const chartCached = klineCache.get(cacheKey);
  if (chartCached && now - chartCached.fetchedAt < SCANNER_CACHE_TTL_MS && chartCached.candles.length >= 40) {
    return chartCached.candles;
  }

  const scanCached = scannerCandleCache.get(cacheKey);
  if (scanCached && now - scanCached.fetchedAt < SCANNER_CACHE_TTL_MS && scanCached.candles.length >= 40) {
    return scanCached.candles;
  }

  // Coalesce concurrent candle fetches for the exact same (symbol, interval)
  const existingInFlight = scannerCandleInFlight.get(cacheKey);
  if (existingInFlight) {
    return existingInFlight;
  }

  const fetchJob = (async (): Promise<CandleRecord[]> => {
    let candles: CandleRecord[] = [];
    if (symDef.provider === 'binance') {
      // Fast single-page 1000-bar fetch; retry data-api.binance.vision once before api.binance.com (which can 451 in US regions)
      const query = `symbol=${encodeURIComponent(symDef.id)}&interval=${encodeURIComponent(interval)}&limit=1000`;
      const visionUrl = `https://data-api.binance.vision/api/v3/klines?${query}`;
      const mainUrl = `https://api.binance.com/api/v3/klines?${query}`;
      const raw = await fetchJsonWithFallback([visionUrl, visionUrl, mainUrl], 5000);
      if (Array.isArray(raw)) {
        candles = (raw as unknown[][])
          .map((row) => ({
            time: Math.floor(Number(row[0]) / 1000),
            open: Number(row[1]),
            high: Number(row[2]),
            low: Number(row[3]),
            close: Number(row[4]),
            volume: Number(row[5]),
          }))
          .filter((c) => Number.isFinite(c.close) && c.close > 0);
      }
    } else if (symDef.provider === 'btc_cross' && symDef.upstreamSymbol) {
      const crossRes = await fetchBtcCrossCandles(symDef.upstreamSymbol, interval, 'scanner');
      candles = crossRes.candles;
    } else if (symDef.provider === 'yahoo' && symDef.upstreamSymbol) {
      candles = await fetchYahooSymbolCandles(symDef.upstreamSymbol, interval, symDef.precision);
    } else if (symDef.provider === 'index') {
      await buildAndCacheAllCryptoIndices(interval);
      candles = klineCache.get(cacheKey)?.candles ?? [];
    } else if (symDef.provider === 'iran_gold') {
      const goldRes = await fetchIranGold18Candles(interval);
      candles = goldRes.candles;
    }

    if (candles.length >= 40) {
      scannerCandleCache.set(cacheKey, { fetchedAt: Date.now(), candles });
    }
    return candles;
  })().finally(() => {
    if (scannerCandleInFlight.get(cacheKey) === fetchJob) {
      scannerCandleInFlight.delete(cacheKey);
    }
  });

  scannerCandleInFlight.set(cacheKey, fetchJob);
  return fetchJob;
}

async function runMarketOteScan(options?: { sendAlerts?: boolean }): Promise<{
  hits: OteScanHit[];
  scannedPairs: number;
  durationMs: number;
  notifiedNow: number;
}> {
  if (activeScanPromise) {
    return activeScanPromise;
  }

  const shouldSendAlerts = Boolean(options?.sendAlerts);
  const myScanSequence = ++scanSequenceCounter;
  activeScanPromise = (async () => {
    telegramState.isScanning = true;
    const startedAt = Date.now();
    try {
      const rawTargets =
        telegramState.marketScope === 'all'
          ? SYMBOL_CATALOG
          : SYMBOL_CATALOG.filter((s) => s.category === 'crypto' || s.category === 'crypto_btc');

      // Schedule USDT/BTCUSDT Binance series before btc_cross pairs so cross pairs reuse warm cache (0 extra requests)
      const targetSymbols = [...rawTargets].sort((a, b) => {
        const rank = (s: SymbolDefinition) =>
          s.id === 'BTCUSDT' ? 0 : s.provider === 'binance' ? 1 : s.provider === 'btc_cross' ? 3 : 2;
        return rank(a) - rank(b);
      });

      const targetTimeframes =
        telegramState.timeframes.length > 0 ? telegramState.timeframes : ALL_SCAN_TIMEFRAMES;

      const jobs: Array<{ symDef: SymbolDefinition; tf: TimeframeId }> = [];
      for (const tf of targetTimeframes) {
        for (const symDef of targetSymbols) {
          jobs.push({ symDef, tf });
        }
      }

      interface PendingHitContext {
        hit: OteScanHit;
        candles: CandleRecord[];
        analysis: StructureAnalysisResult;
        zone: OteZone;
        symDef: SymbolDefinition;
        liveLevel: 1 | 2 | 3;
        priorDeepestLevel: 0 | 1 | 2 | 3;
      }

      const foundContexts: PendingHitContext[] = [];
      const trendBySymTf = new Map<string, TrendDirection>();
      const witnessOtesBySymTf = new Map<string, WitnessOteSnapshot[]>();
      const witnessPendingBySymTf = new Map<string, WitnessPendingOte[]>();
      const successfulScanPairs = new Set<string>();
      let scannedPairs = 0;
      let cursor = 0;

      const worker = async () => {
        while (cursor < jobs.length) {
          const idx = cursor++;
          const { symDef, tf } = jobs[idx];
          try {
            const candles = await fetchScannerCandles(symDef, tf);
            if (candles.length < 40) continue;
            scannedPairs++;

            const analysis = analyzeMarketStructure(candles, tf, telegramState.sensitivity);
            const symTfKey = `${symDef.id}:${tf}`;
            trendBySymTf.set(symTfKey, analysis.trend);
            // Relaxed witness OTE check (no Impulse > Pullback or strict mitigation ban)
            // so complementary pairs like NEAR/BTC 15m are always caught when in OTE,
            // while pendingOtes tells us when a witness still hasn't reached its OTE box (e.g. THETA/USDT 1D).
            const { activeOtes, pendingOtes } = evaluateWitnessOte(candles, analysis);
            if (activeOtes.length > 0) {
              witnessOtesBySymTf.set(symTfKey, activeOtes);
            }
            if (pendingOtes.length > 0) {
              witnessPendingBySymTf.set(symTfKey, pendingOtes);
            }
            if (!analysis.oteZones.length) {
              successfulScanPairs.add(symTfKey);
              continue;
            }

            const latestIdx = candles.length - 1;
            const latest = candles[latestIdx];
            for (const zone of analysis.oteZones) {
              if (zone.kind === 'BOS' && !telegramState.includeBos) continue;
              if (zone.kind === 'CHoCH' && !telegramState.includeChoch) continue;

              const zoneLow = Math.min(zone.fib618, zone.fib786);
              const zoneHigh = Math.max(zone.fib618, zone.fib786);
              const isInsideClose = latest.close >= zoneLow && latest.close <= zoneHigh;
              const isWickTouch = latest.low <= zoneHigh && latest.high >= zoneLow;
              if (!isInsideClose && !isWickTouch) continue;

              // Golden Power Rule (v42): STRICTLY require Impulse Power > Pullback Power!
              // Skip violent/fast pullbacks (e.g. impulse 0.9 <= pullback 1.3).
              // If price lingers inside OTE and slows down later so impulse > pullback, it qualifies right then!
              const cmp = zone.comparison;
              if (!cmp || cmp.impulsePower <= cmp.pullbackPower) {
                continue;
              }

              const span = Math.abs(zone.endPrice - zone.startPrice);
              let retracementPct = 61.8;
              if (span > 0) {
                if (zone.direction === 'bullish') {
                  const refPrice = isInsideClose
                    ? latest.close
                    : Math.min(zoneHigh, Math.max(zoneLow, latest.low));
                  retracementPct = ((zone.endPrice - refPrice) / span) * 100;
                } else {
                  const refPrice = isInsideClose
                    ? latest.close
                    : Math.min(zoneHigh, Math.max(zoneLow, latest.high));
                  retracementPct = ((refPrice - zone.endPrice) / span) * 100;
                }
              }
              retracementPct = Math.max(61.8, Math.min(78.6, retracementPct));

              // Determine exact OTE touch milestone:
              // 1 = 0.618 (all TFs), 2 = 0.705 middle (4H & 1D ONLY), 3 = 0.786 edge (all TFs)
              const liveMaxPct = getBarRetracePct(latest, zone, span);
              const liveLevel = Math.max(1, pctToTouchLevel(Math.max(retracementPct, liveMaxPct), tf)) as 1 | 2 | 3;

              // Check historical bars strictly before the live+just-closed window [latestIdx-1, latestIdx]:
              // Only count a prior bar as "already qualified" if it BOTH touched this level AND
              // already had Impulse > Pullback at that bar (so a fast drop that later slows down inside OTE WILL fire!).
              let priorDeepestLevel: 0 | 1 | 2 | 3 = 0;
              const priorEnd = latestIdx - 2;
              for (let i = Math.max(0, zone.endIndex + 1); i <= priorEnd; i++) {
                const lvl = pctToTouchLevel(getBarRetracePct(candles[i], zone, span), tf);
                if (lvl > priorDeepestLevel && isImpulseFasterAtBar(candles, zone, i, zoneLow, zoneHigh)) {
                  priorDeepestLevel = lvl;
                  if (priorDeepestLevel === 3) break;
                }
              }

              // Determine the exact deterministic candle timestamp when the current unbroken OTE visit
              // first qualified (touching OTE with Impulse > Pullback). Using the exchange candle timestamp
              // ensures newest-found signals appear first AND every server/client sees the exact same order.
              const minVisitIdx = Math.max(0, zone.endIndex + 1);
              let visitStartIdx = latestIdx;
              while (visitStartIdx > minVisitIdx) {
                const prevBar = candles[visitStartIdx - 1];
                if (prevBar.low <= zoneHigh && prevBar.high >= zoneLow) {
                  visitStartIdx--;
                } else {
                  break;
                }
              }
              let entryIdx = latestIdx;
              for (let i = visitStartIdx; i <= latestIdx; i++) {
                if (isImpulseFasterAtBar(candles, zone, i, zoneLow, zoneHigh)) {
                  entryIdx = i;
                  break;
                }
              }
              const entryTimeMs = candles[entryIdx].time * 1000;

              // Use immutable pivot timestamps (startTime/endTime) instead of shifting sliding-window bar indices
              // so opening a new candle NEVER changes the key or causes duplicate Telegram alerts!
              const dedupeKey = `${symDef.id}:${tf}:${zone.scope}:${zone.kind}:${zone.direction}:${zone.startTime}:${zone.endTime}`;
              const prevNotifiedLevel = notifiedOteLevelMap.get(dedupeKey) ?? 0;

              const hit: OteScanHit = {
                id: buildCanonicalSignalId(
                  symDef.id,
                  tf,
                  zone.scope,
                  zone.kind,
                  zone.direction,
                  zone.startTime,
                  zone.endTime
                ),
                dedupeKey,
                symbol: symDef.id,
                ticker: symDef.ticker,
                faName: symDef.faName,
                category: symDef.category,
                timeframe: tf,
                tfLabel: TIMEFRAME_LABELS[tf],
                kind: zone.kind,
                scope: zone.scope,
                label: zone.label,
                direction: zone.direction,
                price: latest.close,
                fib618: zone.fib618,
                fib786: zone.fib786,
                zoneLow,
                zoneHigh,
                retracementPct,
                touchType: isInsideClose ? 'inside' : 'wick',
                touchLevel: liveLevel,
                touchLevelLabel: TOUCH_LEVEL_FA[liveLevel],
                waveStartPrice: zone.startPrice,
                waveEndPrice: zone.endPrice,
                detectedAt: entryTimeMs,
                notifiedTelegram: prevNotifiedLevel >= liveLevel,
                comparison: zone.comparison,
              };

              foundContexts.push({
                hit,
                candles,
                analysis,
                zone,
                symDef,
                liveLevel,
                priorDeepestLevel,
              });
            }
            successfulScanPairs.add(symTfKey);
          } catch {
            // Skip transient upstream fetch failures for individual symbols
          }
        }
      };

      const workers = Array.from({ length: Math.min(SCAN_CONCURRENCY, Math.max(1, jobs.length)) }, () => worker());
      await Promise.all(workers);

      // Enrich every hit with Relaxed Witness Confluence + Market Leaders (BTC, USDT.D, TOTAL2, TOTAL3):
      // Primary signals keep strict Impulse > Pullback, while complementary witnesses (e.g. NEAR/BTC)
      // use relaxed OTE evaluation (no Impulse > Pullback or early-mitigation ban).
      const hitsBySymTf = new Map<string, OteScanHit[]>();
      for (const ctx of foundContexts) {
        const key = `${ctx.hit.symbol}:${ctx.hit.timeframe}`;
        const list = hitsBySymTf.get(key) ?? [];
        list.push(ctx.hit);
        hitsBySymTf.set(key, list);
      }

      const dirFa = (d: 'bullish' | 'bearish') => (d === 'bullish' ? 'خرید' : 'فروش');
      const moveFa = (d: 'bullish' | 'bearish') => (d === 'bullish' ? 'صعود' : 'ریزش');
      const trendFa = (t: TrendDirection) => (t === 'bullish' ? 'صعودی' : t === 'bearish' ? 'نزولی' : 'خنثی');

      for (const ctx of foundContexts) {
        const hit = ctx.hit;
        const rel = getRelatedPairInfo(hit.symbol);
        if (!rel) continue;

        const pairKey = `${rel.relatedId}:${hit.timeframe}`;
        const pairHits = hitsBySymTf.get(pairKey) ?? [];
        const pairWitnessOtes = witnessOtesBySymTf.get(pairKey) ?? [];
        const pairPendingOtes = witnessPendingBySymTf.get(pairKey) ?? [];
        const pairTrend = trendBySymTf.get(pairKey);
        const expectedDir: 'bullish' | 'bearish' =
          rel.relation === 'inverse'
            ? hit.direction === 'bullish'
              ? 'bearish'
              : 'bullish'
            : hit.direction;

        const confirmingStrict = pairHits.find((ph) => ph.direction === expectedDir);
        const confirmingWitness = pairWitnessOtes.find((wo) => wo.direction === expectedDir);
        const waitingWitness = pairPendingOtes.find((po) => po.direction === expectedDir);
        const conflictingStrict = pairHits.find((ph) => ph.direction !== expectedDir);
        const conflictingWitness = pairWitnessOtes.find((wo) => wo.direction !== expectedDir);

        // Evaluate macro market leaders (BTC, USDT.D, TOTAL2, TOTAL3) on the same timeframe:
        // STRICT v47 RULE: A leader is ONLY counted as a confirmed witness when it is ALSO inside its OTE zone!
        const leaderSpecs = getWitnessSymbols(hit.symbol).filter((w) => w.role !== 'pair');
        let alignedLeaders = 0;
        let totalLeaders = 0;
        const leaderParts: string[] = [];
        const marketWitnesses: NonNullable<OtePairConfluence['marketWitnesses']> = [];
        for (const lSpec of leaderSpecs) {
          const lKey = `${lSpec.symbol}:${hit.timeframe}`;
          const lTrend = trendBySymTf.get(lKey);
          const lOtes = witnessOtesBySymTf.get(lKey) ?? [];
          const lPending = witnessPendingBySymTf.get(lKey) ?? [];
          if (!successfulScanPairs.has(lKey) || (!lTrend && lOtes.length === 0 && lPending.length === 0)) {
            marketWitnesses.push({ symbol: lSpec.symbol, status: 'unavailable' });
            continue;
          }
          totalLeaders++;
          const lExpected: 'bullish' | 'bearish' =
            lSpec.relation === 'inverse'
              ? hit.direction === 'bullish'
                ? 'bearish'
                : 'bullish'
              : hit.direction;
          const lMatchOte = lOtes.find((o) => o.direction === lExpected);
          const lWaitOte = lPending.find((o) => o.direction === lExpected);
          marketWitnesses.push({ symbol: lSpec.symbol,
            status: lMatchOte ? 'aligned_ote' : lWaitOte ? 'waiting_ote' : 'not_aligned',
            ...(lMatchOte ? { direction: lMatchOte.direction } : {}) });
          const lInOte = Boolean(lMatchOte);
          if (lInOte) alignedLeaders++;
          const shortName = lSpec.symbol === 'BTCUSDT' ? 'BTC' : lSpec.ticker;
          const badge = lMatchOte
            ? `✅ ${shortName} ${lMatchOte.direction === 'bullish' ? '↗OTE' : '↘OTE'}`
            : lWaitOte
              ? `⏳ ${shortName} نرسیده به OTE`
              : `⚪ ${shortName} خارج OTE`;
          leaderParts.push(badge);
        }
        const marketSummaryFa =
          leaderParts.length > 0
            ? `(${alignedLeaders}/${totalLeaders} در OTE) ${leaderParts.join(' · ')}`
            : undefined;

        const pairShortName = rel.relatedId.endsWith('BTC')
          ? 'BTC'
          : rel.relatedId === 'USDT.D'
            ? 'USDT.D'
            : rel.relatedId === 'BTCUSDT'
              ? 'BTC'
              : 'USDT';

        let confluence: OtePairConfluence;
        if (confirmingStrict || confirmingWitness) {
          const matchLabel = confirmingStrict?.label ?? confirmingWitness!.label;
          const matchRet = Math.round(
            confirmingStrict?.retracementPct ?? confirmingWitness!.retracementPct
          );
          const matchDir = confirmingStrict?.direction ?? confirmingWitness!.direction;
          confluence = {
            pairSymbol: rel.relatedId,
            pairTicker: rel.relatedTicker,
            relation: rel.relation,
            status: 'strong_ote',
            pairDirection: matchDir,
            pairOteLabel: matchLabel,
            pairRetracementPct: matchRet,
            shortTag:
              rel.relation === 'inverse'
                ? `${pairShortName} معکوس OTE`
                : `جفت ${pairShortName} در OTE`,
            marketSummaryFa,
            alignedLeaders,
            totalLeaders,
            noteFa:
              rel.relation === 'inverse'
                ? `🔥 گواه معکوس قوی: ${rel.relatedTicker} در ناحیه ${matchLabel} ${dirFa(matchDir)} (${matchRet}%) — جای مناسب ${moveFa(hit.direction)}`
                : `🔥 گواه قوی جفت‌ارز: ${rel.relatedTicker} هم در ناحیه ${matchLabel} ${dirFa(matchDir)} (${matchRet}%) است — جای مناسب ${moveFa(hit.direction)}`,
          };
        } else if (conflictingStrict || conflictingWitness) {
          const confLabel = conflictingStrict?.label ?? conflictingWitness!.label;
          const confDir = conflictingStrict?.direction ?? conflictingWitness!.direction;
          confluence = {
            pairSymbol: rel.relatedId,
            pairTicker: rel.relatedTicker,
            relation: rel.relation,
            status: 'conflict',
            pairDirection: confDir,
            pairOteLabel: confLabel,
            shortTag:
              rel.relation === 'inverse' ? `${pairShortName} مخالف` : `جفت ${pairShortName} مخالف`,
            marketSummaryFa,
            alignedLeaders,
            totalLeaders,
            noteFa:
              rel.relation === 'inverse'
                ? `⚠️ توجه (معکوس): ${rel.relatedTicker} در ${confLabel} ${dirFa(confDir)} است — مخالف جهت سیگنال.`
                : `⚠️ ${rel.relatedTicker} در جهت مخالف (${confLabel} ${dirFa(confDir)}) است — با احتیاط بررسی کنید.`,
          };
        } else if (waitingWitness) {
          confluence = {
            pairSymbol: rel.relatedId,
            pairTicker: rel.relatedTicker,
            relation: rel.relation,
            status: 'waiting_ote',
            pairDirection: waitingWitness.direction,
            pairOteLabel: waitingWitness.label,
            shortTag: undefined,
            marketSummaryFa,
            alignedLeaders,
            totalLeaders,
            noteFa:
              rel.relation === 'inverse'
                ? `⏳ گواه نیست: ${rel.relatedTicker} هنوز به ناحیه ${waitingWitness.label} ${dirFa(waitingWitness.direction)} نرسیده است.`
                : `⏳ گواه نیست: ${rel.relatedTicker} هنوز به ناحیه ${waitingWitness.label} ${dirFa(waitingWitness.direction)} نرسیده است (فاصله ${Math.round(waitingWitness.distancePct)}%).`,
          };
        } else {
          confluence = {
            pairSymbol: rel.relatedId,
            pairTicker: rel.relatedTicker,
            relation: rel.relation,
            status: 'neutral',
            pairDirection: pairTrend,
            shortTag: undefined,
            marketSummaryFa,
            alignedLeaders,
            totalLeaders,
            noteFa:
              rel.relation === 'inverse'
                ? `ℹ️ گواه نیست: ${rel.relatedTicker} (معکوس) هنوز در ناحیه OTE ${dirFa(expectedDir)} نیست.`
                : `ℹ️ گواه نیست: ${rel.relatedTicker} در این تایم‌فریم در ناحیه OTE ${dirFa(expectedDir)} نیست.`,
          };
        }

        hit.confluence = { ...confluence, marketWitnesses };
      }

      // Attach additive existing-signal classification (`strategy`) and strictly fact-verified `signalReason`
      for (const ctx of foundContexts) {
        const hit = ctx.hit;
        const verifiedTriggerBreak = findTriggerBreak(ctx.analysis, ctx.zone);
        hit.strategy = buildSignalStrategyInfo(hit.kind, hit.scope);
        hit.signalReason = buildSignalReasonInfo({
          kind: hit.kind,
          scope: hit.scope,
          direction: hit.direction,
          triggerBreak: verifiedTriggerBreak,
          touchType: hit.touchType,
          touchLevel: hit.touchLevel ?? null,
          retracementPct: hit.retracementPct,
          comparison: hit.comparison ?? null,
          confluence: hit.confluence ?? null,
        });
      }

      // Sort canonically by NEWEST FOUND SIGNAL FIRST (not by timeframe!), 100% deterministic across
      // dev, published Cloud Run, sidebar, OTE scanner, and iOS /api/signals:
      // 1) Most recent OTE entry candle timestamp (detectedAt DESC)
      // 2) Strong cross-pair OTE confluence
      // 3) Quality Score
      // 4) Inside OTE touch before near-edge
      // 5) Closest to 70.5% sweet spot
      // 6) Deterministic dedupeKey tie-breaker
      foundContexts.sort((ca, cb) => {
        const a = ca.hit;
        const b = cb.hit;
        if (b.detectedAt !== a.detectedAt) {
          return b.detectedAt - a.detectedAt;
        }
        const confA = a.confluence?.status === 'strong_ote' ? 1 : 0;
        const confB = b.confluence?.status === 'strong_ote' ? 1 : 0;
        if (confB !== confA) return confB - confA;
        const scoreA = a.comparison?.score ?? 0;
        const scoreB = b.comparison?.score ?? 0;
        if (scoreB !== scoreA) return scoreB - scoreA;
        if (a.touchType !== b.touchType) return a.touchType === 'inside' ? -1 : 1;
        const distDiff = Math.abs(a.retracementPct - 70.5) - Math.abs(b.retracementPct - 70.5);
        if (Math.abs(distDiff) > 1e-6) return distDiff;
        return a.dedupeKey.localeCompare(b.dedupeKey);
      });

      const foundHits = foundContexts.map((c) => c.hit);

      let notifiedNow = 0;
      if (shouldSendAlerts && isTelegramConfigured() && signalAlertTracker) {
        const maxGapMs = Math.max(300_000, telegramState.intervalSec * 3_000);
        const candidates = new Set(signalAlertTracker.candidates(foundHits, Date.now(), successfulScanPairs, maxGapMs).map((hit: OteScanHit) => hit.dedupeKey));
        for (const { hit, candles, analysis, zone, symDef, liveLevel } of foundContexts) {
          if (!candidates.has(hit.dedupeKey)) continue;
          // Claim before sending: an ambiguous network failure must not cause duplicates.
          if (!signalAlertTracker.claim(hit.dedupeKey, Date.now())) continue;
          const caption = formatSingleHitTelegramHtml(hit);
          const keyboard = buildConfirmRejectKeyboard(buildHitActionKey(hit, liveLevel));
          let png: Buffer | null = null;
          try {
            png = renderOteChartPng({ candles, analysis, zone, symDef, timeframe: hit.timeframe,
              touchLevel: liveLevel, retracementPct: hit.retracementPct });
          } catch {
            // A render failure occurs before network delivery, so text is safe here.
          }
          const result = png
            ? await sendTelegramPhoto(telegramState.botToken, telegramState.chatId, png, caption,
                `${hit.symbol}_${hit.timeframe}.png`, keyboard)
            : await sendTelegramMessage(telegramState.botToken, telegramState.chatId, caption, keyboard);
          if (result.ok) {
            notifiedNow++;
            telegramState.sentCount++;
            telegramState.lastTelegramError = null;
          } else {
            telegramState.lastTelegramError = result.error;
            if (result.fatal) break;
          }
          await new Promise((r) => setTimeout(r, 400));
        }
      }

      // Atomically commit the canonical feed snapshot FIRST so Web, OTE Scanner, and iOS
      // always observe the exact same list, order, stable IDs, and persisted decision/journal states.
      const scanFinishedAt = Date.now();
      const durationMs = scanFinishedAt - startedAt;
      const { snapshot: committedSnap } = signalFeedStore.commitScanResults({
        hits: foundHits,
        scanSequence: myScanSequence,
        scannedPairs,
        lastScanAtMs: scanFinishedAt,
        lastScanDurationMs: durationMs,
        scannerFilters: getCurrentScannerFilters(),
      });

      // Mirror recentSignals directly from the committed atomic snapshot with identical immutable IDs & order
      const syncedSignals: TelegramSignalLog[] = committedSnap.items.slice(0, MAX_SIGNAL_HISTORY).map((item) => ({
        id: item.id,
        dedupeKey: item.stableZoneId,
        symbol: item.symbol,
        ticker: item.ticker,
        faName: item.faName,
        timeframe: item.timeframe,
        tfLabel: item.tfLabel,
        kind: item.kind,
        label: item.label,
        direction: item.direction,
        touchLevel: item.touchLevel,
        retracementPct: item.retracementPct,
        price: item.price,
        sentAt: item.detectedAtMs,
        impulsePower: item.impulsePower ?? undefined,
        pullbackPower: item.pullbackPower ?? undefined,
        powerRatio: item.powerRatio ?? undefined,
        grade: item.grade ?? undefined,
        confluence: item.confluence ?? undefined,
      }));

      if (
        syncedSignals.length !== recentSignals.length ||
        syncedSignals.some(
          (s, i) =>
            s.dedupeKey !== recentSignals[i]?.dedupeKey ||
            s.price !== recentSignals[i]?.price ||
            s.touchLevel !== recentSignals[i]?.touchLevel ||
            s.confluence?.status !== recentSignals[i]?.confluence?.status
        )
      ) {
        recentSignals = syncedSignals;
        saveSignalsHistory();
      }

      telegramState.lastScanAt = scanFinishedAt;
      lastScanCoverage = { scanAtMs: scanFinishedAt, successfulPairs: [...successfulScanPairs] };
      telegramState.lastScanDurationMs = durationMs;
      telegramState.scannedPairs = scannedPairs;
      telegramState.lastHits = foundHits;

      // Prune stale cache entries & prewarm active signal analyses asynchronously in the background
      // (low concurrency, event-loop friendly) so iOS/Web opening any active signal hits warm cache immediately.
      const activeZoneIds = new Set(foundHits.map((h) => h.dedupeKey));
      signalAnalysisCache.pruneInactive(activeZoneIds, scanFinishedAt);
      void schedulePostScanAnalysisPrewarm(foundContexts, scanFinishedAt);

      return { hits: foundHits, scannedPairs, durationMs, notifiedNow };
    } finally {
      telegramState.isScanning = false;
      activeScanPromise = null;
    }
  })();

  return activeScanPromise;
}

function rescheduleAutoScan() {
  if (autoScanTimer) {
    clearInterval(autoScanTimer);
    autoScanTimer = null;
  }
  rescheduleCallbackPoller();

  const delayMs = Math.max(60, Math.min(3600, telegramState.intervalSec)) * 1000;
  autoScanTimer = setInterval(() => {
    if (!telegramState.isScanning) {
      void runMarketOteScan({ sendAlerts: telegramState.autoScanEnabled });
    }
  }, delayMs);
}

// GET live complementary witness & market-leader confluence for any crypto/index chart
app.get('/api/confluence', async (req, res) => {
  try {
    const symbol = String(req.query.symbol ?? 'BTCUSDT').trim();
    const rawInterval = String(req.query.interval ?? '15m').trim() as TimeframeId;
    const tf: TimeframeId = ALL_SCAN_TIMEFRAMES.includes(rawInterval) ? rawInterval : '15m';
    const rawSens = String(req.query.sensitivity ?? 'balanced').trim();
    const sens: SensitivityMode =
      rawSens === 'strict' || rawSens === 'internal' ? rawSens : 'balanced';
    const rawDir = String(req.query.direction ?? '').trim();

    const specs = getWitnessSymbols(symbol);
    if (!specs.length) {
      return res.json({
        symbol,
        timeframe: tf,
        primaryDirection: rawDir === 'bearish' ? 'bearish' : 'bullish',
        primaryInOte: false,
        witnesses: [],
        alignedCount: 0,
        totalCount: 0,
        updatedAt: Date.now(),
      } satisfies MarketConfluenceSnapshot);
    }

    let primaryDirection: 'bullish' | 'bearish' =
      rawDir === 'bullish' || rawDir === 'bearish' ? rawDir : 'bullish';
    let primaryInOte = false;

    const primaryDef = SYMBOL_MAP[symbol];
    if (primaryDef && rawDir !== 'bullish' && rawDir !== 'bearish') {
      const pCandles = await fetchScannerCandles(primaryDef, tf);
      if (pCandles.length >= 40) {
        const pAnalysis = analyzeMarketStructure(pCandles, tf, sens);
        const { activeOtes } = evaluateWitnessOte(pCandles, pAnalysis);
        if (activeOtes.length > 0) {
          primaryDirection = activeOtes[0].direction;
          primaryInOte = true;
        } else if (pAnalysis.trend === 'bearish' || pAnalysis.trend === 'bullish') {
          primaryDirection = pAnalysis.trend;
        }
      }
    }

    const dirFa = (d: 'bullish' | 'bearish') => (d === 'bullish' ? 'خرید' : 'فروش');
    const moveFa = (d: 'bullish' | 'bearish') => (d === 'bullish' ? 'صعود' : 'ریزش');
    const trendFa = (t: TrendDirection) => (t === 'bullish' ? 'صعودی' : t === 'bearish' ? 'نزولی' : 'خنثی');

    const witnessResults = await Promise.all(
      specs.map(async (spec): Promise<WitnessChartSummary | null> => {
        const def = SYMBOL_MAP[spec.symbol];
        if (!def) return null;
        try {
          const candles = await fetchScannerCandles(def, tf);
          if (candles.length < 40) return null;
          const analysis = analyzeMarketStructure(candles, tf, sens);
          const { activeOtes, pendingOtes } = evaluateWitnessOte(candles, analysis);
          const expectedDir: 'bullish' | 'bearish' =
            spec.relation === 'inverse'
              ? primaryDirection === 'bullish'
                ? 'bearish'
                : 'bullish'
              : primaryDirection;

          const matchingOte = activeOtes.find((o) => o.direction === expectedDir) ?? null;
          const matchingPending =
            !matchingOte
              ? (pendingOtes.find((o) => o.direction === expectedDir) ?? null)
              : null;
          const chosenOte = matchingOte ?? activeOtes[0] ?? null;
          const strongOte = Boolean(matchingOte);
          // STRICT v47 RULE: A witness is ONLY confirmed (aligned) when its live price is INSIDE its matching OTE zone!
          const aligned = strongOte;
          const price = candles[candles.length - 1]?.close ?? 0;

          let verdictFa: string;
          if (strongOte && matchingOte) {
            const pct = Math.round(matchingOte.retracementPct);
            verdictFa =
              spec.relation === 'inverse'
                ? `معکوس در ${matchingOte.label} ${dirFa(matchingOte.direction)} (${pct}%) — گواه قوی ${moveFa(primaryDirection)}`
                : `در ناحیه ${matchingOte.label} ${dirFa(matchingOte.direction)} (${pct}%) — گواه قوی ${moveFa(primaryDirection)}`;
          } else if (chosenOte && !strongOte) {
            verdictFa = `در ${chosenOte.label} ${dirFa(chosenOte.direction)} (مخالف)`;
          } else if (matchingPending) {
            verdictFa =
              spec.relation === 'inverse'
                ? `معکوس هنوز به ${matchingPending.label} ${dirFa(matchingPending.direction)} نرسیده — گواه نیست`
                : `هنوز به ${matchingPending.label} ${dirFa(matchingPending.direction)} نرسیده — گواه نیست`;
          } else {
            verdictFa = `خارج از OTE (روند ${trendFa(analysis.trend)}) — گواه نیست`;
          }

          return {
            symbol: spec.symbol,
            ticker: spec.ticker,
            faName: spec.faName,
            role: spec.role,
            relation: spec.relation,
            trend: analysis.trend,
            price,
            ote: chosenOte,
            pendingOte: matchingPending,
            aligned,
            strongOte,
            verdictFa,
          };
        } catch {
          return null;
        }
      })
    );

    const witnesses = witnessResults.filter((w): w is WitnessChartSummary => w !== null);
    const alignedCount = witnesses.filter((w) => w.strongOte).length;

    return res.json({
      symbol,
      timeframe: tf,
      primaryDirection,
      primaryInOte,
      witnesses,
      alignedCount,
      totalCount: witnesses.length,
      updatedAt: Date.now(),
    } satisfies MarketConfluenceSnapshot);
  } catch (err) {
    console.error('[Confluence] Error:', err);
    return res.status(500).json({ error: 'خطا در بررسی هم‌ترازی جفت‌ارزها' });
  }
});

// GET sanitized Telegram & scanner configuration + last scan hits (never exposes raw token)
app.get('/api/telegram/config', async (_req, res) => {
  try {
    const staleMs = Math.max(60, telegramState.intervalSec) * 1000;
    const isStale = !telegramState.lastScanAt || Date.now() - telegramState.lastScanAt > staleMs;

    if (telegramState.lastHits.length === 0) {
      await runMarketOteScan({ sendAlerts: false });
    } else if (isStale && !telegramState.isScanning) {
      void runMarketOteScan({ sendAlerts: false });
    }
  } catch {
    // Serve latest known state if transient scan error occurs
  }

  res.setHeader('Cache-Control', 'no-store, no-cache, must-revalidate, proxy-revalidate');
  res.json({
    snapshotVersion: signalFeedStore.getSnapshotVersion(),
    config: getPublicTelegramConfig(),
    hits: telegramState.lastHits,
    signals: recentSignals,
  });
});

// POST save/update Telegram Bot Token, Chat ID, and scanner preferences
app.post('/api/telegram/config', (req, res) => {
  const body = (req.body ?? {}) as Record<string, unknown>;
  const wasConfigured = isTelegramConfigured();
  const wasAutoScan = telegramState.autoScanEnabled;

  if (typeof body.botToken === 'string' && body.botToken.trim().length > 0) {
    const candidate = body.botToken.trim();
    if (!TELEGRAM_TOKEN_RE.test(candidate)) {
      res.status(400).json({
        error: 'فرمت توکن ربات تلگرام صحیح نیست. مثال: 123456789:AAH...',
      });
      return;
    }
    telegramState.botToken = candidate;
  }

  if (typeof body.chatId === 'string' && body.chatId.trim().length > 0) {
    const candidateChat = body.chatId.trim();
    if (!TELEGRAM_CHAT_ID_RE.test(candidateChat)) {
      res.status(400).json({
        error: 'فرمت Chat ID صحیح نیست. عدد چت‌آیدی (مثلاً 123456789 یا -100...) یا @نام_کانال وارد کنید.',
      });
      return;
    }
    telegramState.chatId = candidateChat;
  }

  if (typeof body.intervalSec === 'number' && Number.isFinite(body.intervalSec)) {
    telegramState.intervalSec = Math.max(60, Math.min(3600, Math.round(body.intervalSec)));
  }

  if (Array.isArray(body.timeframes)) {
    const filtered = body.timeframes.filter(
      (tf): tf is TimeframeId => typeof tf === 'string' && VALID_INTERVALS.has(tf)
    );
    if (filtered.length > 0) {
      telegramState.timeframes = Array.from(new Set(filtered));
    }
  }

  if (body.marketScope === 'crypto' || body.marketScope === 'all') {
    telegramState.marketScope = body.marketScope;
  }

  if (typeof body.includeBos === 'boolean') {
    telegramState.includeBos = body.includeBos;
  }
  if (typeof body.includeChoch === 'boolean') {
    telegramState.includeChoch = body.includeChoch;
  }
  if (typeof body.sensitivity === 'string' && VALID_SENSITIVITIES.has(body.sensitivity as SensitivityMode)) {
    telegramState.sensitivity = body.sensitivity as SensitivityMode;
  }

  if (typeof body.autoScanEnabled === 'boolean') {
    if (body.autoScanEnabled && !isTelegramConfigured()) {
      res.status(400).json({
        error: 'برای فعال‌سازی اسکن خودکار تلگرام، ابتدا Bot Token و Chat ID معتبر وارد کنید.',
      });
      return;
    }
    telegramState.autoScanEnabled = body.autoScanEnabled;
  } else if (!wasConfigured && isTelegramConfigured()) {
    // Auto-start live 1-minute monitoring immediately as soon as Telegram credentials are configured
    telegramState.autoScanEnabled = true;
  }

  telegramState.lastTelegramError = null;
  signalFeedStore.updateScannerFilters(getCurrentScannerFilters());
  rescheduleAutoScan();

  // Trigger an immediate live scan when auto-monitoring activates (updates list only; no auto Telegram spam)
  if (telegramState.autoScanEnabled && isTelegramConfigured() && (!wasAutoScan || !wasConfigured)) {
    if (!telegramState.isScanning) {
      void runMarketOteScan({ sendAlerts: false });
    }
  }

  res.json({
    ok: true,
    snapshotVersion: signalFeedStore.getSnapshotVersion(),
    config: getPublicTelegramConfig(),
  });
});

// DELETE clear Telegram credentials from server memory and disable auto-scan
app.delete('/api/telegram/config', (_req, res) => {
  telegramState.botToken = '';
  telegramState.chatId = '';
  telegramState.autoScanEnabled = false;
  telegramState.lastTelegramError = null;
  rescheduleAutoScan();
  res.json({
    ok: true,
    config: getPublicTelegramConfig(),
  });
});

// POST send a real test message to Telegram to verify Bot Token & Chat ID
app.post('/api/telegram/test', async (req, res) => {
  const body = (req.body ?? {}) as Record<string, unknown>;
  const token =
    typeof body.botToken === 'string' && body.botToken.trim().length > 0
      ? body.botToken.trim()
      : telegramState.botToken;
  const chatId =
    typeof body.chatId === 'string' && body.chatId.trim().length > 0
      ? body.chatId.trim()
      : telegramState.chatId;

  if (!token || !chatId) {
    res.status(400).json({
      error: 'لطفاً ابتدا توکن ربات تلگرام (Bot Token) و چت‌آیدی (Chat ID) را وارد کنید.',
    });
    return;
  }

  const testHtml = [
    `<b>✅ رصد لایو Structura به تلگرام متصل شد</b>`,
    ``,
    `اسکنر سراسری <b>OTE</b> اکنون به‌صورت لایو تمام کوین‌ها، سهام، طلا و فارکس را در تمام تایم‌فریم‌ها (5m تا 1D) رصد می‌کند و هر موقعیت <b>OTE BOS</b> یا <b>OTE CH</b> را تک‌به‌تک ارسال خواهد کرد.`,
  ].join('\n');

  const result = await sendTelegramMessage(
    token,
    chatId,
    testHtml,
    buildConfirmRejectKeyboard('test')
  );
  if (!result.ok) {
    telegramState.lastTelegramError = result.error;
    res.status(400).json({ error: result.error, config: getPublicTelegramConfig() });
    return;
  }

  // Persist verified credentials in server memory and immediately activate live monitoring
  if (TELEGRAM_TOKEN_RE.test(token)) telegramState.botToken = token;
  if (TELEGRAM_CHAT_ID_RE.test(chatId)) telegramState.chatId = chatId;
  if (body.autoScanEnabled !== false) {
    telegramState.autoScanEnabled = true;
  }
  telegramState.lastTelegramError = null;
  telegramState.sentCount++;
  rescheduleAutoScan();

  if (telegramState.autoScanEnabled && isTelegramConfigured() && !telegramState.isScanning) {
    void runMarketOteScan({ sendAlerts: false });
  }

  res.json({
    ok: true,
    message: 'پیام تست ارسال شد. اعلان خودکار به ذخیره‌سازی پایدار سرور و فعال بودن اسکن نیاز دارد.',
    config: getPublicTelegramConfig(),
  });
});

// POST trigger an immediate market-wide OTE scan across all selected coins & timeframes
app.post('/api/ote-scanner/scan', async (req, res) => {
  const body = (req.body ?? {}) as Record<string, unknown>;
  // Never auto-send Telegram messages on scan unless explicitly requested
  const sendAlerts = body.sendAlerts === true;
  try {
    const result = await runMarketOteScan({ sendAlerts });
    res.json({
      ok: true,
      ...result,
      signals: recentSignals,
      config: getPublicTelegramConfig(),
    });
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'خطا در اجرای اسکنر OTE';
    res.status(500).json({ error: msg, config: getPublicTelegramConfig() });
  }
});

// POST manually send one specific OTE hit card + PNG chart screenshot to Telegram
// Supports optional { confirmed: true, registerJournal: true, journalEntryId: "...", note: "...", source: "ios"|"web" }
// Confirmation, journal registration, and Telegram delivery are tracked & reported INDEPENDENTLY
// so a Telegram failure NEVER rolls back or hides a confirmed / journal-registered trade.
app.post('/api/ote-scanner/notify-hit', async (req, res) => {
  const body = (req.body ?? {}) as Record<string, unknown>;
  const rawHitId =
    typeof body.hitId === 'string' && body.hitId.trim()
      ? body.hitId.trim()
      : typeof body.id === 'string' && body.id.trim()
        ? body.id.trim()
        : typeof body.stableZoneId === 'string' && body.stableZoneId.trim()
          ? body.stableZoneId.trim()
          : '';
  let hitId = rawHitId;
  if (rawHitId) {
    try {
      hitId = decodeURIComponent(rawHitId);
    } catch {
      hitId = rawHitId;
    }
  }
  const confirmed = body.confirmed === true;
  const registerJournal = body.registerJournal === true;
  const journalEntryId =
    typeof body.journalEntryId === 'string' && body.journalEntryId.trim()
      ? body.journalEntryId.trim().slice(0, 120)
      : undefined;
  const note =
    typeof body.note === 'string' && body.note.trim().length > 0
      ? body.note.trim().slice(0, 300)
      : '';
  const sourceRaw = typeof body.source === 'string' ? body.source.trim().toLowerCase() : '';
  const decisionSource: FeedDecisionSource =
    sourceRaw === 'web' || sourceRaw === 'telegram' || sourceRaw === 'api' ? sourceRaw : 'ios';

  if (!hitId) {
    res.status(400).json({ ok: false, error: 'شناسه موقعیت مشخص نشده است.' });
    return;
  }
  if (telegramState.lastHits.length === 0) {
    try {
      await runMarketOteScan({ sendAlerts: false });
    } catch {
      // Proceed to lookup below
    }
  }
  const hit = telegramState.lastHits.find((h) => h.id === hitId || h.dedupeKey === hitId);
  if (!hit) {
    res.status(404).json({ ok: false, error: 'این موقعیت در آخرین اسکن یافت نشد. لطفاً دوباره اسکن کنید.' });
    return;
  }

  const sentLvl = hit.touchLevel ?? 1;
  const nowMs = Date.now();

  // Step 1: Commit confirmation & journal registration + freeze snapshot BEFORE attempting Telegram delivery
  let frozenSnapshot: SignalAnalysisResponse | null = findConfirmedSnapshot(hit.id, hit.dedupeKey);
  if (confirmed || registerJournal) {
    const decisionMutation = confirmed
      ? signalFeedStore.setDecision({
          idOrZoneId: hit.dedupeKey,
          decision: 'confirm',
          note: note || null,
          source: decisionSource,
          nowMs,
          registerJournal,
          journalEntryId,
          journalNote: note || null,
        })
      : signalFeedStore.registerJournal({
          idOrZoneId: hit.dedupeKey,
          journalEntryId,
          note: note || null,
          source: decisionSource,
          nowMs,
        });

    if (!decisionMutation.ok) {
      res.status(decisionMutation.statusCode).json({
        ok: false,
        code: decisionMutation.code,
        error: decisionMutation.error,
      });
      return;
    }

    const decisionRecord = {
      decision: 'confirm' as const,
      at: nowMs,
      note: note || undefined,
      source: decisionSource === 'web' ? ('api' as const) : decisionSource,
    };
    telegramDecisions.set(hit.id, decisionRecord);
    telegramDecisions.set(hit.dedupeKey, decisionRecord);
    telegramDecisions.set(buildHitActionKey(hit, sentLvl), decisionRecord);

    if (!frozenSnapshot) {
      try {
        frozenSnapshot = await captureAndFreezeConfirmedSnapshot(hit, decisionRecord);
      } catch {
        // Non-fatal
      }
    }
  }

  // Step 2: Independently attempt Telegram delivery
  let tgResult: { ok: true } | { ok: false; error: string; fatal?: boolean };
  if (!isTelegramConfigured()) {
    tgResult = { ok: false, error: 'ابتدا Bot Token و Chat ID تلگرام را ثبت کنید.' };
  } else {
    let captionHtml = formatSingleHitTelegramHtml(hit);
    if (confirmed || registerJournal) {
      captionHtml = `<b>✅ تأیید شده</b>\n${captionHtml}`;
    }
    if (note) {
      captionHtml = `${captionHtml}\n<b>📝 یادداشت:</b> ${escapeHtml(note)}`;
    }
    const inlineKeyboard = buildConfirmRejectKeyboard(buildHitActionKey(hit, sentLvl));

    try {
      const symDef = SYMBOL_MAP[hit.symbol];
      const candles = symDef ? await fetchScannerCandles(symDef, hit.timeframe) : [];
      const analysis =
        candles.length >= 40
          ? analyzeMarketStructure(candles, hit.timeframe, telegramState.sensitivity)
          : null;
      const strictMatch = analysis
        ? matchOteZoneStrictly(hit.symbol, hit.timeframe, analysis.oteZones, hit.dedupeKey)
        : {
            zone: null,
            matchStatus: 'unavailable' as const,
            unavailableReason: 'insufficient_candle_data',
          };
      const matchedZone = strictMatch.zone;

      if (symDef && analysis && matchedZone) {
        const pngBuffer = renderOteChartPng({
          candles,
          analysis,
          zone: matchedZone,
          symDef,
          timeframe: hit.timeframe,
          touchLevel: sentLvl,
          retracementPct: hit.retracementPct,
        });
        const safeName = `${hit.symbol.replace(/[^A-Za-z0-9_-]/g, '')}_${hit.timeframe}_L${sentLvl}.png`;
        tgResult = await sendTelegramPhoto(
          telegramState.botToken,
          telegramState.chatId,
          pngBuffer,
          captionHtml,
          safeName,
          inlineKeyboard
        );
      } else {
        tgResult = await sendTelegramMessage(
          telegramState.botToken,
          telegramState.chatId,
          captionHtml,
          inlineKeyboard
        );
      }
    } catch {
      tgResult = await sendTelegramMessage(
        telegramState.botToken,
        telegramState.chatId,
        captionHtml,
        inlineKeyboard
      );
    }
  }

  if (tgResult.ok) {
    const prevLvl = notifiedOteLevelMap.get(hit.dedupeKey) ?? 0;
    notifiedOteLevelMap.set(hit.dedupeKey, Math.max(prevLvl, sentLvl));
    saveNotifiedOteCache();
    hit.notifiedTelegram = true;
    telegramState.sentCount++;
    telegramState.lastTelegramError = null;
    recordTelegramSignal(hit, sentLvl);
    signalFeedStore.recordTelegramDelivery({
      idOrZoneId: hit.dedupeKey,
      sent: true,
      notifiedLevel: sentLvl,
      nowMs: Date.now(),
    });
  } else {
    telegramState.lastTelegramError = tgResult.error;
    signalFeedStore.recordTelegramDelivery({
      idOrZoneId: hit.dedupeKey,
      sent: false,
      error: tgResult.error,
      nowMs: Date.now(),
    });
  }

  const latestSnap = signalFeedStore.getSnapshot();
  const updatedItem = latestSnap.items.find((i) => i.stableZoneId === hit.dedupeKey) ?? null;

  // If Telegram failed on a pure manual send (no confirm/journal requested), preserve HTTP 400
  // while still returning separated confirmation/journal/telegram statuses.
  if (!tgResult.ok && !confirmed && !registerJournal) {
    res.status(400).json({
      ok: false,
      error: tgResult.error,
      snapshotVersion: latestSnap.snapshotVersion,
      contentHash: latestSnap.contentHash,
      confirmation: updatedItem?.confirmation ?? null,
      journal: updatedItem?.journal ?? null,
      telegram: updatedItem?.telegram ?? {
        sent: false,
        status: 'failed',
        sentAtMs: null,
        lastError: tgResult.error,
        notifiedLevel: 0,
      },
      config: getPublicTelegramConfig(),
    });
    return;
  }

  res.json({
    ok: true,
    partialFailure: !tgResult.ok,
    telegramError: tgResult.ok ? null : tgResult.error,
    snapshotVersion: latestSnap.snapshotVersion,
    contentHash: latestSnap.contentHash,
    hit,
    confirmed: confirmed || registerJournal,
    note: note || null,
    stableZoneId: hit.dedupeKey,
    analysisUrl: `/api/v1/signals/${encodeURIComponent(hit.id)}/analysis`,
    hasConfirmedSnapshot: Boolean(frozenSnapshot),
    confirmation: updatedItem?.confirmation ?? null,
    journal: updatedItem?.journal ?? null,
    telegram: updatedItem?.telegram ?? {
      sent: tgResult.ok,
      status: tgResult.ok ? 'sent' : 'failed',
      sentAtMs: tgResult.ok ? Date.now() : null,
      lastError: tgResult.ok ? null : tgResult.error,
      notifiedLevel: tgResult.ok ? sentLvl : 0,
    },
    signals: recentSignals,
    config: getPublicTelegramConfig(),
  });
});

// POST clear deduplication history so previously notified OTEs can alert again
app.post('/api/ote-scanner/clear-history', (_req, res) => {
  notifiedOteLevelMap.clear();
  saveNotifiedOteCache();
  for (const hit of telegramState.lastHits) {
    hit.notifiedTelegram = false;
  }
  res.json({
    ok: true,
    hits: telegramState.lastHits,
    config: getPublicTelegramConfig(),
  });
});

// POST optional Telegram webhook receiver for inline keyboard Confirm / Reject callbacks
app.post('/api/telegram/webhook', async (req, res) => {
  const body = (req.body ?? {}) as { callback_query?: TelegramCallbackQueryPayload };
  if (body.callback_query && isTelegramConfigured()) {
    void handleTelegramCallbackQuery(telegramState.botToken, body.callback_query);
  }
  res.json({ ok: true });
});

// ==================== MOBILE / iOS (XCODE) SIGNAL SYNC API ====================

function findMobileDecision(hit: OteScanHit) {
  const persisted = signalFeedStore.getSignalState(hit.dedupeKey);
  if (persisted && (persisted.decision === 'confirm' || persisted.decision === 'reject')) {
    return {
      decision: persisted.decision,
      at: persisted.decidedAtMs ?? persisted.updatedAtMs,
      note: persisted.decisionNote ?? undefined,
      source:
        persisted.decisionSource === 'web'
          ? ('api' as const)
          : (persisted.decisionSource ?? ('ios' as const)),
    };
  }
  const lvl = hit.touchLevel ?? 1;
  const actionKey = buildHitActionKey(hit, lvl);
  return (
    telegramDecisions.get(hit.id) ??
    telegramDecisions.get(hit.dedupeKey) ??
    telegramDecisions.get(actionKey) ??
    null
  );
}

function buildDecisionOverlayForHit(hit: OteScanHit): DecisionOverlay {
  const snapItem = signalFeedStore
    .getSnapshot()
    .items.find((i) => i.stableZoneId === hit.dedupeKey || i.id === hit.id);
  if (snapItem) {
    return {
      decision: snapItem.confirmation.decision,
      decisionNote: snapItem.confirmation.note,
      decisionSource: snapItem.confirmation.source,
      confirmedAtMs:
        snapItem.confirmation.decision === 'confirm' ? snapItem.confirmation.decidedAtMs : null,
    };
  }
  const dec = findMobileDecision(hit);
  return {
    decision: dec ? dec.decision : 'pending',
    decisionNote: dec?.note ?? null,
    decisionSource: dec?.source ?? null,
    confirmedAtMs: dec?.decision === 'confirm' ? dec.at : null,
  };
}

function schedulePostScanAnalysisPrewarm(
  contexts: ReadonlyArray<{
    hit: OteScanHit;
    candles: CandleRecord[];
    analysis: StructureAnalysisResult;
    zone: OteZone;
    symDef: SymbolDefinition;
  }>,
  scanFinishedAt: number
): Promise<void> {
  if (contexts.length === 0) return Promise.resolve();
  return signalAnalysisCache
    .schedulePrewarm(
      contexts,
      (ctx) => buildAnalysisCacheKey(ctx.hit.dedupeKey, 'auto'),
      async (ctx) => {
        // Reuse the exact scan candles & analysis (zero duplicate primary fetches),
        // still enforcing strict stableZoneId match & full-signal framing.
        const payload = await buildLiveSignalAnalysis(ctx.hit, {
          asConfirmedSnapshot: false,
          preloaded: {
            candles: ctx.candles,
            analysis: ctx.analysis,
            zone: ctx.zone,
          },
          throwOnUpstreamFailure: false,
        });
        if (payload.signal.status !== 'available' || !payload.signal.geometry) {
          return null;
        }
        return {
          cacheKey: buildAnalysisCacheKey(ctx.hit.dedupeKey, 'auto'),
          stableZoneId: ctx.hit.dedupeKey,
          signalId: ctx.hit.id,
          zoom: 'auto',
          minBars: null,
          computedAtMs: payload.analyzedAtMs,
          scanAtMs: scanFinishedAt,
          origin: 'prewarm',
          payload,
        };
      }
    )
    .then(() => undefined)
    .catch(() => undefined);
}

async function buildLiveSignalAnalysis(
  hit: OteScanHit,
  opts?: {
    decisionRecord?: {
      decision: 'confirm' | 'reject';
      at: number;
      note?: string;
      source?: 'telegram' | 'ios' | 'api';
    } | null;
    asConfirmedSnapshot?: boolean;
    confirmedAtMs?: number | null;
    framing?: ChartFramingOptions;
    preloaded?: {
      candles: CandleRecord[];
      analysis: StructureAnalysisResult;
      zone: OteZone;
    };
    throwOnUpstreamFailure?: boolean;
  }
): Promise<SignalAnalysisResponse> {
  const symDef = SYMBOL_MAP[hit.symbol] ?? null;
  const dec = opts?.decisionRecord !== undefined ? opts.decisionRecord : findMobileDecision(hit);
  const asFrozen = Boolean(opts?.asConfirmedSnapshot);
  const nowMs = Date.now();
  const confirmedAtMs = asFrozen
    ? (opts?.confirmedAtMs ?? dec?.at ?? nowMs)
    : dec?.decision === 'confirm'
      ? dec.at
      : null;

  const rel = getRelatedPairInfo(hit.symbol);
  const witnessDef = rel ? (SYMBOL_MAP[rel.relatedId] ?? null) : null;

  // Run primary & witness candle loading/structure analysis in PARALLEL to cut cold latency ~2x
  const primaryTask = (async () => {
    if (!symDef) {
      return {
        primaryGeometry: null as ReturnType<typeof buildChartAnalysisGeometry>,
        zoneMatchStatus: 'unavailable' as 'exact' | 'origin_extended' | 'unavailable',
        primaryUnavailableReason: 'symbol_not_in_catalog' as string | null,
        upstreamError: false,
      };
    }
    const resolved = await resolveSignalChartContext(hit, symDef, opts?.framing, opts?.preloaded);
    if (resolved.ok) {
      const geom = buildChartAnalysisGeometry({
        candles: resolved.candles,
        analysis: resolved.analysis,
        zone: resolved.zone,
        symDef,
        timeframe: hit.timeframe,
        touchLevel: hit.touchLevel ?? null,
        retracementPct: hit.retracementPct,
        touchType: hit.touchType,
        framing: opts?.framing,
      });
      if (!geom) {
        return {
          primaryGeometry: null,
          zoneMatchStatus: 'unavailable' as const,
          primaryUnavailableReason: 'geometry_build_failed',
          upstreamError: false,
        };
      }
      return {
        primaryGeometry: geom,
        zoneMatchStatus: resolved.matchStatus as 'exact' | 'origin_extended',
        primaryUnavailableReason: null,
        upstreamError: false,
      };
    }
    return {
      primaryGeometry: null,
      zoneMatchStatus: 'unavailable' as const,
      primaryUnavailableReason: resolved.reason,
      upstreamError: Boolean(resolved.upstreamError),
    };
  })();

  const witnessTask = (async () => {
    let witnessCandles: CandleRecord[] | null = null;
    let witnessAnalysis: StructureAnalysisResult | null = null;
    if (rel && witnessDef) {
      try {
        const fetched = await fetchScannerCandles(witnessDef, hit.timeframe);
        if (fetched.length >= 40) {
          witnessCandles = fetched;
          witnessAnalysis = analyzeMarketStructure(
            fetched,
            hit.timeframe,
            telegramState.sensitivity
          );
        }
      } catch {
        witnessCandles = null;
        witnessAnalysis = null;
      }
    }
    return { witnessCandles, witnessAnalysis };
  })();

  const [primaryRes, witnessRes] = await Promise.all([primaryTask, witnessTask]);

  if (primaryRes.upstreamError && opts?.throwOnUpstreamFailure) {
    throw new AnalysisUpstreamError(
      primaryRes.primaryUnavailableReason ?? 'upstream_fetch_failed',
      'Upstream market data temporarily unavailable.'
    );
  }

  const witness = buildWitnessPairAnalysis({
    primaryDirection: hit.direction,
    timeframe: hit.timeframe,
    relation: rel ? rel.relation : null,
    witnessDef,
    witnessCandles: witnessRes.witnessCandles,
    witnessAnalysis: witnessRes.witnessAnalysis,
    expectedPairOteLabel: hit.confluence?.pairOteLabel ?? null,
  });

  const analyzedAtMs = asFrozen ? (confirmedAtMs ?? nowMs) : Date.now();
  const signalStrategy = buildSignalStrategyInfo(hit.kind, hit.scope);
  const signalReason = buildSignalReasonInfo({
    kind: hit.kind,
    scope: hit.scope,
    direction: hit.direction,
    triggerBreak: primaryRes.primaryGeometry?.triggerBreak ?? null,
    touchType: primaryRes.primaryGeometry?.liveCandle.touchType ?? hit.touchType ?? null,
    touchLevel: primaryRes.primaryGeometry?.liveCandle.touchLevel ?? hit.touchLevel ?? null,
    retracementPct:
      primaryRes.primaryGeometry?.liveCandle.retracementPct ?? hit.retracementPct ?? null,
    comparison: primaryRes.primaryGeometry?.powerComparison ?? hit.comparison ?? null,
    confluence: hit.confluence ?? null,
  });

  return {
    ok: true,
    schemaVersion: SIGNAL_ANALYSIS_SCHEMA_VERSION,
    timestampUnit: TIMESTAMP_UNIT,
    metadataTimestampUnit: METADATA_TIMESTAMP_UNIT,
    source: asFrozen ? 'confirmed_snapshot' : 'live',
    isFrozenSnapshot: asFrozen,
    analyzedAtMs,
    detectedAtMs: Number.isFinite(hit.detectedAt) ? hit.detectedAt : null,
    confirmedAtMs,
    decision: dec ? dec.decision : 'pending',
    decisionNote: dec?.note ?? null,
    decisionSource: dec?.source ?? null,
    signal: {
      signalId: hit.id,
      stableZoneId: hit.dedupeKey,
      symbol: hit.symbol,
      ticker: hit.ticker,
      faName: hit.faName,
      category: hit.category,
      timeframe: hit.timeframe,
      tfLabel: hit.tfLabel,
      direction: hit.direction,
      structureKind: hit.kind,
      structureScope: hit.scope,
      label: hit.label,
      strategy: signalStrategy,
      signalReason,
      sensitivity: telegramState.sensitivity,
      precision: symDef?.precision ?? 2,
      minMove: symDef?.minMove ?? 0.01,
      status: primaryRes.primaryGeometry ? 'available' : 'unavailable',
      zoneMatchStatus: primaryRes.zoneMatchStatus,
      unavailableReason: primaryRes.primaryGeometry ? null : primaryRes.primaryUnavailableReason,
      confluenceSummary: hit.confluence ?? null,
      geometry: primaryRes.primaryGeometry,
    },
    witness,
  };
}

async function captureAndFreezeConfirmedSnapshot(
  hit: OteScanHit,
  decisionRecord: {
    decision: 'confirm' | 'reject';
    at: number;
    note?: string;
    source?: 'telegram' | 'ios' | 'api';
  }
): Promise<SignalAnalysisResponse> {
  const existing = findConfirmedSnapshot(hit.id, hit.dedupeKey);
  if (existing) return existing;

  const built = await buildLiveSignalAnalysis(hit, {
    decisionRecord,
    asConfirmedSnapshot: true,
    confirmedAtMs: decisionRecord.at,
  });
  return saveImmutableConfirmedSnapshot(built);
}

function serializeFeedItemAsMobileSignal(item: FeedSignalItem) {
  return {
    orderIndex: item.orderIndex,
    id: item.id,
    dedupeKey: item.dedupeKey,
    stableZoneId: item.stableZoneId,
    symbol: item.symbol,
    ticker: item.ticker,
    faName: item.faName,
    category: item.category,
    timeframe: item.timeframe,
    tfLabel: item.tfLabel,
    kind: item.kind,
    scope: item.scope,
    label: item.label,
    strategy: item.strategy,
    signalReason: item.signalReason,
    direction: item.direction,
    price: item.price,
    priceFormatted: item.priceFormatted,
    waveStartTime: item.waveStartTime,
    waveEndTime: item.waveEndTime,
    waveStartPrice: item.waveStartPrice,
    waveEndPrice: item.waveEndPrice,
    fib618: item.fib618,
    fib705: item.fib705,
    fib786: item.fib786,
    zoneLow: item.zoneLow,
    zoneHigh: item.zoneHigh,
    retracementPct: item.retracementPct,
    touchLevel: item.touchLevel,
    touchLevelLabel: item.touchLevelLabel,
    impulsePower: item.impulsePower,
    pullbackPower: item.pullbackPower,
    powerRatio: item.powerRatio,
    grade: item.grade,
    score: item.score,
    confluence: item.confluence,
    detectedAt: item.detectedAtMs,
    decision: item.decision,
    decidedAt: item.decidedAt,
    decisionNote: item.decisionNote,
    decisionSource: item.decisionSource,
    notifiedTelegram: item.notifiedTelegram,
    hasConfirmedSnapshot: item.hasConfirmedSnapshot,
    confirmation: item.confirmation,
    journal: item.journal,
    telegram: item.telegram,
    klinesUrl: item.klinesUrl,
    analysisUrl: item.analysisUrl,
    chartImageUrl: item.chartImageUrl,
    decisionUrl: item.decisionUrl,
    journalUrl: item.journalUrl,
  };
}

// Health check for iOS / external connectivity tests (never exposes secrets)
app.get(['/api/health', '/health'], (_req, res) => {
  const snap = signalFeedStore.getSnapshot();
  res.json({
    ok: true,
    service: 'structura',
    feedSchemaVersion: SIGNAL_FEED_SCHEMA_VERSION,
    analysisSchemaVersion: SIGNAL_ANALYSIS_SCHEMA_VERSION,
    snapshotVersion: snap.snapshotVersion,
    contentHash: snap.contentHash,
    updatedAt: snap.updatedAtMs,
    lastScanAt: snap.lastScanAtMs,
    activeSignals: snap.items.length,
    confirmedSnapshots: confirmedAnalysisSnapshots.size,
    endpoints: [
      'GET /api/v1/signals/feed',
      'GET /api/signals/feed',
      'GET /signals/feed',
      'GET /api/signals',
      'GET /signals',
      'GET /api/signals/:id',
      'GET /signals/:id',
      'GET /api/v1/signals/:id/analysis',
      'GET /api/signals/:id/analysis',
      'GET /signals/:id/analysis',
      'POST /api/v1/signals/:id/decision',
      'POST /api/signals/:id/decision',
      'POST /signals/:id/decision',
      'POST /api/v1/signals/:id/journal',
      'POST /api/signals/:id/journal',
      'POST /signals/:id/journal',
      'GET /api/v1/signals/:id/chart.png',
      'GET /api/signals/:id/chart.png',
      'GET /signals/:id/chart.png',
    ],
  });
});

// GET /api/v1/signals/feed (plus /api/signals/feed & /signals/feed aliases)
// Single atomic source of truth for BOTH the Structura Web UI and iOS app.
// Registered BEFORE /api/signals/:id so "feed" is never captured as :id.
app.get(
  ['/api/v1/signals/feed', '/api/signals/feed', '/signals/feed'],
  async (req, res) => {
    try {
      const forceRefresh = req.query.refresh === '1' || req.query.refresh === 'true';
      const staleMs = Math.max(60, telegramState.intervalSec) * 1000;
      const isStale = !telegramState.lastScanAt || Date.now() - telegramState.lastScanAt > staleMs;

      if (forceRefresh || telegramState.lastScanAt === null) {
        await runMarketOteScan({ sendAlerts: false });
      } else if (isStale && !telegramState.isScanning) {
        // Refresh asynchronously in background while returning current atomic snapshot immediately
        void runMarketOteScan({ sendAlerts: false });
      }

      const rawSince = req.query.sinceVersion;
      let sinceVersion: number | null = null;
      if (typeof rawSince === 'string' && /^\d+$/.test(rawSince.trim())) {
        const parsed = Number(rawSince.trim());
        if (Number.isSafeInteger(parsed) && parsed >= 0) {
          sinceVersion = parsed;
        }
      }

      const queryFilters = normalizeFeedQueryFilters(req.query as Record<string, unknown>);
      const payload = signalFeedStore.buildFeedResponse({
        queryFilters,
        sinceVersion,
        isScanning: telegramState.isScanning,
        telegramConfigured: isTelegramConfigured(),
      });

      res.setHeader('Cache-Control', 'no-store, no-cache, must-revalidate, proxy-revalidate');
      res.setHeader('ETag', payload.etag);
      res.setHeader('X-Snapshot-Version', String(payload.snapshotVersion));

      const ifNoneMatch = typeof req.headers['if-none-match'] === 'string' ? req.headers['if-none-match'].trim() : '';
      if (!forceRefresh && ifNoneMatch && ifNoneMatch === payload.etag) {
        res.status(304).end();
        return;
      }

      res.json({ ...payload, scanCoverage: lastScanCoverage });
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'Failed to load signal feed';
      res.status(500).json({ ok: false, error: msg });
    }
  }
);

// GET /api/signals (and /signals alias)?status=all|pending|confirm|reject&refresh=1
// Backward-compatible REST feed backed by the EXACT SAME atomic snapshot as /api/v1/signals/feed.
app.get(['/api/signals', '/signals'], async (req, res) => {
  try {
    const forceRefresh = req.query.refresh === '1' || req.query.refresh === 'true';
    const staleMs = Math.max(90, telegramState.intervalSec) * 1000;
    const isStale = !telegramState.lastScanAt || Date.now() - telegramState.lastScanAt > staleMs;

    if (forceRefresh || telegramState.lastScanAt === null) {
      await runMarketOteScan({ sendAlerts: false });
    } else if (isStale && !telegramState.isScanning) {
      void runMarketOteScan({ sendAlerts: false });
    }

    const queryFilters = normalizeFeedQueryFilters(req.query as Record<string, unknown>);
    const feed = signalFeedStore.buildFeedResponse({
      queryFilters,
      isScanning: telegramState.isScanning,
      telegramConfigured: isTelegramConfigured(),
    });
    const signals = (feed.items ?? []).map(serializeFeedItemAsMobileSignal);

    res.setHeader('Cache-Control', 'no-store, no-cache, must-revalidate, proxy-revalidate');
    res.setHeader('ETag', feed.etag);
    res.setHeader('X-Snapshot-Version', String(feed.snapshotVersion));
    res.json({
      ok: true,
      schemaVersion: feed.schemaVersion,
      snapshotVersion: feed.snapshotVersion,
      contentHash: feed.contentHash,
      updatedAt: feed.updatedAtMs,
      isEmpty: signals.length === 0,
      count: signals.length,
      totalActiveCount: feed.totalActiveCount,
      statusCounts: feed.statusCounts,
      signals,
    });
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'Failed to load signals';
    res.status(500).json({ ok: false, error: msg });
  }
});

// GET /api/signals/:id (and /signals/:id alias) — Exact-identity single signal detail lookup
app.get(['/api/signals/:id', '/signals/:id'], async (req, res) => {
  try {
    const id = decodeURIComponent(String(req.params.id ?? '').trim());
    if (telegramState.lastScanAt === null) {
      await runMarketOteScan({ sendAlerts: false });
    }
    const snap = signalFeedStore.getSnapshot();
    const item = snap.items.find(
      (i) => i.id === id || i.stableZoneId === id || i.dedupeKey === id
    );
    if (!item) {
      res.status(404).json({ ok: false, error: 'Signal not found in active OTE list.' });
      return;
    }
    res.setHeader('Cache-Control', 'no-store, no-cache, must-revalidate, proxy-revalidate');
    res.setHeader('X-Snapshot-Version', String(snap.snapshotVersion));
    res.json({
      ok: true,
      snapshotVersion: snap.snapshotVersion,
      signal: serializeFeedItemAsMobileSignal(item),
    });
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'Failed to load signal';
    res.status(500).json({ ok: false, error: msg });
  }
});

// GET /api/v1/signals/:id/analysis (plus /api/signals/:id/analysis & /signals/:id/analysis aliases)
// Versioned, structured chart analysis payload matching renderOteChartPng 1:1 (primary + witness).
// Query: ?mode=auto|snapshot|live&zoom=auto|out&bars=65..2500
// Uses post-scan prewarmed cache, single-flight coalescing, bounded concurrency, and explicit freshness timestamps.
app.get(
  ['/api/v1/signals/:id/analysis', '/api/signals/:id/analysis', '/signals/:id/analysis'],
  async (req, res) => {
    try {
      const id = decodeURIComponent(String(req.params.id ?? '').trim());
      if (!id) {
        res.status(400).json({ ok: false, error: 'Signal id is required.' });
        return;
      }

      const rawMode = String(req.query.mode ?? 'auto').trim().toLowerCase();
      const mode: 'auto' | 'snapshot' | 'live' =
        rawMode === 'snapshot' || rawMode === 'live' ? rawMode : 'auto';

      const parsedFraming = parseChartQueryParams(req.query as Record<string, unknown>);
      if (!parsedFraming.ok) {
        res.status(400).json({ ok: false, error: parsedFraming.error });
        return;
      }
      const hasCustomFraming =
        parsedFraming.zoom !== 'auto' || parsedFraming.bars !== undefined;
      const framingOpts: ChartFramingOptions | undefined = hasCustomFraming
        ? { zoom: parsedFraming.zoom, minBars: parsedFraming.bars }
        : undefined;

      res.setHeader('Cache-Control', 'no-store, no-cache, must-revalidate, proxy-revalidate');

      const sendFrozenSnapshot = (snap: SignalAnalysisResponse) => {
        const nowMs = Date.now();
        const ageMs = Math.max(0, nowMs - snap.analyzedAtMs);
        const strategy =
          snap.signal.strategy ??
          buildSignalStrategyInfo(snap.signal.structureKind, snap.signal.structureScope);
        const signalReason =
          snap.signal.signalReason ??
          buildSignalReasonInfo({
            kind: snap.signal.structureKind,
            scope: snap.signal.structureScope,
            direction: snap.signal.direction,
            triggerBreak: snap.signal.geometry?.triggerBreak ?? null,
            touchType: snap.signal.geometry?.liveCandle.touchType ?? null,
            touchLevel: snap.signal.geometry?.liveCandle.touchLevel ?? null,
            retracementPct: snap.signal.geometry?.liveCandle.retracementPct ?? null,
            comparison: snap.signal.geometry?.powerComparison ?? null,
            confluence: snap.signal.confluenceSummary ?? null,
          });
        res.setHeader('X-Analysis-Cache', 'confirmed-snapshot');
        res.setHeader('X-Analysis-Computed-At', String(snap.analyzedAtMs));
        res.setHeader('X-Analysis-Age-Ms', String(ageMs));
        res.json({
          ...snap,
          signal: {
            ...snap.signal,
            strategy,
            signalReason,
          },
          freshness: {
            cacheState: 'confirmed_snapshot' as const,
            isFromCache: true,
            isStale: false,
            computedAtMs: snap.analyzedAtMs,
            ageMs,
            maxFreshAgeMs: signalAnalysisCache.maxFreshAgeMs,
            scanAtMs: null,
            fallbackReason: null,
          },
        });
      };

      const frozen = findConfirmedSnapshot(id);
      if (mode === 'snapshot') {
        if (!frozen) {
          res.status(404).json({
            ok: false,
            error: 'No confirmed analysis snapshot exists for this signal.',
          });
          return;
        }
        sendFrozenSnapshot(frozen);
        return;
      }

      if (mode === 'auto' && frozen && !hasCustomFraming) {
        sendFrozenSnapshot(frozen);
        return;
      }

      if (telegramState.lastHits.length === 0) {
        await runMarketOteScan({ sendAlerts: false });
      }
      const hit = telegramState.lastHits.find((h) => h.id === id || h.dedupeKey === id) ?? null;

      if (!hit) {
        if (frozen) {
          sendFrozenSnapshot(frozen);
          return;
        }
        res.status(404).json({
          ok: false,
          error:
            mode === 'live'
              ? 'Signal is no longer in the active OTE list for live calculation.'
              : 'Signal not found in active OTE list or confirmed snapshots.',
        });
        return;
      }

      if (mode === 'auto' && !hasCustomFraming) {
        const frozenByHit = findConfirmedSnapshot(hit.id, hit.dedupeKey);
        if (frozenByHit) {
          sendFrozenSnapshot(frozenByHit);
          return;
        }
      }

      const cacheKey = buildAnalysisCacheKey(hit.dedupeKey, parsedFraming.zoom, parsedFraming.bars);
      const decisionOverlay = buildDecisionOverlayForHit(hit);

      const computeLiveEntry = async (): Promise<AnalysisCacheEntry> => {
        const payload = await buildLiveSignalAnalysis(hit, {
          asConfirmedSnapshot: false,
          framing: framingOpts,
          throwOnUpstreamFailure: true,
        });
        return {
          cacheKey,
          stableZoneId: hit.dedupeKey,
          signalId: hit.id,
          zoom: parsedFraming.zoom,
          minBars: parsedFraming.bars ?? null,
          computedAtMs: payload.analyzedAtMs,
          scanAtMs: telegramState.lastScanAt,
          origin: 'live',
          payload,
        };
      };

      // Fast path for mode=auto: serve fresh prewarmed/warm cache immediately with exact timestamp
      if (mode === 'auto') {
        const nowMs = Date.now();
        const lookup = signalAnalysisCache.lookup(cacheKey, nowMs, telegramState.lastScanAt);
        if (lookup.hit && lookup.entry) {
          signalAnalysisCache.recordHit();
          const cacheState =
            lookup.entry.origin === 'prewarm' ? 'prewarmed_cache' : 'warm_cache';
          const decorated = signalAnalysisCache.decorateResponse({
            entry: lookup.entry,
            cacheState,
            isFromCache: true,
            isStale: false,
            nowMs,
            decisionOverlay,
          });
          res.setHeader(
            'X-Analysis-Cache',
            lookup.entry.origin === 'prewarm' ? 'prewarmed' : 'warm'
          );
          res.setHeader('X-Analysis-Computed-At', String(lookup.entry.computedAtMs));
          res.setHeader('X-Analysis-Age-Ms', String(lookup.ageMs));

          // Soft-TTL background refresh so the next request stays fresh without blocking this response
          if (lookup.needsBackgroundRefresh) {
            void signalAnalysisCache
              .computeSingleFlight(cacheKey, computeLiveEntry, 'prewarm')
              .catch(() => undefined);
          }

          res.json(decorated);
          return;
        }
      }

      // Cache miss or explicit mode=live -> single-flight coalesced + concurrency-limited live compute
      signalAnalysisCache.recordMiss();
      const flightKey = mode === 'live' ? `${cacheKey}|live` : cacheKey;

      try {
        const { entry, wasCoalesced } = await signalAnalysisCache.computeSingleFlight(
          flightKey,
          async () => {
            const computed = await computeLiveEntry();
            // Also populate the primary mode=auto cacheKey when mode=live succeeded cleanly
            if (flightKey !== cacheKey && computed.payload.signal.status === 'available' && computed.payload.signal.geometry) {
              signalAnalysisCache.set(computed);
            }
            return computed;
          },
          'foreground'
        );

        const nowMs = Date.now();
        const ageMs = Math.max(0, nowMs - entry.computedAtMs);
        const decorated = signalAnalysisCache.decorateResponse({
          entry,
          cacheState: 'live_fresh',
          isFromCache: false,
          isStale: false,
          nowMs,
          decisionOverlay,
        });
        res.setHeader('X-Analysis-Cache', wasCoalesced ? 'coalesced-live' : 'live-fresh');
        res.setHeader('X-Analysis-Computed-At', String(entry.computedAtMs));
        res.setHeader('X-Analysis-Age-Ms', String(ageMs));
        res.json(decorated);
      } catch (computeErr) {
        if (computeErr instanceof AnalysisUpstreamError) {
          // On mode=auto, fall back to an explicitly timestamped stale cached copy of THIS EXACT stableZoneId
          if (mode === 'auto') {
            const stale = signalAnalysisCache.getStaleFallback(cacheKey, Date.now());
            if (stale) {
              signalAnalysisCache.recordStaleFallback();
              const decorated = signalAnalysisCache.decorateResponse({
                entry: stale.entry,
                cacheState: 'stale_fallback',
                isFromCache: true,
                isStale: true,
                fallbackReason: computeErr.reason,
                decisionOverlay,
              });
              res.setHeader('X-Analysis-Cache', 'stale-fallback');
              res.setHeader('X-Analysis-Computed-At', String(stale.entry.computedAtMs));
              res.setHeader('X-Analysis-Age-Ms', String(stale.ageMs));
              res.json(decorated);
              return;
            }
          }
          res.status(503).json({
            ok: false,
            error: 'Upstream market data temporarily unavailable; please retry.',
            errorFa: 'دریافت داده لحظه‌ای بازار موقتاً با اختلال روبه‌رو شد؛ لطفاً دوباره تلاش کنید.',
            reason: computeErr.reason,
            retryable: true,
          });
          return;
        }
        throw computeErr;
      }
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'Failed to build signal analysis';
      res.status(500).json({ ok: false, error: msg });
    }
  }
);

// POST /api/v1/signals/:id/decision (plus /api/signals/:id/decision & /signals/:id/decision aliases)
// Body: { "decision": "confirm" | "reject" | "pending", "note"?: string, "source"?: "ios"|"web"|"telegram"|"api",
//         "registerJournal"?: boolean, "journalEntryId"?: string, "includeAnalysis"?: boolean }
app.post(
  ['/api/v1/signals/:id/decision', '/api/signals/:id/decision', '/signals/:id/decision'],
  async (req, res) => {
    const id = decodeURIComponent(String(req.params.id ?? '').trim());
    const body = (req.body ?? {}) as {
      decision?: unknown;
      note?: unknown;
      source?: unknown;
      registerJournal?: unknown;
      journalEntryId?: unknown;
      journalNote?: unknown;
      includeAnalysis?: unknown;
      clearSnapshot?: unknown;
    };
    const rawDecision = typeof body.decision === 'string' ? body.decision.trim().toLowerCase() : '';
    const note =
      typeof body.note === 'string' && body.note.trim().length > 0
        ? body.note.trim().slice(0, 300)
        : undefined;
    const sourceRaw = typeof body.source === 'string' ? body.source.trim().toLowerCase() : '';
    const decisionSource: FeedDecisionSource =
      sourceRaw === 'web' || sourceRaw === 'telegram' || sourceRaw === 'api' ? sourceRaw : 'ios';
    const registerJournal = body.registerJournal === true;
    const journalEntryId =
      typeof body.journalEntryId === 'string' && body.journalEntryId.trim()
        ? body.journalEntryId.trim().slice(0, 120)
        : undefined;
    const journalNote =
      typeof body.journalNote === 'string' && body.journalNote.trim()
        ? body.journalNote.trim().slice(0, 300)
        : undefined;
    const includeAnalysis = body.includeAnalysis === true;

    if (!id) {
      res.status(400).json({ ok: false, error: 'Signal id is required.' });
      return;
    }
    if (rawDecision !== 'confirm' && rawDecision !== 'reject' && rawDecision !== 'pending') {
      res.status(400).json({
        ok: false,
        error: 'Invalid decision. Expected "confirm", "reject", or "pending".',
      });
      return;
    }

    const matchedHit =
      telegramState.lastHits.find((h) => h.id === id || h.dedupeKey === id) ?? null;
    const targetIdentity = matchedHit?.dedupeKey ?? id;
    const nowMs = Date.now();

    const mutation = signalFeedStore.setDecision({
      idOrZoneId: targetIdentity,
      decision: rawDecision as 'confirm' | 'reject' | 'pending',
      note: note ?? null,
      source: decisionSource,
      nowMs,
      registerJournal,
      journalEntryId,
      journalNote,
    });

    if (!mutation.ok) {
      res.status(mutation.statusCode).json({
        ok: false,
        code: mutation.code,
        error: mutation.error,
        journal: mutation.state?.journal ?? null,
        confirmation: mutation.state
          ? {
              status:
                mutation.state.decision === 'confirm'
                  ? 'confirmed'
                  : mutation.state.decision === 'reject'
                    ? 'rejected'
                    : 'pending',
              decision: mutation.state.decision,
              decidedAtMs: mutation.state.decidedAtMs,
              note: mutation.state.decisionNote,
              source: mutation.state.decisionSource,
              hasFrozenSnapshot: Boolean(
                findConfirmedSnapshot(mutation.state.signalId, mutation.state.stableZoneId)
              ),
            }
          : null,
      });
      return;
    }

    if (rawDecision === 'pending') {
      telegramDecisions.delete(id);
      if (matchedHit) {
        telegramDecisions.delete(matchedHit.id);
        telegramDecisions.delete(matchedHit.dedupeKey);
        telegramDecisions.delete(buildHitActionKey(matchedHit, matchedHit.touchLevel ?? 1));
      }
      if (body.clearSnapshot === true) {
        const existing = findConfirmedSnapshot(id, matchedHit?.dedupeKey);
        if (existing) {
          confirmedAnalysisSnapshots.delete(existing.signal.signalId);
          confirmedSnapshotIdByZone.delete(existing.signal.stableZoneId);
          saveConfirmedSnapshots();
        }
      }
      res.json({
        ok: true,
        id: mutation.state.signalId,
        stableZoneId: mutation.state.stableZoneId,
        snapshotVersion: mutation.snapshotVersion,
        contentHash: mutation.contentHash,
        decision: 'pending',
        decidedAt: null,
        note: null,
        hasConfirmedSnapshot: Boolean(
          findConfirmedSnapshot(mutation.state.signalId, mutation.state.stableZoneId)
        ),
        confirmation: {
          status: 'pending',
          decision: 'pending',
          decidedAtMs: null,
          note: null,
          source: null,
          hasFrozenSnapshot: Boolean(
            findConfirmedSnapshot(mutation.state.signalId, mutation.state.stableZoneId)
          ),
        },
        journal: mutation.state.journal,
        telegram: mutation.state.telegram,
      });
      return;
    }

    const record = {
      decision: rawDecision as 'confirm' | 'reject',
      at: nowMs,
      note,
      source: decisionSource === 'web' ? ('api' as const) : decisionSource,
    };
    telegramDecisions.set(id, record);
    if (matchedHit) {
      telegramDecisions.set(matchedHit.id, record);
      telegramDecisions.set(matchedHit.dedupeKey, record);
      telegramDecisions.set(buildHitActionKey(matchedHit, matchedHit.touchLevel ?? 1), record);
    }
    if (telegramDecisions.size > 2000) {
      const firstKey = telegramDecisions.keys().next().value;
      if (firstKey) telegramDecisions.delete(firstKey);
    }

    // Freeze an immutable primary + witness snapshot at confirmation time (never overwritten later)
    let frozenSnapshot: SignalAnalysisResponse | null = findConfirmedSnapshot(
      matchedHit?.id ?? mutation.state.signalId,
      matchedHit?.dedupeKey ?? mutation.state.stableZoneId
    );
    if (rawDecision === 'confirm' && matchedHit && !frozenSnapshot) {
      try {
        frozenSnapshot = await captureAndFreezeConfirmedSnapshot(matchedHit, record);
      } catch {
        frozenSnapshot = null;
      }
    }

    const finalSnap = signalFeedStore.getSnapshot();
    const responsePayload: Record<string, unknown> = {
      ok: true,
      snapshotVersion: finalSnap.snapshotVersion,
      contentHash: finalSnap.contentHash,
      id: matchedHit?.id ?? mutation.state.signalId,
      stableZoneId: matchedHit?.dedupeKey ?? mutation.state.stableZoneId,
      symbol: matchedHit?.symbol ?? frozenSnapshot?.signal.symbol ?? null,
      timeframe: matchedHit?.timeframe ?? frozenSnapshot?.signal.timeframe ?? null,
      decision: record.decision,
      decidedAt: record.at,
      confirmedAtMs: rawDecision === 'confirm' ? (frozenSnapshot?.confirmedAtMs ?? record.at) : null,
      note: record.note ?? null,
      hasConfirmedSnapshot: Boolean(frozenSnapshot),
      analysisUrl: `/api/v1/signals/${encodeURIComponent(matchedHit?.id ?? mutation.state.signalId)}/analysis`,
      confirmation: {
        status: rawDecision === 'confirm' ? 'confirmed' : 'rejected',
        decision: record.decision,
        decidedAtMs: record.at,
        note: record.note ?? null,
        source: decisionSource,
        hasFrozenSnapshot: Boolean(frozenSnapshot),
      },
      journal: mutation.state.journal,
      telegram: mutation.state.telegram,
    };
    if (includeAnalysis && frozenSnapshot) {
      responsePayload.analysisSnapshot = frozenSnapshot;
    }

    res.json(responsePayload);
  }
);

// POST /api/v1/signals/:id/journal (plus /api/signals/:id/journal & /signals/:id/journal aliases)
// Registers a signal in the journal independently of Telegram delivery, freezes its confirmed snapshot,
// and blocks registering an already-rejected signal (409 Conflict).
app.post(
  ['/api/v1/signals/:id/journal', '/api/signals/:id/journal', '/signals/:id/journal'],
  async (req, res) => {
    const id = decodeURIComponent(String(req.params.id ?? '').trim());
    const body = (req.body ?? {}) as {
      journalEntryId?: unknown;
      note?: unknown;
      source?: unknown;
      includeAnalysis?: unknown;
    };
    if (!id) {
      res.status(400).json({ ok: false, error: 'Signal id is required.' });
      return;
    }

    const note =
      typeof body.note === 'string' && body.note.trim().length > 0
        ? body.note.trim().slice(0, 300)
        : undefined;
    const journalEntryId =
      typeof body.journalEntryId === 'string' && body.journalEntryId.trim()
        ? body.journalEntryId.trim().slice(0, 120)
        : undefined;
    const sourceRaw = typeof body.source === 'string' ? body.source.trim().toLowerCase() : '';
    const decisionSource: FeedDecisionSource =
      sourceRaw === 'web' || sourceRaw === 'telegram' || sourceRaw === 'api' ? sourceRaw : 'ios';
    const includeAnalysis = body.includeAnalysis === true;

    const matchedHit =
      telegramState.lastHits.find((h) => h.id === id || h.dedupeKey === id) ?? null;
    const targetIdentity = matchedHit?.dedupeKey ?? id;
    const nowMs = Date.now();

    const mutation = signalFeedStore.registerJournal({
      idOrZoneId: targetIdentity,
      journalEntryId,
      note: note ?? null,
      source: decisionSource,
      nowMs,
    });

    if (!mutation.ok) {
      res.status(mutation.statusCode).json({
        ok: false,
        code: mutation.code,
        error: mutation.error,
        journal: mutation.state?.journal ?? null,
      });
      return;
    }

    const decisionRecord = {
      decision: 'confirm' as const,
      at: mutation.state.decidedAtMs ?? nowMs,
      note: mutation.state.decisionNote ?? undefined,
      source: decisionSource === 'web' ? ('api' as const) : decisionSource,
    };
    if (matchedHit) {
      telegramDecisions.set(matchedHit.id, decisionRecord);
      telegramDecisions.set(matchedHit.dedupeKey, decisionRecord);
      telegramDecisions.set(buildHitActionKey(matchedHit, matchedHit.touchLevel ?? 1), decisionRecord);
    }

    let frozenSnapshot: SignalAnalysisResponse | null = findConfirmedSnapshot(
      matchedHit?.id ?? mutation.state.signalId,
      matchedHit?.dedupeKey ?? mutation.state.stableZoneId
    );
    if (matchedHit && !frozenSnapshot) {
      try {
        frozenSnapshot = await captureAndFreezeConfirmedSnapshot(matchedHit, decisionRecord);
      } catch {
        frozenSnapshot = null;
      }
    }

    const payload: Record<string, unknown> = {
      ok: true,
      snapshotVersion: mutation.snapshotVersion,
      contentHash: mutation.contentHash,
      id: mutation.state.signalId,
      stableZoneId: mutation.state.stableZoneId,
      decision: mutation.state.decision,
      confirmedAtMs: frozenSnapshot?.confirmedAtMs ?? mutation.state.decidedAtMs,
      hasConfirmedSnapshot: Boolean(frozenSnapshot),
      analysisUrl: `/api/v1/signals/${encodeURIComponent(mutation.state.signalId)}/analysis`,
      confirmation: {
        status: 'confirmed',
        decision: 'confirm',
        decidedAtMs: mutation.state.decidedAtMs,
        note: mutation.state.decisionNote,
        source: mutation.state.decisionSource,
        hasFrozenSnapshot: Boolean(frozenSnapshot),
      },
      journal: mutation.state.journal,
      telegram: mutation.state.telegram,
    };
    if (includeAnalysis && frozenSnapshot) {
      payload.analysisSnapshot = frozenSnapshot;
    }
    res.json(payload);
  }
);

type ParsedChartQuery =
  | {
      ok: true;
      zoom: ChartZoomMode;
      bars?: number;
      width?: number;
      meta: boolean;
    }
  | {
      ok: false;
      error: string;
    };

function parseChartQueryParams(query: Record<string, unknown>): ParsedChartQuery {
  const rawZoom = typeof query.zoom === 'string' ? query.zoom.trim().toLowerCase() : '';
  let zoom: ChartZoomMode = 'auto';
  if (rawZoom === '' || rawZoom === 'auto' || rawZoom === 'default' || rawZoom === 'fit') {
    zoom = 'auto';
  } else if (rawZoom === 'out' || rawZoom === 'wide' || rawZoom === 'macro') {
    zoom = 'out';
  } else {
    return {
      ok: false,
      error: 'Invalid zoom parameter. Allowed values: auto (default/fit) or out (wide/macro).',
    };
  }

  let bars: number | undefined;
  if (query.bars !== undefined && String(query.bars).trim() !== '') {
    const rawBars = String(query.bars).trim();
    if (!/^\d+$/.test(rawBars)) {
      return { ok: false, error: 'Invalid bars parameter. Must be an integer between 65 and 2500.' };
    }
    const parsed = Number(rawBars);
    if (!Number.isSafeInteger(parsed) || parsed < 65 || parsed > 2500) {
      return { ok: false, error: 'Invalid bars parameter. Must be an integer between 65 and 2500.' };
    }
    bars = parsed;
  }

  let width: number | undefined;
  if (query.width !== undefined && String(query.width).trim() !== '') {
    const rawW = String(query.width).trim();
    if (!/^\d+$/.test(rawW)) {
      return { ok: false, error: 'Invalid width parameter. Must be an integer between 640 and 1600.' };
    }
    const parsedW = Number(rawW);
    if (!Number.isSafeInteger(parsedW) || parsedW < 640 || parsedW > 1600) {
      return { ok: false, error: 'Invalid width parameter. Must be an integer between 640 and 1600.' };
    }
    width = parsedW;
  }

  const rawMeta = typeof query.meta === 'string' ? query.meta.trim().toLowerCase() : '';
  const rawFormat = typeof query.format === 'string' ? query.format.trim().toLowerCase() : '';
  const meta = rawMeta === '1' || rawMeta === 'true' || rawFormat === 'json';

  return { ok: true, zoom, bars, width, meta };
}

async function fetchDeeperChartCandles(
  symDef: SymbolDefinition,
  interval: TimeframeId,
  targetMinTimeSec?: number
): Promise<CandleRecord[]> {
  const cacheKey = `${symDef.id}-${interval}`;
  const nowMs = Date.now();
  const stepMs = INTERVAL_MS[interval] ?? 900_000;
  const binanceLaunchMs = 1502928000000;

  if (symDef.provider === 'binance') {
    const cached = klineCache.get(cacheKey);
    const desiredStartSec = targetMinTimeSec
      ? targetMinTimeSec - Math.round((160 * stepMs) / 1000)
      : null;
    if (
      cached &&
      nowMs - cached.fetchedAt < SCANNER_CACHE_TTL_MS &&
      cached.candles.length >= 1200 &&
      (desiredStartSec === null || cached.candles[0].time <= desiredStartSec)
    ) {
      return cached.candles;
    }

    if (interval === '1d') {
      const full = await fetchBinanceSymbolCandles(symDef.id, interval);
      if (full.candles.length > 0) {
        klineCache.set(cacheKey, { fetchedAt: Date.now(), source: full.source, candles: full.candles });
      }
      return full.candles;
    }

    const defaultLookback = interval === '4h' ? 2500 : interval === '30m' ? 2000 : 1500;
    const maxLookback = 3200;
    let startMs = Math.max(binanceLaunchMs, nowMs - defaultLookback * stepMs);
    if (desiredStartSec !== null) {
      const earliestAllowedMs = Math.max(binanceLaunchMs, nowMs - maxLookback * stepMs);
      startMs = Math.max(earliestAllowedMs, Math.min(startMs, desiredStartSec * 1000));
    }
    const rows = dedupeAndSort(await fetchBinanceRange(symDef.id, interval, startMs, nowMs));
    if (rows.length > 0) {
      klineCache.set(cacheKey, { fetchedAt: Date.now(), source: 'binance-live', candles: rows });
    }
    return rows;
  }

  if (symDef.provider === 'btc_cross' && symDef.upstreamSymbol) {
    const crossRes = await fetchBtcCrossCandles(symDef.upstreamSymbol, interval, 'full');
    return crossRes.candles;
  }

  if (symDef.provider === 'index') {
    await buildAndCacheAllCryptoIndices(interval);
    return klineCache.get(cacheKey)?.candles ?? [];
  }

  if (symDef.provider === 'yahoo' && symDef.upstreamSymbol) {
    return fetchYahooSymbolCandles(symDef.upstreamSymbol, interval, symDef.precision);
  }

  if (symDef.provider === 'iran_gold') {
    const goldRes = await fetchIranGold18Candles(interval);
    return goldRes.candles;
  }

  return [];
}

type SignalChartContextResolution =
  | {
      ok: true;
      candles: CandleRecord[];
      analysis: StructureAnalysisResult;
      zone: OteZone;
      matchStatus: 'exact' | 'origin_extended';
      framing: SmartSnapshotWindowResult;
      expandedHistory: boolean;
    }
  | {
      ok: false;
      statusCode: 404 | 422 | 503;
      insufficientHistory: boolean;
      upstreamError?: boolean;
      reason: string;
      error: string;
      errorFa: string;
      availableBars: number;
      availableFromTime: number | null;
      availableToTime: number | null;
      requiredFromTime: number | null;
      missingAnchors: ChartAnchorName[];
    };

async function resolveSignalChartContext(
  hit: OteScanHit,
  symDef: SymbolDefinition,
  framingOpts?: ChartFramingOptions,
  preloaded?: {
    candles: CandleRecord[];
    analysis: StructureAnalysisResult;
    zone: OteZone;
  }
): Promise<SignalChartContextResolution> {
  const tfSec = Math.round((INTERVAL_MS[hit.timeframe] ?? 900_000) / 1000);
  const hitOriginTime = parseStableZoneId(hit.dedupeKey)?.startTime ?? null;

  let candles: CandleRecord[] = [];
  if (preloaded && preloaded.candles.length >= 40) {
    candles = preloaded.candles;
  } else {
    try {
      candles = await fetchScannerCandles(symDef, hit.timeframe);
    } catch {
      return {
        ok: false,
        statusCode: 503,
        insufficientHistory: false,
        upstreamError: true,
        reason: 'upstream_fetch_failed',
        error: 'Upstream market data fetch failed temporarily; please retry.',
        errorFa: 'دریافت داده کندل از سرور بازار موقتاً با خطا روبه‌رو شد؛ لطفاً دوباره تلاش کنید.',
        availableBars: 0,
        availableFromTime: null,
        availableToTime: null,
        requiredFromTime: hitOriginTime,
        missingAnchors: [],
      };
    }
  }

  const evaluate = (bars: CandleRecord[], preAnalysis?: StructureAnalysisResult) => {
    if (bars.length < 40) {
      return {
        analysis: null as StructureAnalysisResult | null,
        zone: null as OteZone | null,
        matchStatus: 'unavailable' as const,
        unavailableReason: 'insufficient_candle_history',
        framing: null as SmartSnapshotWindowResult | null,
      };
    }
    const analysis =
      preAnalysis ?? analyzeMarketStructure(bars, hit.timeframe, telegramState.sensitivity);
    const strict = matchOteZoneStrictly(hit.symbol, hit.timeframe, analysis.oteZones, hit.dedupeKey);
    const zone = strict.zone;
    const framing = zone
      ? computeSmartSnapshotWindow(bars, analysis, zone, findTriggerBreak(analysis, zone), framingOpts)
      : null;
    return {
      analysis,
      zone,
      matchStatus: strict.matchStatus,
      unavailableReason: strict.unavailableReason,
      framing,
    };
  };

  let evalRes = evaluate(candles, preloaded?.analysis);
  let expandedHistory = false;

  const originBeforeOrNearLeftEdge =
    candles.length === 0 ||
    (hitOriginTime !== null && hitOriginTime <= candles[0].time + 20 * tfSec);
  const needsDeeperHistory =
    (!evalRes.zone && originBeforeOrNearLeftEdge) ||
    Boolean(
      evalRes.framing &&
        (!evalRes.framing.allAnchorsInFrame || evalRes.framing.priorContextTruncated)
    );

  if (needsDeeperHistory) {
    try {
      const deeperCandles = await fetchDeeperChartCandles(
        symDef,
        hit.timeframe,
        hitOriginTime ?? undefined
      );
      if (deeperCandles.length > candles.length) {
        const deeperEval = evaluate(deeperCandles);
        // Only adopt deeper history if it strictly matches the EXACT same zone (never guess another wave!)
        if (deeperEval.zone && deeperEval.framing && deeperEval.framing.allAnchorsInFrame) {
          candles = deeperCandles;
          evalRes = deeperEval;
          expandedHistory = true;
        } else if (!evalRes.zone) {
          // Scanner candles didn't have the zone either; keep deeper counts for accurate history diagnostics
          candles = deeperCandles;
          evalRes = deeperEval;
        }
      }
    } catch {
      // Keep initial candles if deeper fetch fails transiently
    }
  }

  const availableBars = candles.length;
  const availableFromTime = candles[0]?.time ?? null;
  const availableToTime = candles.length > 0 ? candles[candles.length - 1].time : null;

  if (availableBars < 40) {
    return {
      ok: false,
      statusCode: 422,
      insufficientHistory: true,
      reason: 'insufficient_candle_history',
      error: 'Insufficient historical candle data to render this signal without guessing another wave.',
      errorFa: 'تاریخچه کندل موجود برای رسم کامل این سیگنال کافی نیست؛ موج دیگری جایگزین نشد.',
      availableBars,
      availableFromTime,
      availableToTime,
      requiredFromTime: hitOriginTime,
      missingAnchors: ['origin_pivot', 'wave_extreme', 'ote_zone'],
    };
  }

  if (!evalRes.zone || !evalRes.analysis || !evalRes.framing) {
    const originClippedByHistory =
      availableFromTime !== null &&
      hitOriginTime !== null &&
      hitOriginTime > 0 &&
      hitOriginTime < availableFromTime;

    if (originClippedByHistory) {
      return {
        ok: false,
        statusCode: 422,
        insufficientHistory: true,
        reason: 'origin_before_available_history',
        error:
          'Available historical candles do not reach back to this signal origin pivot; refusing to guess another wave.',
        errorFa:
          'تاریخچه کندل موجود به زمان پیوت مبدأ این سیگنال نمی‌رسد؛ بنابراین از حدس زدن موج دیگر خودداری شد.',
        availableBars,
        availableFromTime,
        availableToTime,
        requiredFromTime: hitOriginTime,
        missingAnchors: ['origin_pivot'],
      };
    }

    return {
      ok: false,
      statusCode: 404,
      insufficientHistory: false,
      reason: evalRes.unavailableReason ?? 'exact_zone_not_found',
      error: 'Exact OTE zone is no longer active; refusing to guess another wave.',
      errorFa: 'ناحیه دقیق OTE این سیگنال دیگر فعال نیست؛ موج دیگری جایگزین نشد.',
      availableBars,
      availableFromTime,
      availableToTime,
      requiredFromTime: hitOriginTime,
      missingAnchors: [],
    };
  }

  if (!evalRes.framing.allAnchorsInFrame) {
    return {
      ok: false,
      statusCode: 422,
      insufficientHistory: true,
      reason: 'mandatory_anchors_outside_history',
      error:
        'Available candle history is insufficient to frame the origin pivot, wave extreme, OTE zone, and triggering break together.',
      errorFa:
        'تاریخچه کندل موجود برای نمایش کامل پیوت مبدأ، انتهای موج، ناحیه OTE و خط شکست همین سیگنال در یک قاب کافی نیست.',
      availableBars,
      availableFromTime,
      availableToTime,
      requiredFromTime: hitOriginTime,
      missingAnchors: evalRes.framing.missingAnchors,
    };
  }

  return {
    ok: true,
    candles,
    analysis: evalRes.analysis,
    zone: evalRes.zone,
    matchStatus: evalRes.matchStatus === 'origin_extended' ? 'origin_extended' : 'exact',
    framing: evalRes.framing,
    expandedHistory,
  };
}

// GET /api/v1/signals/:id/chart.png (plus /api/signals/:id/chart.png & /signals/:id/chart.png aliases)
// Live annotated PNG chart screenshot with guaranteed full-signal framing + optional zoom=out, bars, width, meta=1
app.get(
  ['/api/v1/signals/:id/chart.png', '/api/signals/:id/chart.png', '/signals/:id/chart.png'],
  async (req, res) => {
    try {
      const id = decodeURIComponent(String(req.params.id ?? '').trim());
      if (!id) {
        res.status(400).json({ ok: false, error: 'Signal id is required.' });
        return;
      }

      const parsed = parseChartQueryParams(req.query as Record<string, unknown>);
      if (!parsed.ok) {
        res.status(400).json({ ok: false, error: parsed.error });
        return;
      }

      if (telegramState.lastHits.length === 0) {
        await runMarketOteScan({ sendAlerts: false });
      }
      const hit = telegramState.lastHits.find((h) => h.id === id || h.dedupeKey === id);
      if (!hit) {
        res.status(404).json({ ok: false, error: 'Signal not found in active OTE list.' });
        return;
      }
      const symDef = SYMBOL_MAP[hit.symbol];
      if (!symDef) {
        res.status(404).json({ ok: false, error: 'Symbol not found.' });
        return;
      }

      const resolved = await resolveSignalChartContext(hit, symDef, {
        zoom: parsed.zoom,
        minBars: parsed.bars,
      });

      if (!resolved.ok) {
        res.setHeader('Cache-Control', 'no-store');
        if (resolved.insufficientHistory) {
          res.setHeader('X-Chart-History-Status', 'insufficient');
          res.setHeader('X-Chart-All-Anchors-In-Frame', 'false');
        }
        res.status(resolved.statusCode).json({
          ok: false,
          error: resolved.error,
          errorFa: resolved.errorFa,
          insufficientHistory: resolved.insufficientHistory,
          historyStatus: resolved.insufficientHistory ? 'insufficient' : 'unavailable',
          reason: resolved.reason,
          signalId: hit.id,
          stableZoneId: hit.dedupeKey,
          symbol: hit.symbol,
          timeframe: hit.timeframe,
          availableBars: resolved.availableBars,
          availableFromTime: resolved.availableFromTime,
          availableToTime: resolved.availableToTime,
          requiredFromTime: resolved.requiredFromTime,
          missingAnchors: resolved.missingAnchors,
        });
        return;
      }

      const rendered = renderOteChartSnapshot({
        candles: resolved.candles,
        analysis: resolved.analysis,
        zone: resolved.zone,
        symDef,
        timeframe: hit.timeframe,
        touchLevel: hit.touchLevel ?? 1,
        retracementPct: hit.retracementPct,
        zoom: parsed.zoom,
        minBars: parsed.bars,
        width: parsed.width,
      });

      res.setHeader('X-Chart-Zoom', rendered.framing.zoom);
      res.setHeader('X-Chart-Visible-Bars', String(rendered.framing.visibleBarCount));
      res.setHeader('X-Chart-Total-Bars', String(rendered.framing.totalAvailableBars));
      res.setHeader('X-Chart-From-Time', String(rendered.fromTime));
      res.setHeader('X-Chart-To-Time', String(rendered.toTime));
      res.setHeader('X-Chart-All-Anchors-In-Frame', String(rendered.framing.allAnchorsInFrame));
      res.setHeader('X-Chart-History-Status', rendered.framing.historyStatus);
      res.setHeader('X-Chart-Signal-Id', hit.id);
      res.setHeader('X-Chart-Render-Ms', String(rendered.renderMs));

      if (parsed.meta) {
        const triggerBreak = findTriggerBreak(resolved.analysis, resolved.zone);
        const querySuffix = new URLSearchParams();
        if (parsed.zoom !== 'auto') querySuffix.set('zoom', parsed.zoom);
        if (parsed.bars !== undefined) querySuffix.set('bars', String(parsed.bars));
        if (parsed.width !== undefined) querySuffix.set('width', String(parsed.width));
        const qs = querySuffix.toString();
        res.setHeader('Cache-Control', 'no-store');
        res.json({
          ok: true,
          signalId: hit.id,
          stableZoneId: hit.dedupeKey,
          symbol: hit.symbol,
          timeframe: hit.timeframe,
          chartUrl: `/api/signals/${encodeURIComponent(hit.id)}/chart.png${qs ? `?${qs}` : ''}`,
          width: rendered.width,
          height: rendered.height,
          imageBytes: rendered.png.length,
          renderMs: rendered.renderMs,
          expandedHistory: resolved.expandedHistory,
          framing: {
            zoom: rendered.framing.zoom,
            visibleBarCount: rendered.framing.visibleBarCount,
            totalAvailableBars: rendered.framing.totalAvailableBars,
            fromTime: rendered.fromTime,
            toTime: rendered.toTime,
            rightPadBars: rendered.framing.rightPadBars,
            allAnchorsInFrame: rendered.framing.allAnchorsInFrame,
            historyStatus: rendered.framing.historyStatus,
            priorContextTruncated: rendered.framing.priorContextTruncated,
            missingAnchors: rendered.framing.missingAnchors,
            historyNotice: rendered.framing.historyNotice,
          },
          anchors: {
            originTime: resolved.zone.startTime,
            originPrice: resolved.zone.startPrice,
            extremeTime: resolved.zone.endTime,
            extremePrice: resolved.zone.endPrice,
            oteFib618: resolved.zone.fib618,
            oteFib786: resolved.zone.fib786,
            triggerBreak: triggerBreak
              ? {
                  id: triggerBreak.id,
                  type: triggerBreak.type,
                  level: triggerBreak.level,
                  startTime: triggerBreak.pivotTime,
                  endTime: triggerBreak.breakTime,
                }
              : null,
          },
        });
        return;
      }

      res.setHeader('Content-Type', 'image/png');
      res.setHeader('Cache-Control', 'public, max-age=20');
      res.send(rendered.png);
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'Failed to render chart screenshot';
      res.status(500).json({ ok: false, error: msg });
    }
  }
);

async function startServer() {
  if (process.env.NODE_ENV !== 'production') {
    const { createServer: createViteServer } = await import('vite');
    const vite = await createViteServer({
      server: { middlewareMode: true },
      appType: 'spa',
    });
    app.use(vite.middlewares);
  } else {
    const distDir = path.join(__dirname, 'dist');
    app.use(express.static(distDir));
    app.get('*', (_req, res) => {
      res.sendFile(path.join(distDir, 'index.html'));
    });
  }

  app.listen(PORT, '0.0.0.0', () => {
    console.log(`Structura server running on http://0.0.0.0:${PORT}`);
    if (isTelegramConfigured()) {
      rescheduleCallbackPoller();
    }
    rescheduleAutoScan();
    setTimeout(() => {
      if (!telegramState.isScanning) {
        void runMarketOteScan({ sendAlerts: false });
      }
    }, 1500);
  });
}

startServer();
