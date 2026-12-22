import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { createSignalAlertTracker, isEligibleSignal } from '../src/engine/signal-alerts.mjs';

const now = 1_800_000_000_000;
const hit = { dedupeKey: 'zone-1', symbol: 'ETHUSDT', timeframe: '1d', category: 'crypto', detectedAt: now - 12 * 3600_000,
  direction: 'bullish', confluence: { status: 'strong_ote', relation: 'same', pairSymbol: 'ETHBTC', pairDirection: 'bullish' } };

const pair = ['ETHUSDT:1d', 'ETHBTC:1d'];
const scan = (tracker, hits, time = now, successes = pair) => tracker.candidates(hits, time, successes, 300_000);

test('aligned altcoin USDT/BTC strong witness qualifies without confusing candle age with signal age', () => {
  assert.equal(isEligibleSignal(hit, now), true);
  for (const change of [
    { symbol: 'BTCUSDT' }, { category: 'stocks' }, { detectedAt: now + 1 },
    { confluence: { ...hit.confluence, status: 'waiting_ote' } },
    { confluence: { ...hit.confluence, relation: 'inverse' } },
    { confluence: { ...hit.confluence, pairSymbol: 'SOLBTC' } },
    { confluence: { ...hit.confluence, pairDirection: 'bearish' } },
  ]) assert.equal(isEligibleSignal({ ...hit, ...change }, now), false);
});

test('baseline suppresses existing hits; durable atomic claim survives restart and another connection', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'signal-alerts-'));
  const dbPath = path.join(dir, 'claims.sqlite');
  try {
    const a = createSignalAlertTracker(dbPath);
    const b = createSignalAlertTracker(dbPath);
    assert.deepEqual(scan(a, [hit]), []);
    assert.deepEqual(scan(a, [hit]), []);
    scan(a, []);
    assert.deepEqual(scan(a, [hit]), [hit]);
    assert.equal(a.claim(hit.dedupeKey, now), false);
    const fresh = { ...hit, dedupeKey: 'zone-2' };
    assert.deepEqual(scan(a, [hit, fresh]), [fresh]);
    assert.equal(a.claim(fresh.dedupeKey, now), true);
    assert.equal(b.claim(fresh.dedupeKey, now), false);
    a.close(); b.close();
    const reopened = createSignalAlertTracker(dbPath);
    assert.deepEqual(scan(reopened, [hit]), []);
    assert.equal(reopened.claim(fresh.dedupeKey, now), false);
    reopened.close();
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('failed pair scans and long interruptions establish a new baseline', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'signal-alerts-'));
  try {
    const tracker = createSignalAlertTracker(path.join(dir, 'ledger.sqlite'));
    scan(tracker, [], now, ['ETHUSDT:1d']);
    assert.deepEqual(scan(tracker, [hit], now + 60_000), []);
    assert.equal(tracker.claim(hit.dedupeKey, now), false);
    const later = { ...hit, dedupeKey: 'later' };
    assert.deepEqual(scan(tracker, [later], now + 600_000), []);
    assert.equal(tracker.claim(later.dedupeKey, now), false);
    tracker.close();
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('no relative or in-memory ledger is accepted', () => {
  assert.throws(() => createSignalAlertTracker(''));
  assert.throws(() => createSignalAlertTracker(':memory:'));
  assert.throws(() => createSignalAlertTracker('claims.sqlite'));
});
