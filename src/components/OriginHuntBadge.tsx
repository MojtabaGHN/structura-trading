import { buildSignalWitnessSummary, type WitnessInput, type WitnessItemState } from '../engine/signalWitness';

function chipTone(state: WitnessItemState): string {
  switch (state) {
    case 'aligned':
      return 'border-emerald-300/80 dark:border-emerald-700/80 bg-emerald-50/90 dark:bg-emerald-950/50 text-emerald-700 dark:text-emerald-300';
    case 'waiting':
      return 'border-sky-300/80 dark:border-sky-700/80 bg-sky-50/80 dark:bg-sky-950/40 text-sky-700 dark:text-sky-300';
    case 'conflict':
      return 'border-amber-300/90 dark:border-amber-700/80 bg-amber-50/80 dark:bg-amber-950/40 text-amber-800 dark:text-amber-300';
    default:
      return 'border-slate-200/80 dark:border-slate-800 bg-slate-50/80 dark:bg-slate-900/60 text-slate-500 dark:text-slate-400';
  }
}

export function OriginHuntBadge({ hit }: { hit: WitnessInput }) {
  const summary = buildSignalWitnessSummary(hit);
  const marketTitle = hit.confluence?.marketSummaryFa;

  const scoreTone =
    summary.alignedCount >= 2 || (summary.totalCount > 0 && summary.alignedCount === summary.totalCount)
      ? 'border-emerald-300/80 dark:border-emerald-700/80 bg-emerald-50 dark:bg-emerald-950/50 text-emerald-700 dark:text-emerald-300'
      : summary.alignedCount > 0
        ? 'border-teal-300/80 dark:border-teal-700/80 bg-teal-50/80 dark:bg-teal-950/40 text-teal-700 dark:text-teal-300'
        : 'border-slate-200/80 dark:border-slate-800 bg-slate-50/80 dark:bg-slate-900/60 text-slate-500 dark:text-slate-400';

  return (
    <span dir="rtl" className="mt-1 flex flex-wrap items-center gap-1 text-[9.5px] font-semibold leading-none">
      {summary.totalCount >= 2 && (
        <span
          dir="ltr"
          title={`تعداد گواه‌های هم‌سو: ${summary.alignedCount} از ${summary.totalCount}`}
          className={`inline-flex items-center px-1.5 py-0.5 rounded-full border font-mono text-[9px] font-bold tabular-nums ${scoreTone}`}
        >
          هم‌سویی {summary.alignedCount}/{summary.totalCount} · {Math.round(100 * summary.alignedCount / summary.totalCount)}%
        </span>
      )}

      {summary.items.map((item) => (
        <span
          key={item.id}
          title={item.tooltip}
          className={`inline-flex items-center gap-1 px-1.5 py-0.5 rounded-full border whitespace-nowrap ${chipTone(item.state)}`}
        >
          <span>{item.label}</span>
          <span dir="ltr" className="font-mono font-bold">
            {item.symbol}
          </span>
          {item.subBadge && (
            <span className="text-[8.5px] text-emerald-700 dark:text-emerald-300 font-bold">
              · {item.subBadge}
            </span>
          )}
        </span>
      ))}

      {summary.leadersTotal > 0 && summary.leadersAligned > 0 && (
        <span
          title={marketTitle ?? `همسویی شاخص‌های بازار: ${summary.leadersAligned} از ${summary.leadersTotal}`}
          className="inline-flex items-center gap-0.5 px-1.5 py-0.5 rounded-full border border-teal-300/80 dark:border-teal-700/80 bg-teal-50/80 dark:bg-teal-950/40 text-teal-700 dark:text-teal-300 whitespace-nowrap"
        >
          <span>شاخص بازار</span>
          <span dir="ltr" className="font-mono font-bold tabular-nums">
            {summary.leadersAligned}/{summary.leadersTotal}
          </span>
        </span>
      )}
    </span>
  );
}
