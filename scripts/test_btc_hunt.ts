import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
import { analyzeMarketStructure } from '../src/engine/marketStructure.ts';
import type { Candle } from '../src/types/market.ts';

// Final 200 bars of the 1,500-bar BTCUSDT replay. Starting with only 150
// drops the earlier major structure and changes the tier of the swept high.
const bars: Candle[] = JSON.parse(readFileSync(new URL('./fixtures/btc-hunt-30m.json', import.meta.url), 'utf8'));
const analyze = (count: number) => analyzeMarketStructure(bars.slice(0, count), '30m', 'balanced');

test('BTC sweep keeps its original tier after the bearish major break', () => {
  const before = analyze(171);
  assert.equal(before.pendingMinorChoch?.level, 50299);
  assert.equal(before.pendingMajorChoch?.level, 48201.01);
  for (const count of [172, 198, 199, 200]) {
    const result = analyze(count);
    const hunts = result.breaks.filter(b => b.level === 50299 && !b.bodyConfirmed);
    assert.equal(hunts.length, 1);
    assert.equal(hunts[0].sweptLevel, 'CHoCH m');
    assert.equal(hunts[0].breakWick, 50419.29);
    assert.equal(hunts[0].breakClose, 50177.92);
    assert.equal(result.pendingMajorChoch?.level, count < 199 ? 48201.01 : 50419.29);
  }
});

test('bundled iPhone chart draws the same BTC sweep as the web engine', () => {
  const source = readFileSync(new URL('../ios/mobite x code app iphone/ChartHunts.js', import.meta.url), 'utf8');
  const actual = JSON.parse(runInNewContext(source + '\nchartHunts(bars, "30m")', { bars }));
  const expected = analyze(bars.length).breaks.filter(b => !b.bodyConfirmed && b.sweptLevel)
    .map(b => ({ start: b.pivotTime, end: b.breakTime, price: b.level, kind: b.sweptLevel }));
  assert.deepEqual(actual, expected);
});

test('a later BOS replaces its own sweep but preserves the deeper reclaimed low', () => {
  const history: Candle[] = JSON.parse(readFileSync(new URL('./fixtures/btc-hunt-bos-30m.json', import.meta.url), 'utf8'));
  const before = analyzeMarketStructure(history.slice(0, 600), '30m', 'balanced');
  assert.ok(before.breaks.some(b => b.level === 43675 && b.sweptLevel === 'BOS'));
  const after = analyzeMarketStructure(history, '30m', 'balanced');
  assert.deepEqual(after.breaks.filter(b => b.level === 43675).map(b => b.type), ['BOS']);
  assert.ok(after.breaks.some(b => b.level === 42540.02 && b.breakWick === 42507 && !b.bodyConfirmed));
});
