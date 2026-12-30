import type {
  BreakType,
  Candle,
  CycleFrame,
  HtfLevel,
  MtfRow,
  OteFlagPattern,
  OteGrade,
  OtePowerComparison,
  OteZone,
  PendingChochTarget,
  PivotLabel,
  ProjectedPivotOverlay,
  SensitivityMode,
  StructureAnalysisResult,
  StructureBreak,
  SwingPivot,
  TimeframeId,
  TrendDirection,
  WaveLegPower,
  WitnessOteSnapshot,
  WitnessPendingOte,
} from '../types/market.ts';
import { getSymbolInfo } from './symbolCatalog.ts';

// A second approach must come from beyond 78.6%, after a separate first visit.
// Only a wick may cross the origin. Never revive a completed or body-broken wave.
export function findOteReturn(bars: readonly Candle[], end: number, origin: number, extreme: number) {
  const long = origin < extreme;
  const near = extreme + (origin - extreme) * 0.618;
  const far = extreme + (origin - extreme) * 0.786;
  const touches = (bar: Candle) => bar.low <= Math.max(near, far) && bar.high >= Math.min(near, far);
  let entry = bars.length - 1;
  if (entry <= end || !touches(bars[entry])) return;
  while (entry > end + 1 && touches(bars[entry - 1])) entry--;
  if (entry <= end + 1 || !(long ? bars[entry - 1].high < far : bars[entry - 1].low > far)) return;
  let visited = false;
  let turn = -1;
  for (let i = end + 1; i < bars.length; i++) {
    const b = bars[i];
    if (long ? b.close < origin : b.close > origin) return;
    if (visited && (long ? b.high > extreme : b.low < extreme)) return;
    if (i >= entry) continue;
    if (touches(b)) {
      visited = true;
      turn = -1;
    }
    if (visited && (turn < 0 || (long ? b.low < bars[turn].low : b.high > bars[turn].high))) turn = i;
  }
  if (turn < 0) return;
  const price = long ? bars[turn].low : bars[turn].high;
  return { turn, price, entry, hunt: long ? price < origin : price > origin };
}

// A normal visit is spent once a subsequent completed candle closes back
// through the wave midpoint. Only a new sweep of the origin can reset it.
export function hasOteReacted(bars: readonly Candle[], end: number, origin: number, extreme: number) {
  const midpoint = (origin + extreme) / 2;
  const near = extreme + (origin - extreme) * 0.618;
  const far = extreme + (origin - extreme) * 0.786;
  let touched = false;
  // The last candle is live. Do not infer an ordered reaction from a single OHLC bar.
  for (let i = end + 1; i < bars.length - 1; i++) {
    const bar = bars[i];
    if (touched && (origin < extreme ? bar.close > midpoint : bar.close < midpoint)) return true;
    if (bar.low <= Math.max(near, far) && bar.high >= Math.min(near, far)) touched = true;
  }
  return false;
}

// The fib origin must reclaim a pre-existing level itself. Later pullback bars
// cannot turn a missed origin into a hunt. Candle times are Unix seconds.
export function detectOriginHunt(
  candles: readonly Candle[],
  pivots: readonly SwingPivot[],
  breaks: readonly StructureBreak[],
  direction: 'bullish' | 'bearish',
  start: number
): OteZone['originHunt'] {
  const bar = candles[start];
  if (!bar || start < 1 || !candles[start + 1]) return;
  const long = direction === 'bullish';
  const side = long ? 'low' : 'high';
  const sweepDirection = long ? 'bearish' : 'bullish';
  const check = (index: number, level: number, kind: 'Liq' | 'BOS' | 'CHoCH') => {
    if (index < 0 || index >= start || !candles[index] || !Number.isFinite(level)) return;
    if (!(long ? bar.low < level && bar.close >= level : bar.high > level && bar.close <= level)) return;
    let count = 1;
    for (let i = index + 1; i < start; i++) {
      const prior = candles[i];
      if (!prior || !Number.isFinite(prior.close)) return;
      if (long ? prior.close < level : prior.close > level) return;
      if (long ? prior.low < level : prior.high > level) count++;
    }
    return { kind, level, pivotTime: candles[index].time, time: bar.time, count };
  };

  // An explicit liquidity event can reference a pivot superseded in the pivot list.
  for (let i = breaks.length - 1; i >= 0; i--) {
    const b = breaks[i];
    if (b.breakIndex !== start || b.direction !== sweepDirection || b.isLowerTfOverlay ||
        b.bodyConfirmed || b.type !== 'CHoCH / Liq') continue;
    const match = check(b.pivotIndex, b.level, 'Liq');
    if (match) return match;
  }
  for (let i = pivots.length - 1; i >= 0; i--) {
    const pivot = pivots[i];
    if (pivot.index >= start || pivot.type !== side || start - pivot.index > 240) continue;
    // Name the level by the break it would have triggered, not a confirmed break.
    const match = check(pivot.index, pivot.price, pivot.regime === sweepDirection ? 'BOS' : 'CHoCH');
    if (match) return match;
  }
}

interface SensitivityConfig {
  atrMultiplier: number;
  medianAtrFloorMult: number;
  minSwingBars: number;
  internalAtrMult: number;
  internalMinPctMult: number;
  internalMinSwingBars: number;
}

const SENSITIVITY_CONFIG: Record<SensitivityMode, SensitivityConfig> = {
  strict: {
    atrMultiplier: 4.2,
    medianAtrFloorMult: 3.0,
    minSwingBars: 6,
    internalAtrMult: 2.4,
    internalMinPctMult: 1.5,
    internalMinSwingBars: 4,
  },
  balanced: {
    atrMultiplier: 3.0,
    medianAtrFloorMult: 2.0,
    minSwingBars: 4,
    internalAtrMult: 1.8,
    internalMinPctMult: 1.15,
    internalMinSwingBars: 3,
  },
  internal: {
    atrMultiplier: 1.8,
    medianAtrFloorMult: 1.1,
    minSwingBars: 3,
    internalAtrMult: 1.2,
    internalMinPctMult: 0.75,
    internalMinSwingBars: 2,
  },
};

export const TIMEFRAME_ORDER: TimeframeId[] = ['1M', '1w', '1d', '4h', '30m', '15m', '5m'];

export const TIMEFRAME_LABELS: Record<TimeframeId, string> = {
  '5m': '5m',
  '15m': '15m',
  '30m': '30m',
  '4h': '4H',
  '1d': '1D',
  '1w': '1W',
  '1M': '1M',
};

function computeAtrSeries(candles: Candle[], period = 20): number[] {
  const atr: number[] = new Array(candles.length).fill(0);
  if (candles.length === 0) return atr;

  let prevAtr = candles[0].high - candles[0].low;
  atr[0] = prevAtr;

  for (let i = 1; i < candles.length; i++) {
    const cur = candles[i];
    const prev = candles[i - 1];
    const tr = Math.max(
      cur.high - cur.low,
      Math.abs(cur.high - prev.close),
      Math.abs(cur.low - prev.close)
    );
    if (i < period) {
      prevAtr = (prevAtr * i + tr) / (i + 1);
    } else {
      prevAtr = (prevAtr * (period - 1) + tr) / period;
    }
    atr[i] = prevAtr;
  }
  return atr;
}

function computeMedianAtrPct(candles: Candle[], atr: number[]): number {
  if (candles.length === 0) return 0.02;
  const ratios: number[] = [];
  const step = Math.max(1, Math.floor(candles.length / 250));
  for (let i = 0; i < candles.length; i += step) {
    const c = candles[i].close;
    if (c > 0 && atr[i] > 0) {
      ratios.push(atr[i] / c);
    }
  }
  if (ratios.length === 0) return 0.02;
  ratios.sort((a, b) => a - b);
  return ratios[Math.floor(ratios.length / 2)];
}

/**
 * Fixed-window recent ATR% median (latest 600 bars) used as the shared ruler for Wave Power
 * and OTE comparisons so Scanner (1000 bars) and Live Chart (1500-2500 bars) always compute
 * identical power numbers and quality scores.
 */
function computeRecentMedianAtrPct(candles: Candle[], atr: number[], windowBars = 600): number {
  if (candles.length === 0) return 0.02;
  const start = Math.max(0, candles.length - windowBars);
  const ratios: number[] = [];
  for (let i = start; i < candles.length; i++) {
    const c = candles[i].close;
    if (c > 0 && atr[i] > 0) {
      ratios.push(atr[i] / c);
    }
  }
  if (ratios.length === 0) return 0.02;
  ratios.sort((a, b) => a - b);
  return ratios[Math.floor(ratios.length / 2)];
}

/**
 * Protected-Range Market Structure Engine with Major (CHoCH M) & Minor (CHoCH m) Lifecycle:
 * - Major Trend (Protected High / Protected Low):
 *   - Breaking the trend-defining Protected Level by candle-body close triggers Major `CHoCH M`
 *     and promotes the launch pivot of the latest internal/major leg to the new opposite Protected Level.
 *   - Breaking Target High/Low in the trend direction confirms Major `BOS`.
 * - Minor Counter-Structure (`CHoCH m` strictly BEFORE `CHoCH M`):
 *   - Inside an active major [Protected, Target] range, if price forms a multi-candle counter-swing
 *     and breaks it by body close BEFORE `CHoCH M` fires, that first counter-shift is labeled `CHoCH m`.
 *   - Subsequent internal breaks before `CHoCH M` are labeled `BOS`.
 *   - Once `CHoCH M` (or Major `BOS`) fires, all minor state resets immediately — `CHoCH m` NEVER occurs after `CHoCH M`.
 * - Live Future CHoCH Targets (`pendingMajorChoch` and optional `pendingMinorChoch` pre-CHoCH m).
 */
export function analyzeMarketStructure(
  candles: Candle[],
  _timeframe: TimeframeId,
  sensitivity: SensitivityMode = 'balanced'
): StructureAnalysisResult {
  if (candles.length < 15) {
    return {
      candles,
      pivots: [],
      breaks: [],
      cycles: [],
      waveLegs: [],
      oteZones: [],
      trend: 'transition',
      wavePhase: 'Insufficient History',
      protectedHigh: null,
      protectedLow: null,
      pendingMajorChoch: null,
      pendingMinorChoch: null,
      pendingMajorBos: null,
      pendingMinorBos: null,
      lastBreak: null,
      filteredNoiseCount: 0,
      atrCurrent: 0,
    };
  }

  const cfg = SENSITIVITY_CONFIG[sensitivity];
  const atrSeries = computeAtrSeries(candles, 20);
  const atrCurrent = atrSeries[atrSeries.length - 1] || 0;
  const medianAtrPct = computeMedianAtrPct(candles, atrSeries);
  const minPct = Math.min(0.14, Math.max(0.004, medianAtrPct * cfg.medianAtrFloorMult));
  const intMinPct = Math.min(0.09, Math.max(0.0025, medianAtrPct * cfg.internalMinPctMult));

  const pivots: SwingPivot[] = [];
  const breaks: StructureBreak[] = [];

  const sweptIds = new Set<string>();
  let localExtremaCount = 0;

  const state: {
    phase: 'init' | 'active';
    trend: 'bullish' | 'bearish';
    protectedHigh: SwingPivot | null;
    protectedLow: SwingPivot | null;
    targetHigh: SwingPivot | null;
    targetLow: SwingPivot | null;
    legExtIdx: number;
    legExtPrice: number;
    legStartIdx: number;
    legStartedByChoch: boolean;
    legStartBreakLevel: number;
    legStartCandleExt: number;
    legBestClose: number;
    legStartAtr: number;
    initHighIdx: number;
    initHighPrice: number;
    initLowIdx: number;
    initLowPrice: number;
    minorFired: boolean;
    minorDir: 'bullish' | 'bearish' | null;
    minorExtIdx: number;
    minorExtPrice: number;
    minorTarget: SwingPivot | null;
    minorProt: SwingPivot | null;
  } = {
    phase: 'init',
    trend: 'bullish',
    protectedHigh: null,
    protectedLow: null,
    targetHigh: null,
    targetLow: null,
    legExtIdx: 0,
    legExtPrice: candles[0].high,
    legStartIdx: 0,
    legStartedByChoch: true,
    legStartBreakLevel: candles[0].close,
    legStartCandleExt: candles[0].high,
    legBestClose: candles[0].close,
    legStartAtr: atrSeries[0] || 0,
    initHighIdx: 0,
    initHighPrice: candles[0].high,
    initLowIdx: 0,
    initLowPrice: candles[0].low,
    minorFired: false,
    minorDir: null,
    minorExtIdx: 0,
    minorExtPrice: candles[0].low,
    minorTarget: null,
    minorProt: null,
  };

  const resetMinorState = (extIdx: number, extPrice: number) => {
    state.minorFired = false;
    state.minorDir = null;
    state.minorExtIdx = extIdx;
    state.minorExtPrice = extPrice;
    state.minorTarget = null;
    state.minorProt = null;
  };

  const scanExtremum = (
    fromIdx: number,
    toIdx: number,
    mode: 'high' | 'low'
  ): { idx: number; price: number } => {
    const start = Math.max(0, fromIdx);
    const end = Math.min(candles.length - 1, toIdx);
    if (start > end) {
      return mode === 'high'
        ? { idx: end, price: candles[end].high }
        : { idx: end, price: candles[end].low };
    }
    let bestIdx = start;
    let bestPrice = mode === 'high' ? -Infinity : Infinity;
    for (let k = start; k <= end; k++) {
      if (mode === 'high') {
        if (candles[k].high >= bestPrice) {
          bestPrice = candles[k].high;
          bestIdx = k;
        }
      } else {
        if (candles[k].low <= bestPrice) {
          bestPrice = candles[k].low;
          bestIdx = k;
        }
      }
    }
    return { idx: bestIdx, price: bestPrice };
  };

  // Finds the true Major-scale launch pivot for a Major CHoCH M breakout:
  // Always starts from the absolute extremum between the broken Protected level and candle `toIdx`,
  // and ONLY advances to a newer Higher Low (or Lower High) if price formed a full Major-threshold
  // pullback (`>= thresh` and `>= cfg.minSwingBars`) that directly launched the breakout leg.
  const findMajorLaunchExtremum = (
    fromIdx: number,
    toIdx: number,
    mode: 'high' | 'low',
    majorThresh: number
  ): { idx: number; price: number } => {
    const absExt = scanExtremum(fromIdx, toIdx, mode);
    if (toIdx - absExt.idx < cfg.minSwingBars * 2) return absExt;

    if (mode === 'low') {
      let launch = absExt;
      let runHighIdx = absExt.idx;
      let runHighPrice = candles[absExt.idx].high;
      let inPullback = false;
      let pbLowIdx = absExt.idx;
      let pbLowPrice = absExt.price;

      for (let k = absExt.idx + 1; k <= toIdx; k++) {
        const bar = candles[k];
        const localThresh = Math.max(majorThresh, (atrSeries[k] || 0) * cfg.atrMultiplier, bar.close * minPct);
        if (!inPullback) {
          if (bar.high >= runHighPrice) {
            runHighPrice = bar.high;
            runHighIdx = k;
          } else if (
            runHighPrice - launch.price >= localThresh &&
            k - runHighIdx >= cfg.minSwingBars &&
            runHighPrice - bar.low >= localThresh
          ) {
            inPullback = true;
            const pb = scanExtremum(runHighIdx + 1, k, 'low');
            pbLowIdx = pb.idx;
            pbLowPrice = pb.price;
          }
        } else {
          if (bar.low <= pbLowPrice) {
            pbLowPrice = bar.low;
            pbLowIdx = k;
          } else if (
            (k - pbLowIdx >= cfg.minSwingBars && bar.close - pbLowPrice >= localThresh) ||
            (k === toIdx && bar.close - pbLowPrice >= localThresh * 0.7)
          ) {
            launch = { idx: pbLowIdx, price: pbLowPrice };
            inPullback = false;
            runHighIdx = k;
            runHighPrice = bar.high;
          }
        }
      }
      return launch;
    } else {
      let launch = absExt;
      let runLowIdx = absExt.idx;
      let runLowPrice = candles[absExt.idx].low;
      let inBounce = false;
      let pbHighIdx = absExt.idx;
      let pbHighPrice = absExt.price;

      for (let k = absExt.idx + 1; k <= toIdx; k++) {
        const bar = candles[k];
        const localThresh = Math.max(majorThresh, (atrSeries[k] || 0) * cfg.atrMultiplier, bar.close * minPct);
        if (!inBounce) {
          if (bar.low <= runLowPrice) {
            runLowPrice = bar.low;
            runLowIdx = k;
          } else if (
            launch.price - runLowPrice >= localThresh &&
            k - runLowIdx >= cfg.minSwingBars &&
            bar.high - runLowPrice >= localThresh
          ) {
            inBounce = true;
            const pb = scanExtremum(runLowIdx + 1, k, 'high');
            pbHighIdx = pb.idx;
            pbHighPrice = pb.price;
          }
        } else {
          if (bar.high >= pbHighPrice) {
            pbHighPrice = bar.high;
            pbHighIdx = k;
          } else if (
            (k - pbHighIdx >= cfg.minSwingBars && pbHighPrice - bar.close >= localThresh) ||
            (k === toIdx && pbHighPrice - bar.close >= localThresh * 0.7)
          ) {
            launch = { idx: pbHighIdx, price: pbHighPrice };
            inBounce = false;
            runLowIdx = k;
            runLowPrice = bar.low;
          }
        }
      }
      return launch;
    }
  };

  const registerPivot = (
    idx: number,
    price: number,
    type: 'high' | 'low',
    regime: 'bullish' | 'bearish',
    tier: 'major' | 'minor' = 'major'
  ): SwingPivot => {
    const prev = pivots.length > 0 ? pivots[pivots.length - 1] : null;
    if (prev && prev.type === type) {
      if (prev.index === idx) {
        if (tier === 'major' && prev.tier === 'minor') {
          prev.tier = 'major';
          prev.regime = regime;
        }
        return prev;
      }
      // Never let a minor pullback pivot overwrite a confirmed major active-TF pivot,
      // and never return the older unrelated major pivot as the minor target/protected pivot
      if ((prev.tier ?? 'major') === 'major' && tier === 'minor') {
        const delta = Math.abs(price - prev.price);
        const displacementPct = (delta / Math.max(prev.price, 1e-9)) * 100;
        const displacementAtr = delta / Math.max(atrSeries[idx] || 1, 1e-9);
        return {
          id: `piv-minor-${type}-${idx}`,
          index: idx,
          time: candles[idx].time,
          price,
          type,
          label: type === 'high' ? (price >= prev.price ? 'HH' : 'LH') : price >= prev.price ? 'HL' : 'LL',
          regime,
          tier: 'minor',
          isProtected: false,
          displacementPct: Number(displacementPct.toFixed(2)),
          displacementAtr: Number(displacementAtr.toFixed(2)),
        };
      }
      const replacePrev =
        (type === 'high' && price >= prev.price) ||
        (type === 'low' && price <= prev.price);
      if (!replacePrev) {
        return prev;
      }
      // Compare against the prior same-type pivot before replacing `prev`
      let priorSamePrice: number | null = null;
      for (let j = pivots.length - 2; j >= 0; j--) {
        if (pivots[j].type === type) {
          priorSamePrice = pivots[j].price;
          break;
        }
      }
      const prevBefore = pivots.length >= 2 ? pivots[pivots.length - 2] : null;
      const delta = prevBefore ? Math.abs(price - prevBefore.price) : 0;
      const displacementPct = prevBefore ? (delta / Math.max(prevBefore.price, 1e-9)) * 100 : 0;
      const displacementAtr = prevBefore ? delta / Math.max(atrSeries[idx] || 1, 1e-9) : 0;
      const label: PivotLabel =
        type === 'high'
          ? priorSamePrice === null
            ? 'SH'
            : price >= priorSamePrice
              ? 'HH'
              : 'LH'
          : priorSamePrice === null
            ? 'SL'
            : price >= priorSamePrice
              ? 'HL'
              : 'LL';

      const effectiveTier: 'major' | 'minor' =
        (prev.tier ?? 'major') === 'major' || tier === 'major' ? 'major' : 'minor';

      const replacement: SwingPivot = {
        id: `piv-${type}-${idx}`,
        index: idx,
        time: candles[idx].time,
        price,
        type,
        label,
        regime,
        tier: effectiveTier,
        isProtected: false,
        displacementPct: Number(displacementPct.toFixed(2)),
        displacementAtr: Number(displacementAtr.toFixed(2)),
      };
      pivots[pivots.length - 1] = replacement;
      return replacement;
    }

    let priorSamePrice: number | null = null;
    for (let j = pivots.length - 1; j >= 0; j--) {
      if (pivots[j].type === type) {
        priorSamePrice = pivots[j].price;
        break;
      }
    }

    const delta = prev ? Math.abs(price - prev.price) : 0;
    const displacementPct = prev ? (delta / Math.max(prev.price, 1e-9)) * 100 : 0;
    const displacementAtr = prev ? delta / Math.max(atrSeries[idx] || 1, 1e-9) : 0;

    const label: PivotLabel =
      type === 'high'
        ? priorSamePrice === null
          ? 'SH'
          : price >= priorSamePrice
            ? 'HH'
            : 'LH'
        : priorSamePrice === null
          ? 'SL'
          : price >= priorSamePrice
            ? 'HL'
            : 'LL';

    const pivot: SwingPivot = {
      id: `piv-${type}-${idx}`,
      index: idx,
      time: candles[idx].time,
      price,
      type,
      label,
      regime,
      tier,
      isProtected: false,
      displacementPct: Number(displacementPct.toFixed(2)),
      displacementAtr: Number(displacementAtr.toFixed(2)),
    };

    pivots.push(pivot);
    return pivot;
  };

  for (let i = 1; i < candles.length; i++) {
    const c = candles[i];
    const thresh = Math.max(atrSeries[i] * cfg.atrMultiplier, c.close * minPct);
    const intThresh = Math.max(atrSeries[i] * cfg.internalAtrMult, c.close * intMinPct);

    if (i < candles.length - 1) {
      const prev = candles[i - 1];
      const next = candles[i + 1];
      if ((c.high >= prev.high && c.high > next.high) || (c.low <= prev.low && c.low < next.low)) {
        localExtremaCount++;
      }
    }

    if (state.phase === 'init') {
      if (c.high >= state.initHighPrice) {
        state.initHighPrice = c.high;
        state.initHighIdx = i;
      }
      if (c.low <= state.initLowPrice) {
        state.initLowPrice = c.low;
        state.initLowIdx = i;
      }

      if (
        state.initHighPrice - state.initLowPrice >= thresh &&
        Math.abs(state.initHighIdx - state.initLowIdx) >= cfg.minSwingBars
      ) {
        state.phase = 'active';
        if (state.initLowIdx < state.initHighIdx) {
          state.trend = 'bullish';
          state.protectedLow = registerPivot(
            state.initLowIdx,
            state.initLowPrice,
            'low',
            'bullish'
          );
          state.targetHigh = null;
          state.legExtIdx = state.initHighIdx;
          state.legExtPrice = state.initHighPrice;
          state.legBestClose = candles[state.initHighIdx].close;
          state.legStartAtr = atrSeries[state.initHighIdx] || 0;
          resetMinorState(state.initHighIdx, state.initHighPrice);
        } else {
          state.trend = 'bearish';
          state.protectedHigh = registerPivot(
            state.initHighIdx,
            state.initHighPrice,
            'high',
            'bearish'
          );
          state.targetLow = null;
          state.legExtIdx = state.initLowIdx;
          state.legExtPrice = state.initLowPrice;
          state.legBestClose = candles[state.initLowIdx].close;
          state.legStartAtr = atrSeries[state.initLowIdx] || 0;
          resetMinorState(state.initLowIdx, state.initLowPrice);
        }
      }
      continue;
    }

    const isBearishBosClose = (bar: Candle, level: number, atrVal: number): boolean =>
      bar.close < level ||
      (level - bar.low >= atrVal * 0.5 && bar.close - level <= level * 0.00025);
    const isBullishBosClose = (bar: Candle, level: number, atrVal: number): boolean =>
      bar.close > level ||
      (bar.high - level >= atrVal * 0.5 && level - bar.close <= level * 0.00025);

    if (state.trend === 'bearish') {
      const targetLow = state.targetLow;
      const protectedHigh = state.protectedHigh;

      // 1. Major Bearish BOS (close below confirmed Target Low)
      if (targetLow && isBearishBosClose(c, targetLow.price, atrSeries[i] || 0)) {
        // Check whether price formed a genuine sustained multi-wave counter-trend pullback trend
        // (>= 2 bullish internal BOS continuations after CHoCH m) vs a single failed CHoCH m blip.
        let sustainedCounterBosCount = 0;
        for (let j = breaks.length - 1; j >= 0; j--) {
          const prevBrk = breaks[j];
          if (prevBrk.breakIndex < state.legStartIdx) break;
          if (prevBrk.isInternal && prevBrk.type === 'BOS' && prevBrk.direction === 'bullish') {
            sustainedCounterBosCount++;
          }
        }
        const keepSustainedPullback = sustainedCounterBosCount >= 2;

        // Keep historical wick sweeps even when a later BOS removes minor breaks;
        // if a sustained multi-wave pullback trend existed, preserve its bullish pullback breaks & pivots.
        for (let j = breaks.length - 1; j >= 0; j--) {
          const prevBrk = breaks[j];
          if (prevBrk.breakIndex < state.legStartIdx) break;
          if (keepSustainedPullback) {
            // Preserve both the sustained counter-trend pullback wave AND its internal bearish
            // reversal/continuation breaks descending from the pullback peak to the Major BOS.
          } else if (
            prevBrk.type === 'CHoCH m' ||
            (prevBrk.isInternal && prevBrk.type === 'BOS')
          ) {
            breaks.splice(j, 1);
          }
        }
        if (!keepSustainedPullback) {
          for (let j = pivots.length - 1; j >= 0; j--) {
            if (pivots[j].index < state.legStartIdx) break;
            if (pivots[j].tier === 'minor') {
              pivots.splice(j, 1);
            }
          }
        }

        // Advance Protected High strictly to the TRUE absolute highest candle between the broken swing low and the BOS candle.
        // Exception (sweep-retest BOS): if price first swept below targetLow (CHoCH / Liq) and rebounded by >= 1.5x major
        // threshold before the body-close BOS, anchor to the post-sweep rebound peak (only when > 3x ATR so daily keeps macro peak).
        let peak = scanExtremum(targetLow.index + 1, i, 'high');
        if (sweptIds.has(targetLow.id)) {
          let firstSweepIdx = -1;
          for (let k = targetLow.index + 1; k < i; k++) {
            if (candles[k].low < targetLow.price) {
              firstSweepIdx = k;
              break;
            }
          }
          if (firstSweepIdx > targetLow.index && i - firstSweepIdx >= cfg.minSwingBars * 2) {
            const postSweepPeak = scanExtremum(firstSweepIdx + 1, i, 'high');
            const sweepLow = scanExtremum(firstSweepIdx, postSweepPeak.idx, 'low');
            if (
              postSweepPeak.idx > firstSweepIdx &&
              postSweepPeak.price - sweepLow.price >= thresh * 1.5 &&
              postSweepPeak.price - sweepLow.price >= (atrSeries[i] || 0) * 2.5 &&
              _timeframe !== '1d'
            ) {
              peak = postSweepPeak;
            }
          }
        }
        if (peak.idx > targetLow.index && peak.price > -Infinity) {
          let highestBodyClose = -Infinity;
          for (let k = targetLow.index + 1; k < i; k++) {
            if (candles[k].close > highestBodyClose) highestBodyClose = candles[k].close;
          }
          const bodyRebound = highestBodyClose > -Infinity ? highestBodyClose - targetLow.price : 0;
          const atrNow = atrSeries[i] || 0;
          const qualifiesMajorProt =
            !state.protectedHigh ||
            bodyRebound >= thresh ||
            (bodyRebound >= Math.max(thresh * 0.72, atrNow * 2.1) && i - peak.idx >= 2);
          if (qualifiesMajorProt) {
            state.protectedHigh = registerPivot(peak.idx, peak.price, 'high', 'bearish', 'major');
          }
        }

        breaks.push({
          id: `brk-BOS-${i}`,
          type: 'BOS',
          direction: 'bearish',
          pivotId: targetLow.id,
          pivotIndex: targetLow.index,
          pivotTime: targetLow.time,
          breakIndex: i,
          breakTime: c.time,
          level: targetLow.price,
          breakClose: c.close,
          breakWick: c.low,
          bodyConfirmed: true,
          note: `Candle body closed at ${formatCompact(c.close)} below swing low ${formatCompact(targetLow.price)}, confirming bearish BOS continuation.`,
        });

        state.targetLow = null;
        state.legExtIdx = i;
        state.legExtPrice = c.low;
        state.legStartIdx = i;
        state.legStartedByChoch = false;
        state.legStartBreakLevel = targetLow.price;
        state.legStartCandleExt = c.low;
        state.legBestClose = c.close;
        state.legStartAtr = atrSeries[i] || 0;
        resetMinorState(i, c.high);
        continue;
      }

      // 2. Major Bullish CHoCH M (close above Protected High)
      if (protectedHigh && c.close > protectedHigh.price) {
        // Anchor the new Major Protected Low to the true Major-scale launch trough
        // (advancing from absolute low ONLY if a full major-threshold pullback launched the breakout leg).
        const trough = findMajorLaunchExtremum(protectedHigh.index + 1, i, 'low', thresh);
        if (trough.idx <= i && trough.price < Infinity) {
          state.protectedLow = registerPivot(trough.idx, trough.price, 'low', 'bullish', 'major');
        }

        breaks.push({
          id: `brk-CHoCHM-${i}`,
          type: 'CHoCH M',
          direction: 'bullish',
          pivotId: protectedHigh.id,
          pivotIndex: protectedHigh.index,
          pivotTime: protectedHigh.time,
          breakIndex: i,
          breakTime: c.time,
          level: protectedHigh.price,
          breakClose: c.close,
          breakWick: c.high,
          bodyConfirmed: true,
          note: `Candle body closed at ${formatCompact(c.close)} above Protected High ${formatCompact(protectedHigh.price)}, confirming Major Bullish CHoCH M.`,
        });

        state.trend = 'bullish';
        state.protectedHigh = null;
        state.targetLow = null;
        state.targetHigh = null;
        state.legExtIdx = i;
        state.legExtPrice = c.high;
        state.legStartIdx = i;
        state.legStartedByChoch = true;
        state.legStartBreakLevel = protectedHigh.price;
        state.legStartCandleExt = c.high;
        state.legBestClose = c.close;
        state.legStartAtr = atrSeries[i] || 0;
        // Once CHoCH M happens, minor phase ends completely
        resetMinorState(i, c.low);
        continue;
      }

      // 3. Liquidity wick sweeps on Major Levels
      if (targetLow && c.low < targetLow.price && c.close >= targetLow.price && !sweptIds.has(targetLow.id)) {
        sweptIds.add(targetLow.id);
        breaks.push({
          id: `liq-dn-${i}`,
          type: 'CHoCH / Liq',
          sweptLevel: 'BOS',
          direction: 'bearish',
          pivotId: targetLow.id,
          pivotIndex: targetLow.index,
          pivotTime: targetLow.time,
          breakIndex: i,
          breakTime: c.time,
          level: targetLow.price,
          breakClose: c.close,
          breakWick: c.low,
          bodyConfirmed: false,
          note: `Lower wick swept sell-side liquidity at ${formatCompact(c.low)} below ${formatCompact(targetLow.price)}, while body closed inside.`,
        });
      }
      if (
        protectedHigh &&
        c.high > protectedHigh.price &&
        c.close <= protectedHigh.price &&
        !sweptIds.has(protectedHigh.id)
      ) {
        sweptIds.add(protectedHigh.id);
        breaks.push({
          id: `liq-up-${i}`,
          type: 'CHoCH / Liq',
          sweptLevel: 'CHoCH M',
          direction: 'bullish',
          pivotId: protectedHigh.id,
          pivotIndex: protectedHigh.index,
          pivotTime: protectedHigh.time,
          breakIndex: i,
          breakTime: c.time,
          level: protectedHigh.price,
          breakClose: c.close,
          breakWick: c.high,
          bodyConfirmed: false,
          note: `Upper wick swept buy-side liquidity at ${formatCompact(c.high)} above Protected High ${formatCompact(protectedHigh.price)}, while body closed inside.`,
        });
      }

      // 4. Confirm Major Target Low OR evaluate Minor internal structure inside [Target Low, Protected High]
      if (!state.targetLow) {
        if (c.close < state.legBestClose) {
          state.legBestClose = c.close;
        }
        if (c.low <= state.legExtPrice) {
          state.legExtPrice = c.low;
          state.legExtIdx = i;
        } else {
          const legHeight = protectedHigh ? protectedHigh.price - state.legExtPrice : 0;
          const retraceWick = c.high - state.legExtPrice;
          const retraceClose = c.close - state.legExtPrice;
          const atrNow = atrSeries[i] || 0;
          const atrRef = Math.max(atrNow, state.legStartAtr);
          const postBreakBodyExt = state.legStartBreakLevel - state.legBestClose;
          const postBreakWickExt = state.legStartBreakLevel - state.legExtPrice;
          // Require genuine post-BOS expansion beyond the broken swing level before locking a new Major BOS target,
          // preventing shallow 1-bar micro-pokes and flat sideways consolidations from demoting Protected High (CHoCH M).
          const hasConfirmedBosFollowThrough =
            state.legStartedByChoch ||
            postBreakBodyExt >= atrRef * 0.55 ||
            postBreakWickExt >= Math.max(thresh * 0.55, atrRef * 1.5);
          const meetsAtrPullback =
            hasConfirmedBosFollowThrough &&
            i - state.legExtIdx >= cfg.minSwingBars &&
            retraceClose >= thresh;
          // Universal 38.2% Fibonacci pullback rule: once a genuine post-CHoCH/BOS impulse leg
          // retraces >= 38.2%, its extremum locks in as a confirmed BOS target for subsequent continuation.
          const hasGenuinePostBreakExpansion = state.legStartedByChoch
            ? state.legStartBreakLevel - state.legExtPrice >= atrNow * 0.5
            : state.legExtIdx - state.legStartIdx >= 2 &&
              state.legStartCandleExt - state.legExtPrice >= atrNow * 0.5;
          const meetsFib38Pullback =
            Boolean(protectedHigh) &&
            hasConfirmedBosFollowThrough &&
            hasGenuinePostBreakExpansion &&
            legHeight >= Math.max(intThresh, atrNow * 2.2) &&
            i - state.legExtIdx >= cfg.internalMinSwingBars &&
            retraceWick >= legHeight * 0.382 &&
            (retraceClose >= legHeight * 0.25 || i - state.legExtIdx >= cfg.minSwingBars);
          if (meetsAtrPullback || meetsFib38Pullback) {
            state.targetLow = registerPivot(
              state.legExtIdx,
              state.legExtPrice,
              'low',
              'bearish'
            );
            // Initialize minor counter-leg from [targetLow.index + 1 .. i] so early swing highs aren't skipped
            const initMinorHigh = scanExtremum(state.targetLow.index + 1, i, 'high');
            state.minorFired = false;
            state.minorDir = 'bullish';
            state.minorTarget = null;
            state.minorProt = state.targetLow;
            state.minorExtIdx = initMinorHigh.idx;
            state.minorExtPrice = initMinorHigh.price;
          }
        }
      } else {
        // Minor structure strictly BEFORE CHoCH M
        if (state.minorDir === 'bullish') {
          if (
            state.minorTarget &&
            c.close > state.minorTarget.price &&
            (!protectedHigh || state.minorTarget.price < protectedHigh.price)
          ) {
            const mTrough = scanExtremum(state.minorTarget.index + 1, i, 'low');
            if (mTrough.idx > state.minorTarget.index && mTrough.price < Infinity) {
              state.minorProt = registerPivot(mTrough.idx, mTrough.price, 'low', 'bullish', 'minor');
            }
            const brkType: BreakType = !state.minorFired ? 'CHoCH m' : 'BOS';
            state.minorFired = true;

            breaks.push({
              id: `brk-${brkType === 'CHoCH m' ? 'CHoCHm' : 'mBOS'}-${i}`,
              type: brkType,
              direction: 'bullish',
              pivotId: state.minorTarget.id,
              pivotIndex: state.minorTarget.index,
              pivotTime: state.minorTarget.time,
              breakIndex: i,
              breakTime: c.time,
              level: state.minorTarget.price,
              breakClose: c.close,
              breakWick: c.high,
              bodyConfirmed: true,
              isInternal: brkType === 'BOS',
              note:
                brkType === 'CHoCH m'
                  ? `Internal candle-body close at ${formatCompact(c.close)} above ${formatCompact(state.minorTarget.price)} inside major range, confirming Minor CHoCH m before CHoCH M.`
                  : `Internal bullish BOS continuation above ${formatCompact(state.minorTarget.price)} prior to Major CHoCH M.`,
            });

            state.minorTarget = null;
            state.minorExtIdx = i;
            state.minorExtPrice = c.high;
            continue;
          }

          if (
            state.minorFired &&
            state.minorProt &&
            state.minorProt.price > state.targetLow.price &&
            c.close < state.minorProt.price
          ) {
            const brokenProt = state.minorProt;
            const mPeak = scanExtremum(brokenProt.index + 1, i, 'high');
            if (mPeak.idx > brokenProt.index && mPeak.price > -Infinity) {
              state.minorProt = registerPivot(mPeak.idx, mPeak.price, 'high', 'bearish', 'minor');
            }
            breaks.push({
              id: `brk-mCHoCH-${i}`,
              type: 'CHoCH m',
              direction: 'bearish',
              pivotId: brokenProt.id,
              pivotIndex: brokenProt.index,
              pivotTime: brokenProt.time,
              breakIndex: i,
              breakTime: c.time,
              level: brokenProt.price,
              breakClose: c.close,
              breakWick: c.low,
              bodyConfirmed: true,
              isInternal: true,
              note: `Internal bearish CHoCH m below ${formatCompact(brokenProt.price)} reversing counter-trend pullback.`,
            });
            state.minorDir = 'bearish';
            state.minorTarget = null;
            state.minorExtIdx = i;
            state.minorExtPrice = c.low;
            continue;
          }

          if (!state.minorTarget) {
            if (c.high >= state.minorExtPrice) {
              state.minorExtPrice = c.high;
              state.minorExtIdx = i;
            } else {
              const dropClose = state.minorExtPrice - c.close;
              const minorLegHeight = state.minorProt
                ? Math.max(0, state.minorExtPrice - state.minorProt.price)
                : 0;
              const meetsMinorAtr =
                i - state.minorExtIdx >= cfg.internalMinSwingBars &&
                dropClose >= intThresh;
              const meetsMinorWavePullback =
                i - state.minorExtIdx >= cfg.minSwingBars &&
                minorLegHeight >= intThresh &&
                dropClose >= minorLegHeight * 0.236 &&
                dropClose >= Math.max((atrSeries[i] || 0) * 1.15, c.close * intMinPct);
              if (
                (meetsMinorAtr || meetsMinorWavePullback) &&
                (!protectedHigh || state.minorExtPrice < protectedHigh.price)
              ) {
                state.minorTarget = registerPivot(
                  state.minorExtIdx,
                  state.minorExtPrice,
                  'high',
                  'bullish',
                  'minor'
                );
              }
            }
          }
        } else if (state.minorDir === 'bearish') {
          if (state.minorTarget && c.close < state.minorTarget.price) {
            // Keep the counter-trend bullish CHoCH m ceiling anchored to the true HIGHEST high
            // after targetLow — never demote it to a weaker lower secondary bounce peak.
            const postLowPeak = scanExtremum(state.targetLow.index + 1, i, 'high');
            if (
              postLowPeak.idx > state.targetLow.index &&
              postLowPeak.price > -Infinity &&
              (!state.minorProt || postLowPeak.price >= state.minorProt.price)
            ) {
              state.minorProt = registerPivot(postLowPeak.idx, postLowPeak.price, 'high', 'bearish', 'minor');
            }
            breaks.push({
              id: `brk-mBOS-${i}`,
              type: 'BOS',
              direction: 'bearish',
              pivotId: state.minorTarget.id,
              pivotIndex: state.minorTarget.index,
              pivotTime: state.minorTarget.time,
              breakIndex: i,
              breakTime: c.time,
              level: state.minorTarget.price,
              breakClose: c.close,
              breakWick: c.low,
              bodyConfirmed: true,
              isInternal: true,
              note: `Internal bearish BOS below ${formatCompact(state.minorTarget.price)} toward Major Target Low.`,
            });
            state.minorTarget = null;
            state.minorExtIdx = i;
            state.minorExtPrice = c.low;
            continue;
          }

          if (state.minorProt && c.close > state.minorProt.price) {
            const brokenProt = state.minorProt;
            const mTrough = scanExtremum(brokenProt.index + 1, i, 'low');
            if (mTrough.idx > brokenProt.index && mTrough.price < Infinity) {
              state.minorProt = registerPivot(mTrough.idx, mTrough.price, 'low', 'bullish', 'minor');
            }
            breaks.push({
              id: `brk-mCHoCH-${i}`,
              type: 'CHoCH m',
              direction: 'bullish',
              pivotId: brokenProt.id,
              pivotIndex: brokenProt.index,
              pivotTime: brokenProt.time,
              breakIndex: i,
              breakTime: c.time,
              level: brokenProt.price,
              breakClose: c.close,
              breakWick: c.high,
              bodyConfirmed: true,
              isInternal: true,
              note: `Minor bullish CHoCH m above highest post-low peak ${formatCompact(brokenProt.price)} inside major range.`,
            });
            state.minorDir = 'bullish';
            state.minorTarget = null;
            state.minorExtIdx = i;
            state.minorExtPrice = c.high;
            continue;
          }

          if (!state.minorTarget) {
            if (c.low <= state.minorExtPrice) {
              state.minorExtPrice = c.low;
              state.minorExtIdx = i;
            } else if (
              i - state.minorExtIdx >= cfg.internalMinSwingBars &&
              c.close - state.minorExtPrice >= intThresh &&
              state.minorExtPrice > state.targetLow.price
            ) {
              state.minorTarget = registerPivot(
                state.minorExtIdx,
                state.minorExtPrice,
                'low',
                'bearish',
                'minor'
              );
            }
          }
        }
      }
    } else {
      // Major Bullish trend
      const targetHigh = state.targetHigh;
      const protectedLow = state.protectedLow;

      // 1. Major Bullish BOS (close above confirmed Target High)
      if (targetHigh && isBullishBosClose(c, targetHigh.price, atrSeries[i] || 0)) {
        // Check whether price formed a genuine sustained multi-wave counter-trend pullback trend
        // (>= 2 bearish internal BOS continuations after CHoCH m) vs a single failed CHoCH m blip.
        let sustainedCounterBosCount = 0;
        for (let j = breaks.length - 1; j >= 0; j--) {
          const prevBrk = breaks[j];
          if (prevBrk.breakIndex < state.legStartIdx) break;
          if (prevBrk.isInternal && prevBrk.type === 'BOS' && prevBrk.direction === 'bearish') {
            sustainedCounterBosCount++;
          }
        }
        const keepSustainedPullback = sustainedCounterBosCount >= 2;

        for (let j = breaks.length - 1; j >= 0; j--) {
          const prevBrk = breaks[j];
          if (prevBrk.breakIndex < state.legStartIdx) break;
          if (keepSustainedPullback) {
            // Preserve both the sustained counter-trend pullback wave AND its internal bullish
            // reversal/continuation breaks rising from the pullback trough to the Major BOS.
          } else if (
            prevBrk.type === 'CHoCH m' ||
            (prevBrk.isInternal && prevBrk.type === 'BOS')
          ) {
            breaks.splice(j, 1);
          }
        }
        if (!keepSustainedPullback) {
          for (let j = pivots.length - 1; j >= 0; j--) {
            if (pivots[j].index < state.legStartIdx) break;
            if (pivots[j].tier === 'minor') {
              pivots.splice(j, 1);
            }
          }
        }

        // Advance Protected Low strictly to the TRUE absolute lowest candle between the broken swing high and the BOS candle.
        // Exception (sweep-retest BOS on intraday TFs): if price first swept above targetHigh and pulled back by >= 1.5x major
        // threshold before the body-close BOS, anchor to the post-sweep pullback trough.
        let trough = scanExtremum(targetHigh.index + 1, i, 'low');
        if (sweptIds.has(targetHigh.id)) {
          let firstSweepIdx = -1;
          for (let k = targetHigh.index + 1; k < i; k++) {
            if (candles[k].high > targetHigh.price) {
              firstSweepIdx = k;
              break;
            }
          }
          if (firstSweepIdx > targetHigh.index && i - firstSweepIdx >= cfg.minSwingBars * 2) {
            const postSweepTrough = scanExtremum(firstSweepIdx + 1, i, 'low');
            const sweepHigh = scanExtremum(firstSweepIdx, postSweepTrough.idx, 'high');
            if (
              postSweepTrough.idx > firstSweepIdx &&
              sweepHigh.price - postSweepTrough.price >= thresh * 1.5 &&
              sweepHigh.price - postSweepTrough.price >= (atrSeries[i] || 0) * 2.5 &&
              _timeframe !== '1d'
            ) {
              trough = postSweepTrough;
            }
          }
        }
        if (trough.idx > targetHigh.index && trough.price < Infinity) {
          let lowestBodyClose = Infinity;
          for (let k = targetHigh.index + 1; k < i; k++) {
            if (candles[k].close < lowestBodyClose) lowestBodyClose = candles[k].close;
          }
          const bodyPullback = lowestBodyClose < Infinity ? targetHigh.price - lowestBodyClose : 0;
          const atrNow = atrSeries[i] || 0;
          const qualifiesMajorProt =
            !state.protectedLow ||
            bodyPullback >= thresh ||
            (bodyPullback >= Math.max(thresh * 0.72, atrNow * 2.1) && i - trough.idx >= 2);
          if (qualifiesMajorProt) {
            state.protectedLow = registerPivot(trough.idx, trough.price, 'low', 'bullish', 'major');
          }
        }

        breaks.push({
          id: `brk-BOS-${i}`,
          type: 'BOS',
          direction: 'bullish',
          pivotId: targetHigh.id,
          pivotIndex: targetHigh.index,
          pivotTime: targetHigh.time,
          breakIndex: i,
          breakTime: c.time,
          level: targetHigh.price,
          breakClose: c.close,
          breakWick: c.high,
          bodyConfirmed: true,
          note: `Candle body closed at ${formatCompact(c.close)} above swing high ${formatCompact(targetHigh.price)}, confirming bullish BOS continuation.`,
        });

        state.targetHigh = null;
        state.legExtIdx = i;
        state.legExtPrice = c.high;
        state.legStartIdx = i;
        state.legStartedByChoch = false;
        state.legStartBreakLevel = targetHigh.price;
        state.legStartCandleExt = c.high;
        state.legBestClose = c.close;
        state.legStartAtr = atrSeries[i] || 0;
        resetMinorState(i, c.low);
        continue;
      }

      // 2. Major Bearish CHoCH M (close below Protected Low)
      if (protectedLow && c.close < protectedLow.price) {
        // Anchor the new Major Protected High to the true Major-scale launch peak
        // (advancing from absolute high ONLY if a full major-threshold bounce launched the breakdown leg).
        const peak = findMajorLaunchExtremum(protectedLow.index + 1, i, 'high', thresh);
        if (peak.idx <= i && peak.price > -Infinity) {
          state.protectedHigh = registerPivot(peak.idx, peak.price, 'high', 'bearish', 'major');
        }

        breaks.push({
          id: `brk-CHoCHM-${i}`,
          type: 'CHoCH M',
          direction: 'bearish',
          pivotId: protectedLow.id,
          pivotIndex: protectedLow.index,
          pivotTime: protectedLow.time,
          breakIndex: i,
          breakTime: c.time,
          level: protectedLow.price,
          breakClose: c.close,
          breakWick: c.low,
          bodyConfirmed: true,
          note: `Candle body closed at ${formatCompact(c.close)} below Protected Low ${formatCompact(protectedLow.price)}, confirming Major Bearish CHoCH M.`,
        });

        state.trend = 'bearish';
        state.protectedLow = null;
        state.targetHigh = null;
        state.targetLow = null;
        state.legExtIdx = i;
        state.legExtPrice = c.low;
        state.legStartIdx = i;
        state.legStartedByChoch = true;
        state.legStartBreakLevel = protectedLow.price;
        state.legStartCandleExt = c.low;
        state.legBestClose = c.close;
        state.legStartAtr = atrSeries[i] || 0;
        // Once CHoCH M happens, minor phase ends completely
        resetMinorState(i, c.high);
        continue;
      }

      // 3. Liquidity wick sweeps on Major Levels
      if (targetHigh && c.high > targetHigh.price && c.close <= targetHigh.price && !sweptIds.has(targetHigh.id)) {
        sweptIds.add(targetHigh.id);
        breaks.push({
          id: `liq-up-${i}`,
          type: 'CHoCH / Liq',
          sweptLevel: 'BOS',
          direction: 'bullish',
          pivotId: targetHigh.id,
          pivotIndex: targetHigh.index,
          pivotTime: targetHigh.time,
          breakIndex: i,
          breakTime: c.time,
          level: targetHigh.price,
          breakClose: c.close,
          breakWick: c.high,
          bodyConfirmed: false,
          note: `Upper wick swept buy-side liquidity at ${formatCompact(c.high)} above ${formatCompact(targetHigh.price)}, while body closed inside.`,
        });
      }
      if (
        protectedLow &&
        c.low < protectedLow.price &&
        c.close >= protectedLow.price &&
        !sweptIds.has(protectedLow.id)
      ) {
        sweptIds.add(protectedLow.id);
        breaks.push({
          id: `liq-dn-${i}`,
          type: 'CHoCH / Liq',
          sweptLevel: 'CHoCH M',
          direction: 'bearish',
          pivotId: protectedLow.id,
          pivotIndex: protectedLow.index,
          pivotTime: protectedLow.time,
          breakIndex: i,
          breakTime: c.time,
          level: protectedLow.price,
          breakClose: c.close,
          breakWick: c.low,
          bodyConfirmed: false,
          note: `Lower wick swept sell-side liquidity at ${formatCompact(c.low)} below Protected Low ${formatCompact(protectedLow.price)}, while body closed inside.`,
        });
      }

      // 4. Confirm Major Target High OR evaluate Minor internal structure inside [Protected Low, Target High]
      if (!state.targetHigh) {
        if (c.close > state.legBestClose) {
          state.legBestClose = c.close;
        }
        if (c.high >= state.legExtPrice) {
          state.legExtPrice = c.high;
          state.legExtIdx = i;
        } else {
          const legHeight = protectedLow ? state.legExtPrice - protectedLow.price : 0;
          const retraceWick = state.legExtPrice - c.low;
          const retraceClose = state.legExtPrice - c.close;
          const atrNow = atrSeries[i] || 0;
          const atrRef = Math.max(atrNow, state.legStartAtr);
          const postBreakBodyExt = state.legBestClose - state.legStartBreakLevel;
          const postBreakWickExt = state.legExtPrice - state.legStartBreakLevel;
          // Require genuine post-BOS expansion beyond the broken swing level before locking a new Major BOS target,
          // preventing shallow 1-bar micro-pokes and flat sideways consolidations from advancing Protected Low (CHoCH M).
          const hasConfirmedBosFollowThrough =
            state.legStartedByChoch ||
            postBreakBodyExt >= atrRef * 0.55 ||
            postBreakWickExt >= Math.max(thresh * 0.55, atrRef * 1.5);
          const meetsAtrPullback =
            hasConfirmedBosFollowThrough &&
            i - state.legExtIdx >= cfg.minSwingBars &&
            retraceClose >= thresh;
          // Universal 38.2% Fibonacci pullback rule: once a genuine post-CHoCH/BOS impulse leg
          // retraces >= 38.2%, its extremum locks in as a confirmed BOS target for subsequent continuation.
          const hasGenuinePostBreakExpansion = state.legStartedByChoch
            ? state.legExtPrice - state.legStartBreakLevel >= atrNow * 0.5
            : state.legExtIdx - state.legStartIdx >= 2 &&
              state.legExtPrice - state.legStartCandleExt >= atrNow * 0.5;
          const meetsFib38Pullback =
            Boolean(protectedLow) &&
            hasConfirmedBosFollowThrough &&
            hasGenuinePostBreakExpansion &&
            legHeight >= Math.max(intThresh, atrNow * 2.2) &&
            i - state.legExtIdx >= cfg.internalMinSwingBars &&
            retraceWick >= legHeight * 0.382 &&
            (retraceClose >= legHeight * 0.25 || i - state.legExtIdx >= cfg.minSwingBars);
          if (meetsAtrPullback || meetsFib38Pullback) {
            state.targetHigh = registerPivot(
              state.legExtIdx,
              state.legExtPrice,
              'high',
              'bullish'
            );
            // Initialize minor counter-leg from [targetHigh.index + 1 .. i] so early lows aren't skipped
            const initMinorLow = scanExtremum(state.targetHigh.index + 1, i, 'low');
            state.minorFired = false;
            state.minorDir = 'bearish';
            state.minorTarget = null;
            state.minorProt = state.targetHigh;
            state.minorExtIdx = initMinorLow.idx;
            state.minorExtPrice = initMinorLow.price;
          }
        }
      } else {
        // Minor structure strictly BEFORE CHoCH M
        if (state.minorDir === 'bearish') {
          if (
            state.minorTarget &&
            c.close < state.minorTarget.price &&
            (!protectedLow || state.minorTarget.price > protectedLow.price)
          ) {
            const mPeak = scanExtremum(state.minorTarget.index + 1, i, 'high');
            if (mPeak.idx > state.minorTarget.index && mPeak.price > -Infinity) {
              state.minorProt = registerPivot(mPeak.idx, mPeak.price, 'high', 'bearish', 'minor');
            }
            const brkType: BreakType = !state.minorFired ? 'CHoCH m' : 'BOS';
            state.minorFired = true;

            breaks.push({
              id: `brk-${brkType === 'CHoCH m' ? 'CHoCHm' : 'mBOS'}-${i}`,
              type: brkType,
              direction: 'bearish',
              pivotId: state.minorTarget.id,
              pivotIndex: state.minorTarget.index,
              pivotTime: state.minorTarget.time,
              breakIndex: i,
              breakTime: c.time,
              level: state.minorTarget.price,
              breakClose: c.close,
              breakWick: c.low,
              bodyConfirmed: true,
              isInternal: brkType === 'BOS',
              note:
                brkType === 'CHoCH m'
                  ? `Internal candle-body close at ${formatCompact(c.close)} below ${formatCompact(state.minorTarget.price)} inside major range, confirming Minor CHoCH m before CHoCH M.`
                  : `Internal bearish BOS continuation below ${formatCompact(state.minorTarget.price)} prior to Major CHoCH M.`,
            });

            state.minorTarget = null;
            state.minorExtIdx = i;
            state.minorExtPrice = c.low;
            continue;
          }

          if (
            state.minorFired &&
            state.minorProt &&
            state.minorProt.price < state.targetHigh.price &&
            c.close > state.minorProt.price
          ) {
            const brokenProt = state.minorProt;
            const mTrough = scanExtremum(brokenProt.index + 1, i, 'low');
            if (mTrough.idx > brokenProt.index && mTrough.price < Infinity) {
              state.minorProt = registerPivot(mTrough.idx, mTrough.price, 'low', 'bullish', 'minor');
            }
            breaks.push({
              id: `brk-mCHoCH-${i}`,
              type: 'CHoCH m',
              direction: 'bullish',
              pivotId: brokenProt.id,
              pivotIndex: brokenProt.index,
              pivotTime: brokenProt.time,
              breakIndex: i,
              breakTime: c.time,
              level: brokenProt.price,
              breakClose: c.close,
              breakWick: c.high,
              bodyConfirmed: true,
              isInternal: true,
              note: `Internal bullish CHoCH m above ${formatCompact(brokenProt.price)} reversing counter-trend pullback.`,
            });
            state.minorDir = 'bullish';
            state.minorTarget = null;
            state.minorExtIdx = i;
            state.minorExtPrice = c.high;
            continue;
          }

          if (!state.minorTarget) {
            if (c.low <= state.minorExtPrice) {
              state.minorExtPrice = c.low;
              state.minorExtIdx = i;
            } else {
              const bounceClose = c.close - state.minorExtPrice;
              const minorLegHeight = state.minorProt
                ? Math.max(0, state.minorProt.price - state.minorExtPrice)
                : 0;
              const meetsMinorAtr =
                i - state.minorExtIdx >= cfg.internalMinSwingBars &&
                bounceClose >= intThresh;
              const meetsMinorWaveBounce =
                i - state.minorExtIdx >= cfg.minSwingBars &&
                minorLegHeight >= intThresh &&
                bounceClose >= minorLegHeight * 0.236 &&
                bounceClose >= Math.max((atrSeries[i] || 0) * 1.15, c.close * intMinPct);
              if (
                (meetsMinorAtr || meetsMinorWaveBounce) &&
                (!protectedLow || state.minorExtPrice > protectedLow.price)
              ) {
                state.minorTarget = registerPivot(
                  state.minorExtIdx,
                  state.minorExtPrice,
                  'low',
                  'bearish',
                  'minor'
                );
              }
            }
          }
        } else if (state.minorDir === 'bullish') {
          if (state.minorTarget && c.close > state.minorTarget.price) {
            // Keep the counter-trend bearish CHoCH m floor anchored to the true LOWEST low
            // after targetHigh — never promote it to a weaker higher secondary dip.
            const postHighTrough = scanExtremum(state.targetHigh.index + 1, i, 'low');
            if (
              postHighTrough.idx > state.targetHigh.index &&
              postHighTrough.price < Infinity &&
              (!state.minorProt || postHighTrough.price <= state.minorProt.price)
            ) {
              state.minorProt = registerPivot(postHighTrough.idx, postHighTrough.price, 'low', 'bullish', 'minor');
            }
            breaks.push({
              id: `brk-mBOS-${i}`,
              type: 'BOS',
              direction: 'bullish',
              pivotId: state.minorTarget.id,
              pivotIndex: state.minorTarget.index,
              pivotTime: state.minorTarget.time,
              breakIndex: i,
              breakTime: c.time,
              level: state.minorTarget.price,
              breakClose: c.close,
              breakWick: c.high,
              bodyConfirmed: true,
              isInternal: true,
              note: `Internal bullish BOS above ${formatCompact(state.minorTarget.price)} toward Major Target High.`,
            });
            state.minorTarget = null;
            state.minorExtIdx = i;
            state.minorExtPrice = c.high;
            continue;
          }

          if (state.minorProt && c.close < state.minorProt.price) {
            const brokenProt = state.minorProt;
            const mPeak = scanExtremum(brokenProt.index + 1, i, 'high');
            if (mPeak.idx > brokenProt.index && mPeak.price > -Infinity) {
              state.minorProt = registerPivot(mPeak.idx, mPeak.price, 'high', 'bearish', 'minor');
            }
            breaks.push({
              id: `brk-mCHoCH-${i}`,
              type: 'CHoCH m',
              direction: 'bearish',
              pivotId: brokenProt.id,
              pivotIndex: brokenProt.index,
              pivotTime: brokenProt.time,
              breakIndex: i,
              breakTime: c.time,
              level: brokenProt.price,
              breakClose: c.close,
              breakWick: c.low,
              bodyConfirmed: true,
              isInternal: true,
              note: `Minor bearish CHoCH m below lowest post-high trough ${formatCompact(brokenProt.price)} inside major range.`,
            });
            state.minorDir = 'bearish';
            state.minorTarget = null;
            state.minorExtIdx = i;
            state.minorExtPrice = c.low;
            continue;
          }

          if (!state.minorTarget) {
            if (c.high >= state.minorExtPrice) {
              state.minorExtPrice = c.high;
              state.minorExtIdx = i;
            } else if (
              i - state.minorExtIdx >= cfg.internalMinSwingBars &&
              state.minorExtPrice - c.close >= intThresh &&
              state.minorExtPrice < state.targetHigh.price
            ) {
              state.minorTarget = registerPivot(
                state.minorExtIdx,
                state.minorExtPrice,
                'high',
                'bullish',
                'minor'
              );
            }
          }
        }
      }
    }
  }

  // Mark the active Protected High / Protected Low pivot cleanly
  for (const p of pivots) {
    p.isProtected = false;
  }
  if (state.trend === 'bullish') {
    if (state.protectedLow) state.protectedLow.isProtected = true;
    state.protectedHigh = state.targetHigh;
  } else {
    if (state.protectedHigh) state.protectedHigh.isProtected = true;
    state.protectedLow = state.targetLow;
  }

  // Build Live Future CHoCH & BOS Projections (next major/minor levels that can break)
  let pendingMajorChoch: PendingChochTarget | null = null;
  let pendingMinorChoch: PendingChochTarget | null = null;
  let pendingMajorBos: PendingChochTarget | null = null;
  let pendingMinorBos: PendingChochTarget | null = null;

  const lastIdx = candles.length - 1;
  const lastClosePrice = candles[lastIdx].close;
  const isDistinctLevel = (lvl: number, others: Array<PendingChochTarget | null>): boolean =>
    others.every((o) => !o || Math.abs(lvl - o.level) / Math.max(Math.abs(o.level), 1e-9) > 0.001);

  if (state.phase === 'active') {
    if (state.trend === 'bullish' && state.protectedLow) {
      pendingMajorChoch = {
        kind: 'CHoCH M',
        direction: 'bearish',
        pivotId: state.protectedLow.id,
        pivotIndex: state.protectedLow.index,
        pivotTime: state.protectedLow.time,
        level: state.protectedLow.price,
      };

      // Future Major Bullish BOS (confirmed targetHigh or pullback candidate leg high)
      if (state.targetHigh) {
        pendingMajorBos = {
          kind: 'BOS',
          direction: 'bullish',
          pivotId: state.targetHigh.id,
          pivotIndex: state.targetHigh.index,
          pivotTime: state.targetHigh.time,
          level: state.targetHigh.price,
        };
      } else if (
        state.legExtIdx >= 0 &&
        lastIdx - state.legExtIdx >= 1 &&
        lastClosePrice < state.legExtPrice &&
        state.legExtPrice > state.protectedLow.price
      ) {
        pendingMajorBos = {
          kind: 'BOS',
          direction: 'bullish',
          pivotId: `proj-bos-${state.legExtIdx}`,
          pivotIndex: state.legExtIdx,
          pivotTime: candles[state.legExtIdx].time,
          level: state.legExtPrice,
        };
      }

      // Universal Minor CHoCH (CHoCH m) rule for Bullish trend:
      // - Before minor counter-structure fires (or while minorDir === 'bullish'), the live CHoCH m
      //   bearish level is the true LOWEST point after the current major leg high.
      // - Once bearish minor counter-structure has fired (`minorFired && minorDir === 'bearish'`),
      //   the live CHoCH m bullish reversal level is `state.minorProt` (strictly below Major BOS).
      const anchorHighIdx = state.targetHigh ? state.targetHigh.index : state.legExtIdx;
      const anchorHighPrice = state.targetHigh ? state.targetHigh.price : state.legExtPrice;
      const lastAtr = atrSeries[lastIdx] || 0;
      const lastIntThresh = Math.max(lastAtr * cfg.internalAtrMult, lastClosePrice * intMinPct);
      const majorRangeBull = Math.max(0, anchorHighPrice - state.protectedLow.price);
      if (state.minorFired && state.minorDir === 'bearish' && state.minorProt) {
        const upperBoundCh = pendingMajorBos?.level ?? Infinity;
        if (
          state.minorProt.price < upperBoundCh &&
          state.minorProt.price > state.protectedLow.price &&
          lastClosePrice < state.minorProt.price &&
          isDistinctLevel(state.minorProt.price, [pendingMajorChoch, pendingMajorBos])
        ) {
          pendingMinorChoch = {
            kind: 'CHoCH m',
            direction: 'bullish',
            pivotId: state.minorProt.id,
            pivotIndex: state.minorProt.index,
            pivotTime: state.minorProt.time,
            level: state.minorProt.price,
          };
        }
      } else if (anchorHighIdx >= 0 && anchorHighIdx < lastIdx) {
        const postHighTrough = scanExtremum(anchorHighIdx + 1, lastIdx, 'low');
        const pullbackFromHigh = anchorHighPrice - postHighTrough.price;
        const bounceFromTrough = lastClosePrice - postHighTrough.price;
        const clearOfMajor =
          postHighTrough.price > state.protectedLow.price &&
          postHighTrough.price - state.protectedLow.price >=
            Math.max(lastAtr * 0.5, majorRangeBull * 0.06);
        const formedTrough =
          state.targetHigh !== null ||
          (pullbackFromHigh >= Math.max(lastIntThresh * 0.85, lastAtr * 1.5) &&
            lastIdx - postHighTrough.idx >= cfg.internalMinSwingBars &&
            bounceFromTrough >= Math.max(lastAtr * 0.5, pullbackFromHigh * 0.2));
        if (
          postHighTrough.idx > anchorHighIdx &&
          postHighTrough.idx < lastIdx &&
          clearOfMajor &&
          lastClosePrice > postHighTrough.price &&
          formedTrough &&
          isDistinctLevel(postHighTrough.price, [pendingMajorChoch, pendingMajorBos])
        ) {
          pendingMinorChoch = {
            kind: 'CHoCH m',
            direction: 'bearish',
            pivotId: `proj-chm-low-${postHighTrough.idx}`,
            pivotIndex: postHighTrough.idx,
            pivotTime: candles[postHighTrough.idx].time,
            level: postHighTrough.price,
          };
        }
      }

      if (state.minorFired && state.minorDir) {
        // Internal/Minor Future BOS after CHoCH m inside the active major range
        const upperBound = pendingMajorBos?.level ?? Infinity;
        const lowerBound = state.protectedLow.price;
        if (state.minorDir === 'bearish') {
          if (
            state.minorTarget &&
            state.minorTarget.price > lowerBound &&
            isDistinctLevel(state.minorTarget.price, [pendingMajorChoch, pendingMajorBos])
          ) {
            pendingMinorBos = {
              kind: 'BOS m',
              direction: 'bearish',
              pivotId: state.minorTarget.id,
              pivotIndex: state.minorTarget.index,
              pivotTime: state.minorTarget.time,
              level: state.minorTarget.price,
            };
          } else if (
            !state.minorTarget &&
            state.minorExtIdx >= 0 &&
            lastIdx - state.minorExtIdx >= 2 &&
            lastClosePrice > state.minorExtPrice &&
            state.minorExtPrice > lowerBound &&
            isDistinctLevel(state.minorExtPrice, [pendingMajorChoch, pendingMajorBos])
          ) {
            pendingMinorBos = {
              kind: 'BOS m',
              direction: 'bearish',
              pivotId: `proj-mbos-${state.minorExtIdx}`,
              pivotIndex: state.minorExtIdx,
              pivotTime: candles[state.minorExtIdx].time,
              level: state.minorExtPrice,
            };
          }
        } else if (state.minorDir === 'bullish') {
          if (
            state.minorTarget &&
            state.minorTarget.price < upperBound &&
            isDistinctLevel(state.minorTarget.price, [pendingMajorChoch, pendingMajorBos])
          ) {
            pendingMinorBos = {
              kind: 'BOS m',
              direction: 'bullish',
              pivotId: state.minorTarget.id,
              pivotIndex: state.minorTarget.index,
              pivotTime: state.minorTarget.time,
              level: state.minorTarget.price,
            };
          } else if (
            !state.minorTarget &&
            state.minorExtIdx >= 0 &&
            lastIdx - state.minorExtIdx >= 2 &&
            lastClosePrice < state.minorExtPrice &&
            state.minorExtPrice < upperBound &&
            isDistinctLevel(state.minorExtPrice, [pendingMajorChoch, pendingMajorBos])
          ) {
            pendingMinorBos = {
              kind: 'BOS m',
              direction: 'bullish',
              pivotId: `proj-mbos-${state.minorExtIdx}`,
              pivotIndex: state.minorExtIdx,
              pivotTime: candles[state.minorExtIdx].time,
              level: state.minorExtPrice,
            };
          }
        }
      }
    } else if (state.trend === 'bearish' && state.protectedHigh) {
      pendingMajorChoch = {
        kind: 'CHoCH M',
        direction: 'bullish',
        pivotId: state.protectedHigh.id,
        pivotIndex: state.protectedHigh.index,
        pivotTime: state.protectedHigh.time,
        level: state.protectedHigh.price,
      };

      // Future Major Bearish BOS (confirmed targetLow or pullback candidate leg low)
      if (state.targetLow) {
        pendingMajorBos = {
          kind: 'BOS',
          direction: 'bearish',
          pivotId: state.targetLow.id,
          pivotIndex: state.targetLow.index,
          pivotTime: state.targetLow.time,
          level: state.targetLow.price,
        };
      } else if (
        state.legExtIdx >= 0 &&
        lastIdx - state.legExtIdx >= 1 &&
        lastClosePrice > state.legExtPrice &&
        state.legExtPrice < state.protectedHigh.price
      ) {
        pendingMajorBos = {
          kind: 'BOS',
          direction: 'bearish',
          pivotId: `proj-bos-${state.legExtIdx}`,
          pivotIndex: state.legExtIdx,
          pivotTime: candles[state.legExtIdx].time,
          level: state.legExtPrice,
        };
      }

      // Universal Minor CHoCH (CHoCH m) rule for Bearish trend:
      // - Before minor counter-structure fires (or while minorDir === 'bearish'), the live CHoCH m
      //   bullish level is the true HIGHEST point after the current major leg low.
      // - Once bullish minor counter-structure has fired (`minorFired && minorDir === 'bullish'`),
      //   the live CHoCH m bearish reversal level is `state.minorProt` (strictly above Major BOS).
      const anchorLowIdx = state.targetLow ? state.targetLow.index : state.legExtIdx;
      const anchorLowPrice = state.targetLow ? state.targetLow.price : state.legExtPrice;
      const lastAtr = atrSeries[lastIdx] || 0;
      const lastIntThresh = Math.max(lastAtr * cfg.internalAtrMult, lastClosePrice * intMinPct);
      const majorRangeBear = Math.max(0, state.protectedHigh.price - anchorLowPrice);
      if (state.minorFired && state.minorDir === 'bullish' && state.minorProt) {
        const lowerBoundCh = pendingMajorBos?.level ?? -Infinity;
        if (
          state.minorProt.price > lowerBoundCh &&
          state.minorProt.price < state.protectedHigh.price &&
          lastClosePrice > state.minorProt.price &&
          isDistinctLevel(state.minorProt.price, [pendingMajorChoch, pendingMajorBos])
        ) {
          pendingMinorChoch = {
            kind: 'CHoCH m',
            direction: 'bearish',
            pivotId: state.minorProt.id,
            pivotIndex: state.minorProt.index,
            pivotTime: state.minorProt.time,
            level: state.minorProt.price,
          };
        }
      } else if (anchorLowIdx >= 0 && anchorLowIdx < lastIdx) {
        const postLowPeak = scanExtremum(anchorLowIdx + 1, lastIdx, 'high');
        const reboundFromLow = postLowPeak.price - anchorLowPrice;
        const dropFromPeak = postLowPeak.price - lastClosePrice;
        const clearOfMajor =
          postLowPeak.price < state.protectedHigh.price &&
          state.protectedHigh.price - postLowPeak.price >=
            Math.max(lastAtr * 0.5, majorRangeBear * 0.06);
        const formedPeak =
          state.targetLow !== null ||
          (reboundFromLow >= Math.max(lastIntThresh * 0.85, lastAtr * 1.5) &&
            lastIdx - postLowPeak.idx >= cfg.internalMinSwingBars &&
            dropFromPeak >= Math.max(lastAtr * 0.5, reboundFromLow * 0.2));
        if (
          postLowPeak.idx > anchorLowIdx &&
          postLowPeak.idx < lastIdx &&
          clearOfMajor &&
          lastClosePrice < postLowPeak.price &&
          formedPeak &&
          isDistinctLevel(postLowPeak.price, [pendingMajorChoch, pendingMajorBos])
        ) {
          pendingMinorChoch = {
            kind: 'CHoCH m',
            direction: 'bullish',
            pivotId: `proj-chm-high-${postLowPeak.idx}`,
            pivotIndex: postLowPeak.idx,
            pivotTime: candles[postLowPeak.idx].time,
            level: postLowPeak.price,
          };
        }
      }

      if (state.minorFired && state.minorDir) {
        // Internal/Minor Future BOS after CHoCH m inside the active major range
        const upperBound = state.protectedHigh.price;
        const lowerBound = pendingMajorBos?.level ?? -Infinity;
        if (state.minorDir === 'bullish') {
          if (
            state.minorTarget &&
            state.minorTarget.price < upperBound &&
            isDistinctLevel(state.minorTarget.price, [pendingMajorChoch, pendingMajorBos])
          ) {
            pendingMinorBos = {
              kind: 'BOS m',
              direction: 'bullish',
              pivotId: state.minorTarget.id,
              pivotIndex: state.minorTarget.index,
              pivotTime: state.minorTarget.time,
              level: state.minorTarget.price,
            };
          } else if (
            !state.minorTarget &&
            state.minorExtIdx >= 0 &&
            lastIdx - state.minorExtIdx >= 2 &&
            lastClosePrice < state.minorExtPrice &&
            state.minorExtPrice < upperBound &&
            isDistinctLevel(state.minorExtPrice, [pendingMajorChoch, pendingMajorBos])
          ) {
            pendingMinorBos = {
              kind: 'BOS m',
              direction: 'bullish',
              pivotId: `proj-mbos-${state.minorExtIdx}`,
              pivotIndex: state.minorExtIdx,
              pivotTime: candles[state.minorExtIdx].time,
              level: state.minorExtPrice,
            };
          }
        } else if (state.minorDir === 'bearish') {
          if (
            state.minorTarget &&
            state.minorTarget.price > lowerBound &&
            isDistinctLevel(state.minorTarget.price, [pendingMajorChoch, pendingMajorBos])
          ) {
            pendingMinorBos = {
              kind: 'BOS m',
              direction: 'bearish',
              pivotId: state.minorTarget.id,
              pivotIndex: state.minorTarget.index,
              pivotTime: state.minorTarget.time,
              level: state.minorTarget.price,
            };
          } else if (
            !state.minorTarget &&
            state.minorExtIdx >= 0 &&
            lastIdx - state.minorExtIdx >= 2 &&
            lastClosePrice > state.minorExtPrice &&
            state.minorExtPrice > lowerBound &&
            isDistinctLevel(state.minorExtPrice, [pendingMajorChoch, pendingMajorBos])
          ) {
            pendingMinorBos = {
              kind: 'BOS m',
              direction: 'bearish',
              pivotId: `proj-mbos-${state.minorExtIdx}`,
              pivotIndex: state.minorExtIdx,
              pivotTime: candles[state.minorExtIdx].time,
              level: state.minorExtPrice,
            };
          }
        }
      }
    }
  }

  const filteredNoiseCount = Math.max(0, localExtremaCount - pivots.length);

  // Deterministic sequential BOS numbering after each confirmed CHoCH (CHoCH / CHoCH M / CHoCH m):
  // Resets to 0 on every confirmed CHoCH in a direction and increments 1, 2, 3, ... for each
  // subsequent body-confirmed BOS in the same direction (restarting cleanly on opposite CHoCH).
  {
    let activePhaseDir: 'bullish' | 'bearish' | null = null;
    let activeBosCount = 0;
    const orderedBreaks = breaks
      .map((b, orderIdx) => ({ b, orderIdx }))
      .sort((a, b) =>
        a.b.breakIndex !== b.b.breakIndex
          ? a.b.breakIndex - b.b.breakIndex
          : a.orderIdx - b.orderIdx
      );
    for (const { b } of orderedBreaks) {
      if (!b.bodyConfirmed || b.isLowerTfOverlay) continue;
      if (b.type === 'CHoCH' || b.type === 'CHoCH M' || b.type === 'CHoCH m') {
        activePhaseDir = b.direction;
        activeBosCount = 0;
      } else if (b.type === 'BOS') {
        if (activePhaseDir !== b.direction) {
          activePhaseDir = b.direction;
          activeBosCount = 1;
        } else {
          activeBosCount += 1;
        }
        b.bosNumber = activeBosCount;
      }
    }

    // Predict the upcoming 1–2 BOS step numbers on the live active leg:
    // If both minor and major upcoming BOS align in the same direction (minor closer to price,
    // major ahead of it), number them sequentially (next, next + 1); otherwise number each for its direction.
    const nextBosNumberForDir = (dir: 'bullish' | 'bearish'): number =>
      activePhaseDir === dir ? activeBosCount + 1 : 1;

    if (
      pendingMinorBos &&
      pendingMajorBos &&
      pendingMinorBos.direction === pendingMajorBos.direction
    ) {
      const firstNext = nextBosNumberForDir(pendingMinorBos.direction);
      pendingMinorBos.bosNumber = firstNext;
      pendingMajorBos.bosNumber = firstNext + 1;
    } else {
      if (pendingMajorBos) {
        pendingMajorBos.bosNumber = nextBosNumberForDir(pendingMajorBos.direction);
      }
      if (pendingMinorBos) {
        pendingMinorBos.bosNumber = nextBosNumberForDir(pendingMinorBos.direction);
      }
    }
  }

  // Build Macro Trend Wave Frames + Pullback Consolidation Boxes (matching analyst chart framing)
  const cycles: CycleFrame[] = [];
  const confirmedBreaks = breaks.filter((b) => b.bodyConfirmed);
  const regimeSwitches = confirmedBreaks.filter((b) => b.type === 'CHoCH' || b.type === 'CHoCH M');

  if (regimeSwitches.length > 0) {
    const boundaries = [0, ...regimeSwitches.map((r) => r.pivotIndex), candles.length - 1];
    for (let k = 0; k < boundaries.length - 1; k++) {
      const sIdx = Math.max(0, boundaries[k]);
      const eIdx = Math.min(candles.length - 1, boundaries[k + 1]);
      if (eIdx - sIdx < 12) continue;

      let maxH = -Infinity;
      let minL = Infinity;
      for (let m = sIdx; m <= eIdx; m++) {
        if (candles[m].high > maxH) maxH = candles[m].high;
        if (candles[m].low < minL) minL = candles[m].low;
      }

      const segBreaks = confirmedBreaks.filter(
        (b) => !b.isInternal && b.breakIndex >= sIdx && b.breakIndex <= eIdx
      );
      const bullCount = segBreaks.filter((b) => b.direction === 'bullish').length;
      const bearCount = segBreaks.filter((b) => b.direction === 'bearish').length;
      const dirCycle: 'bullish' | 'bearish' =
        bullCount >= bearCount ? 'bullish' : 'bearish';

      cycles.push({
        id: `cycle-macro-${k}`,
        label: dirCycle === 'bullish' ? 'Bullish Wave' : 'Bearish Wave',
        direction: dirCycle,
        kind: 'macro',
        startIndex: sIdx,
        endIndex: eIdx,
        high: maxH,
        low: minL,
      });
    }
  } else if (candles.length >= 20) {
    let maxH = -Infinity;
    let minL = Infinity;
    for (let m = 0; m < candles.length; m++) {
      if (candles[m].high > maxH) maxH = candles[m].high;
      if (candles[m].low < minL) minL = candles[m].low;
    }
    cycles.push({
      id: 'cycle-macro-0',
      label: state.trend === 'bullish' ? 'Bullish Wave' : 'Bearish Wave',
      direction: state.trend,
      kind: 'macro',
      startIndex: 0,
      endIndex: candles.length - 1,
      high: maxH,
      low: minL,
    });
  }

  // Pullback Consolidation Boxes inside major BOS legs (multi-week / multi-swing corrections under BOS)
  const majorBosList = confirmedBreaks.filter((b) => !b.isInternal && b.type === 'BOS');
  for (let idx = 0; idx < majorBosList.length; idx++) {
    const b = majorBosList[idx];
    const span = b.breakIndex - b.pivotIndex;
    if (span < 14) continue;
    let maxH = -Infinity;
    let minL = Infinity;
    for (let m = b.pivotIndex; m <= b.breakIndex; m++) {
      if (candles[m].high > maxH) maxH = candles[m].high;
      if (candles[m].low < minL) minL = candles[m].low;
    }
    cycles.push({
      id: `cycle-pb-${idx}-${b.pivotIndex}`,
      label: 'Pullback Box',
      direction: b.direction === 'bullish' ? 'bearish' : 'bullish',
      kind: 'pullback',
      startIndex: b.pivotIndex,
      endIndex: b.breakIndex,
      high: maxH,
      low: minL,
    });
  }

  const lastConfirmedBreak =
    confirmedBreaks.length > 0 ? confirmedBreaks[confirmedBreaks.length - 1] : null;
  const lastBreak = breaks.length > 0 ? breaks[breaks.length - 1] : null;

  const latestClose = candles[candles.length - 1].close;
  let wavePhase = 'Balanced Range';
  const finalTrend: TrendDirection = state.trend;

  if (lastConfirmedBreak) {
    if (lastConfirmedBreak.type === 'CHoCH' || lastConfirmedBreak.type === 'CHoCH M') {
      const barsSince = candles.length - 1 - lastConfirmedBreak.breakIndex;
      if (barsSince < 10) {
        wavePhase =
          lastConfirmedBreak.direction === 'bullish'
            ? 'Major Bullish Shift (CHoCH M)'
            : 'Major Bearish Shift (CHoCH M)';
      } else {
        wavePhase =
          state.trend === 'bullish' ? 'Post-CHoCH M Bullish Trend' : 'Post-CHoCH M Bearish Trend';
      }
    } else if (lastConfirmedBreak.type === 'CHoCH m') {
      wavePhase =
        lastConfirmedBreak.direction === 'bearish'
          ? 'Minor Bearish Shift (CHoCH m)'
          : 'Minor Bullish Shift (CHoCH m)';
    } else {
      if (state.trend === 'bullish' && state.protectedLow && state.targetHigh) {
        const range = Math.max(state.targetHigh.price - state.protectedLow.price, 1e-9);
        const pos = (latestClose - state.protectedLow.price) / range;
        wavePhase = pos > 0.72 ? 'Bullish Impulse Extension' : 'Bullish Retracement / Pullback';
      } else if (state.trend === 'bearish' && state.protectedHigh && state.targetLow) {
        const range = Math.max(state.protectedHigh.price - state.targetLow.price, 1e-9);
        const pos = (latestClose - state.targetLow.price) / range;
        wavePhase = pos < 0.28 ? 'Bearish Impulse Extension' : 'Bearish Retracement / Pullback';
      } else {
        wavePhase =
          state.trend === 'bullish' ? 'Bullish Impulse Expansion' : 'Bearish Impulse Expansion';
      }
    }
  }

  // Compute universal Wave Power (قدرت موج) using Brownian Random-Walk Z-Score normalization:
  //   Z = |ln(P_end / P_start)| / (medianAtrPct * sqrt(bars))
  // Using sqrt(bars) eliminates the tiny-2-bar-spike bias so real institutional impulses
  // consistently outscore brief wiggles, while staying directly comparable across all coins & timeframes.
  const waveLegs: WaveLegPower[] = [];
  const sortedMajorPivots = [...pivots]
    .filter((p) => (p.tier ?? 'major') === 'major')
    .sort((a, b) => a.index - b.index);
  const altMajorPivots: SwingPivot[] = [];
  for (const p of sortedMajorPivots) {
    const prev = altMajorPivots[altMajorPivots.length - 1];
    if (!prev) {
      altMajorPivots.push(p);
    } else if (prev.index === p.index) {
      continue;
    } else if (prev.type === p.type) {
      if (
        (p.type === 'high' && p.price >= prev.price) ||
        (p.type === 'low' && p.price <= prev.price)
      ) {
        altMajorPivots[altMajorPivots.length - 1] = p;
      }
    } else {
      altMajorPivots.push(p);
    }
  }

  const recentMedianAtrPct = computeRecentMedianAtrPct(candles, atrSeries, 600);
  const normBase = Math.max(recentMedianAtrPct, 0.0005);

  const clampVal = (v: number, lo: number, hi: number): number => Math.max(lo, Math.min(hi, v));

  const computePathEfficiency = (fromIdx: number, toIdx: number, netMove: number): number => {
    const s = Math.max(0, Math.min(candles.length - 1, fromIdx));
    const e = Math.max(s, Math.min(candles.length - 1, toIdx));
    if (e <= s) return 1.0;
    let totalPath = 0;
    for (let k = s + 1; k <= e; k++) {
      totalPath += Math.abs(candles[k].close - candles[k - 1].close);
    }
    if (totalPath <= 1e-12) return 1.0;
    return clampVal(netMove / totalPath, 0.08, 1.0);
  };

  // Unified Sharp-vs-Grinding (شارپ در برابر فرسایشی) Wave Power formula (v41):
  //   Power = (|ln(P_end / P_start)| / (ATR_% * N^0.85)) * (Efficiency^0.75) * 4.0
  // Strongly rewards fast, clean directional moves in fewer candles (sharp impulse)
  // and cleanly penalizes slow, multi-candle, zigzag grinding pullbacks (اصلاح فرسایشی).
  const computeWavePowerRaw = (
    startIndex: number,
    endIndex: number,
    startPrice: number,
    endPrice: number
  ): number => {
    const bars = Math.max(1, endIndex - startIndex);
    const safeStart = Math.max(Math.abs(startPrice), 1e-12);
    const safeEnd = Math.max(Math.abs(endPrice), 1e-12);
    const logDist = Math.abs(Math.log(safeEnd / safeStart));
    if (logDist <= 1e-12) return 0.1;
    const eff = computePathEfficiency(startIndex, endIndex, Math.abs(endPrice - startPrice));
    return (logDist / (normBase * Math.pow(bars, 0.85))) * Math.pow(eff, 0.75) * 4.0;
  };

  const buildWaveLeg = (
    id: string,
    startIndex: number,
    endIndex: number,
    startPrice: number,
    endPrice: number,
    isLive: boolean
  ): WaveLegPower | null => {
    const bars = endIndex - startIndex;
    if (bars < 1) return null;
    const safeStart = Math.max(Math.abs(startPrice), 1e-12);
    const rawPower = computeWavePowerRaw(startIndex, endIndex, startPrice, endPrice);
    const power = Math.max(0.1, Number(rawPower.toFixed(1)));
    const distancePct = Number((((endPrice - startPrice) / safeStart) * 100).toFixed(2));
    return {
      id,
      startIndex,
      endIndex,
      startTime: candles[startIndex]?.time ?? 0,
      endTime: candles[endIndex]?.time ?? 0,
      startPrice,
      endPrice,
      bars,
      distancePct,
      power,
      direction: endPrice >= startPrice ? 'bullish' : 'bearish',
      isLive,
    };
  };

  for (let k = 0; k < altMajorPivots.length - 1; k++) {
    const p1 = altMajorPivots[k];
    const p2 = altMajorPivots[k + 1];
    const leg = buildWaveLeg(
      `wave-${k}-${p1.index}-${p2.index}`,
      p1.index,
      p2.index,
      p1.price,
      p2.price,
      false
    );
    if (leg) waveLegs.push(leg);
  }

  // Include the active in-progress wave from the final confirmed major pivot to its current extremum
  // when it has formed a meaningful move (>= 3 bars and meaningful displacement).
  const lastMajor = altMajorPivots[altMajorPivots.length - 1];
  const finalBarIdx = candles.length - 1;
  if (lastMajor && finalBarIdx - lastMajor.index >= 3) {
    const extMode = lastMajor.type === 'high' ? 'low' : 'high';
    const liveExt = scanExtremum(lastMajor.index + 1, finalBarIdx, extMode);
    const liveDisp = Math.abs(liveExt.price - lastMajor.price);
    const minLiveDisp = Math.max(atrCurrent * 1.4, Math.abs(lastMajor.price) * intMinPct);
    if (liveExt.idx - lastMajor.index >= 3 && liveDisp >= minLiveDisp) {
      const liveLeg = buildWaveLeg(
        `wave-live-${lastMajor.index}-${liveExt.idx}`,
        lastMajor.index,
        liveExt.idx,
        lastMajor.price,
        liveExt.price,
        true
      );
      if (liveLeg) waveLegs.push(liveLeg);
    }
  }

  // Annotate every wave leg with its direct power ratio vs the immediately preceding leg
  for (let k = 1; k < waveLegs.length; k++) {
    const prevLeg = waveLegs[k - 1];
    const currLeg = waveLegs[k];
    if (prevLeg.power > 0) {
      currLeg.vsPrevRatio = Number(Math.min(25, Math.max(0.05, currLeg.power / prevLeg.power)).toFixed(2));
    }
  }

  // Compute active Fibonacci OTE Zones (0.618 - 0.786) across two clean scopes:
  // 1. Major scope: the latest confirmed non-internal BOS or CHoCH M wave (until broken/superseded)
  // 2. Live Sub-wave scope: the VERY LATEST visible active-TF sub-break (internal BOS or CHoCH m)
  //    formed after the latest Major event — automatically pruning any earlier CHoCH/BOS OTE
  //    once price hits it or prints a newer BOS/CHoCH.
  const oteZones: OteZone[] = [];
  const atrSafeOte = Math.max(atrCurrent, 1e-8);
  const estimateBreakSwingAtr = (pivotIdx: number, breakIdx: number): number => {
    const start = Math.max(0, Math.min(candles.length - 1, Math.floor(pivotIdx)));
    const end = Math.max(start, Math.min(candles.length - 1, Math.ceil(breakIdx)));
    let hi = -Infinity;
    let lo = Infinity;
    for (let k = start; k <= end; k++) {
      if (candles[k].high > hi) hi = candles[k].high;
      if (candles[k].low < lo) lo = candles[k].low;
    }
    if (!Number.isFinite(hi) || !Number.isFinite(lo) || hi <= lo) return 0;
    return (hi - lo) / atrSafeOte;
  };

  const isVisibleActiveSubBreak = (b: StructureBreak): boolean => {
    const spanBars = b.breakIndex - b.pivotIndex;
    const swingAtr = estimateBreakSwingAtr(b.pivotIndex, b.breakIndex);
    if (b.isInternal && b.type === 'BOS') {
      return spanBars >= 10 && swingAtr >= 2.2;
    }
    if (b.type === 'CHoCH m') {
      if (_timeframe === '5m') {
        return spanBars >= 8 && swingAtr >= (b.isInternal ? 2.0 : 1.8);
      }
      if (b.isInternal) {
        return spanBars >= 5 && swingAtr >= 1.8;
      }
      return spanBars >= 3 || swingAtr >= 1.5;
    }
    return false;
  };

  const hasOriginBeenBroken = (
    fromIdx: number,
    startPrice: number,
    direction: 'bullish' | 'bearish'
  ): boolean => {
    for (let k = Math.max(0, fromIdx + 1); k < candles.length; k++) {
      if (direction === 'bullish' && candles[k].close < startPrice) return true;
      if (direction === 'bearish' && candles[k].close > startPrice) return true;
    }
    return false;
  };

  /**
   * Detects whether an OTE zone (0.618 - 0.786) has ALREADY been blown through or completed its target:
   *  1. Deep OTE Body Blow-Through: any candle after endIndex closes its BODY cleanly beyond 0.886 Fib
   *     — a wick-only sweep that stays inside the wave origin (1.0 Fib) and closes back inside/near OTE
   *     does NOT invalidate the OTE zone.
   *  2. Full Target Completion Past Wave Extreme (0.0 Fib): entered OTE (>= 0.618) and later broke
   *     past the impulse extreme (`endPrice`) — the OTE move has already delivered its full target.
   */
  const hasOteBeenMitigated = (
    endIndex: number,
    startPrice: number,
    endPrice: number,
    fib618: number,
    direction: 'bullish' | 'bearish'
  ): boolean => {
    const span = startPrice - endPrice;
    const fib886 = endPrice + span * 0.886;

    let firstTouchIdx = -1;
    let touchExtremeIdx = -1;
    let touchExtreme = direction === 'bullish' ? Infinity : -Infinity;

    for (let k = endIndex + 1; k < candles.length; k++) {
      const bar = candles[k];

      // Rule 1: Deep OTE body blow-through (candle body close past 0.886 Fib; wicks inside origin stay valid)
      const blewThrough =
        direction === 'bullish'
          ? bar.close < fib886
          : bar.close > fib886;
      if (blewThrough) {
        return true;
      }

      const touchesOte = direction === 'bullish' ? bar.low <= fib618 : bar.high >= fib618;
      if (firstTouchIdx === -1) {
        if (touchesOte) {
          firstTouchIdx = k;
          touchExtremeIdx = k;
          touchExtreme = direction === 'bullish' ? bar.low : bar.high;
        }
        continue;
      }

      if (direction === 'bullish' && bar.low < touchExtreme) {
        touchExtreme = bar.low;
        touchExtremeIdx = k;
      } else if (direction === 'bearish' && bar.high > touchExtreme) {
        touchExtreme = bar.high;
        touchExtremeIdx = k;
      }

      // Rule 2: Full target completion past impulse extremum (0.0 Fib) after testing OTE
      // e.g. wave A->B enters >= 61.8% OTE at C and then breaks past B to B2 — that OTE cycle is 100% finished.
      const completedTargetPastEnd =
        direction === 'bullish' ? bar.high > endPrice : bar.low < endPrice;
      if (completedTargetPastEnd && k > touchExtremeIdx) {
        return true;
      }
    }
    return false;
  };

  const computeOteAnalysis = (
    direction: 'bullish' | 'bearish',
    startIndex: number,
    startPrice: number,
    endIndex: number,
    endPrice: number,
    fib618: number,
    fib786: number,
    revisit?: ReturnType<typeof findOteReturn>
  ): { comparison?: OtePowerComparison; flag?: OteFlagPattern } => {
    const latestIdx = candles.length - 1;
    if (latestIdx <= endIndex) return {};

    const impulseBars = Math.max(1, endIndex - startIndex);
    const safeA = Math.max(Math.abs(startPrice), 1e-12);
    const safeB = Math.max(Math.abs(endPrice), 1e-12);
    const impulseDelta = Math.abs(endPrice - startPrice);
    const impulseLog = Math.abs(Math.log(safeB / safeA));
    if (impulseDelta <= 1e-12 || impulseLog <= 1e-12) return {};

    // Anchor Leg 2 (Pullback B -> C) to the pullback extremum, OR to the live candle when
    // price is currently lingering/grinding inside OTE so real-time deceleration is captured immediately!
    const pullbackExt = scanExtremum(
      endIndex + 1,
      latestIdx,
      direction === 'bullish' ? 'low' : 'high'
    );
    let peakIdx = pullbackExt.idx;
    let peakPrice = pullbackExt.price;

    const zoneLow = Math.min(fib618, fib786);
    const zoneHigh = Math.max(fib618, fib786);
    const latestBar = candles[latestIdx];
    const isLatestInsideClose = latestBar.close >= zoneLow && latestBar.close <= zoneHigh;
    const isLatestWickTouch = latestBar.low <= zoneHigh && latestBar.high >= zoneLow;
    if ((isLatestInsideClose || isLatestWickTouch) && latestIdx > peakIdx) {
      peakIdx = latestIdx;
      peakPrice = isLatestInsideClose
        ? latestBar.close
        : direction === 'bullish'
          ? Math.min(zoneHigh, Math.max(zoneLow, latestBar.low))
          : Math.max(zoneLow, Math.min(zoneHigh, latestBar.high));
    }

    const fromIndex = revisit?.turn ?? endIndex;
    const fromPrice = revisit?.price ?? endPrice;
    const approach = !revisit ? direction : direction === 'bullish' ? 'bearish' : 'bullish';
    if (revisit) {
      peakIdx = latestIdx;
      peakPrice = isLatestInsideClose ? latestBar.close : direction === 'bullish' ? zoneLow : zoneHigh;
    }
    const pullbackBars = peakIdx - fromIndex;
    const pullbackDelta =
      approach === 'bullish' ? Math.max(0, fromPrice - peakPrice) : Math.max(0, peakPrice - fromPrice);

    // Measure ANY pullback that has reached >= 35% retracement (even 1-2 violent bars!)
    // so fast 1-2 bar crashes into OTE are properly measured and blocked instead of skipping comparison.
    if (pullbackBars < 1 || pullbackDelta <= 0 || (!revisit && pullbackDelta < impulseDelta * 0.35)) return {};

    const safeC = Math.max(Math.abs(peakPrice), 1e-12);
    const pullbackLog = Math.abs(Math.log(safeC / Math.max(Math.abs(fromPrice), 1e-12)));
    if (pullbackLog <= 1e-12) return {};

    // 1. Unified Sharp-vs-Grinding Wave Power (exact same measurement for both chart badge & OTE comparison)
    const rawImpulsePower = computeWavePowerRaw(startIndex, endIndex, startPrice, endPrice);
    const rawPullbackPower = computeWavePowerRaw(fromIndex, peakIdx, fromPrice, peakPrice);
    const impulsePower = Math.max(0.1, Number(rawImpulsePower.toFixed(1)));
    const pullbackPower = Math.max(0.1, Number(rawPullbackPower.toFixed(1)));

    // 2. Speed Dominance Ratio (Rv = V1 / V2 = (distance1/bars1) / (distance2/bars2))
    const v1 = impulseLog / impulseBars;
    const v2 = pullbackLog / pullbackBars;
    const speedRatio = clampVal(v2 > 1e-12 ? v1 / v2 : 12, 0.1, 25);

    // 3. Kaufman Efficiency Ratio Dominance (E1 / E2) — sharp straight impulse vs choppy grinding pullback
    const eff1 = computePathEfficiency(startIndex, endIndex, impulseDelta);
    const eff2 = computePathEfficiency(fromIndex, peakIdx, pullbackDelta);
    const efficiencyRatio = clampVal(eff1 / Math.max(0.08, eff2), 0.2, 10);

    // 4. Arrival Braking Check: speed of the last k=5 bars leading INTO C_peak vs impulse speed
    const kArrival = Math.min(5, pullbackBars);
    const refIdx = Math.max(fromIndex, peakIdx - kArrival);
    const refBar = candles[refIdx];
    const refPrice = refIdx === fromIndex ? fromPrice : (refBar?.close ?? fromPrice);
    const arrivalMove =
      approach === 'bullish'
        ? Math.max(0, refPrice - peakPrice)
        : Math.max(0, peakPrice - refPrice);
    const arrivalRefPrice = Math.max(Math.abs(refPrice), 1e-12);
    const arrivalSpeed = arrivalMove / arrivalRefPrice / kArrival;
    const brakeRatio = clampVal(arrivalSpeed > 1e-9 ? v1 / arrivalSpeed : 5.0, 0.2, 8.0);

    const powerRatio = clampVal(rawImpulsePower / Math.max(0.05, rawPullbackPower), 0.1, 25);

    // Preceding opposing major wave leg right before startIndex (for regime-shift dominance detection)
    let priorOpposingPower = 0;
    for (let w = waveLegs.length - 1; w >= 0; w--) {
      const leg = waveLegs[w];
      if (leg.direction !== direction && leg.endIndex <= startIndex + 3) {
        priorOpposingPower = leg.power;
        break;
      }
    }

    // Weighted Composite Quality Score (0..99):
    // 38% Power Ratio (Sharp vs Grinding) + 22% Speed Ratio (Distance/Bars) + 22% Intrinsic Impulse Power
    // + 10% Path Efficiency Ratio + 8% Braking at Arrival (+ Golden High-Power Breakout Bonus)
    const sPower = clampVal(
      38 *
        ((Math.log2(clampVal(powerRatio, 0.5, 4.5)) - Math.log2(0.5)) /
          (Math.log2(4.5) - Math.log2(0.5))),
      0,
      38
    );

    const impulseDominanceMult =
      powerRatio >= 1.2 && speedRatio >= 1.1
        ? 1.0
        : powerRatio >= 1.05 && speedRatio >= 1.0
          ? 0.6
          : 0.25;
    const sImpulse = clampVal(22 * ((rawImpulsePower - 0.8) / 3.6), 0, 22) * impulseDominanceMult;

    const sSpeed = clampVal(
      22 *
        ((Math.log2(clampVal(speedRatio, 0.4, 8)) - Math.log2(0.4)) /
          (Math.log2(8) - Math.log2(0.4))),
      0,
      22
    );

    const sEff = clampVal(
      10 * ((Math.log2(clampVal(efficiencyRatio, 0.5, 5)) + 1) / (Math.log2(5) + 1)),
      0,
      10
    );

    const sBrake = clampVal(
      8 * ((Math.log2(clampVal(brakeRatio, 0.5, 4)) + 1) / 3),
      0,
      8
    );

    // Golden High-Power Breakout Bonus ("طلایی"):
    let sGoldenBonus = 0;
    if (rawImpulsePower >= 3.5 && powerRatio >= 1.25 && speedRatio >= 1.15) {
      const powerBoost = clampVal(((rawImpulsePower - 3.3) / 1.7) * 14, 4, 14);
      const regimeShiftRatio =
        priorOpposingPower > 0 ? rawImpulsePower / priorOpposingPower : 1;
      const shiftBoost = regimeShiftRatio >= 2.5 ? 8 : regimeShiftRatio >= 1.8 ? 4 : 0;
      sGoldenBonus = powerBoost + shiftBoost;
    }

    let score = Math.round(
      clampVal(sPower + sImpulse + sSpeed + sEff + sBrake + sGoldenBonus, 0, 99)
    );

    // Hard safety gates:
    // - If pullback is stronger or faster than impulse, cap strictly as risky (C <= 44).
    // - If powerRatio is barely above parity (< 1.15), cap at B (<= 58).
    if (powerRatio < 1.0 || speedRatio < 1.0) {
      score = Math.min(score, 44);
    } else if (powerRatio < 1.15) {
      score = Math.min(score, 58);
    }

    const grade: OteGrade =
      score >= 80 ? 'A+' : score >= 65 ? 'A' : score >= 45 ? 'B' : 'C';

    const dominantSide: 'impulse' | 'balanced' | 'pullback' =
      (powerRatio >= 1.35 && speedRatio >= 1.2) ||
      (rawImpulsePower >= 3.5 && powerRatio >= 1.25 && speedRatio >= 1.15)
        ? 'impulse'
        : powerRatio <= 0.85 || speedRatio < 1.0
          ? 'pullback'
          : 'balanced';

    return {
      comparison: {
        impulsePower,
        pullbackPower,
        impulseBars,
        pullbackBars,
        powerRatio: Number(powerRatio.toFixed(1)),
        speedRatio: Number(speedRatio.toFixed(1)),
        efficiencyRatio: Number(efficiencyRatio.toFixed(1)),
        brakeRatio: Number(brakeRatio.toFixed(1)),
        score,
        grade,
        dominantSide,
        peakIndex: peakIdx,
        peakPrice,
      },
      flag: undefined,
    };
  };


  const buildOteZone = (
    kind: 'BOS' | 'CHoCH',
    scope: 'major' | 'sub',
    brk: StructureBreak,
    startIndex: number,
    startPrice: number,
    endIndex: number,
    endPrice: number
  ): OteZone | null => {
    if (endIndex <= startIndex || Math.abs(endPrice - startPrice) <= 1e-12) return null;
    if (hasOriginBeenBroken(brk.breakIndex, startPrice, brk.direction)) return null;
    const fib618 = endPrice + (startPrice - endPrice) * 0.618;
    const fib786 = endPrice + (startPrice - endPrice) * 0.786;
    const revisit = findOteReturn(candles, endIndex, startPrice, endPrice);
    if (!revisit?.hunt && hasOteReacted(candles, endIndex, startPrice, endPrice)) return null;
    if (!revisit && hasOteBeenMitigated(endIndex, startPrice, endPrice, fib618, brk.direction)) return null;
    const { comparison, flag } = computeOteAnalysis(
      brk.direction,
      startIndex,
      startPrice,
      endIndex,
      endPrice,
      fib618,
      fib786,
      revisit
    );
    const originSweep = detectOriginHunt(candles, pivots, breaks, brk.direction, startIndex);
    return {
      id: `ote-${scope}-${kind.toLowerCase()}-${brk.id}-${startIndex}-${endIndex}`,
      kind,
      scope,
      label: kind === 'BOS' ? 'OTE BOS' : scope === 'major' ? 'OTE CH M' : 'OTE CH m',
      direction: brk.direction,
      breakId: brk.id,
      ...(kind === 'BOS' && typeof brk.bosNumber === 'number' && brk.bosNumber >= 1
        ? { bosNumber: brk.bosNumber }
        : {}),
      startIndex,
      endIndex,
      startTime: candles[startIndex]?.time ?? 0,
      endTime: candles[endIndex]?.time ?? 0,
      startPrice,
      endPrice,
      fib618,
      fib786,
      comparison,
      flag,
      ...(revisit ? {
        returnTime: candles[revisit.entry].time, returnHunt: revisit.hunt,
        returnIndex: revisit.turn, returnPrice: revisit.price,
      } : {}),
      hasOriginLiquiditySweep: !!originSweep,
      ...(originSweep ? {
        originHunt: originSweep,
        originSweepPrice: originSweep.level,
        originSweepTime: originSweep.time,
      } : {}),
    };
  };

  const majorStructuralEvents = confirmedBreaks.filter(
    (b) => !b.isInternal && (b.type === 'BOS' || b.type === 'CHoCH M' || b.type === 'CHoCH')
  );
  const latestMajorEvent =
    majorStructuralEvents.length > 0
      ? majorStructuralEvents[majorStructuralEvents.length - 1]
      : null;

  /**
   * True Impulse Wave-End Rule (v50):
   * Walks forward from `breakIndex` to find the true end of the breakout impulse leg (A -> B).
   * Once the leg has achieved genuine displacement (`>= minDisp`) and price retraces `>= 61.8%`
   * into the leg's own OTE zone, the impulse wave ENDED at `(bestIdx, bestPrice)` — any later push
   * beyond `bestPrice` is the post-OTE reaction / next wave (e.g. STX/USDT 5m BOS 1st: 0.1874 -> 0.1821
   * tapped 64.2% OTE at 0.1855 and delivered 0.1812; NEVER stretch the old BOS wave to 0.1812!).
   */
  const findImpulseWaveEnd = (
    breakIndex: number,
    startPrice: number,
    direction: 'bullish' | 'bearish',
    minDisp: number
  ): { idx: number; price: number } => {
    const start = Math.max(0, Math.min(candles.length - 1, breakIndex));
    let bestIdx = start;
    let bestPrice = direction === 'bullish' ? candles[start].high : candles[start].low;

    for (let k = start + 1; k < candles.length; k++) {
      const bar = candles[k];
      const span = Math.abs(bestPrice - startPrice);
      if (span >= minDisp) {
        const curFib618 = bestPrice + (startPrice - bestPrice) * 0.618;
        const enteredOte =
          direction === 'bullish' ? bar.low <= curFib618 : bar.high >= curFib618;
        if (enteredOte) {
          break;
        }
      }
      if (direction === 'bullish') {
        if (bar.high >= bestPrice) {
          bestPrice = bar.high;
          bestIdx = k;
        }
      } else {
        if (bar.low <= bestPrice) {
          bestPrice = bar.low;
          bestIdx = k;
        }
      }
    }
    return { idx: bestIdx, price: bestPrice };
  };

  let majorOte: OteZone | null = null;
  let majorStartIdx = 0;
  if (latestMajorEvent) {
    // True Major Wave-Origin Rule (v48):
    // Always scan the TRUE global extremum between `pivotIndex + 1` and `breakIndex` for Major BOS / CHoCH M
    // (never shrinking to a lower internal protectedHigh/Low like PENDLE/BTC 4h's minor high at idx 2474
    // when the true CHoCH M leg started from the major top at idx 2416!).
    const majorStartExt = scanExtremum(
      Math.min(latestMajorEvent.pivotIndex + 1, latestMajorEvent.breakIndex),
      latestMajorEvent.breakIndex,
      latestMajorEvent.direction === 'bullish' ? 'low' : 'high'
    );
    majorStartIdx = majorStartExt.idx;

    if (majorStartExt.idx <= latestMajorEvent.breakIndex) {
      const minMajorDisp = Math.max(atrCurrent * 1.8, Math.abs(majorStartExt.price) * minPct);
      const endExt = findImpulseWaveEnd(
        latestMajorEvent.breakIndex,
        majorStartExt.price,
        latestMajorEvent.direction,
        minMajorDisp
      );
      majorOte = buildOteZone(
        latestMajorEvent.type === 'BOS' ? 'BOS' : 'CHoCH',
        'major',
        latestMajorEvent,
        majorStartExt.idx,
        majorStartExt.price,
        endExt.idx,
        endExt.price
      );
      if (majorOte) oteZones.push(majorOte);
    }
  }

  // On higher timeframes a newer break can coexist with an older major leg.
  // Keep the most recent still-valid overlapping leg per direction.
  if (_timeframe === '4h' || _timeframe === '1d') {
    const latest = candles[candles.length - 1];
    const covered = new Set<string>();
    for (let i = majorStructuralEvents.length - 2; i >= 0 && covered.size < 2; i--) {
      const event = majorStructuralEvents[i];
      if (covered.has(event.direction)) continue;
      const start = scanExtremum(Math.min(event.pivotIndex + 1, event.breakIndex), event.breakIndex,
        event.direction === 'bullish' ? 'low' : 'high');
      const end = findImpulseWaveEnd(event.breakIndex, start.price, event.direction,
        Math.max(atrCurrent * 1.8, Math.abs(start.price) * minPct));
      const a = end.price + (start.price - end.price) * 0.618;
      const b = end.price + (start.price - end.price) * 0.786;
      if (latest.low > Math.max(a, b) || latest.high < Math.min(a, b)) continue;
      const zone = buildOteZone(event.type === 'BOS' ? 'BOS' : 'CHoCH', 'major', event,
        start.idx, start.price, end.idx, end.price);
      if (!zone || oteZones.some(z => z.startTime === zone.startTime && z.endTime === zone.endTime)) continue;
      oteZones.push(zone);
      covered.add(event.direction);
    }
  }

  // Sub-wave scope (OTE CH m / sub OTE BOS):
  // 1) Prefer the latest visible active-TF sub-break strictly AFTER latestMajorEvent.breakIndex.
  // 2) If none occurred after latestMajorEvent.breakIndex, preserve the latest SAME-DIRECTION visible
  //    sub-break (e.g. CHoCH m) that launched inside the major leg (majorStartIdx < breakIndex <= latestMajorEvent.breakIndex)
  //    so charts like PENDLE/BTC 4h display BOTH the upper Major OTE CH M AND the lower Minor OTE CH m!
  const minSubBreakIdx = latestMajorEvent ? latestMajorEvent.breakIndex : 0;
  const postMajorSubBreaks = confirmedBreaks.filter(
    (b) => b.breakIndex > minSubBreakIdx && isVisibleActiveSubBreak(b)
  );
  const inLegSameDirSubBreaks =
    postMajorSubBreaks.length === 0 && latestMajorEvent
      ? confirmedBreaks.filter(
          (b) =>
            b.breakIndex > majorStartIdx &&
            b.breakIndex <= latestMajorEvent.breakIndex &&
            b.id !== latestMajorEvent.id &&
            b.direction === latestMajorEvent.direction &&
            isVisibleActiveSubBreak(b)
        )
      : [];
  const isPostMajorSub = postMajorSubBreaks.length > 0;
  const visibleSubBreaks = isPostMajorSub ? postMajorSubBreaks : inLegSameDirSubBreaks;
  let latestSubBreak =
    visibleSubBreaks.length > 0 ? visibleSubBreaks[visibleSubBreaks.length - 1] : null;

  // Never fall back to an older post-major sub-break after a newer confirmed internal BOS
  // in the same direction already superseded it (even if the newer internal BOS was narrower).
  if (latestSubBreak && isPostMajorSub) {
    const supersededByNewerSubBos = confirmedBreaks.some(
      (b) =>
        b.breakIndex > latestSubBreak!.breakIndex &&
        b.isInternal &&
        b.type === 'BOS' &&
        b.direction === latestSubBreak!.direction
    );
    if (supersededByNewerSubBos) {
      latestSubBreak = null;
    }
  }

  if (latestSubBreak) {
    // Universal OTE Wave-Origin Rule (both internal BOS and CHoCH m):
    // Fibonacci OTE MUST be anchored strictly to the exact wave that created the break —
    // starting from the launch extremum strictly AFTER the broken level's pivot (`pivotIndex + 1`)
    // up to the breakout candle (`breakIndex`), NEVER reaching back to an earlier low/high
    // before `pivotIndex` (e.g. RENDERUSDT 5m CHm: from HL 1.027 -> 1.039, never from earlier LL 1.019).
    const startExt = scanExtremum(
      Math.min(latestSubBreak.pivotIndex + 1, latestSubBreak.breakIndex),
      latestSubBreak.breakIndex,
      latestSubBreak.direction === 'bullish' ? 'low' : 'high'
    );

    const minSubDisp = Math.max(atrCurrent * 1.4, Math.abs(startExt.price) * intMinPct);
    const endExt = findImpulseWaveEnd(
      latestSubBreak.breakIndex,
      startExt.price,
      latestSubBreak.direction,
      minSubDisp
    );
    if (
      endExt.idx > startExt.idx &&
      Math.abs(endExt.price - startExt.price) >= minSubDisp
    ) {
      const subOte = buildOteZone(
        latestSubBreak.type === 'BOS' ? 'BOS' : 'CHoCH',
        'sub',
        latestSubBreak,
        startExt.idx,
        startExt.price,
        endExt.idx,
        endExt.price
      );
      if (subOte) {
        const duplicatesMajor =
          majorOte !== null &&
          majorOte.direction === subOte.direction &&
          Math.abs(majorOte.startIndex - subOte.startIndex) <= 2 &&
          Math.abs(majorOte.endIndex - subOte.endIndex) <= 2;
        if (!duplicatesMajor) {
          oteZones.push(subOte);
        }
      }
    }
  }

  // Draw an active post-sweep re-entry last so an overlapping older fib cannot obscure it.
  oteZones.sort((a, b) => Number(!!a.returnHunt) - Number(!!b.returnHunt));

  // A fib origin can be swept even if it was never the protected major pivot.
  // Keep its actual structural tier and retain the line after the OTE has expired.
  for (const event of confirmedBreaks) {
    if (event.type !== 'CHoCH m' || !isVisibleActiveSubBreak(event)) continue;
    const bullish = event.direction === 'bullish';
    const origin = scanExtremum(Math.min(event.pivotIndex + 1, event.breakIndex),
      event.breakIndex, bullish ? 'low' : 'high');
    for (let k = event.breakIndex + 1; k < candles.length; k++) {
      const bar = candles[k];
      if (bullish ? bar.close < origin.price : bar.close > origin.price) break;
      if (bullish ? bar.low >= origin.price : bar.high <= origin.price) continue;
      if (!breaks.some(b => !b.bodyConfirmed && b.breakIndex === k && b.level === origin.price)) {
        breaks.push({
          id: `liq-origin-${origin.idx}-${k}`, type: 'CHoCH / Liq', sweptLevel: 'CHoCH m',
          direction: bullish ? 'bearish' : 'bullish', pivotId: `origin-${origin.idx}`,
          pivotIndex: origin.idx, pivotTime: candles[origin.idx].time, level: origin.price,
          breakIndex: k, breakTime: bar.time, breakClose: bar.close, bodyConfirmed: false,
          breakWick: bullish ? bar.low : bar.high, note: 'Minor CHoCH origin swept and reclaimed.',
        });
      }
      break;
    }
  }
  // A later body break supersedes the wick marker on that exact pivot.
  // Keep the historical sweep for structure calculations, but draw only the break.
  const brokenAt = new Map<string, number>();
  for (const b of confirmedBreaks) {
    if (!b.isLowerTfOverlay) brokenAt.set(`${b.pivotTime}:${b.level}:${b.direction}`, b.breakIndex);
  }
  for (let i = breaks.length - 1; i >= 0; i--) {
    const b = breaks[i];
    if (!b.sweptLevel || b.bodyConfirmed) continue;
    const broken = brokenAt.get(`${b.pivotTime}:${b.level}:${b.direction}`);
    if (broken !== undefined && broken > b.breakIndex) breaks.splice(i, 1);
  }
  breaks.sort((a, b) => a.breakIndex - b.breakIndex);

  // Ensure EVERY active OTE zone (both major OTE BOS/CH and sub-wave OTE CH/BOS) explicitly displays
  // clean wave-power badges on BOTH its exact Impulse leg (A -> B that triggered the break) AND its
  // exact Pullback leg (B -> C_peak arriving at the OTE zone), with exact matching power numbers.
  for (const zone of oteZones) {
    const impCovered = waveLegs.some(
      (w) =>
        w.direction === zone.direction &&
        Math.abs(w.startIndex - zone.startIndex) <= 2 &&
        Math.abs(w.endIndex - zone.endIndex) <= 2
    );
    if (!impCovered) {
      const impLeg = buildWaveLeg(
        `wave-ote-imp-${zone.scope}-${zone.startIndex}-${zone.endIndex}`,
        zone.startIndex,
        zone.endIndex,
        zone.startPrice,
        zone.endPrice,
        false
      );
      if (impLeg) {
        if (zone.comparison) {
          impLeg.power = zone.comparison.impulsePower;
        }
        waveLegs.push(impLeg);
      }
    }

    const cmp = zone.comparison;
    if (
      cmp &&
      cmp.peakIndex !== undefined &&
      cmp.peakPrice !== undefined &&
      cmp.peakIndex > zone.endIndex
    ) {
      const pbDir: 'bullish' | 'bearish' =
        zone.returnTime ? zone.direction : zone.direction === 'bullish' ? 'bearish' : 'bullish';
      const existingPb = waveLegs.find(
        (w) =>
          w.direction === pbDir &&
          Math.abs(w.startIndex - (zone.returnIndex ?? zone.endIndex)) <= 2 &&
          Math.abs(w.endIndex - cmp.peakIndex!) <= 2
      );
      if (existingPb) {
        existingPb.power = cmp.pullbackPower;
      } else {
        const pbLeg = buildWaveLeg(
          `wave-ote-pb-${zone.scope}-${(zone.returnIndex ?? zone.endIndex)}-${cmp.peakIndex}`,
          (zone.returnIndex ?? zone.endIndex),
          cmp.peakIndex,
          (zone.returnPrice ?? zone.endPrice),
          cmp.peakPrice,
          true
        );
        if (pbLeg) {
          pbLeg.power = cmp.pullbackPower;
          waveLegs.push(pbLeg);
        }
      }
    }
  }

  return {
    candles,
    pivots,
    breaks,
    cycles,
    waveLegs,
    oteZones,
    trend: finalTrend,
    wavePhase,
    protectedHigh: state.protectedHigh,
    protectedLow: state.protectedLow,
    pendingMajorChoch,
    pendingMinorChoch,
    pendingMajorBos,
    pendingMinorBos,
    lastBreak,
    filteredNoiseCount,
    atrCurrent,
  };
}

export const CHOCH_TF_LABELS: Record<TimeframeId, string> = {
  '5m': '5m',
  '15m': '15m',
  '30m': '30m',
  '4h': '4H',
  '1d': 'D',
  '1w': 'W',
  '1M': 'M',
};

const TIMEFRAME_SECONDS: Record<TimeframeId, number> = {
  '5m': 300,
  '15m': 900,
  '30m': 1800,
  '4h': 14400,
  '1d': 86400,
  '1w': 604800,
  '1M': 2592000,
};

/**
 * Returns the immediate one-step lower timeframe for the active chart:
 * D -> 4H, 4H -> 30m, 30m -> 15m, 15m -> 5m, 5m -> null.
 */
export function getImmediateLowerTimeframe(tf: TimeframeId): TimeframeId | null {
  const idx = TIMEFRAME_ORDER.indexOf(tf);
  if (idx < 0 || idx >= TIMEFRAME_ORDER.length - 1) return null;
  return TIMEFRAME_ORDER[idx + 1];
}

/**
 * Returns strictly the immediate one-step lower timeframe for the active chart:
 * D -> [4H], 4H -> [30m], 30m -> [15m], 15m -> [5m], 5m -> [].
 */
export function getLowerTimeframes(tf: TimeframeId): TimeframeId[] {
  const idx = TIMEFRAME_ORDER.indexOf(tf);
  if (idx < 0 || idx >= TIMEFRAME_ORDER.length - 1) return [];
  return TIMEFRAME_ORDER.slice(idx + 1, idx + 2);
}

function isChochBreakType(type: BreakType): boolean {
  return type === 'CHoCH M' || type === 'CHoCH m' || type === 'CHoCH';
}

/**
 * Maps a Unix timestamp (seconds) from a lower timeframe onto a fractional logical
 * index on the active timeframe's candle array. Returns null if outside the active chart range.
 */
function mapTimeToActiveLogicalIndex(
  timeSec: number,
  activeCandles: Candle[],
  activeTfSec: number
): number | null {
  const n = activeCandles.length;
  if (n === 0) return null;

  const firstTime = activeCandles[0].time;
  const lastTime = activeCandles[n - 1].time;
  if (timeSec < firstTime - activeTfSec * 0.5 || timeSec > lastTime + activeTfSec) {
    return null;
  }

  let lo = 0;
  let hi = n - 1;
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1;
    if (activeCandles[mid].time <= timeSec) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }

  const barStart = activeCandles[lo].time;
  const barDur =
    lo < n - 1
      ? Math.max(1, activeCandles[lo + 1].time - barStart)
      : Math.max(1, activeTfSec);
  const frac = Math.max(0, Math.min(0.95, (timeSec - barStart) / barDur));
  return lo + frac;
}

/**
 * Builds the 3-timeframe cascading structure overlay (Active TF + 2 Lower Timeframes Down, e.g. D + 4H + 1H):
 * - Major active-TF `BOS` stays crisp plain `BOS`; Major `CHoCH M` is tagged with the active TF (`D`, `W`, `4H`, etc.).
 * - Internal pullback `CHoCH m` and pullback `BOS` are scale-attributed to the active TF (`D`) or the
 *   appropriate lower timeframe (`4H` / `1H`) — matched against live lower-TF feeds where available, or
 *   classified deterministically by swing duration & ATR depth in older history.
 * - Distinct breaks (`CHoCH M`, `CHoCH m`, and major `BOS`) from BOTH lower timeframes (`lowerTfs[0]` and `lowerTfs[1]`)
 *   are projected onto the active chart with strict single-TF ownership (`active > lower1 > lower2`) and no duplicate tags.
 * - Stale/unhit pending counter-trend CHoCH targets predating a confirmed BOS or outside Protected High/Low are removed.
 */
function buildMultiTimeframeOverlay(
  activeTf: TimeframeId,
  activeAnalysis: StructureAnalysisResult,
  lowerTfs: TimeframeId[],
  analyses: Record<TimeframeId, StructureAnalysisResult>
): {
  overlayBreaks: StructureBreak[];
  overlayPendingTargets: PendingChochTarget[];
  overlayPivots: ProjectedPivotOverlay[];
} {
  const activeLabel = CHOCH_TF_LABELS[activeTf];
  const activeCandles = activeAnalysis.candles;
  const activeTfSec = TIMEFRAME_SECONDS[activeTf];
  const lowerTf1 = lowerTfs[0] ?? null;
  const lowerTf2 = lowerTfs[1] ?? null;
  const atrSafe = Math.max(activeAnalysis.atrCurrent, 1e-8);

  // Tight pivot-identity tolerance: only suppress a lower-TF break if it is genuinely the SAME pivot as a higher TF
  const samePivotPriceTol = (level: number) =>
    Math.min(
      Math.max(activeAnalysis.atrCurrent * 0.28, Math.abs(level) * 0.002),
      Math.abs(level) * 0.007
    );

  // Minimum separation between adjacent projected lower-TF breaks to avoid visual clutter
  const lowerClusterPriceTol = (level: number) =>
    Math.max(activeAnalysis.atrCurrent * 0.35, Math.abs(level) * 0.004);

  const estimateSwingAtr = (pivotIdx: number, breakIdx: number): number => {
    const start = Math.max(0, Math.min(activeCandles.length - 1, Math.floor(pivotIdx)));
    const end = Math.max(start, Math.min(activeCandles.length - 1, Math.ceil(breakIdx)));
    let hi = -Infinity;
    let lo = Infinity;
    for (let k = start; k <= end; k++) {
      if (activeCandles[k].high > hi) hi = activeCandles[k].high;
      if (activeCandles[k].low < lo) lo = activeCandles[k].low;
    }
    if (!Number.isFinite(hi) || !Number.isFinite(lo) || hi <= lo) return 0;
    return (hi - lo) / atrSafe;
  };

  // 1. Classify active-TF breaks (Major BOS, Major CHoCH M, Active-TF CHoCH m, and scale-accurate internal BOS)
  const activeBreaks: StructureBreak[] = [];
  for (const b of activeAnalysis.breaks) {
    if (!b.bodyConfirmed) {
      activeBreaks.push({ ...b, sourceTf: activeTf, isLowerTfOverlay: false });
      continue;
    }

    if (!b.isInternal && b.type === 'BOS') {
      // Major active-TF BOS displays its timeframe suffix (e.g. BOS D, BOS 4H, BOS 1H)
      activeBreaks.push({
        ...b,
        sourceTf: activeTf,
        approxTf: activeLabel,
        isLowerTfOverlay: false,
        isConfluence: false,
      });
      continue;
    }

    if (b.type === 'CHoCH M' || b.type === 'CHoCH') {
      // Major active-TF CHoCH M strictly belongs to the active timeframe
      activeBreaks.push({
        ...b,
        sourceTf: activeTf,
        approxTf: activeLabel,
        isLowerTfOverlay: false,
        isConfluence: false,
      });
      continue;
    }

    if (b.type === 'CHoCH m') {
      const spanBars = b.breakIndex - b.pivotIndex;
      const swingAtr = estimateSwingAtr(b.pivotIndex, b.breakIndex);

      // On the lowest timeframe (5m, no lower TF below it), skip sub-timeframe micro CHoCH m blips
      // or a CHoCH m immediately swallowed by a same-direction Major CHoCH M on the same impulse.
      if (activeTf === '5m') {
        if (spanBars < 8 || swingAtr < (b.isInternal ? 2.0 : 1.8)) continue;
        const swallowedByMajorChoch = activeAnalysis.breaks.some(
          (mb) =>
            mb.bodyConfirmed &&
            (mb.type === 'CHoCH M' || mb.type === 'CHoCH') &&
            mb.direction === b.direction &&
            mb.breakIndex > b.breakIndex &&
            mb.breakIndex - b.breakIndex <= 12
        );
        if (swallowedByMajorChoch) continue;
      } else if (b.isInternal) {
        // Pullback-reversal CHoCH m (reversing a multi-bar counter-trend pullback back into the active trend,
        // e.g. USDT.D 4H Dec 7 -> Dec 11 @ 9.97, BTC 4H Dec 7 -> Dec 14 @ 46,067):
        // require a clear active-TF swing scale so tiny internal noise stays filtered.
        if (spanBars < 5 || swingAtr < 1.8) continue;
      } else {
        // Require a genuine active-TF minor swing so tiny 1-2 bar micro-blips do not clutter the chart,
        // while preserving true active-TF Minor CHoCH (e.g. XAUUSD 1D Feb 2 -> Mar 23 @ 4423.2) owned by Active TF.
        if (spanBars < 3 && swingAtr < 1.5) continue;
      }

      activeBreaks.push({
        ...b,
        sourceTf: activeTf,
        approxTf: activeLabel,
        isLowerTfOverlay: false,
        isConfluence: false,
      });
      continue;
    }

    if (b.isInternal && b.type === 'BOS') {
      // Never draw micro internal BOS as a lower-TF BOS (lower timeframes show CHoCH only).
      // Keep an active-TF internal BOS ONLY when it represents a genuine full active-TF scale leg
      // inside a wide macro range (e.g. multi-week Daily leg after a bearish CHoCH before macro CH M).
      const spanBars = b.breakIndex - b.pivotIndex;
      const swingAtr = estimateSwingAtr(b.pivotIndex, b.breakIndex);
      if (spanBars < 10 || swingAtr < 2.2) continue;

      activeBreaks.push({
        ...b,
        sourceTf: activeTf,
        approxTf: activeLabel,
        isLowerTfOverlay: false,
        isConfluence: false,
      });
    }
  }

  // Active-TF structural pivots ONLY (major HH/HL/LH/LL that actually define BOS & CHoCH legs — no stray minor dots)
  const activeOverlayPivots: ProjectedPivotOverlay[] = activeAnalysis.pivots
    .filter((p) => (p.tier ?? 'major') === 'major')
    .map((p) => ({
      id: p.id,
      logicalIndex: p.index,
      price: p.price,
      type: p.type,
      regime: p.regime,
      tier: 'major',
      isProtected: p.isProtected,
      isLowerTf: false,
    }));

  /**
   * Anchors a lower-TF pivot/level directly onto the active chart's real candle wick or
   * active-TF pivot so lines never float in mid-candle (e.g. intraday gaps) or drift by 1 bar
   * across futures session boundaries (e.g. CME 20:00 UTC opening for the next daily candle).
   */
  const alignLowerPivotToActiveCandles = (
    mappedIdx: number,
    rawLevel: number,
    polarity: 'high' | 'low'
  ): { idx: number; level: number; levelMoved: boolean } => {
    const n = activeCandles.length;
    const baseIdx = Math.max(0, Math.min(n - 1, Math.floor(mappedIdx)));
    const exactTol = Math.max(Math.abs(rawLevel) * 0.0008, 1e-8);

    // 1. Exact wick match on base bar or adjacent session-boundary bar (±1)
    for (const offset of [0, 1, -1]) {
      const ci = baseIdx + offset;
      if (ci < 0 || ci >= n) continue;
      const barExt = polarity === 'low' ? activeCandles[ci].low : activeCandles[ci].high;
      if (Math.abs(rawLevel - barExt) <= exactTol) {
        return { idx: ci, level: barExt, levelMoved: false };
      }
    }

    // 2. If active TF itself placed a structural swing pivot within ±1 bar of this anchor,
    //    bind strictly to that active-TF pivot & wick tip (never draw floating lines beside our own pivot!).
    let matchedActivePivot: SwingPivot | null = null;
    for (const ap of activeAnalysis.pivots) {
      if (ap.type !== polarity) continue;
      if (Math.abs(ap.index - baseIdx) <= 1) {
        if (
          !matchedActivePivot ||
          Math.abs(ap.index - baseIdx) < Math.abs(matchedActivePivot.index - baseIdx)
        ) {
          matchedActivePivot = ap;
        }
      }
    }
    if (matchedActivePivot) {
      const moved = Math.abs(matchedActivePivot.price - rawLevel) > exactTol;
      return {
        idx: matchedActivePivot.index,
        level: matchedActivePivot.price,
        levelMoved: moved,
      };
    }

    // 3. Otherwise anchor strictly to the true wick extreme of the anchor bar (or nearest neighbor if rawLevel exceeded anchorBar)
    let bestIdx = baseIdx;
    let bestExt = polarity === 'low' ? activeCandles[baseIdx].low : activeCandles[baseIdx].high;
    const exceedsBase =
      polarity === 'low' ? rawLevel < bestExt - exactTol : rawLevel > bestExt + exactTol;
    if (exceedsBase) {
      let bestDist = Math.abs(rawLevel - bestExt);
      for (const offset of [1, -1]) {
        const ci = baseIdx + offset;
        if (ci < 0 || ci >= n) continue;
        const candExt = polarity === 'low' ? activeCandles[ci].low : activeCandles[ci].high;
        const dist = Math.abs(rawLevel - candExt);
        if (dist < bestDist) {
          bestDist = dist;
          bestIdx = ci;
          bestExt = candExt;
        }
      }
    }

    return {
      idx: bestIdx,
      level: bestExt,
      levelMoved: Math.abs(bestExt - rawLevel) > exactTol,
    };
  };

  /**
   * Aligns the right-hand breakout candle of a lower-TF break onto the real active-TF candle
   * that reaches/breaks `alignedLevel`, preventing lines from stopping short in empty air.
   */
  const alignLowerBreakEndToActiveCandles = (
    alignedPivotIdx: number,
    mappedBreak: number,
    alignedLevel: number,
    direction: 'bullish' | 'bearish',
    levelMoved: boolean
  ): number | null => {
    const n = activeCandles.length;
    const rawBreakIdx = Math.max(0, Math.min(n - 1, Math.floor(mappedBreak)));
    const touches = (bar: Candle): boolean =>
      direction === 'bullish' ? bar.high > alignedLevel : bar.low < alignedLevel;
    const bodyBreaks = (bar: Candle): boolean =>
      direction === 'bullish' ? bar.close > alignedLevel : bar.close < alignedLevel;

    if (!levelMoved) {
      if (rawBreakIdx > alignedPivotIdx && touches(activeCandles[rawBreakIdx])) {
        return rawBreakIdx;
      }
      // Check ±1 neighbor first (handles CME 20:00 UTC session roll onto next trading day)
      for (const offset of [1, -1]) {
        const ci = rawBreakIdx + offset;
        if (ci > alignedPivotIdx && ci < n && touches(activeCandles[ci])) {
          return ci;
        }
      }
      // Scan slightly forward up to 4 bars
      const maxScan = Math.min(n - 1, rawBreakIdx + 4);
      for (let k = Math.max(alignedPivotIdx + 1, rawBreakIdx); k <= maxScan; k++) {
        if (touches(activeCandles[k])) return k;
      }
      return null;
    }

    // When level was snapped to a deeper real active-TF wick, locate the first active candle
    // after the pivot that genuinely closes beyond `alignedLevel` (up to rawBreakIdx + 12).
    const maxScan = Math.min(n - 1, Math.max(rawBreakIdx + 12, alignedPivotIdx + 2));
    for (let k = alignedPivotIdx + 1; k <= maxScan; k++) {
      if (bodyBreaks(activeCandles[k])) return k;
    }
    return null;
  };

  const buildOverlayPendingTargets = (): PendingChochTarget[] => {
    if (activeCandles.length === 0) return [];
    const lastClose = activeCandles[activeCandles.length - 1].close;
    const isUnbroken = (tgt: PendingChochTarget): boolean =>
      tgt.direction === 'bullish' ? tgt.level > lastClose : tgt.level < lastClose;

    const out: PendingChochTarget[] = [];
    const pushIfDistinct = (candidate: PendingChochTarget) => {
      if (!Number.isFinite(candidate.level) || !isUnbroken(candidate)) return;
      const baseTol = samePivotPriceTol(candidate.level) * 1.4;
      const duplicate = out.some((existing) => {
        if (existing.direction !== candidate.direction) return false;
        const distinctActiveGrades =
          !existing.isLowerTfOverlay &&
          !candidate.isLowerTfOverlay &&
          existing.kind !== candidate.kind &&
          Math.abs(existing.pivotIndex - candidate.pivotIndex) > 1;
        const tol = distinctActiveGrades
          ? Math.max(candidate.level * 0.0005, 1e-8)
          : baseTol;
        return Math.abs(existing.level - candidate.level) <= tol;
      });
      if (!duplicate) {
        out.push(candidate);
      }
    };

    // 1. Active TF upcoming Major CHoCH M, Minor CHoCH m & Major BOS
    if (activeAnalysis.pendingMajorChoch) {
      pushIfDistinct({
        ...activeAnalysis.pendingMajorChoch,
        approxTf: activeLabel,
        sourceTf: activeTf,
        isLowerTfOverlay: false,
        isConfluence: false,
      });
    }
    if (activeAnalysis.pendingMinorChoch) {
      pushIfDistinct({
        ...activeAnalysis.pendingMinorChoch,
        approxTf: activeLabel,
        sourceTf: activeTf,
        isLowerTfOverlay: false,
        isConfluence: false,
      });
    }
    if (activeAnalysis.pendingMajorBos) {
      pushIfDistinct({
        ...activeAnalysis.pendingMajorBos,
        approxTf: activeLabel,
        sourceTf: activeTf,
        isLowerTfOverlay: false,
        isConfluence: false,
      });
    }

    // 2. Immediate 1-step Lower TF upcoming CHoCH M & CHoCH m (never lower-TF BOS).
    // On intraday timeframes (30m / 15m), when the active TF already shows a clear live pending CHoCH m,
    // skip noisy micro lower-TF pending lines inside live consolidation chop.
    const isIntradayPending = activeTf === '30m' || activeTf === '15m';
    if (lowerTf1 && !(isIntradayPending && activeAnalysis.pendingMinorChoch)) {
      const lAnalysis = analyses[lowerTf1];
      if (lAnalysis && lAnalysis.candles.length >= 15) {
        const lowerLabel = CHOCH_TF_LABELS[lowerTf1];
        const lowerPendingList = [
          lAnalysis.pendingMajorChoch,
          lAnalysis.pendingMinorChoch,
        ];
        for (const lTgt of lowerPendingList) {
          if (!lTgt) continue;
          const mappedPivot = mapTimeToActiveLogicalIndex(
            lTgt.pivotTime,
            activeCandles,
            activeTfSec
          );
          if (mappedPivot === null) continue;
          const aligned = alignLowerPivotToActiveCandles(
            mappedPivot,
            lTgt.level,
            lTgt.direction === 'bullish' ? 'high' : 'low'
          );
          pushIfDistinct({
            ...lTgt,
            level: aligned.level,
            pivotIndex: aligned.idx,
            pivotTime: activeCandles[aligned.idx]?.time ?? lTgt.pivotTime,
            approxTf: lowerLabel,
            sourceTf: lowerTf1,
            isLowerTfOverlay: true,
            isConfluence: false,
          });
        }
      }
    }

    if (activeAnalysis.pendingMinorBos) {
      pushIfDistinct({
        ...activeAnalysis.pendingMinorBos,
        approxTf: activeLabel,
        sourceTf: activeTf,
        isLowerTfOverlay: false,
        isConfluence: false,
      });
    }

    return out;
  };

  if (lowerTfs.length === 0 || activeCandles.length < 15) {
    return {
      overlayBreaks: activeBreaks,
      overlayPendingTargets: buildOverlayPendingTargets(),
      overlayPivots: activeOverlayPivots,
    };
  }

  const activeLastIdx = activeCandles.length - 1;

  // Build completed active-TF Major BOS legs for stale/weak counter-trend CHoCH cleanup
  const activeMajorEvents = activeAnalysis.breaks.filter(
    (b) =>
      b.bodyConfirmed &&
      !b.isInternal &&
      (b.type === 'BOS' || b.type === 'CHoCH M' || b.type === 'CHoCH')
  );
  const completedBosLegs: Array<{
    startIndex: number;
    breakIndex: number;
    direction: 'bullish' | 'bearish';
  }> = [];
  let prevMajorBreakIdx = 0;
  for (const ev of activeMajorEvents) {
    if (ev.type === 'BOS') {
      completedBosLegs.push({
        startIndex: prevMajorBreakIdx,
        breakIndex: ev.breakIndex,
        direction: ev.direction,
      });
    }
    prevMajorBreakIdx = ev.breakIndex;
  }
  const lastActiveMajorEventIdx = prevMajorBreakIdx;
  const isIntradayActive = activeTf === '30m' || activeTf === '15m';
  let liveLegHigh = -Infinity;
  let liveLegLow = Infinity;
  for (let k = Math.max(0, lastActiveMajorEventIdx); k <= activeLastIdx; k++) {
    if (activeCandles[k].high > liveLegHigh) liveLegHigh = activeCandles[k].high;
    if (activeCandles[k].low < liveLegLow) liveLegLow = activeCandles[k].low;
  }
  if (activeAnalysis.pendingMajorChoch) {
    liveLegHigh = Math.max(liveLegHigh, activeAnalysis.pendingMajorChoch.level);
    liveLegLow = Math.min(liveLegLow, activeAnalysis.pendingMajorChoch.level);
  }
  if (activeAnalysis.pendingMajorBos) {
    liveLegHigh = Math.max(liveLegHigh, activeAnalysis.pendingMajorBos.level);
    liveLegLow = Math.min(liveLegLow, activeAnalysis.pendingMajorBos.level);
  }
  const liveLegRange =
    Number.isFinite(liveLegHigh) && Number.isFinite(liveLegLow) && liveLegHigh > liveLegLow
      ? liveLegHigh - liveLegLow
      : activeAnalysis.atrCurrent * 10;

  // Build active-TF pivot-to-pivot major wave legs so 1-step lower-TF CHoCH & BOS
  // can be projected cleanly along the direction of each structural leg between consecutive major pivots.
  const rawMajorPivots = [...activeAnalysis.pivots]
    .filter((p) => p.tier === 'major')
    .sort((a, b) => a.index - b.index);
  const altMajorPivots: Array<{ index: number; price: number; type: 'high' | 'low' }> = [];
  for (const p of rawMajorPivots) {
    const prev = altMajorPivots[altMajorPivots.length - 1];
    if (!prev) {
      altMajorPivots.push({ index: p.index, price: p.price, type: p.type });
    } else if (prev.index === p.index) {
      continue;
    } else if (prev.type === p.type) {
      if (
        (p.type === 'high' && p.price >= prev.price) ||
        (p.type === 'low' && p.price <= prev.price)
      ) {
        altMajorPivots[altMajorPivots.length - 1] = {
          index: p.index,
          price: p.price,
          type: p.type,
        };
      }
    } else {
      altMajorPivots.push({ index: p.index, price: p.price, type: p.type });
    }
  }
  const activePivotLegs: Array<{
    startIndex: number;
    endIndex: number;
    direction: 'bullish' | 'bearish';
    isLive: boolean;
  }> = [];
  for (let k = 0; k < altMajorPivots.length - 1; k++) {
    const p1 = altMajorPivots[k];
    const p2 = altMajorPivots[k + 1];
    if (p2.index <= p1.index) continue;
    activePivotLegs.push({
      startIndex: p1.index,
      endIndex: p2.index,
      direction: p2.price >= p1.price ? 'bullish' : 'bearish',
      isLive: false,
    });
  }
  const lastMajorPivot = altMajorPivots[altMajorPivots.length - 1];
  if (lastMajorPivot && activeLastIdx > lastMajorPivot.index) {
    activePivotLegs.push({
      startIndex: lastMajorPivot.index,
      endIndex: activeLastIdx,
      direction: lastMajorPivot.type === 'high' ? 'bearish' : 'bullish',
      isLive: true,
    });
  }

  const findPivotLegForBreak = (breakIdx: number) => {
    for (let k = activePivotLegs.length - 1; k >= 0; k--) {
      const leg = activePivotLegs[k];
      if (breakIdx >= leg.startIndex - 0.5 && breakIdx <= leg.endIndex + 0.5) {
        return leg;
      }
    }
    return null;
  };

  const projectedLowerBreaks: StructureBreak[] = [];

  // 3. Project distinct breaks from 1-step lower timeframe (both CHoCH and BOS inside each pivot-to-pivot leg)
  //    Never project 2 timeframes down.
  for (let rank = 0; rank < lowerTfs.length; rank++) {
    const ltf = lowerTfs[rank];
    const lowerAnalysis = analyses[ltf];
    if (!lowerAnalysis || lowerAnalysis.candles.length < 15) continue;

    const lowerLabel = CHOCH_TF_LABELS[ltf];
    const isSecondLower = rank > 0;
    const historyCutoffIdx = isSecondLower ? Math.max(0, activeLastIdx - 60) : 0;

    // Pre-index which completed active-TF BOS legs contain a confirmed multi-wave pullback trend
    // in this lower TF (either a counter-trend CHoCH M OR >= 2 counter-trend BOS continuations)
    const legHasSustainedLowerPullback = new Set<number>();
    if (!isSecondLower) {
      completedBosLegs.forEach((leg, legIdx) => {
        let counterBos = 0;
        let hasCounterChochM = false;
        for (const lb of lowerAnalysis.breaks) {
          if (!lb.bodyConfirmed || lb.direction === leg.direction) continue;
          const mb = mapTimeToActiveLogicalIndex(lb.breakTime, activeCandles, activeTfSec);
          if (mb === null || mb < leg.startIndex - 0.5 || mb > leg.breakIndex + 0.5) continue;
          if (lb.type === 'CHoCH M' || lb.type === 'CHoCH') hasCounterChochM = true;
          if (lb.type === 'BOS') counterBos++;
        }
        if (hasCounterChochM || counterBos >= 2) {
          legHasSustainedLowerPullback.add(legIdx);
        }
      });
    }

    // In the current live active-TF leg, locate the latest lower-TF pro-trend BOS
    let latestLiveLtfProTrendBosIdx = -1;
    if (activeAnalysis.trend === 'bullish' || activeAnalysis.trend === 'bearish') {
      for (const ltfBrk of lowerAnalysis.breaks) {
        if (!ltfBrk.bodyConfirmed || ltfBrk.isInternal || ltfBrk.type !== 'BOS') continue;
        if (ltfBrk.direction !== activeAnalysis.trend) continue;
        const mb = mapTimeToActiveLogicalIndex(ltfBrk.breakTime, activeCandles, activeTfSec);
        if (mb !== null && mb >= lastActiveMajorEventIdx - 0.5 && mb > latestLiveLtfProTrendBosIdx) {
          latestLiveLtfProTrendBosIdx = mb;
        }
      }
    }

    for (const ltfBrk of lowerAnalysis.breaks) {
      if (!ltfBrk.bodyConfirmed) continue;
      const isChoch = isChochBreakType(ltfBrk.type);
      const isLowerBos = ltfBrk.type === 'BOS';
      if (!isChoch && !isLowerBos) continue;
      if (isSecondLower && (!isChoch || ltfBrk.type === 'CHoCH m')) continue;

      const rawMappedPivot = mapTimeToActiveLogicalIndex(
        ltfBrk.pivotTime,
        activeCandles,
        activeTfSec
      );
      const rawMappedBreak = mapTimeToActiveLogicalIndex(
        ltfBrk.breakTime,
        activeCandles,
        activeTfSec
      );
      if (rawMappedPivot === null || rawMappedBreak === null) continue;
      if (rawMappedBreak <= rawMappedPivot + 0.08) continue;

      const alignedPivotInfo = alignLowerPivotToActiveCandles(
        rawMappedPivot,
        ltfBrk.level,
        ltfBrk.direction === 'bullish' ? 'high' : 'low'
      );
      const alignedBreakIdx = alignLowerBreakEndToActiveCandles(
        alignedPivotInfo.idx,
        rawMappedBreak,
        alignedPivotInfo.level,
        ltfBrk.direction,
        alignedPivotInfo.levelMoved
      );
      if (alignedBreakIdx === null || alignedBreakIdx <= alignedPivotInfo.idx) continue;

      const mappedPivot = alignedPivotInfo.idx;
      const mappedBreak = alignedBreakIdx;
      const alignedLevel = alignedPivotInfo.level;
      const spanBars = mappedBreak - mappedPivot;

      const containingLeg = findPivotLegForBreak(mappedBreak);
      const isInLiveLeg =
        mappedBreak >= lastActiveMajorEventIdx - 0.5 ||
        Boolean(containingLeg?.isLive);

      // Inside completed pivot-to-pivot legs, project ONLY 1-step lower-TF CHoCH & BOS
      // moving in the leg's own direction (eliminating counter-trend chop inside completed legs).
      if (!isInLiveLeg && containingLeg && ltfBrk.direction !== containingLeg.direction) {
        continue;
      }

      // On intraday charts (1H / 15m), keep lower-TF analysis strictly focused on the
      // current live active leg (do not clutter completed historical legs with old 15m/5m lines),
      // and filter out tiny intraday consolidation whipsaws relative to the live leg range.
      if (isIntradayActive) {
        if (mappedBreak < lastActiveMajorEventIdx - 0.5) continue;
        let segHigh = -Infinity;
        let segLow = Infinity;
        const segStart = Math.max(0, Math.floor(mappedPivot));
        const segEnd = Math.min(activeLastIdx, Math.ceil(mappedBreak));
        for (let k = segStart; k <= segEnd; k++) {
          if (activeCandles[k].high > segHigh) segHigh = activeCandles[k].high;
          if (activeCandles[k].low < segLow) segLow = activeCandles[k].low;
        }
        const swingHeight =
          Number.isFinite(segHigh) && Number.isFinite(segLow) ? segHigh - segLow : 0;
        if (ltfBrk.type === 'CHoCH M' || ltfBrk.type === 'CHoCH') {
          if (swingHeight < liveLegRange * 0.2 && spanBars < 32) continue;
        } else if (ltfBrk.type === 'CHoCH m') {
          if (spanBars < 6 || swingHeight < liveLegRange * 0.14) continue;
        } else if (isLowerBos) {
          if (ltfBrk.isInternal || spanBars < 8 || swingHeight < liveLegRange * 0.18) continue;
        }
      }

      // Filter micro blips & keep lower-TF structure strictly at true 1-step lower-TF leg scale
      if (isSecondLower) {
        if (mappedBreak < historyCutoffIdx) continue;
        if (spanBars < 0.4) continue;
      } else {
        if (ltfBrk.type === 'CHoCH M') {
          if (spanBars < 0.25) continue;
        } else if (ltfBrk.type === 'CHoCH m') {
          // Allow internal pullback-reversal CHoCH m (reversing a sustained pullback leg back into the main wave)
          // with >= 1.5 active bars; regular CHoCH m needs >= 2.0 active bars so micro blips never appear.
          const minChmSpan = ltfBrk.isInternal ? 1.5 : 2.0;
          if (spanBars < minChmSpan || mappedBreak < historyCutoffIdx) continue;
        } else if (isLowerBos) {
          // Subtle 1-step lower-TF BOS inside active-TF pivot-to-pivot legs
          const minBosSpan = ltfBrk.isInternal ? 1.5 : 1.0;
          if (spanBars < minBosSpan || mappedBreak < historyCutoffIdx) continue;
        }
      }

      // Strict BOS invalidation for FAILED single blips, while PRESERVING genuine multi-wave
      // lower-TF pullback trends (CH M or >= 2 BOS continuations) inside completed active-TF BOS legs.
      let invalidatedByCompletedBos = false;
      for (let legIdx = 0; legIdx < completedBosLegs.length; legIdx++) {
        const leg = completedBosLegs[legIdx];
        if (
          ltfBrk.direction !== leg.direction &&
          mappedBreak >= leg.startIndex - 0.5 &&
          mappedBreak <= leg.breakIndex + 0.5
        ) {
          if (isSecondLower || !legHasSustainedLowerPullback.has(legIdx)) {
            invalidatedByCompletedBos = true;
            break;
          }
        }
      }
      if (invalidatedByCompletedBos) continue;

      // In the live active-TF leg, erase counter-trend lower-TF CHoCHs/BOS superseded by a pro-trend lower-TF BOS
      if (isChoch || isLowerBos) {
        const invalidatedByLiveBos =
          latestLiveLtfProTrendBosIdx >= 0 &&
          (activeAnalysis.trend === 'bullish' || activeAnalysis.trend === 'bearish') &&
          ltfBrk.direction !== activeAnalysis.trend &&
          mappedBreak >= lastActiveMajorEventIdx - 0.5 &&
          mappedBreak <= latestLiveLtfProTrendBosIdx + 0.25;
        if (invalidatedByLiveBos) continue;
      }

      const pivotTol = samePivotPriceTol(alignedLevel);

      // Single-timeframe ownership: if active TF already owns this structural pivot/level, do not duplicate
      const ownedByActiveTf = activeBreaks.some((atfBrk) => {
        if (!atfBrk.bodyConfirmed) return false;
        const sameKind = isChoch
          ? isChochBreakType(atfBrk.type)
          : atfBrk.type === 'BOS' || isChochBreakType(atfBrk.type);
        if (!sameKind) return false;
        if (atfBrk.direction !== ltfBrk.direction) return false;
        if (Math.abs(atfBrk.level - alignedLevel) > pivotTol) return false;

        const samePivotBar = Math.abs(mappedPivot - atfBrk.pivotIndex) <= 3.5;
        const sameBreakBar = Math.abs(mappedBreak - atfBrk.breakIndex) <= 2.5;
        return samePivotBar || sameBreakBar;
      });
      if (ownedByActiveTf) continue;

      // Law #2: A historical lower-TF CH m is valid when followed in the SAME WAVE by EITHER
      // a same-direction CH M OR at least 1 same-direction BOS continuation (sustained sub-leg).
      if (ltfBrk.type === 'CHoCH m') {
        const ltfHasLaterMajorEvent = lowerAnalysis.breaks.some(
          (ob) =>
            ob.bodyConfirmed &&
            !ob.isInternal &&
            (ob.type === 'BOS' || ob.type === 'CHoCH M' || ob.type === 'CHoCH') &&
            ob.breakIndex > ltfBrk.breakIndex
        );
        if (ltfHasLaterMajorEvent) {
          const nextWaveBoundaryIdx =
            lowerAnalysis.breaks.find(
              (mid) =>
                mid.id !== ltfBrk.id &&
                mid.bodyConfirmed &&
                mid.breakIndex > ltfBrk.breakIndex &&
                ((!mid.isInternal &&
                  (mid.type === 'BOS' || mid.type === 'CHoCH M' || mid.type === 'CHoCH') &&
                  mid.direction !== ltfBrk.direction) ||
                  (mid.type === 'CHoCH m' && mid.direction === ltfBrk.direction))
            )?.breakIndex ?? Infinity;

          const ltfHasFollowThrough = lowerAnalysis.breaks.some(
            (ob) =>
              ob.id !== ltfBrk.id &&
              ob.bodyConfirmed &&
              (ob.type === 'CHoCH M' || ob.type === 'CHoCH' || ob.type === 'BOS') &&
              ob.direction === ltfBrk.direction &&
              ob.breakIndex >= ltfBrk.breakIndex &&
              ob.breakIndex < nextWaveBoundaryIdx
          );

          if (!ltfHasFollowThrough) continue;
        }
      }

      // Avoid overlapping duplicates with already-projected higher-priority lower-TF overlays (e.g. 4H owns over 1H).
      // For sequential breaks from the SAME lower timeframe (e.g. CH m -> BOS -> BOS stepping up a pullback),
      // only suppress if their spans genuinely overlap — never suppress a clean next step starting at/after the prior break.
      const clusterTol = isSecondLower
        ? Math.max(activeAnalysis.atrCurrent * 0.85, Math.abs(alignedLevel) * 0.01)
        : lowerClusterPriceTol(alignedLevel);
      const duplicateProjected = projectedLowerBreaks.some((existing) => {
        if (existing.direction !== ltfBrk.direction) return false;
        if (Math.abs(existing.level - alignedLevel) > clusterTol) return false;
        if (existing.sourceTf === ltf) {
          return mappedPivot < existing.breakIndex - 0.5 && mappedBreak > existing.pivotIndex + 0.5;
        }
        return mappedPivot <= existing.breakIndex + 3 && mappedBreak >= existing.pivotIndex - 3;
      });
      // Never let a minor CHoCH m or internal BOS block a same-direction Major CHoCH M!
      if (duplicateProjected && ltfBrk.type !== 'CHoCH M') continue;

      // Never draw two same-TF, same-direction CH m in the same wave without an intervening CH M or opposite BOS
      if (ltfBrk.type === 'CHoCH m') {
        const duplicateSameTfChm = projectedLowerBreaks.some(
          (existing) =>
            existing.type === 'CHoCH m' &&
            existing.sourceTf === ltf &&
            existing.direction === ltfBrk.direction &&
            Math.abs(existing.breakIndex - mappedBreak) <= 40 &&
            !projectedLowerBreaks.some(
              (mid) =>
                mid.sourceTf === ltf &&
                (mid.type === 'CHoCH M' || (mid.type === 'BOS' && mid.direction !== ltfBrk.direction)) &&
                mid.breakIndex > Math.min(existing.breakIndex, mappedBreak) &&
                mid.breakIndex < Math.max(existing.breakIndex, mappedBreak)
            )
        );
        if (duplicateSameTfChm) continue;
      }

      projectedLowerBreaks.push({
        ...ltfBrk,
        id: `ltf-${ltf}-${ltfBrk.id}`,
        level: alignedLevel,
        pivotIndex: mappedPivot,
        breakIndex: mappedBreak,
        pivotTime: activeCandles[mappedPivot]?.time ?? ltfBrk.pivotTime,
        breakTime: activeCandles[mappedBreak]?.time ?? ltfBrk.breakTime,
        approxTf: lowerLabel,
        sourceTf: ltf,
        isLowerTfOverlay: true,
        isConfluence: false,
      });
    }
  }

  // Law #3 (CHoCH-before-BOS invariant):
  // A lower-TF BOS in direction D can NEVER appear as the first break of a new direction
  // without a visible preceding same-direction CHoCH (CH M or CH m) on that timeframe.
  // Furthermore, an internal pullback BOS must belong to an active (non-invalidated) internal wave
  // and progress monotonically in price (higher for bullish, lower for bearish) — preventing
  // stale internal waves from leaking an orphan BOS after a major crash or reversal.
  const breakSequenceRank = (b: StructureBreak): number => {
    if (b.type === 'CHoCH m') return 0;
    if (b.type === 'CHoCH M' || b.type === 'CHoCH') return 1;
    if (b.type === 'BOS') return 2;
    return 3;
  };

  const enforceChochBeforeBos = (breaksToCheck: StructureBreak[]): StructureBreak[] => {
    const sorted = [...breaksToCheck].sort((a, b) => {
      if (a.breakIndex !== b.breakIndex) return a.breakIndex - b.breakIndex;
      // Process active-TF structural shifts before lower-TF internal BOS on the same candle
      const aActive = a.isLowerTfOverlay ? 1 : 0;
      const bActive = b.isLowerTfOverlay ? 1 : 0;
      if (aActive !== bActive && (a.type === 'BOS' || b.type === 'BOS')) return aActive - bActive;
      return breakSequenceRank(a) - breakSequenceRank(b);
    });

    interface TfSeqState {
      dir: 'bullish' | 'bearish';
      lastLevel: number;
      isInternalWave: boolean;
    }
    const stateByTf = new Map<string, TfSeqState>();
    let latestChochDirAnyTf: 'bullish' | 'bearish' | null = null;
    const kept: StructureBreak[] = [];

    for (const b of sorted) {
      if (!b.isLowerTfOverlay) {
        if (b.isInternal && b.type === 'BOS') {
          // Active-TF large internal BOS (e.g. Gold Daily Mar 23 -> Jun 24 after CH M 4H):
          // requires a visible preceding same-direction CHoCH on the chart (active or lower TF).
          if (latestChochDirAnyTf === b.direction) {
            kept.push(b);
          }
          continue;
        }
        kept.push(b);
        if (isChochBreakType(b.type)) {
          latestChochDirAnyTf = b.direction;
        }
        // When an active-TF structural break fires in the opposite direction of a tracked
        // lower-TF internal pullback wave, that internal pullback is dead — clear it so a
        // subsequent crash bounce cannot inherit the stale internal wave as an orphan BOS.
        if (
          !b.isInternal &&
          (b.type === 'BOS' || b.type === 'CHoCH M' || b.type === 'CHoCH' || b.type === 'CHoCH / Liq')
        ) {
          for (const [k, st] of stateByTf.entries()) {
            if (st.isInternalWave && st.dir !== b.direction) {
              stateByTf.delete(k);
            }
          }
        }
        continue;
      }

      const tfKey = b.sourceTf ?? 'lower';

      if (isChochBreakType(b.type)) {
        stateByTf.set(tfKey, {
          dir: b.direction,
          lastLevel: b.level,
          isInternalWave: b.type === 'CHoCH m',
        });
        latestChochDirAnyTf = b.direction;
        kept.push(b);
        continue;
      }

      // 1-step lower-TF BOS: require a visible preceding same-direction CHoCH on that TF
      // (or, for a major lower-TF BOS, alignment with the active timeframe's confirmed trend direction)
      // and monotonic price progression for internal pullback waves so stale waves never leak orphan BOS.
      if (b.type === 'BOS') {
        const st = stateByTf.get(tfKey);
        if (st && st.dir === b.direction) {
          if (st.isInternalWave) {
            const progresses =
              b.direction === 'bullish' ? b.level > st.lastLevel : b.level < st.lastLevel;
            if (!progresses) continue;
          }
          st.lastLevel = b.level;
          kept.push(b);
          continue;
        }
        if (!b.isInternal && latestChochDirAnyTf === b.direction) {
          stateByTf.set(tfKey, {
            dir: b.direction,
            lastLevel: b.level,
            isInternalWave: false,
          });
          kept.push(b);
        }
        continue;
      }

      kept.push(b);
    }

    return kept;
  };

  // Pass 1: Enforce CHoCH-before-BOS across projected lower-TF breaks (with active-TF awareness)
  const sequencedAllPass1 = enforceChochBeforeBos([...projectedLowerBreaks, ...activeBreaks]);

  // Pass 2 (Law #2 final guard): For every historical (non-live) CH m across the combined overlay,
  // ensure a same-wave same-direction CH M OR BOS continuation is present at/after it
  // (before any opposite BOS/CH M or a newer same-direction CH m on the same timeframe).
  const afterLaw2Breaks = sequencedAllPass1.filter((b) => {
    if (!b.bodyConfirmed || b.type !== 'CHoCH m') return true;
    // Live leg (after last active major event): allow active CH m unless superseded by an opposite break on same TF
    // (including a pullback-reversal CHoCH m in the opposite direction that already reversed a failed counter-trend CHoCH m).
    if (b.breakIndex >= lastActiveMajorEventIdx - 0.5) {
      const invalidatedLaterOnSameTf = sequencedAllPass1.some(
        (ob) =>
          ob.bodyConfirmed &&
          ob.sourceTf === b.sourceTf &&
          (ob.type === 'BOS' ||
            ob.type === 'CHoCH M' ||
            ob.type === 'CHoCH' ||
            (ob.type === 'CHoCH m' && ob.isInternal && !b.isInternal)) &&
          ob.direction !== b.direction &&
          ob.breakIndex > b.breakIndex
      );
      if (!invalidatedLaterOnSameTf) return true;
    }

    const nextWaveBoundaryIdx = sequencedAllPass1
      .filter(
        (opp) =>
          opp.id !== b.id &&
          opp.bodyConfirmed &&
          opp.breakIndex > b.breakIndex &&
          (((opp.type === 'BOS' || opp.type === 'CHoCH M' || opp.type === 'CHoCH') &&
            opp.direction !== b.direction &&
            (b.isLowerTfOverlay || !opp.isLowerTfOverlay)) ||
            (opp.type === 'CHoCH m' &&
              opp.sourceTf === b.sourceTf &&
              opp.direction === b.direction))
      )
      .reduce((min, opp) => Math.min(min, opp.breakIndex), Infinity);

    const hasFollowThrough = sequencedAllPass1.some(
      (m) =>
        m.id !== b.id &&
        m.bodyConfirmed &&
        (m.type === 'CHoCH M' || m.type === 'CHoCH' || m.type === 'BOS') &&
        m.direction === b.direction &&
        (b.isLowerTfOverlay || !m.isLowerTfOverlay) &&
        m.breakIndex >= b.breakIndex &&
        m.breakIndex < nextWaveBoundaryIdx
    );
    return hasFollowThrough;
  });

  // Pass 3: Re-enforce CHoCH-before-BOS after Law #2 so any internal BOS whose parent CH m was pruned is also cleaned up
  const finalSequenced = enforceChochBeforeBos(afterLaw2Breaks);
  // Deduplicate: if a surviving lower-TF CHoCH M owns the exact same pivot/break & price as an active-TF internal BOS,
  // prefer the lower-TF CHoCH M label so the two lines never stack on top of each other.
  const dedupedFinal = finalSequenced.filter((b) => {
    if (!b.isLowerTfOverlay && b.isInternal && b.type === 'BOS') {
      const tol = samePivotPriceTol(b.level);
      const overlapsLowerChoch = finalSequenced.some(
        (lb) =>
          lb.isLowerTfOverlay &&
          isChochBreakType(lb.type) &&
          lb.direction === b.direction &&
          Math.abs(lb.level - b.level) <= tol &&
          (Math.abs(lb.pivotIndex - b.pivotIndex) <= 3.5 ||
            Math.abs(lb.breakIndex - b.breakIndex) <= 2.5)
      );
      if (overlapsLowerChoch) return false;
    }
    return true;
  });
  const filteredOverlayBreaks = [
    ...dedupedFinal.filter((b) => b.isLowerTfOverlay),
    ...dedupedFinal.filter((b) => !b.isLowerTfOverlay),
  ];

  // 4. Keep pivot dots strictly to active-TF major structural swings (no stray lower-TF dots cluttering the chart)
  return {
    overlayBreaks: filteredOverlayBreaks,
    overlayPendingTargets: buildOverlayPendingTargets(),
    overlayPivots: activeOverlayPivots,
  };
}

/**
 * Computes the Multi-Timeframe Structure Alignment Matrix across all timeframes,
 * extracts Higher-Timeframe (HTF) key levels, and builds the 3-timeframe
 * (Active TF + 2 Lower Timeframes Down) CHoCH, pullback BOS & hierarchical pivot overlay.
 */
export function buildMultiTimeframeContext(
  candlesByTf: Record<TimeframeId, Candle[]>,
  activeTf: TimeframeId,
  sensitivity: SensitivityMode
): {
  analyses: Record<TimeframeId, StructureAnalysisResult>;
  matrix: MtfRow[];
  htfLevels: HtfLevel[];
  lowerTimeframe: TimeframeId | null;
  lowerTimeframes: TimeframeId[];
  overlayBreaks: StructureBreak[];
  overlayPendingTargets: PendingChochTarget[];
  overlayPivots: ProjectedPivotOverlay[];
} {
  const analyses = {} as Record<TimeframeId, StructureAnalysisResult>;
  for (const tf of TIMEFRAME_ORDER) {
    analyses[tf] = analyzeMarketStructure(candlesByTf[tf] ?? [], tf, sensitivity);
  }

  const macroAnchorTrend = analyses['1d']?.trend ?? 'transition';

  const matrix: MtfRow[] = TIMEFRAME_ORDER.map((tf) => {
    const res = analyses[tf];
    const confirmed = res.breaks.filter((b) => b.bodyConfirmed);
    const lastConf = confirmed.length > 0 ? confirmed[confirmed.length - 1] : null;
    const sweepCount = res.breaks.filter((b) => !b.bodyConfirmed).length;

    const isBull = res.trend === 'bullish';
    const protectedLevel =
      res.pendingMajorChoch?.level ??
      (isBull ? res.protectedLow?.price ?? null : res.protectedHigh?.price ?? null);
    const protectedType = isBull
      ? res.protectedLow
        ? 'Protected Low'
        : null
      : res.protectedHigh
        ? 'Protected High'
        : null;

    let alignment: MtfRow['alignment'] = 'Aligned';
    if (res.trend === 'transition') {
      alignment = 'Reversal Shift';
    } else if (
      tf !== '1d' &&
      res.trend !== macroAnchorTrend &&
      macroAnchorTrend !== 'transition'
    ) {
      alignment = 'Counter-Trend Pullback';
    }

    return {
      timeframe: tf,
      label: TIMEFRAME_LABELS[tf],
      trend: res.trend,
      wavePhase: res.wavePhase,
      lastEvent: lastConf?.type ?? 'None',
      lastEventDirection: lastConf?.direction ?? null,
      lastEventLevel: lastConf?.level ?? null,
      protectedLevel,
      protectedType,
      alignment,
      pivotCount: res.pivots.length,
      sweepCount,
    };
  });

  const activeOrderIdx = TIMEFRAME_ORDER.indexOf(activeTf);
  const higherTfs = TIMEFRAME_ORDER.slice(0, activeOrderIdx);
  const htfLevels: HtfLevel[] = [];

  for (const htf of higherTfs) {
    const res = analyses[htf];
    if (res.protectedHigh) {
      htfLevels.push({
        id: `htf-${htf}-ph`,
        timeframe: htf,
        price: res.protectedHigh.price,
        label: `${TIMEFRAME_LABELS[htf]} Protected High`,
        kind: 'protected-high',
        direction: 'bearish',
      });
    }
    if (res.protectedLow) {
      htfLevels.push({
        id: `htf-${htf}-pl`,
        timeframe: htf,
        price: res.protectedLow.price,
        label: `${TIMEFRAME_LABELS[htf]} Protected Low`,
        kind: 'protected-low',
        direction: 'bullish',
      });
    }
    const lastConf = [...res.breaks].reverse().find((b) => b.bodyConfirmed);
    if (lastConf) {
      htfLevels.push({
        id: `htf-${htf}-brk`,
        timeframe: htf,
        price: lastConf.level,
        label: `${TIMEFRAME_LABELS[htf]} ${lastConf.type}`,
        kind: 'break-level',
        direction: lastConf.direction,
      });
    }
  }

  // Keep the complete MTF matrix, but only draw structure from the selected interval.
  const lowerTimeframes: TimeframeId[] = [];
  const lowerTimeframe = lowerTimeframes[0] ?? null;
  const { overlayBreaks, overlayPendingTargets, overlayPivots } = buildMultiTimeframeOverlay(
    activeTf,
    analyses[activeTf],
    lowerTimeframes,
    analyses
  );

  return {
    analyses,
    matrix,
    htfLevels,
    lowerTimeframe,
    lowerTimeframes,
    overlayBreaks,
    overlayPendingTargets,
    overlayPivots,
  };
}

export function formatPrice(price: number, symbol: string): string {
  if (!Number.isFinite(price)) return '—';
  const info = getSymbolInfo(symbol);

  if (info.unit === 'percent') {
    return `${price.toFixed(2)}%`;
  }
  if (info.unit === 'billions') {
    if (Math.abs(price) >= 1000) {
      return `$${(price / 1000).toFixed(2)}T`;
    }
    return `$${price.toFixed(2)}B`;
  }

  if (info.unit === 'irr' || info.unit === 'tmn' || info.category === 'iran_stocks') {
    return Math.round(price).toLocaleString('en-US');
  }

  const dp = info.precision;
  if (dp >= 6) {
    return price.toFixed(dp);
  }
  return price.toLocaleString('en-US', {
    minimumFractionDigits: dp,
    maximumFractionDigits: dp,
  });
}

function formatCompact(price: number): string {
  const abs = Math.abs(price);
  if (abs >= 1000) {
    return price.toLocaleString('en-US', { maximumFractionDigits: 1 });
  }
  if (abs >= 100) {
    return price.toFixed(2);
  }
  if (abs >= 1) {
    return price.toFixed(4);
  }
  if (abs >= 0.001) {
    return price.toFixed(5);
  }
  return price.toFixed(8);
}

/**
 * Relaxed OTE Evaluator strictly for COMPLEMENTARY / WITNESS charts (e.g., NEAR/BTC when analyzing NEAR/USDT,
 * or USDT.D / TOTAL2 / TOTAL3 when analyzing altcoins).
 *
 * Per user specification:
 *  - Primary signals keep strict Impulse > Pullback + strict first-touch mitigation rules.
 *  - Complementary witness charts do NOT require Impulse > Pullback and do NOT reject on early 0.382/0.50 dips;
 *    as long as the structural BOS/CHoCH wave's origin and 0.86 Fib haven't been broken and the current candle
 *    is sitting inside the 0.618–0.786 OTE zone (with tiny edge tolerance 0.60–0.80), it is a valid OTE witness!
 */
export function evaluateWitnessOte(
  candles: Candle[],
  analysis: StructureAnalysisResult
): {
  witnessZones: OteZone[];
  activeOtes: WitnessOteSnapshot[];
  pendingOtes: WitnessPendingOte[];
} {
  if (!candles.length) return { witnessZones: [], activeOtes: [], pendingOtes: [] };
  const n = candles.length;
  const latest = candles[n - 1];

  const scanExt = (fromIdx: number, toIdx: number, mode: 'high' | 'low') => {
    const start = Math.max(0, Math.min(n - 1, fromIdx));
    const end = Math.max(start, Math.min(n - 1, toIdx));
    let bestIdx = start;
    let bestVal = mode === 'high' ? -Infinity : Infinity;
    for (let k = start; k <= end; k++) {
      if (mode === 'high' && candles[k].high >= bestVal) {
        bestVal = candles[k].high;
        bestIdx = k;
      } else if (mode === 'low' && candles[k].low <= bestVal) {
        bestVal = candles[k].low;
        bestIdx = k;
      }
    }
    return { idx: bestIdx, price: bestVal };
  };

  const witnessZones: OteZone[] = [...analysis.oteZones];
  const seenKey = new Set(
    witnessZones.map((z) => `${z.direction}:${z.startIndex}:${z.endIndex}`)
  );

  const confirmedBreaks = analysis.breaks.filter((b) => b.bodyConfirmed && !b.isLowerTfOverlay);
  const majorBreaks = confirmedBreaks.filter(
    (b) => !b.isInternal && (b.type === 'BOS' || b.type === 'CHoCH M' || b.type === 'CHoCH')
  );
  const latestMajor = majorBreaks.length > 0 ? majorBreaks[majorBreaks.length - 1] : null;

  const candidates: Array<{ brk: StructureBreak; scope: 'major' | 'sub' }> = [];
  let witnessMajorStartIdx = 0;
  if (latestMajor) {
    candidates.push({ brk: latestMajor, scope: 'major' });
    witnessMajorStartIdx = scanExt(
      Math.min(latestMajor.pivotIndex + 1, latestMajor.breakIndex),
      latestMajor.breakIndex,
      latestMajor.direction === 'bullish' ? 'low' : 'high'
    ).idx;
  }
  const minSubIdx = latestMajor ? latestMajor.breakIndex : 0;
  const postSubBreaks = confirmedBreaks
    .filter((b) => b.breakIndex > minSubIdx && (b.type === 'BOS' || b.type === 'CHoCH m'))
    .slice(-2);
  const inLegSubBreaks =
    postSubBreaks.length === 0 && latestMajor
      ? confirmedBreaks
          .filter(
            (b) =>
              b.breakIndex > witnessMajorStartIdx &&
              b.breakIndex <= latestMajor.breakIndex &&
              b.id !== latestMajor.id &&
              b.direction === latestMajor.direction &&
              (b.type === 'BOS' || b.type === 'CHoCH m')
          )
          .slice(-1)
      : [];
  for (const sb of postSubBreaks.length > 0 ? postSubBreaks : inLegSubBreaks) {
    candidates.push({ brk: sb, scope: 'sub' });
  }

  for (const { brk, scope } of candidates) {
    const startExt = scanExt(
      Math.min(brk.pivotIndex + 1, brk.breakIndex),
      brk.breakIndex,
      brk.direction === 'bullish' ? 'low' : 'high'
    );

    const minWitnessDisp = Math.max(1e-12, analysis.atrCurrent * 1.2);
    let bestEndIdx = Math.max(0, Math.min(n - 1, brk.breakIndex));
    let bestEndPrice =
      brk.direction === 'bullish' ? candles[bestEndIdx].high : candles[bestEndIdx].low;
    for (let k = bestEndIdx + 1; k < n; k++) {
      const b = candles[k];
      const curSpan = Math.abs(bestEndPrice - startExt.price);
      if (curSpan >= minWitnessDisp) {
        const curFib618 = bestEndPrice + (startExt.price - bestEndPrice) * 0.618;
        if (brk.direction === 'bullish' ? b.low <= curFib618 : b.high >= curFib618) {
          break;
        }
      }
      if (brk.direction === 'bullish' && b.high >= bestEndPrice) {
        bestEndPrice = b.high;
        bestEndIdx = k;
      } else if (brk.direction === 'bearish' && b.low <= bestEndPrice) {
        bestEndPrice = b.low;
        bestEndIdx = k;
      }
    }
    const endExt = { idx: bestEndIdx, price: bestEndPrice };

    if (endExt.idx <= startExt.idx) continue;
    const span = Math.abs(endExt.price - startExt.price);
    if (span <= minWitnessDisp) continue;

    // Only reject if origin was cleanly broken, price blew past 0.86 Fib (close) / 0.90 (wick),
    // or the OTE was already touched and completed its full target beyond endExt.price.
    const fib618 = endExt.price + (startExt.price - endExt.price) * 0.618;
    const fib786 = endExt.price + (startExt.price - endExt.price) * 0.786;
    const fib860 = endExt.price + (startExt.price - endExt.price) * 0.86;
    const fib900 = endExt.price + (startExt.price - endExt.price) * 0.9;

    let invalidated = false;
    for (let k = brk.breakIndex + 1; k < n; k++) {
      if (brk.direction === 'bullish' && candles[k].close < startExt.price) {
        invalidated = true;
        break;
      }
      if (brk.direction === 'bearish' && candles[k].close > startExt.price) {
        invalidated = true;
        break;
      }
    }
    if (!invalidated) {
      let touchedOteIdx = -1;
      for (let k = endExt.idx + 1; k < n; k++) {
        const b = candles[k];
        if (
          brk.direction === 'bullish'
            ? b.close < fib860 || b.low < fib900
            : b.close > fib860 || b.high > fib900
        ) {
          invalidated = true;
          break;
        }
        const touchesOte = brk.direction === 'bullish' ? b.low <= fib618 : b.high >= fib618;
        if (touchedOteIdx === -1) {
          if (touchesOte) touchedOteIdx = k;
        } else if (
          k > touchedOteIdx &&
          (brk.direction === 'bullish' ? b.high > endExt.price : b.low < endExt.price)
        ) {
          invalidated = true;
          break;
        }
      }
    }
    if (invalidated || hasOteReacted(candles, endExt.idx, startExt.price, endExt.price)) continue;

    const key = `${brk.direction}:${startExt.idx}:${endExt.idx}`;
    if (seenKey.has(key)) continue;
    seenKey.add(key);

    const kind: 'BOS' | 'CHoCH' = brk.type === 'BOS' ? 'BOS' : 'CHoCH';
    witnessZones.push({
      id: `witness-ote-${scope}-${kind.toLowerCase()}-${brk.id}-${startExt.idx}-${endExt.idx}`,
      kind,
      scope,
      label: kind === 'BOS' ? 'OTE BOS' : scope === 'major' ? 'OTE CH M' : 'OTE CH m',
      direction: brk.direction,
      breakId: brk.id,
      ...(kind === 'BOS' && typeof brk.bosNumber === 'number' && brk.bosNumber >= 1
        ? { bosNumber: brk.bosNumber }
        : {}),
      startIndex: startExt.idx,
      endIndex: endExt.idx,
      startTime: candles[startExt.idx]?.time ?? 0,
      endTime: candles[endExt.idx]?.time ?? 0,
      startPrice: startExt.price,
      endPrice: endExt.price,
      fib618,
      fib786,
    });
  }

  const activeOtes: WitnessOteSnapshot[] = [];
  const pendingOtes: WitnessPendingOte[] = [];
  for (const z of witnessZones) {
    const span = Math.abs(z.endPrice - z.startPrice);
    if (span <= 1e-12) continue;
    const fib600 = z.endPrice + (z.startPrice - z.endPrice) * 0.6;
    const fib800 = z.endPrice + (z.startPrice - z.endPrice) * 0.8;
    const lo = Math.min(fib600, fib800);
    const hi = Math.max(fib600, fib800);
    const closeInside = latest.close >= lo && latest.close <= hi;
    const wickTouches = latest.low <= hi && latest.high >= lo;

    if (!closeInside && !wickTouches) {
      const zoneLo = Math.min(z.fib618, z.fib786);
      const zoneHi = Math.max(z.fib618, z.fib786);
      const nearestEdge = latest.close < zoneLo ? zoneLo : zoneHi;
      const distPct =
        latest.close > 0 ? (Math.abs(nearestEdge - latest.close) / latest.close) * 100 : 0;
      pendingOtes.push({
        kind: z.kind,
        label: z.label,
        direction: z.direction,
        fib618: z.fib618,
        fib786: z.fib786,
        distancePct: Number(distPct.toFixed(1)),
      });
      continue;
    }

    let retPct = 61.8;
    if (z.direction === 'bullish') {
      const ref = closeInside ? latest.close : Math.min(hi, Math.max(lo, latest.low));
      retPct = ((z.endPrice - ref) / span) * 100;
    } else {
      const ref = closeInside ? latest.close : Math.min(hi, Math.max(lo, latest.high));
      retPct = ((ref - z.endPrice) / span) * 100;
    }
    retPct = Math.max(60, Math.min(80, retPct));

    activeOtes.push({
      kind: z.kind,
      scope: z.scope,
      label: z.label,
      direction: z.direction,
      startIndex: z.startIndex,
      endIndex: z.endIndex,
      startPrice: z.startPrice,
      endPrice: z.endPrice,
      fib618: z.fib618,
      fib786: z.fib786,
      retracementPct: Number(retPct.toFixed(1)),
    });
  }

  activeOtes.sort((a, b) => {
    if (a.kind !== b.kind) return a.kind === 'BOS' ? -1 : 1;
    return Math.abs(a.retracementPct - 70.5) - Math.abs(b.retracementPct - 70.5);
  });

  pendingOtes.sort((a, b) => a.distancePct - b.distancePct);

  return { witnessZones, activeOtes, pendingOtes };
}
