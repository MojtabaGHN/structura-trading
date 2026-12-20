import assert from 'node:assert/strict';
import { test } from 'node:test';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { mountTradeService } from './trade-service.mjs';
import { CANDLE_MS } from './trade-evaluator.mjs';

test('service requires configuration and protects its routes', () => {
  const routes = new Map();
  const app = { get: (path, ...handlers) => routes.set('GET ' + path, handlers),
    post: (path, ...handlers) => routes.set('POST ' + path, handlers) };
  assert.throws(() => mountTradeService(app, { token: '', databasePath: '', port: 3000 }));
  const dir = mkdtempSync(join(tmpdir(), 'forward-auth-'));
  const service = mountTradeService(app, { token: 'a'.repeat(32), databasePath: join(dir, 'trades.sqlite'), port: 3000, validSymbol: () => true });
  try {
    let status;
    let passed = false;
    const res = { status(code) { status = code; return this; }, json() {} };
    const auth = routes.get('GET /api/forward/trades')[0];
    auth({ headers: { authorization: 'Bearer wrong' } }, res, () => { passed = true; });
    assert.equal(status, 401);
    assert.equal(passed, false);
    auth({ headers: { authorization: 'Bearer ' + 'a'.repeat(32) } }, res, () => { passed = true; });
    assert.equal(passed, true);
  } finally { service.stop(); service.store.close(); rmSync(dir, { recursive: true, force: true }); }
});

test('authenticated snapshot is stored and a closed-candle result can be read back', async () => {
  const routes = new Map();
  const app = { get: (path, ...handlers) => routes.set('GET ' + path, handlers),
    post: (path, ...handlers) => routes.set('POST ' + path, handlers) };
  const dir = mkdtempSync(join(tmpdir(), 'forward-service-'));
  const token = 'b'.repeat(32);
  const notices = [];
  let ready = false;
  const service = mountTradeService(app, { token, databasePath: join(dir, 'trades.sqlite'), port: 3000,
    validSymbol: value => value === 'BTCUSDT', notificationReady: () => ready,
    notify: async item => { notices.push(item.event); return { ok: true }; } });
  const previousFetch = globalThis.fetch;
  const time = Math.floor(Date.now() / CANDLE_MS) * CANDLE_MS - 2 * CANDLE_MS;
  const headers = { authorization: 'Bearer ' + token };
  const snapshot = { signalId: 'example', symbol: 'BTCUSDT', confirmedAt: time,
    direction: 'bullish', entryPrice: 100, stopLoss: 90, takeProfit: 115, rrRatio: 1.5 };
  function invoke(route, body) {
    const [auth, handler] = routes.get(route);
    let output;
    const res = { status() { return this; }, setHeader() {}, json(value) { output = value; } };
    auth({ headers, body }, res, () => handler({ headers, body }, res));
    return output;
  }
  try {
    assert.equal(invoke('POST /api/forward/trades', snapshot).trade.status, 'open');
    globalThis.fetch = async () => ({ ok: true, json: async () => ({ candles: [
      { time: time / 1000, low: 95, high: 105 },
      { time: (time + CANDLE_MS) / 1000, low: 95, high: 116 },
    ] }) });
    await service.checkOnce(time + 2 * CANDLE_MS);
    const waiting = invoke('GET /api/forward/trades');
    assert.equal(waiting.trades[0].status, 'target');
    assert.deepEqual(waiting.delivery, { configured: false, pending: 1 });
    assert.deepEqual(notices, []);
    ready = true;
    await service.checkOnce(time + 2 * CANDLE_MS);
    assert.deepEqual(invoke('GET /api/forward/trades').delivery, { configured: true, pending: 0 });
    assert.deepEqual(notices, ['target']);
    await service.checkOnce(time + 2 * CANDLE_MS);
    assert.deepEqual(notices, ['target']);
    assert.equal(invoke('POST /api/forward/trades', snapshot).trade.status, 'target');
  } finally {
    globalThis.fetch = previousFetch;
    service.stop();
    service.store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});
