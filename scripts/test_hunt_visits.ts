import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { buildMultiTimeframeContext, findOteReturn, hasOteReacted } from '../src/engine/marketStructure.ts';
import type { Candle } from '../src/types/market.ts';

const bars = (prices: number[][]): Candle[] =>
  prices.map(([low, high, close], time) => ({ low, high, open: close, close, time, volume: 1 }));

test('a completed reaction retires the ordinary visit, not a shallow pause or live wick', () => {
  const series = bars([[100, 101, 100], [163, 170, 165], [140, 161, 155], [144, 155, 146], [165, 170, 166]]);
  assert.equal(hasOteReacted(series.slice(0, 4), 0, 200, 100), false);
  assert.equal(hasOteReacted(series, 0, 200, 100), true);
  const mirror = series.map(b => ({ ...b, low: 300 - b.high, high: 300 - b.low, close: 300 - b.close }));
  assert.equal(hasOteReacted(mirror, 0, 100, 200), true);
  assert.equal(findOteReturn(series, 0, 200, 100), undefined);
});

test('a fresh reclaimed wick can return after the first reaction, but a broken origin cannot', () => {
  const series = bars([[100, 101, 100], [162, 170, 165], [132, 148, 140], [188, 203, 190], [165, 174, 169]]);
  assert.equal(hasOteReacted(series, 0, 200, 100), true);
  assert.equal(findOteReturn(series, 0, 200, 100)?.hunt, true);
  series[3].close = 202;
  assert.equal(findOteReturn(series, 0, 200, 100), undefined);
});

test('4h chart retains its own breaks and the 30m analysis without projecting 30m labels', () => {
  const lower: Candle[] = JSON.parse(readFileSync(new URL('./fixtures/btc-hunt-bos-30m.json', import.meta.url), 'utf8'));
  const active = lower.filter((_, i) => i % 8 === 0);
  const ctx = buildMultiTimeframeContext({ '1M': [], '1w': [], '1d': [], '4h': active, '30m': lower, '15m': [], '5m': [] }, '4h', 'balanced');
  assert.ok(ctx.analyses['30m'].breaks.length > 0);
  assert.ok(ctx.overlayBreaks.length > 0);
  assert.ok(ctx.overlayBreaks.every(b => !b.isLowerTfOverlay && b.sourceTf === '4h'));
  assert.ok(ctx.overlayPendingTargets.every(b => !b.isLowerTfOverlay));
  assert.deepEqual(ctx.lowerTimeframes, []);
});
