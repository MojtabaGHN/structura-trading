import assert from 'node:assert/strict';
import {
  buildSignalReasonInfo,
  buildSignalStrategyInfo,
} from '../src/engine/signalStrategy.ts';
import { SignalFeedStore } from '../src/engine/signalFeed.ts';
import type { OteScanHit } from '../src/types/market.ts';

// 1. All 4 existing-signal classifications map deterministically
{
  const chochM = buildSignalStrategyInfo('CHoCH', 'major');
  assert.equal(chochM.id, 'ote_choch_major');
  assert.equal(chochM.family, 'CHoCH');
  assert.equal(chochM.subtype, 'CHoCH M');
  assert.equal(chochM.classificationMode, 'existing_signal_classification');

  const chochm = buildSignalStrategyInfo('CHoCH', 'sub');
  assert.equal(chochm.id, 'ote_choch_minor');
  assert.equal(chochm.family, 'CHoCH');
  assert.equal(chochm.subtype, 'CHoCH m');

  const bosM = buildSignalStrategyInfo('BOS', 'major');
  assert.equal(bosM.id, 'ote_bos_major');
  assert.equal(bosM.family, 'BOS');
  assert.equal(bosM.subtype, 'BOS Major');

  const bosSub = buildSignalStrategyInfo('BOS', 'sub');
  assert.equal(bosSub.id, 'ote_bos_internal');
  assert.equal(bosSub.family, 'BOS');
  assert.equal(bosSub.subtype, 'BOS Internal');
}

// 2. Strict no-guessing rule: unconfirmed facts MUST NOT be emitted
{
  const reasonUnverified = buildSignalReasonInfo({
    kind: 'BOS',
    scope: 'major',
    direction: 'bearish',
    triggerBreak: {
      type: 'CHoCH / Liq',
      level: 100,
      bodyConfirmed: false,
    },
    touchType: null,
    comparison: {
      impulsePower: 1.0,
      pullbackPower: 1.5,
      impulseBars: 5,
      pullbackBars: 4,
      powerRatio: 0.7,
      speedRatio: 0.8,
      efficiencyRatio: 0.9,
      brakeRatio: 1.0,
      score: 30,
      grade: 'C',
      dominantSide: 'pullback',
    },
    confluence: {
      pairSymbol: 'BTCUSDT',
      pairTicker: 'BTC/USDT',
      relation: 'same',
      status: 'waiting_ote',
      noteFa: 'waiting',
    },
  });

  assert.deepEqual(reasonUnverified.codes, ['structure_bos_major']);
  assert.equal(reasonUnverified.verifiedMetrics.triggerBreakLevel, undefined);
  assert.equal(reasonUnverified.verifiedMetrics.impulsePower, undefined);
  assert.equal(reasonUnverified.verifiedMetrics.witnessStatus, undefined);
  assert.equal(reasonUnverified.verifiedMetrics.touchType, undefined);
}

// 3. Verified facts ARE emitted accurately
{
  const reasonVerified = buildSignalReasonInfo({
    kind: 'CHoCH',
    scope: 'major',
    direction: 'bullish',
    triggerBreak: {
      type: 'CHoCH M',
      level: 1.25,
      bodyConfirmed: true,
      breakTime: 1700000500,
    },
    touchType: 'inside',
    touchLevel: 1,
    retracementPct: 65.4,
    comparison: {
      impulsePower: 3.1,
      pullbackPower: 1.2,
      impulseBars: 8,
      pullbackBars: 14,
      powerRatio: 2.6,
      speedRatio: 2.1,
      efficiencyRatio: 1.8,
      brakeRatio: 1.6,
      score: 78,
      grade: 'A',
      dominantSide: 'impulse',
    },
    confluence: {
      pairSymbol: 'USDT.D',
      pairTicker: 'USDT.D',
      relation: 'inverse',
      status: 'strong_ote',
      noteFa: 'strong',
    },
  });

  assert.deepEqual(reasonVerified.codes, [
    'structure_choch_major',
    'trigger_break_body_confirmed',
    'ote_touch_inside',
    'ote_level_618',
    'impulse_gt_pullback',
    'witness_strong_ote',
  ]);
  assert.equal(reasonVerified.verifiedMetrics.triggerBreakLevel, 1.25);
  assert.equal(reasonVerified.verifiedMetrics.impulsePower, 3.1);
  assert.equal(reasonVerified.verifiedMetrics.witnessTicker, 'USDT.D');
}

// 4. SignalFeedStore preserves stableZoneId and attaches strategy & signalReason
{
  const store = new SignalFeedStore();
  const dedupeKey = 'BTCUSDT:15m:major:BOS:bullish:1700000000:1700003600';
  const hit: OteScanHit = {
    id: 'BTCUSDT-15m-major-BOS-bullish-1700000000-1700003600',
    dedupeKey,
    symbol: 'BTCUSDT',
    ticker: 'BTC/USDT',
    faName: 'بیت‌کوین',
    category: 'crypto',
    timeframe: '15m',
    tfLabel: '15m',
    kind: 'BOS',
    scope: 'major',
    label: 'OTE BOS',
    direction: 'bullish',
    price: 90000,
    fib618: 90200,
    fib786: 89600,
    zoneLow: 89600,
    zoneHigh: 90200,
    retracementPct: 68.5,
    touchType: 'inside',
    touchLevel: 1,
    waveStartPrice: 88000,
    waveEndPrice: 93000,
    detectedAt: 1700004500000,
    notifiedTelegram: false,
    comparison: {
      impulsePower: 2.8,
      pullbackPower: 1.1,
      impulseBars: 6,
      pullbackBars: 12,
      powerRatio: 2.5,
      speedRatio: 2.0,
      efficiencyRatio: 1.5,
      brakeRatio: 1.4,
      score: 74,
      grade: 'A',
      dominantSide: 'impulse',
    },
  };

  store.commitScanResults({
    hits: [hit],
    scanSequence: 1,
    scannedPairs: 1,
    lastScanAtMs: 1700004600000,
    lastScanDurationMs: 100,
    scannerFilters: {
      marketScope: 'all',
      timeframes: ['15m'],
      includeBos: true,
      includeChoch: true,
      sensitivity: 'balanced',
      impulseGreaterThanPullback: true,
    },
  });

  const feed = store.buildFeedResponse({ isScanning: false, telegramConfigured: false });
  assert.equal(feed.items?.length, 1);
  const item = feed.items![0];
  assert.equal(item.stableZoneId, dedupeKey);
  assert.equal(item.strategy.id, 'ote_bos_major');
  assert.equal(item.strategy.family, 'BOS');
  // Without triggerBreak passed, trigger_break_body_confirmed MUST NOT be guessed!
  assert.ok(!item.signalReason.codes.includes('trigger_break_body_confirmed'));
  assert.ok(item.signalReason.codes.includes('ote_touch_inside'));
  assert.ok(item.signalReason.codes.includes('impulse_gt_pullback'));
}

console.log('ALL 4 SIGNAL STRATEGY & REASON TESTS PASSED');
