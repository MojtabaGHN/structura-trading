import type { OteScanHit, TrendDirection } from '../types/market';

export type WitnessItemState = 'aligned' | 'waiting' | 'conflict' | 'neutral';

export interface SignalWitnessItem {
  id: 'hunt' | 'pair' | 'btc';
  label: string;
  state: WitnessItemState;
  symbol: string;
  subBadge?: string;
  tooltip: string;
}

export interface SignalWitnessSummary {
  items: SignalWitnessItem[];
  alignedCount: number;
  totalCount: number;
  leadersAligned: number;
  leadersTotal: number;
}

export type WitnessInput = Pick<
  OteScanHit,
  'originHunt' | 'returnHunt' | 'hasOriginLiquiditySweep' | 'confluence'
> & {
  symbol?: string;
  category?: OteScanHit['category'];
  direction?: TrendDirection;
};

function shortPairLabel(pairSymbol?: string, pairTicker?: string): string {
  const sym = (pairSymbol ?? '').trim().toUpperCase();
  if (sym === 'USDT.D') return 'USDT.D';
  if (sym === 'BTCUSDT' || sym === 'BTCUSDC' || sym === 'BTCUSD') return 'جفت BTC';
  if (sym.endsWith('BTC') && sym.length > 3) return 'جفت BTC';
  if (
    (sym.endsWith('USDT') && sym.length > 4) ||
    (sym.endsWith('USDC') && sym.length > 4) ||
    (sym.endsWith('USD') && sym.length > 3)
  ) {
    return 'جفت USD';
  }
  return pairTicker?.trim() || pairSymbol?.trim() || 'جفت';
}

function isCryptoOrIndexSymbol(symbol?: string, category?: OteScanHit['category']): boolean {
  if (category === 'crypto' || category === 'crypto_btc' || category === 'crypto_irr' || category === 'indices') {
    return true;
  }
  if (category === 'forex' || category === 'stocks' || category === 'iran_stocks') {
    return false;
  }
  const sym = (symbol ?? '').trim().toUpperCase();
  if (!sym) return false;
  return (
    sym.endsWith('USDT') ||
    sym.endsWith('USDC') ||
    sym.endsWith('BTC') ||
    sym === 'USDT.D' ||
    sym === 'BTC.D' ||
    sym.startsWith('TOTAL')
  );
}

export function buildSignalWitnessSummary(hit: WitnessInput): SignalWitnessSummary {
  const items: SignalWitnessItem[] = [];

  // 1. Own origin liquidity sweep / return after hunt
  const isReturnHunt = hit.returnHunt === true;
  const hasOwnHunt = isReturnHunt || hit.hasOriginLiquiditySweep === true;
  const huntState: WitnessItemState = hasOwnHunt ? 'aligned' : 'neutral';
  const huntTooltip = isReturnHunt
    ? 'بازگشت به OTE پس از هانت مبدأ'
    : hasOwnHunt
      ? hit.originHunt
        ? `هانت ${hit.originHunt.kind} · سطح ${hit.originHunt.level} · تعداد ${hit.originHunt.count}`
        : 'هانت نقدینگی مبدأ دارد'
      : 'بدون هانت مبدأ';

  items.push({
    id: 'hunt',
    label: isReturnHunt ? (hit.hasOriginLiquiditySweep ? 'هانت مبدأ و برگشت' : 'هانت برگشت') : hasOwnHunt ? 'هانت مبدأ' : hit.hasOriginLiquiditySweep === false ? 'بدون هانت' : 'هانت نامشخص',
    state: huntState,
    symbol: isReturnHunt ? '↺✓' : hasOwnHunt ? '✓' : '—',
    tooltip: huntTooltip,
  });

  // 2. Opposite pair witness (e.g. ETH/BTC for ETH/USDT, or ETH/USDT for ETH/BTC)
  const conf = hit.confluence;
  const pairSymUpper = (conf?.pairSymbol ?? '').trim().toUpperCase();
  if (conf && (pairSymUpper || conf.pairTicker)) {
    const label = shortPairLabel(conf.pairSymbol, conf.pairTicker);
    let state: WitnessItemState = 'neutral';
    if (
      conf.status === 'strong_ote' &&
      (conf.relation === 'inverse' ||
        !conf.pairDirection ||
        !hit.direction ||
        conf.pairDirection === hit.direction)
    ) {
      state = 'aligned';
    } else if (conf.status === 'conflict') {
      state = 'conflict';
    } else if (conf.status === 'waiting_ote') {
      state = 'waiting';
    }

    const stateSymbol =
      state === 'aligned' ? '✓' : state === 'waiting' ? '…' : state === 'conflict' ? '✕' : '—';

    const pairHuntSuffix =
      conf.pairHunt === true ? ' · جفت هم هانت دارد' : conf.pairHunt === false ? ' · جفت بدون هانت' : '';

    items.push({
      id: 'pair',
      label,
      state,
      symbol: stateSymbol,
      subBadge: conf.pairHunt === true ? 'هانت' : undefined,
      tooltip: `${conf.pairTicker || label}: ${conf.noteFa || state}${pairHuntSuffix}`,
    });
  }

  // 3. Bitcoin (BTCUSDT) OTE alignment in signal direction
  const symUpper = (hit.symbol ?? '').trim().toUpperCase();
  const isSelfBtc = symUpper === 'BTCUSDT' || symUpper === 'BTCUSDC' || symUpper === 'BTCUSD';
  const pairIsAlreadyBtc = pairSymUpper === 'BTCUSDT' || pairSymUpper === 'BTCUSDC';
  if (!isSelfBtc && !pairIsAlreadyBtc && isCryptoOrIndexSymbol(hit.symbol, hit.category)) {
    const btcWitness = conf?.marketWitnesses?.find(
      (w) => w.symbol.trim().toUpperCase() === 'BTCUSDT'
    );
    let btcState: WitnessItemState = 'neutral';
    if (btcWitness) {
      const status = btcWitness.status as string;
      if (
        (status === 'aligned_ote' || status === 'strong_ote') &&
        (!btcWitness.direction || !hit.direction || btcWitness.direction === hit.direction)
      ) {
        btcState = 'aligned';
      } else if (status === 'conflict') {
        btcState = 'conflict';
      } else if (status === 'waiting_ote') {
        btcState = 'waiting';
      }
    }
    const btcSymbol =
      btcState === 'aligned'
        ? '✓'
        : btcState === 'waiting'
          ? '…'
          : btcState === 'conflict'
            ? '✕'
            : '—';
    const btcTooltip =
      btcState === 'aligned'
        ? 'بیت‌کوین هم‌جهت در ناحیه OTE است'
        : btcState === 'waiting'
          ? 'بیت‌کوین در آستانه ورود به ناحیه OTE هم‌جهت'
          : btcState === 'conflict'
            ? 'بیت‌کوین در OTE مخالف است'
            : 'بیت‌کوین در این تایم‌فریم خارج از OTE هم‌جهت است';

    items.push({
      id: 'btc',
      label: 'BTC',
      state: btcState,
      symbol: btcSymbol,
      tooltip: btcTooltip,
    });
  }

  const alignedCount = items.reduce((acc, item) => acc + (item.state === 'aligned' ? 1 : 0), 0);
  const leadersAligned = conf?.alignedLeaders ?? 0;
  const leadersTotal = conf?.totalLeaders ?? 0;

  return {
    items,
    alignedCount,
    totalCount: items.length,
    leadersAligned,
    leadersTotal,
  };
}
