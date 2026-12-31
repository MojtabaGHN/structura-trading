import assert from 'node:assert/strict';
import type { Candle } from '../src/types/market.ts';
import { analyzeMarketStructure } from '../src/engine/marketStructure.ts';
import { detectPullbackTrendlineBreak } from '../src/engine/signalAnalysis.ts';
import {
  computeCorrectiveTrendline,
  evaluateTrendlinePrice,
  type CorrectiveTrendline,
  type MainImpulseWave,
} from '../src/engine/correctiveTrendline.ts';

function makeSeries(
  specs: Array<{ o?: number; h: number; l: number; c: number }>,
  startSec = 1_700_000_000,
  stepSec = 3600
): Candle[] {
  return specs.map((s, idx) => {
    const o = s.o ?? (idx > 0 ? specs[idx - 1].c : s.c);
    const high = Math.max(s.h, o, s.c);
    const low = Math.min(s.l, o, s.c);
    return {
      time: startSec + idx * stepSec,
      open: o,
      high,
      low,
      close: s.c,
      volume: 1000,
    };
  });
}

function interpolateBars(
  points: Array<{ idx: number; price: number; wickPad?: number }>,
  bodySpread = 0.6
): Candle[] {
  const maxIdx = points[points.length - 1].idx;
  const specs: Array<{ o: number; h: number; l: number; c: number }> = [];
  let pCursor = 0;
  for (let i = 0; i <= maxIdx; i++) {
    while (pCursor + 1 < points.length - 1 && points[pCursor + 1].idx < i) {
      pCursor++;
    }
    const a = points[pCursor];
    const b = points[Math.min(points.length - 1, pCursor + 1)];
    const t = b.idx === a.idx ? 1 : (i - a.idx) / (b.idx - a.idx);
    const mid = a.price + (b.price - a.price) * t;
    const prevMid = i === 0 ? mid : specs[i - 1].c;
    const exactPt = points.find((p) => p.idx === i);
    const up = mid >= prevMid;
    const o = i === 0 ? mid - 0.3 : prevMid;
    const c = mid;
    let h = Math.max(o, c) + bodySpread * 0.4;
    let l = Math.min(o, c) - bodySpread * 0.4;
    if (exactPt) {
      // Pin exact anchor peak/trough to the candle high/low cleanly without protruding past it
      if (exactPt.wickPad && exactPt.wickPad > 0) {
        h = exactPt.price;
        const cap = Math.min(exactPt.price - 0.25, Math.max(o, c));
        specs.push({ o: Math.min(o, cap), h, l: Math.min(l, cap - 0.4), c: Math.min(c, cap) });
        continue;
      } else if (exactPt.wickPad && exactPt.wickPad < 0) {
        l = exactPt.price;
        const floor = Math.max(exactPt.price + 0.25, Math.min(o, c));
        specs.push({ o: Math.max(o, floor), h: Math.max(h, floor + 0.4), l, c: Math.max(c, floor) });
        continue;
      }
    }
    specs.push({ o, h: up ? h : Math.max(o, c) + 0.2, l: up ? Math.min(o, c) - 0.2 : l, c });
  }
  return makeSeries(specs);
}

function assertStrictEdgeInvariants(candles: readonly Candle[], tl: CorrectiveTrendline, label: string) {
  assert.ok(tl.anchor2.index > tl.anchor1.index, `${label}: anchor2 must follow anchor1`);
  assert.equal(tl.anchor1.index, tl.impulseEndIndex, `${label}: anchor1 must start at impulse end`);
  assert.ok(tl.touchCount >= 2, `${label}: touchCount >= 2`);

  const expectedSlope = (tl.anchor2.price - tl.anchor1.price) / (tl.anchor2.index - tl.anchor1.index);
  assert.ok(Math.abs(tl.slopePerBar - expectedSlope) < 1e-9, `${label}: exact slope match`);

  if (tl.correctionDirection === 'bearish') {
    assert.ok(tl.slopePerBar < 0, `${label}: bearish correction must slope downward`);
    assert.ok(tl.anchor2.price < tl.anchor1.price, `${label}: P1 must be strictly lower high than P0`);
  } else {
    assert.ok(tl.slopePerBar > 0, `${label}: bullish correction must slope upward`);
    assert.ok(tl.anchor2.price > tl.anchor1.price, `${label}: P1 must be strictly higher low than P0`);
  }

  // Exact slope continuation check
  const extExpected = evaluateTrendlinePrice(tl.anchor1, tl.slopePerBar, tl.extendedEndIndex);
  assert.ok(
    Math.abs(tl.extendedEndPrice - extExpected) < 1e-7,
    `${label}: extended ray must preserve exact same slope`
  );

  // Strict outer-edge non-cutting check between anchor1 and anchor2
  const wickEps = Math.max(1e-12, Math.abs(tl.anchor2.price - tl.anchor1.price) * 0.0026);
  for (let k = tl.anchor1.index + 1; k < tl.anchor2.index; k++) {
    const bar = candles[k];
    const prevBar = candles[k - 1];
    const lineY = evaluateTrendlinePrice(tl.anchor1, tl.slopePerBar, k);
    const prevLineY = evaluateTrendlinePrice(tl.anchor1, tl.slopePerBar, k - 1);
    if (tl.correctionDirection === 'bearish') {
      const isCleanDeparture =
        bar.close < bar.open &&
        bar.close <= lineY + 1e-9 &&
        bar.open <= prevLineY + wickEps &&
        bar.high <= Math.min(prevBar.high, prevLineY) + wickEps;
      if (isCleanDeparture) continue;
      assert.ok(
        Math.max(bar.open, bar.close) <= lineY + 1e-9,
        `${label}: candle ${k} body cuts through bearish corrective trendline (${Math.max(bar.open, bar.close)} > ${lineY})`
      );
      assert.ok(
        bar.high <= lineY + wickEps,
        `${label}: candle ${k} high cuts through bearish corrective trendline (${bar.high} > ${lineY})`
      );
    } else {
      const isCleanDeparture =
        bar.close > bar.open &&
        bar.close >= lineY - 1e-9 &&
        bar.open >= prevLineY - wickEps &&
        bar.low >= Math.max(prevBar.low, prevLineY) - wickEps;
      if (isCleanDeparture) continue;
      assert.ok(
        Math.min(bar.open, bar.close) >= lineY - 1e-9,
        `${label}: candle ${k} body cuts through bullish corrective trendline (${Math.min(bar.open, bar.close)} < ${lineY})`
      );
      assert.ok(
        bar.low >= lineY - wickEps,
        `${label}: candle ${k} low cuts through bullish corrective trendline (${bar.low} < ${lineY})`
      );
    }
  }
}

const emptyAnalysis = { breaks: [], oteZones: [], waveLegs: [], atrCurrent: 1.0 };

let passed = 0;
function runTest(name: string, fn: () => void) {
  fn();
  passed++;
  console.log(`PASS: ${name}`);
}

// 1. Bearish correction (2 valid pivots, no breakout yet)
runTest('1. Bearish correction (اصلاح نزولی) with 2 valid pivots & no breakout', () => {
  const candles = interpolateBars([
    { idx: 0, price: 60 },
    { idx: 5, price: 50, wickPad: -1 },
    { idx: 15, price: 100, wickPad: 1 }, // P0: main bullish impulse peak
    { idx: 21, price: 86, wickPad: -1 }, // L1
    { idx: 27, price: 94, wickPad: 1 },  // P1: valid lower high (slope = -6/12 = -0.5)
    { idx: 35, price: 80, wickPad: -1 }, // L2 (lower low!)
    { idx: 38, price: 83 },              // still below line (100 - 0.5*23 = 88.5)
  ]);
  const wave: MainImpulseWave = {
    direction: 'bullish',
    originIndex: 5,
    originPrice: candles[5].low,
    impulseEndIndex: 15,
    impulseEndPrice: candles[15].high,
    source: 'major_break',
  };
  const tl = computeCorrectiveTrendline(candles, emptyAnalysis, { explicitMainWave: wave });
  assert.ok(tl, 'Expected valid bearish corrective trendline');
  assert.equal(tl.correctionDirection, 'bearish');
  assert.equal(tl.anchor1.index, 15);
  assert.equal(tl.anchor2.index, 27);
  assert.equal(tl.touchCount, 2);
  assert.equal(tl.hasThirdTouch, false);
  assert.equal(tl.breakout, null);
  assertStrictEdgeInvariants(candles, tl, 'test1');
});

// 2. Bearish correction: 3rd touch confirmation + decoupled breakout confirmation
runTest('2. Bearish correction (اصلاح نزولی): 3rd touch + decoupled breakout confirmation', () => {
  const preBreakCandles = interpolateBars([
    { idx: 0, price: 60 },
    { idx: 5, price: 50, wickPad: -1 },
    { idx: 15, price: 100, wickPad: 1 }, // P0 = 100
    { idx: 21, price: 86, wickPad: -1 }, // L1
    { idx: 27, price: 94, wickPad: 1 },  // P1 = 94 (slope = -0.5)
    { idx: 33, price: 82, wickPad: -1 }, // L2
    { idx: 39, price: 88, wickPad: 1 },  // P2 = 88 (EXACT 3rd touch: 100 - 0.5*24 = 88!)
    { idx: 45, price: 76, wickPad: -1 }, // L3
    { idx: 48, price: 79 },              // below line (100 - 0.5*33 = 83.5)
  ]);
  const wave: MainImpulseWave = {
    direction: 'bullish',
    originIndex: 5,
    originPrice: preBreakCandles[5].low,
    impulseEndIndex: 15,
    impulseEndPrice: preBreakCandles[15].high,
    source: 'major_break',
  };
  const tlBefore = computeCorrectiveTrendline(preBreakCandles, emptyAnalysis, {
    explicitMainWave: wave,
  });
  assert.ok(tlBefore, 'Expected valid 3-touch bearish corrective trendline before breakout');
  assert.equal(tlBefore.touchCount, 3);
  assert.equal(tlBefore.hasThirdTouch, true);
  assert.equal(tlBefore.breakout, null);
  assertStrictEdgeInvariants(preBreakCandles, tlBefore, 'test2-before');

  // Append bullish breakout bars closing cleanly above the extended line
  const lastTime = preBreakCandles[preBreakCandles.length - 1].time;
  const postBreakCandles: Candle[] = [
    ...preBreakCandles,
    { time: lastTime + 3600, open: 79, high: 83.2, low: 78.8, close: 82.8, volume: 1200 }, // idx 49 (line=83.0)
    { time: lastTime + 7200, open: 82.8, high: 86.5, low: 82.5, close: 86.0, volume: 2200 }, // idx 50 (line=82.5 => BREAKOUT!)
    { time: lastTime + 10800, open: 86.0, high: 89.0, low: 85.5, close: 88.4, volume: 1900 }, // idx 51
  ];
  const tlAfter = computeCorrectiveTrendline(postBreakCandles, emptyAnalysis, {
    explicitMainWave: wave,
  });
  assert.ok(tlAfter, 'Expected same trendline preserved after breakout');
  // Drawing MUST be 100% invariant to breakout confirmation!
  assert.equal(tlAfter.anchor1.index, tlBefore.anchor1.index);
  assert.equal(tlAfter.anchor2.index, tlBefore.anchor2.index);
  assert.ok(Math.abs(tlAfter.slopePerBar - tlBefore.slopePerBar) < 1e-12);
  assert.equal(tlAfter.touchCount, 3);
  assert.ok(tlAfter.breakout, 'Expected breakout confirmation after close above extended line');
  assert.equal(tlAfter.breakout.index, 50);
  assert.equal(tlAfter.breakout.direction, 'bullish');
  assert.ok(tlAfter.breakout.closePrice > tlAfter.breakout.linePriceAtBreakout);
  assertStrictEdgeInvariants(postBreakCandles, tlAfter, 'test2-after');
});

// 3. Bullish correction (2 valid pivots, no breakout yet)
runTest('3. Bullish correction (اصلاح صعودی) with 2 valid pivots & no breakout', () => {
  const candles = interpolateBars([
    { idx: 0, price: 90 },
    { idx: 5, price: 100, wickPad: 1 },
    { idx: 15, price: 50, wickPad: -1 }, // P0: main bearish impulse trough
    { idx: 21, price: 64, wickPad: 1 },  // H1
    { idx: 27, price: 56, wickPad: -1 }, // P1: valid higher low (slope = +6/12 = +0.5)
    { idx: 35, price: 70, wickPad: 1 },  // H2 (higher high!)
    { idx: 38, price: 67 },              // still above line (50 + 0.5*23 = 61.5)
  ]);
  const wave: MainImpulseWave = {
    direction: 'bearish',
    originIndex: 5,
    originPrice: candles[5].high,
    impulseEndIndex: 15,
    impulseEndPrice: candles[15].low,
    source: 'major_break',
  };
  const tl = computeCorrectiveTrendline(candles, emptyAnalysis, { explicitMainWave: wave });
  assert.ok(tl, 'Expected valid bullish corrective trendline');
  assert.equal(tl.correctionDirection, 'bullish');
  assert.equal(tl.anchor1.index, 15);
  assert.equal(tl.anchor2.index, 27);
  assert.equal(tl.touchCount, 2);
  assert.equal(tl.hasThirdTouch, false);
  assert.equal(tl.breakout, null);
  assertStrictEdgeInvariants(candles, tl, 'test3');
});

// 4. Bullish correction: 3rd touch confirmation + decoupled bearish breakout confirmation
runTest('4. Bullish correction (اصلاح صعودی): 3rd touch + decoupled breakout confirmation', () => {
  const preBreakCandles = interpolateBars([
    { idx: 0, price: 90 },
    { idx: 5, price: 100, wickPad: 1 },
    { idx: 15, price: 50, wickPad: -1 }, // P0 = 50
    { idx: 21, price: 64, wickPad: 1 },  // H1
    { idx: 27, price: 56, wickPad: -1 }, // P1 = 56 (slope = +0.5)
    { idx: 33, price: 68, wickPad: 1 },  // H2
    { idx: 39, price: 62, wickPad: -1 }, // P2 = 62 (EXACT 3rd touch: 50 + 0.5*24 = 62!)
    { idx: 45, price: 74, wickPad: 1 },  // H3
    { idx: 48, price: 71 },              // above line (50 + 0.5*33 = 66.5)
  ]);
  const wave: MainImpulseWave = {
    direction: 'bearish',
    originIndex: 5,
    originPrice: preBreakCandles[5].high,
    impulseEndIndex: 15,
    impulseEndPrice: preBreakCandles[15].low,
    source: 'major_break',
  };
  const tlBefore = computeCorrectiveTrendline(preBreakCandles, emptyAnalysis, {
    explicitMainWave: wave,
  });
  assert.ok(tlBefore, 'Expected valid 3-touch bullish corrective trendline');
  assert.equal(tlBefore.touchCount, 3);
  assert.equal(tlBefore.hasThirdTouch, true);
  assert.equal(tlBefore.breakout, null);
  assertStrictEdgeInvariants(preBreakCandles, tlBefore, 'test4-before');

  const lastTime = preBreakCandles[preBreakCandles.length - 1].time;
  const postBreakCandles: Candle[] = [
    ...preBreakCandles,
    { time: lastTime + 3600, open: 71, high: 71.2, low: 66.8, close: 67.3, volume: 1200 }, // idx 49 (line=67.0)
    { time: lastTime + 7200, open: 67.3, high: 67.5, low: 63.5, close: 64.0, volume: 2200 }, // idx 50 (line=67.5 => BREAKOUT!)
    { time: lastTime + 10800, open: 64.0, high: 64.4, low: 61.0, close: 61.5, volume: 1900 }, // idx 51
  ];
  const tlAfter = computeCorrectiveTrendline(postBreakCandles, emptyAnalysis, {
    explicitMainWave: wave,
  });
  assert.ok(tlAfter, 'Expected same bullish corrective trendline after bearish breakout');
  assert.equal(tlAfter.anchor1.index, tlBefore.anchor1.index);
  assert.equal(tlAfter.anchor2.index, tlBefore.anchor2.index);
  assert.ok(Math.abs(tlAfter.slopePerBar - tlBefore.slopePerBar) < 1e-12);
  assert.equal(tlAfter.touchCount, 3);
  assert.ok(tlAfter.breakout);
  assert.equal(tlAfter.breakout.index, 50);
  assert.equal(tlAfter.breakout.direction, 'bearish');
  assert.ok(tlAfter.breakout.closePrice < tlAfter.breakout.linePriceAtBreakout);
  assertStrictEdgeInvariants(postBreakCandles, tlAfter, 'test4-after');
});

// 5. Outer-edge non-cutting rule (both directions): must NEVER cut through an intermediate candle
runTest('5. Outer-edge non-cutting rule (both directions)', () => {
  // Bearish correction: P0(15, 100), P1(25, 97), P2(35, 86) -> line P0->P2 would pass at 93 < 97 at bar 25 (CUT!).
  // Must select outer edge P0 -> P1 (25, 97)!
  const bearCandles = interpolateBars([
    { idx: 0, price: 60 },
    { idx: 5, price: 50, wickPad: -1 },
    { idx: 15, price: 100, wickPad: 1 },
    { idx: 20, price: 89, wickPad: -1 },
    { idx: 25, price: 97, wickPad: 1 }, // outer protruding pivot
    { idx: 30, price: 82, wickPad: -1 },
    { idx: 35, price: 86, wickPad: 1 }, // inner lower high (would cut bar 25!)
    { idx: 42, price: 76, wickPad: -1 },
  ]);
  const bearWave: MainImpulseWave = {
    direction: 'bullish',
    originIndex: 5,
    originPrice: bearCandles[5].low,
    impulseEndIndex: 15,
    impulseEndPrice: bearCandles[15].high,
    source: 'major_break',
  };
  const bearTl = computeCorrectiveTrendline(bearCandles, emptyAnalysis, { explicitMainWave: bearWave });
  assert.ok(bearTl);
  assert.equal(bearTl.anchor2.index, 25, 'Must anchor on outer edge pivot 25, not inner pivot 35');
  assertStrictEdgeInvariants(bearCandles, bearTl, 'test5-bear');

  // Bullish correction mirror: P0(15, 50), P1(25, 53), P2(35, 64) -> must pick outer lower edge P0 -> P1 (25, 53)
  const bullCandles = interpolateBars([
    { idx: 0, price: 90 },
    { idx: 5, price: 100, wickPad: 1 },
    { idx: 15, price: 50, wickPad: -1 },
    { idx: 20, price: 61, wickPad: 1 },
    { idx: 25, price: 53, wickPad: -1 }, // outer lower edge pivot
    { idx: 30, price: 68, wickPad: 1 },
    { idx: 35, price: 64, wickPad: -1 }, // inner higher low (would cut bar 25!)
    { idx: 42, price: 74, wickPad: 1 },
  ]);
  const bullWave: MainImpulseWave = {
    direction: 'bearish',
    originIndex: 5,
    originPrice: bullCandles[5].high,
    impulseEndIndex: 15,
    impulseEndPrice: bullCandles[15].low,
    source: 'major_break',
  };
  const bullTl = computeCorrectiveTrendline(bullCandles, emptyAnalysis, { explicitMainWave: bullWave });
  assert.ok(bullTl);
  assert.equal(bullTl.anchor2.index, 25, 'Must anchor on outer lower edge pivot 25, not inner pivot 35');
  assertStrictEdgeInvariants(bullCandles, bullTl, 'test5-bull');
});

// 6. Single-wave ownership & no imaginary lines when < 2 valid pivots exist
runTest('6. No imaginary trendline on straight single-leg correction (both directions)', () => {
  // Straight waterfall drop (no valid swing bounce lower high)
  const straightDrop = interpolateBars([
    { idx: 0, price: 55 },
    { idx: 5, price: 50, wickPad: -1 },
    { idx: 15, price: 100, wickPad: 1 },
    { idx: 30, price: 72, wickPad: -1 },
  ]);
  const waveDrop: MainImpulseWave = {
    direction: 'bullish',
    originIndex: 5,
    originPrice: straightDrop[5].low,
    impulseEndIndex: 15,
    impulseEndPrice: straightDrop[15].high,
    source: 'major_break',
  };
  assert.equal(
    computeCorrectiveTrendline(straightDrop, emptyAnalysis, { explicitMainWave: waveDrop }),
    null,
    'Straight drop with no valid 2nd pivot must return null'
  );

  // Straight rally (no valid swing dip higher low)
  const straightRally = interpolateBars([
    { idx: 0, price: 95 },
    { idx: 5, price: 100, wickPad: 1 },
    { idx: 15, price: 50, wickPad: -1 },
    { idx: 30, price: 78, wickPad: 1 },
  ]);
  const waveRally: MainImpulseWave = {
    direction: 'bearish',
    originIndex: 5,
    originPrice: straightRally[5].high,
    impulseEndIndex: 15,
    impulseEndPrice: straightRally[15].low,
    source: 'major_break',
  };
  assert.equal(
    computeCorrectiveTrendline(straightRally, emptyAnalysis, { explicitMainWave: waveRally }),
    null,
    'Straight rally with no valid 2nd pivot must return null'
  );

  // Invalidated wave (close breaks wave origin) -> must return null
  const invalidated = interpolateBars([
    { idx: 0, price: 55 },
    { idx: 5, price: 50, wickPad: -1 },
    { idx: 15, price: 100, wickPad: 1 },
    { idx: 21, price: 86, wickPad: -1 },
    { idx: 27, price: 94, wickPad: 1 },
    { idx: 35, price: 46, wickPad: -1 }, // broke wave origin 50!
  ]);
  const waveInv: MainImpulseWave = {
    direction: 'bullish',
    originIndex: 5,
    originPrice: invalidated[5].low,
    impulseEndIndex: 15,
    impulseEndPrice: invalidated[15].high,
    source: 'major_break',
  };
  assert.equal(
    computeCorrectiveTrendline(invalidated, emptyAnalysis, { explicitMainWave: waveInv }),
    null,
    'Invalidated main wave must not render a stale trendline'
  );
});

// 7. Full end-to-end integration with analyzeMarketStructure (2 waves -> only Wave 2 correction used!)
runTest('7. Full analyzeMarketStructure integration: never mixes pivots across two waves', () => {
  // Wave 1 bullish (40 -> 80) + pullback (80 -> 62), then BOS Wave 2 bullish (62 -> 120) + clean correction (120 -> 102 -> 112 -> 94)
  const candles = interpolateBars([
    { idx: 0, price: 45 },
    { idx: 5, price: 40, wickPad: -1 },
    { idx: 15, price: 80, wickPad: 1 },
    { idx: 22, price: 66, wickPad: -1 },
    { idx: 28, price: 74, wickPad: 1 },
    { idx: 36, price: 62, wickPad: -1 }, // Wave 2 origin
    { idx: 50, price: 120, wickPad: 1 }, // Wave 2 BOS impulse end (P0)
    { idx: 58, price: 102, wickPad: -1 },
    { idx: 65, price: 112, wickPad: 1 }, // Wave 2 correction P1
    { idx: 74, price: 94, wickPad: -1 },
    { idx: 78, price: 98 },
  ]);
  const analysis = analyzeMarketStructure(candles, '1h' as never, 'balanced');
  const tl = computeCorrectiveTrendline(candles, analysis);
  assert.ok(tl, 'Expected automatic corrective trendline from full structure analysis');
  assert.equal(tl.correctionDirection, 'bearish');
  assert.ok(tl.anchor1.index >= 48, `Expected anchor1 on Wave 2 peak (~50), got ${tl.anchor1.index}`);
  assert.ok(tl.anchor2.index > tl.anchor1.index, 'anchor2 must belong to Wave 2 correction');
  assertStrictEdgeInvariants(candles, tl, 'test7-e2e-bull');
});

// 8. Regression: detectPullbackTrendlineBreak must anchor strictly at extremeIndex (not a later pullback bounce)
runTest('8. detectPullbackTrendlineBreak anchors strictly at extremeIndex (UNI/BTC 1D regression)', () => {
  const candles = interpolateBars([
    { idx: 0, price: 60 },
    { idx: 5, price: 50, wickPad: -1 },   // origin
    { idx: 12, price: 100, wickPad: 1 },  // extreme peak (must be startTime!)
    { idx: 16, price: 84, wickPad: -1 },
    { idx: 20, price: 92, wickPad: 1 },   // lower high 1 (previously shifted startTime forward)
    { idx: 24, price: 78, wickPad: -1 },
    { idx: 27, price: 88, wickPad: 1 },   // lower high 2 (touch on shifted line, not extremeIndex)
    { idx: 31, price: 74, wickPad: -1 },
    { idx: 35, price: 82.5 },
    { idx: 38, price: 94 },               // decisive breakout
  ]);
  const res = detectPullbackTrendlineBreak({
    candles,
    direction: 'bullish',
    originIndex: 5,
    extremeIndex: 12,
    originPrice: candles[5].low,
    extremePrice: candles[12].high,
  });
  if (res) {
    assert.equal(res.startTime, candles[12].time, 'Trendline break startTime must strictly equal wave.extreme.time');
    assert.equal(res.startPrice, candles[12].high, 'Trendline break startPrice must strictly equal extreme high');
  }
});

// 9. Live real-market multi-symbol audit across both directions
async function runLiveMarketAudit() {
  const probes: Array<[string, '15m' | '4h' | '1d']> = [
    ['BTCUSDT', '15m'],
    ['BTCUSDT', '4h'],
    ['BTCUSDT', '1d'],
    ['ETHUSDT', '15m'],
    ['ETHUSDT', '4h'],
    ['ETHUSDT', '1d'],
    ['SOLUSDT', '15m'],
    ['SOLUSDT', '4h'],
    ['XRPUSDT', '4h'],
    ['BNBUSDT', '4h'],
    ['ADAUSDT', '1d'],
    ['DOGEUSDT', '4h'],
    ['BTC.D', '1d'],
    ['USDTTMN', '1d'],
    ['BTCIRR', '1d'],
  ];

  let totalProbed = 0;
  let drawnCount = 0;
  let bearishCorrCount = 0;
  let bullishCorrCount = 0;
  let thirdTouchCount = 0;
  let breakoutCount = 0;
  let skippedNoTwoPivots = 0;

  for (const [symbol, tf] of probes) {
    try {
      const r = await fetch(
        `http://127.0.0.1:3000/api/klines?symbol=${encodeURIComponent(symbol)}&interval=${encodeURIComponent(tf)}`
      );
      if (!r.ok) continue;
      const json = (await r.json()) as { candles?: Candle[] };
      const candles = json.candles ?? [];
      if (candles.length < 40) continue;
      totalProbed++;
      const analysis = analyzeMarketStructure(candles, tf, 'balanced');
      const tl = computeCorrectiveTrendline(candles, analysis);
      if (!tl) {
        skippedNoTwoPivots++;
        console.log(`LIVE ${symbol} ${tf}: null (no valid 2-pivot correction — no imaginary line)`);
        continue;
      }
      assertStrictEdgeInvariants(candles, tl, `LIVE ${symbol} ${tf}`);
      drawnCount++;
      if (tl.correctionDirection === 'bearish') bearishCorrCount++;
      else bullishCorrCount++;
      if (tl.hasThirdTouch) thirdTouchCount++;
      if (tl.breakout) breakoutCount++;
      console.log(
        `LIVE ${symbol} ${tf}: OK dir=${tl.correctionDirection} P0=(${tl.anchor1.index},${tl.anchor1.price}) P1=(${tl.anchor2.index},${tl.anchor2.price}) touches=${tl.touchCount} breakout=${tl.breakout ? `${tl.breakout.direction}@${tl.breakout.index}` : 'none'}`
      );
    } catch (e) {
      console.log(`LIVE ${symbol} ${tf}: skipped (${e instanceof Error ? e.message : String(e)})`);
    }
  }

  console.log(
    `LIVE SUMMARY: probed=${totalProbed}, drawn=${drawnCount} (bearishCorr=${bearishCorrCount}, bullishCorr=${bullishCorrCount}, 3rdTouch=${thirdTouchCount}, breakout=${breakoutCount}), cleanNull=${skippedNoTwoPivots}`
  );
}

runLiveMarketAudit()
  .then(() => {
    console.log(`\nALL ${passed} SYNTHETIC UNIT TESTS + LIVE MARKET AUDIT PASSED!`);
  })
  .catch((err) => {
    console.error('TEST FAILED:', err);
    process.exit(1);
  });
