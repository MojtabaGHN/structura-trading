import { test } from 'node:test';
import assert from 'node:assert/strict';
import { isSignalNotificationEligible } from './signal-notification-filter.mjs';

const good = { symbol: 'ETHUSDT', category: 'crypto', direction: 'bullish',
  confluence: { status: 'strong_ote', relation: 'same', pairSymbol: 'ETHBTC', pairDirection: 'bullish' } };
test('accepts only the matching aligned strong BTC witness', () => {
  assert.equal(isSignalNotificationEligible(good), true);
  for (const bad of [null, { ...good, symbol: 'BTCUSDT' }, { ...good, symbol: 'ETHBTC' },
    { ...good, category: 'forex' }, { ...good, direction: 'neutral' },
    { ...good, confluence: { ...good.confluence, pairSymbol: 'SOLBTC' } },
    { ...good, confluence: { ...good.confluence, pairDirection: 'bearish' } },
    { ...good, confluence: { ...good.confluence, relation: 'inverse' } },
    { ...good, confluence: { ...good.confluence, status: 'waiting_ote' } },
    { ...good, confluence: null }]) assert.equal(isSignalNotificationEligible(bad), false);
});
