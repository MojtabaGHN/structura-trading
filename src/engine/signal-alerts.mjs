import { DatabaseSync } from 'node:sqlite';
import path from 'node:path';

export function isEligibleSignal(hit, now) {
  const base = hit.symbol?.endsWith('USDT') ? hit.symbol.slice(0, -4) : '';
  const witness = hit.confluence;
  return Boolean(base && base !== 'BTC' && hit.category === 'crypto' &&
    witness?.status === 'strong_ote' && witness.relation === 'same' &&
    witness.pairSymbol === `${base}BTC` && witness.pairDirection === hit.direction &&
    Number.isFinite(hit.detectedAt) && hit.detectedAt <= now);
}

export function createSignalAlertTracker(databasePath) {
  if (!databasePath || !path.isAbsolute(databasePath) || databasePath === ':memory:') {
    throw new Error('SIGNAL_ALERT_DB_PATH must be an absolute path on durable storage');
  }
  const db = new DatabaseSync(databasePath);
  db.exec('PRAGMA busy_timeout = 5000; CREATE TABLE IF NOT EXISTS signal_alert_claims (signal_id TEXT PRIMARY KEY, claimed_at INTEGER NOT NULL)');
  const claim = db.prepare('INSERT OR IGNORE INTO signal_alert_claims (signal_id, claimed_at) VALUES (?, ?)');
  let previous = null;
  let previousSuccess = new Set();
  let previousAt = null;
  return {
    candidates(hits, now, successfulPairs, maxGapMs) {
      const current = new Set(hits.map(hit => hit.dedupeKey));
      const successes = new Set(successfulPairs);
      const continuous = previous !== null && previousAt !== null && now >= previousAt &&
        Number.isFinite(maxGapMs) && maxGapMs > 0 && now - previousAt <= maxGapMs;
      const candidates = [];
      for (const hit of hits) {
        const primaryKey = `${hit.symbol}:${hit.timeframe}`;
        const witnessKey = `${hit.confluence?.pairSymbol}:${hit.timeframe}`;
        const pairObservedContinuously = continuous && previousSuccess.has(primaryKey) &&
          previousSuccess.has(witnessKey) && successes.has(primaryKey) && successes.has(witnessKey);
        if (!pairObservedContinuously || !isEligibleSignal(hit, now)) {
          claim.run(hit.dedupeKey, now);
        } else if (!previous.has(hit.dedupeKey)) {
          candidates.push(hit);
        }
      }
      previous = current;
      previousSuccess = successes;
      previousAt = now;
      return candidates;
    },
    claim(id, now) { return Number(claim.run(id, now).changes) === 1; },
    close() { db.close(); },
  };
}
