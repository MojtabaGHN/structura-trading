import assert from 'node:assert/strict';
import {
  buildAnalysisCacheKey,
  SignalAnalysisCacheManager,
  type AnalysisCacheEntry,
} from '../src/engine/analysisCache.ts';
import {
  METADATA_TIMESTAMP_UNIT,
  SIGNAL_ANALYSIS_SCHEMA_VERSION,
  TIMESTAMP_UNIT,
  type SignalAnalysisResponse,
} from '../src/engine/signalAnalysis.ts';

function makeDummyEntry(
  stableZoneId: string,
  computedAtMs: number,
  origin: 'prewarm' | 'live' = 'live',
  scanAtMs: number | null = computedAtMs
): AnalysisCacheEntry {
  const payload = {
    ok: true,
    schemaVersion: SIGNAL_ANALYSIS_SCHEMA_VERSION,
    timestampUnit: TIMESTAMP_UNIT,
    metadataTimestampUnit: METADATA_TIMESTAMP_UNIT,
    source: 'live',
    isFrozenSnapshot: false,
    analyzedAtMs: computedAtMs,
    detectedAtMs: computedAtMs - 5000,
    confirmedAtMs: null,
    decision: 'pending',
    decisionNote: null,
    decisionSource: null,
    signal: {
      signalId: stableZoneId.replace(/:/g, '-'),
      stableZoneId,
      symbol: 'LINKUSDT',
      ticker: 'LINK/USDT',
      faName: 'چین‌لینک',
      category: 'crypto',
      timeframe: '15m',
      tfLabel: '15m',
      direction: 'bearish',
      structureKind: 'CHoCH',
      structureScope: 'major',
      label: 'OTE CH M',
      sensitivity: 'balanced',
      precision: 3,
      minMove: 0.001,
      status: 'available',
      zoneMatchStatus: 'exact',
      unavailableReason: null,
      confluenceSummary: null,
      geometry: {} as NonNullable<SignalAnalysisResponse['signal']['geometry']>,
    },
    witness: {
      status: 'outside_ote',
      identificationStatus: 'none',
      unavailableReason: null,
      symbol: 'LINKBTC',
      ticker: 'LINK/BTC',
      faName: 'چین‌لینک (جفت BTC)',
      timeframe: '15m',
      tfLabel: '15m',
      relation: 'same',
      expectedDirection: 'bearish',
      actualDirection: 'bearish',
      price: 0.00018,
      priceFormatted: '0.00018000',
      reasonFa: 'خارج از OTE',
      stableZoneId: null,
      retracementPct: null,
      geometry: null,
      pendingOte: null,
      conflictingOte: null,
      alternativeZones: [],
      candidateZones: [],
    },
  } satisfies SignalAnalysisResponse;

  return {
    cacheKey: buildAnalysisCacheKey(stableZoneId, 'auto'),
    stableZoneId,
    signalId: payload.signal.signalId,
    zoom: 'auto',
    minBars: null,
    computedAtMs,
    scanAtMs,
    origin,
    payload,
  };
}

async function testSingleFlightCoalescing() {
  const mgr = new SignalAnalysisCacheManager({ maxForegroundConcurrency: 3 });
  const key = buildAnalysisCacheKey('LINKUSDT:15m:major:CHoCH:bearish:100:200', 'auto');
  let invocations = 0;

  const calls = Array.from({ length: 8 }, () =>
    mgr.computeSingleFlight(
      key,
      async () => {
        invocations++;
        await new Promise((r) => setTimeout(r, 35));
        return makeDummyEntry('LINKUSDT:15m:major:CHoCH:bearish:100:200', 1_700_000_000_000);
      },
      'foreground'
    )
  );

  const results = await Promise.all(calls);
  assert.equal(invocations, 1, '8 concurrent callers for same signal MUST coalesce into 1 computation');
  const coalescedCount = results.filter((r) => r.wasCoalesced).length;
  assert.equal(coalescedCount, 7, '7 of 8 callers must observe wasCoalesced=true');
  assert.equal(mgr.getStats().inFlightCount, 0, 'inFlight must clean up after completion');
  assert.equal(mgr.getStats().size, 1, 'Successful entry must be cached');
  console.log('[PASS] Single-flight coalescing: 8 concurrent requests -> 1 computation');
}

async function testConcurrencyLimiter() {
  const mgr = new SignalAnalysisCacheManager({ maxForegroundConcurrency: 3 });
  let active = 0;
  let peak = 0;

  const jobs = Array.from({ length: 10 }, (_, idx) => {
    const id = `COIN${idx}USDT:15m:major:BOS:bullish:${1000 + idx}:${2000 + idx}`;
    const key = buildAnalysisCacheKey(id, 'auto');
    return mgr.computeSingleFlight(
      key,
      async () => {
        active++;
        if (active > peak) peak = active;
        await new Promise((r) => setTimeout(r, 25));
        active--;
        return makeDummyEntry(id, Date.now());
      },
      'foreground'
    );
  });

  await Promise.all(jobs);
  assert.equal(peak, 3, `Peak foreground concurrency must be capped at 3, got ${peak}`);
  assert.equal(active, 0);
  console.log(`[PASS] Foreground concurrency limiter enforced peak=${peak} across 10 parallel signals`);
}

async function testBackgroundPrewarmAndCancellation() {
  const mgr = new SignalAnalysisCacheManager({ maxPrewarmConcurrency: 2 });
  let active = 0;
  let peak = 0;
  const items = Array.from({ length: 6 }, (_, i) => `SIG${i}:5m:sub:CHoCH:bullish:${i}:${i + 10}`);

  const summary = await mgr.schedulePrewarm(
    items,
    (id) => buildAnalysisCacheKey(id, 'auto'),
    async (id) => {
      active++;
      if (active > peak) peak = active;
      await new Promise((r) => setTimeout(r, 15));
      active--;
      return makeDummyEntry(id, 1_700_000_000_000, 'prewarm', 1_700_000_000_000);
    }
  );

  assert.equal(summary.warmed, 6);
  assert.equal(summary.failed, 0);
  assert.equal(summary.cancelled, false);
  assert.ok(peak <= 2, `Prewarm concurrency must not exceed 2, got ${peak}`);
  assert.equal(mgr.getStats().size, 6);
  console.log(`[PASS] Background prewarm warmed ${summary.warmed} signals with peak concurrency=${peak}`);
}

async function testFreshnessTimestampsAndStaleFallback() {
  const mgr = new SignalAnalysisCacheManager({
    maxFreshAgeMs: 120_000,
    softRefreshAgeMs: 60_000,
    maxStaleFallbackAgeMs: 600_000,
    maxEntries: 25,
  });

  const zoneId = 'LINKUSDT:15m:major:CHoCH:bearish:100:200';
  const key = buildAnalysisCacheKey(zoneId, 'auto');
  const t0 = 1_700_000_000_000;
  const entry = makeDummyEntry(zoneId, t0, 'prewarm', t0);
  mgr.set(entry);

  // 1. Fresh lookup at +30s
  const fresh = mgr.lookup(key, t0 + 30_000, t0);
  assert.equal(fresh.hit, true);
  assert.equal(fresh.isStale, false);
  assert.equal(fresh.needsBackgroundRefresh, false);

  // 2. Soft-refresh lookup at +75s (still fast cache hit, triggers async refresh)
  const soft = mgr.lookup(key, t0 + 75_000, t0);
  assert.equal(soft.hit, true);
  assert.equal(soft.needsBackgroundRefresh, true);

  // 3. Expired lookup at +240s (4 minutes) -> NOT treated as fresh live!
  const expired = mgr.lookup(key, t0 + 240_000, t0 + 200_000);
  assert.equal(expired.hit, false);
  assert.equal(expired.isStale, true);

  // 4. Stale fallback explicitly marks source='cached_stale', isStale=true, and true original analyzedAtMs!
  const fallback = mgr.getStaleFallback(key, t0 + 240_000);
  assert.ok(fallback, 'Should allow explicit stale fallback within 10m window');
  const decorated = mgr.decorateResponse({
    entry: fallback.entry,
    cacheState: 'stale_fallback',
    isFromCache: true,
    isStale: true,
    nowMs: t0 + 240_000,
    fallbackReason: 'upstream_fetch_failed',
    decisionOverlay: {
      decision: 'confirm',
      decisionNote: 'ورود تایید شد',
      decisionSource: 'ios',
      confirmedAtMs: t0 + 180_000,
    },
  });

  assert.equal(decorated.source, 'cached_stale', 'Stale fallback MUST NOT claim source=live');
  assert.equal(decorated.analyzedAtMs, t0, 'Must preserve exact original calculation timestamp');
  assert.equal(decorated.freshness?.isStale, true);
  assert.equal(decorated.freshness?.ageMs, 240_000);
  assert.equal(decorated.freshness?.computedAtMs, t0);
  assert.equal(decorated.freshness?.fallbackReason, 'upstream_fetch_failed');
  assert.equal(decorated.decision, 'confirm', 'Latest decision overlay must apply on cached reads');
  assert.equal(entry.payload.decision, 'pending', 'Cached entry must remain immutable');

  // 5. Beyond maxStaleFallbackAgeMs (11 minutes) -> returns null (never serves ancient data)
  assert.equal(mgr.getStaleFallback(key, t0 + 660_000), null);

  console.log('[PASS] Freshness timestamps, stale fallback transparency, and decision overlay verified');
}

(async () => {
  await testSingleFlightCoalescing();
  await testConcurrencyLimiter();
  await testBackgroundPrewarmAndCancellation();
  await testFreshnessTimestampsAndStaleFallback();
  console.log('ALL 4 ANALYSIS CACHE & CONCURRENCY TESTS PASSED.');
})();
