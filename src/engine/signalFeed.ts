import crypto from 'node:crypto';
import type {
  OteLabel,
  OteMarketScope,
  OtePairConfluence,
  OtePowerComparison,
  OteScanHit,
  SensitivityMode,
  TimeframeId,
} from '../types/market.ts';
import { formatPrice } from './marketStructure.ts';
import {
  type AnalysisTrendlineBreak,
  buildStableZoneId,
  METADATA_TIMESTAMP_UNIT,
  parseStableZoneId,
  TIMESTAMP_UNIT,
} from './signalAnalysis.ts';
import {
  buildSignalReasonInfo,
  buildSignalStrategyInfo,
  type SignalReasonInfo,
  type SignalStrategyInfo,
} from './signalStrategy.ts';
import { SYMBOL_MAP } from './symbolCatalog.ts';

export const SIGNAL_FEED_SCHEMA_VERSION = '1.0' as const;

export type FeedDecisionStatus = 'pending' | 'confirm' | 'reject';
export type FeedDecisionSource = 'telegram' | 'ios' | 'web' | 'api';

export interface SignalConfirmationState {
  status: 'pending' | 'confirmed' | 'rejected';
  decision: FeedDecisionStatus;
  decidedAtMs: number | null;
  note: string | null;
  source: FeedDecisionSource | null;
  hasFrozenSnapshot: boolean;
}

export interface SignalJournalState {
  registered: boolean;
  status: 'not_registered' | 'registered';
  registeredAtMs: number | null;
  journalEntryId: string | null;
  note: string | null;
}

export interface SignalTelegramState {
  sent: boolean;
  status: 'not_sent' | 'sent' | 'failed';
  sentAtMs: number | null;
  lastError: string | null;
  notifiedLevel: 0 | 1 | 2 | 3;
}

export interface PersistedSignalState {
  stableZoneId: string;
  signalId: string;
  decision: FeedDecisionStatus;
  decidedAtMs: number | null;
  decisionNote: string | null;
  decisionSource: FeedDecisionSource | null;
  journal: SignalJournalState;
  telegram: SignalTelegramState;
  updatedAtMs: number;
}

export interface FeedSignalItem {
  orderIndex: number;
  globalOrderIndex: number;
  id: string;
  signalId: string;
  stableZoneId: string;
  dedupeKey: string;
  symbol: string;
  ticker: string;
  faName: string;
  category: OteScanHit['category'];
  timeframe: TimeframeId;
  tfLabel: string;
  precision: number;
  minMove: number;
  kind: 'BOS' | 'CHoCH';
  scope: 'major' | 'sub';
  label: OteLabel;
  bosNumber?: number;
  hasOriginLiquiditySweep?: boolean;
  returnTime?: number;
  returnHunt?: boolean;
  originHunt?: OteScanHit['originHunt'];
  originSweepPrice?: number;
  trendlineBreak?: AnalysisTrendlineBreak | null;
  strategy: SignalStrategyInfo;
  signalReason: SignalReasonInfo;
  direction: 'bullish' | 'bearish';
  price: number;
  priceFormatted: string;
  waveStartTime: number | null; // Unix seconds (matches /api/klines)
  waveEndTime: number | null; // Unix seconds (matches /api/klines)
  waveStartPrice: number;
  waveEndPrice: number;
  fib618: number;
  fib705: number;
  fib786: number;
  zoneLow: number;
  zoneHigh: number;
  retracementPct: number;
  touchType: 'inside' | 'wick';
  touchLevel: 1 | 2 | 3;
  touchLevelLabel: string;
  impulsePower: number | null;
  pullbackPower: number | null;
  powerRatio: number | null;
  grade: OtePowerComparison['grade'] | null;
  score: number | null;
  comparison: OtePowerComparison | null;
  confluence: OtePairConfluence | null;
  detectedAtMs: number;
  detectedAt: number;
  // Backward-compatible top-level decision fields
  decision: FeedDecisionStatus;
  decidedAt: number | null;
  decisionNote: string | null;
  decisionSource: FeedDecisionSource | null;
  notifiedTelegram: boolean;
  hasConfirmedSnapshot: boolean;
  // Explicitly separated status blocks (confirmation vs journal vs telegram)
  confirmation: SignalConfirmationState;
  journal: SignalJournalState;
  telegram: SignalTelegramState;
  // Direct URLs for chart candles, analysis geometry, PNG, decision & journal
  klinesUrl: string;
  analysisUrl: string;
  chartImageUrl: string;
  chartWideImageUrl: string;
  decisionUrl: string;
  journalUrl: string;
}

export interface FeedScannerFilters {
  marketScope: OteMarketScope;
  timeframes: TimeframeId[];
  includeBos: boolean;
  includeChoch: boolean;
  sensitivity: SensitivityMode;
  impulseGreaterThanPullback: true;
}

export interface FeedQueryFilters {
  decision: 'all' | FeedDecisionStatus;
  timeframe: 'all' | TimeframeId;
  direction: 'all' | 'bullish' | 'bearish';
  kind: 'all' | 'BOS' | 'CHoCH';
  confluence: 'all' | 'strong_ote';
  journal: 'all' | 'registered' | 'unregistered';
  category: 'all' | OteScanHit['category'];
}

export interface FeedStatusCounts {
  all: number;
  pending: number;
  confirm: number;
  reject: number;
  journalRegistered: number;
  telegramSent: number;
}

export interface FeedScanCoverage {
  scanAtMs: number | null;
  successfulPairs: string[];
}

export interface AtomicSignalFeedSnapshot {
  snapshotVersion: number;
  contentHash: string;
  etag: string;
  updatedAtMs: number;
  lastScanAtMs: number | null;
  lastScanDurationMs: number | null;
  scannedPairs: number;
  successfulPairs: readonly string[];
  scanSequence: number;
  scannerFilters: FeedScannerFilters;
  items: readonly FeedSignalItem[];
  statusCounts: FeedStatusCounts;
}

export interface SignalFeedResponse {
  ok: true;
  schemaVersion: typeof SIGNAL_FEED_SCHEMA_VERSION;
  timestampUnit: typeof TIMESTAMP_UNIT;
  metadataTimestampUnit: typeof METADATA_TIMESTAMP_UNIT;
  snapshotVersion: number;
  contentHash: string;
  etag: string;
  notModified: boolean;
  updatedAtMs: number;
  lastScanAtMs: number | null;
  lastScanDurationMs: number | null;
  scannedPairs: number;
  scanCoverage: FeedScanCoverage;
  isScanning: boolean;
  telegramConfigured: boolean;
  isEmpty: boolean;
  count: number;
  totalActiveCount: number;
  statusCounts: FeedStatusCounts;
  filters: {
    query: FeedQueryFilters;
    scanner: FeedScannerFilters;
  };
  items?: FeedSignalItem[];
}

export type StateMutationResult =
  | {
      ok: true;
      snapshotVersion: number;
      contentHash: string;
      state: PersistedSignalState;
      item: FeedSignalItem | null;
    }
  | {
      ok: false;
      statusCode: 400 | 404 | 409;
      code:
        | 'INVALID_INPUT'
        | 'SIGNAL_NOT_FOUND'
        | 'JOURNAL_REGISTERED_CANNOT_REJECT'
        | 'REJECTED_SIGNAL_CANNOT_REGISTER_JOURNAL';
      error: string;
      state?: PersistedSignalState;
    };

export const DEFAULT_FEED_QUERY_FILTERS: FeedQueryFilters = {
  decision: 'all',
  timeframe: 'all',
  direction: 'all',
  kind: 'all',
  confluence: 'all',
  journal: 'all',
  category: 'all',
};

const TOUCH_LEVEL_FALLBACK_FA: Record<1 | 2 | 3, string> = {
  1: 'سطح ۱ · 0.618 (ورود OTE)',
  2: 'سطح ۲ · 0.705 (وسط OTE)',
  3: 'سطح ۳ · 0.786 (انتهای OTE)',
};

/**
 * Canonical deterministic signal ID for a zone across all scans and endpoints.
 * Depends strictly on immutable zone coordinates — NEVER on touchLevel or wall-clock time.
 */
export function buildCanonicalSignalId(
  symbol: string,
  timeframe: TimeframeId,
  scope: 'major' | 'sub',
  kind: 'BOS' | 'CHoCH',
  direction: 'bullish' | 'bearish',
  startTime: number,
  endTime: number
): string {
  return `${symbol}-${timeframe}-${scope}-${kind}-${direction}-${startTime}-${endTime}`;
}

export function normalizeFeedQueryFilters(raw: Record<string, unknown>): FeedQueryFilters {
  const decisionRaw = String(raw.decision ?? raw.status ?? 'all').trim().toLowerCase();
  const decision: FeedQueryFilters['decision'] =
    decisionRaw === 'pending' || decisionRaw === 'confirm' || decisionRaw === 'reject'
      ? decisionRaw
      : 'all';

  const tfRaw = String(raw.timeframe ?? raw.tf ?? 'all').trim().toLowerCase();
  const timeframe: FeedQueryFilters['timeframe'] =
    tfRaw === '5m' || tfRaw === '15m' || tfRaw === '30m' || tfRaw === '4h' || tfRaw === '1d'
      ? tfRaw
      : 'all';

  const dirRaw = String(raw.direction ?? 'all').trim().toLowerCase();
  const direction: FeedQueryFilters['direction'] =
    dirRaw === 'bullish' || dirRaw === 'bearish' ? dirRaw : 'all';

  const kindRaw = String(raw.kind ?? 'all').trim().toUpperCase();
  const kind: FeedQueryFilters['kind'] =
    kindRaw === 'BOS' ? 'BOS' : kindRaw === 'CHOCH' ? 'CHoCH' : 'all';

  const confRaw = String(raw.confluence ?? 'all').trim().toLowerCase();
  const confluence: FeedQueryFilters['confluence'] =
    confRaw === 'strong_ote' || confRaw === 'strong' ? 'strong_ote' : 'all';

  const journalRaw = String(raw.journal ?? 'all').trim().toLowerCase();
  const journal: FeedQueryFilters['journal'] =
    journalRaw === 'registered' || journalRaw === 'unregistered' ? journalRaw : 'all';

  const catRaw = String(raw.category ?? 'all').trim().toLowerCase();
  const category: FeedQueryFilters['category'] =
    catRaw === 'crypto' ||
    catRaw === 'crypto_btc' ||
    catRaw === 'crypto_irr' ||
    catRaw === 'stocks' ||
    catRaw === 'forex' ||
    catRaw === 'indices' ||
    catRaw === 'iran_stocks'
      ? catRaw
      : 'all';

  return { decision, timeframe, direction, kind, confluence, journal, category };
}

export function sortHitsCanonically(hits: OteScanHit[]): OteScanHit[] {
  return [...hits].sort((a, b) => {
    if (!!a.returnHunt !== !!b.returnHunt) return a.returnHunt ? -1 : 1;
    if (b.detectedAt !== a.detectedAt) return b.detectedAt - a.detectedAt;
    const confA = a.confluence?.status === 'strong_ote' ? 1 : 0;
    const confB = b.confluence?.status === 'strong_ote' ? 1 : 0;
    if (confB !== confA) return confB - confA;
    const scoreA = a.comparison?.score ?? 0;
    const scoreB = b.comparison?.score ?? 0;
    if (scoreB !== scoreA) return scoreB - scoreA;
    if (a.touchType !== b.touchType) return a.touchType === 'inside' ? -1 : 1;
    const distDiff = Math.abs(a.retracementPct - 70.5) - Math.abs(b.retracementPct - 70.5);
    if (Math.abs(distDiff) > 1e-6) return distDiff;
    return a.dedupeKey.localeCompare(b.dedupeKey);
  });
}

function createDefaultState(stableZoneId: string, signalId: string, nowMs: number): PersistedSignalState {
  return {
    stableZoneId,
    signalId,
    decision: 'pending',
    decidedAtMs: null,
    decisionNote: null,
    decisionSource: null,
    journal: {
      registered: false,
      status: 'not_registered',
      registeredAtMs: null,
      journalEntryId: null,
      note: null,
    },
    telegram: {
      sent: false,
      status: 'not_sent',
      sentAtMs: null,
      lastError: null,
      notifiedLevel: 0,
    },
    updatedAtMs: nowMs,
  };
}

function computeStatusCounts(items: readonly FeedSignalItem[]): FeedStatusCounts {
  let pending = 0;
  let confirm = 0;
  let reject = 0;
  let journalRegistered = 0;
  let telegramSent = 0;
  for (const item of items) {
    if (item.decision === 'confirm') confirm++;
    else if (item.decision === 'reject') reject++;
    else pending++;
    if (item.journal.registered) journalRegistered++;
    if (item.telegram.sent) telegramSent++;
  }
  return {
    all: items.length,
    pending,
    confirm,
    reject,
    journalRegistered,
    telegramSent,
  };
}

function computeSnapshotContentHash(
  items: readonly FeedSignalItem[],
  scannerFilters: FeedScannerFilters
): string {
  const canonicalPayload = {
    scannerFilters,
    items: items.map((i) => ({
      id: i.id,
      stableZoneId: i.stableZoneId,
      orderIndex: i.orderIndex,
      bosNumber: i.bosNumber ?? null,
      hasOriginLiquiditySweep: i.hasOriginLiquiditySweep ?? null,
      returnTime: i.returnTime,
      returnHunt: i.returnHunt,
      originHunt: i.originHunt ?? null,
      originSweepPrice: i.originSweepPrice ?? null,
      price: i.price,
      retracementPct: i.retracementPct,
      touchLevel: i.touchLevel,
      detectedAtMs: i.detectedAtMs,
      decision: i.decision,
      decidedAt: i.decidedAt,
      decisionNote: i.decisionNote,
      journalRegistered: i.journal.registered,
      journalEntryId: i.journal.journalEntryId,
      telegramStatus: i.telegram.status,
      telegramSent: i.telegram.sent,
      telegramError: i.telegram.lastError,
      hasConfirmedSnapshot: i.hasConfirmedSnapshot,
      pairHunt: i.confluence?.pairHunt,
      confluenceStatus: i.confluence?.status ?? null,
      confluencePairDirection: i.confluence?.pairDirection ?? null,
      confluenceMarketWitnesses: (i.confluence?.marketWitnesses ?? []).map((w) => ({
        symbol: w.symbol,
        status: w.status,
        direction: w.direction ?? null,
      })),
    })),
  };
  return crypto
    .createHash('sha256')
    .update(JSON.stringify(canonicalPayload))
    .digest('hex')
    .slice(0, 16);
}

/**
 * Single-source-of-truth atomic store for the Structura signal feed (shared by Web & iOS).
 * Every scan commit or state change builds a complete immutable snapshot and swaps it atomically
 * with a monotonically increasing `snapshotVersion`.
 */
export class SignalFeedStore {
  private currentSnapshot: AtomicSignalFeedSnapshot;
  private rawActiveHits: OteScanHit[] = [];
  private stateByZoneId = new Map<string, PersistedSignalState>();
  private zoneIdBySignalId = new Map<string, string>();
  private latestScanSequence = 0;
  private hasConfirmedSnapshotFn: (signalId: string, stableZoneId: string) => boolean;
  private notifiedLevelFn: (stableZoneId: string) => number;
  private onPersistState?: (states: PersistedSignalState[]) => void;

  constructor(opts?: {
    initialScannerFilters?: FeedScannerFilters;
    hasConfirmedSnapshotFn?: (signalId: string, stableZoneId: string) => boolean;
    notifiedLevelFn?: (stableZoneId: string) => number;
    onPersistState?: (states: PersistedSignalState[]) => void;
  }) {
    this.hasConfirmedSnapshotFn = opts?.hasConfirmedSnapshotFn ?? (() => false);
    this.notifiedLevelFn = opts?.notifiedLevelFn ?? (() => 0);
    this.onPersistState = opts?.onPersistState;

    const initialScannerFilters: FeedScannerFilters = opts?.initialScannerFilters ?? {
      marketScope: 'all',
      timeframes: ['1d', '4h', '30m', '15m', '5m'],
      includeBos: true,
      includeChoch: true,
      sensitivity: 'balanced',
      impulseGreaterThanPullback: true,
    };

    const contentHash = computeSnapshotContentHash([], initialScannerFilters);
    this.currentSnapshot = Object.freeze({
      snapshotVersion: 1,
      contentHash,
      etag: `"v1-${contentHash}"`,
      updatedAtMs: Date.now(),
      lastScanAtMs: null,
      lastScanDurationMs: null,
      scannedPairs: 0,
      successfulPairs: Object.freeze([]),
      scanSequence: 0,
      scannerFilters: { ...initialScannerFilters, timeframes: [...initialScannerFilters.timeframes] },
      items: Object.freeze([]),
      statusCounts: computeStatusCounts([]),
    });
  }

  public getSnapshot(): AtomicSignalFeedSnapshot {
    return this.currentSnapshot;
  }

  public getSnapshotVersion(): number {
    return this.currentSnapshot.snapshotVersion;
  }

  public loadPersistedStates(records: unknown): void {
    if (!Array.isArray(records)) return;
    for (const raw of records) {
      if (!raw || typeof raw !== 'object') continue;
      const r = raw as Record<string, unknown>;
      if (typeof r.stableZoneId !== 'string' || !r.stableZoneId) continue;
      const stableZoneId = r.stableZoneId;
      const signalId =
        typeof r.signalId === 'string' && r.signalId
          ? r.signalId
          : stableZoneId.replace(/:/g, '-');
      const decision: FeedDecisionStatus =
        r.decision === 'confirm' || r.decision === 'reject' || r.decision === 'pending'
          ? r.decision
          : 'pending';

      const jRaw = (r.journal && typeof r.journal === 'object'
        ? (r.journal as Record<string, unknown>)
        : {}) as Record<string, unknown>;
      const journalRegistered = jRaw.registered === true;

      // Enforce invariant even on loaded persisted state: journal-registered signal cannot be rejected
      const safeDecision: FeedDecisionStatus =
        journalRegistered && decision === 'reject' ? 'confirm' : decision;

      const tRaw = (r.telegram && typeof r.telegram === 'object'
        ? (r.telegram as Record<string, unknown>)
        : {}) as Record<string, unknown>;
      const tSent = tRaw.sent === true;
      const tStatus: SignalTelegramState['status'] =
        tRaw.status === 'sent' || tRaw.status === 'failed' || tRaw.status === 'not_sent'
          ? tRaw.status
          : tSent
            ? 'sent'
            : 'not_sent';
      const tLevelRaw = Number(tRaw.notifiedLevel ?? 0);
      const notifiedLevel: 0 | 1 | 2 | 3 =
        tLevelRaw === 3 ? 3 : tLevelRaw === 2 ? 2 : tLevelRaw === 1 ? 1 : 0;

      const state: PersistedSignalState = {
        stableZoneId,
        signalId,
        decision: safeDecision,
        decidedAtMs: typeof r.decidedAtMs === 'number' && Number.isFinite(r.decidedAtMs) ? r.decidedAtMs : null,
        decisionNote: typeof r.decisionNote === 'string' ? r.decisionNote : null,
        decisionSource:
          r.decisionSource === 'telegram' ||
          r.decisionSource === 'ios' ||
          r.decisionSource === 'web' ||
          r.decisionSource === 'api'
            ? r.decisionSource
            : null,
        journal: {
          registered: journalRegistered,
          status: journalRegistered ? 'registered' : 'not_registered',
          registeredAtMs:
            typeof jRaw.registeredAtMs === 'number' && Number.isFinite(jRaw.registeredAtMs)
              ? jRaw.registeredAtMs
              : null,
          journalEntryId: typeof jRaw.journalEntryId === 'string' ? jRaw.journalEntryId : null,
          note: typeof jRaw.note === 'string' ? jRaw.note : null,
        },
        telegram: {
          sent: tSent,
          status: tStatus,
          sentAtMs:
            typeof tRaw.sentAtMs === 'number' && Number.isFinite(tRaw.sentAtMs)
              ? tRaw.sentAtMs
              : null,
          lastError: typeof tRaw.lastError === 'string' ? tRaw.lastError : null,
          notifiedLevel,
        },
        updatedAtMs: typeof r.updatedAtMs === 'number' && Number.isFinite(r.updatedAtMs) ? r.updatedAtMs : Date.now(),
      };

      this.stateByZoneId.set(stableZoneId, state);
      this.zoneIdBySignalId.set(signalId, stableZoneId);
    }
  }

  public exportPersistedStates(): PersistedSignalState[] {
    return Array.from(this.stateByZoneId.values());
  }

  private persist(): void {
    // Bound persisted state map to keep disk footprint compact while preserving journaled/confirmed entries
    if (this.stateByZoneId.size > 2000) {
      const entries = Array.from(this.stateByZoneId.entries()).sort(
        (a, b) => a[1].updatedAtMs - b[1].updatedAtMs
      );
      let toDrop = entries.length - 1500;
      for (const [k, st] of entries) {
        if (toDrop <= 0) break;
        if (st.journal.registered) continue; // never evict journaled records first
        this.stateByZoneId.delete(k);
        this.zoneIdBySignalId.delete(st.signalId);
        toDrop--;
      }
    }
    this.onPersistState?.(this.exportPersistedStates());
  }

  /**
   * Strict exact-identity resolution by signalId or stableZoneId (dedupeKey).
   * NEVER falls back to matching by (symbol, timeframe) alone.
   */
  public resolveZoneIdentity(idOrZoneId: string): {
    stableZoneId: string;
    signalId: string;
    activeItem: FeedSignalItem | null;
  } | null {
    const clean = idOrZoneId.trim();
    if (!clean) return null;

    // 1. Check active snapshot items by exact id or stableZoneId
    const active =
      this.currentSnapshot.items.find(
        (i) => i.id === clean || i.signalId === clean || i.stableZoneId === clean || i.dedupeKey === clean
      ) ?? null;
    if (active) {
      return {
        stableZoneId: active.stableZoneId,
        signalId: active.id,
        activeItem: active,
      };
    }

    // 2. Check persisted state map by exact stableZoneId or signalId
    if (this.stateByZoneId.has(clean)) {
      const st = this.stateByZoneId.get(clean)!;
      return { stableZoneId: st.stableZoneId, signalId: st.signalId, activeItem: null };
    }
    const mappedZone = this.zoneIdBySignalId.get(clean);
    if (mappedZone && this.stateByZoneId.has(mappedZone)) {
      const st = this.stateByZoneId.get(mappedZone)!;
      return { stableZoneId: st.stableZoneId, signalId: st.signalId, activeItem: null };
    }

    // 3. Parse canonical stableZoneId format if provided directly
    const parsedColon = parseStableZoneId(clean);
    if (parsedColon) {
      const canonicalId = buildCanonicalSignalId(
        parsedColon.symbol,
        parsedColon.timeframe,
        parsedColon.scope,
        parsedColon.kind,
        parsedColon.direction,
        parsedColon.startTime,
        parsedColon.endTime
      );
      return { stableZoneId: clean, signalId: canonicalId, activeItem: null };
    }

    // 4. Parse canonical dash-form signalId: SYMBOL-TF-scope-kind-direction-startTime-endTime
    const dashMatch = clean.match(/^(.+)-(5m|15m|30m|4h|1d)-(major|sub)-(BOS|CHoCH)-(bullish|bearish)-(\d+)-(\d+)$/);
    if (dashMatch) {
      const [, sym, tf, scope, kind, dir, startRaw, endRaw] = dashMatch;
      const stableZoneId = `${sym}:${tf}:${scope}:${kind}:${dir}:${startRaw}:${endRaw}`;
      return { stableZoneId, signalId: clean, activeItem: null };
    }

    return null;
  }

  public getSignalState(idOrZoneId: string): PersistedSignalState | null {
    const resolved = this.resolveZoneIdentity(idOrZoneId);
    if (!resolved) return null;
    return this.stateByZoneId.get(resolved.stableZoneId) ?? null;
  }

  private buildFeedItems(hits: OteScanHit[]): FeedSignalItem[] {
    const validHits = sortHitsCanonically(
      hits.filter((h) => h.returnHunt || (h.comparison && h.comparison.impulsePower > h.comparison.pullbackPower))
    );

    const seenZoneIds = new Set<string>();
    const items: FeedSignalItem[] = [];

    for (const hit of validHits) {
      const parsed = parseStableZoneId(hit.dedupeKey);
      const stableZoneId = parsed
        ? hit.dedupeKey
        : buildStableZoneId(hit.symbol, hit.timeframe, {
            scope: hit.scope,
            kind: hit.kind,
            direction: hit.direction,
            startTime: 0,
            endTime: 0,
          });
      if (seenZoneIds.has(stableZoneId)) continue;
      seenZoneIds.add(stableZoneId);

      const canonicalId = parsed
        ? buildCanonicalSignalId(
            parsed.symbol,
            parsed.timeframe,
            parsed.scope,
            parsed.kind,
            parsed.direction,
            parsed.startTime,
            parsed.endTime
          )
        : hit.id;

      const symDef = SYMBOL_MAP[hit.symbol];
      const lvl = hit.touchLevel ?? 1;
      const persisted = this.stateByZoneId.get(stableZoneId) ?? null;
      const decision: FeedDecisionStatus = persisted?.decision ?? 'pending';
      const hasFrozen = this.hasConfirmedSnapshotFn(canonicalId, stableZoneId);

      const cachedNotifiedLvl = this.notifiedLevelFn(stableZoneId);
      const persistedLvl = persisted?.telegram.notifiedLevel ?? 0;
      const bestNotifiedLvlRaw = Math.max(cachedNotifiedLvl, persistedLvl);
      const bestNotifiedLvl: 0 | 1 | 2 | 3 =
        bestNotifiedLvlRaw >= 3 ? 3 : bestNotifiedLvlRaw === 2 ? 2 : bestNotifiedLvlRaw === 1 ? 1 : 0;

      const telegramSent = Boolean(persisted?.telegram.sent || hit.notifiedTelegram || bestNotifiedLvl >= lvl);
      const telegramStatus: SignalTelegramState['status'] =
        persisted?.telegram.status === 'failed' && !telegramSent
          ? 'failed'
          : telegramSent
            ? 'sent'
            : 'not_sent';

      const confirmation: SignalConfirmationState = {
        status: decision === 'confirm' ? 'confirmed' : decision === 'reject' ? 'rejected' : 'pending',
        decision,
        decidedAtMs: persisted?.decidedAtMs ?? null,
        note: persisted?.decisionNote ?? null,
        source: persisted?.decisionSource ?? null,
        hasFrozenSnapshot: hasFrozen,
      };

      const journal: SignalJournalState = persisted
        ? { ...persisted.journal }
        : {
            registered: false,
            status: 'not_registered',
            registeredAtMs: null,
            journalEntryId: null,
            note: null,
          };

      const telegram: SignalTelegramState = {
        sent: telegramSent,
        status: telegramStatus,
        sentAtMs: persisted?.telegram.sentAtMs ?? null,
        lastError: persisted?.telegram.lastError ?? null,
        notifiedLevel: bestNotifiedLvl,
      };

      const fib705 = (hit.fib618 + hit.fib786) / 2;
      const encodedId = encodeURIComponent(canonicalId);
      const idx = items.length;

      const validBosNumber =
        hit.kind === 'BOS' &&
        typeof hit.bosNumber === 'number' &&
        Number.isInteger(hit.bosNumber) &&
        hit.bosNumber >= 1
          ? hit.bosNumber
          : undefined;

      const hasOriginLiq = hit.hasOriginLiquiditySweep === true;
      const validOriginSweepPrice =
        hasOriginLiq &&
        typeof hit.originSweepPrice === 'number' &&
        Number.isFinite(hit.originSweepPrice)
          ? hit.originSweepPrice
          : undefined;

      const strategy = hit.strategy ?? buildSignalStrategyInfo(hit.kind, hit.scope);
      const signalReason =
        hit.signalReason ??
        buildSignalReasonInfo({
          kind: hit.kind,
          scope: hit.scope,
          direction: hit.direction,
          bosNumber: validBosNumber ?? null,
          touchType: hit.touchType,
          touchLevel: hit.touchLevel ?? null,
          retracementPct: hit.retracementPct,
          comparison: hit.comparison ?? null,
          confluence: hit.confluence ?? null,
          hasOriginLiquiditySweep: hasOriginLiq,
          originSweepPrice: validOriginSweepPrice ?? null,
        });

      items.push({
        orderIndex: idx,
        globalOrderIndex: idx,
        id: canonicalId,
        signalId: canonicalId,
        stableZoneId,
        dedupeKey: stableZoneId,
        symbol: hit.symbol,
        ticker: hit.ticker,
        faName: hit.faName,
        category: hit.category,
        timeframe: hit.timeframe,
        tfLabel: hit.tfLabel,
        precision: symDef?.precision ?? 2,
        minMove: symDef?.minMove ?? 0.01,
        kind: hit.kind,
        scope: hit.scope,
        label: hit.label,
        ...(validBosNumber !== undefined ? { bosNumber: validBosNumber } : {}),
        hasOriginLiquiditySweep: hit.hasOriginLiquiditySweep,
        returnTime: hit.returnTime,
        returnHunt: hit.returnHunt,
        originHunt: hit.originHunt,
        ...(validOriginSweepPrice !== undefined ? { originSweepPrice: validOriginSweepPrice } : {}),
        ...(hit.trendlineBreak ? { trendlineBreak: hit.trendlineBreak } : {}),
        strategy,
        signalReason,
        direction: hit.direction,
        price: hit.price,
        priceFormatted: formatPrice(hit.price, hit.symbol),
        waveStartTime: parsed ? parsed.startTime : null,
        waveEndTime: parsed ? parsed.endTime : null,
        waveStartPrice: hit.waveStartPrice,
        waveEndPrice: hit.waveEndPrice,
        fib618: hit.fib618,
        fib705,
        fib786: hit.fib786,
        zoneLow: hit.zoneLow,
        zoneHigh: hit.zoneHigh,
        retracementPct: Number(hit.retracementPct.toFixed(1)),
        touchType: hit.touchType,
        touchLevel: lvl,
        touchLevelLabel: hit.touchLevelLabel ?? TOUCH_LEVEL_FALLBACK_FA[lvl],
        impulsePower: hit.comparison?.impulsePower ?? null,
        pullbackPower: hit.comparison?.pullbackPower ?? null,
        powerRatio: hit.comparison?.powerRatio ?? null,
        grade: hit.comparison?.grade ?? null,
        score: hit.comparison?.score ?? null,
        comparison: hit.comparison ?? null,
        confluence: hit.confluence ?? null,
        detectedAtMs: hit.detectedAt,
        detectedAt: hit.detectedAt,
        decision,
        decidedAt: confirmation.decidedAtMs,
        decisionNote: confirmation.note,
        decisionSource: confirmation.source,
        notifiedTelegram: telegram.sent,
        hasConfirmedSnapshot: hasFrozen,
        confirmation,
        journal,
        telegram,
        klinesUrl: `/api/klines?symbol=${encodeURIComponent(hit.symbol)}&interval=${hit.timeframe}`,
        analysisUrl: `/api/v1/signals/${encodedId}/analysis`,
        chartImageUrl: `/api/signals/${encodedId}/chart.png`,
        chartWideImageUrl: `/api/signals/${encodedId}/chart.png?zoom=out`,
        decisionUrl: `/api/signals/${encodedId}/decision`,
        journalUrl: `/api/v1/signals/${encodedId}/journal`,
      });
    }

    return items;
  }

  private rebuildAndSwapSnapshot(opts: {
    nowMs: number;
    lastScanAtMs?: number | null;
    lastScanDurationMs?: number | null;
    scannedPairs?: number;
    successfulPairs?: readonly string[];
    scanSequence?: number;
    scannerFilters?: FeedScannerFilters;
    forceBumpVersion?: boolean;
  }): AtomicSignalFeedSnapshot {
    const prev = this.currentSnapshot;
    const scannerFilters: FeedScannerFilters = opts.scannerFilters
      ? { ...opts.scannerFilters, timeframes: [...opts.scannerFilters.timeframes] }
      : prev.scannerFilters;

    const nextItems = this.buildFeedItems(this.rawActiveHits);
    const nextHash = computeSnapshotContentHash(nextItems, scannerFilters);
    const contentChanged = nextHash !== prev.contentHash;
    const nextVersion =
      contentChanged || opts.forceBumpVersion ? prev.snapshotVersion + 1 : prev.snapshotVersion;

    const frozenItems = Object.freeze(nextItems.map((item) => Object.freeze(item)));
    const frozenSuccessfulPairs =
      opts.successfulPairs !== undefined
        ? Object.freeze([...opts.successfulPairs])
        : prev.successfulPairs;
    const nextSnapshot: AtomicSignalFeedSnapshot = Object.freeze({
      snapshotVersion: nextVersion,
      contentHash: nextHash,
      etag: `"v${nextVersion}-${nextHash}"`,
      updatedAtMs: opts.nowMs,
      lastScanAtMs: opts.lastScanAtMs !== undefined ? opts.lastScanAtMs : prev.lastScanAtMs,
      lastScanDurationMs:
        opts.lastScanDurationMs !== undefined ? opts.lastScanDurationMs : prev.lastScanDurationMs,
      scannedPairs: opts.scannedPairs !== undefined ? opts.scannedPairs : prev.scannedPairs,
      successfulPairs: frozenSuccessfulPairs,
      scanSequence: opts.scanSequence !== undefined ? opts.scanSequence : prev.scanSequence,
      scannerFilters,
      items: frozenItems,
      statusCounts: computeStatusCounts(frozenItems),
    });

    // Single atomic reference swap — readers NEVER observe partial updates
    this.currentSnapshot = nextSnapshot;
    return nextSnapshot;
  }

  /**
   * Atomically commits the output of a completed market scan.
   * Rejects stale out-of-order scans whose scanSequence < latestScanSequence.
   */
  public commitScanResults(params: {
    hits: OteScanHit[];
    scanSequence: number;
    scannedPairs: number;
    successfulPairs?: string[];
    lastScanAtMs: number;
    lastScanDurationMs: number;
    scannerFilters: FeedScannerFilters;
  }): { committed: boolean; snapshot: AtomicSignalFeedSnapshot } {
    if (params.scanSequence < this.latestScanSequence) {
      return { committed: false, snapshot: this.currentSnapshot };
    }
    this.latestScanSequence = params.scanSequence;
    this.rawActiveHits = [...params.hits];
    const snapshot = this.rebuildAndSwapSnapshot({
      nowMs: params.lastScanAtMs,
      lastScanAtMs: params.lastScanAtMs,
      lastScanDurationMs: params.lastScanDurationMs,
      scannedPairs: params.scannedPairs,
      successfulPairs: params.successfulPairs ?? [],
      scanSequence: params.scanSequence,
      scannerFilters: params.scannerFilters,
      forceBumpVersion: false,
    });
    return { committed: true, snapshot };
  }

  public updateScannerFilters(scannerFilters: FeedScannerFilters): AtomicSignalFeedSnapshot {
    return this.rebuildAndSwapSnapshot({
      nowMs: Date.now(),
      scannerFilters,
      forceBumpVersion: false,
    });
  }

  /**
   * Updates decision state (pending | confirm | reject) with strict invariant:
   * a journal-registered signal CANNOT be rejected simultaneously.
   */
  public setDecision(params: {
    idOrZoneId: string;
    decision: FeedDecisionStatus;
    note?: string | null;
    source: FeedDecisionSource;
    nowMs?: number;
    registerJournal?: boolean;
    journalEntryId?: string | null;
    journalNote?: string | null;
  }): StateMutationResult {
    const resolved = this.resolveZoneIdentity(params.idOrZoneId);
    if (!resolved) {
      return {
        ok: false,
        statusCode: 404,
        code: 'SIGNAL_NOT_FOUND',
        error: 'Signal identity not found. Provide exact signalId or stableZoneId.',
      };
    }

    const nowMs = params.nowMs ?? Date.now();
    const existing =
      this.stateByZoneId.get(resolved.stableZoneId) ??
      createDefaultState(resolved.stableZoneId, resolved.signalId, nowMs);

    // Core invariant: a signal registered in the journal MUST NOT be rejected simultaneously
    if (params.decision === 'reject' && (existing.journal.registered || params.registerJournal)) {
      return {
        ok: false,
        statusCode: 409,
        code: 'JOURNAL_REGISTERED_CANNOT_REJECT',
        error:
          'این سیگنال در ژورنال ثبت شده است و نمی‌تواند هم‌زمان به وضعیت ردشده (reject) تغییر کند.',
        state: existing,
      };
    }

    const next: PersistedSignalState = {
      ...existing,
      signalId: resolved.signalId,
      stableZoneId: resolved.stableZoneId,
      journal: { ...existing.journal },
      telegram: { ...existing.telegram },
      updatedAtMs: nowMs,
    };

    if (params.decision === 'pending') {
      next.decision = 'pending';
      next.decidedAtMs = null;
      next.decisionNote = null;
      next.decisionSource = null;
    } else {
      next.decision = params.decision;
      next.decidedAtMs = nowMs;
      next.decisionNote =
        typeof params.note === 'string' && params.note.trim().length > 0
          ? params.note.trim().slice(0, 300)
          : null;
      next.decisionSource = params.source;
    }

    if (params.registerJournal === true && params.decision === 'confirm') {
      next.journal = {
        registered: true,
        status: 'registered',
        registeredAtMs: existing.journal.registeredAtMs ?? nowMs,
        journalEntryId:
          typeof params.journalEntryId === 'string' && params.journalEntryId.trim()
            ? params.journalEntryId.trim().slice(0, 120)
            : (existing.journal.journalEntryId ?? `jrn-${resolved.signalId}`),
        note:
          typeof params.journalNote === 'string' && params.journalNote.trim()
            ? params.journalNote.trim().slice(0, 300)
            : (next.decisionNote ?? existing.journal.note),
      };
    }

    this.stateByZoneId.set(resolved.stableZoneId, next);
    this.zoneIdBySignalId.set(resolved.signalId, resolved.stableZoneId);
    this.persist();

    const snap = this.rebuildAndSwapSnapshot({ nowMs, forceBumpVersion: true });
    const updatedItem = snap.items.find((i) => i.stableZoneId === resolved.stableZoneId) ?? null;

    return {
      ok: true,
      snapshotVersion: snap.snapshotVersion,
      contentHash: snap.contentHash,
      state: next,
      item: updatedItem,
    };
  }

  /**
   * Registers a signal in the journal independently of Telegram delivery.
   * Rejects if the signal is currently marked 'reject' (prevents simultaneous journal + reject).
   */
  public registerJournal(params: {
    idOrZoneId: string;
    journalEntryId?: string | null;
    note?: string | null;
    source: FeedDecisionSource;
    nowMs?: number;
  }): StateMutationResult {
    const resolved = this.resolveZoneIdentity(params.idOrZoneId);
    if (!resolved) {
      return {
        ok: false,
        statusCode: 404,
        code: 'SIGNAL_NOT_FOUND',
        error: 'Signal identity not found. Provide exact signalId or stableZoneId.',
      };
    }

    const nowMs = params.nowMs ?? Date.now();
    const existing =
      this.stateByZoneId.get(resolved.stableZoneId) ??
      createDefaultState(resolved.stableZoneId, resolved.signalId, nowMs);

    if (existing.decision === 'reject') {
      return {
        ok: false,
        statusCode: 409,
        code: 'REJECTED_SIGNAL_CANNOT_REGISTER_JOURNAL',
        error:
          'سیگنال ردشده (reject) نمی‌تواند در ژورنال ثبت شود. ابتدا وضعیت آن را به تأیید (confirm) تغییر دهید.',
        state: existing,
      };
    }

    const cleanNote =
      typeof params.note === 'string' && params.note.trim().length > 0
        ? params.note.trim().slice(0, 300)
        : existing.journal.note;

    const next: PersistedSignalState = {
      ...existing,
      signalId: resolved.signalId,
      stableZoneId: resolved.stableZoneId,
      // Registering a trade in the journal guarantees the signal is confirmed (never pending/rejected)
      decision: 'confirm',
      decidedAtMs: existing.decidedAtMs ?? nowMs,
      decisionNote: existing.decisionNote ?? cleanNote ?? null,
      decisionSource: existing.decisionSource ?? params.source,
      journal: {
        registered: true,
        status: 'registered',
        registeredAtMs: existing.journal.registeredAtMs ?? nowMs,
        journalEntryId:
          typeof params.journalEntryId === 'string' && params.journalEntryId.trim().length > 0
            ? params.journalEntryId.trim().slice(0, 120)
            : (existing.journal.journalEntryId ?? `jrn-${resolved.signalId}`),
        note: cleanNote ?? null,
      },
      telegram: { ...existing.telegram },
      updatedAtMs: nowMs,
    };

    this.stateByZoneId.set(resolved.stableZoneId, next);
    this.zoneIdBySignalId.set(resolved.signalId, resolved.stableZoneId);
    this.persist();

    const snap = this.rebuildAndSwapSnapshot({ nowMs, forceBumpVersion: true });
    const updatedItem = snap.items.find((i) => i.stableZoneId === resolved.stableZoneId) ?? null;

    return {
      ok: true,
      snapshotVersion: snap.snapshotVersion,
      contentHash: snap.contentHash,
      state: next,
      item: updatedItem,
    };
  }

  /**
   * Records Telegram send outcome strictly on the `telegram` sub-state.
   * NEVER rolls back or alters `confirmation` or `journal`.
   */
  public recordTelegramDelivery(params: {
    idOrZoneId: string;
    sent: boolean;
    notifiedLevel?: 1 | 2 | 3;
    error?: string | null;
    nowMs?: number;
  }): StateMutationResult {
    const resolved = this.resolveZoneIdentity(params.idOrZoneId);
    if (!resolved) {
      return {
        ok: false,
        statusCode: 404,
        code: 'SIGNAL_NOT_FOUND',
        error: 'Signal identity not found.',
      };
    }

    const nowMs = params.nowMs ?? Date.now();
    const existing =
      this.stateByZoneId.get(resolved.stableZoneId) ??
      createDefaultState(resolved.stableZoneId, resolved.signalId, nowMs);

    const nextLevelRaw = params.sent
      ? Math.max(existing.telegram.notifiedLevel, params.notifiedLevel ?? 1)
      : existing.telegram.notifiedLevel;
    const nextLevel: 0 | 1 | 2 | 3 =
      nextLevelRaw >= 3 ? 3 : nextLevelRaw === 2 ? 2 : nextLevelRaw === 1 ? 1 : 0;

    const next: PersistedSignalState = {
      ...existing,
      signalId: resolved.signalId,
      stableZoneId: resolved.stableZoneId,
      journal: { ...existing.journal },
      telegram: params.sent
        ? {
            sent: true,
            status: 'sent',
            sentAtMs: nowMs,
            lastError: null,
            notifiedLevel: nextLevel,
          }
        : {
            sent: existing.telegram.sent,
            status: existing.telegram.sent ? 'sent' : 'failed',
            sentAtMs: existing.telegram.sentAtMs,
            lastError:
              typeof params.error === 'string' && params.error.trim()
                ? params.error.trim().slice(0, 300)
                : 'Telegram delivery failed',
            notifiedLevel: nextLevel,
          },
      updatedAtMs: nowMs,
    };

    this.stateByZoneId.set(resolved.stableZoneId, next);
    this.zoneIdBySignalId.set(resolved.signalId, resolved.stableZoneId);
    this.persist();

    const snap = this.rebuildAndSwapSnapshot({ nowMs, forceBumpVersion: true });
    const updatedItem = snap.items.find((i) => i.stableZoneId === resolved.stableZoneId) ?? null;

    return {
      ok: true,
      snapshotVersion: snap.snapshotVersion,
      contentHash: snap.contentHash,
      state: next,
      item: updatedItem,
    };
  }

  /**
   * Produces the versioned feed response from ONE atomic snapshot read.
   * Supports `sinceVersion` comparison so clients skip parsing unchanged lists.
   */
  public buildFeedResponse(params: {
    queryFilters?: Partial<FeedQueryFilters>;
    sinceVersion?: number | null;
    isScanning: boolean;
    telegramConfigured: boolean;
  }): SignalFeedResponse {
    // Capture ONE atomic snapshot reference for the entire response construction
    const snap = this.currentSnapshot;
    const query: FeedQueryFilters = {
      ...DEFAULT_FEED_QUERY_FILTERS,
      ...(params.queryFilters ?? {}),
    };

    const unfiltered = (Object.keys(DEFAULT_FEED_QUERY_FILTERS) as (keyof FeedQueryFilters)[])
      .every((key) => query[key] === DEFAULT_FEED_QUERY_FILTERS[key]);
    const filtered = unfiltered ? snap.items : snap.items
      .filter((item) => {
        if (query.decision !== 'all' && item.decision !== query.decision) return false;
        if (query.timeframe !== 'all' && item.timeframe !== query.timeframe) return false;
        if (query.direction !== 'all' && item.direction !== query.direction) return false;
        if (query.kind !== 'all' && item.kind !== query.kind) return false;
        if (query.confluence === 'strong_ote' && item.confluence?.status !== 'strong_ote') {
          return false;
        }
        if (query.journal === 'registered' && !item.journal.registered) return false;
        if (query.journal === 'unregistered' && item.journal.registered) return false;
        if (query.category !== 'all' && item.category !== query.category) return false;
        return true;
      })
      .map((item, filteredIdx) =>
        filteredIdx === item.orderIndex ? item : { ...item, orderIndex: filteredIdx }
      );

    const notModified =
      typeof params.sinceVersion === 'number' &&
      Number.isSafeInteger(params.sinceVersion) &&
      params.sinceVersion === snap.snapshotVersion;

    const base: SignalFeedResponse = {
      ok: true,
      schemaVersion: SIGNAL_FEED_SCHEMA_VERSION,
      timestampUnit: TIMESTAMP_UNIT,
      metadataTimestampUnit: METADATA_TIMESTAMP_UNIT,
      snapshotVersion: snap.snapshotVersion,
      contentHash: snap.contentHash,
      etag: snap.etag,
      notModified,
      updatedAtMs: snap.updatedAtMs,
      lastScanAtMs: snap.lastScanAtMs,
      lastScanDurationMs: snap.lastScanDurationMs,
      scannedPairs: snap.scannedPairs,
      scanCoverage: {
        scanAtMs: snap.lastScanAtMs,
        successfulPairs: [...snap.successfulPairs],
      },
      isScanning: params.isScanning,
      telegramConfigured: params.telegramConfigured,
      isEmpty: filtered.length === 0,
      count: filtered.length,
      totalActiveCount: snap.items.length,
      statusCounts: snap.statusCounts,
      filters: {
        query,
        scanner: snap.scannerFilters,
      },
    };

    if (!notModified) {
      base.items = unfiltered ? [...filtered] : filtered as FeedSignalItem[];
    }

    return base;
  }
}
