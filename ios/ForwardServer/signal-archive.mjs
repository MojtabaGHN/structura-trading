const strategies = {
  'CHoCH:major': 'ote_choch_major', 'CHoCH:sub': 'ote_choch_minor',
  'BOS:major': 'ote_bos_major', 'BOS:sub': 'ote_bos_internal',
};

export function observation(item) {
  const strategy = strategies[`${item.kind}:${item.scope}`];
  if (!strategy || item.strategy?.id !== strategy || typeof item.strategy?.version !== 'string' ||
      !item.stableZoneId || !item.signalId || !item.symbol || !item.timeframe ||
      !['bullish', 'bearish'].includes(item.direction) || !Number.isSafeInteger(item.detectedAtMs)) {
    throw new Error('Invalid signal classification or identity');
  }
  return { stable_zone_id: item.stableZoneId, signal_id: item.signalId, symbol: item.symbol,
    timeframe: item.timeframe, direction: item.direction, kind: item.kind, scope: item.scope,
    strategy_id: strategy, classification_version: item.strategy.version,
    candle_open_ms: item.detectedAtMs, snapshot: item };
}

// This is called only from a trusted worker; credentials never come from the feed.
export async function archiveSignals({ marketURL, projectURL, secretKey, fetcher = fetch }) {
  const feed = await fetcher(new URL('/api/v1/signals/feed?refresh=1', marketURL), {
    signal: AbortSignal.timeout(120_000), redirect: 'error',
  });
  if (!feed.ok) throw new Error(`Signal feed returned ${feed.status}`);
  const payload = await feed.json();
  if (payload.ok !== true || !Array.isArray(payload.items) ||
      payload.items.length !== payload.totalActiveCount || !Number.isFinite(payload.lastScanAtMs)) {
    throw new Error('Signal feed is incomplete');
  }
  const rows = payload.items.map(observation);
  if (rows.length === 0) return 0;
  const url = new URL('/rest/v1/signal_observations?on_conflict=stable_zone_id', projectURL);
  const result = await fetcher(url, { method: 'POST', redirect: 'error', signal: AbortSignal.timeout(30_000),
    headers: { apikey: secretKey, 'Content-Type': 'application/json',
      Prefer: 'resolution=ignore-duplicates,return=minimal' }, body: JSON.stringify(rows) });
  if (!result.ok) throw new Error(`Signal archive returned ${result.status}`);
  return rows.length;
}
