import React from 'react';
import { ArrowDownRight, ArrowUpRight, Minus } from 'lucide-react';
import { MtfRow, SymbolId, TimeframeId } from '../types/market';
import { formatPrice } from '../engine/marketStructure';
import { getSymbolInfo } from '../engine/symbolCatalog';

interface MtfMatrixViewProps {
  symbol: SymbolId;
  activeTimeframe: TimeframeId;
  matrix: MtfRow[];
  onSelectTimeframe: (tf: TimeframeId) => void;
}

export const MtfMatrixView: React.FC<MtfMatrixViewProps> = ({
  symbol,
  activeTimeframe,
  matrix,
  onSelectTimeframe,
}) => {
  const macroDaily = matrix.find((r) => r.timeframe === '1d');
  const macroFourHour = matrix.find((r) => r.timeframe === '4h');
  const alignedCount = matrix.filter((r) => r.alignment === 'Aligned').length;

  return (
    <div className="max-w-6xl mx-auto px-6 py-8 space-y-8">
      {/* Header Row */}
      <div className="flex flex-col md:flex-row md:items-end justify-between gap-4 pb-6 border-b border-slate-200 dark:border-slate-800">
        <div className="space-y-1.5">
          <h1 className="text-2xl font-semibold tracking-tight text-slate-900 dark:text-slate-100">
            Multi-Timeframe Structure Alignment
          </h1>
          <p className="text-sm text-slate-600 dark:text-slate-400 max-w-2xl">
            Top-down alignment for {getSymbolInfo(symbol).ticker} from Daily macro wave cycles down to 5-minute execution structure. Select any timeframe row to inspect its chart directly.
          </p>
        </div>

        <div className="flex items-center gap-6 text-xs font-mono tabular-nums shrink-0">
          <div>
            <div className="font-sans text-slate-500 dark:text-slate-400">Daily Bias</div>
            <div className="mt-0.5 text-sm font-semibold capitalize text-slate-900 dark:text-slate-100">
              {macroDaily?.trend ?? '—'}
            </div>
          </div>
          <div>
            <div className="font-sans text-slate-500 dark:text-slate-400">4H Bias</div>
            <div className="mt-0.5 text-sm font-semibold capitalize text-slate-900 dark:text-slate-100">
              {macroFourHour?.trend ?? '—'}
            </div>
          </div>
          <div>
            <div className="font-sans text-slate-500 dark:text-slate-400">Confluence</div>
            <div className="mt-0.5 text-sm font-semibold text-slate-900 dark:text-slate-100">
              {alignedCount} / {matrix.length} aligned
            </div>
          </div>
        </div>
      </div>

      {/* High-Density Institutional Matrix Table */}
      <div className="border border-slate-200 dark:border-slate-800 rounded-lg overflow-hidden bg-white dark:bg-slate-950">
        <div className="overflow-x-auto">
          <table className="w-full text-left border-collapse">
            <thead>
              <tr className="border-b border-slate-200 dark:border-slate-800 bg-slate-50/80 dark:bg-slate-900/60 text-xs font-medium text-slate-500 dark:text-slate-400">
                <th className="py-3 px-4">Timeframe</th>
                <th className="py-3 px-4">Directional Bias</th>
                <th className="py-3 px-4">Wave Cycle Phase</th>
                <th className="py-3 px-4">Last Confirmed Break</th>
                <th className="py-3 px-4 text-right">Protected Level</th>
                <th className="py-3 px-4 text-right">Swings / Sweeps</th>
                <th className="py-3 px-4 text-right">HTF Alignment</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-200 dark:divide-slate-800 text-sm">
              {matrix.map((row) => {
                const isActive = row.timeframe === activeTimeframe;
                const biasColor =
                  row.trend === 'bullish'
                    ? 'text-emerald-700 dark:text-emerald-400'
                    : row.trend === 'bearish'
                      ? 'text-rose-600 dark:text-rose-400'
                      : 'text-amber-700 dark:text-amber-400';

                const alignColor =
                  row.alignment === 'Aligned'
                    ? 'text-emerald-700 dark:text-emerald-400'
                    : row.alignment === 'Counter-Trend Pullback'
                      ? 'text-amber-700 dark:text-amber-400'
                      : 'text-slate-900 dark:text-slate-100';

                return (
                  <tr
                    key={row.timeframe}
                    onClick={() => onSelectTimeframe(row.timeframe)}
                    className={`transition-colors cursor-pointer ${
                      isActive
                        ? 'bg-slate-50 dark:bg-slate-900/80'
                        : 'hover:bg-slate-50/70 dark:hover:bg-slate-900/40'
                    }`}
                  >
                    <td className="py-3.5 px-4 font-mono tabular-nums font-semibold text-slate-900 dark:text-slate-100 whitespace-nowrap">
                      {row.label}
                      {isActive && (
                        <span className="ml-2 font-sans text-xs font-normal text-slate-500 dark:text-slate-400">
                          Active
                        </span>
                      )}
                    </td>

                    <td className="py-3.5 px-4 whitespace-nowrap">
                      <span className={`inline-flex items-center gap-1.5 font-medium capitalize ${biasColor}`}>
                        {row.trend === 'bullish' ? (
                          <ArrowUpRight className="w-4 h-4 shrink-0" />
                        ) : row.trend === 'bearish' ? (
                          <ArrowDownRight className="w-4 h-4 shrink-0" />
                        ) : (
                          <Minus className="w-4 h-4 shrink-0" />
                        )}
                        {row.trend}
                      </span>
                    </td>

                    <td className="py-3.5 px-4 text-slate-700 dark:text-slate-300">
                      {row.wavePhase}
                    </td>

                    <td className="py-3.5 px-4 whitespace-nowrap">
                      {row.lastEvent !== 'None' && row.lastEventLevel !== null ? (
                        <div className="flex items-center gap-2">
                          <span
                            className={`text-xs font-semibold ${
                              row.lastEventDirection === 'bullish'
                                ? 'text-emerald-700 dark:text-emerald-400'
                                : 'text-rose-600 dark:text-rose-400'
                            }`}
                          >
                            {row.lastEvent}
                          </span>
                          <span className="text-slate-400" aria-hidden="true">
                            ·
                          </span>
                          <span className="font-mono tabular-nums text-xs text-slate-700 dark:text-slate-300">
                            {formatPrice(row.lastEventLevel, symbol)}
                          </span>
                        </div>
                      ) : (
                        <span className="text-xs text-slate-400">No body break</span>
                      )}
                    </td>

                    <td className="py-3.5 px-4 text-right font-mono tabular-nums whitespace-nowrap">
                      {row.protectedLevel !== null ? (
                        <div>
                          <div className="text-slate-900 dark:text-slate-100 font-medium">
                            {formatPrice(row.protectedLevel, symbol)}
                          </div>
                          <div className="font-sans text-[11px] text-slate-500 dark:text-slate-400">
                            {row.protectedType}
                          </div>
                        </div>
                      ) : (
                        <span className="text-slate-400">—</span>
                      )}
                    </td>

                    <td className="py-3.5 px-4 text-right font-mono tabular-nums text-xs text-slate-600 dark:text-slate-400 whitespace-nowrap">
                      {row.pivotCount} pivots / {row.sweepCount} sweeps
                    </td>

                    <td className={`py-3.5 px-4 text-right text-xs font-medium whitespace-nowrap ${alignColor}`}>
                      {row.alignment}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </div>

      {/* Top-Down Methodology Reference Strip (3 Clean Editorial Columns, No Nested Cards) */}
      <div className="grid grid-cols-1 md:grid-cols-3 gap-8 pt-2">
        <div className="space-y-1.5">
          <h3 className="text-sm font-semibold text-slate-900 dark:text-slate-100">
            01. Macro Swing Filtering
          </h3>
          <p className="text-xs leading-relaxed text-slate-600 dark:text-slate-400">
            Each timeframe filters minor inside-bar pullbacks using ATR displacement thresholds and strict high/low alternation, ensuring only trend-defining swings carry structural weight.
          </p>
        </div>
        <div className="space-y-1.5">
          <h3 className="text-sm font-semibold text-slate-900 dark:text-slate-100">
            02. Body-Close Confirmation
          </h3>
          <p className="text-xs leading-relaxed text-slate-600 dark:text-slate-400">
            Valid BOS and CHoCH breaks require a decisive candle body close beyond the reference swing. Wicks that pierce levels and close back inside are isolated as liquidity sweeps.
          </p>
        </div>
        <div className="space-y-1.5">
          <h3 className="text-sm font-semibold text-slate-900 dark:text-slate-100">
            03. Fractal Wave Alignment
          </h3>
          <p className="text-xs leading-relaxed text-slate-600 dark:text-slate-400">
            A lower-timeframe Change of Character against the Daily or 4H trend marks an internal pullback wave rather than a macro reversal until the higher-timeframe protected level breaks.
          </p>
        </div>
      </div>
    </div>
  );
};
