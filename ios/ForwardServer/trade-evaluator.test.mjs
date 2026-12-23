import assert from 'node:assert/strict';
import { test } from 'node:test';
import { CANDLE_MS, DAY_MS, evaluateClosedCandles } from './trade-evaluator.mjs';

const start = 1_800_000_000_000;
const base = { confirmedAt: start, direction: 'bullish', entryPrice: 100, stopLoss: 90, takeProfit: 115 };
const candle = (time, low, high) => ({ time, low, high });

test('a later long target is recognized', () => {
  const result = evaluateClosedCandles(base, [candle(start, 95, 105), candle(start + CANDLE_MS, 94, 116)], start + 2 * CANDLE_MS);
  assert.equal(result.status, 'target');
  assert.equal(result.candleAt, start + CANDLE_MS);
});

test('a short stop is recognized', () => {
  const short = { ...base, direction: 'bearish', stopLoss: 110, takeProfit: 85 };
  assert.equal(evaluateClosedCandles(short, [candle(start, 95, 111)], start + CANDLE_MS).status, 'stop');
});

test('an unfinished candle is ignored', () => {
  assert.equal(evaluateClosedCandles(base, [candle(start, 80, 120)], start + CANDLE_MS - 1).status, 'open');
});

test('two levels in the same candle cannot be ordered', () => {
  assert.equal(evaluateClosedCandles(base, [candle(start, 89, 116)], start + CANDLE_MS).reason, 'both_levels');
});

test('the first partial candle is not treated as an observed hit', () => {
  assert.equal(evaluateClosedCandles({ ...base, confirmedAt: start + 1000 }, [candle(start, 95, 116)], start + CANDLE_MS).reason, 'confirmation_candle');
});

test('missing history stops outcome classification', () => {
  assert.equal(evaluateClosedCandles(base, [candle(start + CANDLE_MS, 95, 116)], start + 2 * CANDLE_MS).reason, 'missing_candle');
});

test('a persisted cursor resumes without rescanning', () => {
  const result = evaluateClosedCandles({ ...base, nextCandleAt: start + CANDLE_MS }, [candle(start + CANDLE_MS, 95, 116)], start + 2 * CANDLE_MS);
  assert.equal(result.status, 'target');
});

test('invalid candles and levels are rejected', () => {
  assert.throws(() => evaluateClosedCandles(base, [candle(start, 120, 100)], start + CANDLE_MS));
  assert.throws(() => evaluateClosedCandles({ ...base, stopLoss: 101 }, [], start));
});

test('daily 1d evaluation skips weekend gaps and evaluates closed trading days', () => {
  const day0 = 1_800_000_000_000;
  const result = evaluateClosedCandles(
    { ...base, interval: '1d', confirmedAt: day0 + 3600_000 },
    [candle(day0, 96, 105), candle(day0 + 3 * DAY_MS, 98, 118)],
    day0 + 4 * DAY_MS + 1000
  );
  assert.equal(result.status, 'target');
  assert.equal(result.candleAt, day0 + 3 * DAY_MS);
});
