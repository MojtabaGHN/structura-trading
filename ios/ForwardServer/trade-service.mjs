import { timingSafeEqual } from 'node:crypto';
import { isAbsolute } from 'node:path';
import { TradeStore } from './trade-store.mjs';
import { CANDLE_MS } from './trade-evaluator.mjs';
import { createCloudSync } from './trade-cloud-sync.mjs';

// Only enable after configuring a private bearer token and a durable database path.
export function mountTradeService(app, { token, databasePath, port, validSymbol, notify, notificationReady, pollMs = 30_000,
  supabaseURL = process.env.FORWARD_SUPABASE_URL, supabaseSecretKey = process.env.FORWARD_SUPABASE_SECRET_KEY }) {
  if (typeof token !== 'string' || token.length < 32 || !databasePath || !isAbsolute(databasePath)) {
    throw new Error('Forward testing requires a 32+ character token and an absolute durable database path');
  }
  const expected = Buffer.from(`Bearer ${token}`);
  const cloud = createCloudSync(supabaseURL, supabaseSecretKey);
  const store = new TradeStore(databasePath);
  const authorize = (req, res, next) => {
    const actual = Buffer.from(req.headers.authorization ?? '');
    if (actual.length !== expected.length || !timingSafeEqual(actual, expected)) {
      res.status(401).json({ ok: false, error: 'Unauthorized' });
      return;
    }
    next();
  };
  // One shared token represents one private journal, not a multi-user account system.
  const owner = 'private-journal';
  app.get('/api/forward/trades', authorize, (_req, res) => {
    res.setHeader('Cache-Control', 'no-store');
    res.json({ ok: true, trades: store.list(owner), delivery: {
      configured: typeof notificationReady === 'function' && notificationReady(),
      pending: store.pendingNotificationCount(owner),
    } });
  });
  app.post('/api/forward/trades', authorize, (req, res) => {
    try {
      if (!validSymbol(req.body?.symbol)) throw new Error('Unsupported symbol');
      const trade = store.create(owner, req.body);
      res.status(200).json({ ok: true, trade });
    } catch (error) {
      res.status(400).json({ ok: false, error: error instanceof Error ? error.message : 'Invalid trade' });
    }
  });

  async function checkOnce(nowMs = Date.now()) {
    const active = store.openTrades();
    const symbols = [...new Set(active.map(item => item.snapshot.symbol))];
    for (const symbol of symbols) {
      try {
        const url = new URL(`http://127.0.0.1:${port}/api/klines`);
        url.searchParams.set('symbol', symbol);
        url.searchParams.set('interval', '5m');
        url.searchParams.set('refresh', '1');
        const response = await fetch(url, { signal: AbortSignal.timeout(20_000) });
        if (!response.ok) continue;
        const payload = await response.json();
        if (!Array.isArray(payload.candles)) continue;
        const candles = payload.candles.map(c => ({ time: c.time * 1000, low: c.low, high: c.high }));
        const latestClosed = Math.max(-Infinity, ...candles.filter(c => c.time + CANDLE_MS <= nowMs).map(c => c.time));
        // A delayed upstream candle should be retried, not mistaken for a permanent gap.
        if (nowMs - (latestClosed + CANDLE_MS) > 2 * CANDLE_MS) continue;
        for (const trade of active.filter(item => item.snapshot.symbol === symbol)) {
          // A lagging feed must be retried rather than treated as missing history.
          if (trade.cursor > latestClosed) continue;
          store.apply(trade.owner, trade.signalId, candles, Math.min(nowMs, latestClosed + CANDLE_MS));
        }
      } catch (error) {
        console.warn('Forward price refresh failed:', error instanceof Error ? error.message : 'unknown error');
      }
    }
    if (typeof notify === 'function' && (typeof notificationReady !== 'function' || notificationReady())) {
      for (const item of store.dueNotifications(nowMs)) {
        try {
          const result = await notify(item);
          store.finishNotification(item, result, nowMs);
        } catch {
          store.finishNotification(item, { ok: false, error: 'Notification failed' }, nowMs);
        }
      }
    }
  }

  let stopped = false;
  let timer;
  async function loop() {
    if (stopped) return;
    try {
      const tasks = [checkOnce()];
      if (cloud) tasks.push(cloud.sync(store));
      const [monitoring, syncing] = await Promise.allSettled(tasks);
      if (monitoring.status === 'rejected') console.warn('Forward worker encountered an error; it will retry.');
      if (syncing?.status === 'rejected') console.warn('Supabase forward sync failed; pending trades will be retried.');
    }
    finally { if (!stopped) timer = setTimeout(loop, pollMs); }
  }
  void loop();
  return { store, checkOnce, stop: () => { stopped = true; clearTimeout(timer); } };
}
