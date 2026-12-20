import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createCloudSync } from './trade-cloud-sync.mjs';
import { CANDLE_MS } from './trade-evaluator.mjs';
import { TradeStore } from './trade-store.mjs';

test('retries a failed upload and sends the newer result after acknowledging an older revision', async () => {
  const project = 'https://testproject.supabase.co';
  const owner = 'private-journal';
  const entryTime = Math.floor(Date.now() / CANDLE_MS) * CANDLE_MS - 2 * CANDLE_MS;
  const store = new TradeStore(':memory:');
  const snapshot = {
    signalId: 'example', symbol: 'BTCUSDT', confirmedAt: entryTime,
    direction: 'bullish', entryPrice: 100, stopLoss: 90, takeProfit: 115, rrRatio: 1.5,
  };
  const uploads = [];
  const cloud = createCloudSync(project, 'sb_secret_example', async (url, options) => {
    assert.equal(url.href, project + '/rest/v1/rpc/sync_forward_trades');
    assert.equal(options.headers.apikey, 'sb_secret_example');
    assert.equal(options.redirect, 'error');
    const [trade] = JSON.parse(options.body).trades;
    uploads.push(trade);
    if (uploads.length === 1) return { ok: false, status: 503 };
    if (uploads.length === 2) {
      store.apply(owner, snapshot.signalId, [
        { time: entryTime, low: 95, high: 105 },
        { time: entryTime + CANDLE_MS, low: 95, high: 116 },
      ], entryTime + 2 * CANDLE_MS);
    }
    return { ok: true };
  });

  try {
    store.create(owner, snapshot);
    await assert.rejects(cloud.sync(store), /HTTP 503/);
    await cloud.sync(store);
    assert.deepEqual(uploads[1], uploads[0]);
    await cloud.sync(store);
    assert.equal(uploads[2].status, 'target');
    assert.ok(uploads[2].updated_at > uploads[1].updated_at);
    await cloud.sync(store);
    assert.equal(uploads.length, 3);
    assert.equal(store.pendingCloudTrades('https://another.supabase.co', 100).length, 1);
  } finally {
    store.close();
  }
});

test('only accepts a Supabase project URL and server key', () => {
  assert.equal(createCloudSync(), null);
  assert.throws(() => createCloudSync('https://example.com', 'sb_secret_example'));
  assert.throws(() => createCloudSync('https://testproject.supabase.co', 'sb_publishable_example'));
});
