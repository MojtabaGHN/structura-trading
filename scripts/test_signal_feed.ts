import assert from 'node:assert/strict';
import { detectOriginHunt, findOteReturn } from '../src/engine/marketStructure.ts';
import { buildSignalWitnessSummary } from '../src/engine/signalWitness.ts';
import type { SwingPivot, StructureBreak } from '../src/types/market.ts';
import type { OteScanHit, TimeframeId } from '../src/types/market.ts';
import {
  buildCanonicalSignalId,
  normalizeFeedQueryFilters,
  SIGNAL_FEED_SCHEMA_VERSION,
  SignalFeedStore,
  type FeedScannerFilters,
  type PersistedSignalState,
} from '../src/engine/signalFeed.ts';

const DEFAULT_SCANNER_FILTERS: FeedScannerFilters = {
  marketScope: 'all',
  timeframes: ['1d', '4h', '30m', '15m', '5m'],
  includeBos: true,
  includeChoch: true,
  sensitivity: 'balanced',
  impulseGreaterThanPullback: true,
};

function makeHit(params: {
  symbol: string;
  ticker: string;
  tf: TimeframeId;
  scope: 'major' | 'sub';
  kind: 'BOS' | 'CHoCH';
  label: OteScanHit['label'];
  direction: 'bullish' | 'bearish';
  startTime: number;
  endTime: number;
  price: number;
  detectedAt: number;
  touchLevel?: 1 | 2 | 3;
  retracementPct?: number;
  score?: number;
  impulsePower?: number;
  pullbackPower?: number;
}): OteScanHit {
  const dedupeKey = `${params.symbol}:${params.tf}:${params.scope}:${params.kind}:${params.direction}:${params.startTime}:${params.endTime}`;
  const id = buildCanonicalSignalId(
    params.symbol,
    params.tf,
    params.scope,
    params.kind,
    params.direction,
    params.startTime,
    params.endTime
  );
  return {
    id,
    dedupeKey,
    symbol: params.symbol,
    ticker: params.ticker,
    faName: params.ticker,
    category: 'crypto',
    timeframe: params.tf,
    tfLabel: params.tf,
    kind: params.kind,
    scope: params.scope,
    label: params.label,
    direction: params.direction,
    price: params.price,
    fib618: params.price * 1.01,
    fib786: params.price * 0.99,
    zoneLow: params.price * 0.99,
    zoneHigh: params.price * 1.01,
    retracementPct: params.retracementPct ?? 70.2,
    touchType: 'inside',
    touchLevel: params.touchLevel ?? 1,
    touchLevelLabel: 'سطح ۱ · 0.618',
    waveStartPrice: params.price * 0.9,
    waveEndPrice: params.price * 1.15,
    detectedAt: params.detectedAt,
    notifiedTelegram: false,
    comparison: {
      impulsePower: params.impulsePower ?? 4.5,
      pullbackPower: params.pullbackPower ?? 1.2,
      impulseBars: 20,
      pullbackBars: 45,
      powerRatio: 3.75,
      speedRatio: 2.5,
      efficiencyRatio: 1.8,
      brakeRatio: 1.5,
      score: params.score ?? 85,
      grade: 'A',
      dominantSide: 'impulse',
    },
  };
}

function runTests() {
  let passed = 0;
  const test = (name: string, fn: () => void) => {
    fn();
    passed++;
    console.log(`  PASS  ${name}`);
  };

  console.log('Running Unified Signal Feed, Concurrency & State Invariant Tests...');

  test('market witness changes update the feed version without altering signal identity', () => {
    const store = new SignalFeedStore({ initialScannerFilters: DEFAULT_SCANNER_FILTERS });
    const hit = makeHit({ symbol: 'ETHUSDT', ticker: 'ETH/USDT', tf: '1d', scope: 'major',
      kind: 'BOS', label: 'OTE BOS', direction: 'bullish', startTime: 1_750_000_000,
      endTime: 1_750_001_000, price: 2, detectedAt: 1_750_002_000_000 });
    hit.confluence = { pairSymbol: 'ETHBTC', pairTicker: 'ETH/BTC', relation: 'same',
      status: 'strong_ote', pairDirection: 'bullish', noteFa: '',
      marketWitnesses: [{ symbol: 'BTCUSDT', status: 'waiting_ote' }] };
    const commit = (seq: number) => store.commitScanResults({ hits: [hit], scanSequence: seq,
      scannedPairs: 3, lastScanAtMs: 1_750_003_000_000 + seq, lastScanDurationMs: 50,
      scannerFilters: DEFAULT_SCANNER_FILTERS });
    commit(1);
    const before = store.buildFeedResponse({ isScanning: false, telegramConfigured: true });
    hit.confluence = { ...hit.confluence, marketWitnesses: [{ symbol: 'BTCUSDT', status: 'aligned_ote', direction: 'bullish' }] };
    commit(2);
    const after = store.buildFeedResponse({ isScanning: false, telegramConfigured: true, sinceVersion: before.snapshotVersion });
    assert.equal(after.notModified, false);
    assert.ok(after.snapshotVersion > before.snapshotVersion);
    assert.equal(after.items?.[0].id, before.items?.[0].id);
    assert.equal(after.items?.[0].confluence?.marketWitnesses?.[0].status, 'aligned_ote');
    commit(3);
    assert.equal(store.getSnapshotVersion(), after.snapshotVersion);
  });

  test('reclaimed OTE returns outrank newer ordinary hits without changing ordinary power checks', () => {
    const store = new SignalFeedStore({ initialScannerFilters: DEFAULT_SCANNER_FILTERS });
    const ordinary = makeHit({ symbol: 'ETHUSDT', ticker: 'ETH/USDT', tf: '30m', scope: 'major',
      kind: 'BOS', label: 'OTE BOS', direction: 'bearish', startTime: 100, endTime: 120,
      price: 2, detectedAt: 300000, impulsePower: 2, pullbackPower: 1 });
    const returned = makeHit({ symbol: 'BTCUSDT', ticker: 'BTC/USDT', tf: '30m', scope: 'major',
      kind: 'BOS', label: 'OTE BOS', direction: 'bearish', startTime: 100, endTime: 120,
      price: 50000, detectedAt: 200000, impulsePower: 1, pullbackPower: 2 });
    returned.returnTime = 200;
    for (const seq of [1, 2]) {
      returned.returnHunt = seq === 2;
      store.commitScanResults({ hits: [ordinary, returned], scanSequence: seq, scannedPairs: 2,
        lastScanAtMs: 310000 + seq, lastScanDurationMs: 50, scannerFilters: DEFAULT_SCANNER_FILTERS });
      const feed = store.buildFeedResponse({ isScanning: false, telegramConfigured: false });
      assert.deepEqual(feed.items?.map(i => i.symbol), seq === 1 ? ['ETHUSDT'] : ['BTCUSDT', 'ETHUSDT']);
    }
  });

  test('opposite OTE approach is distinct, mirrored and does not require a hunt', () => {
    const candles = [[100, 101, 100], [162, 170, 165], [190, 201, 195], [168, 180, 170]]
      .map(([low, high, close], time) => ({ low, high, close, open: close, time, volume: 1 }));
    assert.deepEqual(findOteReturn(candles, 0, 200, 100), { turn: 2, price: 201, entry: 3, hunt: true });
    const mirror = candles.map(b => ({ ...b, low: 300 - b.high, high: 300 - b.low, close: 300 - b.close }));
    assert.equal(findOteReturn(mirror, 0, 100, 200)?.hunt, true);
    candles[2].high = 199;
    assert.equal(findOteReturn(candles, 0, 200, 100)?.hunt, false);
    assert.equal(findOteReturn(candles.slice(0, 2), 0, 200, 100), undefined);
    candles[2].high = candles[2].close = 201;
    assert.equal(findOteReturn(candles, 0, 200, 100), undefined);
    candles[2].close = 195;
    candles[3].low = 99;
    assert.equal(findOteReturn(candles, 0, 200, 100), undefined);
  });

  const bars = [10, 9, 8, 12].map((low, i) => ({
    low, open: 12, close: 12, high: 15, time: 100 + i, volume: 1,
  }));
  const lowPivot: SwingPivot = { id: 'p', index: 0, price: 10, time: 100, type: 'low',
    label: 'LL', regime: 'bearish', isProtected: false, displacementPct: 1, displacementAtr: 1 };
  const hunt = detectOriginHunt(bars, [lowPivot], [], 'bullish', 2);
  test('long origin reclaims a low twice and short origin mirrors it', () => {
    assert.deepEqual(hunt, { kind: 'BOS', level: 10, count: 2, pivotTime: 100, time: 102 });
    const inverse = bars.map(b => ({ ...b, high: 25 - b.low, low: 10, open: 13, close: 13 }));
    assert.equal(detectOriginHunt(inverse, [{ ...lowPivot, type: 'high', price: 15 }],
      [], 'bearish', 2)?.kind, 'CHoCH');
  });
  test('touch, close through, stale broken level and off-origin wick do not qualify', () => {
    for (const change of [{ low: 10 }, { close: 9 }, { low: 11 }]) {
      const copy = bars.map((b, i) => i === 2 ? { ...b, ...change } : b);
      assert.equal(detectOriginHunt(copy, [lowPivot], [], 'bullish', 2), undefined);
    }
    const broken = bars.map((b, i) => i === 1 ? { ...b, close: 9 } : b);
    assert.equal(detectOriginHunt(broken, [lowPivot], [], 'bullish', 2), undefined);
    assert.equal(detectOriginHunt(bars, [{ ...lowPivot, index: 2 }], [], 'bullish', 2), undefined);
    assert.equal(detectOriginHunt(bars.slice(0, 3), [lowPivot], [], 'bullish', 2), undefined);
  });
  test('explicit Liq must be at the origin and on the correct side', () => {
    const event: StructureBreak = { id: 'l', type: 'CHoCH / Liq', direction: 'bearish',
      pivotId: 'p', pivotIndex: 0, pivotTime: 100, breakIndex: 2, breakTime: 102,
      level: 10, breakClose: 12, breakWick: 8, bodyConfirmed: false, note: '' };
    assert.equal(detectOriginHunt(bars, [], [event], 'bullish', 2)?.kind, 'Liq');
    assert.equal(detectOriginHunt(bars, [], [{ ...event, breakIndex: 1 }], 'bullish', 2), undefined);
    assert.equal(detectOriginHunt(bars, [], [event], 'bearish', 2), undefined);
  });
  test('feed distinguishes absent, negative and repeated hunt data without changing signal ID', () => {
    assert.ok(hunt);
    const store = new SignalFeedStore({ initialScannerFilters: DEFAULT_SCANNER_FILTERS });
    const hit = makeHit({ symbol: 'ETHUSDT', ticker: 'ETH/USDT', tf: '5m', scope: 'major',
      kind: 'BOS', label: 'OTE BOS', direction: 'bullish', startTime: 102,
      endTime: 103, price: 12, detectedAt: 1750002000000 });
    function publish(seq: number) {
      store.commitScanResults({ hits: [hit], scanSequence: seq, scannedPairs: 1,
        lastScanAtMs: 1750003000000 + seq, lastScanDurationMs: 50, scannerFilters: DEFAULT_SCANNER_FILTERS });
      return store.buildFeedResponse({ isScanning: false, telegramConfigured: false });
    }
    const legacy = publish(1);
    hit.hasOriginLiquiditySweep = false;
    const negative = publish(2);
    assert.equal(negative.items?.[0].hasOriginLiquiditySweep, false);
    assert.ok(negative.snapshotVersion > legacy.snapshotVersion);
    Object.assign(hit, { hasOriginLiquiditySweep: true, originHunt: hunt, originSweepPrice: hunt.level });
    const positive = publish(3);
    assert.deepEqual(positive.items?.[0].originHunt, hunt);
    assert.equal(positive.items?.[0].id, negative.items?.[0].id);
    hit.originHunt = { ...hunt, count: 3 };
    assert.ok(publish(4).snapshotVersion > positive.snapshotVersion);
  });

  // 1. Empty list handling (explicit empty response + version + statusCounts)
  test('Empty feed snapshot returns explicit isEmpty=true, count=0, items=[] and valid version', () => {
    const store = new SignalFeedStore({ initialScannerFilters: DEFAULT_SCANNER_FILTERS });
    const initialResp = store.buildFeedResponse({
      isScanning: false,
      telegramConfigured: false,
    });

    assert.equal(initialResp.ok, true);
    assert.equal(initialResp.schemaVersion, SIGNAL_FEED_SCHEMA_VERSION);
    assert.equal(initialResp.snapshotVersion, 1);
    assert.equal(initialResp.isEmpty, true);
    assert.equal(initialResp.count, 0);
    assert.equal(initialResp.totalActiveCount, 0);
    assert.deepEqual(initialResp.items, []);
    assert.equal(initialResp.statusCounts.all, 0);

    // Commit a scan with 0 hits explicitly
    const commitEmpty = store.commitScanResults({
      hits: [],
      scanSequence: 1,
      scannedPairs: 120,
      lastScanAtMs: 1_750_000_000_000,
      lastScanDurationMs: 2400,
      scannerFilters: DEFAULT_SCANNER_FILTERS,
    });
    assert.equal(commitEmpty.committed, true);
    const afterEmpty = store.buildFeedResponse({
      isScanning: false,
      telegramConfigured: true,
    });
    assert.equal(afterEmpty.isEmpty, true);
    assert.equal(afterEmpty.count, 0);
    assert.deepEqual(afterEmpty.items, []);
    assert.equal(afterEmpty.scannedPairs, 120);
  });

  // 2. Multiple simultaneous OTEs on same symbol+timeframe + stable ID across scans
  test('Multiple simultaneous OTEs on same symbol+TF keep distinct stable IDs across scans and never confuse targets', () => {
    const store = new SignalFeedStore({ initialScannerFilters: DEFAULT_SCANNER_FILTERS });

    const majorCh = makeHit({
      symbol: 'XRPUSDT',
      ticker: 'XRP/USDT',
      tf: '15m',
      scope: 'major',
      kind: 'CHoCH',
      label: 'OTE CH M',
      direction: 'bullish',
      startTime: 1_750_000_900,
      endTime: 1_750_010_800,
      price: 2.15,
      detectedAt: 1_750_020_000_000,
      touchLevel: 1,
    });
    const minorCh = makeHit({
      symbol: 'XRPUSDT',
      ticker: 'XRP/USDT',
      tf: '15m',
      scope: 'sub',
      kind: 'CHoCH',
      label: 'OTE CH m',
      direction: 'bullish',
      startTime: 1_750_004_500,
      endTime: 1_750_010_800,
      price: 2.15,
      detectedAt: 1_750_025_000_000, // newer -> should be orderIndex 0
      touchLevel: 1,
    });
    const bosHit = makeHit({
      symbol: 'XRPUSDT',
      ticker: 'XRP/USDT',
      tf: '15m',
      scope: 'major',
      kind: 'BOS',
      label: 'OTE BOS',
      direction: 'bullish',
      startTime: 1_750_002_700,
      endTime: 1_750_010_800,
      price: 2.15,
      detectedAt: 1_750_018_000_000,
      touchLevel: 1,
    });

    store.commitScanResults({
      hits: [majorCh, minorCh, bosHit],
      scanSequence: 1,
      scannedPairs: 100,
      lastScanAtMs: 1_750_030_000_000,
      lastScanDurationMs: 1800,
      scannerFilters: DEFAULT_SCANNER_FILTERS,
    });

    const resp1 = store.buildFeedResponse({ isScanning: false, telegramConfigured: true });
    assert.equal(resp1.count, 3);
    assert.equal(resp1.items![0].id, minorCh.id);
    assert.equal(resp1.items![0].orderIndex, 0);
    assert.equal(resp1.items![1].id, majorCh.id);
    assert.equal(resp1.items![1].orderIndex, 1);
    assert.equal(resp1.items![2].id, bosHit.id);
    assert.equal(resp1.items![2].orderIndex, 2);

    // Ambiguous bare symbol/TF lookup MUST fail (never guess among the 3 OTEs)
    const bareRes = store.setDecision({
      idOrZoneId: 'XRPUSDT-15m',
      decision: 'confirm',
      source: 'ios',
    });
    assert.equal(bareRes.ok, false);
    if (!bareRes.ok) assert.equal(bareRes.code, 'SIGNAL_NOT_FOUND');

    // Confirm ONLY minorCh by exact stableZoneId
    const confirmMinor = store.setDecision({
      idOrZoneId: minorCh.dedupeKey,
      decision: 'confirm',
      note: 'Only minor CHoCH',
      source: 'ios',
    });
    assert.equal(confirmMinor.ok, true);

    // Next scan arrives where minorCh moves from L1 to L3 and price updates — ID MUST remain identical & decision preserved!
    const minorChNextScan = makeHit({
      symbol: 'XRPUSDT',
      ticker: 'XRP/USDT',
      tf: '15m',
      scope: 'sub',
      kind: 'CHoCH',
      label: 'OTE CH m',
      direction: 'bullish',
      startTime: 1_750_004_500,
      endTime: 1_750_010_800,
      price: 2.11,
      detectedAt: 1_750_025_000_000,
      touchLevel: 3,
      retracementPct: 78.2,
    });
    store.commitScanResults({
      hits: [majorCh, minorChNextScan, bosHit],
      scanSequence: 2,
      scannedPairs: 100,
      lastScanAtMs: 1_750_035_000_000,
      lastScanDurationMs: 1700,
      scannerFilters: DEFAULT_SCANNER_FILTERS,
    });

    const resp2 = store.buildFeedResponse({ isScanning: false, telegramConfigured: true });
    assert.equal(resp2.items![0].id, minorCh.id, 'Signal ID must stay identical when touchLevel changes');
    assert.equal(resp2.items![0].stableZoneId, minorCh.dedupeKey);
    assert.equal(resp2.items![0].decision, 'confirm');
    assert.equal(resp2.items![1].decision, 'pending', 'Sibling OTE CH M must remain unaffected');
    assert.equal(resp2.items![2].decision, 'pending', 'Sibling OTE BOS must remain unaffected');
  });

  // 3. State persistence across reload, separated reporting (confirm vs journal vs Telegram), and Journal-vs-Reject invariant
  test('Decisions & journal persist across reload, Telegram failure never hides journal, and journaled signal cannot be rejected', () => {
    let persistedBlob: PersistedSignalState[] = [];
    const store1 = new SignalFeedStore({
      initialScannerFilters: DEFAULT_SCANNER_FILTERS,
      onPersistState: (states) => {
        persistedBlob = JSON.parse(JSON.stringify(states));
      },
    });

    const hitA = makeHit({
      symbol: 'FILUSDT',
      ticker: 'FIL/USDT',
      tf: '15m',
      scope: 'major',
      kind: 'BOS',
      label: 'OTE BOS',
      direction: 'bullish',
      startTime: 1_750_100_000,
      endTime: 1_750_115_000,
      price: 0.44,
      detectedAt: 1_750_120_000_000,
    });
    const hitB = makeHit({
      symbol: 'SOLUSDT',
      ticker: 'SOL/USDT',
      tf: '30m',
      scope: 'major',
      kind: 'CHoCH',
      label: 'OTE CH M',
      direction: 'bearish',
      startTime: 1_750_101_000,
      endTime: 1_750_118_000,
      price: 145.2,
      detectedAt: 1_750_119_000_000,
    });

    store1.commitScanResults({
      hits: [hitA, hitB],
      scanSequence: 1,
      scannedPairs: 80,
      lastScanAtMs: 1_750_125_000_000,
      lastScanDurationMs: 1500,
      scannerFilters: DEFAULT_SCANNER_FILTERS,
    });

    // Register hitA in journal -> auto-confirms & persists
    const jrnRes = store1.registerJournal({
      idOrZoneId: hitA.id,
      journalEntryId: 'JRN-2026-001',
      note: 'Clean 0.705 entry with BTC pair witness',
      source: 'ios',
    });
    assert.equal(jrnRes.ok, true);

    // Telegram delivery fails -> must ONLY mark telegram.status='failed', NOT clear confirmation or journal!
    const tgFail = store1.recordTelegramDelivery({
      idOrZoneId: hitA.id,
      sent: false,
      error: 'Telegram API 502 Bad Gateway',
    });
    assert.equal(tgFail.ok, true);

    const afterTgFail = store1.buildFeedResponse({ isScanning: false, telegramConfigured: true });
    const itemA = afterTgFail.items!.find((i) => i.id === hitA.id)!;
    assert.equal(itemA.confirmation.status, 'confirmed');
    assert.equal(itemA.journal.registered, true);
    assert.equal(itemA.journal.journalEntryId, 'JRN-2026-001');
    assert.equal(itemA.telegram.sent, false);
    assert.equal(itemA.telegram.status, 'failed');
    assert.equal(itemA.telegram.lastError, 'Telegram API 502 Bad Gateway');

    // Invariant: attempting to REJECT a journal-registered signal MUST fail with 409 Conflict
    const rejectBlocked = store1.setDecision({
      idOrZoneId: hitA.id,
      decision: 'reject',
      source: 'web',
    });
    assert.equal(rejectBlocked.ok, false);
    if (!rejectBlocked.ok) {
      assert.equal(rejectBlocked.statusCode, 409);
      assert.equal(rejectBlocked.code, 'JOURNAL_REGISTERED_CANNOT_REJECT');
    }

    // Reject hitB, then verify attempting to register hitB in journal is also blocked (409 Conflict)
    const rejectB = store1.setDecision({
      idOrZoneId: hitB.id,
      decision: 'reject',
      note: 'Weak structure',
      source: 'web',
    });
    assert.equal(rejectB.ok, true);

    const jrnBlockedOnRejected = store1.registerJournal({
      idOrZoneId: hitB.id,
      journalEntryId: 'JRN-SHOULD-FAIL',
      source: 'ios',
    });
    assert.equal(jrnBlockedOnRejected.ok, false);
    if (!jrnBlockedOnRejected.ok) {
      assert.equal(jrnBlockedOnRejected.statusCode, 409);
      assert.equal(jrnBlockedOnRejected.code, 'REJECTED_SIGNAL_CANNOT_REGISTER_JOURNAL');
    }

    // Simulate server restart / device switch: new store loads persisted states
    const store2 = new SignalFeedStore({ initialScannerFilters: DEFAULT_SCANNER_FILTERS });
    store2.loadPersistedStates(persistedBlob);
    store2.commitScanResults({
      hits: [hitA, hitB],
      scanSequence: 1,
      scannedPairs: 80,
      lastScanAtMs: 1_750_130_000_000,
      lastScanDurationMs: 1500,
      scannerFilters: DEFAULT_SCANNER_FILTERS,
    });

    const reloaded = store2.buildFeedResponse({ isScanning: false, telegramConfigured: true });
    assert.equal(reloaded.statusCounts.confirm, 1);
    assert.equal(reloaded.statusCounts.reject, 1);
    assert.equal(reloaded.statusCounts.journalRegistered, 1);
    const reloadedA = reloaded.items!.find((i) => i.id === hitA.id)!;
    const reloadedB = reloaded.items!.find((i) => i.id === hitB.id)!;
    assert.equal(reloadedA.decision, 'confirm');
    assert.equal(reloadedA.journal.registered, true);
    assert.equal(reloadedA.telegram.status, 'failed');
    assert.equal(reloadedB.decision, 'reject');
    assert.equal(reloadedB.decisionNote, 'Weak structure');
  });

  // 4. Atomic snapshot versioning, sinceVersion diffing, concurrent/out-of-order scans & zero-secret payload
  test('Atomic snapshotVersion increments monotonically, supports sinceVersion, rejects stale concurrent scans, and leaks zero secrets', () => {
    const store = new SignalFeedStore({ initialScannerFilters: DEFAULT_SCANNER_FILTERS });
    const hit1 = makeHit({
      symbol: 'BTCUSDT',
      ticker: 'BTC/USDT',
      tf: '4h',
      scope: 'major',
      kind: 'BOS',
      label: 'OTE BOS',
      direction: 'bullish',
      startTime: 1_750_200_000,
      endTime: 1_750_250_000,
      price: 92000,
      detectedAt: 1_750_260_000_000,
    });
    const hit2 = makeHit({
      symbol: 'ETHUSDT',
      ticker: 'ETH/USDT',
      tf: '4h',
      scope: 'major',
      kind: 'CHoCH',
      label: 'OTE CH M',
      direction: 'bearish',
      startTime: 1_750_205_000,
      endTime: 1_750_255_000,
      price: 3100,
      detectedAt: 1_750_265_000_000,
    });

    // Scan #2 finishes first
    const c2 = store.commitScanResults({
      hits: [hit1, hit2],
      scanSequence: 2,
      scannedPairs: 150,
      lastScanAtMs: 1_750_270_000_000,
      lastScanDurationMs: 2100,
      scannerFilters: DEFAULT_SCANNER_FILTERS,
    });
    assert.equal(c2.committed, true);
    const snapV2 = store.getSnapshot();
    const versionAtScan2 = snapV2.snapshotVersion;
    assert.equal(snapV2.items.length, 2);

    // Concurrent stale Scan #1 finishes late -> MUST be dropped!
    const c1Late = store.commitScanResults({
      hits: [hit1],
      scanSequence: 1,
      scannedPairs: 150,
      lastScanAtMs: 1_750_269_000_000,
      lastScanDurationMs: 4000,
      scannerFilters: DEFAULT_SCANNER_FILTERS,
    });
    assert.equal(c1Late.committed, false);
    assert.equal(store.getSnapshotVersion(), versionAtScan2);
    assert.equal(store.getSnapshot().items.length, 2);

    // Client polling with sinceVersion === current -> notModified=true, no redundant items
    const pollUnchanged = store.buildFeedResponse({
      sinceVersion: versionAtScan2,
      isScanning: false,
      telegramConfigured: true,
    });
    assert.equal(pollUnchanged.notModified, true);
    assert.equal(pollUnchanged.items, undefined);
    assert.equal(pollUnchanged.snapshotVersion, versionAtScan2);

    // Newer Scan #3 drops hit1 -> bumps snapshotVersion, old snapshot reference stays frozen
    const c3 = store.commitScanResults({
      hits: [hit2],
      scanSequence: 3,
      scannedPairs: 150,
      lastScanAtMs: 1_750_275_000_000,
      lastScanDurationMs: 1900,
      scannerFilters: DEFAULT_SCANNER_FILTERS,
    });
    assert.equal(c3.committed, true);
    assert.ok(c3.snapshot.snapshotVersion > versionAtScan2);
    assert.equal(snapV2.items.length, 2, 'Old atomic snapshot reference must remain immutable');
    assert.equal(store.getSnapshot().items.length, 1);

    // Client polling with stale sinceVersion receives full updated list
    const pollUpdated = store.buildFeedResponse({
      sinceVersion: versionAtScan2,
      isScanning: false,
      telegramConfigured: true,
      queryFilters: normalizeFeedQueryFilters({ direction: 'bearish' }),
    });
    assert.equal(pollUpdated.notModified, false);
    assert.equal(pollUpdated.count, 1);
    assert.equal(pollUpdated.items![0].symbol, 'ETHUSDT');

    // Security check: zero secret keys anywhere in serialized payload
    const serialized = JSON.stringify(pollUpdated);
    for (const forbidden of ['botToken', 'chatId', 'maskedToken', 'apiKey', 'GEMINI_API_KEY']) {
      assert.equal(serialized.includes(forbidden), false, `Feed payload must not expose ${forbidden}`);
    }
  });

  test('witness summary tracks hunt, opposite pair, pair hunt, and BTC OTE cleanly', () => {
    const ethUsdt = buildSignalWitnessSummary({
      symbol: 'ETHUSDT',
      category: 'crypto',
      direction: 'bullish',
      hasOriginLiquiditySweep: false,
      returnHunt: false,
      confluence: {
        pairSymbol: 'ETHBTC',
        pairTicker: 'ETH/BTC',
        relation: 'same',
        status: 'strong_ote',
        pairDirection: 'bullish',
        pairHunt: true,
        alignedLeaders: 2,
        totalLeaders: 4,
        marketWitnesses: [{ symbol: 'BTCUSDT', status: 'aligned_ote', direction: 'bullish' }],
        noteFa: '',
      },
    });
    assert.equal(ethUsdt.totalCount, 3);
    assert.equal(ethUsdt.alignedCount, 2);
    assert.deepEqual(
      ethUsdt.items.map((i) => [i.id, i.label, i.state, i.subBadge ?? null]),
      [
        ['hunt', 'بدون هانت', 'neutral', null],
        ['pair', 'جفت BTC', 'aligned', 'هانت'],
        ['btc', 'BTC', 'aligned', null],
      ]
    );
    assert.equal(ethUsdt.leadersAligned, 2);

    const ethBtc = buildSignalWitnessSummary({
      symbol: 'ETHBTC',
      category: 'crypto_btc',
      direction: 'bullish',
      returnHunt: true,
      confluence: {
        pairSymbol: 'ETHUSDT',
        pairTicker: 'ETH/USDT',
        relation: 'same',
        status: 'conflict',
        pairDirection: 'bearish',
        marketWitnesses: [{ symbol: 'BTCUSDT', status: 'waiting_ote' }],
        noteFa: '',
      },
    });
    assert.equal(ethBtc.alignedCount, 1);
    assert.equal(ethBtc.items[0].symbol, '↺✓');
    assert.equal(ethBtc.items[0].label, 'هانت برگشت');
    const both = buildSignalWitnessSummary({ returnHunt: true, hasOriginLiquiditySweep: true });
    assert.equal(both.items[0].label, 'هانت مبدأ و برگشت');
    assert.equal(both.alignedCount, 1);
    assert.equal(ethBtc.items[1].label, 'جفت USD');
    assert.equal(ethBtc.items[1].state, 'conflict');
    assert.equal(ethBtc.items[2].label, 'BTC');
    assert.equal(ethBtc.items[2].state, 'waiting');

    const btcUsdt = buildSignalWitnessSummary({
      symbol: 'BTCUSDT',
      category: 'crypto',
      direction: 'bearish',
      hasOriginLiquiditySweep: true,
      confluence: {
        pairSymbol: 'USDT.D',
        pairTicker: 'USDT.D',
        relation: 'inverse',
        status: 'strong_ote',
        pairDirection: 'bullish',
        marketWitnesses: [],
        noteFa: '',
      },
    });
    assert.equal(btcUsdt.totalCount, 2);
    assert.equal(btcUsdt.alignedCount, 2);
    assert.deepEqual(
      btcUsdt.items.map((i) => [i.label, i.state]),
      [
        ['هانت مبدأ', 'aligned'],
        ['USDT.D', 'aligned'],
      ]
    );

    const forex = buildSignalWitnessSummary({
      symbol: 'EURUSD',
      category: 'forex',
      direction: 'bullish',
      hasOriginLiquiditySweep: false,
    });
    assert.equal(forex.totalCount, 1);
    assert.equal(forex.alignedCount, 0);
    assert.equal(forex.items[0].state, 'neutral');
  });

  console.log(`\nAll ${passed} signal feed tests passed!`);
}

runTests();
