import { CANDLE_MS, evaluateClosedCandles } from './trade-evaluator.mjs';

const owner = 'private-journal';
const pageSize = 200;

/**
 * @param {{
 *   projectURL: string,
 *   secretKey: string,
 *   marketURL: string,
 *   sendPush?: ((job: {
 *     job_id: string, token: string, environment: string, signal_id: string,
 *     ticker: string, outcome: string, attempt: number
 *   }) => Promise<'sent' | 'invalid' | 'retry'>) | null,
 *   fetcher?: typeof fetch,
 *   now?: () => number
 * }} options
 */
export function createCloudJournal({ projectURL, secretKey, marketURL, sendPush = null, fetcher = fetch, now = Date.now }) {
  function json(payload, status = 200) {
    return Response.json(payload, { status, headers: { 'Cache-Control': 'no-store' } });
  }

  async function database(path, { method = 'GET', query = {}, body, prefer } = {}) {
    const url = new URL(`/rest/v1/${path}`, projectURL);
    url.search = new URLSearchParams(query).toString();
    const response = await fetcher(url, {
      method,
      headers: { apikey: secretKey, 'Content-Type': 'application/json', ...(prefer ? { Prefer: prefer } : {}) },
      body: body === undefined ? undefined : JSON.stringify(body),
      redirect: 'error',
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) throw new Error(`Journal database returned ${response.status}`);
    // PostgREST can return an empty body with either 201 or 204 for return=minimal.
    const text = await response.text();
    return text.trim() ? JSON.parse(text) : undefined;
  }

  async function registerDevice(request) {
    if (!sendPush) return json({ ok: false, error: 'Push notifications are not configured' }, 503);
    const device = await request.json().catch(() => null);
    if (typeof device?.token !== 'string' || !/^(?:[a-f0-9]{2}){1,512}$/.test(device.token) ||
        !['development', 'production'].includes(device.environment)) {
      return json({ ok: false, error: 'Invalid push device' }, 400);
    }
    await database('forward_push_devices', {
      method: 'POST', query: { on_conflict: 'owner,token,environment' }, prefer: 'resolution=merge-duplicates,return=minimal',
      body: { owner, token: device.token, environment: device.environment, active: true, registered_at: new Date(now()).toISOString() },
    });
    return json({ ok: true });
  }

  async function deliverPushJobs() {
    if (!sendPush) return;
    const jobs = await database('rpc/claim_forward_push', { method: 'POST', body: {} });
    await Promise.all(jobs.map(async job => {
      const result = await sendPush(job);
      await database('rpc/finish_forward_push', { method: 'POST', body: { job: job.job_id, attempt: job.attempt, result } });
    }));
  }

  function record(row) {
    return {
      signalId: row.signal_id, snapshot: row.snapshot, status: row.status,
      reason: row.reason, outcomeCandle: row.outcome_candle, updatedAt: row.updated_at,
    };
  }

  async function list() {
    const trades = [];
    let after;
    while (true) {
      const rows = await database('forward_trades', { query: {
        owner: `eq.${owner}`, order: 'signal_id.asc', limit: String(pageSize),
        ...(after === undefined ? {} : { signal_id: `gt.${after}` }),
      } });
      trades.push(...rows.map(record));
      if (rows.length < pageSize) return trades;
      after = rows.at(-1).signal_id;
    }
  }

  async function listAlerts() {
    const rows = await database('signal_market_alerts', { query: {
      select: 'stable_zone_id,initial_scan_ms,initial_snapshot,promoted_scan_ms,promoted_snapshot',
      order: 'initial_scan_ms.desc',
      limit: '100',
    } });
    if (!Array.isArray(rows)) return [];
    return rows.map(row => ({
      stableZoneId: row.stable_zone_id,
      initialScanMs: row.initial_scan_ms,
      promotedScanMs: row.promoted_scan_ms ?? null,
      snapshot: row.promoted_snapshot ?? row.initial_snapshot,
    }));
  }

  async function create(request) {
    const input = await request.json().catch(() => null);
    const time = now();
    if (!input || typeof input.signalId !== 'string' || !input.signalId.length || input.signalId.length > 512 ||
        typeof input.symbol !== 'string' || !/^[A-Z0-9._=-]{1,32}$/.test(input.symbol) ||
        !['ticker', 'timeframe', 'tfLabel', 'label'].every(key => typeof input[key] === 'string' && input[key].length <= 512) ||
        !Number.isFinite(input.originPivotPrice) || !Number.isFinite(input.rrRatio) || input.rrRatio <= 0 ||
        (input.priceReference != null && typeof input.priceReference !== 'string') ||
        (input.note != null && (typeof input.note !== 'string' || input.note.length > 4096))) {
      return json({ ok: false, error: 'Invalid trade' }, 400);
    }
    const { signalId, symbol, ticker, timeframe, tfLabel, label, direction, entryPrice, originPivotPrice,
      stopLoss, takeProfit, rrRatio, priceReference, note } = input;
    const snapshot = { signalId, symbol, ticker, timeframe, tfLabel, label, direction, entryPrice, originPivotPrice,
      stopLoss, takeProfit, rrRatio, priceReference, note, confirmedAt: time };
    const cursor = Math.floor(time / CANDLE_MS) * CANDLE_MS;
    try {
      evaluateClosedCandles({ ...snapshot, nextCandleAt: cursor }, [], time);
    } catch {
      return json({ ok: false, error: 'Invalid trade levels' }, 400);
    }
    // A second request for the same confirmation reads the original trade and preserves its plan and outcome.
    await database('forward_trades', {
      method: 'POST', query: { on_conflict: 'owner,signal_id' }, prefer: 'resolution=ignore-duplicates,return=minimal',
      body: { owner, signal_id: signalId, snapshot, status: 'open', cursor, updated_at: time },
    });
    const [row] = await database('forward_trades', { query: { owner: `eq.${owner}`, signal_id: `eq.${signalId}` } });
    if (!row) throw new Error('The journal could not read the saved confirmation');
    return json({ ok: true, trade: record(row) });
  }

  async function remove(request) {
    const input = await request.json().catch(() => null);
    if (typeof input?.signalId !== 'string' || !input.signalId.length || input.signalId.length > 512) {
      return json({ ok: false, error: 'Invalid signal ID' }, 400);
    }
    await database('forward_trades', {
      method: 'DELETE', query: { owner: `eq.${owner}`, signal_id: `eq.${input.signalId}` },
      prefer: 'return=minimal',
    });
    return json({ ok: true });
  }

  async function candlesFor(symbol, time) {
    const url = new URL('/api/klines', marketURL);
    url.search = new URLSearchParams({ symbol, interval: '5m', refresh: '1' }).toString();
    const response = await fetcher(url, { signal: AbortSignal.timeout(12_000) });
    if (!response.ok) throw new Error(`Market data returned ${response.status}`);
    const payload = await response.json();
    if (!Array.isArray(payload.candles)) throw new Error('Market data has no candles');
    return payload.candles.map(candle => ({
      time: candle.time * 1000, low: candle.low, high: candle.high,
    })).filter(candle => candle.time + CANDLE_MS <= time);
  }

  async function monitor() {
    const time = now();
    const active = await database('forward_trades', { query: {
      owner: `eq.${owner}`, status: 'eq.open', cursor: `lte.${time - CANDLE_MS}`,
      order: 'last_checked_at.asc.nullsfirst,signal_id.asc', limit: '100',
    } });
    const groups = new Map();
    for (const row of active) {
      const symbol = row.snapshot.symbol;
      if (!groups.has(symbol)) groups.set(symbol, []);
      groups.get(symbol).push(row);
    }
    let failures = 0;
    const symbols = [...groups.keys()];
    for (let start = 0; start < symbols.length; start += 10) {
      await Promise.all(symbols.slice(start, start + 10).map(async symbol => {
        const rows = groups.get(symbol);
        try {
          const candles = await candlesFor(symbol, time);
          const latest = Math.max(-Infinity, ...candles.map(candle => candle.time));
          if (time - (latest + CANDLE_MS) > 2 * CANDLE_MS) throw new Error('Market data is stale');
          for (const row of rows) {
            if (row.cursor > latest) continue;
            const result = evaluateClosedCandles({ ...row.snapshot, nextCandleAt: row.cursor },
              candles, Math.min(time, latest + CANDLE_MS));
            await database('forward_trades', {
              method: 'PATCH',
              query: { owner: `eq.${owner}`, signal_id: `eq.${row.signal_id}`, status: 'eq.open', cursor: `eq.${row.cursor}` },
              body: { status: result.status, cursor: result.nextCandleAt, reason: result.reason ?? null,
                outcome_candle: result.candleAt ?? null, updated_at: Math.max(time, row.updated_at + 1) },
            });
          }
        } catch {
          failures += 1;
          console.warn('Forward market check failed for', symbol);
        } finally {
          await Promise.all(rows.map(row => database('forward_trades', {
            method: 'PATCH',
            query: { owner: `eq.${owner}`, signal_id: `eq.${row.signal_id}`,
              or: `(last_checked_at.is.null,last_checked_at.lt.${time})` },
            body: { last_checked_at: time },
          })));
        }
      }));
    }
    return json({ ok: failures === 0, checked: active.length, failures }, failures ? 503 : 200);
  }

  return async request => {
    const path = new URL(request.url).pathname;
    const scheduled = path.endsWith('/monitor') && request.method === 'POST';
    const journal = path.endsWith('/api/forward/trades') && ['GET', 'POST', 'DELETE'].includes(request.method);
    const alerts = path.endsWith('/api/forward/alerts') && request.method === 'GET';
    const device = path.endsWith('/api/forward/push-device') && request.method === 'POST';
    if (!scheduled && !journal && !alerts && !device) return json({ ok: false, error: 'Not found' }, 404);
    const token = request.headers.get('Authorization')?.match(/^Bearer ([a-f0-9]{64})$/)?.[1];
    if (!token) return json({ ok: false, error: 'Unauthorized' }, 401);
    try {
      const allowed = await database('rpc/authorize_forward_request', {
        method: 'POST', body: { token, scheduled },
      });
      if (allowed !== true) return json({ ok: false, error: 'Unauthorized' }, 401);
      if (scheduled) {
        try {
          return await monitor();
        } finally {
          await deliverPushJobs();
        }
      }
      if (device) return await registerDevice(request);
      if (alerts) return json({ ok: true, alerts: await listAlerts() });
      if (request.method === 'DELETE') return await remove(request);
      if (request.method === 'POST') return await create(request);
      return json({ ok: true, trades: await list() });
    } catch (error) {
      console.error('Forward journal request failed:', error instanceof Error ? error.message : 'unknown failure');
      return json({ ok: false, error: 'Forward journal is unavailable' }, 503);
    }
  };
}
