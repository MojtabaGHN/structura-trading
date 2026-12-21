import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createCloudJournal } from './cloud-journal.mjs';
import { CANDLE_MS } from './trade-evaluator.mjs';

test('one online confirmation survives retries and the scheduled worker records its outcome', async () => {
  const access = 'a'.repeat(64);
  const scheduler = 'b'.repeat(64);
  const projectURL = 'https://example.supabase.co';
  const marketURL = 'https://market.example';
  const entry = 2 * CANDLE_MS;
  let time = entry;
  let row;
  let stale = false;
  const handler = createCloudJournal({ projectURL, secretKey: 'sb_secret_example', marketURL, now: () => time,
    fetcher: async (url, options) => {
      if (url.origin === marketURL) {
        assert.equal(url.searchParams.get('symbol'), 'BTCUSDT');
        return stale ? new Response(null, { status: 503 }) : Response.json({ candles: [
          { time: entry / 1000, low: 95, high: 105 },
          { time: (entry + CANDLE_MS) / 1000, low: 95, high: 116 },
        ] });
      }
      assert.equal(options.headers.apikey, 'sb_secret_example');
      const body = options.body && JSON.parse(options.body);
      if (url.pathname.endsWith('/authorize_forward_request')) {
        return Response.json(body.token === (body.scheduled ? scheduler : access));
      }
      if (options.method === 'POST') row ??= body;
      if (options.method === 'PATCH') {
        if ('status' in body) {
          assert.equal(url.searchParams.get('status'), 'eq.open');
          assert.equal(url.searchParams.get('cursor'), `eq.${entry}`);
        }
        Object.assign(row, body);
      }
      if (options.method === 'DELETE') {
        assert.equal(url.searchParams.get('owner'), 'eq.private-journal');
        assert.equal(url.searchParams.get('signal_id'), 'eq.example');
        row = undefined;
      }
      if (options.method === 'POST') return new Response(null, { status: 201 });
      if (options.method !== 'GET') return new Response(null, { status: 204 });
      return Response.json(row ? [row] : []);
    },
  });
  const trade = { signalId: 'example', symbol: 'BTCUSDT', ticker: 'BTC', timeframe: '4h', tfLabel: '4H',
    label: 'OTE', direction: 'bullish', entryPrice: 100, originPivotPrice: 90, stopLoss: 90,
    takeProfit: 115, rrRatio: 1.5, note: 'Original confirmation' };
  function invoke(path, method, token, body) {
    return handler(new Request(`${projectURL}/functions/v1/forward-journal/${path}`, {
      method,
      headers: token ? { Authorization: `Bearer ${token}` } : {},
      body: body === undefined ? undefined : JSON.stringify(body),
    }));
  }
  const journal = 'api/forward/trades';
  assert.equal((await invoke(journal, 'GET')).status, 401);
  assert.equal((await invoke(journal, 'GET', scheduler)).status, 401);
  assert.equal((await invoke('monitor', 'POST', access)).status, 401);
  assert.equal((await invoke(journal, 'POST', access, { ...trade, stopLoss: 120 })).status, 400);

  const saved = await (await invoke(journal, 'POST', access, trade)).json();
  assert.equal(saved.trade.status, 'open');
  assert.equal(saved.trade.snapshot.confirmedAt, entry);
  assert.equal(saved.trade.snapshot.note, trade.note);

  time += 2 * CANDLE_MS;
  stale = true;
  assert.equal((await invoke('monitor', 'POST', scheduler)).status, 503);
  assert.equal(row.status, 'open');
  stale = false;
  assert.equal((await invoke('monitor', 'POST', scheduler)).status, 200);

  const report = await (await invoke(journal, 'GET', access)).json();
  assert.equal(report.trades[0].status, 'target');
  assert.equal(report.trades[0].outcomeCandle, entry + CANDLE_MS);
  const retried = await (await invoke(journal, 'POST', access, { ...trade, note: 'Retry' })).json();
  assert.deepEqual(retried.trade, report.trades[0]);
  assert.equal((await invoke(journal, 'DELETE', scheduler, { signalId: 'example' })).status, 401);
  assert.equal((await invoke(journal, 'DELETE', access, {})).status, 400);
  assert.equal((await invoke(journal, 'DELETE', access, { signalId: 'example' })).status, 200);
  assert.deepEqual((await (await invoke(journal, 'GET', access)).json()).trades, []);
});
