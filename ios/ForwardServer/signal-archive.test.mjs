import { test } from 'node:test';
import assert from 'node:assert/strict';
import { archiveSignals, observation } from './signal-archive.mjs';

const item = { stableZoneId: 'zone', signalId: 'signal', symbol: 'ETHUSDT', timeframe: '15m',
  direction: 'bullish', kind: 'CHoCH', scope: 'sub', detectedAtMs: 1000,
  strategy: { id: 'ote_choch_minor', version: '1.0' } };
test('preserves first snapshot metadata and rejects inconsistent classifications', () => {
  assert.equal(observation(item).strategy_id, 'ote_choch_minor');
  assert.equal(observation(item).candle_open_ms, 1000);
  assert.throws(() => observation({ ...item, scope: 'major' }));
});
test('archives a complete feed idempotently and rejects incomplete snapshots', async () => {
  const requests = [];
  const fetcher = async (url, options) => {
    requests.push({ url: String(url), options });
    return requests.length === 1
      ? Response.json({ ok: true, items: [item], totalActiveCount: 1, lastScanAtMs: 2000 })
      : new Response(null, { status: 201 });
  };
  assert.equal(await archiveSignals({ marketURL: 'https://market.example', projectURL: 'https://db.example', secretKey: 'test', fetcher }), 1);
  assert.match(requests[1].options.headers.Prefer, /ignore-duplicates/);
  assert.equal(JSON.parse(requests[1].options.body)[0].stable_zone_id, 'zone');
  await assert.rejects(() => archiveSignals({ marketURL: 'https://market.example', projectURL: 'https://db.example', secretKey: 'test',
    fetcher: async () => Response.json({ ok: true, items: [item], totalActiveCount: 2, lastScanAtMs: 2000 }) }));
});
