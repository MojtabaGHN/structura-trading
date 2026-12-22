import { test } from 'node:test';
import assert from 'node:assert/strict';
import { collectSignalNotifications } from './signal-collection.mjs';

const hit = { stableZoneId: 'zone', signalId: 'signal', symbol: 'ETHUSDT', ticker: 'ETH/USDT',
  category: 'crypto', timeframe: '1d', direction: 'bullish', kind: 'CHoCH', scope: 'major',
  detectedAtMs: 1000, strategy: { id: 'ote_choch_major', version: '1.0' },
  confluence: { pairSymbol: 'ETHBTC', pairDirection: 'bullish', relation: 'same', status: 'strong_ote' } };
const config = { marketURL: 'https://market.example', projectURL: 'https://db.example',
  secretKey: 'secret', botToken: '123456:abcdefghijklmnopqrstuvwxyz', chatId: '12345' };
test('rejects an unverifiable feed before saving or sending', async () => {
  let calls = 0;
  await assert.rejects(() => collectSignalNotifications({ ...config, fetcher: async () => {
    calls++; return Response.json({ ok: true, items: [hit], totalActiveCount: 1, lastScanAtMs: 2000 });
  } }));
  assert.equal(calls, 1);
});
test('persists all observations, sends only claimed eligible signals, and does not retry failures', async () => {
  const calls = [];
  const noWitness = { ...hit, stableZoneId: 'other', confluence: { ...hit.confluence, status: 'conflict' } };
  const fetcher = async (url, options) => {
    calls.push({ url: String(url), options });
    if (calls.length === 1) return Response.json({ ok: true, items: [hit, noWitness], totalActiveCount: 2,
      lastScanAtMs: 2000, scanCoverage: { scanAtMs: 2000, successfulPairs: ['ETHUSDT:1d', 'ETHBTC:1d'] } });
    if (calls.length === 2) return Response.json([{ type: 'initial', signal: hit }, { type: 'initial', signal: noWitness }]);
    throw new Error('ambiguous network error');
  };
  const result = await collectSignalNotifications({ ...config, fetcher });
  const body = JSON.parse(calls[1].options.body);
  assert.deepEqual(body.observations.map(x => x.notify_eligible), [true, false]);
  assert.deepEqual(result, { observed: 2, claimed: 2, sent: 0 });
  assert.equal(calls.length, 3);
});

test('promotion message includes BTC and explicit total statuses', async () => {
  const multi = { ...hit, confluence: { ...hit.confluence, marketWitnesses: [
    { symbol: 'BTCUSDT', status: 'aligned_ote', direction: 'bullish' },
    { symbol: 'TOTAL2', status: 'aligned_ote', direction: 'bullish' }] } };
  const calls = [];
  const fetcher = async (url, options) => {
    calls.push({ url: String(url), options });
    if (calls.length === 1) return Response.json({ ok: true, items: [multi], totalActiveCount: 1,
      lastScanAtMs: 2000, scanCoverage: { scanAtMs: 2000, successfulPairs: ['ETHUSDT:1d', 'ETHBTC:1d', 'BTCUSDT:1d'] } });
    if (calls.length === 2) return Response.json([{ type: 'promotion', signal: multi }]);
    return Response.json({ ok: true });
  };
  assert.equal((await collectSignalNotifications({ ...config, fetcher })).sent, 1);
  assert.match(JSON.parse(calls[2].options.body).text, /TOTAL2: هم‌جهت در OTE/);
  assert.match(JSON.parse(calls[2].options.body).text, /TOTAL3: نامشخص/);
});
test('requires configuration before network calls', async () => {
  await assert.rejects(() => collectSignalNotifications({ ...config, botToken: '', fetcher: () => { throw Error('called'); } }));
});
