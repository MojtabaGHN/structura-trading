import type { OteScanHit } from '../types/market';

type HuntInfo = Pick<OteScanHit, 'originHunt' | 'returnHunt' | 'hasOriginLiquiditySweep' | 'confluence'>;

function statusColor(value?: boolean) {
  if (value == null) return 'text-slate-500 dark:text-slate-400';
  return value ? 'text-emerald-700 dark:text-emerald-400' : 'text-rose-700 dark:text-rose-400';
}

function HuntStatus({ value }: { value?: boolean }) {
  return (
    <span className={`whitespace-nowrap ${statusColor(value)}`}>
      {value == null ? 'هانت نامشخص —' : value ? 'هانت دارد ✓' : 'بدون هانت ✕'}
    </span>
  );
}

export function OriginHuntBadge({ hit }: { hit: HuntInfo }) {
  const pair = hit.confluence;
  const paired = pair?.status === 'strong_ote';
  const quote = pair?.relation === 'same' ? pair.pairTicker.split('/').pop() : pair?.pairTicker;
  const title = hit.originHunt ? `هانت ${hit.originHunt.kind} · سطح ${hit.originHunt.level} · تعداد ${hit.originHunt.count}` : undefined;
  return (
    <span dir="rtl" title={title} className="mt-1 flex flex-wrap items-center gap-x-2 gap-y-0.5 text-[10px] font-semibold leading-4">
      <HuntStatus value={hit.returnHunt || hit.hasOriginLiquiditySweep} />
      {pair && (
        <span className="inline-flex flex-wrap items-center gap-x-1" title={`${pair.pairTicker} · ${pair.noteFa}`}>
          <span className={`whitespace-nowrap ${statusColor(pair.pairHunt == null && !paired ? undefined : paired)}`}>
            <bdi dir="ltr">{quote}</bdi> {paired ? '✓' : pair.pairHunt == null ? '—' : '✕'}
          </span>
          <HuntStatus value={pair.pairHunt} />
        </span>
      )}
      {hit.returnHunt && <span className="text-emerald-700 dark:text-emerald-400">بازگشت به OTE پس از هانت</span>}
    </span>
  );
}
