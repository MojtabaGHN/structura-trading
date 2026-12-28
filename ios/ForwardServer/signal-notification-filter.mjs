// A slow return after a verified origin sweep is independently actionable.
export function isHuntedReturn(item) {
  return item?.returnHunt === true && Number.isSafeInteger(item.returnTime) && item.returnTime > 0 &&
    Number.isFinite(item.impulsePower) && Number.isFinite(item.pullbackPower) &&
    item.impulsePower > item.pullbackPower && item.pullbackPower > 0;
}

export function isSignalNotificationEligible(item) {
  if (!item || typeof item.symbol !== 'string' || !item.symbol.endsWith('USDT')) return false;
  const base = item.symbol.slice(0, -4);
  if (base && item.category === 'crypto' && ['bullish', 'bearish'].includes(item.direction) &&
      isHuntedReturn(item)) return true;
  const witness = item.confluence;
  return Boolean(base && base !== 'BTC' && item.category === 'crypto' &&
    (item.direction === 'bullish' || item.direction === 'bearish') &&
    witness?.status === 'strong_ote' && witness.relation === 'same' &&
    witness.pairSymbol === `${base}BTC` && witness.pairDirection === item.direction);
}
