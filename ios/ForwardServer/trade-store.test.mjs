import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { TradeStore } from './trade-store.mjs';
import { CANDLE_MS } from './trade-evaluator.mjs';

test('snapshot persists, is isolated by owner, and outcome is idempotent', () => {
  const dir = mkdtempSync(join(tmpdir(), 'forward-trades-'));
  const path = join(dir, 'trades.sqlite');
  const at = Math.floor(Date.now() / CANDLE_MS) * CANDLE_MS - CANDLE_MS;
  const trade = { signalId: 'one', symbol: 'BTCUSDT', confirmedAt: at,
    direction: 'bullish', entryPrice: 100, stopLoss: 90, takeProfit: 115, rrRatio: 1.5 };
  try {
    let db = new TradeStore(path);
    const created = db.create('alice', trade);
    assert.equal(created.status, 'open');
    assert.equal(db.create('alice', trade).status, 'open');
    assert.equal(db.create('alice', Object.fromEntries(Object.entries(trade).reverse())).status, 'open');
    assert.throws(() => db.create('alice', { ...trade, entryPrice: 101 }));
    assert.equal(db.list('bob').length, 0);
    db.close();
    db = new TradeStore(path);
    assert.equal(db.list('alice').length, 1);
    const hit = db.apply('alice', 'one', [{ time: at, low: 95, high: 116 }], at + CANDLE_MS);
    assert.equal(hit.status, 'target');
    assert.ok(hit.updatedAt > created.updatedAt);
    assert.equal(db.apply('alice', 'one', [], at + 2 * CANDLE_MS).status, 'target');
    let queued = db.dueNotifications(at + CANDLE_MS);
    assert.equal(queued.length, 1);
    db.finishNotification(queued[0], { ok: false, error: 'temporary failure' }, at + CANDLE_MS);
    assert.equal(db.dueNotifications(at + CANDLE_MS + 29_999).length, 0);
    queued = db.dueNotifications(at + CANDLE_MS + 30_000);
    assert.equal(queued.length, 1);
    db.finishNotification(queued[0], { ok: true }, at + CANDLE_MS + 30_000);
    assert.equal(db.dueNotifications(at + 3 * CANDLE_MS).length, 0);
    assert.equal(db.openTrades().length, 0);
    db.close();
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
