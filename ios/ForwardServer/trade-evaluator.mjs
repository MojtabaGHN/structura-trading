// A closed candle does not contain the order of its high and low.
// Times are Unix milliseconds; the candle interval is fixed at five minutes.
export const CANDLE_MS = 300_000;

export function evaluateClosedCandles(trade, candles, nowMs = Date.now()) {
  if (!trade || !Number.isFinite(trade.confirmedAt) || !Number.isFinite(trade.entryPrice) ||
      !Number.isFinite(trade.stopLoss) || !Number.isFinite(trade.takeProfit) ||
      !Number.isFinite(trade.confirmedAt / CANDLE_MS) ||
      !['bullish', 'bearish'].includes(trade.direction)) throw new Error('Invalid trade');
  const buy = trade.direction === 'bullish';
  if (!(buy ? trade.stopLoss < trade.entryPrice && trade.entryPrice < trade.takeProfit
             : trade.takeProfit < trade.entryPrice && trade.entryPrice < trade.stopLoss)) {
    throw new Error('Invalid trade levels');
  }
  const first = Math.floor(trade.confirmedAt / CANDLE_MS) * CANDLE_MS;
  let next = trade.nextCandleAt ?? first;
  if (!Number.isSafeInteger(next) || next < first || next % CANDLE_MS !== 0) throw new Error('Invalid cursor');
  const byTime = new Map();
  for (const candle of candles) {
    if (!Number.isSafeInteger(candle.time) || candle.time % CANDLE_MS !== 0 ||
        !Number.isFinite(candle.high) || !Number.isFinite(candle.low) ||
        candle.low <= 0 || candle.high < candle.low) throw new Error('Invalid candle');
    if (byTime.has(candle.time)) throw new Error('Duplicate candle');
    byTime.set(candle.time, candle);
  }
  while (next + CANDLE_MS <= nowMs) {
    const candle = byTime.get(next);
    if (!candle) return { status: 'unresolved', reason: 'missing_candle', nextCandleAt: next };
    const hitTarget = buy ? candle.high >= trade.takeProfit : candle.low <= trade.takeProfit;
    const hitStop = buy ? candle.low <= trade.stopLoss : candle.high >= trade.stopLoss;
    if (hitTarget || hitStop) {
      // The first bar includes prices from before confirmation; its extrema cannot prove a later hit.
      if (next === first && trade.confirmedAt > first) {
        return { status: 'unresolved', reason: 'confirmation_candle', nextCandleAt: next };
      }
      if (hitTarget && hitStop) return { status: 'unresolved', reason: 'both_levels', nextCandleAt: next };
      return { status: hitTarget ? 'target' : 'stop', candleAt: next, nextCandleAt: next + CANDLE_MS };
    }
    next += CANDLE_MS;
  }
  return { status: 'open', nextCandleAt: next };
}
