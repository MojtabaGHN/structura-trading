import type {
  AnalysisCacheState,
  AnalysisFreshnessInfo,
  ChartZoomMode,
  SignalAnalysisResponse,
} from './signalAnalysis.ts';

export interface AnalysisCacheEntry {
  cacheKey: string;
  stableZoneId: string;
  signalId: string;
  zoom: ChartZoomMode;
  minBars: number | null;
  computedAtMs: number;
  scanAtMs: number | null;
  origin: 'prewarm' | 'live';
  payload: SignalAnalysisResponse;
}

export interface AnalysisCacheStats {
  size: number;
  maxEntries: number;
  inFlightCount: number;
  activeForeground: number;
  queuedForeground: number;
  maxForegroundConcurrency: number;
  hits: number;
  misses: number;
  coalesced: number;
  staleFallbacks: number;
  prewarmActive: boolean;
  prewarmLastCount: number;
  prewarmLastDurationMs: number;
  prewarmLastFinishedAtMs: number | null;
}

export interface DecisionOverlay {
  decision: 'pending' | 'confirm' | 'reject';
  decisionNote: string | null;
  decisionSource: 'telegram' | 'ios' | 'web' | 'api' | null;
  confirmedAtMs: number | null;
}

export interface AnalysisCacheLookupResult {
  hit: boolean;
  isStale: boolean;
  needsBackgroundRefresh: boolean;
  entry: AnalysisCacheEntry | null;
  ageMs: number;
}

export function buildAnalysisCacheKey(
  stableZoneId: string,
  zoom: ChartZoomMode = 'auto',
  minBars?: number
): string {
  const barsPart =
    typeof minBars === 'number' && Number.isFinite(minBars) ? String(Math.round(minBars)) : 'auto';
  return `${stableZoneId}|${zoom}|${barsPart}`;
}

/**
 * Bounded FIFO semaphore to prevent CPU or upstream API overload under concurrent bursts.
 */
export class AsyncSemaphore {
  private readonly maxConcurrent: number;
  private active = 0;
  private readonly waiters: Array<() => void> = [];

  constructor(maxConcurrent: number) {
    this.maxConcurrent = Math.max(1, Math.floor(maxConcurrent));
  }

  getActiveCount(): number {
    return this.active;
  }

  getQueuedCount(): number {
    return this.waiters.length;
  }

  getLimit(): number {
    return this.maxConcurrent;
  }

  async run<T>(task: () => Promise<T>): Promise<T> {
    if (this.active >= this.maxConcurrent) {
      await new Promise<void>((resolve) => {
        this.waiters.push(resolve);
      });
    }
    this.active++;
    try {
      return await task();
    } finally {
      this.active--;
      const next = this.waiters.shift();
      if (next) next();
    }
  }
}

export interface SignalAnalysisCacheOptions {
  /** Max age (ms) during which a cached/prewarmed analysis is treated as fresh (default: 120s). */
  maxFreshAgeMs?: number;
  /** Soft refresh threshold (ms): still serves fast from cache while triggering async refresh (default: 60s). */
  softRefreshAgeMs?: number;
  /** Max age (ms) allowed for explicit stale fallback during transient upstream failures (default: 10m). */
  maxStaleFallbackAgeMs?: number;
  /** Max concurrent foreground live analysis computations (default: 3). */
  maxForegroundConcurrency?: number;
  /** Max concurrent background prewarm computations (default: 2). */
  maxPrewarmConcurrency?: number;
  /** Hard upper bound on cache entries to keep memory bounded (default: 180). */
  maxEntries?: number;
}

/**
 * Bounded, timestamp-transparent cache + single-flight deduplicator + concurrency limiter
 * for `/api/v1/signals/:id/analysis`.
 *
 * Guarantees:
 * - Strictly keyed by exact `stableZoneId` + framing params (never guesses another wave)
 * - Always preserves true original `computedAtMs` (`analyzedAtMs`) and explicit `freshness` metadata
 * - Coalesces concurrent requests for the same signal into a single in-flight calculation
 * - Limits simultaneous foreground and background computations to protect server stability
 */
export class SignalAnalysisCacheManager {
  readonly maxFreshAgeMs: number;
  readonly softRefreshAgeMs: number;
  readonly maxStaleFallbackAgeMs: number;
  readonly maxEntries: number;
  readonly foregroundSemaphore: AsyncSemaphore;
  readonly prewarmSemaphore: AsyncSemaphore;

  private readonly entries = new Map<string, AnalysisCacheEntry>();
  private readonly inFlight = new Map<string, Promise<AnalysisCacheEntry>>();

  private hits = 0;
  private misses = 0;
  private coalesced = 0;
  private staleFallbacks = 0;
  private prewarmGeneration = 0;
  private prewarmActive = false;
  private prewarmLastCount = 0;
  private prewarmLastDurationMs = 0;
  private prewarmLastFinishedAtMs: number | null = null;

  constructor(opts?: SignalAnalysisCacheOptions) {
    this.maxFreshAgeMs = opts?.maxFreshAgeMs ?? 120_000;
    this.softRefreshAgeMs = opts?.softRefreshAgeMs ?? 60_000;
    this.maxStaleFallbackAgeMs = opts?.maxStaleFallbackAgeMs ?? 10 * 60_000;
    this.maxEntries = Math.max(20, opts?.maxEntries ?? 180);
    this.foregroundSemaphore = new AsyncSemaphore(opts?.maxForegroundConcurrency ?? 3);
    this.prewarmSemaphore = new AsyncSemaphore(opts?.maxPrewarmConcurrency ?? 2);
  }

  lookup(
    cacheKey: string,
    nowMs = Date.now(),
    latestScanAtMs: number | null = null
  ): AnalysisCacheLookupResult {
    const entry = this.entries.get(cacheKey) ?? null;
    if (!entry) {
      return {
        hit: false,
        isStale: true,
        needsBackgroundRefresh: false,
        entry: null,
        ageMs: Infinity,
      };
    }
    const ageMs = Math.max(0, nowMs - entry.computedAtMs);
    const matchesLatestScan =
      latestScanAtMs !== null && entry.scanAtMs !== null && entry.scanAtMs >= latestScanAtMs;
    const isFresh = ageMs <= this.maxFreshAgeMs || (matchesLatestScan && ageMs <= this.maxFreshAgeMs * 1.5);
    const needsBackgroundRefresh = isFresh && ageMs > this.softRefreshAgeMs;

    return {
      hit: isFresh,
      isStale: !isFresh,
      needsBackgroundRefresh,
      entry,
      ageMs,
    };
  }

  getStaleFallback(cacheKey: string, nowMs = Date.now()): { entry: AnalysisCacheEntry; ageMs: number } | null {
    const entry = this.entries.get(cacheKey);
    if (!entry) return null;
    const ageMs = Math.max(0, nowMs - entry.computedAtMs);
    if (ageMs > this.maxStaleFallbackAgeMs) return null;
    return { entry, ageMs };
  }

  set(entry: AnalysisCacheEntry): void {
    // Refresh insertion order for LRU eviction
    if (this.entries.has(entry.cacheKey)) {
      this.entries.delete(entry.cacheKey);
    }
    this.entries.set(entry.cacheKey, entry);
    while (this.entries.size > this.maxEntries) {
      const oldestKey = this.entries.keys().next().value;
      if (!oldestKey) break;
      this.entries.delete(oldestKey);
    }
  }

  pruneInactive(activeStableZoneIds: Set<string>, nowMs = Date.now()): void {
    for (const [key, entry] of this.entries.entries()) {
      const ageMs = Math.max(0, nowMs - entry.computedAtMs);
      if (!activeStableZoneIds.has(entry.stableZoneId) && ageMs > this.maxFreshAgeMs) {
        this.entries.delete(key);
      } else if (ageMs > this.maxStaleFallbackAgeMs) {
        this.entries.delete(key);
      }
    }
  }

  /**
   * Single-flight + concurrency-bounded computation for a given cacheKey.
   * Multiple concurrent callers requesting the exact same signal+framing share ONE calculation.
   */
  async computeSingleFlight(
    cacheKey: string,
    computeFn: () => Promise<AnalysisCacheEntry>,
    priority: 'foreground' | 'prewarm' = 'foreground'
  ): Promise<{ entry: AnalysisCacheEntry; wasCoalesced: boolean }> {
    const existing = this.inFlight.get(cacheKey);
    if (existing) {
      this.coalesced++;
      const entry = await existing;
      return { entry, wasCoalesced: true };
    }

    const sem = priority === 'foreground' ? this.foregroundSemaphore : this.prewarmSemaphore;
    const promise = sem
      .run(async () => {
        const result = await computeFn();
        // Only cache results that produced available geometry (never cache transient errors!)
        if (result.payload.signal.status === 'available' && result.payload.signal.geometry) {
          this.set(result);
        }
        return result;
      })
      .finally(() => {
        if (this.inFlight.get(cacheKey) === promise) {
          this.inFlight.delete(cacheKey);
        }
      });

    this.inFlight.set(cacheKey, promise);
    const entry = await promise;
    return { entry, wasCoalesced: false };
  }

  /**
   * Background post-scan prewarm with bounded concurrency and event-loop yielding.
   * Newer scans automatically supersede older prewarm runs.
   */
  schedulePrewarm<TItem>(
    items: readonly TItem[],
    getKey: (item: TItem) => string,
    buildEntry: (item: TItem) => Promise<AnalysisCacheEntry | null>
  ): Promise<{ warmed: number; skipped: number; failed: number; cancelled: boolean }> {
    const myGen = ++this.prewarmGeneration;
    const startedAt = Date.now();
    this.prewarmActive = true;

    const concurrency = this.prewarmSemaphore.getLimit();
    let cursor = 0;
    let warmed = 0;
    let skipped = 0;
    let failed = 0;
    let cancelled = false;

    const worker = async () => {
      while (cursor < items.length) {
        if (myGen !== this.prewarmGeneration) {
          cancelled = true;
          return;
        }
        // Yield politely to foreground HTTP requests if any are queued/running
        if (this.foregroundSemaphore.getQueuedCount() > 0) {
          await new Promise((r) => setTimeout(r, 25));
        } else {
          await new Promise((r) => setImmediate(r));
        }
        if (myGen !== this.prewarmGeneration) {
          cancelled = true;
          return;
        }

        const idx = cursor++;
        const item = items[idx];
        const key = getKey(item);

        // Skip if an identical computation is already running
        if (this.inFlight.has(key)) {
          skipped++;
          continue;
        }

        try {
          await this.computeSingleFlight(
            key,
            async () => {
              const built = await buildEntry(item);
              if (!built) {
                throw new Error('PREWARM_SKIPPED');
              }
              return built;
            },
            'prewarm'
          );
          warmed++;
        } catch (err) {
          if (err instanceof Error && err.message === 'PREWARM_SKIPPED') {
            skipped++;
          } else {
            failed++;
          }
        }
      }
    };

    const workers = Array.from(
      { length: Math.min(concurrency, Math.max(1, items.length)) },
      () => worker()
    );

    return Promise.all(workers).then(() => {
      if (myGen === this.prewarmGeneration) {
        this.prewarmActive = false;
        this.prewarmLastCount = warmed;
        this.prewarmLastDurationMs = Date.now() - startedAt;
        this.prewarmLastFinishedAtMs = Date.now();
      }
      return { warmed, skipped, failed, cancelled };
    });
  }

  /**
   * Builds a response copy with explicit freshness & original analyzedAtMs,
   * overlaying the latest confirm/reject decision state without mutating the cached object.
   */
  decorateResponse(params: {
    entry: AnalysisCacheEntry;
    cacheState: AnalysisCacheState;
    isFromCache: boolean;
    isStale: boolean;
    nowMs?: number;
    fallbackReason?: string | null;
    decisionOverlay?: DecisionOverlay | null;
  }): SignalAnalysisResponse {
    const nowMs = params.nowMs ?? Date.now();
    const ageMs = Math.max(0, nowMs - params.entry.computedAtMs);
    const freshness: AnalysisFreshnessInfo = {
      cacheState: params.cacheState,
      isFromCache: params.isFromCache,
      isStale: params.isStale,
      computedAtMs: params.entry.computedAtMs,
      ageMs,
      maxFreshAgeMs: this.maxFreshAgeMs,
      scanAtMs: params.entry.scanAtMs,
      fallbackReason: params.fallbackReason ?? null,
    };

    const base = params.entry.payload;
    const dec = params.decisionOverlay;

    return {
      ...base,
      // Never present a stale fallback as fresh live!
      source: params.isStale ? 'cached_stale' : base.source,
      // Always preserve the TRUE original calculation timestamp
      analyzedAtMs: params.entry.computedAtMs,
      decision: dec ? dec.decision : base.decision,
      decisionNote: dec ? dec.decisionNote : base.decisionNote,
      decisionSource: dec ? dec.decisionSource : base.decisionSource,
      confirmedAtMs: dec ? dec.confirmedAtMs : base.confirmedAtMs,
      freshness,
    };
  }

  recordHit(): void {
    this.hits++;
  }

  recordMiss(): void {
    this.misses++;
  }

  recordStaleFallback(): void {
    this.staleFallbacks++;
  }

  getStats(): AnalysisCacheStats {
    return {
      size: this.entries.size,
      maxEntries: this.maxEntries,
      inFlightCount: this.inFlight.size,
      activeForeground: this.foregroundSemaphore.getActiveCount(),
      queuedForeground: this.foregroundSemaphore.getQueuedCount(),
      maxForegroundConcurrency: this.foregroundSemaphore.getLimit(),
      hits: this.hits,
      misses: this.misses,
      coalesced: this.coalesced,
      staleFallbacks: this.staleFallbacks,
      prewarmActive: this.prewarmActive,
      prewarmLastCount: this.prewarmLastCount,
      prewarmLastDurationMs: this.prewarmLastDurationMs,
      prewarmLastFinishedAtMs: this.prewarmLastFinishedAtMs,
    };
  }
}
