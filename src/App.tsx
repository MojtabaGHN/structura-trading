import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  AlertCircle,
  ArrowDownRight,
  ArrowLeftRight,
  ArrowUpRight,
  Bell,
  Check,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  Columns2,
  GripVertical,
  Loader2,
  Moon,
  Search,
  Sun,
  X,
} from 'lucide-react';
import { CandlestickChart } from './components/CandlestickChart';
import { MtfMatrixView } from './components/MtfMatrixView';
import { OteFilterMode, OteScannerView } from './components/OteScannerView';
import { LiveSignalsSideRail, OteChartReviewBar } from './components/OteChartReviewBar';
import { getCycleCandlesByTimeframe } from './engine/marketData';
import {
  analyzeMarketStructure,
  buildMultiTimeframeContext,
  evaluateWitnessOte,
  formatPrice,
  getLowerTimeframes,
  TIMEFRAME_LABELS,
  TIMEFRAME_ORDER,
} from './engine/marketStructure';
import { APP_VERSION, VERSION_HISTORY } from './version';
import {
  getRelatedPairInfo,
  getSymbolInfo,
  SYMBOL_CATALOG,
  SYMBOL_CATEGORIES,
  SymbolCategory,
} from './engine/symbolCatalog';
import {
  Candle,
  MarketConfluenceSnapshot,
  OteScanHit,
  OverlayVisibility,
  PendingChochTarget,
  SensitivityMode,
  SymbolId,
  TelegramScannerConfig,
  TelegramSignalLog,
  TimeframeId,
} from './types/market';

type WorkspaceView = 'chart' | 'mtf' | 'scanner';
type ToolbarMenu = 'symbol' | 'timeframe' | 'mtf' | null;

const DEFAULT_SCANNER_CONFIG: TelegramScannerConfig = {
  configured: false,
  maskedToken: '',
  chatId: '',
  autoScanEnabled: false,
  intervalSec: 60,
  timeframes: ['1d', '4h', '30m', '15m', '5m'],
  marketScope: 'all',
  includeBos: true,
  includeChoch: true,
  sensitivity: 'balanced',
  isScanning: false,
  lastScanAt: null,
  lastScanDurationMs: null,
  scannedPairs: 0,
  sentCount: 0,
  lastTelegramError: null,
};

const TIMEFRAMES_TOOLBAR: TimeframeId[] = ['5m', '15m', '30m', '4h', '1d', '1w', '1M'];

const TIMEFRAME_FA_LABELS: Record<TimeframeId, string> = {
  '5m': '۵ دقیقه',
  '15m': '۱۵ دقیقه',
  '30m': '۳۰ دقیقه',
  '4h': '۴ ساعته',
  '1d': 'روزانه',
  '1w': 'هفتگی',
  '1M': 'ماهانه',
};

export default function App() {
  const [view, setView] = useState<WorkspaceView>('chart');
  const [symbol, setSymbol] = useState<SymbolId>('BTCUSDT');
  const [timeframe, setTimeframe] = useState<TimeframeId>('1d');
  const [sensitivity, setSensitivity] = useState<SensitivityMode>('balanced');
  const [darkMode, setDarkMode] = useState(false);

  const [overlays, setOverlays] = useState<OverlayVisibility>({
    swings: false,
    breaks: true,
    liquiditySweeps: true,
    cycleFrames: false,
    wavePower: true,
    oteBos: true,
    oteChoch: true,
    correctiveTrendline: true,
    htfLevels: false,
    volume: false,
  });

  // Live exchange candles cache keyed by `${symbol}-${tf}`
  const [liveCandlesMap, setLiveCandlesMap] = useState<Record<string, Candle[]>>({});
  const loadedKeysRef = useRef<Set<string>>(new Set());
  const inFlightKeysRef = useRef<Set<string>>(new Set());
  const [liveLoading, setLiveLoading] = useState(false);
  const [liveRefreshing, setLiveRefreshing] = useState(false);
  const [liveError, setLiveError] = useState<string | null>(null);

  // Chart states
  const [focusedBreakId, setFocusedBreakId] = useState<string | null>(null);
  const [openMenu, setOpenMenu] = useState<ToolbarMenu>(null);
  const [versionMenuOpen, setVersionMenuOpen] = useState(false);
  const [symbolCategory, setSymbolCategory] = useState<'all' | SymbolCategory>('all');
  const [symbolQuery, setSymbolQuery] = useState('');
  const dropdownGroupRef = useRef<HTMLDivElement>(null);
  const versionMenuRef = useRef<HTMLDivElement>(null);
  const symbolSearchRef = useRef<HTMLInputElement>(null);

  // Market-wide OTE Scanner & Telegram config state
  const [scannerConfig, setScannerConfig] = useState<TelegramScannerConfig>(DEFAULT_SCANNER_CONFIG);
  const [scannerHits, setScannerHits] = useState<OteScanHit[]>([]);
  const [recentSignals, setRecentSignals] = useState<TelegramSignalLog[]>([]);

  // Persistent OTE Scanner review session + always-accessible compact Live Signals Side Rail
  const [reviewQueue, setReviewQueue] = useState<OteScanHit[]>([]);
  const [activeHitId, setActiveHitId] = useState<string | null>(null);
  const [lastViewedHitId, setLastViewedHitId] = useState<string | null>(null);
  const [visitedHitIds, setVisitedHitIds] = useState<Set<string>>(() => new Set());
  const [oteDrawerOpen, setOteDrawerOpen] = useState(true);
  const [chartFocusMode, setChartFocusMode] = useState(false);
  const [quickSendingHitId, setQuickSendingHitId] = useState<string | null>(null);

  // Resizable & collapsible signal side rail width (persisted, viewport-clamped for mobile WebView)
  const SIDE_RAIL_MIN_WIDTH = 96;
  const SIDE_RAIL_COLLAPSE_THRESHOLD = 64;
  const SIDE_RAIL_STORAGE_KEY = 'structura_signal_rail_width_v1';
  const [viewportWidth, setViewportWidth] = useState<number>(() =>
    typeof window !== 'undefined' ? window.innerWidth : 1280
  );
  const clampSideRailWidth = useCallback(
    (rawWidth: number, vpWidth: number) => {
      const maxWidth = Math.min(300, Math.max(150, Math.floor(vpWidth * 0.62)));
      return Math.round(Math.max(SIDE_RAIL_MIN_WIDTH, Math.min(maxWidth, rawWidth)));
    },
    []
  );
  const [sideRailWidth, setSideRailWidth] = useState<number>(() => {
    const initialVp = typeof window !== 'undefined' ? window.innerWidth : 1280;
    const defaultW = initialVp < 640 ? 128 : 168;
    try {
      const saved = window.localStorage.getItem(SIDE_RAIL_STORAGE_KEY);
      if (saved) {
        const parsed = Number(saved);
        if (Number.isFinite(parsed) && parsed >= SIDE_RAIL_MIN_WIDTH) {
          const maxW = Math.min(300, Math.max(150, Math.floor(initialVp * 0.62)));
          return Math.round(Math.max(SIDE_RAIL_MIN_WIDTH, Math.min(maxW, parsed)));
        }
      }
    } catch {
      // Ignore storage access errors in restricted WebViews
    }
    return defaultW;
  });
  const [isResizingRail, setIsResizingRail] = useState(false);
  const viewportWidthRef = useRef<number>(viewportWidth);
  viewportWidthRef.current = viewportWidth;
  const railDragRef = useRef<{
    pointerId: number;
    startX: number;
    startWidth: number;
    startedCollapsed: boolean;
    moved: boolean;
    latestRawWidth: number;
  } | null>(null);
  const railDragCleanupRef = useRef<(() => void) | null>(null);

  useEffect(() => {
    const onResize = () => {
      const w = window.innerWidth;
      setViewportWidth(w);
      setSideRailWidth((prev) => clampSideRailWidth(prev, w));
    };
    window.addEventListener('resize', onResize);
    return () => {
      window.removeEventListener('resize', onResize);
      railDragCleanupRef.current?.();
      railDragCleanupRef.current = null;
    };
  }, [clampSideRailWidth]);

  const effectiveSideRailWidth = useMemo(
    () => clampSideRailWidth(sideRailWidth, viewportWidth),
    [sideRailWidth, viewportWidth, clampSideRailWidth]
  );

  const persistSideRailWidth = useCallback((w: number) => {
    try {
      window.localStorage.setItem(SIDE_RAIL_STORAGE_KEY, String(Math.round(w)));
    } catch {
      // Ignore storage errors
    }
  }, []);

  const handleSideRailResizeStart = useCallback(
    (e: React.PointerEvent<HTMLDivElement>, startedCollapsed: boolean) => {
      if (e.pointerType === 'mouse' && e.button !== 0) return;
      const target = e.target as HTMLElement | null;
      if (target?.closest('[data-rail-toggle="true"]')) return;

      e.preventDefault();
      e.stopPropagation();
      railDragCleanupRef.current?.();

      const baseWidth = startedCollapsed ? 0 : effectiveSideRailWidth;
      railDragRef.current = {
        pointerId: e.pointerId,
        startX: e.clientX,
        startWidth: baseWidth,
        startedCollapsed,
        moved: false,
        latestRawWidth: baseWidth,
      };
      setIsResizingRail(true);

      const onWindowMove = (ev: PointerEvent) => {
        const drag = railDragRef.current;
        if (!drag || drag.pointerId !== ev.pointerId) return;

        const deltaLeft = drag.startX - ev.clientX;
        if (Math.abs(deltaLeft) >= 4) {
          drag.moved = true;
        }
        if (!drag.moved) return;

        const vpW = viewportWidthRef.current;
        const rawWidth = drag.startWidth + deltaLeft;
        drag.latestRawWidth = rawWidth;

        if (drag.startedCollapsed) {
          if (rawWidth >= 44) {
            setOteDrawerOpen(true);
            setSideRailWidth(clampSideRailWidth(Math.max(SIDE_RAIL_MIN_WIDTH, rawWidth), vpW));
          }
          return;
        }

        if (rawWidth >= SIDE_RAIL_MIN_WIDTH) {
          setSideRailWidth(clampSideRailWidth(rawWidth, vpW));
        } else {
          setSideRailWidth(SIDE_RAIL_MIN_WIDTH);
        }
      };

      const finishDrag = (ev: PointerEvent) => {
        const drag = railDragRef.current;
        if (!drag || drag.pointerId !== ev.pointerId) return;
        cleanup();
        railDragRef.current = null;
        setIsResizingRail(false);

        const vpW = viewportWidthRef.current;
        if (drag.startedCollapsed) {
          if (!drag.moved || drag.latestRawWidth >= 44) {
            setOteDrawerOpen(true);
            if (drag.moved) {
              const nextW = clampSideRailWidth(Math.max(SIDE_RAIL_MIN_WIDTH, drag.latestRawWidth), vpW);
              setSideRailWidth(nextW);
              persistSideRailWidth(nextW);
            }
          }
          return;
        }

        if (drag.moved && drag.latestRawWidth < SIDE_RAIL_COLLAPSE_THRESHOLD) {
          setOteDrawerOpen(false);
        } else if (drag.moved) {
          const finalW = clampSideRailWidth(drag.latestRawWidth, vpW);
          setSideRailWidth(finalW);
          persistSideRailWidth(finalW);
        }
      };

      const cleanup = () => {
        window.removeEventListener('pointermove', onWindowMove);
        window.removeEventListener('pointerup', finishDrag);
        window.removeEventListener('pointercancel', finishDrag);
        railDragCleanupRef.current = null;
      };

      railDragCleanupRef.current = cleanup;
      window.addEventListener('pointermove', onWindowMove, { passive: true });
      window.addEventListener('pointerup', finishDrag, { passive: true });
      window.addEventListener('pointercancel', finishDrag, { passive: true });
    },
    [clampSideRailWidth, effectiveSideRailWidth, persistSideRailWidth]
  );

  // Live Market Witness Confluence & 1-click Side-by-Side Split-Chart Comparison
  const [confluenceData, setConfluenceData] = useState<MarketConfluenceSnapshot | null>(null);
  const [splitWitnessSymbol, setSplitWitnessSymbol] = useState<SymbolId | null>(null);
  const [splitLoading, setSplitLoading] = useState(false);

  // Persistent OTE Scanner filters (kept intact when jumping between Chart and Scanner)
  const [scannerFilterMode, setScannerFilterMode] = useState<OteFilterMode>('all');
  const [scannerFilterTf, setScannerFilterTf] = useState<'all' | TimeframeId>('all');
  const [scannerSearchQuery, setScannerSearchQuery] = useState('');
  const [scannerOnlyUnseen, setScannerOnlyUnseen] = useState(false);

  const openHitOnChart = useCallback((hit: OteScanHit, queueOverride?: OteScanHit[]) => {
    if (queueOverride && queueOverride.length > 0) {
      setReviewQueue(queueOverride);
    }
    setActiveHitId(hit.id);
    setLastViewedHitId(hit.id);
    setVisitedHitIds((prev) => {
      if (prev.has(hit.id)) return prev;
      const next = new Set(prev);
      next.add(hit.id);
      return next;
    });
    setSymbol(hit.symbol);
    setTimeframe(hit.timeframe);
    setOverlays((prev) => ({
      ...prev,
      oteBos: hit.kind === 'BOS' ? true : prev.oteBos,
      oteChoch: hit.kind === 'CHoCH' ? true : prev.oteChoch,
    }));
    setView('chart');
  }, []);

  const openSignalOnChart = useCallback((sig: TelegramSignalLog) => {
    setActiveHitId(sig.id);
    setLastViewedHitId(sig.id);
    setSymbol(sig.symbol);
    setTimeframe(sig.timeframe);
    setOverlays((prev) => ({
      ...prev,
      oteBos: sig.kind === 'BOS' ? true : prev.oteBos,
      oteChoch: sig.kind === 'CHoCH' ? true : prev.oteChoch,
    }));
    setView('chart');
  }, []);

  const handleQuickSendHit = useCallback(
    async (hit: OteScanHit) => {
      if (!scannerConfig.configured) return;
      setQuickSendingHitId(hit.id);
      try {
        const res = await fetch('/api/ote-scanner/notify-hit', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ hitId: hit.id, source: 'web' }),
        });
        const json = await res.json();
        if (res.ok) {
          if (json.config) setScannerConfig(json.config as TelegramScannerConfig);
          if (Array.isArray(json.signals)) setRecentSignals(json.signals as TelegramSignalLog[]);
          setScannerHits((prev) =>
            prev.map((h) => (h.id === hit.id ? { ...h, notifiedTelegram: true, telegramStatus: 'sent' } : h))
          );
          setReviewQueue((prev) =>
            prev.map((h) => (h.id === hit.id ? { ...h, notifiedTelegram: true, telegramStatus: 'sent' } : h))
          );
        }
      } catch {
        // Ignore transient network errors
      } finally {
        setQuickSendingHitId(null);
      }
    },
    [scannerConfig.configured]
  );

  const scannerPollInFlightRef = useRef(false);
  const lastFeedVersionRef = useRef<number | null>(null);
  const telegramSettingsLoadedRef = useRef(false);

  const fetchScannerState = useCallback(async (forceFull = false) => {
    if (scannerPollInFlightRef.current) return;
    scannerPollInFlightRef.current = true;
    try {
      const sinceParam =
        !forceFull && lastFeedVersionRef.current !== null
          ? `&sinceVersion=${lastFeedVersionRef.current}`
          : '';
      const res = await fetch(`/api/v1/signals/feed?_t=${Date.now()}${sinceParam}`, {
        cache: 'no-store',
      });
      if (res.ok) {
        const feed = await res.json();
        if (typeof feed.snapshotVersion === 'number') {
          lastFeedVersionRef.current = feed.snapshotVersion;
        }

        // Keep scanner status metadata synced directly from the unified feed
        setScannerConfig((prev) => ({
          ...prev,
          configured:
            typeof feed.telegramConfigured === 'boolean' ? feed.telegramConfigured : prev.configured,
          isScanning: typeof feed.isScanning === 'boolean' ? feed.isScanning : prev.isScanning,
          lastScanAt: typeof feed.lastScanAtMs === 'number' ? feed.lastScanAtMs : prev.lastScanAt,
          lastScanDurationMs:
            typeof feed.lastScanDurationMs === 'number'
              ? feed.lastScanDurationMs
              : prev.lastScanDurationMs,
          scannedPairs:
            typeof feed.scannedPairs === 'number' ? feed.scannedPairs : prev.scannedPairs,
          marketScope: feed.filters?.scanner?.marketScope ?? prev.marketScope,
          timeframes: Array.isArray(feed.filters?.scanner?.timeframes)
            ? feed.filters.scanner.timeframes
            : prev.timeframes,
          includeBos:
            typeof feed.filters?.scanner?.includeBos === 'boolean'
              ? feed.filters.scanner.includeBos
              : prev.includeBos,
          includeChoch:
            typeof feed.filters?.scanner?.includeChoch === 'boolean'
              ? feed.filters.scanner.includeChoch
              : prev.includeChoch,
          sensitivity: feed.filters?.scanner?.sensitivity ?? prev.sensitivity,
        }));

        if (!feed.notModified && Array.isArray(feed.items)) {
          const rawItems = feed.items as Array<Record<string, unknown>>;
          const freshHits: OteScanHit[] = rawItems.map((it) => ({
            id: String(it.id),
            dedupeKey: String(it.stableZoneId ?? it.dedupeKey),
            stableZoneId: String(it.stableZoneId ?? it.dedupeKey),
            symbol: String(it.symbol),
            ticker: String(it.ticker),
            faName: String(it.faName),
            category: it.category as OteScanHit['category'],
            timeframe: it.timeframe as TimeframeId,
            tfLabel: String(it.tfLabel),
            kind: it.kind as 'BOS' | 'CHoCH',
            scope: it.scope as 'major' | 'sub',
            label: it.label as OteScanHit['label'],
            bosNumber: typeof it.bosNumber === 'number' ? it.bosNumber : undefined,
            hasOriginLiquiditySweep: typeof it.hasOriginLiquiditySweep === 'boolean' ? it.hasOriginLiquiditySweep : undefined,
            returnHunt: typeof it.returnHunt === 'boolean' ? it.returnHunt : undefined,
            originHunt: it.originHunt as OteScanHit['originHunt'],
            direction: it.direction as 'bullish' | 'bearish',
            price: Number(it.price),
            fib618: Number(it.fib618),
            fib786: Number(it.fib786),
            zoneLow: Number(it.zoneLow),
            zoneHigh: Number(it.zoneHigh),
            retracementPct: Number(it.retracementPct),
            touchType: (it.touchType === 'wick' ? 'wick' : 'inside') as 'inside' | 'wick',
            touchLevel: (it.touchLevel === 3 ? 3 : it.touchLevel === 2 ? 2 : 1) as 1 | 2 | 3,
            touchLevelLabel: typeof it.touchLevelLabel === 'string' ? it.touchLevelLabel : undefined,
            waveStartPrice: Number(it.waveStartPrice),
            waveEndPrice: Number(it.waveEndPrice),
            detectedAt: Number(it.detectedAtMs ?? it.detectedAt ?? Date.now()),
            notifiedTelegram: Boolean(it.notifiedTelegram),
            decision: (it.decision as OteScanHit['decision']) ?? 'pending',
            journalRegistered: Boolean(
              (it.journal as { registered?: boolean } | undefined)?.registered
            ),
            telegramStatus: (it.telegram as { status?: OteScanHit['telegramStatus'] } | undefined)
              ?.status,
            comparison: (it.comparison as OteScanHit['comparison']) ?? undefined,
            confluence: (it.confluence as OteScanHit['confluence']) ?? undefined,
            strategy: (it.strategy as OteScanHit['strategy']) ?? undefined,
            signalReason: (it.signalReason as OteScanHit['signalReason']) ?? undefined,
          }));

          const freshSignals: TelegramSignalLog[] = freshHits.map((h) => ({
            id: h.id,
            dedupeKey: h.dedupeKey,
            stableZoneId: h.stableZoneId,
            symbol: h.symbol,
            ticker: h.ticker,
            faName: h.faName,
            timeframe: h.timeframe,
            tfLabel: h.tfLabel,
            kind: h.kind,
            label: h.label,
            direction: h.direction,
            touchLevel: h.touchLevel ?? 1,
            retracementPct: h.retracementPct,
            price: h.price,
            sentAt: h.detectedAt,
            returnHunt: h.returnHunt,
            hasOriginLiquiditySweep: h.hasOriginLiquiditySweep,
            originHunt: h.originHunt,
            impulsePower: h.comparison?.impulsePower,
            pullbackPower: h.comparison?.pullbackPower,
            powerRatio: h.comparison?.powerRatio,
            grade: h.comparison?.grade,
            confluence: h.confluence,
            decision: h.decision,
            journalRegistered: h.journalRegistered,
            telegramStatus: h.telegramStatus,
          }));

          setScannerHits(freshHits);
          setRecentSignals(freshSignals);
          setReviewQueue((prev) => {
            if (!prev.length) return prev;
            const byId = new Map(freshHits.map((h) => [h.id, h]));
            return prev.map((item) => byId.get(item.id) ?? item);
          });
        }
      }

      // Fetch Telegram-specific settings (masked token/chatId/autoScan) only once on initial load
      if (!telegramSettingsLoadedRef.current) {
        telegramSettingsLoadedRef.current = true;
        const cfgRes = await fetch(`/api/telegram/config?_t=${Date.now()}`, {
          cache: 'no-store',
        });
        if (cfgRes.ok) {
          const cfgJson = await cfgRes.json();
          if (cfgJson.config) setScannerConfig(cfgJson.config as TelegramScannerConfig);
        }
      }
    } catch {
      // Ignore transient polling failures
    } finally {
      scannerPollInFlightRef.current = false;
    }
  }, []);

  useEffect(() => {
    void fetchScannerState(true);
    const refreshVisible = () => {
      if (!document.hidden) void fetchScannerState(false);
    };
    const timer = setInterval(refreshVisible, 5_000);
    document.addEventListener('visibilitychange', refreshVisible);
    return () => {
      clearInterval(timer);
      document.removeEventListener('visibilitychange', refreshVisible);
    };
  }, [fetchScannerState]);

  // Close top control bar dropdowns on outside click or Escape
  useEffect(() => {
    if (!openMenu && !versionMenuOpen) return;
    const onPointerDown = (e: MouseEvent) => {
      if (
        openMenu &&
        dropdownGroupRef.current &&
        !dropdownGroupRef.current.contains(e.target as Node)
      ) {
        setOpenMenu(null);
      }
      if (
        versionMenuOpen &&
        versionMenuRef.current &&
        !versionMenuRef.current.contains(e.target as Node)
      ) {
        setVersionMenuOpen(false);
      }
    };
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        setOpenMenu(null);
        setVersionMenuOpen(false);
      }
    };
    document.addEventListener('mousedown', onPointerDown);
    window.addEventListener('keydown', onKeyDown);
    return () => {
      document.removeEventListener('mousedown', onPointerDown);
      window.removeEventListener('keydown', onKeyDown);
    };
  }, [openMenu, versionMenuOpen]);

  // Sync `.dark` class on document root
  useEffect(() => {
    const root = document.documentElement;
    if (darkMode) root.classList.add('dark');
    else root.classList.remove('dark');
  }, [darkMode]);

  // Focus search input when opening symbol dropdown
  useEffect(() => {
    if (openMenu === 'symbol') {
      requestAnimationFrame(() => symbolSearchRef.current?.focus());
    }
  }, [openMenu]);

  // Clear focused break when switching symbol or timeframe
  useEffect(() => {
    setFocusedBreakId(null);
  }, [symbol, timeframe]);

  // Keyboard shortcuts on Live Chart view:
  // - Alt+F toggles chart focus/expand mode
  // - Shift+ArrowDown/ArrowUp (or Ctrl+Shift+ArrowDown/Up) steps through live signals even when side rail is hidden/focus mode
  useEffect(() => {
    if (view !== 'chart') return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.altKey && (e.key === 'f' || e.key === 'F')) {
        e.preventDefault();
        setChartFocusMode((v) => !v);
        return;
      }

      // When LiveSignalsSideRail is mounted, it handles Shift+ArrowDown/Up itself (with tab awareness + auto-scroll)
      if (oteDrawerOpen && !chartFocusMode) return;
      if (!e.shiftKey || e.altKey || e.metaKey) return;
      if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return;

      const target = e.target as HTMLElement | null;
      if (
        target &&
        (target.tagName === 'INPUT' ||
          target.tagName === 'TEXTAREA' ||
          target.tagName === 'SELECT' ||
          target.isContentEditable)
      ) {
        return;
      }

      const delta = e.key === 'ArrowDown' ? 1 : -1;
      if (recentSignals.length > 0) {
        e.preventDefault();
        let curIdx = activeHitId
          ? recentSignals.findIndex((s) => s.id === activeHitId || s.dedupeKey === activeHitId)
          : -1;
        if (curIdx < 0) {
          curIdx = recentSignals.findIndex(
            (s) => s.symbol === symbol && s.timeframe === timeframe
          );
        }
        const nextIdx =
          curIdx < 0
            ? delta > 0
              ? 0
              : recentSignals.length - 1
            : (curIdx + delta + recentSignals.length) % recentSignals.length;
        const nextSig = recentSignals[nextIdx];
        if (nextSig) {
          setActiveHitId(nextSig.id);
          setSymbol(nextSig.symbol);
          setTimeframe(nextSig.timeframe);
        }
      } else if (scannerHits.length > 0) {
        e.preventDefault();
        const list = scannerHits.slice(0, 20);
        let curIdx = activeHitId
          ? list.findIndex((h) => h.id === activeHitId || h.dedupeKey === activeHitId)
          : -1;
        if (curIdx < 0) {
          curIdx = list.findIndex((h) => h.symbol === symbol && h.timeframe === timeframe);
        }
        const nextIdx =
          curIdx < 0
            ? delta > 0
              ? 0
              : list.length - 1
            : (curIdx + delta + list.length) % list.length;
        const nextHit = list[nextIdx];
        if (nextHit) {
          setActiveHitId(nextHit.id);
          setSymbol(nextHit.symbol);
          setTimeframe(nextHit.timeframe);
        }
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [view, oteDrawerOpen, chartFocusMode, recentSignals, scannerHits, symbol, timeframe, activeHitId]);

  // Automatically refresh active timeframe on every symbol or timeframe switch, then prefetch remaining timeframes
  useEffect(() => {
    const symInfo = getSymbolInfo(symbol);
    const supportedTfs = symInfo.supportedTimeframes;
    if (supportedTfs && supportedTfs.length > 0 && !supportedTfs.includes(timeframe)) {
      setTimeframe(supportedTfs[0]);
      return;
    }

    let cancelled = false;
    const isSupportedTf = (tf: TimeframeId) => !supportedTfs || supportedTfs.includes(tf);

    const fetchTf = async (tf: TimeframeId, isPrimary: boolean, force = false) => {
      if (!isSupportedTf(tf)) return;
      const key = `${symbol}-${tf}`;
      if ((!force && loadedKeysRef.current.has(key)) || inFlightKeysRef.current.has(key)) return;
      inFlightKeysRef.current.add(key);
      const isInitialLoad = isPrimary && !loadedKeysRef.current.has(key);
      if (isInitialLoad) {
        setLiveLoading(true);
        setLiveError(null);
      } else if (isPrimary) {
        setLiveLoading(false);
        setLiveRefreshing(true);
        setLiveError(null);
      }
      try {
        let res = await fetch(
          `/api/klines?symbol=${encodeURIComponent(symbol)}&interval=${encodeURIComponent(tf)}${force ? '&refresh=1' : ''}`
        );
        let json = await res.json();
        // Automatic fallback retry without refresh=1 if live upstream transiently returns empty/error
        if (!res.ok && force) {
          res = await fetch(
            `/api/klines?symbol=${encodeURIComponent(symbol)}&interval=${encodeURIComponent(tf)}`
          );
          json = await res.json();
        }
        if (!res.ok) throw new Error(json.error || `HTTP ${res.status}`);
        loadedKeysRef.current.add(key);
        setLiveCandlesMap((prev) => ({ ...prev, [key]: json.candles as Candle[] }));
      } catch (err) {
        if (!cancelled && isPrimary && isInitialLoad) {
          setLiveError(err instanceof Error ? err.message : 'Unable to fetch live exchange feed.');
        }
      } finally {
        inFlightKeysRef.current.delete(key);
        if (!cancelled && isPrimary) {
          setLiveLoading(false);
          setLiveRefreshing(false);
        }
      }
    };

    const run = async () => {
      const lowerTfs = getLowerTimeframes(timeframe).filter(isSupportedTf);
      const forcePrimary = symInfo.provider !== 'brsapi';
      // Fetch active timeframe and up to 2 lower timeframes together so cascading CHoCH/BOS overlay loads instantaneously
      const primaryFetches: Array<Promise<void>> = [
        fetchTf(timeframe, true, forcePrimary),
        ...lowerTfs.map((ltf) => fetchTf(ltf, false, forcePrimary)),
      ];
      await Promise.allSettled(primaryFetches);

      if (cancelled) return;
      const primarySet = new Set<TimeframeId>([timeframe, ...lowerTfs]);
      const otherTfs = TIMEFRAME_ORDER.filter(
        (tf) => isSupportedTf(tf) && !primarySet.has(tf) && !loadedKeysRef.current.has(`${symbol}-${tf}`)
      );
      if (otherTfs.length > 0) {
        await Promise.allSettled(otherTfs.map((tf) => fetchTf(tf, false, false)));
      }
    };

    run();

    return () => {
      cancelled = true;
      setLiveRefreshing(false);
    };
  }, [symbol, timeframe]);

  // Live refresh invoked when user clicks Reset / Refresh button (refreshes active TF + 2 lower TFs)
  const refreshLiveActive = useCallback(async () => {
    setFocusedBreakId(null);
    const symInfo = getSymbolInfo(symbol);
    const supportedTfs = symInfo.supportedTimeframes;
    const isSupportedTf = (tf: TimeframeId) => !supportedTfs || supportedTfs.includes(tf);
    const lowerTfs = getLowerTimeframes(timeframe).filter(isSupportedTf);
    const tfsToRefresh: TimeframeId[] = [timeframe, ...lowerTfs].filter(isSupportedTf);
    const activeKey = `${symbol}-${timeframe}`;
    if (inFlightKeysRef.current.has(activeKey)) return;

    setLiveRefreshing(true);
    try {
      await Promise.allSettled(
        tfsToRefresh.map(async (tf) => {
          const key = `${symbol}-${tf}`;
          if (inFlightKeysRef.current.has(key)) return;
          inFlightKeysRef.current.add(key);
          try {
            const res = await fetch(
              `/api/klines?symbol=${encodeURIComponent(symbol)}&interval=${encodeURIComponent(tf)}&refresh=1`
            );
            const json = await res.json();
            if (res.ok && Array.isArray(json.candles) && json.candles.length > 0) {
              loadedKeysRef.current.add(key);
              if (tf === timeframe) setLiveError(null);
              setLiveCandlesMap((prev) => ({ ...prev, [key]: json.candles as Candle[] }));
            }
          } catch {
            // Keep existing candles if silent refresh fails
          } finally {
            inFlightKeysRef.current.delete(key);
          }
        })
      );
    } finally {
      setLiveRefreshing(false);
    }
  }, [symbol, timeframe]);

  // Assemble candles across all 5 timeframes for full MTF awareness
  const candlesByTf = useMemo<Record<TimeframeId, Candle[]>>(() => {
    const base = getCycleCandlesByTimeframe(symbol);
    const merged = { ...base };
    for (const tf of TIMEFRAME_ORDER) {
      const live = liveCandlesMap[`${symbol}-${tf}`];
      if (live && live.length > 20) {
        merged[tf] = live;
      }
    }
    return merged;
  }, [symbol, liveCandlesMap]);

  // Run full deterministic multi-timeframe structure engine
  const mtfContext = useMemo(
    () => buildMultiTimeframeContext(candlesByTf, timeframe, sensitivity),
    [candlesByTf, timeframe, sensitivity]
  );

  const activeAnalysis = mtfContext.analyses[timeframe];
  const latestCandle = activeAnalysis.candles[activeAnalysis.candles.length - 1];
  const prevCandle = activeAnalysis.candles[activeAnalysis.candles.length - 2];
  const lastDeltaPct =
    latestCandle && prevCandle && prevCandle.close > 0
      ? ((latestCandle.close - prevCandle.close) / prevCandle.close) * 100
      : 0;

  // Summarize Higher-Timeframe vs Current-Timeframe trend for the top-bar MTF dropdown
  const activeTfIndex = TIMEFRAME_ORDER.indexOf(timeframe);
  const higherRows = mtfContext.matrix.filter(
    (r) => TIMEFRAME_ORDER.indexOf(r.timeframe) < activeTfIndex
  );
  const htfBullCount = higherRows.filter((r) => r.trend === 'bullish').length;
  const htfBearCount = higherRows.filter((r) => r.trend === 'bearish').length;
  const htfSummary: { label: string; tone: 'bull' | 'bear' | 'mix' } =
    higherRows.length === 0
      ? activeAnalysis.trend === 'bullish'
        ? { label: 'تایم ماکرو: کلاً صعودی', tone: 'bull' }
        : { label: 'تایم ماکرو: کلاً نزولی', tone: 'bear' }
      : htfBullCount === higherRows.length
        ? { label: 'تایم بالاتر: کلاً صعودی', tone: 'bull' }
        : htfBearCount === higherRows.length
          ? { label: 'تایم بالاتر: کلاً نزولی', tone: 'bear' }
          : htfBullCount >= htfBearCount
            ? { label: 'تایم بالاتر: غالباً صعودی', tone: 'mix' }
            : { label: 'تایم بالاتر: غالباً نزولی', tone: 'mix' };

  const activeSymbolMeta = useMemo(() => getSymbolInfo(symbol), [symbol]);
  const relatedPair = useMemo(() => getRelatedPairInfo(symbol), [symbol]);
  const currentTfHit = useMemo(
    () => scannerHits.find((h) => h.symbol === symbol && h.timeframe === timeframe) ?? null,
    [scannerHits, symbol, timeframe]
  );
  const relatedTfHit = useMemo(
    () =>
      relatedPair
        ? scannerHits.find(
            (h) => h.symbol === relatedPair.relatedId && h.timeframe === timeframe
          ) ?? null
        : null,
    [scannerHits, relatedPair, timeframe]
  );

  // Determine the active chart's trading direction for live witness evaluation:
  // prefer active OTE hit direction (if currently in OTE), otherwise current structural trend
  const primaryConfluenceDir = useMemo<'bullish' | 'bearish'>(() => {
    if (currentTfHit) return currentTfHit.direction;
    if (activeAnalysis.oteZones.length > 0 && latestCandle) {
      for (const z of activeAnalysis.oteZones) {
        const lo = Math.min(z.fib618, z.fib786);
        const hi = Math.max(z.fib618, z.fib786);
        if (latestCandle.low <= hi && latestCandle.high >= lo) {
          return z.direction;
        }
      }
    }
    return activeAnalysis.trend === 'bearish' ? 'bearish' : 'bullish';
  }, [currentTfHit, activeAnalysis.oteZones, activeAnalysis.trend, latestCandle]);

  // Keep split witness synced when switching symbols if split view is currently open
  useEffect(() => {
    if (!splitWitnessSymbol) return;
    if (splitWitnessSymbol === symbol) {
      setSplitWitnessSymbol(relatedPair?.relatedId ?? null);
    } else if (
      relatedPair &&
      SYMBOL_CATALOG.find((s) => s.id === splitWitnessSymbol)?.category !== 'indices' &&
      splitWitnessSymbol !== 'BTCUSDT'
    ) {
      setSplitWitnessSymbol(relatedPair.relatedId);
    }
  }, [symbol, relatedPair, splitWitnessSymbol]);

  // Fetch live complementary witness & market-leader confluence (NEAR/BTC, BTC, USDT.D, TOTAL2, TOTAL3)
  useEffect(() => {
    if (view !== 'chart') return;
    const isCryptoOrIndex =
      activeSymbolMeta.category === 'crypto' ||
      activeSymbolMeta.category === 'crypto_btc' ||
      activeSymbolMeta.category === 'indices';
    if (!isCryptoOrIndex) {
      setConfluenceData(null);
      return;
    }

    let cancelled = false;
    const loadConfluence = async () => {
      try {
        const res = await fetch(
          `/api/confluence?symbol=${encodeURIComponent(symbol)}&interval=${encodeURIComponent(timeframe)}&sensitivity=${encodeURIComponent(sensitivity)}&direction=${encodeURIComponent(primaryConfluenceDir)}`
        );
        if (!res.ok) return;
        const json = (await res.json()) as MarketConfluenceSnapshot;
        if (!cancelled && json && Array.isArray(json.witnesses)) {
          setConfluenceData(json);
        }
      } catch {
        // Ignore transient confluence fetch errors
      }
    };

    loadConfluence();
    const id = window.setInterval(loadConfluence, 45_000);
    return () => {
      cancelled = true;
      window.clearInterval(id);
    };
  }, [view, symbol, timeframe, sensitivity, primaryConfluenceDir, activeSymbolMeta.category]);

  // Fetch live candles for the Split-View witness chart whenever split mode is active
  useEffect(() => {
    if (view !== 'chart' || !splitWitnessSymbol) return;
    const key = `${splitWitnessSymbol}-${timeframe}`;
    if (inFlightKeysRef.current.has(key)) return;
    let cancelled = false;
    const loadSplit = async () => {
      const hasCached = Boolean(liveCandlesMap[key]?.length);
      if (!hasCached) setSplitLoading(true);
      inFlightKeysRef.current.add(key);
      try {
        const res = await fetch(
          `/api/klines?symbol=${encodeURIComponent(splitWitnessSymbol)}&interval=${encodeURIComponent(timeframe)}`
        );
        const json = await res.json();
        if (!cancelled && res.ok && Array.isArray(json.candles) && json.candles.length > 0) {
          loadedKeysRef.current.add(key);
          setLiveCandlesMap((prev) => ({ ...prev, [key]: json.candles as Candle[] }));
        }
      } catch {
        // Keep cached candles if any
      } finally {
        inFlightKeysRef.current.delete(key);
        if (!cancelled) setSplitLoading(false);
      }
    };
    loadSplit();
    return () => {
      cancelled = true;
    };
  }, [view, splitWitnessSymbol, timeframe]);

  // Compute analysis + relaxed witness OTE zones for the Split-View secondary chart
  const splitAnalysis = useMemo(() => {
    if (!splitWitnessSymbol) return null;
    const live = liveCandlesMap[`${splitWitnessSymbol}-${timeframe}`];
    if (!live || live.length < 20) return null;
    const base = analyzeMarketStructure(live, timeframe, sensitivity);
    const { witnessZones } = evaluateWitnessOte(live, base);
    return {
      ...base,
      oteZones: witnessZones,
    };
  }, [splitWitnessSymbol, timeframe, sensitivity, liveCandlesMap]);

  const primaryPairWitness = useMemo(
    () => confluenceData?.witnesses.find((w) => w.role === 'pair') ?? null,
    [confluenceData]
  );

  const filteredSymbols = useMemo(() => {
    const q = symbolQuery.trim().toLowerCase();
    return SYMBOL_CATALOG.filter((item) => {
      if (symbolCategory !== 'all' && item.category !== symbolCategory) return false;
      if (!q) return true;
      return (
        item.id.toLowerCase().includes(q) ||
        item.ticker.toLowerCase().includes(q) ||
        item.name.toLowerCase().includes(q) ||
        item.faName.toLowerCase().includes(q)
      );
    });
  }, [symbolCategory, symbolQuery]);

  const toggleOverlay = (key: keyof OverlayVisibility) => {
    setOverlays((prev) => ({ ...prev, [key]: !prev[key] }));
  };

  return (
    <div
      className={`${
        view === 'chart' ? 'h-screen overflow-hidden' : 'min-h-screen'
      } flex flex-col bg-white dark:bg-slate-950 text-slate-900 dark:text-slate-100`}
    >
      {/* Top Bar Contract: Compact Single Row (h-10) — hidden during Chart Focus Mode */}
      {!(view === 'chart' && chartFocusMode) && (
      <header className="h-10 flex items-center justify-between gap-6 px-4 border-b border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-950 shrink-0">
        {/* Zone 1: Single-line wordmark + clickable version changelog popover */}
        <div ref={versionMenuRef} className="relative flex items-center gap-2 shrink-0">
          <button
            type="button"
            onClick={() => setView('chart')}
            className="text-base font-bold tracking-tight text-slate-950 dark:text-white whitespace-nowrap shrink-0 cursor-pointer"
          >
            Structura
          </button>
          <button
            type="button"
            onClick={() => setVersionMenuOpen((v) => !v)}
            aria-expanded={versionMenuOpen}
            title="لیست نسخه‌ها و تغییرات"
            className="inline-flex items-center gap-1 font-mono text-[10px] font-semibold px-1.5 py-0.5 rounded bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-300 border border-slate-200 dark:border-slate-700 hover:border-slate-400 dark:hover:border-slate-500 leading-none transition-colors cursor-pointer"
          >
            <span>{APP_VERSION}</span>
            <ChevronDown
              className={`w-3 h-3 text-slate-400 transition-transform duration-150 ${
                versionMenuOpen ? 'rotate-180' : ''
              }`}
            />
          </button>

          {versionMenuOpen && (
            <div
              dir="rtl"
              className="absolute left-0 top-full mt-1.5 z-40 w-80 rounded-md border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 shadow-xl overflow-hidden text-right"
            >
              <div className="px-3 py-2 border-b border-slate-100 dark:border-slate-800 flex items-center justify-between text-[11px] font-semibold text-slate-800 dark:text-slate-200">
                <span>تاریخچه نسخه‌ها</span>
                <span dir="ltr" className="font-mono text-[10px] text-slate-400">
                  {VERSION_HISTORY.length} versions
                </span>
              </div>
              <div className="max-h-72 overflow-y-auto divide-y divide-slate-100 dark:divide-slate-800">
                {[...VERSION_HISTORY].reverse().map((entry) => {
                  const isCurrent = entry.version === APP_VERSION;
                  return (
                    <div
                      key={entry.version}
                      className={`px-3 py-2.5 text-xs ${
                        isCurrent ? 'bg-slate-50 dark:bg-slate-800/50' : ''
                      }`}
                    >
                      <div className="flex items-center justify-between gap-2 mb-1">
                        <span className="font-semibold text-slate-900 dark:text-slate-100">
                          {entry.label}
                        </span>
                        <span
                          dir="ltr"
                          className={`font-mono text-[10px] px-1.5 py-0.5 rounded ${
                            isCurrent
                              ? 'bg-slate-900 dark:bg-slate-100 text-white dark:text-slate-950 font-semibold'
                              : 'bg-slate-100 dark:bg-slate-800 text-slate-500 dark:text-slate-400'
                          }`}
                        >
                          {entry.version}
                        </span>
                      </div>
                      <p className="text-[11px] leading-relaxed text-slate-600 dark:text-slate-400">
                        {entry.summary}
                      </p>
                    </div>
                  );
                })}
              </div>
            </div>
          )}
        </div>

        {/* Zone 2: Concise single-line navigation links + Theme Toggle */}
        <div className="flex items-center gap-4">
          <nav className="flex items-center gap-5 text-xs font-medium">
            {(
              [
                { id: 'chart', label: 'Live Chart' },
                { id: 'mtf', label: 'MTF Matrix' },
                { id: 'scanner', label: 'OTE Scanner' },
              ] as const
            ).map((item) => (
              <button
                key={item.id}
                type="button"
                onClick={() => setView(item.id)}
                className={`py-1 inline-flex items-center gap-1.5 transition-colors whitespace-nowrap shrink-0 cursor-pointer ${
                  view === item.id
                    ? 'text-slate-950 dark:text-white underline underline-offset-8 decoration-2 font-semibold'
                    : 'text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-100'
                }`}
              >
                <span>{item.label}</span>
                {item.id === 'scanner' && scannerConfig.autoScanEnabled && (
                  <span
                    title="اسکن خودکار تلگرام فعال است"
                    className="w-1.5 h-1.5 rounded-full bg-emerald-500"
                  />
                )}
                {item.id === 'scanner' && scannerHits.length > 0 && (
                  <span className="font-mono text-[10px] px-1.5 py-0.5 rounded bg-slate-100 dark:bg-slate-800 text-slate-700 dark:text-slate-200 leading-none">
                    {scannerHits.length}
                  </span>
                )}
              </button>
            ))}
          </nav>

          {/* Light / Dark Toggle */}
          <button
            type="button"
            onClick={() => setDarkMode((d) => !d)}
            title={darkMode ? 'Switch to light theme' : 'Switch to dark theme'}
            aria-label={darkMode ? 'Switch to light theme' : 'Switch to dark theme'}
            className="p-1 rounded border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-700 dark:text-slate-300 hover:text-slate-950 dark:hover:text-white transition-colors cursor-pointer shrink-0"
          >
            {darkMode ? <Sun className="w-3.5 h-3.5" /> : <Moon className="w-3.5 h-3.5" />}
          </button>
        </div>
      </header>
      )}

      {/* Workspace Control Bar (Strictly Single-Line h-9) — hidden during Chart Focus Mode */}
      {!(view === 'chart' && chartFocusMode) && (
      <div className="h-9 flex flex-nowrap items-center justify-between gap-2 px-3 border-b border-slate-200 dark:border-slate-800 bg-slate-50/70 dark:bg-slate-900/40 shrink-0">
        {/* Left: 3 Cohesive Dropdown Controls (Symbol, Timeframe, MTF Trend Panel) + Live Price */}
        <div ref={dropdownGroupRef} className="flex flex-nowrap items-center gap-1.5 shrink-0">
          {/* Dropdown 1: Categorized & Searchable Symbol Selector (74 Charts) */}
          <div className="relative">
            <button
              type="button"
              onClick={() => setOpenMenu((m) => (m === 'symbol' ? null : 'symbol'))}
              aria-expanded={openMenu === 'symbol'}
              aria-haspopup="listbox"
              className={`inline-flex items-center gap-1.5 px-2 py-1 text-[11px] font-semibold rounded border transition-colors whitespace-nowrap shrink-0 cursor-pointer ${
                openMenu === 'symbol'
                  ? 'border-slate-400 dark:border-slate-500 bg-white dark:bg-slate-900 text-slate-950 dark:text-white'
                  : 'border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-900 dark:text-slate-100 hover:border-slate-300 dark:hover:border-slate-600'
              }`}
            >
              <span className="font-mono tabular-nums">{activeSymbolMeta.ticker}</span>
              <span className="text-[10px] font-normal text-slate-500 dark:text-slate-400 hidden 2xl:inline max-w-[96px] truncate">
                {activeSymbolMeta.faName}
              </span>
              <ChevronDown
                className={`w-3 h-3 text-slate-400 transition-transform duration-150 ${
                  openMenu === 'symbol' ? 'rotate-180' : ''
                }`}
              />
            </button>

            {openMenu === 'symbol' && (
              <div
                role="listbox"
                aria-label="انتخاب نماد"
                className="absolute left-0 top-full mt-1.5 z-30 w-80 sm:w-96 rounded-md border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 shadow-xl overflow-hidden"
              >
                {/* Search Input */}
                <div className="p-2 border-b border-slate-100 dark:border-slate-800">
                  <div className="relative flex items-center">
                    <Search className="w-3.5 h-3.5 text-slate-400 absolute left-2.5 pointer-events-none" />
                    <input
                      ref={symbolSearchRef}
                      type="text"
                      value={symbolQuery}
                      onChange={(e) => setSymbolQuery(e.target.value)}
                      placeholder="جستجوی نماد (BTC، فولاد، خودرو، طلا، TOTAL...)"
                      dir="auto"
                      className="w-full pl-8 pr-7 py-1.5 text-xs rounded border border-slate-200 dark:border-slate-700 bg-slate-50 dark:bg-slate-950 text-slate-900 dark:text-slate-100 placeholder:text-slate-400 focus:outline-none focus:border-slate-400 dark:focus:border-slate-500"
                    />
                    {symbolQuery && (
                      <button
                        type="button"
                        onClick={() => setSymbolQuery('')}
                        aria-label="پاک کردن جستجو"
                        className="absolute right-2 text-slate-400 hover:text-slate-700 dark:hover:text-slate-200 cursor-pointer"
                      >
                        <X className="w-3.5 h-3.5" />
                      </button>
                    )}
                  </div>
                </div>

                {/* Category Filter Tabs */}
                <div
                  dir="rtl"
                  className="flex items-center gap-1 px-2 pt-1.5 pb-1 border-b border-slate-100 dark:border-slate-800 bg-slate-50/70 dark:bg-slate-950/40 overflow-x-auto"
                >
                  {SYMBOL_CATEGORIES.map((cat) => {
                    const isCatActive = symbolCategory === cat.id;
                    return (
                      <button
                        key={cat.id}
                        type="button"
                        onClick={() => setSymbolCategory(cat.id)}
                        className={`px-2 py-1 text-[11px] font-medium rounded transition-colors whitespace-nowrap shrink-0 cursor-pointer ${
                          isCatActive
                            ? 'bg-slate-900 dark:bg-slate-100 text-white dark:text-slate-950'
                            : 'text-slate-600 dark:text-slate-400 hover:bg-slate-200/60 dark:hover:bg-slate-800'
                        }`}
                      >
                        {cat.label}
                      </button>
                    );
                  })}
                </div>

                {/* Scrollable Symbol List */}
                <div className="max-h-72 overflow-y-auto divide-y divide-slate-100/70 dark:divide-slate-800/70">
                  {filteredSymbols.length === 0 ? (
                    <div className="px-4 py-6 text-center text-xs text-slate-400 dark:text-slate-500">
                      نمادی با این عبارت پیدا نشد.
                    </div>
                  ) : (
                    filteredSymbols.map((opt) => {
                      const isActive = opt.id === symbol;
                      return (
                        <button
                          key={opt.id}
                          type="button"
                          role="option"
                          aria-selected={isActive}
                          onClick={() => {
                            setSymbol(opt.id);
                            if (
                              opt.supportedTimeframes &&
                              opt.supportedTimeframes.length > 0 &&
                              !opt.supportedTimeframes.includes(timeframe)
                            ) {
                              setTimeframe(opt.supportedTimeframes[0]);
                            }
                            setOpenMenu(null);
                            setSymbolQuery('');
                          }}
                          className={`w-full flex items-center justify-between gap-2 px-3 py-2 text-xs transition-colors cursor-pointer ${
                            isActive
                              ? 'bg-slate-100 dark:bg-slate-800 text-slate-950 dark:text-white font-semibold'
                              : 'text-slate-700 dark:text-slate-300 hover:bg-slate-50 dark:hover:bg-slate-800/60'
                          }`}
                        >
                          <div className="flex items-center gap-2 min-w-0">
                            <span className="font-mono tabular-nums font-semibold text-slate-900 dark:text-slate-100 shrink-0">
                              {opt.ticker}
                            </span>
                            <span className="text-[10px] text-slate-400 dark:text-slate-500 uppercase tracking-wide shrink-0">
                              {opt.exchange}
                            </span>
                          </div>
                          <div className="flex items-center gap-2 min-w-0">
                            <span
                              dir="rtl"
                              className="text-[11px] font-normal text-slate-500 dark:text-slate-400 truncate"
                            >
                              {opt.faName}
                            </span>
                            {isActive && (
                              <Check className="w-3.5 h-3.5 text-slate-900 dark:text-slate-100 shrink-0" />
                            )}
                          </div>
                        </button>
                      );
                    })
                  )}
                </div>

                {/* Footer Count */}
                <div
                  dir="rtl"
                  className="px-3 py-1.5 border-t border-slate-100 dark:border-slate-800 bg-slate-50/70 dark:bg-slate-950/40 flex items-center justify-between text-[10px] text-slate-400 dark:text-slate-500"
                >
                  <span>نمایش {filteredSymbols.length} از {SYMBOL_CATALOG.length} چارت</span>
                  <span dir="ltr" className="font-mono">Live OHLCV</span>
                </div>
              </div>
            )}
          </div>

          {/* Dropdown 2: Timeframe Selector */}
          <div className="relative">
            <button
              type="button"
              onClick={() => setOpenMenu((m) => (m === 'timeframe' ? null : 'timeframe'))}
              aria-expanded={openMenu === 'timeframe'}
              aria-haspopup="listbox"
              className={`inline-flex items-center gap-1.5 px-2 py-1 text-[11px] font-semibold rounded border transition-colors whitespace-nowrap shrink-0 cursor-pointer ${
                openMenu === 'timeframe'
                  ? 'border-slate-400 dark:border-slate-500 bg-white dark:bg-slate-900 text-slate-950 dark:text-white'
                  : 'border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-900 dark:text-slate-100 hover:border-slate-300 dark:hover:border-slate-600'
              }`}
            >
              <span className="font-mono tabular-nums">{TIMEFRAME_LABELS[timeframe]}</span>
              <span className="text-[10px] font-normal text-slate-500 dark:text-slate-400 hidden xl:inline">
                {TIMEFRAME_FA_LABELS[timeframe]}
              </span>
              <ChevronDown
                className={`w-3 h-3 text-slate-400 transition-transform duration-150 ${
                  openMenu === 'timeframe' ? 'rotate-180' : ''
                }`}
              />
            </button>

            {openMenu === 'timeframe' && (
              <div
                role="listbox"
                aria-label="انتخاب تایم‌فریم"
                className="absolute left-0 top-full mt-1.5 z-30 w-44 rounded-md border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 shadow-lg py-1"
              >
                <div className="px-3 py-1 text-[10px] font-medium text-slate-400 dark:text-slate-500 border-b border-slate-100 dark:border-slate-800 text-right">
                  انتخاب تایم‌فریم
                </div>
                {TIMEFRAMES_TOOLBAR.map((tf) => {
                  const isActive = tf === timeframe;
                  const isSupported =
                    !activeSymbolMeta.supportedTimeframes ||
                    activeSymbolMeta.supportedTimeframes.includes(tf);
                  return (
                    <button
                      key={tf}
                      type="button"
                      role="option"
                      aria-selected={isActive}
                      disabled={!isSupported}
                      title={!isSupported ? 'برای این نماد فقط تایم‌فریم 1D پشتیبانی می‌شود' : undefined}
                      onClick={() => {
                        if (!isSupported) return;
                        setTimeframe(tf);
                        setOpenMenu(null);
                      }}
                      className={`w-full flex items-center justify-between gap-2 px-3 py-2 text-xs transition-colors ${
                        !isSupported
                          ? 'text-slate-300 dark:text-slate-600 cursor-not-allowed'
                          : isActive
                            ? 'bg-slate-100 dark:bg-slate-800 text-slate-950 dark:text-white font-semibold cursor-pointer'
                            : 'text-slate-700 dark:text-slate-300 hover:bg-slate-50 dark:hover:bg-slate-800/60 cursor-pointer'
                      }`}
                    >
                      <div className="flex items-center gap-2">
                        <span className="font-mono tabular-nums w-7 text-left">
                          {TIMEFRAME_LABELS[tf]}
                        </span>
                        <span className="text-[11px] font-normal text-slate-500 dark:text-slate-400">
                          {TIMEFRAME_FA_LABELS[tf]}
                        </span>
                      </div>
                      {isActive && <Check className="w-3.5 h-3.5 text-slate-900 dark:text-slate-100 shrink-0" />}
                    </button>
                  );
                })}
              </div>
            )}
          </div>

          {/* Dropdown 3: Multi-Timeframe Trend Summary & Timeframe Jump Panel */}
          <div className="relative">
            <button
              type="button"
              dir="rtl"
              onClick={() => setOpenMenu((m) => (m === 'mtf' ? null : 'mtf'))}
              aria-expanded={openMenu === 'mtf'}
              aria-haspopup="menu"
              className={`inline-flex items-center gap-1.5 px-2 py-1 text-[11px] font-semibold rounded border transition-colors whitespace-nowrap shrink-0 cursor-pointer ${
                openMenu === 'mtf'
                  ? 'border-slate-400 dark:border-slate-500 bg-white dark:bg-slate-900'
                  : 'border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 hover:border-slate-300 dark:hover:border-slate-600'
              }`}
            >
              <span
                className={`inline-flex items-center gap-1 ${
                  htfSummary.tone === 'bull'
                    ? 'text-emerald-700 dark:text-emerald-400'
                    : htfSummary.tone === 'bear'
                      ? 'text-rose-600 dark:text-rose-400'
                      : 'text-amber-700 dark:text-amber-400'
                }`}
              >
                {htfSummary.tone === 'bull' ? (
                  <ArrowUpRight className="w-3 h-3 shrink-0" />
                ) : htfSummary.tone === 'bear' ? (
                  <ArrowDownRight className="w-3 h-3 shrink-0" />
                ) : null}
                <span>{htfSummary.label}</span>
              </span>
              <ChevronDown
                className={`w-3 h-3 text-slate-400 transition-transform duration-150 shrink-0 ${
                  openMenu === 'mtf' ? 'rotate-180' : ''
                }`}
              />
            </button>

            {openMenu === 'mtf' && (
              <div
                dir="rtl"
                role="menu"
                aria-label="روند تایم‌فریم‌ها"
                className="absolute left-0 top-full mt-1.5 z-30 w-[264px] rounded-md border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 shadow-lg py-1.5 text-[11px]"
              >
                <div className="flex items-center justify-between px-3 pb-1.5 mb-1 border-b border-slate-100 dark:border-slate-800 text-[10px] text-slate-400 dark:text-slate-500">
                  <span>روند تایم‌فریم‌ها</span>
                  <span dir="ltr" className="font-mono">
                    CHoCH M
                  </span>
                </div>
                <div className="px-1.5 space-y-0.5">
                  {mtfContext.matrix.map((row) => {
                    const rowIdx = TIMEFRAME_ORDER.indexOf(row.timeframe);
                    const isCurrent = row.timeframe === timeframe;
                    const roleLabel =
                      rowIdx < activeTfIndex
                        ? 'بالاتر'
                        : rowIdx === activeTfIndex
                          ? 'فعلی'
                          : 'پایین‌تر';
                    const isBull = row.trend === 'bullish';
                    const isBear = row.trend === 'bearish';

                    return (
                      <button
                        key={row.timeframe}
                        type="button"
                        role="menuitem"
                        onClick={() => {
                          setTimeframe(row.timeframe);
                          setOpenMenu(null);
                        }}
                        className={`w-full flex items-center justify-between gap-2 px-2 py-1.5 rounded text-right transition-colors cursor-pointer ${
                          isCurrent
                            ? 'bg-slate-100 dark:bg-slate-800 font-semibold'
                            : 'hover:bg-slate-50 dark:hover:bg-slate-800/50'
                        }`}
                      >
                        <div className="flex items-center gap-1.5">
                          <span
                            dir="ltr"
                            className="font-mono tabular-nums text-[11px] font-semibold text-slate-900 dark:text-slate-100 w-7 text-left"
                          >
                            {row.label}
                          </span>
                          <span
                            className={`text-[10px] ${
                              isCurrent
                                ? 'text-slate-800 dark:text-slate-200 font-medium'
                                : 'text-slate-400 dark:text-slate-500'
                            }`}
                          >
                            {roleLabel}
                          </span>
                        </div>

                        <div className="flex items-center gap-2">
                          {row.protectedLevel !== null && (
                            <span
                              dir="ltr"
                              className="font-mono tabular-nums text-[10px] text-slate-400 dark:text-slate-500"
                              title="سطح تغییر روند (CHoCH M)"
                            >
                              {formatPrice(row.protectedLevel, symbol)}
                            </span>
                          )}
                          <span
                            className={`inline-flex items-center gap-0.5 font-medium ${
                              isBull
                                ? 'text-emerald-700 dark:text-emerald-400'
                                : isBear
                                  ? 'text-rose-600 dark:text-rose-400'
                                  : 'text-amber-700 dark:text-amber-400'
                            }`}
                          >
                            {isBull ? (
                              <ArrowUpRight className="w-3 h-3" />
                            ) : isBear ? (
                              <ArrowDownRight className="w-3 h-3" />
                            ) : null}
                            <span>{isBull ? 'صعودی' : isBear ? 'نزولی' : 'تغییر'}</span>
                          </span>
                        </div>
                      </button>
                    );
                  })}
                </div>
              </div>
            )}
          </div>

          {/* Non-intrusive Paired-Chart & Side-by-Side Split Shortcut */}
          {relatedPair && (() => {
            const isInverse = relatedPair.relation === 'inverse';
            const conf = currentTfHit?.confluence;
            const isStrongConfirm =
              Boolean(primaryPairWitness?.strongOte) ||
              conf?.status === 'strong_ote' ||
              (relatedTfHit !== null &&
                (isInverse
                  ? relatedTfHit.direction !== activeAnalysis.trend
                  : relatedTfHit.direction === activeAnalysis.trend));
            const isWaitingOte =
              !isStrongConfirm &&
              (Boolean(primaryPairWitness?.pendingOte) || conf?.status === 'waiting_ote');
            const witnessOte = primaryPairWitness?.ote;
            const relatedHitBadge = witnessOte && primaryPairWitness?.strongOte
              ? ` · OTE ${witnessOte.direction === 'bullish' ? 'خرید' : 'فروش'} ${Math.round(witnessOte.retracementPct)}%`
              : relatedTfHit
                ? ` · OTE ${relatedTfHit.direction === 'bullish' ? 'خرید' : 'فروش'}`
                : '';
            const tooltipText = primaryPairWitness
              ? `${relatedPair.relatedTicker}: ${primaryPairWitness.verdictFa} — کلیک برای رفتن به چارت`
              : conf?.noteFa
                ? `${conf.noteFa} — کلیک برای بررسی چارت ${relatedPair.relatedTicker}`
                : `${relatedPair.tipFa} — کلیک برای جابه‌جایی سریع به چارت ${relatedPair.relatedTicker}`;

            const toneClass = isStrongConfirm
              ? 'border-emerald-400 dark:border-emerald-600 bg-emerald-50 dark:bg-emerald-950/60 text-emerald-900 dark:text-emerald-200 hover:bg-emerald-100 dark:hover:bg-emerald-950/80'
              : isWaitingOte
                ? 'border-amber-300/80 dark:border-amber-800/80 bg-amber-50/50 dark:bg-amber-950/25 text-amber-800 dark:text-amber-200 hover:bg-amber-50 dark:hover:bg-amber-950/40'
                : isInverse
                  ? 'border-indigo-200 dark:border-indigo-800 bg-indigo-50/70 dark:bg-indigo-950/40 text-indigo-800 dark:text-indigo-200 hover:bg-indigo-100/80 dark:hover:bg-indigo-950/70'
                  : 'border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-700 dark:text-slate-300 hover:border-slate-400 dark:hover:border-slate-500';

            const isSplitOpen = splitWitnessSymbol === relatedPair.relatedId;

            return (
              <div className="inline-flex items-center gap-1 shrink-0">
                <button
                  type="button"
                  dir="rtl"
                  onClick={() => setSymbol(relatedPair.relatedId)}
                  title={tooltipText}
                  className={`inline-flex items-center gap-1 px-2 py-0.5 text-[10.5px] font-medium rounded border transition-colors whitespace-nowrap shrink-0 cursor-pointer ${toneClass}`}
                >
                  <ArrowLeftRight className="w-3 h-3 shrink-0 opacity-80" />
                  <span dir="ltr" className="font-mono font-semibold">
                    {relatedPair.relatedTicker}
                  </span>
                  {isInverse && (
                    <span className="text-[9.5px] opacity-85">(معکوس)</span>
                  )}
                  {relatedHitBadge && (
                    <span className="hidden lg:inline text-[9.5px] font-semibold">
                      {relatedHitBadge}
                    </span>
                  )}
                </button>

                {view === 'chart' && (
                  <button
                    type="button"
                    dir="rtl"
                    onClick={() =>
                      setSplitWitnessSymbol((cur) =>
                        cur ? null : relatedPair.relatedId
                      )
                    }
                    title={`مقایسه هم‌زمان ${activeSymbolMeta.ticker} و ${relatedPair.relatedTicker} کنار هم در یک صفحه`}
                    className={`inline-flex items-center gap-1 px-1.5 py-0.5 text-[10.5px] font-medium rounded border transition-colors whitespace-nowrap shrink-0 cursor-pointer ${
                      isSplitOpen || splitWitnessSymbol
                        ? 'border-blue-400 dark:border-blue-600 bg-blue-50 dark:bg-blue-950/60 text-blue-800 dark:text-blue-200'
                        : 'border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 hover:border-slate-400'
                    }`}
                  >
                    <Columns2 className="w-3 h-3 shrink-0" />
                    <span className="hidden sm:inline">دوچارت</span>
                  </button>
                )}
              </div>
            );
          })()}

          {/* Current Asset Price Summary */}
          {latestCandle && (
            <div className="hidden 2xl:flex items-center gap-1.5 pl-1 font-mono tabular-nums text-[11px]">
              <span className="font-semibold text-slate-950 dark:text-white">
                {formatPrice(latestCandle.close, symbol)}
              </span>
              <span
                className={
                  lastDeltaPct >= 0
                    ? 'text-emerald-700 dark:text-emerald-400'
                    : 'text-rose-600 dark:text-rose-400'
                }
              >
                {lastDeltaPct >= 0 ? '+' : ''}
                {lastDeltaPct.toFixed(2)}%
              </span>
            </div>
          )}
        </div>

        {/* Right: Swing Filter + Single-Line Scrollable Layer Toggles */}
        <div className="flex flex-nowrap items-center gap-2 text-[11px] min-w-0">
          {/* Swing Sensitivity */}
          <div className="flex items-center gap-1 shrink-0">
            <label
              htmlFor="swing-sensitivity"
              className="hidden xl:inline text-slate-500 dark:text-slate-400 whitespace-nowrap"
            >
              Filter
            </label>
            <select
              id="swing-sensitivity"
              value={sensitivity}
              onChange={(e) => setSensitivity(e.target.value as SensitivityMode)}
              className="px-1.5 py-0.5 text-[11px] font-medium rounded border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-900 dark:text-slate-100 focus:outline-none focus:ring-1 focus:ring-slate-900 dark:focus:ring-slate-300 cursor-pointer"
            >
              <option value="strict">Strict</option>
              <option value="balanced">Balanced</option>
              <option value="internal">Internal</option>
            </select>
          </div>

          {/* Overlay toggles (only relevant on Live Chart view) */}
          {view === 'chart' && (
            <div className="hidden md:flex flex-nowrap items-center gap-0.5 overflow-x-auto no-scrollbar min-w-0">
              {(
                [
                  { key: 'swings', label: 'Swings' },
                  { key: 'breaks', label: 'BOS/CHoCH' },
                  { key: 'wavePower', label: 'Power' },
                  { key: 'oteBos', label: 'OTE BOS' },
                  { key: 'oteChoch', label: 'OTE CH' },
                  { key: 'correctiveTrendline', label: 'Trendline' },
                  { key: 'liquiditySweeps', label: 'Sweeps' },
                  { key: 'cycleFrames', label: 'Cycles' },
                ] as Array<{ key: keyof OverlayVisibility; label: string }>
              ).map((ov) => (
                <button
                  key={ov.key}
                  type="button"
                  onClick={() => toggleOverlay(ov.key)}
                  className={`px-1.5 py-0.5 text-[11px] font-medium rounded border transition-colors whitespace-nowrap shrink-0 cursor-pointer ${
                    overlays[ov.key]
                      ? 'border-slate-300 dark:border-slate-600 bg-white dark:bg-slate-800 text-slate-900 dark:text-slate-100'
                      : 'border-transparent text-slate-400 dark:text-slate-500 hover:text-slate-700 dark:hover:text-slate-300'
                  }`}
                >
                  {ov.label}
                </button>
              ))}
            </div>
          )}

          {/* Compact Toggle for Right-Side Live Signals Rail */}
          {view === 'chart' && (
            <button
              type="button"
              dir="rtl"
              onClick={() => setOteDrawerOpen((v) => !v)}
              title="نمایش یا بستن نوار آخرین سیگنال‌های تلگرام کنار چارت"
              className={`inline-flex items-center gap-1 px-2 py-0.5 text-[11px] font-medium rounded border transition-colors whitespace-nowrap shrink-0 cursor-pointer ${
                oteDrawerOpen
                  ? 'border-sky-300 dark:border-sky-700 bg-sky-50 dark:bg-sky-950/50 text-sky-800 dark:text-sky-200'
                  : 'border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-700 dark:text-slate-300 hover:border-slate-400'
              }`}
            >
              <Bell className="w-3 h-3 shrink-0" />
              <span>سیگنال‌ها</span>
              {recentSignals.length > 0 && (
                <span
                  dir="ltr"
                  className="font-mono text-[9.5px] px-1 rounded bg-sky-100 dark:bg-sky-900/70 text-sky-800 dark:text-sky-200 leading-tight"
                >
                  {recentSignals.length}
                </span>
              )}
            </button>
          )}
        </div>
      </div>
      )}

      {/* Live Feed Error Banner (only shown if live exchange call failed) */}
      {liveError && (
        <div className="px-6 py-2 bg-amber-50 dark:bg-amber-950/40 border-b border-amber-200 dark:border-amber-900 flex items-center justify-between gap-4 text-xs text-amber-900 dark:text-amber-200">
          <div className="flex items-center gap-2">
            <AlertCircle className="w-4 h-4 shrink-0" />
            <span>{liveError}</span>
          </div>
          <button
            type="button"
            onClick={() => {
              loadedKeysRef.current.delete(`${symbol}-${timeframe}`);
              refreshLiveActive();
            }}
            className="font-medium underline whitespace-nowrap shrink-0 cursor-pointer"
          >
            Retry
          </button>
        </div>
      )}

      {/* Main Content Viewport */}
      {view === 'chart' && (
        <main className="flex-1 flex flex-col min-h-0">
          {/* Docked OTE Review Bar (appears when inspecting coins from OTE Scanner) */}
          {reviewQueue.length > 0 && activeHitId && (
            <OteChartReviewBar
              queue={reviewQueue}
              activeHitId={activeHitId}
              visitedHitIds={visitedHitIds}
              drawerOpen={oteDrawerOpen}
              telegramConfigured={scannerConfig.configured}
              sendingHitId={quickSendingHitId}
              onToggleDrawer={() => setOteDrawerOpen((v) => !v)}
              onBackToScanner={() => setView('scanner')}
              onSelectHit={(hit) => openHitOnChart(hit)}
              onSendHitToTelegram={handleQuickSendHit}
              onCloseReview={() => {
                setActiveHitId(null);
              }}
            />
          )}

          {/* Chart Canvas + Optional Collapsible OTE Quick Side-Drawer */}
          <div className="flex-1 flex min-h-0">
            {/* Full-Width Interactive Candlestick Canvas (or 50/50 Split Witness View) + Live Witness & MTF Ribbons */}
            <section className="flex-1 flex flex-col min-h-0 min-w-0">
              <div className="relative flex-1 min-h-0 flex min-w-0">
                {/* Primary Chart Pane */}
                <div className="relative flex-1 min-h-0 min-w-0 flex flex-col">
                  {liveLoading && (
                    <div className="absolute inset-0 z-20 flex items-center justify-center bg-white/75 dark:bg-slate-950/75 backdrop-blur-xs">
                      <div className="flex items-center gap-2 text-xs font-medium text-slate-700 dark:text-slate-200">
                        <Loader2 className="w-4 h-4 animate-spin" />
                        <span>
                          Loading live {activeSymbolMeta.ticker} ({TIMEFRAME_LABELS[timeframe]}) candles...
                        </span>
                      </div>
                    </div>
                  )}
                  <CandlestickChart
                    symbol={symbol}
                    timeframe={timeframe}
                    lowerTimeframe={mtfContext.lowerTimeframe}
                    lowerTimeframes={mtfContext.lowerTimeframes}
                    analysis={activeAnalysis}
                    overlayBreaks={mtfContext.overlayBreaks}
                    overlayPendingTargets={mtfContext.overlayPendingTargets}
                    overlayPivots={mtfContext.overlayPivots}
                    htfLevels={mtfContext.htfLevels}
                    overlays={overlays}
                    darkMode={darkMode}
                    focusedBreakId={focusedBreakId}
                    onSelectBreak={(brk) => {
                      setFocusedBreakId(brk.id);
                    }}
                    onResetToLive={refreshLiveActive}
                    isRefreshingLive={liveRefreshing}
                    isFocusMode={chartFocusMode}
                    onToggleFocusMode={() => setChartFocusMode((v) => !v)}
                  />
                </div>

                {/* Optional Live Side-by-Side Split Witness Chart (e.g., NEAR/BTC right beside NEAR/USDT!) */}
                {splitWitnessSymbol && (() => {
                  const splitMeta = getSymbolInfo(splitWitnessSymbol);
                  const splitWitnessInfo =
                    confluenceData?.witnesses.find((w) => w.symbol === splitWitnessSymbol) ?? null;

                  const splitPendingTargets = splitAnalysis
                    ? [
                        splitAnalysis.pendingMajorChoch,
                        splitAnalysis.pendingMinorChoch,
                        splitAnalysis.pendingMajorBos,
                        splitAnalysis.pendingMinorBos,
                      ].filter((t): t is PendingChochTarget => t !== null)
                    : [];

                  return (
                    <div className="relative flex-1 min-h-0 min-w-0 flex flex-col border-l border-slate-200 dark:border-slate-800">
                      <div
                        dir="rtl"
                        className="shrink-0 h-7 px-2.5 border-b border-slate-200 dark:border-slate-800 bg-slate-50/90 dark:bg-slate-900/80 flex items-center justify-between gap-2 text-[10.5px]"
                      >
                        <div className="flex items-center gap-1.5 min-w-0">
                          <span className="text-slate-500 dark:text-slate-400 shrink-0">
                            {splitWitnessInfo?.strongOte ? 'گواه در OTE:' : 'چارت مقابل:'}
                          </span>
                          <span dir="ltr" className="font-mono font-bold text-slate-900 dark:text-white shrink-0">
                            {splitMeta.ticker}
                          </span>
                          <span dir="ltr" className="font-mono text-[9.5px] px-1 py-0.5 rounded bg-slate-200/70 dark:bg-slate-800 text-slate-700 dark:text-slate-300 shrink-0 leading-none">
                            {TIMEFRAME_LABELS[timeframe]}
                          </span>
                          {splitWitnessInfo && (
                            <span
                              className={`truncate font-medium ${
                                splitWitnessInfo.strongOte
                                  ? 'text-emerald-700 dark:text-emerald-300 font-semibold'
                                  : splitWitnessInfo.pendingOte
                                    ? 'text-amber-700 dark:text-amber-300'
                                    : 'text-slate-500 dark:text-slate-400'
                              }`}
                            >
                              {splitWitnessInfo.verdictFa}
                            </span>
                          )}
                        </div>
                        <div className="flex items-center gap-1 shrink-0">
                          <button
                            type="button"
                            onClick={() => {
                              setSymbol(splitWitnessSymbol);
                              setSplitWitnessSymbol(null);
                            }}
                            title="باز کردن این چارت در نمای اصلی"
                            className="px-1.5 py-0.5 rounded border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-950 text-slate-600 dark:text-slate-300 hover:text-slate-950 dark:hover:text-white text-[10px] cursor-pointer"
                          >
                            اصلی
                          </button>
                          <button
                            type="button"
                            onClick={() => setSplitWitnessSymbol(null)}
                            title="بستن مقایسه دوچارت"
                            className="p-0.5 rounded text-slate-400 hover:text-slate-700 dark:hover:text-slate-200 cursor-pointer"
                          >
                            <X className="w-3.5 h-3.5" />
                          </button>
                        </div>
                      </div>

                      <div className="relative flex-1 min-h-0 flex flex-col">
                        {(splitLoading || !splitAnalysis) ? (
                          <div className="flex-1 flex items-center justify-center text-xs text-slate-500 dark:text-slate-400 gap-2">
                            <Loader2 className="w-4 h-4 animate-spin" />
                            <span>در حال بارگذاری چارت مقابل {splitMeta.ticker}...</span>
                          </div>
                        ) : (
                          <CandlestickChart
                            symbol={splitWitnessSymbol}
                            timeframe={timeframe}
                            lowerTimeframe={null}
                            lowerTimeframes={[]}
                            analysis={splitAnalysis}
                            overlayBreaks={splitAnalysis.breaks}
                            overlayPendingTargets={splitPendingTargets}
                            overlayPivots={[]}
                            htfLevels={[]}
                            overlays={{
                              ...overlays,
                              breaks: true,
                              swings: overlays.swings,
                              oteBos: true,
                              oteChoch: true,
                            }}
                            darkMode={darkMode}
                            focusedBreakId={null}
                            onSelectBreak={() => {}}
                          />
                        )}
                      </div>
                    </div>
                  );
                })()}
              </div>

              {/* Tangible Live Market Witness & Confluence Ribbon (Crypto / Indices only — hidden in Focus Mode) */}
              {!chartFocusMode && confluenceData && confluenceData.witnesses.length > 0 && (() => {
                const pairW = confluenceData.witnesses.find((w) => w.role === 'pair') ?? null;
                const leaderWs = confluenceData.witnesses.filter((w) => w.role !== 'pair');
                const dirLabel = confluenceData.primaryDirection === 'bullish' ? 'صعود' : 'ریزش';

                return (
                  <div
                    dir="rtl"
                    className={`shrink-0 h-8 px-3 border-t flex flex-nowrap items-center justify-between gap-2 text-[11px] overflow-x-auto no-scrollbar ${
                      pairW?.strongOte
                        ? 'border-emerald-200 dark:border-emerald-900/80 bg-emerald-50/75 dark:bg-emerald-950/30'
                        : 'border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-950'
                    }`}
                  >
                    {/* Right: Tangible Primary Pair Witness Verdict (ONLY green when witness is ACTUALLY inside OTE!) */}
                    <div className="flex flex-nowrap items-center gap-2 shrink-0">
                      {pairW && (
                        <button
                          type="button"
                          onClick={() =>
                            setSplitWitnessSymbol((cur) =>
                              cur === pairW.symbol ? null : pairW.symbol
                            )
                          }
                          title={`کلیک برای مقایسه هم‌زمان ${activeSymbolMeta.ticker} و ${pairW.ticker} کنار هم`}
                          className={`inline-flex items-center gap-1.5 px-2 py-0.5 rounded border font-medium transition-colors whitespace-nowrap cursor-pointer ${
                            pairW.strongOte
                              ? 'border-emerald-400 dark:border-emerald-600 bg-emerald-100/90 dark:bg-emerald-900/50 text-emerald-950 dark:text-emerald-100'
                              : pairW.pendingOte
                                ? 'border-amber-300/80 dark:border-amber-800/80 bg-amber-50/60 dark:bg-amber-950/30 text-amber-900 dark:text-amber-200 hover:border-amber-400'
                                : 'border-slate-200 dark:border-slate-700 bg-slate-50 dark:bg-slate-900 text-slate-600 dark:text-slate-300 hover:border-slate-400'
                          }`}
                        >
                          <Columns2 className="w-3 h-3 shrink-0 opacity-80" />
                          <span className="font-semibold">
                            {pairW.strongOte ? 'گواه در OTE:' : 'جفت مقابل:'}
                          </span>
                          <span dir="ltr" className="font-mono font-bold">
                            {pairW.ticker}
                          </span>
                          <span>{pairW.verdictFa}</span>
                        </button>
                      )}

                      {!pairW && (
                        <span className="text-[10.5px] font-medium text-slate-500 dark:text-slate-400 whitespace-nowrap">
                          گواه OTE بازار برای {dirLabel}:
                        </span>
                      )}

                      {/* Live Market Leader OTE Chips (ONLY green when actually inside OTE!) */}
                      <div className="flex flex-nowrap items-center gap-1.5 shrink-0">
                        {leaderWs.map((w) => {
                          const shortTicker = w.symbol === 'BTCUSDT' ? 'BTC' : w.ticker;
                          const isSplitSelected = splitWitnessSymbol === w.symbol;
                          const isOppositeOte = Boolean(w.ote) && !w.strongOte;
                          const chipTone = w.strongOte
                            ? 'border-emerald-400 dark:border-emerald-600 bg-emerald-100/80 dark:bg-emerald-950/60 text-emerald-900 dark:text-emerald-200 font-semibold'
                            : isOppositeOte
                              ? 'border-rose-300 dark:border-rose-800 bg-rose-50/70 dark:bg-rose-950/40 text-rose-800 dark:text-rose-300'
                              : w.pendingOte
                                ? 'border-amber-200/90 dark:border-amber-900/70 bg-amber-50/40 dark:bg-amber-950/20 text-amber-800 dark:text-amber-300'
                                : 'border-slate-200 dark:border-slate-800 bg-slate-50/70 dark:bg-slate-900/60 text-slate-500 dark:text-slate-400';

                          return (
                            <button
                              key={w.symbol}
                              type="button"
                              onClick={() =>
                                setSplitWitnessSymbol((cur) =>
                                  cur === w.symbol ? null : w.symbol
                                )
                              }
                              title={`${w.ticker} (${w.faName}): ${w.verdictFa} — کلیک برای مقایسه کنار هم`}
                              className={`inline-flex items-center gap-1 px-1.5 py-0.5 rounded border text-[10.5px] transition-colors whitespace-nowrap cursor-pointer ${chipTone} ${
                                isSplitSelected ? 'ring-1 ring-blue-500' : ''
                              }`}
                            >
                              <span dir="ltr" className="font-mono font-semibold">
                                {shortTicker}
                              </span>
                              {w.relation === 'inverse' && (
                                <span className="text-[9px] opacity-80">معکوس</span>
                              )}
                              {w.trend === 'bullish' ? (
                                <ArrowUpRight className="w-3 h-3 shrink-0" />
                              ) : w.trend === 'bearish' ? (
                                <ArrowDownRight className="w-3 h-3 shrink-0" />
                              ) : (
                                <span className="text-[9px]">•</span>
                              )}
                              {w.strongOte && w.ote ? (
                                <span
                                  dir="ltr"
                                  className="font-mono text-[9px] font-bold px-1 rounded bg-emerald-600 text-white leading-tight"
                                >
                                  OTE {Math.round(w.ote.retracementPct)}%
                                </span>
                              ) : w.pendingOte ? (
                                <span className="text-[9px] opacity-85">نرسیده</span>
                              ) : null}
                            </button>
                          );
                        })}
                      </div>
                    </div>

                    {/* Left: Confirmed OTE Witness Score */}
                    <span className="hidden lg:inline-flex items-center gap-1 text-[10px] font-medium text-slate-500 dark:text-slate-400 whitespace-nowrap shrink-0">
                      <span>گواه در OTE ({TIMEFRAME_LABELS[timeframe]}):</span>
                      <strong
                        dir="ltr"
                        className={`font-mono ${
                          confluenceData.alignedCount > 0
                            ? 'text-emerald-700 dark:text-emerald-400'
                            : 'text-slate-500 dark:text-slate-400'
                        }`}
                      >
                        {confluenceData.alignedCount}/{confluenceData.totalCount}
                      </strong>
                    </span>
                  </div>
                );
              })()}

              {/* Bottom Multi-Timeframe Quick Alignment Strip (Strictly Single-Line h-8 — hidden during Focus Mode) */}
              {!chartFocusMode && (
              <div className="shrink-0 h-8 border-t border-slate-200 dark:border-slate-800 bg-slate-50/60 dark:bg-slate-900/40 px-3 flex flex-nowrap items-center justify-between gap-3 overflow-x-auto no-scrollbar">
                <div className="flex flex-nowrap items-center gap-x-4 text-[11px] shrink-0">
                  <span className="font-medium text-slate-500 dark:text-slate-400 whitespace-nowrap">
                    MTF
                  </span>
                  {mtfContext.matrix.map((row) => {
                    const isCurrent = row.timeframe === timeframe;
                    const tone =
                      row.trend === 'bullish'
                        ? 'text-emerald-700 dark:text-emerald-400'
                        : row.trend === 'bearish'
                          ? 'text-rose-600 dark:text-rose-400'
                          : 'text-amber-700 dark:text-amber-400';

                    return (
                      <button
                        key={row.timeframe}
                        type="button"
                        onClick={() => setTimeframe(row.timeframe)}
                        className={`inline-flex items-center gap-1 font-mono tabular-nums transition-opacity cursor-pointer whitespace-nowrap ${
                          isCurrent
                            ? 'font-semibold text-slate-950 dark:text-white underline underline-offset-4'
                            : 'text-slate-600 dark:text-slate-400 hover:text-slate-950 dark:hover:text-white'
                        }`}
                      >
                        <span>{row.label}</span>
                        <span className={`inline-flex items-center font-sans ${tone}`}>
                          {row.trend === 'bullish' ? (
                            <ArrowUpRight className="w-3 h-3" />
                          ) : row.trend === 'bearish' ? (
                            <ArrowDownRight className="w-3 h-3" />
                          ) : null}
                          <span className="capitalize">{row.trend}</span>
                        </span>
                      </button>
                    );
                  })}
                </div>

                <div className="hidden xl:block text-[10px] text-slate-500 dark:text-slate-400 whitespace-nowrap shrink-0">
                  Drag to pan · Scroll to zoom · Double-click axis to reset
                </div>
              </div>
              )}
            </section>

            {/* Interactive Resizable & Collapsible Live Signals Rail on Right Edge of Chart */}
            {!chartFocusMode && oteDrawerOpen && (
              <div className="flex shrink-0 min-h-0">
                {/* Touch-friendly drag resizer + 1-tap collapse handle */}
                <div
                  role="separator"
                  aria-orientation="vertical"
                  aria-label="تغییر عرض فهرست سیگنال‌ها"
                  data-testid="signal-rail-resizer"
                  onPointerDown={(e) => handleSideRailResizeStart(e, false)}
                  title="بکشید برای تغییر عرض ستون سیگنال‌ها"
                  className={`relative w-5 sm:w-3.5 shrink-0 flex flex-col items-center justify-center gap-1.5 border-l border-slate-200 dark:border-slate-800 cursor-col-resize touch-none select-none transition-colors ${
                    isResizingRail
                      ? 'bg-sky-100/90 dark:bg-sky-900/50'
                      : 'bg-slate-50/90 dark:bg-slate-900/80 hover:bg-slate-100 dark:hover:bg-slate-800/80'
                  }`}
                >
                  <button
                    type="button"
                    data-rail-toggle="true"
                    data-testid="signal-rail-collapse-btn"
                    onClick={(e) => {
                      e.stopPropagation();
                      setOteDrawerOpen(false);
                    }}
                    title="جمع کردن فهرست سیگنال‌ها"
                    aria-label="جمع کردن فهرست سیگنال‌ها"
                    className="w-5 sm:w-3.5 h-9 rounded-sm flex items-center justify-center text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white hover:bg-slate-200/80 dark:hover:bg-slate-700/80 cursor-pointer"
                  >
                    <ChevronRight className="w-3.5 h-3.5" />
                  </button>
                  <GripVertical className="w-3.5 h-3.5 text-slate-400 dark:text-slate-500 pointer-events-none" />
                </div>

                <LiveSignalsSideRail
                  signals={recentSignals}
                  fallbackHits={scannerHits}
                  activeSymbol={symbol}
                  activeTimeframe={timeframe}
                  autoScanEnabled={scannerConfig.autoScanEnabled}
                  reviewQueue={reviewQueue}
                  activeHitId={activeHitId}
                  visitedHitIds={visitedHitIds}
                  width={effectiveSideRailWidth}
                  onSelectSignal={openSignalOnChart}
                  onSelectHit={(hit) => openHitOnChart(hit)}
                  onClose={() => setOteDrawerOpen(false)}
                />
              </div>
            )}

            {/* Collapsed Right-Edge Handle (Docked outside chart so right price axis stays 100% unobstructed) */}
            {!chartFocusMode && !oteDrawerOpen && (
              <div
                role="button"
                tabIndex={0}
                data-testid="signal-rail-expand-handle"
                aria-label="باز کردن فهرست سیگنال‌ها"
                title="برای باز کردن فهرست سیگنال‌ها ضربه بزنید یا به چپ بکشید"
                onPointerDown={(e) => handleSideRailResizeStart(e, true)}
                onKeyDown={(e) => {
                  if (e.key === 'Enter' || e.key === ' ') {
                    e.preventDefault();
                    setOteDrawerOpen(true);
                  }
                }}
                className={`w-6 shrink-0 border-l border-slate-200 dark:border-slate-800 flex flex-col items-center justify-center gap-1.5 cursor-pointer touch-none select-none transition-colors ${
                  isResizingRail
                    ? 'bg-sky-100 dark:bg-sky-900/60'
                    : 'bg-slate-50/95 dark:bg-slate-900/90 hover:bg-sky-50 dark:hover:bg-slate-800'
                }`}
              >
                <ChevronLeft className="w-3.5 h-3.5 text-sky-600 dark:text-sky-400 shrink-0" />
                <Bell className="w-3 h-3 text-slate-500 dark:text-slate-400 shrink-0" />
                {(recentSignals.length > 0 || scannerHits.length > 0) && (
                  <span
                    dir="ltr"
                    className="font-mono text-[9px] font-bold px-0.5 rounded bg-sky-100 dark:bg-sky-900/70 text-sky-800 dark:text-sky-200 leading-tight"
                  >
                    {recentSignals.length || scannerHits.length}
                  </span>
                )}
              </div>
            )}
          </div>
        </main>
      )}

      {view === 'mtf' && (
        <main className="flex-1 bg-white dark:bg-slate-950">
          <MtfMatrixView
            symbol={symbol}
            activeTimeframe={timeframe}
            matrix={mtfContext.matrix}
            onSelectTimeframe={(tf) => {
              setTimeframe(tf);
              setView('chart');
            }}
          />
        </main>
      )}

      {view === 'scanner' && (
        <main className="flex-1 bg-white dark:bg-slate-950">
          <OteScannerView
            config={scannerConfig}
            hits={scannerHits}
            visitedHitIds={visitedHitIds}
            lastViewedHitId={lastViewedHitId}
            filterMode={scannerFilterMode}
            filterTf={scannerFilterTf}
            searchQuery={scannerSearchQuery}
            onlyUnseen={scannerOnlyUnseen}
            onFilterModeChange={setScannerFilterMode}
            onFilterTfChange={setScannerFilterTf}
            onSearchQueryChange={setScannerSearchQuery}
            onOnlyUnseenChange={setScannerOnlyUnseen}
            onClearVisited={() => {
              setVisitedHitIds(new Set());
              setLastViewedHitId(null);
            }}
            onRefreshState={() => fetchScannerState(true)}
            onConfigUpdated={(nextConfig) => setScannerConfig(nextConfig)}
            onHitsUpdated={(nextHits, nextConfig, nextSignals) => {
              setScannerHits(nextHits);
              setScannerConfig(nextConfig);
              if (nextSignals) setRecentSignals(nextSignals);
            }}
            onOpenChart={(hit, filteredQueue) => openHitOnChart(hit, filteredQueue)}
            onJumpToPair={(pairSym, tf) => {
              setSymbol(pairSym);
              setTimeframe(tf);
              setView('chart');
            }}
          />
        </main>
      )}

    </div>
  );
}
