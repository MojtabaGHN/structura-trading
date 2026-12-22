/** Only dollar-quoted altcoins with a matching, same-direction BTC witness qualify. */
export function isSignalNotificationEligible(item) {
  if (!item || typeof item.symbol !== 'string' || !item.symbol.endsWith('USDT')) return false;
  const base = item.symbol.slice(0, -4);
  const witness = item.confluence;
  return Boolean(base && base !== 'BTC' && item.category === 'crypto' &&
    (item.direction === 'bullish' || item.direction === 'bearish') &&
    witness?.status === 'strong_ote' && witness.relation === 'same' &&
    witness.pairSymbol === `${base}BTC` && witness.pairDirection === item.direction);
}
