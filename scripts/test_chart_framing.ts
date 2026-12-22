import assert from 'node:assert/strict';
import {
  buildChartAnalysisGeometry,
  buildStableZoneId,
  computeSmartSnapshotWindow,
  matchOteZoneStrictly,
} from '../src/engine/signalAnalysis.ts';
import { renderOteChartSnapshot } from '../src/engine/chartSnapshot.ts';
import { SYMBOL_MAP } from '../src/engine/symbolCatalog.ts';
import type {
  Candle,
  OteZone,
  StructureAnalysisResult,
  StructureBreak,
  SwingPivot,
} from '../src/types/market.ts';

function generateSyntheticCandles(count: number, startSec: number, stepSec: number): Candle[] {
  const out: Candle[] = [];
  let price = 1500;
  for (let i = 0; i < count; i++) {
    const wave = Math.sin(i / 28) * 18 + Math.cos(i / 65) * 32;
    const open = price;
    const close = Math.max(900, 1500 + wave + (i > 450 && i < 650 ? (i - 450) * 0.9 : 0) - (i >= 650 ? (i - 650) * 0.25 : 0));
    const high = Math.max(open, close) + 6.5;
    const low = Math.min(open, close) - 6.5;
    out.push({
      time: startSec + i * stepSec,
      open: Number(open.toFixed(2)),
      high: Number(high.toFixed(2)),
      low: Number(low.toFixed(2)),
      close: Number(close.toFixed(2)),
      volume: 1000 + (i % 50) * 10,
    });
    price = close;
  }
  return out;
}

function buildLongWaveFixture() {
  const totalBars = 1200;
  const stepSec = 900; // 15m
  const startSec = 1796700000;
  const candles = generateSyntheticCandles(totalBars, startSec, stepSec);
  const lastIdx = totalBars - 1;

  // Long wave simulating TOTAL1-15m where:
  // - triggerBreak.pivotIndex is 640 bars before latestIdx (well beyond the old 320-bar cutoff & 520-bar cap!)
  // - zone.startIndex (origin pivot) is 560 bars before latestIdx
  // - zone.endIndex (wave extreme) is 380 bars before latestIdx
  const breakPivotIdx = lastIdx - 640; // 559
  const originIdx = lastIdx - 560; // 639
  const breakConfirmIdx = lastIdx - 480; // 719
  const extremeIdx = lastIdx - 380; // 819

  const startPrice = 1420;
  const endPrice = 1620;
  const fib618 = endPrice - (endPrice - startPrice) * 0.618;
  const fib786 = endPrice - (endPrice - startPrice) * 0.786;

  // Make the latest bar sit cleanly inside the OTE zone
  candles[lastIdx] = {
    ...candles[lastIdx],
    open: Number((fib618 + 3).toFixed(2)),
    high: Number((fib618 + 5).toFixed(2)),
    low: Number((fib786 + 2).toFixed(2)),
    close: Number(((fib618 + fib786) / 2).toFixed(2)),
  };

  const triggerBreak: StructureBreak = {
    id: 'brk-long-bos-1',
    type: 'BOS',
    direction: 'bullish',
    level: 1545,
    pivotIndex: breakPivotIdx,
    pivotTime: candles[breakPivotIdx].time,
    breakIndex: breakConfirmIdx,
    breakTime: candles[breakConfirmIdx].time,
    pivotId: 'piv-broken-high',
    breakClose: 1552,
    breakWick: 1558,
    bodyConfirmed: true,
    note: 'Synthetic long-wave BOS break',
    isLowerTfOverlay: false,
  };

  const zone: OteZone = {
    id: 'ote-long-total1',
    breakId: triggerBreak.id,
    kind: 'BOS',
    scope: 'major',
    label: 'OTE BOS',
    direction: 'bullish',
    startIndex: originIdx,
    endIndex: extremeIdx,
    startTime: candles[originIdx].time,
    endTime: candles[extremeIdx].time,
    startPrice,
    endPrice,
    fib618,
    fib786,
    comparison: {
      impulsePower: 4.8,
      pullbackPower: 1.4,
      impulseBars: extremeIdx - originIdx,
      pullbackBars: lastIdx - extremeIdx,
      powerRatio: 3.4,
      speedRatio: 3.2,
      efficiencyRatio: 1.8,
      brakeRatio: 0.72,
      score: 91,
      grade: 'A+',
      dominantSide: 'impulse',
    },
  };

  const mkPivot = (
    id: string,
    index: number,
    price: number,
    type: 'high' | 'low',
    label: SwingPivot['label'],
    isProtected = false
  ): SwingPivot => ({
    id,
    index,
    time: candles[index].time,
    price,
    type,
    label,
    regime: 'bullish',
    tier: 'major',
    isProtected,
    displacementPct: 2.5,
    displacementAtr: 3.0,
  });

  const pivots: SwingPivot[] = [
    mkPivot('p0', 120, 1470, 'low', 'HL'),
    mkPivot('p1', 240, 1530, 'high', 'HH'),
    mkPivot('p2', 360, 1455, 'low', 'HL'),
    mkPivot('p3', 460, 1525, 'high', 'LH'),
    mkPivot('piv-broken-high', breakPivotIdx, 1545, 'high', 'HH'),
    mkPivot('piv-origin', originIdx, startPrice, 'low', 'HL', true),
    mkPivot('piv-extreme', extremeIdx, endPrice, 'high', 'HH'),
  ];

  const analysis: StructureAnalysisResult = {
    candles,
    trend: 'bullish',
    wavePhase: 'Pullback into OTE',
    pivots,
    breaks: [triggerBreak],
    cycles: [],
    oteZones: [zone],
    waveLegs: [],
    protectedHigh: pivots[6],
    protectedLow: pivots[5],
    pendingMajorChoch: null,
    pendingMinorChoch: null,
    pendingMajorBos: null,
    pendingMinorBos: null,
    lastBreak: triggerBreak,
    filteredNoiseCount: 0,
    atrCurrent: 12.5,
  };

  return { candles, analysis, zone, triggerBreak };
}

function testLongWaveFullFraming() {
  const { candles, analysis, zone, triggerBreak } = buildLongWaveFixture();
  const symDef = SYMBOL_MAP.TOTAL1;
  assert.ok(symDef, 'TOTAL1 symbol must exist in catalog');

  const autoFrame = computeSmartSnapshotWindow(candles, analysis, zone, triggerBreak, { zoom: 'auto' });
  assert.equal(autoFrame.allAnchorsInFrame, true, 'All mandatory anchors must be inside auto frame');
  assert.equal(autoFrame.missingAnchors.length, 0);
  assert.equal(autoFrame.historyStatus, 'complete');
  assert.ok(
    autoFrame.startIdx < triggerBreak.pivotIndex,
    `startIdx (${autoFrame.startIdx}) must be strictly before triggerBreak.pivotIndex (${triggerBreak.pivotIndex})`
  );
  assert.ok(
    autoFrame.startIdx < zone.startIndex,
    `startIdx (${autoFrame.startIdx}) must be strictly before origin pivot (${zone.startIndex})`
  );
  assert.ok(
    autoFrame.visibleBarCount > 640,
    `Expected > 640 bars for long wave, got ${autoFrame.visibleBarCount}`
  );

  // Verify JSON geometry and PNG snapshot share identical window bounds
  const geom = buildChartAnalysisGeometry({
    candles,
    analysis,
    zone,
    symDef,
    timeframe: '15m',
    touchLevel: 2,
    retracementPct: 70.2,
    framing: { zoom: 'auto' },
  });
  assert.ok(geom, 'Geometry must build cleanly');
  assert.equal(geom.viewport.allAnchorsInFrame, true);
  assert.ok(geom.viewport.fromTime <= triggerBreak.pivotTime, 'Trigger break start must be inside viewport');
  assert.ok(geom.viewport.fromTime <= zone.startTime, 'Origin pivot must be inside viewport');

  const rendered = renderOteChartSnapshot({
    candles,
    analysis,
    zone,
    symDef,
    timeframe: '15m',
    touchLevel: 2,
    retracementPct: 70.2,
    zoom: 'auto',
  });
  assert.equal(rendered.png.subarray(0, 4).toString('hex'), '89504e47', 'Must be valid PNG header');
  assert.equal(rendered.fromTime, geom.viewport.fromTime, 'PNG fromTime must match JSON viewport');
  assert.equal(rendered.framing.visibleBarCount, autoFrame.visibleBarCount);
  assert.ok(rendered.png.length < 180_000, `PNG should stay mobile-friendly (<180KB), got ${rendered.png.length} bytes`);
  console.log(
    `[PASS] Long-wave auto framing: ${rendered.framing.visibleBarCount} bars, ${(rendered.png.length / 1024).toFixed(1)} KB, ${rendered.renderMs}ms`
  );
}

function testZoomOutAndMobileWidth() {
  const { candles, analysis, zone, triggerBreak } = buildLongWaveFixture();
  const symDef = SYMBOL_MAP.TOTAL1;

  const autoFrame = computeSmartSnapshotWindow(candles, analysis, zone, triggerBreak, { zoom: 'auto' });
  const wideFrame = computeSmartSnapshotWindow(candles, analysis, zone, triggerBreak, { zoom: 'out' });

  assert.equal(wideFrame.zoom, 'out');
  assert.equal(wideFrame.allAnchorsInFrame, true);
  assert.ok(
    wideFrame.visibleBarCount > autoFrame.visibleBarCount,
    `zoom=out (${wideFrame.visibleBarCount}) must show strictly more candles than auto (${autoFrame.visibleBarCount})`
  );

  const renderedWide = renderOteChartSnapshot({
    candles,
    analysis,
    zone,
    symDef,
    timeframe: '15m',
    touchLevel: 2,
    retracementPct: 70.2,
    zoom: 'out',
    width: 960,
  });
  assert.equal(renderedWide.width, 960);
  assert.equal(renderedWide.height, 540);
  assert.equal(renderedWide.png.subarray(0, 4).toString('hex'), '89504e47');
  assert.ok(
    renderedWide.png.length < 140_000,
    `Mobile wide PNG (960px) should be compact (<140KB), got ${renderedWide.png.length} bytes`
  );
  console.log(
    `[PASS] zoom=out & mobile width=960: ${renderedWide.framing.visibleBarCount} bars (status=${renderedWide.framing.historyStatus}), ${(renderedWide.png.length / 1024).toFixed(1)} KB, ${renderedWide.renderMs}ms`
  );
}

function testInsufficientHistoryNeverGuessesAnotherWave() {
  const { candles, analysis, zone, triggerBreak } = buildLongWaveFixture();

  // Case 1: Truncated candles where origin pivot & trigger break start are BEFORE candles[0].time
  const truncatedCandles = candles.slice(700); // drops originIdx (639) and breakPivotIdx (559)!
  const shiftedZone: OteZone = {
    ...zone,
    startIndex: zone.startIndex - 700, // negative -> outside history!
    endIndex: zone.endIndex - 700,
  };
  const shiftedBreak: StructureBreak = {
    ...triggerBreak,
    pivotIndex: triggerBreak.pivotIndex - 700, // negative -> outside history!
    breakIndex: triggerBreak.breakIndex - 700,
  };
  const insufficientFrame = computeSmartSnapshotWindow(
    truncatedCandles,
    { ...analysis, breaks: [shiftedBreak], oteZones: [shiftedZone], pivots: [] },
    shiftedZone,
    shiftedBreak,
    { zoom: 'auto' }
  );
  assert.equal(insufficientFrame.allAnchorsInFrame, false);
  assert.equal(insufficientFrame.historyStatus, 'insufficient');
  assert.ok(insufficientFrame.missingAnchors.includes('origin_pivot'));
  assert.ok(insufficientFrame.missingAnchors.includes('trigger_break_start'));

  // Case 2: Strict matching refuses to attach a different wave with identical label/direction
  const targetStableId = buildStableZoneId('TOTAL1', '15m', zone);
  const differentWave: OteZone = {
    ...zone,
    id: 'ote-other-wave',
    startIndex: 900,
    endIndex: 1020,
    startTime: candles[900].time,
    endTime: candles[1020].time,
  };
  const strict = matchOteZoneStrictly('TOTAL1', '15m', [differentWave], targetStableId);
  assert.equal(strict.zone, null, 'Must NEVER substitute another wave');
  assert.equal(strict.matchStatus, 'unavailable');
  assert.equal(strict.unavailableReason, 'exact_zone_not_found');

  // Case 3: Prior context truncated (all mandatory anchors IN frame, but zoom=out hits candle 0)
  const exactEdgeCandles = candles.slice(550);
  const edgeZone: OteZone = {
    ...zone,
    startIndex: zone.startIndex - 550,
    endIndex: zone.endIndex - 550,
  };
  const edgeBreak: StructureBreak = {
    ...triggerBreak,
    pivotIndex: triggerBreak.pivotIndex - 550,
    breakIndex: triggerBreak.breakIndex - 550,
  };
  const edgeFrame = computeSmartSnapshotWindow(
    exactEdgeCandles,
    { ...analysis, breaks: [edgeBreak], oteZones: [edgeZone], pivots: [] },
    edgeZone,
    edgeBreak,
    { zoom: 'out' }
  );
  assert.equal(edgeFrame.allAnchorsInFrame, true);
  assert.equal(edgeFrame.priorContextTruncated, true);
  assert.equal(edgeFrame.historyStatus, 'context_truncated');
  assert.ok(edgeFrame.historyNotice && edgeFrame.historyNotice.length > 0);
  console.log('[PASS] Insufficient history & strict anti-guessing invariants verified.');
}

testLongWaveFullFraming();
testZoomOutAndMobileWidth();
testInsufficientHistoryNeverGuessesAnotherWave();
console.log('ALL 3 CHART FRAMING TESTS PASSED.');
