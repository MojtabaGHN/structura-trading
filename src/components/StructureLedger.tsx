import React, { useMemo, useState } from 'react';
import { AlertCircle, ArrowDownRight, ArrowUpRight, Loader2, RefreshCw } from 'lucide-react';
import {
  AiStructureReport,
  StructureAnalysisResult,
  StructureBreak,
  SymbolId,
  TimeframeId,
} from '../types/market';
import { formatPrice, TIMEFRAME_LABELS } from '../engine/marketStructure';
import { getSymbolInfo } from '../engine/symbolCatalog';

interface StructureLedgerProps {
  symbol: SymbolId;
  timeframe: TimeframeId;
  analysis: StructureAnalysisResult;
  focusedBreakId: string | null;
  onFocusBreak: (id: string | null) => void;
  activeTab: 'events' | 'ai';
  onTabChange: (tab: 'events' | 'ai') => void;
  aiReport: AiStructureReport | null;
  aiLoading: boolean;
  aiError: string | null;
  onRunAiAnalysis: () => void;
}

function formatEventDate(unixSec: number, tf: TimeframeId): string {
  const d = new Date(unixSec * 1000);
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const base = `${String(d.getUTCDate()).padStart(2, '0')} ${months[d.getUTCMonth()]} ${String(d.getUTCFullYear()).slice(-2)}`;
  if (tf === '1d' || tf === '1w' || tf === '1M') return base;
  return `${base} ${String(d.getUTCHours()).padStart(2, '0')}:${String(d.getUTCMinutes()).padStart(2, '0')}`;
}

export const StructureLedger: React.FC<StructureLedgerProps> = ({
  symbol,
  timeframe,
  analysis,
  focusedBreakId,
  onFocusBreak,
  activeTab,
  onTabChange,
  aiReport,
  aiLoading,
  aiError,
  onRunAiAnalysis,
}) => {
  const [eventFilter, setEventFilter] = useState<'all' | 'confirmed' | 'sweeps'>('all');

  const filteredBreaks = useMemo(() => {
    const reversed = [...analysis.breaks].reverse();
    if (eventFilter === 'confirmed') return reversed.filter((b) => b.bodyConfirmed);
    if (eventFilter === 'sweeps') return reversed.filter((b) => !b.bodyConfirmed);
    return reversed;
  }, [analysis.breaks, eventFilter]);

  const confirmedCount = useMemo(
    () => analysis.breaks.filter((b) => b.bodyConfirmed).length,
    [analysis.breaks]
  );
  const sweepCount = analysis.breaks.length - confirmedCount;

  const trendLabel =
    analysis.trend === 'bullish'
      ? 'Bullish Structure'
      : analysis.trend === 'bearish'
        ? 'Bearish Structure'
        : 'Structural Transition';

  const trendTone =
    analysis.trend === 'bullish'
      ? 'text-emerald-700 dark:text-emerald-400'
      : analysis.trend === 'bearish'
        ? 'text-rose-600 dark:text-rose-400'
        : 'text-amber-700 dark:text-amber-400';

  const protectedPivot =
    analysis.trend === 'bullish' ? analysis.protectedLow : analysis.protectedHigh;

  return (
    <aside className="flex flex-col h-full bg-white dark:bg-slate-950 border-t lg:border-t-0 lg:border-l border-slate-200 dark:border-slate-800">
      {/* Panel Segmented Switch */}
      <div className="flex items-center justify-between px-4 py-3 border-b border-slate-200 dark:border-slate-800">
        <div className="flex items-center gap-1 p-0.5 bg-slate-100 dark:bg-slate-900 rounded-md">
          <button
            type="button"
            onClick={() => onTabChange('events')}
            className={`px-3 py-1.5 text-xs font-medium rounded transition-colors whitespace-nowrap shrink-0 cursor-pointer ${
              activeTab === 'events'
                ? 'bg-white dark:bg-slate-800 text-slate-900 dark:text-slate-100 shadow-xs'
                : 'text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'
            }`}
          >
            Structure Ledger
          </button>
          <button
            type="button"
            onClick={() => onTabChange('ai')}
            className={`px-3 py-1.5 text-xs font-medium rounded transition-colors whitespace-nowrap shrink-0 cursor-pointer ${
              activeTab === 'ai'
                ? 'bg-white dark:bg-slate-800 text-slate-900 dark:text-slate-100 shadow-xs'
                : 'text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'
            }`}
          >
            AI Report
          </button>
        </div>

        <span className="text-xs font-mono tabular-nums text-slate-500 dark:text-slate-400 whitespace-nowrap">
          {TIMEFRAME_LABELS[timeframe]}
        </span>
      </div>

      {/* Structural Snapshot Bar */}
      <div className="px-4 py-3.5 border-b border-slate-200 dark:border-slate-800 space-y-2.5">
        <div className="flex items-baseline justify-between gap-2">
          <span className={`text-sm font-semibold ${trendTone}`}>{trendLabel}</span>
          <span className="text-xs text-slate-500 dark:text-slate-400 truncate">
            {analysis.wavePhase}
          </span>
        </div>

        <div className="grid grid-cols-2 gap-x-4 gap-y-2 pt-1 text-xs">
          <div>
            <div className="text-slate-500 dark:text-slate-400">
              {analysis.trend === 'bullish' ? 'Protected Low (CHoCH M)' : 'Protected High (CHoCH M)'}
            </div>
            <div className="font-mono tabular-nums font-medium text-slate-900 dark:text-slate-100 mt-0.5">
              {protectedPivot ? formatPrice(protectedPivot.price, symbol) : '—'}
            </div>
          </div>
          <div>
            <div className="text-slate-500 dark:text-slate-400">
              {analysis.pendingMajorBos?.direction === 'bullish'
                ? `Next BOS${analysis.pendingMajorBos.bosNumber ? ` ${analysis.pendingMajorBos.bosNumber}` : ''} High`
                : analysis.pendingMajorBos?.direction === 'bearish'
                  ? `Next BOS${analysis.pendingMajorBos.bosNumber ? ` ${analysis.pendingMajorBos.bosNumber}` : ''} Low`
                  : 'Next BOS Target'}
            </div>
            <div className="font-mono tabular-nums font-medium text-slate-900 dark:text-slate-100 mt-0.5">
              {analysis.pendingMajorBos ? formatPrice(analysis.pendingMajorBos.level, symbol) : '—'}
            </div>
          </div>
          <div>
            <div className="text-slate-500 dark:text-slate-400">Body-Close Breaks</div>
            <div className="font-mono tabular-nums font-medium text-slate-900 dark:text-slate-100 mt-0.5">
              {confirmedCount}{' '}
              <span className="text-slate-400 dark:text-slate-500 font-sans font-normal">
                ({analysis.pivots.length} pivots)
              </span>
            </div>
          </div>
          <div>
            <div className="text-slate-500 dark:text-slate-400">Wick Sweeps</div>
            <div className="font-mono tabular-nums font-medium text-amber-700 dark:text-amber-400 mt-0.5">
              {sweepCount}
            </div>
          </div>
        </div>
      </div>

      {/* Tab Body */}
      {activeTab === 'events' ? (
        <div className="flex-1 flex flex-col min-h-0">
          {/* Sub-filter row */}
          <div className="flex items-center justify-between px-4 py-2 border-b border-slate-200 dark:border-slate-800 bg-slate-50/60 dark:bg-slate-900/40">
            <div className="flex items-center gap-3 text-xs">
              {(
                [
                  { id: 'all', label: `All (${analysis.breaks.length})` },
                  { id: 'confirmed', label: `Body Close (${confirmedCount})` },
                  { id: 'sweeps', label: `Liq Sweeps (${sweepCount})` },
                ] as const
              ).map((f) => (
                <button
                  key={f.id}
                  type="button"
                  onClick={() => setEventFilter(f.id)}
                  className={`font-medium transition-colors whitespace-nowrap cursor-pointer ${
                    eventFilter === f.id
                      ? 'text-slate-900 dark:text-slate-100 underline underline-offset-4'
                      : 'text-slate-500 dark:text-slate-400 hover:text-slate-800 dark:hover:text-slate-200'
                  }`}
                >
                  {f.label}
                </button>
              ))}
            </div>

            {focusedBreakId && (
              <button
                type="button"
                onClick={() => onFocusBreak(null)}
                className="text-xs text-slate-500 hover:text-slate-900 dark:hover:text-slate-200 cursor-pointer"
              >
                Clear
              </button>
            )}
          </div>

          {/* Events List */}
          <div className="flex-1 overflow-y-auto divide-y divide-slate-100 dark:divide-slate-800/70">
            {filteredBreaks.length === 0 ? (
              <div className="px-4 py-10 text-center text-xs text-slate-500 dark:text-slate-400">
                No structural events match this filter on {TIMEFRAME_LABELS[timeframe]}. Try switching swing sensitivity to Balanced or Internal.
              </div>
            ) : (
              filteredBreaks.map((brk: StructureBreak) => {
                const isSelected = focusedBreakId === brk.id;
                const isBull = brk.direction === 'bullish';
                const labelTone = !brk.bodyConfirmed
                  ? 'text-amber-700 dark:text-amber-400'
                  : isBull
                    ? 'text-emerald-700 dark:text-emerald-400'
                    : 'text-rose-600 dark:text-rose-400';

                return (
                  <button
                    key={brk.id}
                    type="button"
                    onClick={() => onFocusBreak(isSelected ? null : brk.id)}
                    className={`w-full text-left px-4 py-3 transition-colors cursor-pointer ${
                      isSelected
                        ? 'bg-slate-100 dark:bg-slate-800/80'
                        : 'hover:bg-slate-50 dark:hover:bg-slate-900/60'
                    }`}
                  >
                    <div className="flex items-center justify-between gap-2">
                      <div className="flex items-center gap-1.5">
                        {isBull ? (
                          <ArrowUpRight className={`w-3.5 h-3.5 shrink-0 ${labelTone}`} />
                        ) : (
                          <ArrowDownRight className={`w-3.5 h-3.5 shrink-0 ${labelTone}`} />
                        )}
                        <span className={`text-xs font-semibold ${labelTone}`}>
                          {brk.type}
                          {brk.approxTf && (
                            <span className="ml-1 text-[9.5px] font-mono font-medium opacity-80">
                              {brk.approxTf}
                            </span>
                          )}
                        </span>
                        <span className="text-xs text-slate-400" aria-hidden="true">
                          ·
                        </span>
                        <span className="text-xs text-slate-600 dark:text-slate-400">
                          {brk.bodyConfirmed ? 'Body Close' : 'Wick Sweep'}
                        </span>
                      </div>
                      <span className="text-xs font-mono tabular-nums font-medium text-slate-900 dark:text-slate-100">
                        {formatPrice(brk.level, symbol)}
                      </span>
                    </div>

                    <div className="flex items-center justify-between mt-1 text-[11px] text-slate-500 dark:text-slate-400 font-mono tabular-nums">
                      <span>{formatEventDate(brk.breakTime, timeframe)}</span>
                      <span>
                        Close {formatPrice(brk.breakClose, symbol)}
                      </span>
                    </div>

                    <p className="mt-1.5 text-xs leading-relaxed text-slate-600 dark:text-slate-400">
                      {brk.note}
                    </p>
                  </button>
                );
              })
            )}
          </div>
        </div>
      ) : (
        /* AI Report Tab */
        <div className="flex-1 overflow-y-auto px-4 py-4">
          {aiLoading ? (
            <div className="space-y-4 py-4">
              <div className="flex items-center gap-2 text-xs text-slate-600 dark:text-slate-300">
                <Loader2 className="w-4 h-4 animate-spin shrink-0" />
                <span>Evaluating swings, body-close breaks, and multi-timeframe cycles...</span>
              </div>
              <div className="space-y-2.5 animate-pulse">
                <div className="h-4 bg-slate-100 dark:bg-slate-800 rounded w-5/6" />
                <div className="h-3 bg-slate-100 dark:bg-slate-800 rounded w-full" />
                <div className="h-3 bg-slate-100 dark:bg-slate-800 rounded w-4/5" />
                <div className="h-20 bg-slate-100 dark:bg-slate-800 rounded w-full mt-4" />
                <div className="h-20 bg-slate-100 dark:bg-slate-800 rounded w-full" />
              </div>
            </div>
          ) : aiError ? (
            <div className="space-y-3 py-4">
              <div className="flex items-start gap-2 text-xs text-rose-700 dark:text-rose-400">
                <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
                <span>{aiError}</span>
              </div>
              <button
                type="button"
                onClick={onRunAiAnalysis}
                className="inline-flex items-center gap-1.5 px-3.5 py-2 text-xs font-medium text-white bg-slate-900 dark:bg-slate-100 dark:text-slate-950 rounded-md hover:bg-slate-800 dark:hover:bg-slate-200 transition-colors cursor-pointer"
              >
                <RefreshCw className="w-3.5 h-3.5" />
                Retry Analysis
              </button>
            </div>
          ) : !aiReport ? (
            <div className="py-8 space-y-3">
              <h3 className="text-sm font-semibold text-slate-900 dark:text-slate-100">
                Institutional AI Structure Evaluation
              </h3>
              <p className="text-xs leading-relaxed text-slate-600 dark:text-slate-400">
                Run a structured review of {getSymbolInfo(symbol).ticker} ({TIMEFRAME_LABELS[timeframe]}) across all three criteria: noise-filtered swing highs and lows, candle-body break validation versus liquidity sweeps, and multi-timeframe wave alignment.
              </p>
              <button
                type="button"
                onClick={onRunAiAnalysis}
                className="px-4 py-2 text-xs font-medium text-white bg-slate-900 dark:bg-slate-100 dark:text-slate-950 rounded-md hover:bg-slate-800 dark:hover:bg-slate-200 transition-colors cursor-pointer"
              >
                Run AI Analysis
              </button>
            </div>
          ) : (
            <div className="space-y-5 text-xs">
              {/* Executive Summary */}
              <div className="space-y-1.5 pb-4 border-b border-slate-200 dark:border-slate-800">
                <div className="flex items-center justify-between gap-2 text-slate-500 dark:text-slate-400">
                  <span>
                    <strong className="font-semibold text-slate-900 dark:text-slate-100">
                      {aiReport.marketBias}
                    </strong>{' '}
                    · {aiReport.wavePhase}
                  </span>
                  <button
                    type="button"
                    onClick={onRunAiAnalysis}
                    title="Refresh AI analysis"
                    className="inline-flex items-center gap-1 text-slate-500 hover:text-slate-900 dark:hover:text-slate-100 cursor-pointer"
                  >
                    <RefreshCw className="w-3 h-3" />
                    Refresh
                  </button>
                </div>
                <p className="text-[13px] leading-relaxed font-medium text-slate-900 dark:text-slate-100">
                  {aiReport.headline}
                </p>
              </div>

              {/* Pillar 1 */}
              <section className="space-y-2 pb-4 border-b border-slate-200 dark:border-slate-800">
                <h4 className="font-semibold text-slate-900 dark:text-slate-100">
                  01. Major Swings & Noise Filtering
                </h4>
                <p className="leading-relaxed text-slate-600 dark:text-slate-300">
                  {aiReport.swingEvaluation.summary}
                </p>
                <div className="grid grid-cols-2 gap-3 pt-1">
                  <div>
                    <div className="text-[11px] font-medium text-slate-500 dark:text-slate-400 mb-1">
                      Major Highs
                    </div>
                    <ul className="space-y-1 font-mono tabular-nums text-[11px] text-slate-800 dark:text-slate-200">
                      {aiReport.swingEvaluation.majorHighs.map((item, i) => (
                        <li key={i}>{item}</li>
                      ))}
                    </ul>
                  </div>
                  <div>
                    <div className="text-[11px] font-medium text-slate-500 dark:text-slate-400 mb-1">
                      Major Lows
                    </div>
                    <ul className="space-y-1 font-mono tabular-nums text-[11px] text-slate-800 dark:text-slate-200">
                      {aiReport.swingEvaluation.majorLows.map((item, i) => (
                        <li key={i}>{item}</li>
                      ))}
                    </ul>
                  </div>
                </div>
                <p className="text-[11px] leading-relaxed text-slate-500 dark:text-slate-400 pt-1">
                  Noise filtered: {aiReport.swingEvaluation.noiseFiltered}
                </p>
              </section>

              {/* Pillar 2 */}
              <section className="space-y-2 pb-4 border-b border-slate-200 dark:border-slate-800">
                <h4 className="font-semibold text-slate-900 dark:text-slate-100">
                  02. Body-Close Breaks & Liquidity Sweeps
                </h4>
                <p className="leading-relaxed text-slate-600 dark:text-slate-300">
                  {aiReport.breakValidation.summary}
                </p>
                {aiReport.breakValidation.confirmedBreaks.length > 0 && (
                  <div className="divide-y divide-slate-100 dark:divide-slate-800/80 border-t border-b border-slate-100 dark:border-slate-800/80 my-2">
                    {aiReport.breakValidation.confirmedBreaks.map((item, idx) => (
                      <div key={idx} className="py-2">
                        <div className="flex items-center justify-between font-mono tabular-nums">
                          <span className="font-semibold text-slate-900 dark:text-slate-100">
                            {item.type}
                          </span>
                          <span className="text-slate-700 dark:text-slate-300">{item.level}</span>
                        </div>
                        <p className="mt-0.5 text-[11px] text-slate-600 dark:text-slate-400">
                          {item.validation}
                        </p>
                      </div>
                    ))}
                  </div>
                )}
                <p className="text-[11px] leading-relaxed text-amber-800 dark:text-amber-300/90">
                  Liquidity traps: {aiReport.breakValidation.liquidityTraps}
                </p>
              </section>

              {/* Pillar 3 */}
              <section className="space-y-2 pb-4 border-b border-slate-200 dark:border-slate-800">
                <h4 className="font-semibold text-slate-900 dark:text-slate-100">
                  03. Multi-Timeframe & Wave Alignment
                </h4>
                <p className="leading-relaxed text-slate-600 dark:text-slate-300">
                  {aiReport.mtfAlignment.summary}
                </p>
                <dl className="space-y-1.5 pt-1 text-[11px]">
                  <div>
                    <dt className="inline font-medium text-slate-900 dark:text-slate-200">HTF Bias: </dt>
                    <dd className="inline text-slate-600 dark:text-slate-400">{aiReport.mtfAlignment.htfBias}</dd>
                  </div>
                  <div>
                    <dt className="inline font-medium text-slate-900 dark:text-slate-200">LTF Context: </dt>
                    <dd className="inline text-slate-600 dark:text-slate-400">{aiReport.mtfAlignment.ltfExecutionContext}</dd>
                  </div>
                  <div>
                    <dt className="inline font-medium text-slate-900 dark:text-slate-200">Cycle Position: </dt>
                    <dd className="inline text-slate-600 dark:text-slate-400">{aiReport.mtfAlignment.cyclePosition}</dd>
                  </div>
                </dl>
              </section>

              {/* Key Levels & Invalidation */}
              <section className="space-y-2">
                <h4 className="font-semibold text-slate-900 dark:text-slate-100">
                  Key Levels & Invalidation
                </h4>
                <div className="divide-y divide-slate-100 dark:divide-slate-800/80">
                  {aiReport.keyLevels.map((lvl, idx) => (
                    <div key={idx} className="py-1.5 flex items-baseline justify-between gap-2">
                      <div>
                        <div className="font-medium text-slate-900 dark:text-slate-200">{lvl.label}</div>
                        <div className="text-[11px] text-slate-500 dark:text-slate-400">{lvl.role}</div>
                      </div>
                      <span className="font-mono tabular-nums font-medium text-slate-900 dark:text-slate-100 shrink-0">
                        {lvl.price}
                      </span>
                    </div>
                  ))}
                </div>
                <div className="pt-2 border-t border-slate-200 dark:border-slate-800">
                  <span className="font-medium text-rose-700 dark:text-rose-400">Invalidation: </span>
                  <span className="text-slate-700 dark:text-slate-300">{aiReport.invalidation}</span>
                </div>
              </section>
            </div>
          )}
        </div>
      )}
    </aside>
  );
};
