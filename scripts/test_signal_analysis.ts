import assert from 'node:assert/strict';
import type {
  Candle,
  OteZone,
  StructureAnalysisResult,
  StructureBreak,
  SwingPivot,
  WaveLegPower,
} from '../src/types/market.ts';
import { SYMBOL_MAP } from '../src/engine/symbolCatalog.ts';
import {
  buildChartAnalysisGeometry,
  buildStableZoneId,
  buildWitnessPairAnalysis,
  computeSmartSnapshotWindow,
  detectPullbackTrendlineBreak,
  findTriggerBreak,
  matchOteZoneStrictly,
  parseStableZoneId,
  TIMESTAMP_UNIT,
} from '../src/engine/signalAnalysis.ts';
import { renderOteChartPng, renderOteChartSnapshot } from '../src/engine/chartSnapshot.ts';

function makeSyntheticCandles(count: number, startSec = 1_750_000_000, stepSec = 900): Candle[] {
  const out: Candle[] = [];
  for (let i = 0; i < count; i++) {
    const time = startSec + i * stepSec;
    // Create clean wave motion: base -> exact lowest low at 40 -> exact highest high at 65 -> retracement to ~70% at last bar
    let close = 1.05;
    if (i < 40) {
      close = 1.25 - (i / 40) * 0.2;
    } else if (i <= 65) {
      close = 1.05 + ((i - 40) / 25) * 0.9; // rises from 1.05 to 1.95
    } else {
      const t = (i - 65) / Math.max(1, count - 1 - 65);
      close = 1.95 - t * 0.65; // retraces down to ~1.30
    }
    const open = i === 0 ? close : out[i - 1].close;
    const high = Math.max(open, close) + 0.015;
    const low = Math.min(open, close) - 0.015;
    out.push({ time, open, high, low, close, volume: 1000 + i * 10 });
  }
  // Pin strict unique origin low = 1.0 at bar 40 and strict unique extreme high = 2.0 at bar 65
  out[40].low = 1.0;
  out[65].high = 2.0;
  // Ensure no neighboring bar beats 1.0 low or 2.0 high
  for (let i = 0; i < out.length; i++) {
    if (i !== 40 && out[i].low <= 1.01) out[i].low = 1.02;
    if (i !== 65 && out[i].high >= 1.99) out[i].high = 1.97;
  }
  // Pin final bar cleanly inside 0.618..0.786 (1.214 .. 1.382)
  const last = out[out.length - 1];
  last.open = 1.32;
  last.close = 1.3;
  last.high = 1.33;
  last.low = 1.29;
  return out;
}

function makeFixtureAnalysis(candles: Candle[], extraZones: OteZone[] = []): {
  analysis: StructureAnalysisResult;
  primaryZone: OteZone;
  triggerBreak: StructureBreak;
} {
  const originIdx = 40;
  const extremeIdx = 65;
  const breakIdx = 55;
  const brokenPivotIdx = 20;

  const pivots: SwingPivot[] = [
    {
      id: 'piv-1',
      index: 10,
      time: candles[10].time,
      price: candles[10].low,
      type: 'low',
      label: 'LL',
      regime: 'bearish',
      tier: 'major',
      isProtected: false,
      displacementPct: 8.2,
      displacementAtr: 2.1,
    },
    {
      id: 'piv-broken',
      index: brokenPivotIdx,
      time: candles[brokenPivotIdx].time,
      price: 1.45,
      type: 'high',
      label: 'LH',
      regime: 'bearish',
      tier: 'major',
      isProtected: false,
      displacementPct: 12.0,
      displacementAtr: 2.6,
    },
    {
      id: 'piv-origin',
      index: originIdx,
      time: candles[originIdx].time,
      price: 1.0,
      type: 'low',
      label: 'HL',
      regime: 'bullish',
      tier: 'major',
      isProtected: true,
      displacementPct: 31.0,
      displacementAtr: 4.5,
    },
    {
      id: 'piv-extreme',
      index: extremeIdx,
      time: candles[extremeIdx].time,
      price: 2.0,
      type: 'high',
      label: 'HH',
      regime: 'bullish',
      tier: 'major',
      isProtected: false,
      displacementPct: 100.0,
      displacementAtr: 8.2,
    },
  ];

  const triggerBreak: StructureBreak = {
    id: 'brk-choch-major-1',
    type: 'CHoCH M',
    direction: 'bullish',
    level: 1.45,
    pivotId: 'piv-broken',
    pivotIndex: brokenPivotIdx,
    pivotTime: candles[brokenPivotIdx].time,
    breakIndex: breakIdx,
    breakTime: candles[breakIdx].time,
    breakClose: candles[breakIdx].close,
    breakWick: candles[breakIdx].high,
    bodyConfirmed: true,
    note: 'Major bullish CHoCH confirmed by candle body close',
  };

  const waveLegs: WaveLegPower[] = [
    {
      id: 'leg-1',
      startIndex: originIdx,
      endIndex: extremeIdx,
      startTime: candles[originIdx].time,
      endTime: candles[extremeIdx].time,
      startPrice: 1.0,
      endPrice: 2.0,
      direction: 'bullish',
      bars: extremeIdx - originIdx,
      distancePct: 100,
      power: 84.5,
    },
  ];

  const primaryZone: OteZone = {
    id: 'ote-major-choch-1',
    breakId: triggerBreak.id,
    kind: 'CHoCH',
    scope: 'major',
    label: 'OTE CH M',
    direction: 'bullish',
    startIndex: originIdx,
    startTime: candles[originIdx].time,
    startPrice: 1.0,
    endIndex: extremeIdx,
    endTime: candles[extremeIdx].time,
    endPrice: 2.0,
    fib618: 1.382,
    fib786: 1.214,
    comparison: {
      impulsePower: 84.5,
      pullbackPower: 31.2,
      impulseBars: 25,
      pullbackBars: 24,
      powerRatio: 2.71,
      speedRatio: 2.4,
      efficiencyRatio: 1.9,
      brakeRatio: 1.4,
      score: 92,
      grade: 'A+',
      dominantSide: 'impulse',
    },
  };

  const analysis: StructureAnalysisResult = {
    candles,
    trend: 'bullish',
    wavePhase: 'Pullback into OTE',
    pivots,
    breaks: [triggerBreak],
    cycles: [],
    waveLegs,
    oteZones: [primaryZone, ...extraZones],
    protectedLow: pivots[2],
    protectedHigh: null,
    pendingMajorChoch: null,
    pendingMinorChoch: null,
    pendingMajorBos: null,
    pendingMinorBos: null,
    lastBreak: triggerBreak,
    filteredNoiseCount: 3,
    atrCurrent: 0.04,
  };

  return { analysis, primaryZone, triggerBreak };
}

function runTests() {
  let passed = 0;
  const test = (name: string, fn: () => void) => {
    fn();
    passed++;
    console.log(`  PASS  ${name}`);
  };

  console.log('Running Signal Analysis & Witness Geometry Tests...');

  const candles = makeSyntheticCandles(90);
  const xrpUsdt = SYMBOL_MAP['XRPUSDT'];
  const xrpBtc = SYMBOL_MAP['XRPBTC'];
  assert.ok(xrpUsdt, 'XRPUSDT must exist in SYMBOL_MAP');
  assert.ok(xrpBtc, 'XRPBTC must exist in SYMBOL_MAP');

  // 1. Multi-OTE simultaneous zones on same symbol & timeframe
  test('Multi-OTE strict matching picks exact stableZoneId without mixing CH M / CH m / BOS', () => {
    const subChochZone: OteZone = {
      id: 'ote-sub-choch-1',
      breakId: 'brk-sub-1',
      kind: 'CHoCH',
      scope: 'sub',
      label: 'OTE CH m',
      direction: 'bullish',
      startIndex: 48,
      startTime: candles[48].time,
      startPrice: 1.12,
      endIndex: 65,
      endTime: candles[65].time,
      endPrice: 2.0,
      fib618: 1.456,
      fib786: 1.308,
    };
    const bosZone: OteZone = {
      id: 'ote-bos-1',
      breakId: 'brk-bos-1',
      kind: 'BOS',
      scope: 'major',
      label: 'OTE BOS',
      direction: 'bullish',
      startIndex: 42,
      startTime: candles[42].time,
      startPrice: 1.05,
      endIndex: 65,
      endTime: candles[65].time,
      endPrice: 2.0,
      fib618: 1.413,
      fib786: 1.253,
    };

    const { analysis, primaryZone } = makeFixtureAnalysis(candles, [subChochZone, bosZone]);
    const targetMajorId = buildStableZoneId('XRPUSDT', '15m', primaryZone);
    const targetSubId = buildStableZoneId('XRPUSDT', '15m', subChochZone);
    const targetBosId = buildStableZoneId('XRPUSDT', '15m', bosZone);

    assert.notEqual(targetMajorId, targetSubId);
    assert.notEqual(targetMajorId, targetBosId);
    assert.ok(parseStableZoneId(targetMajorId));

    const matchMajor = matchOteZoneStrictly('XRPUSDT', '15m', analysis.oteZones, targetMajorId);
    assert.equal(matchMajor.matchStatus, 'exact');
    assert.equal(matchMajor.zone?.id, primaryZone.id);

    const matchSub = matchOteZoneStrictly('XRPUSDT', '15m', analysis.oteZones, targetSubId);
    assert.equal(matchSub.matchStatus, 'exact');
    assert.equal(matchSub.zone?.id, subChochZone.id);

    // Missing wave MUST return unavailable (never silently attach BOS or CH m)
    const missingTarget = `XRPUSDT:15m:major:CHoCH:bullish:${candles[30].time}:${candles[60].time}`;
    const matchMissing = matchOteZoneStrictly('XRPUSDT', '15m', analysis.oteZones, missingTarget);
    assert.equal(matchMissing.matchStatus, 'unavailable');
    assert.equal(matchMissing.zone, null);
    assert.equal(matchMissing.unavailableReason, 'exact_zone_not_found');

    // Origin extended (same origin startTime, newer endTime) works when uniquely 1 zone matches
    const olderExtremeTarget = `XRPUSDT:15m:major:CHoCH:bullish:${primaryZone.startTime}:${candles[62].time}`;
    const matchExtended = matchOteZoneStrictly(
      'XRPUSDT',
      '15m',
      analysis.oteZones,
      olderExtremeTarget
    );
    assert.equal(matchExtended.matchStatus, 'origin_extended');
    assert.equal(matchExtended.zone?.id, primaryZone.id);

    // Duplicate same-origin zones MUST return unavailable (ambiguous_origin_zones)
    const duplicateOrigin: OteZone = {
      ...primaryZone,
      id: 'ote-dup-origin',
      endTime: candles[66].time,
    };
    const matchAmbiguousOrigin = matchOteZoneStrictly(
      'XRPUSDT',
      '15m',
      [primaryZone, duplicateOrigin],
      olderExtremeTarget
    );
    assert.equal(matchAmbiguousOrigin.matchStatus, 'unavailable');
    assert.equal(matchAmbiguousOrigin.zone, null);
    assert.equal(matchAmbiguousOrigin.unavailableReason, 'ambiguous_origin_zones');
  });

  // 2. Geometry builder & PNG renderer 1:1 parity
  test('Chart geometry contains exact Unix-second coordinates, fib levels, trigger break, and matches PNG render', () => {
    const { analysis, primaryZone, triggerBreak } = makeFixtureAnalysis(candles);
    const geom = buildChartAnalysisGeometry({
      candles,
      analysis,
      zone: primaryZone,
      symDef: xrpUsdt,
      timeframe: '15m',
      touchLevel: 2,
      retracementPct: 70.0,
      touchType: 'inside',
    });

    assert.ok(geom, 'Geometry should be built');
    assert.equal(geom.renderRules.timestampUnit, TIMESTAMP_UNIT);
    assert.equal(geom.wave.origin.time, candles[40].time);
    assert.equal(geom.wave.origin.price, 1.0);
    assert.equal(geom.wave.extreme.time, candles[65].time);
    assert.equal(geom.wave.extreme.price, 2.0);
    assert.equal(geom.oteZone.levels.length, 3);
    assert.deepEqual(
      geom.oteZone.levels.map((l) => l.tag),
      ['0.618', '0.705', '0.786']
    );
    assert.equal(geom.oteZone.fib618, 1.382);
    assert.equal(geom.oteZone.fib786, 1.214);
    assert.equal(geom.oteZone.fib705, (1.382 + 1.214) / 2);

    assert.ok(geom.triggerBreak, 'Trigger break must be present');
    assert.equal(geom.triggerBreak.id, triggerBreak.id);
    assert.equal(geom.triggerBreak.shortLabel, 'CH M');
    assert.equal(geom.triggerBreak.startTime, triggerBreak.pivotTime);
    assert.equal(geom.triggerBreak.endTime, triggerBreak.breakTime);
    assert.equal(geom.triggerBreak.level, triggerBreak.level);
    assert.equal(geom.triggerBreak.isTrigger, true);

    assert.ok(
      geom.viewport.fromTime <= candles[20].time,
      'Smart framing must include broken pivot & prior context'
    );
    assert.equal(geom.viewport.toTime, candles[candles.length - 1].time);
    assert.ok(geom.powerCallouts.impulse && geom.powerCallouts.pullback);

    // Ensure renderOteChartPng succeeds cleanly on the exact same fixture
    const png = renderOteChartPng({
      candles,
      analysis,
      zone: primaryZone,
      symDef: xrpUsdt,
      timeframe: '15m',
      touchLevel: 2,
      retracementPct: 70.0,
    });
    assert.ok(png.length > 5_000, 'PNG output should be non-empty');
    assert.equal(png[0], 0x89);
    assert.equal(png[1], 0x50);
    assert.equal(png[2], 0x4e);
    assert.equal(png[3], 0x47);
  });

  // 3. Incomplete & missing data handling (never guesses)
  test('Incomplete/missing data returns null or explicit unavailable without crashing or guessing', () => {
    const { analysis, primaryZone } = makeFixtureAnalysis(candles);

    // Empty candles -> null geometry
    assert.equal(
      buildChartAnalysisGeometry({
        candles: [],
        analysis,
        zone: primaryZone,
        symDef: xrpUsdt,
        timeframe: '15m',
      }),
      null
    );

    // Missing trigger break + missing comparison -> null fields, not fabricated
    const analysisNoBreak: StructureAnalysisResult = {
      ...analysis,
      breaks: [],
    };
    const zoneNoComp: OteZone = {
      ...primaryZone,
      breakId: 'non-existent-break',
      comparison: undefined,
    };
    assert.equal(findTriggerBreak(analysisNoBreak, zoneNoComp), null);

    const partialGeom = buildChartAnalysisGeometry({
      candles,
      analysis: analysisNoBreak,
      zone: zoneNoComp,
      symDef: xrpUsdt,
      timeframe: '15m',
    });
    assert.ok(partialGeom);
    assert.equal(partialGeom.triggerBreak, null);
    assert.equal(partialGeom.powerComparison, null);
    assert.equal(partialGeom.powerCallouts.impulse, null);
    assert.equal(partialGeom.powerCallouts.pullback, null);

    // Missing witness relation
    const noWitness = buildWitnessPairAnalysis({
      primaryDirection: 'bullish',
      timeframe: '15m',
      relation: null,
      witnessDef: null,
      witnessCandles: null,
      witnessAnalysis: null,
    });
    assert.equal(noWitness.status, 'unavailable');
    assert.equal(noWitness.unavailableReason, 'no_related_pair');
    assert.equal(noWitness.geometry, null);

    // Insufficient witness candles
    const thinWitness = buildWitnessPairAnalysis({
      primaryDirection: 'bullish',
      timeframe: '15m',
      relation: 'same',
      witnessDef: xrpBtc,
      witnessCandles: candles.slice(0, 10),
      witnessAnalysis: null,
    });
    assert.equal(thinWitness.status, 'unavailable');
    assert.equal(thinWitness.unavailableReason, 'insufficient_witness_candle_data');
    assert.equal(thinWitness.geometry, null);
  });

  // 4. Witness pair: unambiguous in_ote, multi-OTE ambiguity, disambiguation, conflict, waiting_ote
  test('Witness pair handles single in_ote, multi-OTE ambiguity, disambiguation, conflict, and waiting_ote', () => {
    const { analysis: singleWitnessAnalysis } = makeFixtureAnalysis(candles);

    // 4a. Unambiguous witness in OTE -> returns stableZoneId + full geometry
    const witnessInOte = buildWitnessPairAnalysis({
      primaryDirection: 'bullish',
      timeframe: '15m',
      relation: 'same',
      witnessDef: xrpBtc,
      witnessCandles: candles,
      witnessAnalysis: singleWitnessAnalysis,
    });
    assert.equal(witnessInOte.status, 'in_ote');
    assert.equal(witnessInOte.identificationStatus, 'exact');
    assert.ok(witnessInOte.stableZoneId);
    assert.ok(witnessInOte.geometry);
    assert.equal(witnessInOte.candidateZones.length, 1);

    // 4b. Multiple simultaneous active OTEs on witness WITHOUT expectedPairOteLabel -> explicit 'ambiguous'
    const secondActiveZone: OteZone = {
      id: 'ote-witness-bos-2',
      breakId: 'brk-choch-major-1',
      kind: 'BOS',
      scope: 'major',
      label: 'OTE BOS',
      direction: 'bullish',
      startIndex: 42,
      startTime: candles[42].time,
      startPrice: 1.02,
      endIndex: 65,
      endTime: candles[65].time,
      endPrice: 2.0,
      fib618: 1.394,
      fib786: 1.23,
    };
    const { analysis: multiWitnessAnalysis } = makeFixtureAnalysis(candles, [secondActiveZone]);
    const witnessAmbiguous = buildWitnessPairAnalysis({
      primaryDirection: 'bullish',
      timeframe: '15m',
      relation: 'same',
      witnessDef: xrpBtc,
      witnessCandles: candles,
      witnessAnalysis: multiWitnessAnalysis,
      expectedPairOteLabel: null,
    });
    assert.equal(witnessAmbiguous.status, 'ambiguous');
    assert.equal(witnessAmbiguous.identificationStatus, 'ambiguous');
    assert.equal(witnessAmbiguous.geometry, null);
    assert.equal(witnessAmbiguous.stableZoneId, null);
    assert.equal(witnessAmbiguous.candidateZones.length, 2);

    // 4c. Same multi-OTE witness WITH unique expectedPairOteLabel -> cleanly disambiguated + lists alternativeZones
    const witnessDisambiguated = buildWitnessPairAnalysis({
      primaryDirection: 'bullish',
      timeframe: '15m',
      relation: 'same',
      witnessDef: xrpBtc,
      witnessCandles: candles,
      witnessAnalysis: multiWitnessAnalysis,
      expectedPairOteLabel: 'OTE BOS',
    });
    assert.equal(witnessDisambiguated.status, 'in_ote');
    assert.equal(witnessDisambiguated.identificationStatus, 'exact');
    assert.ok(witnessDisambiguated.geometry);
    assert.equal(witnessDisambiguated.geometry.oteZone.label, 'OTE BOS');
    assert.equal(witnessDisambiguated.alternativeZones.length, 1);

    // 4d. Conflicting direction (primary bearish, witness in bullish OTE with relation='same')
    const witnessConflict = buildWitnessPairAnalysis({
      primaryDirection: 'bearish',
      timeframe: '15m',
      relation: 'same',
      witnessDef: xrpBtc,
      witnessCandles: candles,
      witnessAnalysis: singleWitnessAnalysis,
    });
    assert.equal(witnessConflict.status, 'conflict');
    assert.equal(witnessConflict.geometry, null);
    assert.ok(witnessConflict.conflictingOte);

    // 4e. Waiting OTE (live candle above zone, hasn't retraced yet)
    const farCandles = candles.map((c) => ({ ...c }));
    const farLast = farCandles[farCandles.length - 1];
    farLast.open = 1.95;
    farLast.close = 1.96;
    farLast.high = 1.97;
    farLast.low = 1.94;
    const witnessWaiting = buildWitnessPairAnalysis({
      primaryDirection: 'bullish',
      timeframe: '15m',
      relation: 'same',
      witnessDef: xrpBtc,
      witnessCandles: farCandles,
      witnessAnalysis: singleWitnessAnalysis,
    });
    assert.equal(witnessWaiting.status, 'waiting_ote');
    assert.equal(witnessWaiting.geometry, null);
    assert.ok(witnessWaiting.pendingOte);
  });

  // 5. Immutable snapshot semantics under subsequent price updates
  test('Frozen snapshot copy remains immutable even after live price moves outside OTE', () => {
    const { analysis, primaryZone } = makeFixtureAnalysis(candles);
    const frozenGeom = buildChartAnalysisGeometry({
      candles,
      analysis,
      zone: primaryZone,
      symDef: xrpUsdt,
      timeframe: '15m',
      touchLevel: 2,
      retracementPct: 70.0,
      touchType: 'inside',
    });
    assert.ok(frozenGeom);
    const snapshotCopy = JSON.parse(JSON.stringify(frozenGeom));

    // Mutate live candle far away
    candles[candles.length - 1].close = 2.45;
    candles[candles.length - 1].high = 2.5;
    candles[candles.length - 1].low = 2.4;

    assert.equal(snapshotCopy.liveCandle.close, 1.3);
    assert.equal(snapshotCopy.oteZone.fib618, 1.382);
    assert.equal(snapshotCopy.wave.origin.price, 1.0);
  });

  // 6. Tight signal-focused auto-framing on compact signals (never squeezes wave into right 15%)
  test('computeSmartSnapshotWindow frames compact waves tightly instead of dragging 180+ old bars left', () => {
    const longHistory: Candle[] = [];
    const baseSec = 1796500000;
    for (let i = 0; i < 420; i++) {
      const p = 10 + Math.sin(i / 18) * 0.4;
      longHistory.push({
        time: baseSec + i * 300,
        open: p,
        high: p + 0.08,
        low: p - 0.08,
        close: p + 0.02,
        volume: 1000,
      });
    }
    const originIdx = 382;
    const extremeIdx = 402;
    const breakPivotIdx = 388;
    const breakConfirmIdx = 398;
    const zone: OteZone = {
      id: 'ote-tight-1',
      breakId: 'brk-tight-1',
      kind: 'CHoCH',
      scope: 'major',
      label: 'OTE CH M',
      direction: 'bullish',
      startIndex: originIdx,
      endIndex: extremeIdx,
      startTime: longHistory[originIdx].time,
      endTime: longHistory[extremeIdx].time,
      startPrice: 9.6,
      endPrice: 10.6,
      fib618: 9.982,
      fib786: 9.814,
    };
    const triggerBreak: StructureBreak = {
      id: 'brk-tight-1',
      type: 'CHoCH M',
      direction: 'bullish',
      level: 10.1,
      pivotIndex: breakPivotIdx,
      pivotTime: longHistory[breakPivotIdx].time,
      breakIndex: breakConfirmIdx,
      breakTime: longHistory[breakConfirmIdx].time,
      pivotId: 'p-brk',
      breakClose: 10.2,
      breakWick: 10.25,
      bodyConfirmed: true,
      note: 'CHoCH M',
    };
    const analysis: StructureAnalysisResult = {
      candles: longHistory,
      pivots: [
        {
          id: 'old-major-1',
          index: 120,
          time: longHistory[120].time,
          price: 9.5,
          type: 'low',
          label: 'LL',
          regime: 'bearish',
          tier: 'major',
          isProtected: false,
          displacementPct: 3,
          displacementAtr: 3,
        },
        {
          id: 'recent-major-2',
          index: 368,
          time: longHistory[368].time,
          price: 9.4,
          type: 'low',
          label: 'HL',
          regime: 'bullish',
          tier: 'major',
          isProtected: true,
          displacementPct: 3,
          displacementAtr: 3,
        },
      ],
      breaks: [triggerBreak],
      cycles: [],
      oteZones: [zone],
      waveLegs: [],
      trend: 'bullish',
      wavePhase: 'OTE',
      protectedHigh: null,
      protectedLow: null,
      pendingMajorChoch: null,
      pendingMinorChoch: null,
      pendingMajorBos: null,
      pendingMinorBos: null,
      lastBreak: triggerBreak,
      filteredNoiseCount: 0,
      atrCurrent: 0.12,
    };
    const win = computeSmartSnapshotWindow(longHistory, analysis, zone, triggerBreak, { zoom: 'auto' });
    assert.equal(win.allAnchorsInFrame, true);
    assert.ok(win.startIdx < originIdx, 'Must include origin pivot with left breathing room');
    assert.ok(
      win.visibleBarCount <= 85,
      `Compact signal auto-frame should be <= 85 bars (got ${win.visibleBarCount})`
    );
  });

  // 7. Automatic Pullback Trendline Break detection (bullish + bearish + anti-false-positive + PNG)
  test('detectPullbackTrendlineBreak detects clean bullish/bearish pullback trendlines and rejects noisy flat lines', () => {
    const startSec = 1796600000;
    const mkBar = (i: number, open: number, high: number, low: number, close: number): Candle => ({
      time: startSec + i * 300,
      open,
      high,
      low,
      close,
      volume: 1500,
    });

    const bullBars: Candle[] = [
      mkBar(0, 102, 103, 100, 101),
      mkBar(1, 101, 102, 99.8, 100.5),
      mkBar(2, 100.2, 102, 100, 101.8), // origin (100)
      mkBar(3, 102, 106, 101.5, 105.5),
      mkBar(4, 105.5, 110, 105, 109.5),
      mkBar(5, 109.5, 114, 109, 113.5),
      mkBar(6, 113.5, 117, 113, 116.5),
      mkBar(7, 116.5, 119.5, 116, 119),
      mkBar(8, 119, 120.0, 118, 118.4), // extreme (120.0)
      mkBar(9, 118.4, 118.8, 115, 115.6),
      mkBar(10, 115.6, 116.2, 113.5, 114.2),
      mkBar(11, 114.2, 115.0, 112.5, 113.5),
      mkBar(12, 113.5, 114.0, 111.5, 112.0), // exact touch peak
      mkBar(13, 112.0, 112.2, 109.5, 110.2),
      mkBar(14, 110.2, 110.5, 108.0, 108.8),
      mkBar(15, 108.8, 109.4, 106.8, 107.6), // exact touch peak
      mkBar(16, 107.6, 108.0, 105.5, 106.2),
      mkBar(17, 106.2, 106.6, 105.0, 105.8),
      mkBar(18, 105.8, 108.5, 105.5, 108.2), // breakout close
      mkBar(19, 108.2, 110.0, 107.8, 109.5),
    ];

    const tlBull = detectPullbackTrendlineBreak({
      candles: bullBars,
      direction: 'bullish',
      originIndex: 2,
      extremeIndex: 8,
      originPrice: 100,
      extremePrice: 120,
    });
    assert.ok(tlBull, 'Must detect clean bullish descending pullback trendline break');
    assert.equal(tlBull.direction, 'bullish');
    assert.equal(tlBull.label, 'TL ↗');
    assert.ok(tlBull.touches >= 2, `Expected >= 2 touches, got ${tlBull.touches}`);
    assert.ok(tlBull.startPrice > tlBull.touchPrice, 'Bullish pullback trendline slopes downward');
    assert.equal(tlBull.breakTime, bullBars[18].time);
    assert.equal(tlBull.bodyConfirmed, true);

    const bearBars = bullBars.map((b) => ({
      time: b.time,
      open: Number((220 - b.open).toFixed(2)),
      high: Number((220 - b.low).toFixed(2)),
      low: Number((220 - b.high).toFixed(2)),
      close: Number((220 - b.close).toFixed(2)),
      volume: b.volume,
    }));
    const tlBear = detectPullbackTrendlineBreak({
      candles: bearBars,
      direction: 'bearish',
      originIndex: 2,
      extremeIndex: 8,
      originPrice: 120,
      extremePrice: 100,
    });
    assert.ok(tlBear, 'Must detect clean bearish ascending pullback trendline break');
    assert.equal(tlBear.direction, 'bearish');
    assert.equal(tlBear.label, 'TL ↘');
    assert.ok(tlBear.startPrice < tlBear.touchPrice, 'Bearish pullback trendline slopes upward');
    assert.equal(tlBear.breakTime, bearBars[18].time);

    const flatBars: Candle[] = Array.from({ length: 16 }, (_, i) =>
      mkBar(i, 100, 100.3, 99.7, 100 + (i % 2 === 0 ? 0.1 : -0.1))
    );
    const tlFlat = detectPullbackTrendlineBreak({
      candles: flatBars,
      direction: 'bullish',
      originIndex: 0,
      extremeIndex: 4,
      originPrice: 99.5,
      extremePrice: 100.5,
    });
    assert.equal(tlFlat, null, 'Must return null for flat/choppy bars with no diagonal break');

    const symDef = SYMBOL_MAP.XRPUSDT;
    const zone: OteZone = {
      id: 'ote-tl-1',
      breakId: 'brk-tl-1',
      kind: 'CHoCH',
      scope: 'major',
      label: 'OTE CH M',
      direction: 'bullish',
      startIndex: 2,
      endIndex: 8,
      startTime: bullBars[2].time,
      endTime: bullBars[8].time,
      startPrice: 100,
      endPrice: 120,
      fib618: 107.64,
      fib786: 104.28,
    };
    const brk: StructureBreak = {
      id: 'brk-tl-1',
      type: 'CHoCH M',
      direction: 'bullish',
      level: 112,
      pivotIndex: 0,
      pivotTime: bullBars[0].time,
      breakIndex: 5,
      breakTime: bullBars[5].time,
      pivotId: 'p0',
      breakClose: 113.5,
      breakWick: 114,
      bodyConfirmed: true,
      note: 'CHoCH M',
    };
    const analysis: StructureAnalysisResult = {
      candles: bullBars,
      pivots: [],
      breaks: [brk],
      cycles: [],
      oteZones: [zone],
      waveLegs: [],
      trend: 'bullish',
      wavePhase: 'OTE',
      protectedHigh: null,
      protectedLow: null,
      pendingMajorChoch: null,
      pendingMinorChoch: null,
      pendingMajorBos: null,
      pendingMinorBos: null,
      lastBreak: brk,
      filteredNoiseCount: 0,
      atrCurrent: 2.0,
    };
    const geom = buildChartAnalysisGeometry({
      candles: bullBars,
      analysis,
      zone,
      symDef,
      timeframe: '5m',
    });
    assert.ok(geom?.trendlineBreak, 'buildChartAnalysisGeometry must attach trendlineBreak');
    const pngRes = renderOteChartSnapshot({
      candles: bullBars,
      analysis,
      zone,
      symDef,
      timeframe: '5m',
      touchLevel: 2,
      retracementPct: 70.0,
    });
    assert.equal(pngRes.png.subarray(0, 4).toString('hex'), '89504e47');
  });

  console.log(`\nAll ${passed} signal analysis tests passed!`);
}

runTests();
