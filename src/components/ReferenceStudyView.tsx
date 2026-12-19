import React, { useRef, useState } from 'react';
import { AlertCircle, ArrowRight, Image as ImageIcon, Loader2, Upload } from 'lucide-react';
import { ASSETS } from '../engine/marketData';
import { AiStructureReport, SymbolId } from '../types/market';

interface ReferenceStudyViewProps {
  onOpenInteractiveChart: (symbol: SymbolId) => void;
}

interface StudySource {
  kind: 'reference' | 'upload';
  id: string;
  symbol?: SymbolId;
  title: string;
  timeframe: string;
  imageUrl: string;
  description: string;
  uploadBase64?: string;
  mimeType?: string;
}

const REFERENCE_ITEMS: StudySource[] = (['BTCUSDT', 'ETHUSDT', 'XAUUSD'] as SymbolId[]).map((sym) => ({
  kind: 'reference',
  id: ASSETS[sym].referenceId,
  symbol: sym,
  title: ASSETS[sym].ticker,
  timeframe: '1D',
  imageUrl: ASSETS[sym].referenceImage,
  description: ASSETS[sym].description,
}));

export const ReferenceStudyView: React.FC<ReferenceStudyViewProps> = ({
  onOpenInteractiveChart,
}) => {
  const [selected, setSelected] = useState<StudySource>(REFERENCE_ITEMS[0]);
  const [notes, setNotes] = useState('');
  const [report, setReport] = useState<AiStructureReport | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [imageBroken, setImageBroken] = useState(false);
  const fileInputRef = useRef<HTMLInputElement>(null);

  const handleSelectReference = (item: StudySource) => {
    setSelected(item);
    setImageBroken(false);
    setReport(null);
    setError(null);
  };

  const handleFileUpload = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    if (!file.type.startsWith('image/')) {
      setError('Please upload a PNG, JPG, or WebP chart screenshot.');
      return;
    }

    const reader = new FileReader();
    reader.onload = () => {
      const dataUrl = String(reader.result ?? '');
      setSelected({
        kind: 'upload',
        id: `upload-${Date.now()}`,
        title: file.name.replace(/\.[^.]+$/, ''),
        timeframe: 'Custom',
        imageUrl: dataUrl,
        description: 'Uploaded chart screenshot ready for AI visual market structure evaluation.',
        uploadBase64: dataUrl,
        mimeType: file.type,
      });
      setImageBroken(false);
      setReport(null);
      setError(null);
    };
    reader.readAsDataURL(file);
  };

  const runVisionAnalysis = async () => {
    setLoading(true);
    setError(null);

    try {
      const payload =
        selected.kind === 'reference'
          ? {
              mode: 'image',
              referenceId: selected.id,
              symbolLabel: selected.title,
              timeframeLabel: selected.timeframe,
              notes,
            }
          : {
              mode: 'image',
              imageBase64: selected.uploadBase64,
              mimeType: selected.mimeType ?? 'image/png',
              symbolLabel: selected.title,
              timeframeLabel: selected.timeframe,
              notes,
            };

      const res = await fetch('/api/analyze-structure', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload),
      });

      const data = await res.json();
      if (!res.ok) {
        throw new Error(data.error || `Vision analysis failed (HTTP ${res.status})`);
      }

      setReport(data.analysis as AiStructureReport);
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Unable to analyze chart image.');
    } finally {
      setLoading(false);
    }
  };

  return (
    <div className="max-w-7xl mx-auto px-6 py-8 space-y-6">
      {/* Header & Source Switcher */}
      <div className="flex flex-col lg:flex-row lg:items-end justify-between gap-4 pb-5 border-b border-slate-200 dark:border-slate-800">
        <div className="space-y-1.5">
          <h1 className="text-2xl font-semibold tracking-tight text-slate-900 dark:text-slate-100">
            Reference Charts & Vision Study
          </h1>
          <p className="text-sm text-slate-600 dark:text-slate-400 max-w-2xl">
            Audit your reference TradingView markups for Bitcoin, Ethereum, and Gold—or upload any candlestick screenshot—to run a 3-pillar AI market structure breakdown.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2 shrink-0">
          <div className="flex items-center gap-1 p-1 bg-slate-100 dark:bg-slate-900 rounded-md">
            {REFERENCE_ITEMS.map((item) => (
              <button
                key={item.id}
                type="button"
                onClick={() => handleSelectReference(item)}
                className={`px-3 py-1.5 text-xs font-medium rounded transition-colors whitespace-nowrap shrink-0 cursor-pointer ${
                  selected.id === item.id
                    ? 'bg-white dark:bg-slate-800 text-slate-900 dark:text-slate-100 shadow-xs'
                    : 'text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'
                }`}
              >
                {item.title} · {item.timeframe}
              </button>
            ))}
          </div>

          <input
            ref={fileInputRef}
            type="file"
            accept="image/png,image/jpeg,image/webp"
            onChange={handleFileUpload}
            className="hidden"
          />
          <button
            type="button"
            onClick={() => fileInputRef.current?.click()}
            className="inline-flex items-center gap-1.5 px-3.5 py-2 text-xs font-medium text-slate-700 dark:text-slate-200 bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-md hover:bg-slate-50 dark:hover:bg-slate-800 transition-colors whitespace-nowrap shrink-0 cursor-pointer"
          >
            <Upload className="w-3.5 h-3.5" />
            Upload Screenshot
          </button>
        </div>
      </div>

      {/* Main Split: Chart Screenshot (Left 7 cols) + AI Vision Audit (Right 5 cols) */}
      <div className="grid grid-cols-1 lg:grid-cols-12 gap-6 items-stretch">
        <div className="lg:col-span-7 flex flex-col border border-slate-200 dark:border-slate-800 rounded-lg bg-white dark:bg-slate-950 overflow-hidden">
          <div className="flex items-center justify-between px-4 py-3 border-b border-slate-200 dark:border-slate-800">
            <div className="text-xs text-slate-600 dark:text-slate-400">
              <strong className="font-semibold text-slate-900 dark:text-slate-100">
                {selected.title}
              </strong>{' '}
              · {selected.timeframe} · {selected.kind === 'reference' ? 'Reference Markup' : 'Uploaded Chart'}
            </div>
            {selected.symbol && (
              <button
                type="button"
                onClick={() => onOpenInteractiveChart(selected.symbol!)}
                className="inline-flex items-center gap-1 text-xs font-medium text-slate-900 dark:text-slate-100 hover:underline whitespace-nowrap shrink-0 cursor-pointer"
              >
                Open Interactive Chart
                <ArrowRight className="w-3.5 h-3.5" />
              </button>
            )}
          </div>

          <div className="flex-1 bg-slate-50 dark:bg-slate-900/50 flex items-center justify-center p-3 min-h-[380px]">
            {!imageBroken ? (
              <img
                src={selected.imageUrl}
                alt={`${selected.title} ${selected.timeframe} market structure reference chart`}
                referrerPolicy="no-referrer"
                onError={() => setImageBroken(true)}
                className="w-full h-auto max-h-[540px] object-contain rounded border border-slate-200/80 dark:border-slate-800"
              />
            ) : (
              <div className="flex flex-col items-center justify-center gap-2 py-16 text-center text-slate-500 dark:text-slate-400">
                <ImageIcon className="w-8 h-8 opacity-50" />
                <div className="text-sm font-medium text-slate-700 dark:text-slate-300">
                  {selected.title} ({selected.timeframe})
                </div>
                <p className="text-xs max-w-xs">
                  Preview image could not be loaded. Upload a local chart screenshot to run visual analysis.
                </p>
              </div>
            )}
          </div>

          <div className="px-4 py-3 border-t border-slate-200 dark:border-slate-800 flex flex-col sm:flex-row sm:items-center gap-3">
            <input
              type="text"
              value={notes}
              onChange={(e) => setNotes(e.target.value)}
              placeholder="Optional trader context (e.g., evaluate whether the $83k push was a valid CHoCH or liquidity sweep)"
              className="flex-1 text-xs px-3 py-2 rounded-md border border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-900 text-slate-900 dark:text-slate-100 placeholder:text-slate-400 focus:outline-none focus:ring-1 focus:ring-slate-900 dark:focus:ring-slate-300"
            />
            <button
              type="button"
              onClick={runVisionAnalysis}
              disabled={loading}
              className="px-4 py-2 text-xs font-medium text-white bg-slate-900 dark:bg-slate-100 dark:text-slate-950 rounded-md hover:bg-slate-800 dark:hover:bg-slate-200 disabled:opacity-50 transition-colors whitespace-nowrap shrink-0 cursor-pointer"
            >
              {loading ? 'Analyzing Chart...' : 'Analyze Image Structure'}
            </button>
          </div>
        </div>

        {/* Right Side: Vision Analysis Output */}
        <div className="lg:col-span-5 flex flex-col border border-slate-200 dark:border-slate-800 rounded-lg bg-white dark:bg-slate-950 overflow-hidden">
          <div className="px-4 py-3 border-b border-slate-200 dark:border-slate-800 flex items-center justify-between">
            <h2 className="text-xs font-semibold text-slate-900 dark:text-slate-100">
              AI Visual Structure Audit
            </h2>
            <span className="text-xs text-slate-500 dark:text-slate-400">3-Pillar Protocol</span>
          </div>

          <div className="flex-1 p-4 overflow-y-auto max-h-[600px]">
            {loading ? (
              <div className="space-y-4 py-4">
                <div className="flex items-center gap-2 text-xs text-slate-600 dark:text-slate-300">
                  <Loader2 className="w-4 h-4 animate-spin shrink-0" />
                  <span>Inspecting candles, swing pivots, and break annotations on {selected.title}...</span>
                </div>
                <div className="space-y-2.5 animate-pulse">
                  <div className="h-4 bg-slate-100 dark:bg-slate-800 rounded w-4/5" />
                  <div className="h-3 bg-slate-100 dark:bg-slate-800 rounded w-full" />
                  <div className="h-24 bg-slate-100 dark:bg-slate-800 rounded w-full mt-3" />
                  <div className="h-24 bg-slate-100 dark:bg-slate-800 rounded w-full" />
                </div>
              </div>
            ) : error ? (
              <div className="flex items-start gap-2 text-xs text-rose-700 dark:text-rose-400 py-4">
                <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
                <span>{error}</span>
              </div>
            ) : !report ? (
              <div className="py-10 space-y-3">
                <p className="text-sm font-medium text-slate-900 dark:text-slate-100">
                  Ready to evaluate {selected.title}
                </p>
                <p className="text-xs leading-relaxed text-slate-600 dark:text-slate-400">
                  {selected.description}
                </p>
                <p className="text-xs leading-relaxed text-slate-500 dark:text-slate-400">
                  Click <strong className="text-slate-800 dark:text-slate-200">Analyze Image Structure</strong> to inspect the chart directly for swing validity, candle-body break confirmation, liquidity grabs, and macro wave positioning.
                </p>
              </div>
            ) : (
              <div className="space-y-4 text-xs">
                <div className="pb-3 border-b border-slate-200 dark:border-slate-800 space-y-1">
                  <div className="text-slate-500 dark:text-slate-400">
                    <strong className="text-slate-900 dark:text-slate-100">{report.marketBias}</strong> · {report.wavePhase}
                  </div>
                  <p className="text-sm font-medium leading-snug text-slate-900 dark:text-slate-100">
                    {report.headline}
                  </p>
                </div>

                <div className="space-y-1.5 pb-3 border-b border-slate-200 dark:border-slate-800">
                  <h3 className="font-semibold text-slate-900 dark:text-slate-100">
                    01. Swing Structure & Noise Filter
                  </h3>
                  <p className="leading-relaxed text-slate-600 dark:text-slate-300">
                    {report.swingEvaluation.summary}
                  </p>
                  <p className="text-[11px] text-slate-500 dark:text-slate-400">
                    Filtered noise: {report.swingEvaluation.noiseFiltered}
                  </p>
                </div>

                <div className="space-y-1.5 pb-3 border-b border-slate-200 dark:border-slate-800">
                  <h3 className="font-semibold text-slate-900 dark:text-slate-100">
                    02. Confirmed Breaks vs. Liquidity Sweeps
                  </h3>
                  <p className="leading-relaxed text-slate-600 dark:text-slate-300">
                    {report.breakValidation.summary}
                  </p>
                  <div className="divide-y divide-slate-100 dark:divide-slate-800 pt-1">
                    {report.breakValidation.confirmedBreaks.map((b, idx) => (
                      <div key={idx} className="py-1.5">
                        <div className="flex justify-between font-mono tabular-nums">
                          <span className="font-semibold text-slate-900 dark:text-slate-100">{b.type}</span>
                          <span className="text-slate-700 dark:text-slate-300">{b.level}</span>
                        </div>
                        <p className="text-[11px] text-slate-500 dark:text-slate-400 mt-0.5">{b.validation}</p>
                      </div>
                    ))}
                  </div>
                  <p className="text-[11px] text-amber-800 dark:text-amber-300/90 pt-1">
                    Liquidity traps: {report.breakValidation.liquidityTraps}
                  </p>
                </div>

                <div className="space-y-1.5 pb-3 border-b border-slate-200 dark:border-slate-800">
                  <h3 className="font-semibold text-slate-900 dark:text-slate-100">
                    03. Multi-Timeframe Wave Context
                  </h3>
                  <p className="leading-relaxed text-slate-600 dark:text-slate-300">
                    {report.mtfAlignment.summary}
                  </p>
                  <p className="text-[11px] text-slate-500 dark:text-slate-400">
                    HTF: {report.mtfAlignment.htfBias} · Cycle: {report.mtfAlignment.cyclePosition}
                  </p>
                </div>

                <div className="space-y-1">
                  <span className="font-semibold text-rose-700 dark:text-rose-400">Invalidation: </span>
                  <span className="text-slate-700 dark:text-slate-300">{report.invalidation}</span>
                </div>
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  );
};
