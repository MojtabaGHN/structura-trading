import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createCloudJournal } from './cloud-journal.mjs';
import { CANDLE_MS, DAY_MS } from './trade-evaluator.mjs';

test('journal list uses summaries and falls back only when the view is absent', async () => {
  for (const missing of [false, true]) {
    const paths = [];
    const handler = createCloudJournal({
      projectURL: 'https://example.supabase.co', secretKey: 'test', marketURL: 'https://market.example',
      fetcher: async url => {
        if (url.pathname.endsWith('/authorize_forward_request')) return Response.json(true);
        paths.push(url.pathname.split('/').at(-1));
        assert.equal(url.searchParams.get('owner'), 'eq.private-journal');
        if (missing && paths.length === 1) return new Response(null, { status: 404 });
        return Response.json([{ signal_id: 'one', snapshot: { symbol: 'BTC', frozenAnalysis: {} } }]);
      },
    });
    const result = await handler(new Request('https://example.supabase.co/functions/v1/forward-journal/api/forward/trades', {
      headers: { Authorization: 'Bearer ' + 'a'.repeat(64) },
    }));
    assert.deepEqual(paths, missing ? ['forward_trade_summaries', 'forward_trades'] : ['forward_trade_summaries']);
    assert.deepEqual((await result.json()).trades[0].snapshot, { symbol: 'BTC' });
  }
});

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

test('alerts endpoint requires access token and returns archived Telegram alerts', async () => {
  const access = 'c'.repeat(64);
  const scheduler = 'd'.repeat(64);
  const projectURL = 'https://example.supabase.co';
  const marketURL = 'https://market.example';
  const rows = [
    {
      stable_zone_id: 'DOGEUSDT:5m:sub:BOS:bullish:100:200',
      initial_scan_ms: 1_700_000_000_000,
      initial_snapshot: { id: 'DOGE-1', symbol: 'DOGEUSDT', ticker: 'DOGE/USDT', timeframe: '5m', price: 0.12 },
      promoted_scan_ms: null,
      promoted_snapshot: null,
    },
    {
      stable_zone_id: 'NEARUSDT:15m:major:CHoCH:bullish:100:200',
      initial_scan_ms: 1_699_999_000_000,
      initial_snapshot: { id: 'NEAR-1', symbol: 'NEARUSDT', ticker: 'NEAR/USDT', timeframe: '15m', price: 2.0 },
      promoted_scan_ms: 1_699_999_600_000,
      promoted_snapshot: { id: 'NEAR-1', symbol: 'NEARUSDT', ticker: 'NEAR/USDT', timeframe: '15m', price: 2.05 },
    },
  ];
  const handler = createCloudJournal({
    projectURL, secretKey: 'sb_secret_example', marketURL,
    fetcher: async (url, options) => {
      const body = options.body && JSON.parse(options.body);
      if (url.pathname.endsWith('/authorize_forward_request')) {
        return Response.json(body.token === (body.scheduled ? scheduler : access));
      }
      if (url.pathname.endsWith('/signal_market_alerts')) {
        assert.equal(options.method, 'GET');
        assert.equal(url.searchParams.get('order'), 'initial_scan_ms.desc');
        return Response.json(rows);
      }
      throw new Error(`Unexpected request: ${url}`);
    },
  });
  function invoke(method, token) {
    return handler(new Request(`${projectURL}/functions/v1/forward-journal/api/forward/alerts`, {
      method,
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    }));
  }

  assert.equal((await invoke('GET')).status, 401);
  assert.equal((await invoke('GET', scheduler)).status, 401);
  assert.equal((await invoke('POST', access)).status, 404);

  const response = await invoke('GET', access);
  assert.equal(response.status, 200);
  const payload = await response.json();
  assert.equal(payload.ok, true);
  assert.equal(payload.alerts.length, 2);
  assert.equal(payload.alerts[0].stableZoneId, 'DOGEUSDT:5m:sub:BOS:bullish:100:200');
  assert.equal(payload.alerts[0].promotedScanMs, null);
  assert.equal(payload.alerts[0].snapshot.price, 0.12);
  assert.equal(payload.alerts[1].promotedScanMs, 1_699_999_600_000);
  assert.equal(payload.alerts[1].snapshot.price, 2.05);
});

test('Iran stock 1d trades are accepted, keep frozen analysis only while open, and prune it on TP/SL', async () => {
  const access = 'e'.repeat(64);
  const scheduler = 'f'.repeat(64);
  const projectURL = 'https://example.supabase.co';
  const marketURL = 'https://market.example';
  const start = 20_000 * DAY_MS;
  let time = start + 3600_000;
  let row;
  const handler = createCloudJournal({
    projectURL, secretKey: 'sb_secret_example', marketURL, now: () => time,
    fetcher: async (url, options) => {
      if (url.origin === marketURL) {
        assert.equal(url.searchParams.get('symbol'), 'فولاد');
        assert.equal(url.searchParams.get('interval'), '1d');
        return Response.json({
          candles: [
            { time: start / 1000, low: 4000, high: 4300 },
            { time: (start + 3 * DAY_MS) / 1000, low: 4100, high: 5100 },
          ],
        });
      }
      const body = options.body && JSON.parse(options.body);
      if (url.pathname.endsWith('/authorize_forward_request')) {
        return Response.json(body.token === (body.scheduled ? scheduler : access));
      }
      if (options.method === 'POST') {
        row ??= body;
        return new Response(null, { status: 201 });
      }
      if (options.method === 'PATCH') {
        Object.assign(row, body);
        return new Response(null, { status: 204 });
      }
      return Response.json(row ? [row] : []);
    },
  });
  function invoke(path, method, token, body) {
    return handler(new Request(`${projectURL}/functions/v1/forward-journal/${path}`, {
      method,
      headers: token ? { Authorization: `Bearer ${token}` } : {},
      body: body === undefined ? undefined : JSON.stringify(body),
    }));
  }

  const frozenAnalysis = { ok: true, signal: { signalId: 'foolad-1' }, witness: { status: 'waiting_ote', geometry: { huge: 1 } } };
  const trade = {
    signalId: 'foolad-1', symbol: 'فولاد', ticker: 'فولاد', timeframe: '1d', tfLabel: '1D',
    label: 'OTE BOS', direction: 'bullish', entryPrice: 4200, originPivotPrice: 3900,
    stopLoss: 3900, takeProfit: 5000, rrRatio: 2.0, frozenAnalysis,
  };
  const created = await (await invoke('api/forward/trades', 'POST', access, trade)).json();
  assert.equal(created.ok, true);
  assert.equal('frozenAnalysis' in created.trade.snapshot, false);

  const listed = await (await invoke('api/forward/trades', 'GET', access)).json();
  assert.equal('frozenAnalysis' in listed.trades[0].snapshot, false);

  const activeAnalysis = await (await invoke('api/forward/analysis?signalId=foolad-1', 'GET', access)).json();
  assert.equal(activeAnalysis.analysis.isFrozenSnapshot, true);
  assert.equal('geometry' in activeAnalysis.analysis.witness, false);

  time = start + 4 * DAY_MS + 1000;
  assert.equal((await invoke('monitor', 'POST', scheduler)).status, 200);
  assert.equal(row.status, 'target');
  assert.equal('frozenAnalysis' in row.snapshot, false);

  const closedAnalysis = await (await invoke('api/forward/analysis?signalId=foolad-1', 'GET', access)).json();
  assert.equal(closedAnalysis.analysis, null);
});
