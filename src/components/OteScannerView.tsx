import { OriginHuntBadge } from './OriginHuntBadge';
import React, { useMemo, useState } from 'react';
import {
  AlertCircle,
  ArrowDownRight,
  ArrowLeftRight,
  ArrowUpRight,
  Bell,
  Check,
  CheckCircle2,
  Eye,
  EyeOff,
  ExternalLink,
  Loader2,
  Radar,
  RotateCcw,
  Save,
  Search,
  Send,
  Trash2,
} from 'lucide-react';
import {
  OteMarketScope,
  OteScanHit,
  SensitivityMode,
  SymbolId,
  TelegramScannerConfig,
  TelegramSignalLog,
  TimeframeId,
} from '../types/market';
import { formatPrice, TIMEFRAME_LABELS } from '../engine/marketStructure';
import { SYMBOL_CATALOG, SYMBOL_CATEGORIES, type SymbolCategory } from '../engine/symbolCatalog';

const ALL_TIMEFRAMES: TimeframeId[] = ['1d', '4h', '30m', '15m', '5m'];

export type OteFilterMode = 'all' | 'top' | 'buy' | 'sell' | 'bos' | 'choch';

interface OteScannerViewProps {
  config: TelegramScannerConfig;
  hits: OteScanHit[];
  visitedHitIds: Set<string>;
  lastViewedHitId: string | null;
  filterMode: OteFilterMode;
  filterTf: 'all' | TimeframeId;
  searchQuery: string;
  onlyUnseen: boolean;
  onFilterModeChange: (mode: OteFilterMode) => void;
  onFilterTfChange: (tf: 'all' | TimeframeId) => void;
  onSearchQueryChange: (q: string) => void;
  onOnlyUnseenChange: (v: boolean) => void;
  onClearVisited: () => void;
  onRefreshState: () => Promise<void>;
  onConfigUpdated: (nextConfig: TelegramScannerConfig) => void;
  onHitsUpdated: (
    nextHits: OteScanHit[],
    nextConfig: TelegramScannerConfig,
    nextSignals?: TelegramSignalLog[]
  ) => void;
  onOpenChart: (hit: OteScanHit, filteredQueue: OteScanHit[]) => void;
  onJumpToPair?: (symbol: SymbolId, timeframe: TimeframeId) => void;
}

export const OteScannerView: React.FC<OteScannerViewProps> = ({
  config,
  hits,
  visitedHitIds,
  lastViewedHitId,
  filterMode,
  filterTf,
  searchQuery,
  onlyUnseen,
  onFilterModeChange,
  onFilterTfChange,
  onSearchQueryChange,
  onOnlyUnseenChange,
  onClearVisited,
  onConfigUpdated,
  onHitsUpdated,
  onOpenChart,
  onJumpToPair,
}) => {
  const [botTokenInput, setBotTokenInput] = useState('');
  const [chatIdInput, setChatIdInput] = useState(config.chatId);
  const [showToken, setShowToken] = useState(false);

  const [autoScanEnabled, setAutoScanEnabled] = useState(config.autoScanEnabled);
  const [intervalSec, setIntervalSec] = useState(config.intervalSec);
  const [selectedTimeframes, setSelectedTimeframes] = useState<TimeframeId[]>(config.timeframes);
  const [marketScope, setMarketScope] = useState<OteMarketScope>(config.marketScope);
  const [includeBos, setIncludeBos] = useState(config.includeBos);
  const [includeChoch, setIncludeChoch] = useState(config.includeChoch);
  const [sensitivity, setSensitivity] = useState<SensitivityMode>(config.sensitivity);

  const [saving, setSaving] = useState(false);
  const [testing, setTesting] = useState(false);
  const [scanning, setScanning] = useState(false);
  const [sendingHitId, setSendingHitId] = useState<string | null>(null);
  const [clearingHistory, setClearingHistory] = useState(false);
  const [feedback, setFeedback] = useState<{ tone: 'ok' | 'err'; text: string } | null>(null);
  const [filterCategory, setFilterCategory] = useState<'all' | SymbolCategory>('all');
  const lastViewedRowRef = React.useRef<HTMLTableRowElement | null>(null);

  // Smoothly scroll back to the last inspected row when returning from Live Chart
  React.useEffect(() => {
    if (!lastViewedHitId) return;
    const timer = window.setTimeout(() => {
      lastViewedRowRef.current?.scrollIntoView({ behavior: 'smooth', block: 'center' });
    }, 60);
    return () => window.clearTimeout(timer);
  }, [lastViewedHitId]);

  // Keep chatId synced on initial load if server already had env vars
  React.useEffect(() => {
    if (!chatIdInput && config.chatId) {
      setChatIdInput(config.chatId);
    }
  }, [config.chatId, chatIdInput]);

  React.useEffect(() => {
    setAutoScanEnabled(config.autoScanEnabled);
    setIntervalSec(config.intervalSec);
    setSelectedTimeframes(config.timeframes);
    setMarketScope(config.marketScope);
    setIncludeBos(config.includeBos);
    setIncludeChoch(config.includeChoch);
    setSensitivity(config.sensitivity);
  }, [
    config.autoScanEnabled,
    config.intervalSec,
    config.timeframes,
    config.marketScope,
    config.includeBos,
    config.includeChoch,
    config.sensitivity,
  ]);

  const toggleTimeframe = (tf: TimeframeId) => {
    setSelectedTimeframes((prev) => {
      if (prev.includes(tf)) {
        if (prev.length === 1) return prev; // Keep at least one TF
        return prev.filter((item) => item !== tf);
      }
      return [...prev, tf];
    });
  };

  const handleSaveConfig = async (overrideAutoScan?: boolean) => {
    setSaving(true);
    setFeedback(null);
    try {
      const hasNewCreds = Boolean(botTokenInput.trim() && chatIdInput.trim());
      const nextAuto =
        overrideAutoScan !== undefined
          ? overrideAutoScan
          : !config.configured && hasNewCreds
            ? true
            : autoScanEnabled;
      const payload: Record<string, unknown> = {
        chatId: chatIdInput.trim(),
        autoScanEnabled: nextAuto,
        intervalSec,
        timeframes: selectedTimeframes,
        marketScope,
        includeBos,
        includeChoch,
        sensitivity,
      };
      if (botTokenInput.trim()) {
        payload.botToken = botTokenInput.trim();
      }

      const res = await fetch('/api/telegram/config', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload),
      });
      const json = await res.json();
      if (!res.ok) {
        setFeedback({ tone: 'err', text: json.error || 'خطا در ذخیره تنظیمات تلگرام.' });
        return false;
      }

      const savedCfg = json.config as TelegramScannerConfig;
      onConfigUpdated(savedCfg);
      if (botTokenInput.trim()) {
        setBotTokenInput('');
      }
      setFeedback({
        tone: 'ok',
        text: savedCfg.autoScanEnabled
          ? 'تنظیمات ذخیره شد و رصد لایو کل بازار (ارسال تک‌به‌تک هر نماد به تلگرام) فعال است.'
          : 'تنظیمات تلگرام و اسکنر با موفقیت ذخیره شد.',
      });
      return true;
    } catch {
      setFeedback({ tone: 'err', text: 'خطا در ارتباط با سرور.' });
      return false;
    } finally {
      setSaving(false);
    }
  };

  const handleTestTelegram = async () => {
    setTesting(true);
    setFeedback(null);
    try {
      const payload: Record<string, unknown> = {};
      if (botTokenInput.trim()) payload.botToken = botTokenInput.trim();
      if (chatIdInput.trim()) payload.chatId = chatIdInput.trim();

      const res = await fetch('/api/telegram/test', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload),
      });
      const json = await res.json();
      if (json.config) {
        onConfigUpdated(json.config as TelegramScannerConfig);
      }
      if (!res.ok) {
        setFeedback({ tone: 'err', text: json.error || 'ارسال پیام تست ناموفق بود.' });
        return;
      }
      if (botTokenInput.trim()) setBotTokenInput('');
      setFeedback({ tone: 'ok', text: json.message || 'پیام تست با موفقیت به تلگرام ارسال شد.' });
    } catch {
      setFeedback({ tone: 'err', text: 'خطا در ارتباط با سرور برای تست تلگرام.' });
    } finally {
      setTesting(false);
    }
  };

  const handleClearCredentials = async () => {
    setSaving(true);
    setFeedback(null);
    try {
      const res = await fetch('/api/telegram/config', { method: 'DELETE' });
      const json = await res.json();
      if (res.ok && json.config) {
        onConfigUpdated(json.config as TelegramScannerConfig);
        setBotTokenInput('');
        setChatIdInput('');
        setAutoScanEnabled(false);
        setFeedback({ tone: 'ok', text: 'اطلاعات تلگرام از حافظه سرور پاک شد.' });
      }
    } catch {
      setFeedback({ tone: 'err', text: 'خطا در حذف تنظیمات تلگرام.' });
    } finally {
      setSaving(false);
    }
  };

  const handleScanNow = async () => {
    setScanning(true);
    setFeedback(null);
    try {
      // Save any pending scanner preference edits first (without failing if Telegram isn't set yet)
      await fetch('/api/telegram/config', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          ...(botTokenInput.trim() ? { botToken: botTokenInput.trim() } : {}),
          ...(chatIdInput.trim() ? { chatId: chatIdInput.trim() } : {}),
          intervalSec,
          timeframes: selectedTimeframes,
          marketScope,
          includeBos,
          includeChoch,
          sensitivity,
        }),
      }).catch(() => null);

      const res = await fetch('/api/ote-scanner/scan', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ sendAlerts: false }),
      });
      const json = await res.json();
      if (!res.ok) {
        setFeedback({ tone: 'err', text: json.error || 'خطا در اجرای اسکن بازار.' });
        return;
      }
      onHitsUpdated(
        json.hits as OteScanHit[],
        json.config as TelegramScannerConfig,
        Array.isArray(json.signals) ? (json.signals as TelegramSignalLog[]) : undefined
      );
      if (botTokenInput.trim()) setBotTokenInput('');

      const sec = ((json.durationMs ?? 0) / 1000).toFixed(1);
      const hitCount = Array.isArray(json.hits) ? json.hits.length : 0;
      const notified = Number(json.notifiedNow ?? 0);
      setFeedback({
        tone: 'ok',
        text:
          notified > 0
            ? `اسکن ${json.scannedPairs} چارت در ${sec} ثانیه کامل شد — ${hitCount} نماد در ناحیه OTE یافت شد و ${notified} هشدار جدید به تلگرام ارسال شد.`
            : `اسکن ${json.scannedPairs} چارت در ${sec} ثانیه کامل شد — ${hitCount} نماد در ناحیه OTE یافت شد.`,
      });
    } catch {
      setFeedback({ tone: 'err', text: 'خطا در ارتباط با سرور هنگام اسکن بازار.' });
    } finally {
      setScanning(false);
    }
  };

  const handleSendSingleHit = async (hit: OteScanHit) => {
    if (!config.configured) {
      setFeedback({ tone: 'err', text: 'ابتدا Bot Token و Chat ID تلگرام را در باکس بالا ثبت کنید.' });
      return;
    }
    setSendingHitId(hit.id);
    setFeedback(null);
    try {
      const res = await fetch('/api/ote-scanner/notify-hit', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ hitId: hit.id }),
      });
      const json = await res.json();
      if (!res.ok) {
        setFeedback({ tone: 'err', text: json.error || 'ارسال به تلگرام ناموفق بود.' });
        return;
      }
      const updated = hits.map((h) => (h.id === hit.id ? { ...h, notifiedTelegram: true } : h));
      onHitsUpdated(
        updated,
        json.config as TelegramScannerConfig,
        Array.isArray(json.signals) ? (json.signals as TelegramSignalLog[]) : undefined
      );
      setFeedback({ tone: 'ok', text: `هشدار ${hit.ticker} (${hit.tfLabel}) به تلگرام ارسال شد.` });
    } catch {
      setFeedback({ tone: 'err', text: 'خطا در ارسال پیام به تلگرام.' });
    } finally {
      setSendingHitId(null);
    }
  };

  const handleClearHistory = async () => {
    setClearingHistory(true);
    try {
      const res = await fetch('/api/ote-scanner/clear-history', { method: 'POST' });
      const json = await res.json();
      if (res.ok) {
        onHitsUpdated(json.hits as OteScanHit[], json.config as TelegramScannerConfig);
        setFeedback({ tone: 'ok', text: 'تاریخچه ارسال‌های قبلی ریست شد؛ در اسکن بعدی دوباره ارسال می‌شوند.' });
      }
    } finally {
      setClearingHistory(false);
    }
  };

  const filteredHits = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    return hits
      .filter((hit) => {
        if (onlyUnseen && visitedHitIds.has(hit.id)) return false;
        if (filterMode === 'top') {
          const g = hit.comparison?.grade;
          if (g !== 'A+' && g !== 'A') return false;
        }
        if (filterMode === 'buy' && hit.direction !== 'bullish') return false;
        if (filterMode === 'sell' && hit.direction !== 'bearish') return false;
        if (filterMode === 'bos' && hit.kind !== 'BOS') return false;
        if (filterMode === 'choch' && hit.kind !== 'CHoCH') return false;
        if (filterTf !== 'all' && hit.timeframe !== filterTf) return false;
        if (filterCategory !== 'all' && hit.category !== filterCategory) return false;
        if (q) {
          return (
            hit.symbol.toLowerCase().includes(q) ||
            hit.ticker.toLowerCase().includes(q) ||
            hit.faName.toLowerCase().includes(q)
          );
        }
        return true;
      })
      .sort((a, b) => {
        if (!!a.returnHunt !== !!b.returnHunt) return a.returnHunt ? -1 : 1;
        if (b.detectedAt !== a.detectedAt) return b.detectedAt - a.detectedAt;
        const confA = a.confluence?.status === 'strong_ote' ? 1 : 0;
        const confB = b.confluence?.status === 'strong_ote' ? 1 : 0;
        if (confB !== confA) return confB - confA;
        const scoreDiff = (b.comparison?.score ?? 0) - (a.comparison?.score ?? 0);
        if (scoreDiff !== 0) return scoreDiff;
        if (a.touchType !== b.touchType) return a.touchType === 'inside' ? -1 : 1;
        const distDiff = Math.abs(a.retracementPct - 70.5) - Math.abs(b.retracementPct - 70.5);
        if (Math.abs(distDiff) > 1e-6) return distDiff;
        return a.dedupeKey.localeCompare(b.dedupeKey);
      });
  }, [hits, filterMode, filterTf, filterCategory, searchQuery, onlyUnseen, visitedHitIds]);

  const topGradeCount = useMemo(
    () => hits.filter((h) => h.comparison?.grade === 'A+' || h.comparison?.grade === 'A').length,
    [hits]
  );

  const seenCount = useMemo(
    () => hits.filter((h) => visitedHitIds.has(h.id)).length,
    [hits, visitedHitIds]
  );
  const unseenCount = Math.max(0, hits.length - seenCount);

  const buyCount = useMemo(() => hits.filter((h) => h.direction === 'bullish').length, [hits]);
  const sellCount = useMemo(() => hits.filter((h) => h.direction === 'bearish').length, [hits]);

  const lastScanText = config.lastScanAt
    ? new Date(config.lastScanAt).toLocaleTimeString('fa-IR', {
        hour: '2-digit',
        minute: '2-digit',
        second: '2-digit',
      })
    : 'هنوز اسکن نشده';

  return (
    <div dir="rtl" className="max-w-6xl mx-auto px-6 py-8 space-y-6 text-right">
      {/* Header + Primary Scan CTA */}
      <div className="flex flex-col md:flex-row md:items-end justify-between gap-4 pb-6 border-b border-slate-200 dark:border-slate-800">
        <div className="space-y-1.5">
          <div className="flex items-center gap-2.5">
            <Radar className="w-5 h-5 text-blue-600 dark:text-blue-400 shrink-0" />
            <h1 className="text-2xl font-semibold tracking-tight text-slate-900 dark:text-slate-100">
              اسکنر سراسری ناحیه OTE و هشدار تلگرام
            </h1>
          </div>
          <p className="text-sm text-slate-600 dark:text-slate-400 max-w-2xl">
            رصد لایو و همیشگی کل کوین‌ها، سهام آمریکا، طلا و فارکس در تمام تایم‌فریم‌ها (5m تا 1D) برای شناسایی ورود به محدوده فیبوناچی OTE (چنج و باس) و ارسال تک‌به‌تک نوتیفیکیشن به تلگرام.
          </p>
        </div>

        <div className="flex items-center gap-3 shrink-0">
          <button
            type="button"
            disabled={scanning || config.isScanning}
            onClick={handleScanNow}
            className="inline-flex items-center gap-2 px-4 py-2.5 rounded-md bg-slate-900 dark:bg-white text-white dark:text-slate-950 text-sm font-medium hover:bg-slate-800 dark:hover:bg-slate-200 disabled:opacity-60 transition-colors cursor-pointer"
          >
            {scanning || config.isScanning ? (
              <>
                <Loader2 className="w-4 h-4 animate-spin" />
                <span>در حال اسکن بازار...</span>
              </>
            ) : (
              <>
                <Radar className="w-4 h-4" />
                <span>اسکن کل بازار الان</span>
              </>
            )}
          </button>
        </div>
      </div>

      {/* Feedback Banner */}
      {feedback && (
        <div
          className={`px-4 py-3 rounded-lg border text-xs flex items-center justify-between gap-3 ${
            feedback.tone === 'ok'
              ? 'bg-emerald-50 dark:bg-emerald-950/30 border-emerald-200 dark:border-emerald-900 text-emerald-900 dark:text-emerald-200'
              : 'bg-rose-50 dark:bg-rose-950/30 border-rose-200 dark:border-rose-900 text-rose-900 dark:text-rose-200'
          }`}
        >
          <div className="flex items-center gap-2">
            {feedback.tone === 'ok' ? (
              <CheckCircle2 className="w-4 h-4 shrink-0" />
            ) : (
              <AlertCircle className="w-4 h-4 shrink-0" />
            )}
            <span>{feedback.text}</span>
          </div>
          <button
            type="button"
            onClick={() => setFeedback(null)}
            className="text-[11px] underline opacity-75 hover:opacity-100 cursor-pointer shrink-0"
          >
            بستن
          </button>
        </div>
      )}

      {/* Telegram Configuration & Auto-Scanner Box */}
      <div className="grid grid-cols-1 lg:grid-cols-12 gap-5">
        {/* Right Card (7 cols): Telegram Bot Token & Chat ID Input Box */}
        <section className="lg:col-span-7 border border-slate-200 dark:border-slate-800 rounded-lg bg-white dark:bg-slate-950 p-5 space-y-4">
          <div className="flex items-center justify-between gap-3 pb-3 border-b border-slate-100 dark:border-slate-800">
            <div className="flex items-center gap-2">
              <Send className="w-4 h-4 text-sky-600 dark:text-sky-400" />
              <h2 className="text-sm font-semibold text-slate-900 dark:text-slate-100">
                تنظیمات اتصال تلگرام (Bot Token و Chat ID)
              </h2>
            </div>
            <span
              className={`text-[11px] font-medium px-2 py-0.5 rounded border ${
                config.configured
                  ? 'border-emerald-200 dark:border-emerald-800 bg-emerald-50 dark:bg-emerald-950/40 text-emerald-700 dark:text-emerald-300'
                  : 'border-slate-200 dark:border-slate-700 bg-slate-50 dark:bg-slate-900 text-slate-500 dark:text-slate-400'
              }`}
            >
              {config.configured ? 'متصل به تلگرام' : 'تنظیم نشده'}
            </span>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
            {/* Bot Token Field */}
            <div className="space-y-1.5">
              <label
                htmlFor="tg-bot-token"
                className="block text-xs font-medium text-slate-700 dark:text-slate-300"
              >
                توکن ربات تلگرام (Bot Token)
              </label>
              <div className="relative">
                <input
                  id="tg-bot-token"
                  dir="ltr"
                  type={showToken ? 'text' : 'password'}
                  value={botTokenInput}
                  onChange={(e) => setBotTokenInput(e.target.value)}
                  placeholder={
                    config.configured && config.maskedToken
                      ? config.maskedToken
                      : '123456789:AAH...'
                  }
                  autoComplete="off"
                  className="w-full pl-9 pr-3 py-2 text-xs font-mono rounded-md border border-slate-200 dark:border-slate-700 bg-slate-50/70 dark:bg-slate-900 text-slate-900 dark:text-slate-100 placeholder:text-slate-400 focus:outline-none focus:ring-1 focus:ring-slate-900 dark:focus:ring-slate-300"
                />
                <button
                  type="button"
                  onClick={() => setShowToken((v) => !v)}
                  aria-label={showToken ? 'مخفی کردن توکن' : 'نمایش توکن'}
                  className="absolute left-2.5 top-1/2 -translate-y-1/2 text-slate-400 hover:text-slate-700 dark:hover:text-slate-200 cursor-pointer"
                >
                  {showToken ? <EyeOff className="w-3.5 h-3.5" /> : <Eye className="w-3.5 h-3.5" />}
                </button>
              </div>
              <p className="text-[11px] text-slate-500 dark:text-slate-400">
                از ربات <span dir="ltr" className="font-mono">@BotFather</span> بسازید و توکن را اینجا وارد کنید.
              </p>
            </div>

            {/* Chat ID Field */}
            <div className="space-y-1.5">
              <label
                htmlFor="tg-chat-id"
                className="block text-xs font-medium text-slate-700 dark:text-slate-300"
              >
                چت آیدی (Chat ID یا @کانال)
              </label>
              <input
                id="tg-chat-id"
                dir="ltr"
                type="text"
                value={chatIdInput}
                onChange={(e) => setChatIdInput(e.target.value)}
                placeholder="123456789 یا -100... یا @channel"
                autoComplete="off"
                className="w-full px-3 py-2 text-xs font-mono rounded-md border border-slate-200 dark:border-slate-700 bg-slate-50/70 dark:bg-slate-900 text-slate-900 dark:text-slate-100 placeholder:text-slate-400 focus:outline-none focus:ring-1 focus:ring-slate-900 dark:focus:ring-slate-300"
              />
              <p className="text-[11px] text-slate-500 dark:text-slate-400">
                شناسه عددی را از <span dir="ltr" className="font-mono">@userinfobot</span> بگیرید و یک‌بار به ربات <span dir="ltr" className="font-mono">/start</span> بزنید.
              </p>
            </div>
          </div>

          {/* Action Buttons */}
          <div className="flex flex-wrap items-center gap-2.5 pt-1">
            <button
              type="button"
              disabled={saving}
              onClick={() => handleSaveConfig()}
              className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-md bg-slate-900 dark:bg-slate-100 text-white dark:text-slate-950 text-xs font-medium hover:bg-slate-800 dark:hover:bg-white disabled:opacity-60 transition-colors cursor-pointer"
            >
              {saving ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : <Save className="w-3.5 h-3.5" />}
              <span>ذخیره تنظیمات</span>
            </button>

            <button
              type="button"
              disabled={testing}
              onClick={handleTestTelegram}
              className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-md border border-sky-300 dark:border-sky-800 bg-sky-50/70 dark:bg-sky-950/30 text-sky-800 dark:text-sky-200 text-xs font-medium hover:bg-sky-100 dark:hover:bg-sky-950/60 disabled:opacity-60 transition-colors cursor-pointer"
            >
              {testing ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : <Send className="w-3.5 h-3.5" />}
              <span>ارسال پیام تست به تلگرام</span>
            </button>

            {config.configured && (
              <button
                type="button"
                disabled={saving}
                onClick={handleClearCredentials}
                className="inline-flex items-center gap-1.5 px-3 py-2 rounded-md border border-slate-200 dark:border-slate-700 text-slate-500 dark:text-slate-400 hover:text-rose-600 dark:hover:text-rose-400 hover:border-rose-300 dark:hover:border-rose-800 text-xs transition-colors cursor-pointer mr-auto"
              >
                <Trash2 className="w-3.5 h-3.5" />
                <span>حذف اطلاعات</span>
              </button>
            )}
          </div>

          {config.lastTelegramError && (
            <div className="text-[11px] text-rose-600 dark:text-rose-400 flex items-center gap-1.5 pt-1">
              <AlertCircle className="w-3.5 h-3.5 shrink-0" />
              <span>آخرین خطای تلگرام: {config.lastTelegramError}</span>
            </div>
          )}
        </section>

        {/* Left Card (5 cols): Auto-Scan & Market Filters */}
        <section className="lg:col-span-5 border border-slate-200 dark:border-slate-800 rounded-lg bg-white dark:bg-slate-950 p-5 space-y-4">
          <div className="flex items-center justify-between gap-2 pb-3 border-b border-slate-100 dark:border-slate-800">
            <div className="flex items-center gap-2">
              <Bell className="w-4 h-4 text-slate-600 dark:text-slate-300" />
              <h2 className="text-sm font-semibold text-slate-900 dark:text-slate-100">
                اسکن خودکار و فیلتر تایم‌فریم‌ها
              </h2>
            </div>

            {/* Auto-Scan Switch */}
            <button
              type="button"
              onClick={async () => {
                const next = !autoScanEnabled;
                setAutoScanEnabled(next);
                const ok = await handleSaveConfig(next);
                if (!ok) setAutoScanEnabled(!next);
              }}
              className={`inline-flex items-center gap-2 px-2.5 py-1 rounded border text-xs font-medium transition-colors cursor-pointer ${
                autoScanEnabled
                  ? 'border-emerald-300 dark:border-emerald-700 bg-emerald-50 dark:bg-emerald-950/40 text-emerald-700 dark:text-emerald-300'
                  : 'border-slate-200 dark:border-slate-700 bg-slate-50 dark:bg-slate-900 text-slate-600 dark:text-slate-400'
              }`}
            >
              <span
                className={`w-2 h-2 rounded-full ${
                  autoScanEnabled ? 'bg-emerald-500 animate-pulse' : 'bg-slate-400'
                }`}
              />
              <span>{autoScanEnabled ? 'اسکن خودکار روشن' : 'اسکن خودکار خاموش'}</span>
            </button>
          </div>

          {/* Scope + Interval Row */}
          <div className="grid grid-cols-2 gap-3">
            <div className="space-y-1">
              <label className="block text-[11px] font-medium text-slate-500 dark:text-slate-400">
                دامنه بازار
              </label>
              <select
                value={marketScope}
                onChange={(e) => setMarketScope(e.target.value as OteMarketScope)}
                className="w-full px-2.5 py-1.5 text-xs rounded-md border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-900 dark:text-slate-100 cursor-pointer"
              >
                <option value="all">کل بازار ({SYMBOL_CATALOG.length} نماد: کریپتو USDT/BTC، بورس ایران، سهام، طلا، فارکس)</option>
                <option value="crypto">فقط کریپتو (۹۷ جفت: ۴۹ USDT + ۴۸ BTC)</option>
              </select>
            </div>

            <div className="space-y-1">
              <label className="block text-[11px] font-medium text-slate-500 dark:text-slate-400">
                بازه رصد لایو خودکار
              </label>
              <select
                value={intervalSec}
                onChange={(e) => setIntervalSec(Number(e.target.value))}
                className="w-full px-2.5 py-1.5 text-xs rounded-md border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-900 dark:text-slate-100 cursor-pointer"
              >
                <option value={60}>هر ۱ دقیقه (لایو)</option>
                <option value={120}>هر ۲ دقیقه</option>
                <option value={300}>هر ۵ دقیقه</option>
                <option value={600}>هر ۱۰ دقیقه</option>
                <option value={900}>هر ۱۵ دقیقه</option>
              </select>
            </div>
          </div>

          {/* Timeframes multi-select */}
          <div className="space-y-1.5">
            <span className="block text-[11px] font-medium text-slate-500 dark:text-slate-400">
              تایم‌فریم‌های مورد بررسی
            </span>
            <div dir="ltr" className="flex flex-wrap items-center gap-1.5 justify-end">
              {ALL_TIMEFRAMES.map((tf) => {
                const active = selectedTimeframes.includes(tf);
                return (
                  <button
                    key={tf}
                    type="button"
                    onClick={() => toggleTimeframe(tf)}
                    className={`px-2.5 py-1 rounded text-xs font-mono font-medium border transition-colors cursor-pointer ${
                      active
                        ? 'border-slate-900 dark:border-slate-200 bg-slate-900 dark:bg-slate-100 text-white dark:text-slate-950'
                        : 'border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-100'
                    }`}
                  >
                    {TIMEFRAME_LABELS[tf]}
                  </button>
                );
              })}
            </div>
          </div>

          {/* OTE Type + Sensitivity */}
          <div className="flex flex-wrap items-center justify-between gap-3 pt-1">
            <div className="flex items-center gap-4 text-xs">
              <label className="inline-flex items-center gap-1.5 cursor-pointer text-slate-700 dark:text-slate-300">
                <input
                  type="checkbox"
                  checked={includeBos}
                  onChange={(e) => setIncludeBos(e.target.checked)}
                  className="rounded border-slate-300 accent-slate-900 dark:accent-white"
                />
                <span dir="ltr" className="font-mono font-medium">
                  OTE BOS
                </span>
              </label>
              <label className="inline-flex items-center gap-1.5 cursor-pointer text-slate-700 dark:text-slate-300">
                <input
                  type="checkbox"
                  checked={includeChoch}
                  onChange={(e) => setIncludeChoch(e.target.checked)}
                  className="rounded border-slate-300 accent-slate-900 dark:accent-white"
                />
                <span dir="ltr" className="font-mono font-medium">
                  OTE CH
                </span>
              </label>
            </div>

            <select
              value={sensitivity}
              onChange={(e) => setSensitivity(e.target.value as SensitivityMode)}
              className="px-2 py-1 text-xs rounded border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-700 dark:text-slate-300 cursor-pointer"
            >
              <option value="strict">Strict Macro</option>
              <option value="balanced">Balanced</option>
              <option value="internal">Internal</option>
            </select>
          </div>
        </section>
      </div>

      {/* Compact Summary Stats Row */}
      <div className="grid grid-cols-2 sm:grid-cols-4 gap-3">
        <div className="border border-slate-200 dark:border-slate-800 rounded-lg px-4 py-3 bg-white dark:bg-slate-950">
          <div className="text-[11px] text-slate-500 dark:text-slate-400">چارت‌های بررسی‌شده</div>
          <div dir="ltr" className="mt-1 text-lg font-mono font-semibold text-slate-900 dark:text-slate-100 text-right tabular-nums">
            {config.scannedPairs}
          </div>
        </div>
        <div className="border border-slate-200 dark:border-slate-800 rounded-lg px-4 py-3 bg-white dark:bg-slate-950">
          <div className="text-[11px] text-slate-500 dark:text-slate-400">نمادهای داخل ناحیه OTE</div>
          <div className="mt-1 flex items-baseline gap-2">
            <span dir="ltr" className="text-lg font-mono font-semibold text-slate-900 dark:text-slate-100 tabular-nums">
              {hits.length}
            </span>
            <span className="text-[11px] text-slate-500 dark:text-slate-400">
              ({buyCount} خرید · {sellCount} فروش)
            </span>
          </div>
        </div>
        <div className="border border-slate-200 dark:border-slate-800 rounded-lg px-4 py-3 bg-white dark:bg-slate-950">
          <div className="text-[11px] text-slate-500 dark:text-slate-400">پیام‌های ارسال‌شده به تلگرام</div>
          <div dir="ltr" className="mt-1 text-lg font-mono font-semibold text-slate-900 dark:text-slate-100 text-right tabular-nums">
            {config.sentCount}
          </div>
        </div>
        <div className="border border-slate-200 dark:border-slate-800 rounded-lg px-4 py-3 bg-white dark:bg-slate-950">
          <div className="text-[11px] text-slate-500 dark:text-slate-400">آخرین اسکن بازار</div>
          <div className="mt-1 text-sm font-medium text-slate-900 dark:text-slate-100 tabular-nums">
            {lastScanText}
          </div>
        </div>
      </div>

      {/* Results Table Section */}
      <div className="border border-slate-200 dark:border-slate-800 rounded-lg overflow-hidden bg-white dark:bg-slate-950">
        {/* Table Filter Toolbar */}
        <div className="px-4 py-3 border-b border-slate-200 dark:border-slate-800 bg-slate-50/70 dark:bg-slate-900/50 flex flex-wrap items-center justify-between gap-3">
          <div className="flex flex-wrap items-center gap-1.5 text-xs">
            {(
              [
                { id: 'all', label: `همه (${hits.length})` },
                { id: 'top', label: `رتبه A+ و A (${topGradeCount})` },
                { id: 'buy', label: `خرید ↗ (${buyCount})` },
                { id: 'sell', label: `فروش ↘ (${sellCount})` },
                { id: 'bos', label: 'OTE BOS' },
                { id: 'choch', label: 'OTE CH' },
              ] as const
            ).map((tab) => (
              <button
                key={tab.id}
                type="button"
                onClick={() => onFilterModeChange(tab.id)}
                className={`inline-flex items-center gap-1 px-2.5 py-1 rounded border font-medium transition-colors cursor-pointer ${
                  filterMode === tab.id
                    ? tab.id === 'top'
                      ? 'border-emerald-600 dark:border-emerald-400 bg-emerald-600 dark:bg-emerald-500 text-white'
                      : 'border-slate-900 dark:border-slate-200 bg-slate-900 dark:bg-slate-100 text-white dark:text-slate-950'
                    : 'border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 hover:border-slate-400'
                }`}
              >
                <span>{tab.label}</span>
              </button>
            ))}

            <button
              type="button"
              onClick={() => onOnlyUnseenChange(!onlyUnseen)}
              className={`px-2.5 py-1 rounded border font-medium transition-colors cursor-pointer ${
                onlyUnseen
                  ? 'border-blue-600 dark:border-blue-400 bg-blue-600 dark:bg-blue-500 text-white'
                  : 'border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 hover:border-slate-400'
              }`}
            >
              دیده‌نشده‌ها ({unseenCount})
            </button>

            <select
              value={filterTf}
              onChange={(e) => onFilterTfChange(e.target.value as 'all' | TimeframeId)}
              className="px-2 py-1 text-xs rounded border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-700 dark:text-slate-300 cursor-pointer"
            >
              <option value="all">همه تایم‌فریم‌ها</option>
              {ALL_TIMEFRAMES.map((tf) => (
                <option key={tf} value={tf}>
                  {TIMEFRAME_LABELS[tf]}
                </option>
              ))}
            </select>

            <select
              value={filterCategory}
              onChange={(e) => setFilterCategory(e.target.value as 'all' | SymbolCategory)}
              className="px-2 py-1 text-xs rounded border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-700 dark:text-slate-300 cursor-pointer"
            >
              {SYMBOL_CATEGORIES.map((cat) => (
                <option key={cat.id} value={cat.id}>
                  {cat.id === 'all' ? 'همه بازارها' : cat.label}
                </option>
              ))}
            </select>
          </div>

          <div className="flex items-center gap-2">
            {seenCount > 0 && (
              <button
                type="button"
                onClick={onClearVisited}
                title="پاک کردن علامت دیده‌شده‌ها"
                className="inline-flex items-center gap-1 px-2.5 py-1 rounded border border-slate-200 dark:border-slate-700 text-[11px] text-slate-600 dark:text-slate-300 hover:text-slate-900 dark:hover:text-white cursor-pointer"
              >
                <Check className="w-3 h-3 text-emerald-600 dark:text-emerald-400" />
                <span>بررسی‌شده: {seenCount}/{hits.length} (پاک کردن)</span>
              </button>
            )}

            <div className="relative">
              <Search className="w-3.5 h-3.5 text-slate-400 absolute right-2.5 top-1/2 -translate-y-1/2 pointer-events-none" />
              <input
                type="text"
                value={searchQuery}
                onChange={(e) => onSearchQueryChange(e.target.value)}
                placeholder="جستجوی نماد..."
                className="pr-8 pl-2.5 py-1 text-xs rounded border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-900 dark:text-slate-100 placeholder:text-slate-400 w-40 focus:outline-none focus:ring-1 focus:ring-slate-900 dark:focus:ring-slate-300"
              />
            </div>

            {hits.some((h) => h.notifiedTelegram) && (
              <button
                type="button"
                disabled={clearingHistory}
                onClick={handleClearHistory}
                title="ریست لیست ارسال‌شده‌ها برای دریافت مجدد هشدار"
                className="inline-flex items-center gap-1 px-2.5 py-1 rounded border border-slate-200 dark:border-slate-700 text-[11px] text-slate-600 dark:text-slate-300 hover:text-slate-900 dark:hover:text-white cursor-pointer"
              >
                <RotateCcw className="w-3 h-3" />
                <span>ریست ارسال‌ها</span>
              </button>
            )}
          </div>
        </div>

        {/* Table Body */}
        {filteredHits.length === 0 ? (
          <div className="px-6 py-14 text-center space-y-2.5">
            <Radar className="w-8 h-8 text-slate-300 dark:text-slate-700 mx-auto" />
            <div className="text-sm font-medium text-slate-700 dark:text-slate-300">
              {config.lastScanAt
                ? 'در حال حاضر نمادی با این فیلتر داخل محدوده OTE یافت نشد.'
                : 'برای شناسایی کوین‌هایی که به ناحیه OTE رسیده‌اند، دکمه «اسکن کل بازار الان» را بزنید.'}
            </div>
            <p className="text-xs text-slate-500 dark:text-slate-400">
              کل بازار بر اساس همان الگوریتم دقیق چارت (OTE BOS و OTE CH) در تایم‌فریم‌های انتخابی اسکن می‌شود.
            </p>
          </div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-right border-collapse">
              <thead>
                <tr className="border-b border-slate-200 dark:border-slate-800 bg-slate-50/50 dark:bg-slate-900/30 text-[11px] font-medium text-slate-500 dark:text-slate-400">
                  <th className="py-3 px-4">نماد</th>
                  <th className="py-3 px-3 text-slate-900 dark:text-slate-100">
                    تایم‌فریم <span className="text-[10px] text-blue-600 dark:text-blue-400">↓</span>
                  </th>
                  <th className="py-3 px-3">نوع OTE و جهت</th>
                  <th className="py-3 px-3">رتبه و مقایسه قدرت (ایمپالس vs اصلاح)</th>
                  <th className="py-3 px-3">وضعیت قیمت</th>
                  <th className="py-3 px-3 text-left">قیمت فعلی</th>
                  <th className="py-3 px-3 text-left">محدوده OTE (0.618–0.786)</th>
                  <th className="py-3 px-3 text-left">عمق فیبو</th>
                  <th className="py-3 px-4 text-left">عملیات</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-200 dark:divide-slate-800 text-xs">
                {filteredHits.map((hit) => {
                  const isBuy = hit.direction === 'bullish';
                  const isLastViewed = hit.id === lastViewedHitId;
                  const isSeen = visitedHitIds.has(hit.id);
                  const zoneTone =
                    hit.kind === 'BOS'
                      ? isBuy
                        ? 'text-blue-600 dark:text-blue-400'
                        : 'text-orange-600 dark:text-orange-400'
                      : isBuy
                        ? 'text-teal-600 dark:text-teal-400'
                        : 'text-violet-600 dark:text-violet-400';

                  return (
                    <tr
                      key={hit.id}
                      ref={isLastViewed ? lastViewedRowRef : null}
                      onClick={() => onOpenChart(hit, filteredHits)}
                      className={`transition-colors cursor-pointer ${
                        isLastViewed
                          ? 'bg-blue-50/80 dark:bg-blue-950/35 hover:bg-blue-100/70 dark:hover:bg-blue-950/50'
                          : isSeen
                            ? 'bg-slate-50/55 dark:bg-slate-900/30 hover:bg-slate-100/70 dark:hover:bg-slate-900/55'
                            : 'hover:bg-slate-50/80 dark:hover:bg-slate-900/50'
                      }`}
                    >
                      <td
                        className={`py-3 px-4 whitespace-nowrap border-r-2 ${
                          isLastViewed
                            ? 'border-r-blue-600 dark:border-r-blue-400'
                            : isSeen
                              ? 'border-r-emerald-500/60'
                              : 'border-r-transparent'
                        }`}
                      >
                        <div className="flex flex-col gap-1">
                          <div className="flex items-center gap-2">
                            <span
                              dir="ltr"
                              className={`font-mono font-semibold ${
                                isLastViewed
                                  ? 'text-blue-950 dark:text-white'
                                  : isSeen
                                    ? 'text-slate-500 dark:text-slate-400'
                                    : 'text-slate-900 dark:text-slate-100'
                              }`}
                            >
                              {hit.ticker}
                            </span>
                            <span className="text-[11px] text-slate-500 dark:text-slate-400">
                              {hit.faName}
                            </span>
                            {isLastViewed ? (
                              <span className="text-[10px] font-semibold px-1.5 py-0.5 rounded bg-blue-600 dark:bg-blue-500 text-white">
                                آخرین مشاهده
                              </span>
                            ) : isSeen ? (
                              <span className="inline-flex items-center gap-0.5 text-[10px] font-medium px-1.5 py-0.5 rounded bg-emerald-50 dark:bg-emerald-950/40 text-emerald-700 dark:text-emerald-300 border border-emerald-200/80 dark:border-emerald-800/70">
                                <Check className="w-2.5 h-2.5" />
                                دیده‌شده
                              </span>
                            ) : null}
                          </div>

                          {hit.confluence && (() => {
                            const c = hit.confluence;
                            const tone =
                              c.status === 'strong_ote'
                                ? 'bg-emerald-50 dark:bg-emerald-950/50 text-emerald-800 dark:text-emerald-300 border-emerald-200 dark:border-emerald-800'
                                : c.status === 'waiting_ote'
                                  ? 'bg-amber-50/60 dark:bg-amber-950/25 text-amber-800 dark:text-amber-300 border-amber-200/80 dark:border-amber-800/70'
                                  : c.status === 'conflict'
                                    ? 'bg-rose-50/80 dark:bg-rose-950/35 text-rose-800 dark:text-rose-300 border-rose-200/80 dark:border-rose-800/70'
                                    : 'bg-slate-50 dark:bg-slate-900/70 text-slate-500 dark:text-slate-400 border-slate-200/80 dark:border-slate-800';
                            const shortLabel =
                              c.status === 'strong_ote'
                                ? c.relation === 'inverse'
                                  ? `🔥 گواه معکوس در OTE: ${c.pairTicker} (${c.pairOteLabel ?? 'OTE'} ${c.pairDirection === 'bullish' ? 'خرید' : 'فروش'}${c.pairRetracementPct ? ` ${c.pairRetracementPct}%` : ''})`
                                  : `🔥 گواه قوی در OTE: ${c.pairTicker} (${c.pairOteLabel ?? 'OTE'} ${c.pairDirection === 'bullish' ? 'خرید' : 'فروش'}${c.pairRetracementPct ? ` ${c.pairRetracementPct}%` : ''})`
                                : c.status === 'waiting_ote'
                                  ? `⏳ ${c.pairTicker} هنوز به ${c.pairOteLabel ?? 'OTE'} نرسیده (گواه نیست)`
                                  : c.status === 'conflict'
                                    ? `⚠️ ${c.pairTicker} در OTE مخالف`
                                    : `${c.pairTicker} خارج از OTE (گواه نیست)`;

                            return (
                              <div className="space-y-0.5">
                                <div className="flex items-center gap-1.5 flex-wrap">
                                  <span
                                    title={c.noteFa}
                                    className={`inline-flex items-center gap-1 text-[10px] font-medium px-1.5 py-0.5 rounded border leading-tight ${tone}`}
                                  >
                                    <span>{shortLabel}</span>
                                  </span>
                                  {onJumpToPair && (
                                    <button
                                      type="button"
                                      onClick={(e) => {
                                        e.stopPropagation();
                                        onJumpToPair(c.pairSymbol, hit.timeframe);
                                      }}
                                      title={`باز کردن چارت ${c.pairTicker} در تایم‌فریم ${hit.tfLabel}`}
                                      className="inline-flex items-center gap-0.5 text-[10px] font-medium px-1.5 py-0.5 rounded border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 hover:border-slate-400 hover:text-slate-950 dark:hover:text-white transition-colors cursor-pointer"
                                    >
                                      <ArrowLeftRight className="w-2.5 h-2.5 shrink-0" />
                                      <span dir="ltr" className="font-mono">
                                        {c.pairTicker}
                                      </span>
                                    </button>
                                  )}
                                </div>
                                {c.marketSummaryFa && (
                                  <div className="text-[10px] text-slate-500 dark:text-slate-400">
                                    بازار: {c.marketSummaryFa}
                                  </div>
                                )}
                              </div>
                            );
                          })()}
                        </div>
                      </td>

                      <td className="py-3 px-3 whitespace-nowrap">
                        <span
                          dir="ltr"
                          className="inline-block font-mono font-semibold px-2 py-0.5 rounded bg-slate-100 dark:bg-slate-800 text-slate-800 dark:text-slate-200"
                        >
                          {hit.tfLabel}
                        </span>
                      </td>

                      <td className="py-3 px-3 whitespace-nowrap">
                        <OriginHuntBadge hit={hit} />
                        <span className={`inline-flex items-center gap-1 font-semibold ${zoneTone}`}>
                          {isBuy ? (
                            <ArrowUpRight className="w-4 h-4 shrink-0" />
                          ) : (
                            <ArrowDownRight className="w-4 h-4 shrink-0" />
                          )}
                          <span dir="ltr" className="font-mono">
                            {hit.label}
                          </span>
                          <span className="text-[11px] font-normal">
                            ({isBuy ? 'خرید' : 'فروش'}
                            {hit.kind === 'CHoCH'
                              ? hit.scope === 'major'
                                ? ' · ماژور'
                                : ' · مینور'
                              : hit.scope === 'sub'
                                ? ' · زیرموج'
                                : ''})
                          </span>
                        </span>
                      </td>

                      {/* Rank & Head-to-Head Impulse vs Pullback Power Comparison */}
                      <td className="py-2.5 px-3 whitespace-nowrap">
                        {hit.comparison ? (() => {
                          const cmp = hit.comparison;
                          const gradeStyle =
                            cmp.grade === 'A+'
                              ? 'bg-emerald-600 dark:bg-emerald-500 text-white border-emerald-600 dark:border-emerald-500'
                              : cmp.grade === 'A'
                                ? 'bg-emerald-50 dark:bg-emerald-950/50 text-emerald-700 dark:text-emerald-300 border-emerald-300 dark:border-emerald-700'
                                : cmp.grade === 'B'
                                  ? 'bg-amber-50 dark:bg-amber-950/40 text-amber-700 dark:text-amber-300 border-amber-300 dark:border-amber-700'
                                  : 'bg-rose-50 dark:bg-rose-950/40 text-rose-700 dark:text-rose-300 border-rose-300 dark:border-rose-700';
                          const totalPow = Math.max(0.1, cmp.impulsePower + cmp.pullbackPower);
                          const impShare = Math.round((cmp.impulsePower / totalPow) * 100);
                          const verdictText =
                            cmp.dominantSide === 'impulse'
                              ? `${cmp.powerRatio.toFixed(1)}× قوی‌تر`
                              : cmp.dominantSide === 'pullback'
                                ? 'اصلاح قوی‌تر!'
                                : 'نزدیک به هم';
                          const verdictTone =
                            cmp.dominantSide === 'impulse'
                              ? 'text-emerald-700 dark:text-emerald-400'
                              : cmp.dominantSide === 'pullback'
                                ? 'text-rose-600 dark:text-rose-400'
                                : 'text-amber-700 dark:text-amber-400';

                          return (
                            <div className="space-y-1 min-w-[168px]">
                              <div className="flex items-center gap-1.5">
                                <span
                                  dir="ltr"
                                  className={`inline-flex items-center justify-center font-mono text-[10px] font-bold px-1.5 py-0.5 rounded border leading-none ${gradeStyle}`}
                                >
                                  {cmp.grade}
                                </span>
                                <span dir="ltr" className="font-mono text-[11px] font-semibold text-slate-800 dark:text-slate-100 tabular-nums">
                                  {cmp.score}
                                </span>
                                <span className={`text-[11px] font-medium ${verdictTone}`}>
                                  {verdictText}
                                </span>
                              </div>
                              <div className="flex items-center gap-1.5 text-[10px] text-slate-500 dark:text-slate-400">
                                <span>
                                  ایمپالس{' '}
                                  <strong dir="ltr" className="font-mono text-slate-800 dark:text-slate-200">
                                    {cmp.impulsePower.toFixed(1)}
                                  </strong>
                                </span>
                                <span>در برابر اصلاح</span>
                                <strong dir="ltr" className="font-mono text-slate-700 dark:text-slate-300">
                                  {cmp.pullbackPower.toFixed(1)}
                                </strong>
                              </div>
                              <div className="h-1 w-full rounded-full bg-rose-200/80 dark:bg-rose-900/50 overflow-hidden flex">
                                <div
                                  className={`h-full ${
                                    cmp.dominantSide === 'pullback'
                                      ? 'bg-amber-500'
                                      : 'bg-emerald-500 dark:bg-emerald-400'
                                  }`}
                                  style={{ width: `${Math.max(10, Math.min(94, impShare))}%` }}
                                />
                              </div>
                            </div>
                          );
                        })() : (
                          <span className="text-[11px] text-slate-400">—</span>
                        )}
                      </td>

                      <td className="py-3 px-3 whitespace-nowrap">
                        <div className="flex flex-col gap-0.5">
                          <span
                            className={`inline-flex items-center gap-1.5 text-[11px] font-medium ${
                              hit.touchType === 'inside'
                                ? 'text-emerald-700 dark:text-emerald-400'
                                : 'text-amber-700 dark:text-amber-400'
                            }`}
                          >
                            <span
                              className={`w-1.5 h-1.5 rounded-full ${
                                hit.touchType === 'inside' ? 'bg-emerald-500' : 'bg-amber-500'
                              }`}
                            />
                            {hit.touchType === 'inside' ? 'داخل ناحیه OTE' : 'برخورد شدو'}
                          </span>
                          {hit.touchLevelLabel && (
                            <span className="text-[10px] text-slate-500 dark:text-slate-400">
                              {hit.touchLevelLabel}
                            </span>
                          )}
                        </div>
                      </td>

                      <td
                        dir="ltr"
                        className="py-3 px-3 text-left font-mono tabular-nums font-semibold text-slate-900 dark:text-slate-100 whitespace-nowrap"
                      >
                        {formatPrice(hit.price, hit.symbol)}
                      </td>

                      <td
                        dir="ltr"
                        className="py-3 px-3 text-left font-mono tabular-nums text-slate-600 dark:text-slate-300 whitespace-nowrap"
                      >
                        {formatPrice(hit.zoneLow, hit.symbol)} – {formatPrice(hit.zoneHigh, hit.symbol)}
                      </td>

                      <td
                        dir="ltr"
                        className="py-3 px-3 text-left font-mono tabular-nums font-medium text-slate-700 dark:text-slate-300 whitespace-nowrap"
                      >
                        {hit.retracementPct.toFixed(1)}%
                      </td>

                      <td
                        className="py-3 px-4 text-left whitespace-nowrap"
                        onClick={(e) => e.stopPropagation()}
                      >
                        <div className="inline-flex items-center gap-1.5">
                          <button
                            type="button"
                            disabled={sendingHitId === hit.id}
                            onClick={() => handleSendSingleHit(hit)}
                            title={
                              hit.notifiedTelegram
                                ? 'قبلاً به تلگرام ارسال شده (کلیک برای ارسال مجدد)'
                                : 'ارسال این موقعیت به تلگرام'
                            }
                            className={`inline-flex items-center gap-1 px-2.5 py-1 rounded border text-[11px] font-medium transition-colors cursor-pointer ${
                              hit.notifiedTelegram
                                ? 'border-emerald-200 dark:border-emerald-800 bg-emerald-50 dark:bg-emerald-950/30 text-emerald-700 dark:text-emerald-300 hover:bg-emerald-100 dark:hover:bg-emerald-950/60'
                                : 'border-sky-200 dark:border-sky-800 bg-sky-50/70 dark:bg-sky-950/30 text-sky-700 dark:text-sky-300 hover:bg-sky-100 dark:hover:bg-sky-950/60'
                            }`}
                          >
                            {sendingHitId === hit.id ? (
                              <Loader2 className="w-3 h-3 animate-spin" />
                            ) : hit.notifiedTelegram ? (
                              <Check className="w-3 h-3" />
                            ) : (
                              <Send className="w-3 h-3" />
                            )}
                            <span>{hit.notifiedTelegram ? 'ارسال شد' : 'تلگرام'}</span>
                          </button>

                          <button
                            type="button"
                            onClick={() => onOpenChart(hit, filteredHits)}
                            className="inline-flex items-center gap-1 px-2 py-1 rounded border border-slate-200 dark:border-slate-700 text-[11px] text-slate-700 dark:text-slate-300 hover:border-slate-400 dark:hover:border-slate-500 transition-colors cursor-pointer"
                          >
                            <ExternalLink className="w-3 h-3" />
                            <span>چارت</span>
                          </button>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </div>
  );
};
