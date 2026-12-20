import { DatabaseSync } from 'node:sqlite';
import { CANDLE_MS, evaluateClosedCandles } from './trade-evaluator.mjs';

// Requires a durable volume in production. The caller must authenticate owners.
export class TradeStore {
  constructor(databasePath) {
    if (!databasePath) throw new Error('A persistent database path is required');
    this.db = new DatabaseSync(databasePath);
    this.db.exec(`
      PRAGMA journal_mode = WAL;
      PRAGMA synchronous = FULL;
      CREATE TABLE IF NOT EXISTS trades (
        owner TEXT NOT NULL, signal_id TEXT NOT NULL, snapshot TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'open', cursor INTEGER NOT NULL,
        reason TEXT, outcome_candle INTEGER, updated_at INTEGER NOT NULL,
        PRIMARY KEY (owner, signal_id)
      );
      CREATE TABLE IF NOT EXISTS trade_notifications (
        owner TEXT NOT NULL, signal_id TEXT NOT NULL, event TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0, next_attempt_at INTEGER NOT NULL DEFAULT 0,
        sent_at INTEGER, last_error TEXT,
        PRIMARY KEY (owner, signal_id, event)
      );
      CREATE TABLE IF NOT EXISTS trade_cloud_sync (
        project TEXT NOT NULL, owner TEXT NOT NULL, signal_id TEXT NOT NULL, revision INTEGER NOT NULL,
        PRIMARY KEY (project, owner, signal_id)
      );
    `);
  }

  create(owner, trade) {
    if (typeof owner !== 'string' || owner.length < 1 || owner.length > 128 ||
        typeof trade?.signalId !== 'string' || trade.signalId.length < 1 || trade.signalId.length > 512 ||
        typeof trade.symbol !== 'string' || !/^[A-Z0-9._=-]{1,32}$/.test(trade.symbol)) {
      throw new Error('Invalid trade identity');
    }
    if (!Number.isSafeInteger(trade.confirmedAt) || trade.confirmedAt > Date.now() + 60_000 ||
        !Number.isFinite(trade.rrRatio) || trade.rrRatio <= 0) throw new Error('Invalid trade data');
    const first = Math.floor(trade.confirmedAt / CANDLE_MS) * CANDLE_MS;
    // Validate levels using the same evaluator without consuming any candle.
    evaluateClosedCandles({ ...trade, nextCandleAt: first }, [], trade.confirmedAt);
    // Object key order can differ between retries from different clients.
    const snapshot = JSON.stringify(trade, Object.keys(trade).sort());
    const result = this.db.prepare(`INSERT OR IGNORE INTO trades
      (owner, signal_id, snapshot, cursor, updated_at) VALUES (?, ?, ?, ?, ?)`)
      .run(owner, trade.signalId, snapshot, first, Date.now());
    const existing = this.get(owner, trade.signalId);
    if (!result.changes && JSON.stringify(existing.snapshot, Object.keys(existing.snapshot).sort()) !== snapshot) {
      throw new Error('A different snapshot already exists for this signal');
    }
    return existing;
  }

  get(owner, signalId) {
    const row = this.db.prepare('SELECT * FROM trades WHERE owner = ? AND signal_id = ?').get(owner, signalId);
    return row && this.parse(row);
  }

  list(owner) {
    return this.db.prepare('SELECT * FROM trades WHERE owner = ? ORDER BY updated_at DESC').all(owner).map(row => this.parse(row));
  }

  openTrades() {
    return this.db.prepare("SELECT * FROM trades WHERE status = 'open'").all().map(row => this.parse(row));
  }

  pendingCloudTrades(project, limit) {
    return this.db.prepare(`SELECT t.* FROM trades t
      LEFT JOIN trade_cloud_sync s ON s.project = ? AND s.owner = t.owner AND s.signal_id = t.signal_id
      WHERE s.revision IS NULL OR s.revision < t.updated_at
      ORDER BY t.updated_at, t.owner, t.signal_id LIMIT ?`)
      .all(project, limit).map(row => this.parse(row));
  }

  markCloudTradesSynced(project, trades) {
    const mark = this.db.prepare(`INSERT INTO trade_cloud_sync (project, owner, signal_id, revision)
      VALUES (?, ?, ?, ?) ON CONFLICT (project, owner, signal_id)
      DO UPDATE SET revision = MAX(revision, excluded.revision)`);
    this.db.exec('BEGIN IMMEDIATE');
    try {
      for (const trade of trades) mark.run(project, trade.owner, trade.signalId, trade.updatedAt);
      this.db.exec('COMMIT');
    } catch (error) {
      this.db.exec('ROLLBACK');
      throw error;
    }
  }

  apply(owner, signalId, candles, nowMs = Date.now()) {
    const current = this.get(owner, signalId);
    if (!current) throw new Error('Trade not found');
    if (current.status !== 'open') return current;
    const result = evaluateClosedCandles({ ...current.snapshot, nextCandleAt: current.cursor }, candles, nowMs);
    // Compare the cursor and status so duplicate or overlapping workers cannot overwrite an outcome.
    this.db.exec('BEGIN IMMEDIATE');
    try {
      const update = this.db.prepare(`UPDATE trades SET status = ?, cursor = ?, reason = ?, outcome_candle = ?, updated_at = MAX(updated_at + 1, ?)
        WHERE owner = ? AND signal_id = ? AND status = 'open' AND cursor = ?`)
        .run(result.status, result.nextCandleAt, result.reason ?? null, result.candleAt ?? null,
             Date.now(), owner, signalId, current.cursor);
      if (update.changes && ['target', 'stop', 'unresolved'].includes(result.status)) {
        this.db.prepare(`INSERT OR IGNORE INTO trade_notifications (owner, signal_id, event)
          VALUES (?, ?, ?)`).run(owner, signalId, result.status);
      }
      this.db.exec('COMMIT');
    } catch (error) {
      this.db.exec('ROLLBACK');
      throw error;
    }
    return this.get(owner, signalId);
  }

  dueNotifications(nowMs = Date.now(), limit = 20) {
    return this.db.prepare(`SELECT n.owner, n.signal_id, n.event, n.attempts, t.snapshot, t.reason
      FROM trade_notifications n JOIN trades t ON t.owner = n.owner AND t.signal_id = n.signal_id
      WHERE n.sent_at IS NULL AND n.next_attempt_at <= ? ORDER BY n.next_attempt_at LIMIT ?`)
      .all(nowMs, limit).map(row => ({ owner: row.owner, signalId: row.signal_id, event: row.event,
        attempts: row.attempts, snapshot: JSON.parse(row.snapshot), reason: row.reason }));
  }

  pendingNotificationCount(owner) {
    return this.db.prepare('SELECT COUNT(*) AS count FROM trade_notifications WHERE owner = ? AND sent_at IS NULL')
      .get(owner).count;
  }

  finishNotification(item, result, nowMs = Date.now()) {
    if (result.ok) {
      this.db.prepare(`UPDATE trade_notifications SET sent_at = ?, last_error = NULL
        WHERE owner = ? AND signal_id = ? AND event = ? AND sent_at IS NULL`)
        .run(nowMs, item.owner, item.signalId, item.event);
    } else {
      const attempts = item.attempts + 1;
      const delay = Math.min(3_600_000, 30_000 * 2 ** Math.min(attempts - 1, 7));
      this.db.prepare(`UPDATE trade_notifications SET attempts = ?, next_attempt_at = ?, last_error = ?
        WHERE owner = ? AND signal_id = ? AND event = ? AND sent_at IS NULL`)
        .run(attempts, nowMs + delay, String(result.error ?? 'Notification unavailable').slice(0, 200),
             item.owner, item.signalId, item.event);
    }
  }

  parse(row) {
    return { owner: row.owner, signalId: row.signal_id, snapshot: JSON.parse(row.snapshot),
      status: row.status, cursor: row.cursor, reason: row.reason,
      outcomeCandle: row.outcome_candle, updatedAt: row.updated_at };
  }

  close() { this.db.close(); }
}
