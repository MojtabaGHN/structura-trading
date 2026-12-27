import type { OteScanHit } from '../types/market';

export function OriginHuntBadge({ hit }: { hit: OteScanHit }) {
  const hunt = hit.originHunt;
  const level = hunt?.level ?? hit.originSweepPrice;
  const side = hit.direction === 'bullish' ? 'کف قبلی' : 'سقف قبلی';
  const title = level == null ? undefined : `${side} ${level} · تعداد هانت ${hunt?.count ?? 1}`;
  return (
    <span dir="rtl" title={title} className={hit.hasOriginLiquiditySweep
      ? 'block text-[10px] font-semibold text-emerald-600 dark:text-emerald-400'
      : 'block text-[10px] text-slate-500 dark:text-slate-400'}>
      {hit.hasOriginLiquiditySweep == null ? 'هانت نامشخص'
        : hit.hasOriginLiquiditySweep ? `هانت ${hunt?.kind ?? 'Liq'}` : 'بدون هانت'}
    </span>
  );
}
