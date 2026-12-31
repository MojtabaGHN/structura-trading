import type { Candle, StructureAnalysisResult } from '../types/market.ts';

export interface CorrectiveTrendlinePivot {
  index: number;
  time: number;
  price: number;
}

export interface CorrectiveTrendlineBreakout {
  /** Candle index where a confirmed body close broke beyond the extended trendline */
  index: number;
  time: number;
  closePrice: number;
  linePriceAtBreakout: number;
  /** Direction of the breakout (matches the main impulse wave direction) */
  direction: 'bullish' | 'bearish';
}

export interface MainImpulseWave {
  direction: 'bullish' | 'bearish';
  originIndex: number;
  originPrice: number;
  impulseEndIndex: number;
  impulseEndPrice: number;
  source: 'major_ote' | 'major_break' | 'wave_leg';
}

export interface CorrectiveTrendline {
  id: string;
  /** Direction of the MAIN impulse wave */
  impulseDirection: 'bullish' | 'bearish';
  /** Direction of the CORRECTION ('bearish' = اصلاح نزولی, 'bullish' = اصلاح صعودی) */
  correctionDirection: 'bullish' | 'bearish';
  impulseStartIndex: number;
  impulseStartPrice: number;
  impulseEndIndex: number;
  impulseEndPrice: number;
  /** Anchor 1: exact start pivot of the correction (high in bearish correction, low in bullish correction) */
  anchor1: CorrectiveTrendlinePivot;
  /** Anchor 2: valid lower high (bearish correction) or higher low (bullish correction) of the SAME correction */
  anchor2: CorrectiveTrendlinePivot;
  /** Constant slope in price units per candle index (strictly < 0 for bearish correction, > 0 for bullish correction) */
  slopePerBar: number;
  /** Ordered list of confirmed outer-edge touches on the line (length >= 2) */
  touches: CorrectiveTrendlinePivot[];
  touchCount: number;
  /** True when >= 3 touches confirm the trendline */
  hasThirdTouch: boolean;
  /** Deepest extreme reached by this correction */
  correctionExtremeIndex: number;
  correctionExtremePrice: number;
  /** Right-side ray projection index (continued forward with exact same slopePerBar) */
  extendedEndIndex: number;
  extendedEndPrice: number;
  /**
   * Breakout confirmation is evaluated strictly AFTER line geometry is finalized.
   * Drawing the trendline NEVER depends on whether breakout is null or confirmed.
   */
  breakout: CorrectiveTrendlineBreakout | null;
}

/**
 * Computes the exact price along a trendline at any bar index `idx` using its constant slope.
 */
export function evaluateTrendlinePrice(
  anchor1: Pick<CorrectiveTrendlinePivot, 'index' | 'price'>,
  slopePerBar: number,
  idx: number
): number {
  return anchor1.price + slopePerBar * (idx - anchor1.index);
}

function scanBarExtremum(
  candles: readonly Candle[],
  fromIdx: number,
  toIdx: number,
  mode: 'high' | 'low'
): { idx: number; price: number } {
  const lo = Math.max(0, Math.min(candles.length - 1, fromIdx));
  const hi = Math.max(lo, Math.min(candles.length - 1, toIdx));
  let bestIdx = lo;
  let bestPrice = mode === 'high' ? candles[lo].high : candles[lo].low;
  for (let i = lo + 1; i <= hi; i++) {
    const val = mode === 'high' ? candles[i].high : candles[i].low;
    if (mode === 'high' ? val >= bestPrice : val <= bestPrice) {
      bestPrice = val;
      bestIdx = i;
    }
  }
  return { idx: bestIdx, price: bestPrice };
}

function computeLocalAtr(candles: readonly Candle[], period = 14): number {
  if (candles.length < 2) return 0;
  const start = Math.max(1, candles.length - Math.max(period * 2, 28));
  let sum = 0;
  let count = 0;
  for (let i = start; i < candles.length; i++) {
    const cur = candles[i];
    const prev = candles[i - 1];
    const tr = Math.max(
      cur.high - cur.low,
      Math.abs(cur.high - prev.close),
      Math.abs(cur.low - prev.close)
    );
    if (Number.isFinite(tr) && tr > 0) {
      sum += tr;
      count++;
    }
  }
  return count > 0 ? sum / count : 0;
}

/**
 * Step 1: Identify the active MAIN impulse wave (A -> B) whose correction belongs to this same wave.
 * Never mixes pivots across different waves.
 */
export function detectMainImpulseWave(
  candles: readonly Candle[],
  analysis: Pick<StructureAnalysisResult, 'breaks' | 'oteZones' | 'waveLegs' | 'atrCurrent'>
): MainImpulseWave | null {
  if (candles.length < 12) return null;
  const atr =
    Number.isFinite(analysis.atrCurrent) && analysis.atrCurrent > 0
      ? analysis.atrCurrent
      : computeLocalAtr(candles);

  // Priority 1: Latest major confirmed structural break (BOS / CHoCH M / CHoCH)
  const majorBreaks = analysis.breaks.filter(
    (b) =>
      !b.isLowerTfOverlay &&
      !b.isInternal &&
      b.bodyConfirmed &&
      (b.type === 'BOS' || b.type === 'CHoCH M' || b.type === 'CHoCH')
  );
  const latestMajor = majorBreaks.length > 0 ? majorBreaks[majorBreaks.length - 1] : null;

  if (latestMajor) {
    // Check if an active major OTE zone already resolved the exact A -> B boundaries for this break
    const matchingMajorOte = analysis.oteZones.find(
      (z) => z.scope === 'major' && z.breakId === latestMajor.id
    );
    if (
      matchingMajorOte &&
      matchingMajorOte.endIndex > matchingMajorOte.startIndex &&
      matchingMajorOte.endIndex < candles.length
    ) {
      const originIndex = matchingMajorOte.startIndex;
      const originPrice =
        matchingMajorOte.direction === 'bullish'
          ? candles[originIndex].low
          : candles[originIndex].high;
      const impulseEndIndex = matchingMajorOte.endIndex;
      const impulseEndPrice =
        matchingMajorOte.direction === 'bullish'
          ? candles[impulseEndIndex].high
          : candles[impulseEndIndex].low;
      if (Math.abs(impulseEndPrice - originPrice) > 1e-12) {
        return {
          direction: matchingMajorOte.direction,
          originIndex,
          originPrice,
          impulseEndIndex,
          impulseEndPrice,
          source: 'major_ote',
        };
      }
    }

    // Derive the exact main impulse wave directly from the latest major break (works even BEFORE OTE 61.8% is reached)
    const dir = latestMajor.direction;
    const originExt = scanBarExtremum(
      candles,
      Math.min(latestMajor.pivotIndex + 1, latestMajor.breakIndex),
      latestMajor.breakIndex,
      dir === 'bullish' ? 'low' : 'high'
    );

    const start = Math.max(0, Math.min(candles.length - 1, latestMajor.breakIndex));
    let bestIdx = start;
    let bestPrice = dir === 'bullish' ? candles[start].high : candles[start].low;
    const minDisp = Math.max(atr * 1.5, Math.abs(originExt.price) * 0.002);

    for (let k = start + 1; k < candles.length; k++) {
      const bar = candles[k];
      // Stop if wave origin is broken by candle close
      if (dir === 'bullish' ? bar.close < originExt.price : bar.close > originExt.price) {
        return null;
      }
      const span = Math.abs(bestPrice - originExt.price);
      if (span >= minDisp) {
        // Once price retraces meaningfully (>= 38.2% into the main wave), the impulse wave has peaked at bestIdx
        // unless price subsequently makes a new extreme before reaching 61.8% OTE
        const fib618 = bestPrice + (originExt.price - bestPrice) * 0.618;
        const enteredOte = dir === 'bullish' ? bar.low <= fib618 : bar.high >= fib618;
        if (enteredOte) {
          break;
        }
      }
      if (dir === 'bullish') {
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

    if (bestIdx > originExt.idx && Math.abs(bestPrice - originExt.price) > 1e-12) {
      return {
        direction: dir,
        originIndex: originExt.idx,
        originPrice: originExt.price,
        impulseEndIndex: bestIdx,
        impulseEndPrice: bestPrice,
        source: 'major_break',
      };
    }
  }

  // Priority 2 fallback: Latest structural impulse waveLeg (when no major break exists yet in a short/synthetic series)
  const candidateLegs = analysis.waveLegs
    .filter((leg) => !leg.id.startsWith('wave-ote-pb-') && leg.endIndex > leg.startIndex)
    .sort((a, b) => b.endIndex - a.endIndex);

  for (const leg of candidateLegs) {
    if (leg.endIndex >= candles.length - 4) continue;
    const dir = leg.direction;
    const originPrice = dir === 'bullish' ? candles[leg.startIndex].low : candles[leg.startIndex].high;
    const endPrice = dir === 'bullish' ? candles[leg.endIndex].high : candles[leg.endIndex].low;
    if (Math.abs(endPrice - originPrice) <= 1e-12) continue;

    let originBroken = false;
    let endSurpassed = false;
    for (let k = leg.endIndex + 1; k < candles.length; k++) {
      if (dir === 'bullish' ? candles[k].close < originPrice : candles[k].close > originPrice) {
        originBroken = true;
        break;
      }
      if (dir === 'bullish' ? candles[k].close > endPrice : candles[k].close < endPrice) {
        endSurpassed = true;
        break;
      }
    }
    if (originBroken || endSurpassed) continue;

    return {
      direction: dir,
      originIndex: leg.startIndex,
      originPrice,
      impulseEndIndex: leg.endIndex,
      impulseEndPrice: endPrice,
      source: 'wave_leg',
    };
  }

  return null;
}

/**
 * Separate Step: Confirm whether a candle body close broke beyond the finalized corrective trendline.
 * Strictly decoupled from trendline construction and anchor selection.
 */
export function evaluateCorrectiveTrendlineBreakout(
  candles: readonly Candle[],
  anchor1: CorrectiveTrendlinePivot,
  slopePerBar: number,
  correctionDirection: 'bullish' | 'bearish',
  scanStartIndex: number,
  scanEndIndex: number,
  breakBuffer: number
): CorrectiveTrendlineBreakout | null {
  const start = Math.max(anchor1.index + 1, scanStartIndex);
  const end = Math.min(candles.length - 1, scanEndIndex);
  for (let k = start; k <= end; k++) {
    const linePrice = evaluateTrendlinePrice(anchor1, slopePerBar, k);
    const bar = candles[k];
    const broke =
      correctionDirection === 'bearish'
        ? bar.close > linePrice + breakBuffer
        : bar.close < linePrice - breakBuffer;
    if (broke) {
      return {
        index: k,
        time: bar.time,
        closePrice: bar.close,
        linePriceAtBreakout: linePrice,
        direction: correctionDirection === 'bearish' ? 'bullish' : 'bearish',
      };
    }
  }
  return null;
}

/**
 * Checks whether candle `idx` is a genuine local swing pivot inside the correction window
 * (handles 2-bar flat tops/bottoms by selecting the rightmost bar so the outer edge never cuts through the neighbor).
 */
function isLocalCorrectionPivot(
  candles: readonly Candle[],
  idx: number,
  windowStart: number,
  windowEnd: number,
  mode: 'high' | 'low',
  leftBars = 2,
  rightBars = 2
): boolean {
  if (idx - leftBars < windowStart || idx + rightBars > windowEnd) return false;
  const val = mode === 'high' ? candles[idx].high : candles[idx].low;

  let strictlyBetterLeft = false;
  for (let k = idx - leftBars; k < idx; k++) {
    const v = mode === 'high' ? candles[k].high : candles[k].low;
    if (mode === 'high' ? v > val : v < val) return false;
    if (mode === 'high' ? v < val : v > val) strictlyBetterLeft = true;
  }

  let strictlyBetterRight = false;
  for (let k = idx + 1; k <= idx + rightBars; k++) {
    const v = mode === 'high' ? candles[k].high : candles[k].low;
    // Strict on right side (prefer the rightmost bar of an equal top/bottom so the sloped edge never cuts the next bar)
    if (mode === 'high' ? v >= val : v <= val) return false;
    strictlyBetterRight = true;
  }

  return strictlyBetterLeft && strictlyBetterRight;
}

/**
 * Strict outer-edge envelope verification:
 * Ensures the corrective trendline sits cleanly on the outer edge of the correction
 * and NEVER passes through candle bodies or wicks between anchor1 and guardEndIdx.
 */
function passesOuterEdgeCheck(
  candles: readonly Candle[],
  anchor1: CorrectiveTrendlinePivot,
  anchor2Index: number,
  slopePerBar: number,
  correctionDirection: 'bullish' | 'bearish',
  guardEndIdx: number,
  wickEps: number
): boolean {
  const end = Math.min(candles.length - 1, guardEndIdx);
  for (let k = anchor1.index + 1; k <= end; k++) {
    if (k === anchor2Index) continue;
    const linePrice = evaluateTrendlinePrice(anchor1, slopePerBar, k);
    const bar = candles[k];
    const prevBar = candles[k - 1];
    const prevLinePrice = evaluateTrendlinePrice(anchor1, slopePerBar, k - 1);

    if (correctionDirection === 'bearish') {
      const bodyTop = Math.max(bar.open, bar.close);
      // A red rejection bar immediately departing from an edge touch on bar k-1 opens near close[k-1] <= line(k-1)
      // and closes strictly below line(k) without making a higher high than bar k-1.
      const isCleanDepartureFromTouch =
        bar.close < bar.open &&
        bar.close <= linePrice &&
        bar.open <= prevLinePrice + wickEps &&
        bar.high <= Math.min(prevBar.high, prevLinePrice) + wickEps;
      if (isCleanDepartureFromTouch) continue;

      // Upper edge of bearish correction: no candle body or wick may pierce above the line
      if (bodyTop > linePrice) return false;
      if (bar.high > linePrice + wickEps) return false;
    } else {
      const bodyBot = Math.min(bar.open, bar.close);
      const isCleanDepartureFromTouch =
        bar.close > bar.open &&
        bar.close >= linePrice &&
        bar.open >= prevLinePrice - wickEps &&
        bar.low >= Math.max(prevBar.low, prevLinePrice) - wickEps;
      if (isCleanDepartureFromTouch) continue;

      // Lower edge of bullish correction: no candle body or wick may pierce below the line
      if (bodyBot < linePrice) return false;
      if (bar.low < linePrice - wickEps) return false;
    }
  }
  return true;
}

interface ScoredCandidate {
  anchor2: CorrectiveTrendlinePivot;
  slopePerBar: number;
  touches: CorrectiveTrendlinePivot[];
  touchCount: number;
  beforeDeepestExtreme: boolean;
  madeNewCorrectiveExtreme: boolean;
  breakout: CorrectiveTrendlineBreakout | null;
  spanBars: number;
}

/**
 * Main entry point: computes the automatic corrective trendline for the active main wave's correction.
 *
 * Rules strictly enforced:
 * 1. Identify the main impulse wave and the correction belonging ONLY to that same wave.
 * 2. Bearish correction: anchor from correction start HIGH -> valid lower HIGH of that same correction.
 *    Bullish correction: anchor from correction start LOW -> valid higher LOW of that same correction.
 * 3. Never take pivots from different waves.
 * 4. Strict outer-edge placement: line NEVER cuts through candle bodies or wicks between the two pivots (or up to the deepest corrective extreme).
 * 5. Two valid pivots suffice; a 3rd+ touch provides stronger confirmation and priority.
 * 6. Extends forward with the exact same slope; breakout confirmation is strictly decoupled from line drawing.
 * 7. Returns null (never draws an imaginary/speculative line) if two valid pivots do not exist.
 */
export function computeCorrectiveTrendline(
  candles: readonly Candle[],
  analysis: Pick<StructureAnalysisResult, 'breaks' | 'oteZones' | 'waveLegs' | 'atrCurrent'>,
  options?: { explicitMainWave?: MainImpulseWave | null }
): CorrectiveTrendline | null {
  if (candles.length < 12) return null;

  const wave =
    options?.explicitMainWave !== undefined
      ? options.explicitMainWave
      : detectMainImpulseWave(candles, analysis);
  if (!wave) return null;

  const impulseDir = wave.direction;
  const correctionDir: 'bullish' | 'bearish' = impulseDir === 'bullish' ? 'bearish' : 'bullish';
  const idx0 = wave.impulseEndIndex;
  if (idx0 < 0 || idx0 >= candles.length - 5) return null;

  const price0 = correctionDir === 'bearish' ? candles[idx0].high : candles[idx0].low;
  const impulseSpan = Math.abs(wave.impulseEndPrice - wave.originPrice);
  if (impulseSpan <= 1e-12) return null;

  const atr =
    Number.isFinite(analysis.atrCurrent) && analysis.atrCurrent > 0
      ? analysis.atrCurrent
      : computeLocalAtr(candles);

  // Determine the exact boundary of THIS SAME wave's correction (never cross into a different wave)
  let correctionWindowEnd = candles.length - 1;
  let exceededCorrectionStartAt = -1;
  for (let k = idx0 + 1; k < candles.length; k++) {
    const bar = candles[k];
    // If main wave origin is broken by candle close, the main wave is invalidated -> no valid line for this wave
    if (impulseDir === 'bullish' ? bar.close < wave.originPrice : bar.close > wave.originPrice) {
      return null;
    }
    // If price closes beyond the impulse extreme (past P0 in impulse direction), the correction ended before k
    if (impulseDir === 'bullish' ? bar.close > price0 : bar.close < price0) {
      exceededCorrectionStartAt = k;
      correctionWindowEnd = k - 1;
      break;
    }
  }

  // If price already broke well past P0 many bars ago into a new impulse wave, this correction is finished
  if (exceededCorrectionStartAt !== -1 && candles.length - 1 - exceededCorrectionStartAt > 6) {
    return null;
  }

  if (correctionWindowEnd - idx0 < 5) return null;

  // Locate the deepest extreme of THIS correction (lowest low in bearish correction, highest high in bullish correction)
  const deepestExt = scanBarExtremum(
    candles,
    idx0 + 1,
    correctionWindowEnd,
    correctionDir === 'bearish' ? 'low' : 'high'
  );
  const correctionDepth =
    correctionDir === 'bearish' ? price0 - deepestExt.price : deepestExt.price - price0;

  // Must be a genuine correction of the main wave (not a tiny 1-tick pause)
  const minCorrectionDepth = Math.max(atr * 0.85, impulseSpan * 0.14);
  if (correctionDepth < minCorrectionDepth) return null;

  const anchor1: CorrectiveTrendlinePivot = {
    index: idx0,
    time: candles[idx0].time,
    price: price0,
  };

  const minPriceDeltaFromP0 = Math.max(atr * 0.2, impulseSpan * 0.02);
  const minInitialMoveBeforeP1 = Math.max(atr * 0.6, impulseSpan * 0.12);
  const breakBuffer = Math.max(atr * 0.05, impulseSpan * 0.002);
  const touchTol = Math.max(atr * 0.2, impulseSpan * 0.016);

  const validCandidates: ScoredCandidate[] = [];

  for (let i = idx0 + 3; i <= correctionWindowEnd - 2; i++) {
    const mode: 'high' | 'low' = correctionDir === 'bearish' ? 'high' : 'low';
    if (!isLocalCorrectionPivot(candles, i, idx0 + 1, correctionWindowEnd, mode, 2, 2)) {
      continue;
    }

    const price1 = mode === 'high' ? candles[i].high : candles[i].low;

    // Bearish correction => strictly lower high; Bullish correction => strictly higher low
    const signedDiff = correctionDir === 'bearish' ? price0 - price1 : price1 - price0;
    if (signedDiff < minPriceDeltaFromP0) continue;

    // Must have a genuine corrective leg BEFORE pivot i, a genuine bounce/dip INTO pivot i, and a real reaction AFTER pivot i
    const preExt = scanBarExtremum(
      candles,
      idx0 + 1,
      i - 1,
      correctionDir === 'bearish' ? 'low' : 'high'
    );
    const moveBeforeP1 =
      correctionDir === 'bearish' ? price0 - preExt.price : preExt.price - price0;
    if (moveBeforeP1 < minInitialMoveBeforeP1) continue;

    const swingIntoP1 =
      correctionDir === 'bearish' ? price1 - preExt.price : preExt.price - price1;
    const minSwingIntoP1 = Math.max(atr * 0.28, moveBeforeP1 * 0.16);
    if (swingIntoP1 < minSwingIntoP1) continue;

    const postScanLimit = Math.min(correctionWindowEnd, i + Math.max(12, Math.floor((i - idx0) * 1.5)));
    const postExt = scanBarExtremum(
      candles,
      i + 1,
      postScanLimit,
      correctionDir === 'bearish' ? 'low' : 'high'
    );
    const reactionAfterP1 =
      correctionDir === 'bearish' ? price1 - postExt.price : postExt.price - price1;
    const minReactionAfterP1 = Math.max(atr * 0.32, swingIntoP1 * 0.24);
    if (reactionAfterP1 < minReactionAfterP1) continue;

    const madeNewCorrectiveExtreme =
      correctionDir === 'bearish' ? postExt.price < preExt.price : postExt.price > preExt.price;

    const slopePerBar = (price1 - price0) / (i - idx0);
    if (correctionDir === 'bearish' ? slopePerBar >= 0 : slopePerBar <= 0) continue;

    // Tiny rounding tolerance for wicks only; candle bodies have ZERO violation tolerance
    const wickEps = Math.max(1e-12, Math.abs(price1 - price0) * 0.0025);

    // If pivot i occurs before the deepest corrective extreme, guard the entire edge through deepestExt.idx
    // so the line sits on the true outer envelope of the correction and never slices through intermediate rallies.
    // Otherwise (developing correction after the first trough/peak), strictly guard all candles between idx0 and i.
    const beforeDeepestExtreme = i < deepestExt.idx;
    const guardEndIdx = beforeDeepestExtreme ? deepestExt.idx : i;

    if (!passesOuterEdgeCheck(candles, anchor1, i, slopePerBar, correctionDir, guardEndIdx, wickEps)) {
      continue;
    }

    const anchor2: CorrectiveTrendlinePivot = {
      index: i,
      time: candles[i].time,
      price: price1,
    };

    // Separate step: evaluate breakout confirmation AFTER the guarded corrective segment
    const breakout = evaluateCorrectiveTrendlineBreakout(
      candles,
      anchor1,
      slopePerBar,
      correctionDir,
      guardEndIdx + 1,
      candles.length - 1,
      breakBuffer
    );

    // Count valid outer-edge touches BEFORE any confirmed breakout (2 touches valid, 3+ touches extra confirmation)
    const touchScanEnd = breakout
      ? Math.min(correctionWindowEnd, breakout.index - 1)
      : correctionWindowEnd;
    const touches: CorrectiveTrendlinePivot[] = [anchor1, anchor2];

    for (let j = idx0 + 2; j <= touchScanEnd; j++) {
      if (touches.some((t) => Math.abs(t.index - j) < 3)) continue;
      // Require at least a 1-bar local peak/trough on the outer edge so consecutive bars don't double-count
      const leftOk =
        j - 1 >= idx0 + 1 &&
        (mode === 'high' ? candles[j].high >= candles[j - 1].high : candles[j].low <= candles[j - 1].low);
      const rightOk =
        j + 1 <= touchScanEnd &&
        (mode === 'high' ? candles[j].high >= candles[j + 1].high : candles[j].low <= candles[j + 1].low);
      if (!leftOk || !rightOk) continue;

      const lineVal = evaluateTrendlinePrice(anchor1, slopePerBar, j);
      const edgePrice = mode === 'high' ? candles[j].high : candles[j].low;
      const closeRespects =
        correctionDir === 'bearish'
          ? candles[j].close <= lineVal + wickEps
          : candles[j].close >= lineVal - wickEps;
      if (!closeRespects) continue;

      // Touch must approach from the inner side of the correction (or sit right on the outer edge within touchTol)
      const signedGap = correctionDir === 'bearish' ? lineVal - edgePrice : edgePrice - lineVal;
      if (signedGap >= -wickEps && signedGap <= touchTol) {
        touches.push({ index: j, time: candles[j].time, price: edgePrice });
      }
    }

    touches.sort((a, b) => a.index - b.index);

    validCandidates.push({
      anchor2,
      slopePerBar,
      touches,
      touchCount: touches.length,
      beforeDeepestExtreme,
      madeNewCorrectiveExtreme,
      breakout,
      spanBars: i - idx0,
    });
  }

  if (validCandidates.length === 0) return null;

  // Prefer structurally confirmed pivots that preceded the deepest corrective extreme
  // (prevents post-breakout bounces from overwriting an already-valid broken corrective trendline)
  const preExtremeCandidates = validCandidates.filter((c) => c.beforeDeepestExtreme);
  const pool = preExtremeCandidates.length > 0 ? preExtremeCandidates : validCandidates;

  pool.sort((a, b) => {
    if (b.touchCount !== a.touchCount) return b.touchCount - a.touchCount;
    if (Number(b.madeNewCorrectiveExtreme) !== Number(a.madeNewCorrectiveExtreme)) {
      return Number(b.madeNewCorrectiveExtreme) - Number(a.madeNewCorrectiveExtreme);
    }
    return b.spanBars - a.spanBars;
  });

  const best = pool[0];

  // Continue forward with the EXACT same slopePerBar
  const rightExtensionBars = 6;
  const extendedEndIndex = Math.max(
    best.anchor2.index + 3,
    candles.length - 1 + rightExtensionBars
  );
  const extendedEndPrice = evaluateTrendlinePrice(anchor1, best.slopePerBar, extendedEndIndex);

  return {
    id: `corr-tl-${correctionDir}-${anchor1.index}-${best.anchor2.index}`,
    impulseDirection: impulseDir,
    correctionDirection: correctionDir,
    impulseStartIndex: wave.originIndex,
    impulseStartPrice: wave.originPrice,
    impulseEndIndex: wave.impulseEndIndex,
    impulseEndPrice: wave.impulseEndPrice,
    anchor1,
    anchor2: best.anchor2,
    slopePerBar: best.slopePerBar,
    touches: best.touches,
    touchCount: best.touchCount,
    hasThirdTouch: best.touchCount >= 3,
    correctionExtremeIndex: deepestExt.idx,
    correctionExtremePrice: deepestExt.price,
    extendedEndIndex,
    extendedEndPrice,
    breakout: best.breakout,
  };
}
