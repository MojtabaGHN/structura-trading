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

test('a hunted BTC return requires a slower approach and an explicit return time', () => {
  const item = { ...good, symbol: 'BTCUSDT', confluence: null, returnHunt: true,
    returnTime: 123, impulsePower: 2, pullbackPower: 1 };
  assert.equal(isSignalNotificationEligible(item), true);
  for (const patch of [{ returnTime: undefined }, { returnHunt: false }, { pullbackPower: 2 },
    { symbol: 'TAOBTC' }, { category: 'forex' }]) {
    assert.equal(isSignalNotificationEligible({ ...item, ...patch }), false);
  }
});
