export function createCloudSync(projectURL, secretKey, request = fetch) {
  if (!projectURL && !secretKey) return null;
  const project = URL.parse(projectURL ?? '');
  if (!project || project.protocol !== 'https:' || !/^[a-z0-9]+\.supabase\.co$/.test(project.hostname) ||
      project.username || project.password || project.port || project.pathname !== '/' ||
      project.search || project.hash || !/^sb_secret_[A-Za-z0-9_-]+$/.test(secretKey ?? '')) {
    throw new Error('Supabase sync requires a project URL and a server secret key');
  }
  const endpoint = new URL('/rest/v1/rpc/sync_forward_trades', project);
  return {
    async sync(store) {
      const trades = store.pendingCloudTrades(project.origin, 100);
      if (!trades.length) return;
      const response = await request(endpoint, {
        method: 'POST',
        redirect: 'error',
        headers: { apikey: secretKey, 'Content-Type': 'application/json' },
        body: JSON.stringify({ trades: trades.map(trade => ({
          owner: trade.owner,
          signal_id: trade.signalId,
          snapshot: trade.snapshot,
          status: trade.status,
          cursor: trade.cursor,
          reason: trade.reason,
          outcome_candle: trade.outcomeCandle,
          updated_at: trade.updatedAt,
        })) }),
        signal: AbortSignal.timeout(10_000),
      });
      if (!response.ok) throw new Error(`Supabase write failed (HTTP ${response.status})`);
      store.markCloudTradesSynced(project.origin, trades);
    },
  };
}
