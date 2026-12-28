import { OriginHuntBadge } from './OriginHuntBadge';
import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  ArrowDownRight,
  ArrowRight,
  ArrowUpRight,
  Bell,
  Check,
  ChevronLeft,
  ChevronRight,
  Loader2,
  PanelRightClose,
  PanelRightOpen,
  Send,
  X,
} from 'lucide-react';
import { OteScanHit, TelegramSignalLog } from '../types/market';

interface OteChartReviewBarProps {
  queue: OteScanHit[];
  activeHitId: string | null;
  visitedHitIds: Set<string>;
  drawerOpen: boolean;
  telegramConfigured: boolean;
  sendingHitId: string | null;
  onToggleDrawer: () => void;
  onBackToScanner: () => void;
  onSelectHit: (hit: OteScanHit) => void;
  onSendHitToTelegram: (hit: OteScanHit) => void;
  onCloseReview: () => void;
}

export const OteChartReviewBar: React.FC<OteChartReviewBarProps> = ({
  queue,
  activeHitId,
  visitedHitIds,
  drawerOpen,
  telegramConfigured,
  sendingHitId,
  onToggleDrawer,
  onBackToScanner,
  onSelectHit,
  onSendHitToTelegram,
  onCloseReview,
}) => {
  const currentIndex = useMemo(
    () => queue.findIndex((h) => h.id === activeHitId),
    [queue, activeHitId]
  );
  const currentHit = currentIndex >= 0 ? queue[currentIndex] : null;
  const hasPrev = currentIndex > 0;
  const hasNext = currentIndex >= 0 && currentIndex < queue.length - 1;
  const visitedInQueueCount = useMemo(
    () => queue.filter((h) => visitedHitIds.has(h.id)).length,
    [queue, visitedHitIds]
  );

  // Keyboard shortcuts: Alt+ArrowRight (Prev) / Alt+ArrowLeft (Next)
  useEffect(() => {
    if (!queue.length) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (!e.altKey) return;
      if (e.key === 'ArrowLeft' && hasNext) {
        e.preventDefault();
        onSelectHit(queue[currentIndex + 1]);
      } else if (e.key === 'ArrowRight' && hasPrev) {
        e.preventDefault();
        onSelectHit(queue[currentIndex - 1]);
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [queue, currentIndex, hasNext, hasPrev, onSelectHit]);

  if (!queue.length || !currentHit) return null;

  const isBuy = currentHit.direction === 'bullish';
  const badgeTone =
    currentHit.kind === 'BOS'
      ? isBuy
        ? 'text-blue-700 dark:text-blue-300 bg-blue-50 dark:bg-blue-950/50 border-blue-200 dark:border-blue-800'
        : 'text-orange-700 dark:text-orange-300 bg-orange-50 dark:bg-orange-950/50 border-orange-200 dark:border-orange-800'
      : isBuy
        ? 'text-teal-700 dark:text-teal-300 bg-teal-50 dark:bg-teal-950/50 border-teal-200 dark:border-teal-800'
        : 'text-violet-700 dark:text-violet-300 bg-violet-50 dark:bg-violet-950/50 border-violet-200 dark:border-violet-800';

  return (
    <div
      dir="rtl"
      className="shrink-0 h-9 px-3 border-b border-blue-200/80 dark:border-blue-900/70 bg-blue-50/60 dark:bg-slate-900/90 flex flex-nowrap items-center justify-between gap-2 text-[11px] overflow-x-auto no-scrollbar"
    >
      {/* Right side: Back to OTE List + Prev/Next Navigation + Compact Summary */}
      <div className="flex flex-nowrap items-center gap-1.5 shrink-0">
        <button
          type="button"
          onClick={onBackToScanner}
          className="inline-flex items-center gap-1 px-2 py-1 rounded bg-slate-900 dark:bg-white text-white dark:text-slate-950 font-medium hover:bg-slate-800 dark:hover:bg-slate-200 transition-colors cursor-pointer whitespace-nowrap shrink-0"
        >
          <ArrowRight className="w-3 h-3 shrink-0" />
          <span>لیست OTE</span>
        </button>

        <div className="inline-flex items-center rounded border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-950 overflow-hidden shrink-0">
          <button
            type="button"
            disabled={!hasPrev}
            onClick={() => hasPrev && onSelectHit(queue[currentIndex - 1])}
            title="نماد قبلی در لیست OTE (Alt + →)"
            className="inline-flex items-center gap-0.5 px-1.5 py-1 text-slate-700 dark:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800 disabled:opacity-35 disabled:cursor-not-allowed transition-colors cursor-pointer whitespace-nowrap"
          >
            <ChevronRight className="w-3.5 h-3.5" />
            <span className="hidden sm:inline">قبلی</span>
          </button>

          <span
            dir="ltr"
            className="px-2 py-1 border-x border-slate-200 dark:border-slate-700 font-mono text-[11px] font-semibold text-slate-800 dark:text-slate-100 tabular-nums whitespace-nowrap"
          >
            {currentIndex + 1}/{queue.length}
          </span>

          <button
            type="button"
            disabled={!hasNext}
            onClick={() => hasNext && onSelectHit(queue[currentIndex + 1])}
            title="نماد بعدی در لیست OTE (Alt + ←)"
            className="inline-flex items-center gap-0.5 px-1.5 py-1 text-slate-700 dark:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800 disabled:opacity-35 disabled:cursor-not-allowed transition-colors cursor-pointer whitespace-nowrap"
          >
            <span className="hidden sm:inline">بعدی</span>
            <ChevronLeft className="w-3.5 h-3.5" />
          </button>
        </div>

        {/* Active Hit Compact Summary */}
        <div className="hidden sm:flex flex-nowrap items-center gap-1.5 pr-1 shrink-0">
          <span dir="ltr" className="font-mono font-bold text-slate-900 dark:text-white whitespace-nowrap">
            {currentHit.ticker}
          </span>
          <span
            dir="ltr"
            className="font-mono text-[10px] px-1.5 py-0.5 rounded bg-white dark:bg-slate-800 border border-slate-200 dark:border-slate-700 text-slate-700 dark:text-slate-200 whitespace-nowrap"
          >
            {currentHit.tfLabel}
          </span>
          <span className={`inline-flex items-center gap-1 px-1.5 py-0.5 rounded border text-[10px] font-medium whitespace-nowrap ${badgeTone}`}>
            {isBuy ? <ArrowUpRight className="w-3 h-3 shrink-0" /> : <ArrowDownRight className="w-3 h-3 shrink-0" />}
            <span dir="ltr" className="font-mono">
              {currentHit.label}
            </span>
            <span>{isBuy ? 'خرید' : 'فروش'}</span>
            <span dir="ltr" className="font-mono opacity-80">
              {currentHit.retracementPct.toFixed(0)}%
            </span>
          </span>
          {currentHit.comparison && (
            <span
              title={`ایمپالس ${currentHit.comparison.impulsePower.toFixed(1)} در برابر اصلاح ${currentHit.comparison.pullbackPower.toFixed(1)} (${currentHit.comparison.powerRatio.toFixed(1)}×)`}
              className={`hidden md:inline-flex items-center gap-1 px-1.5 py-0.5 rounded border text-[10px] font-medium whitespace-nowrap ${
                currentHit.comparison.grade === 'A+' || currentHit.comparison.grade === 'A'
                  ? 'border-emerald-300 dark:border-emerald-700 bg-emerald-50 dark:bg-emerald-950/50 text-emerald-800 dark:text-emerald-300'
                  : currentHit.comparison.grade === 'B'
                    ? 'border-amber-300 dark:border-amber-700 bg-amber-50 dark:bg-amber-950/50 text-amber-800 dark:text-amber-300'
                    : 'border-rose-300 dark:border-rose-700 bg-rose-50 dark:bg-rose-950/50 text-rose-800 dark:text-rose-300'
              }`}
            >
              <strong dir="ltr" className="font-mono">
                {currentHit.comparison.grade} {currentHit.comparison.score}
              </strong>
              <span dir="ltr" className="font-mono opacity-90">
                · {currentHit.comparison.impulsePower.toFixed(1)}
                {currentHit.comparison.dominantSide === 'pullback'
                  ? '<'
                  : currentHit.comparison.dominantSide === 'balanced'
                    ? '≈'
                    : '>'}
                {currentHit.comparison.pullbackPower.toFixed(1)} ({currentHit.comparison.powerRatio.toFixed(1)}×)
              </span>
            </span>
          )}
          <span className="hidden lg:inline text-[10px] text-slate-500 dark:text-slate-400 whitespace-nowrap">
            ({visitedInQueueCount}/{queue.length} دیده‌شده)
          </span>
        </div>
      </div>

      {/* Left side: Quick Telegram Send + Collapsible Quick List Toggle + Close */}
      <div className="flex flex-nowrap items-center gap-1 shrink-0">
        {telegramConfigured && (
          <button
            type="button"
            disabled={sendingHitId === currentHit.id}
            onClick={() => onSendHitToTelegram(currentHit)}
            className={`inline-flex items-center gap-1 px-2 py-1 rounded border text-[11px] font-medium transition-colors cursor-pointer whitespace-nowrap ${
              currentHit.notifiedTelegram
                ? 'border-emerald-200 dark:border-emerald-800 bg-emerald-50 dark:bg-emerald-950/40 text-emerald-700 dark:text-emerald-300'
                : 'border-sky-200 dark:border-sky-800 bg-white dark:bg-slate-950 text-sky-700 dark:text-sky-300 hover:bg-sky-50 dark:hover:bg-sky-950/40'
            }`}
          >
            {sendingHitId === currentHit.id ? (
              <Loader2 className="w-3 h-3 animate-spin" />
            ) : currentHit.notifiedTelegram ? (
              <Check className="w-3 h-3" />
            ) : (
              <Send className="w-3 h-3" />
            )}
            <span>{currentHit.notifiedTelegram ? 'ارسال شد' : 'تلگرام'}</span>
          </button>
        )}

        <button
          type="button"
          onClick={onToggleDrawer}
          className={`inline-flex items-center gap-1 px-2 py-1 rounded border text-[11px] font-medium transition-colors cursor-pointer whitespace-nowrap ${
            drawerOpen
              ? 'border-blue-300 dark:border-blue-700 bg-blue-100/80 dark:bg-blue-950/60 text-blue-900 dark:text-blue-200'
              : 'border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-950 text-slate-700 dark:text-slate-200 hover:border-slate-400'
          }`}
        >
          {drawerOpen ? (
            <PanelRightClose className="w-3.5 h-3.5" />
          ) : (
            <PanelRightOpen className="w-3.5 h-3.5" />
          )}
          <span>نوار کنار</span>
        </button>

        <button
          type="button"
          onClick={onCloseReview}
          title="بستن نوار مرور OTE"
          className="p-1 rounded text-slate-400 hover:text-slate-700 dark:hover:text-slate-200 hover:bg-white/70 dark:hover:bg-slate-800 transition-colors cursor-pointer shrink-0"
        >
          <X className="w-3.5 h-3.5" />
        </button>
      </div>
    </div>
  );
};

function formatCompactAgo(ts: number, now: number): string {
  const diffSec = Math.max(0, Math.floor((now - ts) / 1000));
  if (diffSec < 60) return 'الان';
  const mins = Math.floor(diffSec / 60);
  if (mins < 60) return `${mins}د`;
  const hrs = Math.floor(mins / 60);
  if (hrs < 24) return `${hrs}س`;
  const days = Math.floor(hrs / 24);
  return `${days}ر`;
}

function levelShortTag(lvl: 1 | 2 | 3): string {
  return lvl === 3 ? '786' : lvl === 2 ? '705' : '618';
}

interface LiveSignalsSideRailProps {
  signals: TelegramSignalLog[];
  fallbackHits: OteScanHit[];
  activeSymbol: string;
  activeTimeframe: string;
  autoScanEnabled: boolean;
  reviewQueue: OteScanHit[];
  activeHitId: string | null;
  visitedHitIds: Set<string>;
  width?: number;
  onSelectSignal: (sig: TelegramSignalLog) => void;
  onSelectHit: (hit: OteScanHit) => void;
  onClose: () => void;
}

export const LiveSignalsSideRail: React.FC<LiveSignalsSideRailProps> = ({
  signals,
  fallbackHits,
  activeSymbol,
  activeTimeframe,
  autoScanEnabled,
  reviewQueue,
  activeHitId,
  visitedHitIds,
  width = 168,
  onSelectSignal,
  onSelectHit,
  onClose,
}) => {
  const isCompactWidth = width < 130;
  const hasReviewQueue = reviewQueue.length > 0 && Boolean(activeHitId);
  const [tab, setTab] = useState<'signals' | 'queue'>('signals');
  const [onlyUnseen, setOnlyUnseen] = useState(false);
  const [nowTick, setNowTick] = useState(() => Date.now());
  const activeItemRef = useRef<HTMLButtonElement | null>(null);
  const activeSignalRef = useRef<HTMLButtonElement | null>(null);
  const lastSelectedIdRef = useRef<string | null>(null);

  // Refresh relative timestamps every 30s
  useEffect(() => {
    const id = window.setInterval(() => setNowTick(Date.now()), 30_000);
    return () => window.clearInterval(id);
  }, []);

  // Automatically fall back to signals tab when review queue closes
  useEffect(() => {
    if (!hasReviewQueue && tab === 'queue') {
      setTab('signals');
    }
  }, [hasReviewQueue, tab]);

  const visibleQueueItems = useMemo(() => {
    return reviewQueue.filter((h) => {
      if (onlyUnseen && visitedHitIds.has(h.id) && h.id !== activeHitId) return false;
      return true;
    });
  }, [reviewQueue, onlyUnseen, visitedHitIds, activeHitId]);

  const unseenCount = useMemo(
    () => reviewQueue.filter((h) => !visitedHitIds.has(h.id)).length,
    [reviewQueue, visitedHitIds]
  );

  // Auto-scroll active signal or review item smoothly into view
  useEffect(() => {
    if (tab === 'queue') {
      activeItemRef.current?.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
    } else {
      activeSignalRef.current?.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
    }
  }, [activeHitId, activeSymbol, activeTimeframe, tab]);

  // Keyboard navigation: Shift+ArrowDown / Shift+ArrowUp (also works with Ctrl+Shift+ArrowDown/Up)
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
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

      if (tab === 'queue' && hasReviewQueue && visibleQueueItems.length > 0) {
        e.preventDefault();
        let curIdx = visibleQueueItems.findIndex((h) => h.id === activeHitId);
        if (curIdx < 0) {
          curIdx = visibleQueueItems.findIndex(
            (h) => h.symbol === activeSymbol && h.timeframe === activeTimeframe
          );
        }
        const nextIdx =
          curIdx < 0
            ? delta > 0
              ? 0
              : visibleQueueItems.length - 1
            : (curIdx + delta + visibleQueueItems.length) % visibleQueueItems.length;
        const nextHit = visibleQueueItems[nextIdx];
        if (nextHit) {
          lastSelectedIdRef.current = nextHit.id;
          onSelectHit(nextHit);
        }
        return;
      }

      if (signals.length > 0) {
        e.preventDefault();
        let curIdx = lastSelectedIdRef.current
          ? signals.findIndex(
              (s) =>
                s.id === lastSelectedIdRef.current &&
                s.symbol === activeSymbol &&
                s.timeframe === activeTimeframe
            )
          : -1;
        if (curIdx < 0) {
          curIdx = signals.findIndex(
            (s) => s.symbol === activeSymbol && s.timeframe === activeTimeframe
          );
        }
        const nextIdx =
          curIdx < 0
            ? delta > 0
              ? 0
              : signals.length - 1
            : (curIdx + delta + signals.length) % signals.length;
        const nextSig = signals[nextIdx];
        if (nextSig) {
          lastSelectedIdRef.current = nextSig.id;
          onSelectSignal(nextSig);
        }
        return;
      }

      const fallbackList = fallbackHits.slice(0, 20);
      if (fallbackList.length > 0) {
        e.preventDefault();
        let curIdx = fallbackList.findIndex(
          (h) => h.symbol === activeSymbol && h.timeframe === activeTimeframe
        );
        const nextIdx =
          curIdx < 0
            ? delta > 0
              ? 0
              : fallbackList.length - 1
            : (curIdx + delta + fallbackList.length) % fallbackList.length;
        const nextHit = fallbackList[nextIdx];
        if (nextHit) {
          lastSelectedIdRef.current = nextHit.id;
          onSelectHit(nextHit);
        }
      }
    };

    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [
    tab,
    hasReviewQueue,
    visibleQueueItems,
    activeHitId,
    signals,
    fallbackHits,
    activeSymbol,
    activeTimeframe,
    onSelectSignal,
    onSelectHit,
  ]);

  return (
    <aside
      dir="rtl"
      data-testid="live-signals-side-rail"
      style={{ width: `${width}px` }}
      className="shrink-0 bg-white dark:bg-slate-950 flex flex-col min-h-0 min-w-0 overflow-hidden select-none"
    >
      {/* Ultra-Compact Header */}
      <div className={`${isCompactWidth ? 'px-1.5' : 'px-2'} py-1.5 border-b border-slate-200 dark:border-slate-800 bg-slate-50/75 dark:bg-slate-900/60 shrink-0`}>
        <div className="flex items-center justify-between gap-1">
          {hasReviewQueue ? (
            <div className="flex items-center gap-0.5 bg-slate-200/70 dark:bg-slate-800 p-0.5 rounded text-[10px]">
              <button
                type="button"
                onClick={() => setTab('signals')}
                className={`px-1.5 py-0.5 rounded transition-colors cursor-pointer ${
                  tab === 'signals'
                    ? 'bg-white dark:bg-slate-950 text-slate-900 dark:text-white font-semibold shadow-xs'
                    : 'text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'
                }`}
              >
                سیگنال ({signals.length})
              </button>
              <button
                type="button"
                onClick={() => setTab('queue')}
                className={`px-1.5 py-0.5 rounded transition-colors cursor-pointer ${
                  tab === 'queue'
                    ? 'bg-white dark:bg-slate-950 text-slate-900 dark:text-white font-semibold shadow-xs'
                    : 'text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'
                }`}
              >
                لیست ({reviewQueue.length})
              </button>
            </div>
          ) : (
            <div
              title="جابه‌جایی سریع با کیبورد: Shift + ↓ (بعدی) و Shift + ↑ (قبلی) یا Ctrl + Shift + ↓/↑"
              className="flex items-center gap-1 min-w-0 text-[10.5px] font-semibold text-slate-900 dark:text-slate-100"
            >
              <Bell className="w-3 h-3 text-sky-600 dark:text-sky-400 shrink-0" />
              <span className="truncate">سیگنال‌ها</span>
              {autoScanEnabled && (
                <span
                  title="رصد لایو فعال است"
                  className="w-1.5 h-1.5 rounded-full bg-emerald-500 shrink-0"
                />
              )}
              {signals.length > 0 && (
                <span
                  dir="ltr"
                  className="font-mono text-[9.5px] text-slate-500 dark:text-slate-400"
                >
                  {signals.length}
                </span>
              )}
            </div>
          )}

          <button
            type="button"
            onClick={onClose}
            title="جمع کردن فهرست سیگنال‌ها"
            aria-label="جمع کردن فهرست سیگنال‌ها"
            className="p-1 rounded text-slate-400 hover:text-slate-700 dark:hover:text-slate-200 hover:bg-slate-200/60 dark:hover:bg-slate-800 cursor-pointer shrink-0"
          >
            <PanelRightClose className="w-3.5 h-3.5" />
          </button>
        </div>

        {tab === 'queue' && hasReviewQueue && (
          <div className="mt-1 flex items-center justify-between gap-1 text-[9.5px]">
            <span className="text-slate-500 dark:text-slate-400">
              مانده: <strong className="text-slate-800 dark:text-slate-200">{unseenCount}</strong>
            </span>
            <button
              type="button"
              onClick={() => setOnlyUnseen((v) => !v)}
              className={`px-1 py-0.5 rounded border transition-colors cursor-pointer ${
                onlyUnseen
                  ? 'border-blue-300 dark:border-blue-700 bg-blue-50 dark:bg-blue-950/50 text-blue-700 dark:text-blue-300 font-medium'
                  : 'border-slate-200 dark:border-slate-700 text-slate-600 dark:text-slate-400'
              }`}
            >
              {onlyUnseen ? 'همه' : 'دیده‌نشده'}
            </button>
          </div>
        )}
      </div>

      {/* Tab 1: Chronological Live Telegram Signals (Newest at Top) */}
      {tab === 'signals' && (
        <div className="flex-1 overflow-y-auto divide-y divide-slate-100 dark:divide-slate-800/80">
          {signals.length > 0 ? (
            signals.map((sig) => {
              const hasExactSelected =
                Boolean(activeHitId) &&
                signals.some((s) => s.id === activeHitId || s.dedupeKey === activeHitId);
              const isCurrent = hasExactSelected
                ? sig.id === activeHitId || sig.dedupeKey === activeHitId
                : sig.symbol === activeSymbol && sig.timeframe === activeTimeframe;
              const isBuy = sig.direction === 'bullish';
              const zoneColor =
                sig.kind === 'BOS'
                  ? isBuy
                    ? 'text-blue-600 dark:text-blue-400'
                    : 'text-orange-600 dark:text-orange-400'
                  : isBuy
                    ? 'text-teal-600 dark:text-teal-400'
                    : 'text-violet-600 dark:text-violet-400';

              const powerHint =
                sig.impulsePower !== undefined && sig.pullbackPower !== undefined
                  ? ` | قدرت ${sig.impulsePower.toFixed(1)} به ${sig.pullbackPower.toFixed(1)}`
                  : '';
              const confHint = sig.confluence
                ? `\n${sig.confluence.noteFa}${sig.confluence.marketSummaryFa ? `\nبازار: ${sig.confluence.marketSummaryFa}` : ''}`
                : '';

              return (
                <button
                  key={sig.id}
                  ref={isCurrent ? activeSignalRef : null}
                  type="button"
                  onClick={() => {
                    lastSelectedIdRef.current = sig.id;
                    onSelectSignal(sig);
                  }}
                  title={`${sig.ticker} (${sig.faName}) · ${sig.tfLabel} · ${sig.label} ${isBuy ? 'خرید' : 'فروش'} · سطح 0.${levelShortTag(sig.touchLevel)} (${sig.retracementPct.toFixed(0)}%)${powerHint}${confHint}`}
                  className={`w-full text-right ${isCompactWidth ? 'px-1.5 py-1.5' : 'px-2 py-1.5'} transition-colors cursor-pointer border-r-2 ${
                    isCurrent
                      ? 'border-r-sky-500 bg-sky-50/85 dark:bg-sky-950/35'
                      : sig.confluence?.status === 'strong_ote'
                        ? 'border-r-emerald-500 bg-emerald-50/35 dark:bg-emerald-950/15 hover:bg-emerald-50/70 dark:hover:bg-emerald-950/30'
                        : 'border-r-transparent hover:bg-slate-50 dark:hover:bg-slate-900/60'
                  }`}
                >
                  <div className="flex items-center justify-between gap-1">
                    <span className="inline-flex items-center gap-1 min-w-0">
                      <span
                        dir="ltr"
                        className={`font-mono ${isCompactWidth ? 'text-[10px]' : 'text-[10.5px]'} font-semibold truncate ${
                          isCurrent
                            ? 'text-sky-950 dark:text-white'
                            : 'text-slate-900 dark:text-slate-100'
                        }`}
                      >
                        {sig.ticker}
                      </span>
                      {sig.decision === 'confirm' && (
                        <span
                          title={sig.journalRegistered ? 'تأیید و ثبت‌شده در ژورنال' : 'تأیید شده'}
                          className="text-[8.5px] font-bold px-1 rounded bg-emerald-100 dark:bg-emerald-900/60 text-emerald-700 dark:text-emerald-300 shrink-0 leading-tight"
                        >
                          {sig.journalRegistered ? '✓J' : '✓'}
                        </span>
                      )}
                      {sig.decision === 'reject' && (
                        <span
                          title="رد شده"
                          className="text-[8.5px] font-bold px-1 rounded bg-rose-100 dark:bg-rose-900/60 text-rose-700 dark:text-rose-300 shrink-0 leading-tight"
                        >
                          ✕
                        </span>
                      )}
                    </span>
                    <span
                      dir="ltr"
                      className="font-mono text-[9.5px] font-semibold px-1 py-0.5 rounded bg-slate-100 dark:bg-slate-800 text-slate-700 dark:text-slate-300 shrink-0 leading-none"
                    >
                      {sig.tfLabel}
                    </span>
                  </div>

                  <div className="mt-0.5 flex items-center justify-between gap-1 text-[9.5px]">
                    <span className={`inline-flex items-center gap-0.5 font-medium min-w-0 ${zoneColor}`}>
                      {isBuy ? (
                        <ArrowUpRight className="w-2.5 h-2.5 shrink-0" />
                      ) : (
                        <ArrowDownRight className="w-2.5 h-2.5 shrink-0" />
                      )}
                      <span dir="ltr" className="font-mono shrink-0">
                        {sig.label === 'OTE CH M'
                          ? 'CH M'
                          : sig.label === 'OTE CH m'
                            ? 'CH m'
                            : sig.kind === 'BOS'
                              ? 'BOS'
                              : 'CH'}
                      </span>
                      {!isCompactWidth && (
                        <span
                          dir="ltr"
                          className="font-mono text-[8.5px] px-1 rounded bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-300 shrink-0"
                        >
                          {levelShortTag(sig.touchLevel)}
                        </span>
                      )}
                      {!isCompactWidth &&
                        sig.impulsePower !== undefined &&
                        sig.pullbackPower !== undefined && (
                          <span
                            dir="ltr"
                            className="font-mono text-[8.5px] text-emerald-700 dark:text-emerald-400 truncate"
                          >
                            {sig.impulsePower.toFixed(1)}&gt;{sig.pullbackPower.toFixed(1)}
                          </span>
                        )}
                    </span>
                    <span className="text-[9px] text-slate-400 dark:text-slate-500 whitespace-nowrap shrink-0">
                      {formatCompactAgo(sig.sentAt, nowTick)}
                    </span>
                  </div>

                  <OriginHuntBadge hit={sig} />
                  {sig.confluence && (sig.confluence.status === 'strong_ote' || (sig.confluence.alignedLeaders ?? 0) > 0) && (
                    <div className="mt-0.5 flex items-center justify-between gap-1 text-[8.5px]">
                      {sig.confluence.status === 'strong_ote' && sig.confluence.shortTag ? (
                        <span className="px-1 py-0.5 rounded leading-none font-semibold truncate bg-emerald-100 dark:bg-emerald-900/60 text-emerald-800 dark:text-emerald-200">
                          {sig.confluence.shortTag}
                        </span>
                      ) : (
                        <span className="text-[8.5px] text-slate-400 dark:text-slate-500 truncate">
                          گواه بازار در OTE
                        </span>
                      )}
                      {sig.confluence.totalLeaders && (sig.confluence.alignedLeaders ?? 0) > 0 ? (
                        <span
                          dir="ltr"
                          className="font-mono text-[8.5px] font-semibold text-emerald-700 dark:text-emerald-400 shrink-0"
                        >
                          {sig.confluence.alignedLeaders}/{sig.confluence.totalLeaders} OTE
                        </span>
                      ) : null}
                    </div>
                  )}
                </button>
              );
            })
          ) : (
            <div className="flex flex-col">
              <div className="px-2 py-2.5 text-[10px] leading-relaxed text-slate-500 dark:text-slate-400 text-center border-b border-slate-100 dark:border-slate-800">
                فقط سیگنال‌های فعال در ناحیه OTE با ایمپالس سریع‌تر از اصلاح نمایش داده می‌شوند.
              </div>
              {fallbackHits.length > 0 && (
                <>
                  <div className="px-2 py-1 text-[9.5px] font-medium text-slate-400 dark:text-slate-500 bg-slate-50/70 dark:bg-slate-900/40">
                    فعال در OTE ({fallbackHits.length})
                  </div>
                  {fallbackHits.slice(0, 20).map((hit) => {
                    const isCurrent =
                      hit.symbol === activeSymbol && hit.timeframe === activeTimeframe;
                    const isBuy = hit.direction === 'bullish';
                    const zoneColor =
                      hit.kind === 'BOS'
                        ? isBuy
                          ? 'text-blue-600 dark:text-blue-400'
                          : 'text-orange-600 dark:text-orange-400'
                        : isBuy
                          ? 'text-teal-600 dark:text-teal-400'
                          : 'text-violet-600 dark:text-violet-400';

                    return (
                      <button
                        key={hit.id}
                        type="button"
                        onClick={() => onSelectHit(hit)}
                        title={
                          hit.confluence
                            ? `${hit.ticker} (${hit.faName}) · ${hit.tfLabel}\n${hit.confluence.noteFa}`
                            : `${hit.ticker} (${hit.faName}) · ${hit.tfLabel}`
                        }
                        className={`w-full text-right ${isCompactWidth ? 'px-1.5' : 'px-2'} py-1.5 transition-colors cursor-pointer border-r-2 ${
                          isCurrent
                            ? 'border-r-blue-500 bg-blue-50/75 dark:bg-blue-950/30'
                            : 'border-r-transparent hover:bg-slate-50 dark:hover:bg-slate-900/60'
                        }`}
                      >
                        <div className="flex items-center justify-between gap-1">
                          <span className="inline-flex items-center gap-0.5 min-w-0">
                            <span
                              dir="ltr"
                              className="font-mono text-[10.5px] font-semibold text-slate-900 dark:text-slate-100 truncate"
                            >
                              {hit.ticker}
                            </span>
                            {hit.confluence?.status === 'strong_ote' ? (
                              <span className="text-[9px] leading-none shrink-0">🔥</span>
                            ) : hit.confluence?.relation === 'inverse' ? (
                              <span className="text-[9px] leading-none text-indigo-600 dark:text-indigo-400 shrink-0">
                                ⇄
                              </span>
                            ) : null}
                          </span>
                          <span
                            dir="ltr"
                            className="font-mono text-[9.5px] font-semibold px-1 py-0.5 rounded bg-slate-100 dark:bg-slate-800 text-slate-700 dark:text-slate-300 shrink-0 leading-none"
                          >
                            {hit.tfLabel}
                          </span>
                        </div>
                        <OriginHuntBadge hit={hit} />
                        <div className="mt-0.5 flex items-center justify-between gap-1 text-[9.5px]">
                          <span className={`inline-flex items-center gap-0.5 font-medium min-w-0 ${zoneColor}`}>
                            {isBuy ? (
                              <ArrowUpRight className="w-2.5 h-2.5 shrink-0" />
                            ) : (
                              <ArrowDownRight className="w-2.5 h-2.5 shrink-0" />
                            )}
                            <span dir="ltr" className="font-mono shrink-0">
                              {hit.label === 'OTE CH M'
                                ? 'CH M'
                                : hit.label === 'OTE CH m'
                                  ? 'CH m'
                                  : hit.kind === 'BOS'
                                    ? 'BOS'
                                    : 'CH'}
                            </span>
                            {!isCompactWidth && hit.comparison && (
                              <span
                                dir="ltr"
                                className="font-mono text-[8.5px] text-emerald-700 dark:text-emerald-400 truncate"
                              >
                                {hit.comparison.impulsePower.toFixed(1)}&gt;{hit.comparison.pullbackPower.toFixed(1)}
                              </span>
                            )}
                          </span>
                          <span dir="ltr" className="font-mono text-[9px] text-slate-400 dark:text-slate-500 shrink-0">
                            {hit.retracementPct.toFixed(0)}%
                          </span>
                        </div>
                      </button>
                    );
                  })}
                </>
              )}
            </div>
          )}
        </div>
      )}

      {/* Tab 2: Active OTE Scanner Review Queue */}
      {tab === 'queue' && hasReviewQueue && (
        <div className="flex-1 overflow-y-auto divide-y divide-slate-100 dark:divide-slate-800/80">
          {visibleQueueItems.map((hit) => {
            const isActive = hit.id === activeHitId;
            const isSeen = visitedHitIds.has(hit.id);
            const isBuy = hit.direction === 'bullish';
            const zoneColor =
              hit.kind === 'BOS'
                ? isBuy
                  ? 'text-blue-600 dark:text-blue-400'
                  : 'text-orange-600 dark:text-orange-400'
                : isBuy
                  ? 'text-teal-600 dark:text-teal-400'
                  : 'text-violet-600 dark:text-violet-400';

            return (
              <button
                key={hit.id}
                ref={isActive ? activeItemRef : null}
                type="button"
                onClick={() => onSelectHit(hit)}
                className={`w-full text-right px-2 py-1.5 transition-colors cursor-pointer border-r-2 ${
                  isActive
                    ? 'border-r-blue-600 dark:border-r-blue-400 bg-blue-50/80 dark:bg-blue-950/35'
                    : isSeen
                      ? 'border-r-emerald-500/60 bg-slate-50/45 dark:bg-slate-900/25 hover:bg-slate-100/70 dark:hover:bg-slate-900/60'
                      : 'border-r-transparent hover:bg-slate-50 dark:hover:bg-slate-900/50'
                }`}
              >
                <div className="flex items-center justify-between gap-1">
                  <div className="flex items-center gap-0.5 min-w-0">
                    {isSeen && !isActive && (
                      <Check className="w-2.5 h-2.5 text-emerald-600 dark:text-emerald-400 shrink-0" />
                    )}
                    <span
                      dir="ltr"
                      className={`font-mono text-[10.5px] font-semibold truncate ${
                        isActive
                          ? 'text-blue-950 dark:text-white'
                          : isSeen
                            ? 'text-slate-500 dark:text-slate-400'
                            : 'text-slate-900 dark:text-slate-100'
                      }`}
                    >
                      {hit.ticker}
                    </span>
                  </div>
                  <span
                    dir="ltr"
                    className="font-mono text-[9.5px] font-semibold px-1 py-0.5 rounded bg-slate-100 dark:bg-slate-800 text-slate-700 dark:text-slate-300 shrink-0 leading-none"
                  >
                    {hit.tfLabel}
                  </span>
                </div>
                <OriginHuntBadge hit={hit} />

                <div className="mt-0.5 flex items-center justify-between gap-1 text-[9.5px]">
                  <span className={`inline-flex items-center gap-0.5 font-medium ${zoneColor}`}>
                    {isBuy ? (
                      <ArrowUpRight className="w-2.5 h-2.5 shrink-0" />
                    ) : (
                      <ArrowDownRight className="w-2.5 h-2.5 shrink-0" />
                    )}
                    <span dir="ltr" className="font-mono">
                      {hit.kind === 'BOS' ? 'BOS' : 'CH'}
                    </span>
                  </span>
                  <span dir="ltr" className="font-mono text-[9px] text-slate-500 dark:text-slate-400">
                    {hit.retracementPct.toFixed(0)}%
                  </span>
                </div>
              </button>
            );
          })}
        </div>
      )}
    </aside>
  );
};

