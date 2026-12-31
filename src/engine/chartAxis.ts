import {
  PriceScaleMode,
  TickMarkType,
  type IPrimitivePaneRenderer,
  type IPrimitivePaneView,
  type ISeriesApi,
  type ISeriesPrimitive,
  type IChartApi,
  type SeriesAttachedParameter,
  type Time,
} from 'lightweight-charts';
import type { SymbolDefinition } from '../engine/symbolCatalog.ts';
import type { TimeframeId } from '../types/market.ts';

export type AxisSymbolMeta = Pick<
  SymbolDefinition,
  'id' | 'quote' | 'unit' | 'category' | 'precision' | 'minMove'
>;

export interface ComputedPriceTick {
  price: number;
  y: number;
  label: string;
  step: number;
}

const SHORT_MONTHS = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
] as const;

const IRAN_COMPACT_QUOTES = new Set(['IR', 'IRR', 'TMN', 'IRT']);

/**
 * Returns true for ALL Iranian Rial / Toman symbols (IR, IRR, TMN, IRT, TSE stocks, Nobitex Rial crypto).
 */
export function isCompactIranianSymbol(meta: AxisSymbolMeta): boolean {
  if (meta.unit === 'irr' || meta.unit === 'tmn') return true;
  if (meta.category === 'iran_stocks' || meta.category === 'crypto_irr') return true;
  const quoteUpper = (meta.quote ?? '').trim().toUpperCase();
  if (IRAN_COMPACT_QUOTES.has(quoteUpper)) return true;
  const idUpper = (meta.id ?? '').trim().toUpperCase();
  if (/(?:IRR|TMN|IRT)$/.test(idUpper)) return true;
  if (/(?:^|[/_\-])IR$/.test(idUpper)) return true;
  return false;
}

/**
 * Returns the smallest nice step strictly of the form {1, 2, 5} * 10^n that is >= rawStep.
 * Examples: 8 -> 10, 14 -> 20, 31 -> 50, 62 -> 100, 0.014 -> 0.02.
 */
export function niceStep125(rawStep: number): number {
  if (!Number.isFinite(rawStep) || rawStep <= 0) return 1;
  const exp = Math.floor(Math.log10(rawStep));
  const pow10 = Math.pow(10, exp);
  const frac = rawStep / pow10;
  let mult = 10;
  if (frac <= 1 + 1e-9) mult = 1;
  else if (frac <= 2 + 1e-9) mult = 2;
  else if (frac <= 5 + 1e-9) mult = 5;
  return mult * pow10;
}

/**
 * Strips unnecessary trailing zeros from a fixed-decimal numeric string (e.g. "137.00" -> "137", "137.50" -> "137.5").
 */
function trimTrailingZeros(fixed: string): string {
  if (!fixed.includes('.')) return fixed;
  return fixed.replace(/\.?0+$/, '');
}

/**
 * Determines the suffix (K / M / B / T) and divisor for compact Iranian Rial / Toman numbers.
 */
function getCompactScale(absValue: number): { divisor: number; suffix: '' | 'K' | 'M' | 'B' | 'T' } {
  if (absValue >= 1e12) return { divisor: 1e12, suffix: 'T' };
  if (absValue >= 1e9) return { divisor: 1e9, suffix: 'B' };
  if (absValue >= 1e6) return { divisor: 1e6, suffix: 'M' };
  if (absValue >= 1e3) return { divisor: 1e3, suffix: 'K' };
  return { divisor: 1, suffix: '' };
}

/**
 * Formats an Iranian Rial/Toman price compactly (K / M / B / T) for axis ticks & side price tags.
 * Automatically adapts decimal precision to `step` (zoom level) so adjacent ticks remain distinguishable.
 * Exact full numbers in detail views (`formatPrice`) remain completely unchanged.
 */
export function formatCompactIranianPrice(
  value: number,
  options?: { step?: number; minDecimals?: number; maxDecimals?: number; isSideTag?: boolean }
): string {
  if (!Number.isFinite(value)) return '';
  if (Math.abs(value) < 1e-9) return '0';

  const sign = value < 0 ? '-' : '';
  const abs = Math.abs(value);
  const { divisor, suffix } = getCompactScale(abs);
  const scaled = abs / divisor;
  const maxDec = options?.maxDecimals ?? 4;
  const minDec = options?.minDecimals ?? 0;

  let decimals = minDec;
  if (options?.step !== undefined && Number.isFinite(options.step) && options.step > 0) {
    const scaledStep = options.step / divisor;
    if (scaledStep >= 1 - 1e-9) {
      decimals = 0;
    } else if (scaledStep >= 0.1 - 1e-9) {
      decimals = 1;
    } else if (scaledStep >= 0.01 - 1e-9) {
      decimals = 2;
    } else if (scaledStep >= 0.001 - 1e-9) {
      decimals = 3;
    } else {
      decimals = 4;
    }
    if (options.isSideTag && suffix !== '') {
      // Side tag (last price / crosshair) gets +1 digit of precision over tick step when helpful, capped cleanly
      decimals = Math.min(maxDec, Math.max(decimals, scaled < 10 ? 2 : scaled < 100 ? 1 : decimals));
    }
  } else if (suffix !== '') {
    // Standalone side tag without known zoom step: keep crisp & compact (<= 6-7 chars)
    if (scaled >= 100) decimals = options?.isSideTag ? 1 : 0;
    else if (scaled >= 10) decimals = 2;
    else decimals = 2;
  } else {
    decimals = 0;
  }

  decimals = Math.max(minDec, Math.min(maxDec, decimals));

  // Handle boundary rollover (e.g. 999.96K rounding to 1000K -> 1M)
  const factor = Math.pow(10, decimals);
  const roundedScaled = Math.round(scaled * factor) / factor;
  if (roundedScaled >= 1000 && suffix !== 'T') {
    const next = getCompactScale(abs * 1.001);
    if (next.divisor > divisor) {
      const nextScaled = abs / next.divisor;
      const nextText = trimTrailingZeros(nextScaled.toFixed(Math.min(2, maxDec)));
      return `${sign}${nextText}${next.suffix}`;
    }
  }

  const formatted = decimals > 0 ? trimTrailingZeros(roundedScaled.toFixed(decimals)) : String(Math.round(roundedScaled));
  return `${sign}${formatted}${suffix}`;
}

function decimalsForStep(step: number, maxPrecision = 8): number {
  if (!Number.isFinite(step) || step <= 0) return 0;
  if (step >= 1 - 1e-9) return 0;
  const dec = Math.ceil(-Math.log10(step) - 1e-9);
  return Math.max(0, Math.min(maxPrecision, dec));
}

/**
 * Formats a price for the chart's right axis (ticks or side tags), honoring unit type and zoom step.
 */
export function formatAxisPrice(
  value: number,
  meta: AxisSymbolMeta,
  options?: { step?: number; isSideTag?: boolean; extraDecimals?: number }
): string {
  if (!Number.isFinite(value)) return '';
  const extra = options?.extraDecimals ?? 0;

  if (isCompactIranianSymbol(meta)) {
    const base = formatCompactIranianPrice(value, {
      step: options?.step,
      isSideTag: options?.isSideTag,
      minDecimals: extra,
      maxDecimals: 4,
    });
    return base;
  }

  if (meta.unit === 'percent') {
    const stepDec = options?.step !== undefined ? decimalsForStep(options.step, 3) : 2;
    const dec = Math.min(3, Math.max(options?.isSideTag ? 2 : 0, stepDec + extra));
    return `${dec > 0 ? trimTrailingZeros(value.toFixed(dec)) : Math.round(value)}%`;
  }

  if (meta.unit === 'billions') {
    const abs = Math.abs(value);
    if (abs >= 1000) {
      const scaled = value / 1000;
      const stepDec = options?.step !== undefined ? decimalsForStep(options.step / 1000, 3) : 2;
      const dec = Math.min(3, Math.max(options?.isSideTag ? 2 : 0, stepDec + extra));
      return `${trimTrailingZeros(scaled.toFixed(dec))}T`;
    }
    const stepDec = options?.step !== undefined ? decimalsForStep(options.step, 2) : 1;
    const dec = Math.min(2, Math.max(options?.isSideTag ? 1 : 0, stepDec + extra));
    return `${trimTrailingZeros(value.toFixed(dec))}B`;
  }

  // Standard USD / BTC / Forex / Stock prices
  const maxPrec = Math.min(8, Math.max(0, meta.precision));
  const stepDec =
    options?.step !== undefined ? decimalsForStep(options.step, maxPrec) : maxPrec;
  const dec = options?.isSideTag
    ? Math.min(maxPrec, Math.max(stepDec, meta.precision <= 2 ? meta.precision : Math.min(maxPrec, stepDec + 1)))
    : Math.min(maxPrec, stepDec + extra);

  if (Math.abs(value) >= 1000 && dec === 0) {
    return Math.round(value).toLocaleString('en-US');
  }
  if (Math.abs(value) >= 1000) {
    return value.toLocaleString('en-US', {
      minimumFractionDigits: options?.isSideTag ? dec : 0,
      maximumFractionDigits: dec,
    });
  }
  return options?.isSideTag ? value.toFixed(dec) : trimTrailingZeros(value.toFixed(dec));
}

/**
 * Generates clean price axis ticks strictly on round 1, 2, 5 × 10^n multiples
 * for BOTH Linear and Logarithmic price scales, with strict anti-overlap pixel spacing
 * and guaranteed distinct labels when zoomed in.
 */
export function generateNicePriceTicks(params: {
  minPrice: number;
  maxPrice: number;
  heightPx: number;
  isLog: boolean;
  meta: AxisSymbolMeta;
  priceToY: (price: number) => number | null;
  minSpacingPx?: number;
  edgePadPx?: number;
}): { ticks: ComputedPriceTick[]; activeStep: number } {
  const { minPrice, maxPrice, heightPx, isLog, meta, priceToY } = params;
  const minSpacingPx = params.minSpacingPx ?? 34;
  const edgePadPx = params.edgePadPx ?? 11;

  if (
    !Number.isFinite(minPrice) ||
    !Number.isFinite(maxPrice) ||
    maxPrice <= minPrice ||
    heightPx < 30
  ) {
    return { ticks: [], activeStep: meta.minMove || 1 };
  }

  const effectiveMinMove =
    isCompactIranianSymbol(meta) ? Math.max(1, meta.minMove || 1) : Math.max(1e-10, meta.minMove || 1e-8);
  const rawTicks: Array<{ price: number; y: number; step: number }> = [];
  let representativeStep = effectiveMinMove;

  const canPlaceAtY = (y: number | null, placed: Array<{ y: number }>): y is number => {
    if (y === null || !Number.isFinite(y)) return false;
    if (y < edgePadPx || y > heightPx - edgePadPx) return false;
    for (let i = 0; i < placed.length; i++) {
      if (Math.abs(placed[i].y - y) < minSpacingPx * 0.9) return false;
    }
    return true;
  };

  if (isLog && minPrice > 0 && maxPrice / minPrice >= 1.45) {
    // Logarithmic mode over a wide ratio: generate strict 1, 2, 5 × 10^n ticks per decade
    const minExp = Math.floor(Math.log10(minPrice));
    const maxExp = Math.ceil(Math.log10(maxPrice));
    const totalDecades = Math.max(0.2, Math.log10(maxPrice) - Math.log10(minPrice));

    // Candidate steps relative to each decade d = 10^e, ordered finest -> coarsest
    const decadeMultipliers: number[] =
      totalDecades >= 2.2
        ? [1, 2, 5] // 100, 200, 500, 1K, 2K, 5K...
        : [0.1, 0.2, 0.5, 1, 2, 5]; // allows 10, 20, 30... or 10, 12, 14... within a single decade!

    for (let exp = minExp; exp <= maxExp; exp++) {
      const decadeBase = Math.pow(10, exp);
      const decadeLo = Math.max(minPrice, decadeBase);
      const decadeHi = Math.min(maxPrice, decadeBase * 10);
      if (decadeHi <= decadeLo) continue;

      const yLo = priceToY(decadeLo);
      const yHi = priceToY(decadeHi);
      if (yLo === null || yHi === null) continue;
      const decadePx = Math.abs(yLo - yHi);
      if (decadePx < 4) continue;

      // Pick the finest 1/2/5 step in this decade whose average spacing meets minSpacingPx
      const maxDecadeTicks = Math.max(1, Math.floor(decadePx / minSpacingPx));
      const desiredStep = (decadeHi - decadeLo) / maxDecadeTicks;
      let chosenStep = decadeBase * 5;
      for (const m of decadeMultipliers) {
        const s = m * decadeBase;
        if (s >= Math.max(effectiveMinMove, desiredStep * 0.85)) {
          chosenStep = s;
          break;
        }
      }
      // If spanning many decades, keep strict decade anchors (1, 2, 5 × 10^e)
      if (totalDecades >= 2.2) {
        const majorBases = [1, 2, 5];
        for (const mult of majorBases) {
          const val = mult * decadeBase;
          if (val < minPrice || val > maxPrice) continue;
          const y = priceToY(val);
          if (canPlaceAtY(y, rawTicks)) {
            rawTicks.push({ price: val, y, step: decadeBase });
            representativeStep = decadeBase;
          }
        }
      } else {
        const firstMult = Math.ceil(decadeLo / chosenStep - 1e-9);
        const lastMult = Math.floor(decadeHi / chosenStep + 1e-9);
        for (let m = firstMult; m <= lastMult; m++) {
          const val = Number((m * chosenStep).toPrecision(12));
          if (val <= 0 || val < minPrice || val > maxPrice) continue;
          const y = priceToY(val);
          if (canPlaceAtY(y, rawTicks)) {
            rawTicks.push({ price: val, y, step: chosenStep });
            representativeStep = chosenStep;
          }
        }
      }
    }
  } else {
    // Linear scale (or tightly zoomed logarithmic scale where log is locally linear)
    const span = maxPrice - minPrice;
    const maxTicks = Math.max(2, Math.floor((heightPx - edgePadPx * 2) / minSpacingPx));
    const step = niceStep125(Math.max(effectiveMinMove, span / maxTicks));
    representativeStep = step;

    const firstMult = Math.ceil(minPrice / step - 1e-9);
    const lastMult = Math.floor(maxPrice / step + 1e-9);
    const maxIter = Math.min(lastMult, firstMult + 80);

    for (let m = firstMult; m <= maxIter; m++) {
      const val = Number((m * step).toPrecision(12));
      if (isLog && val <= 0) continue;
      const y = priceToY(val);
      if (canPlaceAtY(y, rawTicks)) {
        rawTicks.push({ price: val, y, step });
      }
    }
  }

  // Ensure ALL tick labels are 100% distinct when zoomed in tightly (never render duplicate labels like "137M, 137M")
  let extraDecimals = 0;
  let labeled: ComputedPriceTick[] = [];
  for (let attempt = 0; attempt <= 4; attempt++) {
    extraDecimals = attempt;
    labeled = rawTicks.map((t) => ({
      price: t.price,
      y: t.y,
      step: t.step,
      label: formatAxisPrice(t.price, meta, { step: t.step, extraDecimals }),
    }));
    let hasDuplicate = false;
    for (let i = 1; i < labeled.length; i++) {
      if (labeled[i].label === labeled[i - 1].label && Math.abs(labeled[i].price - labeled[i - 1].price) > 1e-12) {
        hasDuplicate = true;
        break;
      }
    }
    if (!hasDuplicate) break;
  }

  return { ticks: labeled, activeStep: representativeStep };
}

/**
 * Formats an array of prices for Lightweight Charts' `tickmarksFormatter` so native axis width
 * stays tightly fitted to compact labels and adjacent zoom levels stay distinct.
 */
export function formatAxisTickmarksBatch(
  prices: readonly number[],
  meta: AxisSymbolMeta
): string[] {
  if (prices.length === 0) return [];
  let minDiff = Infinity;
  for (let i = 1; i < prices.length; i++) {
    const d = Math.abs(prices[i] - prices[i - 1]);
    if (d > 1e-12 && d < minDiff) minDiff = d;
  }
  const step = Number.isFinite(minDiff) ? niceStep125(minDiff) : undefined;

  for (let extra = 0; extra <= 4; extra++) {
    const out = prices.map((p) => formatAxisPrice(p, meta, { step, extraDecimals: extra }));
    let dup = false;
    for (let i = 1; i < out.length; i++) {
      if (out[i] === out[i - 1] && Math.abs(prices[i] - prices[i - 1]) > 1e-12) {
        dup = true;
        break;
      }
    }
    if (!dup || extra === 4) return out;
  }
  return prices.map((p) => formatAxisPrice(p, meta, { step }));
}

/**
 * Zero-allocation, high-readability time axis formatter for Lightweight Charts `tickMarkFormatter`.
 * Avoids Intl.DateTimeFormat object churn during rapid panning/zooming.
 */
export function formatReadableTimeTick(
  time: Time,
  tickMarkType: TickMarkType,
  timeframe: TimeframeId
): string {
  let d: Date;
  if (typeof time === 'number') {
    d = new Date(time * 1000);
  } else if (typeof time === 'string') {
    d = new Date(time);
  } else {
    d = new Date(Date.UTC(time.year, time.month - 1, time.day));
  }
  if (Number.isNaN(d.getTime())) return '';

  const year = d.getUTCFullYear();
  const monthIdx = d.getUTCMonth();
  const mon = SHORT_MONTHS[monthIdx];
  const day = d.getUTCDate();
  const hh = String(d.getUTCHours()).padStart(2, '0');
  const mm = String(d.getUTCMinutes()).padStart(2, '0');

  if (tickMarkType === TickMarkType.Year) {
    return String(year);
  }
  if (tickMarkType === TickMarkType.Month) {
    return monthIdx === 0 ? `${mon} '${String(year).slice(-2)}` : mon;
  }
  if (tickMarkType === TickMarkType.DayOfMonth) {
    return timeframe === '1M' ? `${mon} '${String(year).slice(-2)}` : `${day} ${mon}`;
  }
  if (tickMarkType === TickMarkType.Time) {
    return `${hh}:${mm}`;
  }
  const ss = String(d.getUTCSeconds()).padStart(2, '0');
  return `${hh}:${mm}:${ss}`;
}

/**
 * Lightweight Charts v5 Series Primitive that renders:
 * 1. Exact 1, 2, 5 × 10^n horizontal gridlines underneath candles (`paneViews` zOrder='bottom')
 * 2. Exact 1, 2, 5 × 10^n price axis labels underneath last-value & crosshair tags (`priceAxisPaneViews` zOrder='bottom')
 *
 * Frame-memoized by visible price bounds + height + scale mode so moving/zooming never repeats calculations.
 */
export class NicePriceAxisPrimitive implements ISeriesPrimitive<Time> {
  private _chart: IChartApi | null = null;
  private _series: ISeriesApi<'Candlestick'> | null = null;
  private _requestUpdate: (() => void) | null = null;
  private _meta: AxisSymbolMeta;
  private _darkMode: boolean;
  private _onStepChange?: (step: number) => void;

  private _cacheKey = '';
  private _cachedTicks: ComputedPriceTick[] = [];
  private _activeStep = 1;

  private readonly _paneViews: readonly IPrimitivePaneView[];
  private readonly _priceAxisPaneViews: readonly IPrimitivePaneView[];

  constructor(
    meta: AxisSymbolMeta,
    darkMode: boolean,
    onStepChange?: (step: number) => void
  ) {
    this._meta = meta;
    this._darkMode = darkMode;
    this._onStepChange = onStepChange;

    const gridRenderer: IPrimitivePaneRenderer = {
      draw: (target) => {
        target.useMediaCoordinateSpace(({ context: ctx, mediaSize }) => {
          const ticks = this._ensureTicks(mediaSize.height);
          if (ticks.length === 0) return;
          ctx.save();
          ctx.strokeStyle = this._darkMode ? 'rgba(42, 46, 57, 0.55)' : '#F0F3FA';
          ctx.lineWidth = 1;
          ctx.beginPath();
          for (let i = 0; i < ticks.length; i++) {
            const y = Math.round(ticks[i].y) + 0.5;
            ctx.moveTo(0, y);
            ctx.lineTo(mediaSize.width, y);
          }
          ctx.stroke();
          ctx.restore();
        });
      },
    };

    const axisLabelRenderer: IPrimitivePaneRenderer = {
      draw: (target) => {
        target.useMediaCoordinateSpace(({ context: ctx, mediaSize }) => {
          const ticks = this._ensureTicks(mediaSize.height);
          if (ticks.length === 0) return;
          ctx.save();
          ctx.font = '500 10.5px "JetBrains Mono", "Plus Jakarta Sans", -apple-system, sans-serif';
          ctx.fillStyle = this._darkMode ? '#94A3B8' : '#475569';
          ctx.textAlign = 'left';
          ctx.textBaseline = 'middle';
          const textX = 5;
          const maxLabelWidth = Math.max(24, mediaSize.width - 7);
          for (let i = 0; i < ticks.length; i++) {
            const t = ticks[i];
            ctx.fillText(t.label, textX, Math.round(t.y) + 0.5, maxLabelWidth);
          }
          ctx.restore();
        });
      },
    };

    this._paneViews = [
      {
        zOrder: () => 'bottom',
        renderer: () => gridRenderer,
      },
    ];

    this._priceAxisPaneViews = [
      {
        zOrder: () => 'bottom',
        renderer: () => axisLabelRenderer,
      },
    ];
  }

  attached(param: SeriesAttachedParameter<Time>): void {
    this._chart = param.chart;
    this._series = param.series as ISeriesApi<'Candlestick'>;
    this._requestUpdate = param.requestUpdate;
    this._cacheKey = '';
  }

  detached(): void {
    this._chart = null;
    this._series = null;
    this._requestUpdate = null;
    this._cachedTicks = [];
    this._cacheKey = '';
  }

  invalidate(): void {
    this._cacheKey = '';
    this._requestUpdate?.();
  }

  setConfig(meta: AxisSymbolMeta, darkMode: boolean): void {
    const changed =
      this._darkMode !== darkMode ||
      this._meta.id !== meta.id ||
      this._meta.unit !== meta.unit ||
      this._meta.quote !== meta.quote ||
      this._meta.precision !== meta.precision ||
      this._meta.minMove !== meta.minMove;
    this._meta = meta;
    this._darkMode = darkMode;
    if (changed) {
      this._cacheKey = '';
      this._requestUpdate?.();
    }
  }

  getActiveStep(): number {
    return this._activeStep;
  }

  paneViews(): readonly IPrimitivePaneView[] {
    return this._paneViews;
  }

  priceAxisPaneViews(): readonly IPrimitivePaneView[] {
    return this._priceAxisPaneViews;
  }

  private _ensureTicks(heightPx: number): ComputedPriceTick[] {
    const chart = this._chart;
    const series = this._series;
    if (!chart || !series || heightPx < 30) return [];

    const topPrice = series.coordinateToPrice(0);
    const botPrice = series.coordinateToPrice(heightPx - 1);
    if (
      topPrice === null ||
      botPrice === null ||
      !Number.isFinite(topPrice) ||
      !Number.isFinite(botPrice)
    ) {
      return [];
    }

    const minPrice = Math.min(Number(topPrice), Number(botPrice));
    const maxPrice = Math.max(Number(topPrice), Number(botPrice));
    if (maxPrice <= minPrice) return [];

    const isLog = chart.priceScale('right').options().mode === PriceScaleMode.Logarithmic;
    const roundedH = Math.round(heightPx);
    // Quantize bounds tightly enough for crisp pan/zoom while deduplicating identical pane + axis calls in the same frame
    const key = `${this._meta.id}|${roundedH}|${isLog ? 1 : 0}|${minPrice.toPrecision(9)}|${maxPrice.toPrecision(9)}`;
    if (key === this._cacheKey) {
      return this._cachedTicks;
    }

    const { ticks, activeStep } = generateNicePriceTicks({
      minPrice,
      maxPrice,
      heightPx: roundedH,
      isLog,
      meta: this._meta,
      priceToY: (p) => {
        const c = series.priceToCoordinate(p);
        return c === null ? null : Number(c);
      },
      minSpacingPx: 34,
      edgePadPx: 11,
    });

    this._cacheKey = key;
    this._cachedTicks = ticks;
    if (Math.abs(activeStep - this._activeStep) > 1e-12) {
      this._activeStep = activeStep;
      this._onStepChange?.(activeStep);
    }
    return ticks;
  }
}
