import { test } from 'node:test';
import assert from 'node:assert/strict';
import { hasMultiWitness, totalWitnessStatus } from './market-confirmation.mjs';

const item = { symbol: 'ETHUSDT', category: 'crypto', direction: 'bullish', confluence: {
  status: 'strong_ote', relation: 'same', pairSymbol: 'ETHBTC', pairDirection: 'bullish',
  marketWitnesses: [{ symbol: 'BTCUSDT', status: 'aligned_ote', direction: 'bullish' },
    { symbol: 'TOTAL2', status: 'aligned_ote', direction: 'bullish' }] } };
test('requires the matching strong pair and BTC OTE in the same direction', () => {
  assert.equal(hasMultiWitness(item), true);
  for (const witness of [null, [], [{ symbol: 'BTCUSDT', status: 'waiting_ote', direction: 'bullish' }],
    [{ symbol: 'BTCUSDT', status: 'aligned_ote', direction: 'bearish' }],
    [{ symbol: 'TOTAL2', status: 'aligned_ote', direction: 'bullish' }]]) {
    assert.equal(hasMultiWitness({ ...item, confluence: { ...item.confluence, marketWitnesses: witness } }), false);
  }
  assert.equal(hasMultiWitness({ ...item, confluence: { ...item.confluence, pairDirection: 'bearish' } }), false);
  assert.equal(totalWitnessStatus(item, 'TOTAL2'), 'هم‌جهت در OTE');
  assert.equal(totalWitnessStatus(item, 'TOTAL3'), 'نامشخص');
});
