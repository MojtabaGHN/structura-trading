import { existsSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Resvg } from '@resvg/resvg-js';
import type {
  Candle,
  OteZone,
  StructureAnalysisResult,
  StructureBreak,
  TimeframeId,
} from '../types/market.ts';
import { formatPrice, TIMEFRAME_LABELS } from './marketStructure.ts';
import {
  computeSmartSnapshotWindow,
  findTriggerBreak,
  getOteColors,
  type ChartZoomMode,
  type SmartSnapshotWindowResult,
} from './signalAnalysis.ts';
import type { SymbolDefinition } from './symbolCatalog.ts';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const BUNDLED_FONT_DIR = path.resolve(__dirname, 'fonts');

const FONT_CANDIDATES = [
  path.join(BUNDLED_FONT_DIR, 'LiberationSans-Regular.ttf'),
  path.join(BUNDLED_FONT_DIR, 'LiberationSans-Bold.ttf'),
  path.join(BUNDLED_FONT_DIR, 'JetBrainsMono-Regular.ttf'),
  path.join(BUNDLED_FONT_DIR, 'JetBrainsMono-Bold.ttf'),
  // Linux system fallbacks if bundled fonts are ever absent
  '/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf',
  '/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf',
  '/usr/share/fonts/truetype/jetbrains-mono/JetBrainsMono-Regular.ttf',
  '/usr/share/fonts/truetype/jetbrains-mono/JetBrainsMono-Bold.ttf',
  '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
  '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
  '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
  '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf',
];

const RESOLVED_FONT_FILES = Array.from(new Set(FONT_CANDIDATES.filter((p) => existsSync(p))));

const SANS_FONT = 'Liberation Sans';
const MONO_FONT = 'JetBrains Mono';

function esc(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

function formatAxisTime(sec: number, tf: TimeframeId): string {
  const d = new Date(sec * 1000);
  const mo = d.toLocaleString('en-US', { month: 'short', timeZone: 'UTC' });
  const day = String(d.getUTCDate()).padStart(2, '0');
  const hh = String(d.getUTCHours()).padStart(2, '0');
  const mm = String(d.getUTCMinutes()).padStart(2, '0');
  if (tf === '1d') return `${mo} ${day}`;
  if (tf === '4h') return `${day} ${hh}:00`;
  return `${day} ${hh}:${mm}`;
}

function arrowSvg(cx: number, cy: number, isBull: boolean, color: string): string {
  if (isBull) {
    return (
      `<path d="M ${(cx - 4).toFixed(1)} ${(cy + 4).toFixed(1)} L ${(cx + 3.5).toFixed(1)} ${(cy - 3.5).toFixed(1)}" stroke="${color}" stroke-width="1.9" stroke-linecap="round"/>` +
      `<path d="M ${(cx - 1.5).toFixed(1)} ${(cy - 4).toFixed(1)} L ${(cx + 4.2).toFixed(1)} ${(cy - 4.2).toFixed(1)} L ${(cx + 4).toFixed(1)} ${(cy + 1.5).toFixed(1)} Z" fill="${color}"/>`
    );
  }
  return (
    `<path d="M ${(cx - 4).toFixed(1)} ${(cy - 4).toFixed(1)} L ${(cx + 3.5).toFixed(1)} ${(cy + 3.5).toFixed(1)}" stroke="${color}" stroke-width="1.9" stroke-linecap="round"/>` +
    `<path d="M ${(cx + 4).toFixed(1)} ${(cy - 1.5).toFixed(1)} L ${(cx + 4.2).toFixed(1)} ${(cy + 4.2).toFixed(1)} L ${(cx - 1.5).toFixed(1)} ${(cy + 4).toFixed(1)} Z" fill="${color}"/>`
  );
}

export interface ChartSnapshotOptions {
  candles: Candle[];
  analysis: StructureAnalysisResult;
  zone: OteZone;
  symDef: SymbolDefinition;
  timeframe: TimeframeId;
  touchLevel: 1 | 2 | 3;
  retracementPct: number;
  zoom?: ChartZoomMode;
  minBars?: number;
  width?: number;
}

export interface ChartSnapshotRenderResult {
  png: Buffer;
  framing: SmartSnapshotWindowResult;
  fromTime: number;
  toTime: number;
  width: number;
  height: number;
  renderMs: number;
}

/**
 * Renders a crisp, high-contrast TradingView-style PNG chart screenshot directly in memory
 * using bundled TrueType fonts (Liberation Sans + JetBrains Mono) and full-signal smart framing
 * so origin pivot, wave extreme, triggering BOS/CHoCH break line, OTE levels (0.618/0.705/0.786),
 * and prior structural context are always completely inside the frame — including long waves and zoom=out.
 */
export function renderOteChartSnapshot(opts: ChartSnapshotOptions): ChartSnapshotRenderResult {
  const startedAt = Date.now();
  const { candles, analysis, zone, symDef, timeframe, touchLevel, retracementPct } = opts;
  const W = 1280;
  const H = 720;
  const outW =
    typeof opts.width === 'number' && Number.isFinite(opts.width)
      ? Math.max(640, Math.min(1600, Math.round(opts.width)))
      : W;
  const outH = Math.round((outW * H) / W);

  const headerH = 58;
  const padLeft = 16;
  const rightAxisW = 112;
  const bottomAxisH = 32;
  const plotX = padLeft;
  const plotY = headerH + 10;
  const plotW = W - padLeft - rightAxisW;
  const plotH = H - plotY - bottomAxisH;

  const totalBars = candles.length;
  const latestIdx = totalBars - 1;
  const triggerBreak = findTriggerBreak(analysis, zone);

  // Full-signal smart framing (auto or zoom=out) — expands candles as needed for long waves
  const framing = computeSmartSnapshotWindow(candles, analysis, zone, triggerBreak, {
    zoom: opts.zoom,
    minBars: opts.minBars,
  });
  const { startIdx, rightPadBars } = framing;
  const visibleBars = candles.slice(startIdx);
  const slotCount = visibleBars.length + rightPadBars;
  const barStep = plotW / Math.max(1, slotCount);
  const isDense = visibleBars.length > 360;
  const candleW =
    barStep < 2.4
      ? Math.max(0.75, barStep * 0.72)
      : Math.max(1.6, Math.min(10, barStep * 0.68));
  const wickW = barStep < 1.8 ? 0.8 : barStep < 3.0 ? 1.05 : 1.3;

  // Price range across visible candles + OTE anchors + triggering break level
  let minPrice = Infinity;
  let maxPrice = -Infinity;
  for (const c of visibleBars) {
    if (c.low < minPrice) minPrice = c.low;
    if (c.high > maxPrice) maxPrice = c.high;
  }
  const keyPrices = [
    zone.startPrice,
    zone.endPrice,
    zone.fib618,
    zone.fib786,
    ...(triggerBreak ? [triggerBreak.level] : []),
  ];
  for (const p of keyPrices) {
    if (Number.isFinite(p)) {
      if (p < minPrice) minPrice = p;
      if (p > maxPrice) maxPrice = p;
    }
  }
  if (!Number.isFinite(minPrice) || !Number.isFinite(maxPrice) || maxPrice <= minPrice) {
    minPrice = 0;
    maxPrice = 1;
  }
  const priceRange = maxPrice - minPrice;
  const yPad = priceRange * framing.yPaddingRatio;
  const pMin = minPrice - yPad;
  const pMax = maxPrice + yPad;
  const pSpan = Math.max(1e-12, pMax - pMin);

  const idxToX = (globalIdx: number) => plotX + (globalIdx - startIdx + 0.5) * barStep;
  const priceToY = (price: number) => plotY + ((pMax - price) / pSpan) * plotH;

  const pal = getOteColors(zone.kind, zone.direction);
  const isBull = zone.direction === 'bullish';
  const latest = candles[latestIdx];
  const fib705 = (zone.fib618 + zone.fib786) / 2;

  const svg: string[] = [];
  svg.push(
    `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}">`
  );
  svg.push(
    `<defs><clipPath id="plotClip"><rect x="${plotX}" y="${plotY}" width="${plotW}" height="${plotH}"/></clipPath></defs>`
  );

  // Canvas background
  svg.push(`<rect x="0" y="0" width="${W}" height="${H}" fill="#FFFFFF"/>`);

  // Header bar
  svg.push(`<rect x="0" y="0" width="${W}" height="${headerH}" fill="#F8FAFC"/>`);
  svg.push(`<line x1="0" y1="${headerH}" x2="${W}" y2="${headerH}" stroke="#CBD5E1" stroke-width="1"/>`);

  const tfLabel = TIMEFRAME_LABELS[timeframe] ?? timeframe;
  const dirText = isBull ? 'BUY' : 'SELL';
  const dirBg = isBull ? '#ECFDF5' : '#FEF2F2';
  const dirFg = isBull ? '#047857' : '#DC2626';
  const dirBorder = isBull ? '#6EE7B7' : '#FCA5A5';
  const levelCode = touchLevel === 3 ? 'L3 · 0.786' : touchLevel === 2 ? 'L2 · 0.705' : 'L1 · 0.618';

  // Left header: Ticker + TF + OTE label + Direction + Level + Impulse vs Pullback Power
  svg.push(
    `<text x="18" y="36" font-family="${SANS_FONT}" font-size="20" font-weight="700" fill="#0F172A">${esc(symDef.ticker)}</text>`
  );
  const tfPillX = Math.round(18 + Math.max(92, symDef.ticker.length * 12.2 + 16));
  svg.push(
    `<rect x="${tfPillX}" y="16" width="52" height="26" rx="5" fill="#0F172A"/>`,
    `<text x="${tfPillX + 26}" y="33" text-anchor="middle" font-family="${MONO_FONT}" font-size="12.5" font-weight="700" fill="#FFFFFF">${esc(tfLabel)}</text>`
  );

  const rawZoneBosNum =
    zone.kind === 'BOS'
      ? (zone.bosNumber ?? (triggerBreak?.type === 'BOS' ? triggerBreak.bosNumber : undefined))
      : undefined;
  const zoneDisplayLabel =
    typeof rawZoneBosNum === 'number' && Number.isInteger(rawZoneBosNum) && rawZoneBosNum >= 1
      ? `${zone.label} ${rawZoneBosNum}`
      : zone.label;

  const otePillW = Math.max(106, zoneDisplayLabel.length * 8.4 + 34);
  const otePillX = tfPillX + 60;
  svg.push(
    `<rect x="${otePillX}" y="16" width="${otePillW}" height="26" rx="5" fill="${pal.pillBg}" stroke="${pal.pillBorder}" stroke-width="1.2"/>`,
    arrowSvg(otePillX + 14, 29, isBull, pal.text),
    `<text x="${(otePillX + 24 + (otePillW - 24) / 2).toFixed(1)}" y="33" text-anchor="middle" font-family="${SANS_FONT}" font-size="12.5" font-weight="700" fill="${pal.text}">${esc(zoneDisplayLabel)}</text>`
  );

  const dirPillX = otePillX + otePillW + 8;
  svg.push(
    `<rect x="${dirPillX}" y="16" width="58" height="26" rx="5" fill="${dirBg}" stroke="${dirBorder}" stroke-width="1.2"/>`,
    `<text x="${dirPillX + 29}" y="33" text-anchor="middle" font-family="${SANS_FONT}" font-size="12.5" font-weight="700" fill="${dirFg}">${dirText}</text>`
  );

  const lvlPillX = dirPillX + 66;
  svg.push(
    `<rect x="${lvlPillX}" y="16" width="98" height="26" rx="5" fill="#FEF3C7" stroke="#F59E0B" stroke-width="1.2"/>`,
    `<text x="${lvlPillX + 49}" y="33" text-anchor="middle" font-family="${MONO_FONT}" font-size="11.5" font-weight="700" fill="#92400E">${esc(levelCode)}</text>`
  );

  // Impulse vs Pullback power summary badge in header
  if (zone.comparison) {
    const cmp = zone.comparison;
    const pwrText = `IMP ${cmp.impulsePower.toFixed(1)} vs PB ${cmp.pullbackPower.toFixed(1)} (${cmp.powerRatio.toFixed(1)}x) · ${cmp.grade}`;
    const pwrX = lvlPillX + 106;
    const pwrW = Math.round(pwrText.length * 7.2 + 20);
    const pwrBg = cmp.grade === 'A+' || cmp.grade === 'A' ? '#ECFDF5' : '#F1F5F9';
    const pwrBorder = cmp.grade === 'A+' || cmp.grade === 'A' ? '#6EE7B7' : '#CBD5E1';
    const pwrFg = cmp.grade === 'A+' || cmp.grade === 'A' ? '#065F46' : '#334155';
    if (pwrX + pwrW < W - 260) {
      svg.push(
        `<rect x="${pwrX}" y="16" width="${pwrW}" height="26" rx="5" fill="${pwrBg}" stroke="${pwrBorder}" stroke-width="1.1"/>`,
        `<text x="${(pwrX + pwrW / 2).toFixed(1)}" y="33" text-anchor="middle" font-family="${MONO_FONT}" font-size="11.5" font-weight="700" fill="${pwrFg}">${esc(pwrText)}</text>`
      );
    }
  }

  // Right header: Live price + Retracement % + UTC timestamp + framing tag
  const livePriceStr = formatPrice(latest.close, symDef.id);
  const utcStamp = new Date(latest.time * 1000).toISOString().slice(0, 16).replace('T', ' ') + ' UTC';
  const framingTagParts = [`${visibleBars.length} bars`];
  if (framing.zoom === 'out') framingTagParts.push('WIDE');
  if (framing.priorContextTruncated) framingTagParts.push('HIST LIMIT');
  svg.push(
    `<text x="${W - 18}" y="26" text-anchor="end" font-family="${MONO_FONT}" font-size="15.5" font-weight="700" fill="#0F172A">${esc(livePriceStr)}  (${retracementPct.toFixed(1)}%)</text>`,
    `<text x="${W - 18}" y="45" text-anchor="end" font-family="${MONO_FONT}" font-size="10.8" fill="#475569">Structura | ${esc(utcStamp)} | ${esc(framingTagParts.join(' · '))}</text>`
  );

  // Pre-compute right-axis highlighted badge Y positions so grey grid tick labels never collide with them
  const y618 = priceToY(zone.fib618);
  const y705 = priceToY(fib705);
  const y786 = priceToY(zone.fib786);
  const liveX = idxToX(latestIdx);
  const liveY = priceToY(latest.close);
  const liveTagY = Math.max(plotY + 11, Math.min(plotY + plotH - 11, liveY));
  const reservedAxisYs: number[] = [liveTagY];
  for (const by of [y618, y786]) {
    if (by >= plotY + 10 && by <= plotY + plotH - 10 && Math.abs(by - liveTagY) >= 21) {
      reservedAxisYs.push(by);
    }
  }

  // Horizontal price gridlines + crisp right price axis labels (skip labels colliding with live/OTE badges)
  const yTicks = 7;
  for (let i = 0; i <= yTicks; i++) {
    const frac = i / yTicks;
    const price = pMax - frac * pSpan;
    const y = plotY + frac * plotH;
    svg.push(
      `<line x1="${plotX}" y1="${y.toFixed(1)}" x2="${plotX + plotW}" y2="${y.toFixed(1)}" stroke="#F1F5F9" stroke-width="1"/>`
    );
    const collides = reservedAxisYs.some((ry) => Math.abs(ry - y) < 17);
    if (!collides) {
      svg.push(
        `<text x="${plotX + plotW + 8}" y="${(y + 4).toFixed(1)}" font-family="${MONO_FONT}" font-size="11.5" font-weight="600" fill="#334155">${esc(formatPrice(price, symDef.id))}</text>`
      );
    }
  }

  // Vertical time gridlines + bottom time axis labels
  const xTickStep = Math.max(10, Math.round(visibleBars.length / 7));
  const xTickStart = Math.max(4, Math.floor(xTickStep / 2));
  for (let local = xTickStart; local < visibleBars.length; local += xTickStep) {
    const x = idxToX(startIdx + local);
    svg.push(
      `<line x1="${x.toFixed(1)}" y1="${plotY}" x2="${x.toFixed(1)}" y2="${plotY + plotH}" stroke="#F8FAFC" stroke-width="1"/>`
    );
    svg.push(
      `<text x="${x.toFixed(1)}" y="${plotY + plotH + 20}" text-anchor="middle" font-family="${MONO_FONT}" font-size="11" font-weight="600" fill="#475569">${esc(formatAxisTime(visibleBars[local].time, timeframe))}</text>`
    );
  }

  // Axis borders
  svg.push(
    `<line x1="${plotX + plotW}" y1="${plotY}" x2="${plotX + plotW}" y2="${plotY + plotH}" stroke="#CBD5E1" stroke-width="1"/>`,
    `<line x1="${plotX}" y1="${plotY + plotH}" x2="${plotX + plotW}" y2="${plotY + plotH}" stroke="#CBD5E1" stroke-width="1"/>`
  );

  // Open clipped plot group
  svg.push(`<g clip-path="url(#plotClip)">`);

  // 1. OTE Shaded Box + Crisp Levels (0.618 / 0.705 / 0.786)
  const yTop = Math.min(y618, y786);
  const yBot = Math.max(y618, y786);
  const oteX1 = Math.max(plotX, Math.min(plotX + plotW - 90, idxToX(zone.endIndex)));
  const oteX2 = Math.min(plotX + plotW - 4, Math.max(oteX1 + 110, idxToX(latestIdx) + barStep * Math.max(10, rightPadBars - 2)));
  const oteW = Math.max(4, oteX2 - oteX1);
  const oteH = Math.max(4, yBot - yTop);
  const isSubZone = zone.scope === 'sub';

  svg.push(
    `<rect x="${oteX1.toFixed(1)}" y="${yTop.toFixed(1)}" width="${oteW.toFixed(1)}" height="${oteH.toFixed(1)}" fill="${pal.fillHex}" fill-opacity="0.12" stroke="${pal.line}" stroke-width="${isSubZone ? '1.1' : '1.4'}"${isSubZone ? ' stroke-dasharray="5 3"' : ''} stroke-opacity="0.55"/>`
  );

  // Always show crisp 0.618 / 0.705 / 0.786 levels with white-backed mono tags (stagger 0.705 when tight)
  const isTightOte = oteH < 36;
  const levelLines: Array<{ lvl: 1 | 2 | 3; y: number; price: number; tag: string; dash: string }> = [
    { lvl: 1, y: y618, price: zone.fib618, tag: '0.618', dash: '' },
    { lvl: 2, y: y705, price: fib705, tag: '0.705', dash: '5 3' },
    { lvl: 3, y: y786, price: zone.fib786, tag: '0.786', dash: '' },
  ];
  for (const ll of levelLines) {
    const isHitLevel = ll.lvl === touchLevel;
    const strokeW = isHitLevel ? 2.2 : ll.lvl === 2 ? 1.15 : 1.45;
    const dashAttr = ll.dash ? ` stroke-dasharray="${ll.dash}"` : '';
    svg.push(
      `<line x1="${oteX1.toFixed(1)}" y1="${ll.y.toFixed(1)}" x2="${oteX2.toFixed(1)}" y2="${ll.y.toFixed(1)}" stroke="${pal.line}" stroke-width="${strokeW}"${dashAttr} stroke-opacity="${isHitLevel ? '1' : '0.85'}"/>`
    );
    const lblText = ll.tag;
    const lblW = isTightOte ? 38 : 42;
    const lblH = isTightOte ? 13 : 15;
    const xShift = isTightOte && ll.lvl === 2 ? lblW + 4 : 0;
    const lblX = oteX2 - lblW - 2 - xShift;
    const lblY = ll.y - lblH / 2;
    svg.push(
      `<rect x="${lblX.toFixed(1)}" y="${lblY.toFixed(1)}" width="${lblW}" height="${lblH}" rx="3" fill="${isHitLevel ? pal.line : '#FFFFFF'}" fill-opacity="${isHitLevel ? '0.96' : '0.94'}" stroke="${pal.line}" stroke-width="0.9"/>`,
      `<text x="${(lblX + lblW / 2).toFixed(1)}" y="${(ll.y + (isTightOte ? 3.2 : 3.6)).toFixed(1)}" text-anchor="middle" font-family="${MONO_FONT}" font-size="${isTightOte ? '9.2' : '10'}" font-weight="700" fill="${isHitLevel ? '#FFFFFF' : pal.text}">${lblText}</text>`
    );
  }

  // 2. Impulse Wave Guide Line from Origin Pivot -> Wave Extreme (visualizing the OTE leg clearly)
  const startX = idxToX(zone.startIndex);
  const startY = priceToY(zone.startPrice);
  const endX = idxToX(zone.endIndex);
  const endY = priceToY(zone.endPrice);
  svg.push(
    `<line x1="${startX.toFixed(1)}" y1="${startY.toFixed(1)}" x2="${endX.toFixed(1)}" y2="${endY.toFixed(1)}" stroke="${pal.line}" stroke-width="1.8" stroke-dasharray="6 4" stroke-opacity="0.65"/>`
  );

  // 3. Structural Break Lines (all confirmed breaks in frame, with the TRIGGERING break strongly highlighted)
  const drawBreakLine = (brk: StructureBreak, isTrigger: boolean) => {
    const rawX1 = Math.max(plotX, idxToX(brk.pivotIndex));
    const rawX2 = Math.min(plotX + plotW, idxToX(brk.breakIndex));
    const minNonTriggerPx = isDense ? 14 : 6;
    if (!isTrigger && rawX2 - rawX1 < minNonTriggerPx) return;
    // Never drop the triggering break on wide/long-wave charts even if pivot->break spans few pixels
    const bx1 = isTrigger && rawX2 - rawX1 < 10 ? Math.max(plotX + 2, rawX1 - 4) : rawX1;
    const bx2 = isTrigger && rawX2 - rawX1 < 10 ? Math.min(plotX + plotW - 2, rawX2 + 6) : rawX2;
    const by = priceToY(brk.level);
    if (by < plotY - 4 || by > plotY + plotH + 4) return;

    const color = brk.sweptLevel ? '#D97706' : brk.direction === 'bullish' ? '#059669' : '#DC2626';
    const isCh = brk.type !== 'BOS';
    const text = brk.sweptLevel ? `Liq · ${brk.sweptLevel}` :
      brk.type === 'BOS'
        ? typeof brk.bosNumber === 'number' && Number.isInteger(brk.bosNumber) && brk.bosNumber >= 1
          ? `BOS ${brk.bosNumber}`
          : 'BOS'
        : brk.type === 'CHoCH M'
          ? 'CH M'
          : 'CH m';
    const midX = (bx1 + bx2) / 2;

    if (isTrigger) {
      // Soft halo + bold crisp line + broken-pivot & break-bar markers + solid high-contrast badge
      svg.push(
        `<line x1="${bx1.toFixed(1)}" y1="${by.toFixed(1)}" x2="${bx2.toFixed(1)}" y2="${by.toFixed(1)}" stroke="${color}" stroke-width="6.5" stroke-opacity="0.16" stroke-linecap="round"/>`,
        `<line x1="${bx1.toFixed(1)}" y1="${by.toFixed(1)}" x2="${bx2.toFixed(1)}" y2="${by.toFixed(1)}" stroke="${color}" stroke-width="2.4"${isCh ? ' stroke-dasharray="7 3"' : ''}/>`,
        `<circle cx="${bx1.toFixed(1)}" cy="${by.toFixed(1)}" r="4.2" fill="#FFFFFF" stroke="${color}" stroke-width="2.2"/>`,
        `<circle cx="${bx2.toFixed(1)}" cy="${by.toFixed(1)}" r="4.8" fill="${color}" stroke="#FFFFFF" stroke-width="1.6"/>`
      );

      const badgeText = `${text} BREAK`;
      const bw = Math.max(66, badgeText.length * 7.1 + 14);
      const bh = 20;
      const badgeY =
        brk.direction === 'bullish'
          ? Math.max(plotY + 4, by - bh - 6)
          : Math.min(plotY + plotH - bh - 4, by + 6);
      const badgeX = Math.max(plotX + 4, Math.min(plotX + plotW - bw - 4, midX - bw / 2));
      svg.push(
        `<rect x="${badgeX.toFixed(1)}" y="${badgeY.toFixed(1)}" width="${bw.toFixed(1)}" height="${bh}" rx="4" fill="${color}" stroke="#FFFFFF" stroke-width="1.2"/>`,
        `<text x="${(badgeX + bw / 2).toFixed(1)}" y="${(badgeY + 13.8).toFixed(1)}" text-anchor="middle" font-family="${SANS_FONT}" font-size="10.8" font-weight="700" fill="#FFFFFF">${esc(badgeText)}</text>`
      );
    } else {
      svg.push(
        `<line x1="${bx1.toFixed(1)}" y1="${by.toFixed(1)}" x2="${bx2.toFixed(1)}" y2="${by.toFixed(1)}" stroke="${color}" stroke-width="${isCh ? 1.35 : 1.15}" stroke-dasharray="${isCh ? '4 3' : '2 2'}" stroke-opacity="0.82"/>`
      );
      const bw = Math.max(34, text.length * 7.2 + 10);
      const bh = 16;
      const badgeY =
        brk.direction === 'bullish'
          ? Math.max(plotY + 2, by - bh - 3)
          : Math.min(plotY + plotH - bh - 2, by + 3);
      const badgeX = Math.max(plotX + 2, Math.min(plotX + plotW - bw - 2, midX - bw / 2));
      svg.push(
        `<rect x="${badgeX.toFixed(1)}" y="${badgeY.toFixed(1)}" width="${bw.toFixed(1)}" height="${bh}" rx="3" fill="#FFFFFF" fill-opacity="0.9" stroke="${color}" stroke-width="0.9" stroke-opacity="0.7"/>`,
        `<text x="${(badgeX + bw / 2).toFixed(1)}" y="${(badgeY + 11.5).toFixed(1)}" text-anchor="middle" font-family="${SANS_FONT}" font-size="10" font-weight="700" fill="${color}">${esc(text)}</text>`
      );
    }
  };

  // Draw non-trigger breaks first so the trigger break sits cleanly on top
  for (const brk of analysis.breaks) {
    if (brk.isLowerTfOverlay || (!brk.bodyConfirmed && !brk.sweptLevel)) continue;
    if (triggerBreak && brk.id === triggerBreak.id) continue;
    if (brk.breakIndex < startIdx || brk.pivotIndex > latestIdx) continue;
    drawBreakLine(brk, false);
  }

  // 4. Candlesticks (batched SVG paths for fast mobile rendering even on 800-1500+ bar waves)
  const bullWicks: string[] = [];
  const bearWicks: string[] = [];
  const bullBodies: string[] = [];
  const bearBodies: string[] = [];
  const halfCandleW = candleW / 2;

  for (let i = 0; i < visibleBars.length; i++) {
    const c = visibleBars[i];
    const cx = idxToX(startIdx + i);
    const yOpen = priceToY(c.open);
    const yClose = priceToY(c.close);
    const yHigh = priceToY(c.high);
    const yLow = priceToY(c.low);
    const up = c.close >= c.open;
    const bodyTop = Math.min(yOpen, yClose);
    const bodyH = Math.max(1.2, Math.abs(yClose - yOpen));

    if (Math.abs(yLow - yHigh) > 0.3) {
      const wSeg = `M${cx.toFixed(1)} ${yHigh.toFixed(1)}V${yLow.toFixed(1)}`;
      if (up) bullWicks.push(wSeg);
      else bearWicks.push(wSeg);
    }
    const bx = (cx - halfCandleW).toFixed(1);
    const by = bodyTop.toFixed(1);
    const bw = candleW.toFixed(1);
    const bh = bodyH.toFixed(1);
    const bSeg = `M${bx} ${by}h${bw}v${bh}h-${bw}Z`;
    if (up) bullBodies.push(bSeg);
    else bearBodies.push(bSeg);
  }

  if (bullWicks.length > 0) {
    svg.push(`<path d="${bullWicks.join('')}" stroke="#089981" stroke-width="${wickW}" fill="none"/>`);
  }
  if (bearWicks.length > 0) {
    svg.push(`<path d="${bearWicks.join('')}" stroke="#F23645" stroke-width="${wickW}" fill="none"/>`);
  }
  if (bullBodies.length > 0) {
    svg.push(`<path d="${bullBodies.join('')}" fill="#089981"/>`);
  }
  if (bearBodies.length > 0) {
    svg.push(`<path d="${bearBodies.join('')}" fill="#F23645"/>`);
  }

  // Draw the TRIGGERING BOS/CHoCH break line ON TOP of candles so cause is unmistakable
  if (triggerBreak && triggerBreak.breakIndex >= startIdx && triggerBreak.pivotIndex <= latestIdx) {
    drawBreakLine(triggerBreak, true);
  }

  // 4b. Upcoming Live CHoCH & BOS Projections on the current active leg (dashed extending right past latest candle)
  const upcomingTargets = [
    analysis.pendingMajorChoch,
    analysis.pendingMinorChoch,
    analysis.pendingMajorBos,
    analysis.pendingMinorBos,
  ].filter((t): t is NonNullable<typeof t> => Boolean(t && Number.isFinite(t.level)));
  const placedPendingYs: number[] = [];
  for (const tgt of upcomingTargets) {
    const py = priceToY(tgt.level);
    if (py < plotY + 12 || py > plotY + plotH - 12) continue;
    const rawPx = idxToX(tgt.pivotIndex);
    const segX1 =
      rawPx >= plotX + 2 && rawPx <= plotX + plotW - 14
        ? rawPx
        : Math.max(plotX + 6, liveX - 36);
    const segX2 = Math.min(plotX + plotW - 4, Math.max(segX1 + 28, liveX + barStep * Math.max(8, rightPadBars - 4)));
    if (segX2 - segX1 < 18) continue;

    const isMajor = tgt.kind === 'CHoCH M' || tgt.kind === 'BOS';
    const color = tgt.direction === 'bullish' ? '#059669' : '#DC2626';
    const validBosNum =
      (tgt.kind === 'BOS' || tgt.kind === 'BOS m') &&
      typeof tgt.bosNumber === 'number' &&
      Number.isInteger(tgt.bosNumber) &&
      tgt.bosNumber >= 1
        ? tgt.bosNumber
        : undefined;
    const lbl =
      tgt.kind === 'CHoCH M'
        ? 'CH M'
        : tgt.kind === 'CHoCH m'
          ? 'CH m'
          : validBosNum !== undefined
            ? `${tgt.kind} ${validBosNum}`
            : tgt.kind;

    svg.push(
      `<line x1="${segX1.toFixed(1)}" y1="${py.toFixed(1)}" x2="${segX2.toFixed(1)}" y2="${py.toFixed(1)}" stroke="${color}" stroke-width="${isMajor ? 1.35 : 1.05}" stroke-dasharray="6 4" stroke-opacity="${isMajor ? 0.85 : 0.72}"/>`
    );
    if (rawPx >= plotX + 2 && rawPx <= plotX + plotW - 14) {
      svg.push(
        `<circle cx="${segX1.toFixed(1)}" cy="${py.toFixed(1)}" r="${isMajor ? 2.5 : 2.0}" fill="${color}" fill-opacity="0.9"/>`
      );
    }

    // Place compact pending label on the right-hand future extension if clear of other pending badges
    const collides = placedPendingYs.some((oy) => Math.abs(oy - py) < 16);
    if (!collides) {
      placedPendingYs.push(py);
      const bw = Math.max(36, lbl.length * 6.8 + 10);
      const bh = 15;
      const bx = Math.max(plotX + 4, Math.min(plotX + plotW - bw - 4, segX2 - bw));
      const by =
        tgt.direction === 'bullish'
          ? Math.max(plotY + 2, py - bh - 3)
          : Math.min(plotY + plotH - bh - 2, py + 3);
      svg.push(
        `<rect x="${bx.toFixed(1)}" y="${by.toFixed(1)}" width="${bw.toFixed(1)}" height="${bh}" rx="3" fill="#FFFFFF" fill-opacity="0.92" stroke="${color}" stroke-width="0.9" stroke-dasharray="3 2"/>`,
        `<text x="${(bx + bw / 2).toFixed(1)}" y="${(by + 10.8).toFixed(1)}" text-anchor="middle" font-family="${SANS_FONT}" font-size="9.5" font-weight="700" fill="${color}">${esc(lbl)}</text>`
      );
    }
  }

  // 5. Major Swing Pivot Dots
  const pivotRadius = visibleBars.length > 420 ? '2.6' : '3.4';
  for (const piv of analysis.pivots) {
    if (piv.index < startIdx || piv.index > latestIdx) continue;
    const px = idxToX(piv.index);
    const py = priceToY(piv.price);
    const dotY = piv.type === 'high' ? py - 7 : py + 7;
    const col = piv.type === 'high' ? '#F23645' : '#089981';
    svg.push(
      `<circle cx="${px.toFixed(1)}" cy="${dotY.toFixed(1)}" r="${pivotRadius}" fill="${col}" stroke="#FFFFFF" stroke-width="1.1"/>`
    );
  }

  // 6. Highlighted Signal Origin Pivot (startIndex/startPrice) & Wave Extreme (endIndex/endPrice)
  if (zone.startIndex >= startIdx && zone.startIndex <= latestIdx) {
    const originIsLow = isBull;
    const originBadgeText = `ORIGIN ${formatPrice(zone.startPrice, symDef.id)}`;
    const hasLiq = zone.hasOriginLiquiditySweep === true;
    const liqText = zone.originHunt?.kind ?? 'Liq';
    const obw = Math.max(76, originBadgeText.length * 6.8 + 14);
    const liqW = hasLiq ? Math.max(28, liqText.length * 6.5 + 12) : 0;
    const liqGap = hasLiq ? 4 : 0;
    const totalW = obw + liqGap + liqW;
    const obh = 19;
    const obx = Math.max(plotX + 4, Math.min(plotX + plotW - totalW - 4, startX - totalW / 2));
    const oby = originIsLow
      ? Math.min(plotY + plotH - obh - 4, startY + 12)
      : Math.max(plotY + 4, startY - obh - 12);

    svg.push(
      `<circle cx="${startX.toFixed(1)}" cy="${startY.toFixed(1)}" r="9" fill="${pal.line}" fill-opacity="0.18"/>`,
      `<circle cx="${startX.toFixed(1)}" cy="${startY.toFixed(1)}" r="5" fill="#FFFFFF" stroke="${pal.line}" stroke-width="2.4"/>`,
      `<rect x="${obx.toFixed(1)}" y="${oby.toFixed(1)}" width="${obw.toFixed(1)}" height="${obh}" rx="4" fill="${pal.line}" stroke="#FFFFFF" stroke-width="1.1"/>`,
      `<text x="${(obx + obw / 2).toFixed(1)}" y="${(oby + 13.2).toFixed(1)}" text-anchor="middle" font-family="${MONO_FONT}" font-size="10.2" font-weight="700" fill="#FFFFFF">${esc(originBadgeText)}</text>`
    );

    if (hasLiq) {
      const liqX = obx + obw + liqGap;
      svg.push(
        `<rect x="${liqX.toFixed(1)}" y="${oby.toFixed(1)}" width="${liqW.toFixed(1)}" height="${obh}" rx="4" fill="#FEF3C7" stroke="#D97706" stroke-width="1.1"/>`,
        `<text x="${(liqX + liqW / 2).toFixed(1)}" y="${(oby + 13.2).toFixed(1)}" text-anchor="middle" font-family="${MONO_FONT}" font-size="9.8" font-weight="700" fill="#92400E">${esc(liqText)}</text>`
      );
    }
  }

  // 6b. Explicit Amber Hunt Overlays (Origin Hunt + Return Hunt) on Server PNG/SVG
  if (zone.originHunt && Number.isFinite(zone.originHunt.level)) {
    const oh = zone.originHunt;
    let pivIdx = -1;
    let pivDiff = Infinity;
    for (let i = 0; i < analysis.candles.length; i++) {
      const d = Math.abs(analysis.candles[i].time - oh.pivotTime);
      if (d < pivDiff) { pivDiff = d; pivIdx = i; }
    }
    const ly = priceToY(oh.level);
    const sx = idxToX(zone.startIndex);
    const px = pivIdx >= startIdx ? idxToX(pivIdx) : plotX;
    const x1 = Math.max(plotX, Math.min(px, sx));
    const x2 = Math.min(plotX + plotW, Math.max(px, sx));
    if (x2 > x1 && ly >= plotY && ly <= plotY + plotH) {
      const hLbl = oh.count > 1 ? `Liq · ${oh.kind} ×${oh.count}` : `Liq · ${oh.kind}`;
      const bw = Math.max(54, hLbl.length * 6.4 + 12);
      const bx = Math.max(plotX + 4, Math.min(plotX + plotW - bw - 4, (x1 + x2) / 2 - bw / 2));
      const by = isBull ? Math.min(plotY + plotH - 20, ly + 6) : Math.max(plotY + 4, ly - 22);
      svg.push(
        `<line x1="${x1.toFixed(1)}" y1="${ly.toFixed(1)}" x2="${x2.toFixed(1)}" y2="${ly.toFixed(1)}" stroke="#D97706" stroke-width="1.8" stroke-dasharray="5 3"/>`,
        `<circle cx="${sx.toFixed(1)}" cy="${ly.toFixed(1)}" r="4.2" fill="#FEF3C7" stroke="#92400E" stroke-width="1.8"/>`,
        pivIdx >= startIdx ? `<circle cx="${px.toFixed(1)}" cy="${ly.toFixed(1)}" r="3.6" fill="#FFFFFF" stroke="#D97706" stroke-width="1.8"/>` : '',
        `<rect x="${bx.toFixed(1)}" y="${by.toFixed(1)}" width="${bw.toFixed(1)}" height="16" rx="4" fill="#FEF3C7" stroke="#D97706" stroke-width="1"/>`,
        `<text x="${(bx + bw / 2).toFixed(1)}" y="${(by + 11.5).toFixed(1)}" text-anchor="middle" font-family="${MONO_FONT}" font-size="9.2" font-weight="700" fill="#92400E">${esc(hLbl)}</text>`
      );
    }
  }
  if (zone.returnHunt === true && zone.returnIndex != null && zone.returnPrice != null) {
    const ox = zone.startIndex >= startIdx ? idxToX(zone.startIndex) : plotX;
    const tx = idxToX(zone.returnIndex);
    const oy = priceToY(zone.startPrice);
    const ty = priceToY(zone.returnPrice);
    const x1 = Math.max(plotX, Math.min(ox, tx));
    const x2 = Math.min(plotX + plotW, Math.max(ox, tx));
    if (x2 >= x1 && tx >= plotX && tx <= plotX + plotW) {
      const rLbl = 'Liq · Return';
      const bw = 82;
      const bx = Math.max(plotX + 4, Math.min(plotX + plotW - bw - 4, (x1 + x2) / 2 - bw / 2));
      const by = isBull ? Math.min(plotY + plotH - 20, Math.max(oy, ty) + 6) : Math.max(plotY + 4, Math.min(oy, ty) - 22);
      svg.push(
        `<line x1="${x1.toFixed(1)}" y1="${oy.toFixed(1)}" x2="${x2.toFixed(1)}" y2="${oy.toFixed(1)}" stroke="#D97706" stroke-width="1.8" stroke-dasharray="5 3"/>`,
        `<line x1="${tx.toFixed(1)}" y1="${oy.toFixed(1)}" x2="${tx.toFixed(1)}" y2="${ty.toFixed(1)}" stroke="#D97706" stroke-width="1.8"/>`,
        `<circle cx="${tx.toFixed(1)}" cy="${ty.toFixed(1)}" r="4.5" fill="#FEF3C7" stroke="#92400E" stroke-width="1.8"/>`,
        `<rect x="${bx.toFixed(1)}" y="${by.toFixed(1)}" width="${bw}" height="16" rx="4" fill="#FEF3C7" stroke="#D97706" stroke-width="1"/>`,
        `<text x="${(bx + bw / 2).toFixed(1)}" y="${(by + 11.5).toFixed(1)}" text-anchor="middle" font-family="${MONO_FONT}" font-size="9.2" font-weight="700" fill="#92400E">${rLbl}</text>`
      );
    }
  }

  if (zone.endIndex >= startIdx && zone.endIndex <= latestIdx) {
    svg.push(
      `<circle cx="${endX.toFixed(1)}" cy="${endY.toFixed(1)}" r="6.5" fill="${pal.line}" fill-opacity="0.15"/>`,
      `<circle cx="${endX.toFixed(1)}" cy="${endY.toFixed(1)}" r="4.2" fill="#FFFFFF" stroke="${pal.line}" stroke-width="2"/>`
    );
  }

  // Pre-compute active IMP & PB callout positions so generic waveLeg badges never double-draw on top of them
  const calloutSpots: Array<{ x: number; y: number }> = [];
  let impCallout: { x: number; y: number; text: string; w: number } | null = null;
  let pbCallout: { x: number; y: number; text: string; w: number } | null = null;

  if (zone.comparison) {
    const impVal = zone.comparison.impulsePower.toFixed(1);
    const pbVal = zone.comparison.pullbackPower.toFixed(1);

    // Place IMP badge along the impulse vector, shifted clear of the triggering break line if close
    let impMidX = Math.max(plotX + 44, Math.min(plotX + plotW - 44, (startX + endX) / 2));
    let impMidY = Math.max(plotY + 20, Math.min(plotY + plotH - 20, (startY + endY) / 2));
    if (triggerBreak) {
      const trigY = priceToY(triggerBreak.level);
      if (Math.abs(impMidY - trigY) < 28) {
        impMidY = Math.max(
          plotY + 20,
          Math.min(plotY + plotH - 20, isBull ? trigY + 26 : trigY - 26)
        );
      }
    }
    const impText = `IMP ${impVal}`;
    const impW = Math.round(impText.length * 7.1 + 14);
    impCallout = { x: impMidX, y: impMidY, text: impText, w: impW };
    calloutSpots.push({ x: impMidX, y: impMidY });

    if (Math.hypot(liveX - endX, liveY - endY) > 28) {
      const pbMidX = Math.max(plotX + 42, Math.min(plotX + plotW - 64, (endX + liveX) / 2));
      const pbMidY = Math.max(
        plotY + 20,
        Math.min(plotY + plotH - 20, (endY + liveY) / 2 + (isBull ? -16 : 16))
      );
      const pbText = `PB ${pbVal}`;
      const pbW = Math.round(pbText.length * 7.1 + 14);
      pbCallout = { x: pbMidX, y: pbMidY, text: pbText, w: pbW };
      calloutSpots.push({ x: pbMidX, y: pbMidY });
    }
  }

  // 7. Wave Power Numbers beside visible waves (skip legs already represented by IMP / PB callouts)
  for (const leg of analysis.waveLegs) {
    if (leg.endIndex < startIdx || leg.startIndex > latestIdx) continue;
    if (
      zone.comparison &&
      ((leg.startIndex === zone.startIndex && leg.endIndex === zone.endIndex) ||
        (leg.startIndex === zone.endIndex && leg.endIndex >= latestIdx - 3))
    ) {
      continue;
    }
    const x1 = idxToX(leg.startIndex);
    const y1 = priceToY(leg.startPrice);
    const x2 = idxToX(leg.endIndex);
    const y2 = priceToY(leg.endPrice);
    const dx = x2 - x1;
    const dy = y2 - y1;
    const len = Math.hypot(dx, dy);
    if (len < (isDense ? 36 : 22)) continue;

    const midX = (x1 + x2) / 2;
    const midY = (y1 + y2) / 2;
    const nx = -dy / len;
    const ny = dx / len;
    const sign = ny < 0 ? 1 : -1;
    const lx = Math.max(plotX + 24, Math.min(plotX + plotW - 24, midX + nx * 16 * sign));
    const ly = Math.max(plotY + 14, Math.min(plotY + plotH - 14, midY + ny * 16 * sign));
    if (calloutSpots.some((c) => Math.abs(c.x - lx) < 42 && Math.abs(c.y - ly) < 24)) {
      continue;
    }
    const fg = leg.direction === 'bullish' ? '#047857' : '#DC2626';
    const valStr = leg.power.toFixed(1);
    const bw = Math.max(28, valStr.length * 7.2 + 10);
    svg.push(
      `<rect x="${(lx - bw / 2).toFixed(1)}" y="${(ly - 9).toFixed(1)}" width="${bw.toFixed(1)}" height="18" rx="3.5" fill="#FFFFFF" fill-opacity="0.94" stroke="#CBD5E1" stroke-width="0.9"/>`,
      `<text x="${lx.toFixed(1)}" y="${(ly + 3.8).toFixed(1)}" text-anchor="middle" font-family="${MONO_FONT}" font-size="10.5" font-weight="700" fill="${fg}">${valStr}</text>`
    );
  }

  // Draw active IMP & PB wave power callouts cleanly on top
  if (impCallout) {
    svg.push(
      `<rect x="${(impCallout.x - impCallout.w / 2).toFixed(1)}" y="${(impCallout.y - 10).toFixed(1)}" width="${impCallout.w}" height="20" rx="4" fill="#ECFDF5" stroke="#059669" stroke-width="1.2"/>`,
      `<text x="${impCallout.x.toFixed(1)}" y="${(impCallout.y + 3.8).toFixed(1)}" text-anchor="middle" font-family="${MONO_FONT}" font-size="10.5" font-weight="700" fill="#065F46">${esc(impCallout.text)}</text>`
    );
  }
  if (pbCallout) {
    svg.push(
      `<rect x="${(pbCallout.x - pbCallout.w / 2).toFixed(1)}" y="${(pbCallout.y - 10).toFixed(1)}" width="${pbCallout.w}" height="20" rx="4" fill="#FFF7ED" stroke="#EA580C" stroke-width="1.1"/>`,
      `<text x="${pbCallout.x.toFixed(1)}" y="${(pbCallout.y + 3.8).toFixed(1)}" text-anchor="middle" font-family="${MONO_FONT}" font-size="10.5" font-weight="700" fill="#9A3412">${esc(pbCallout.text)}</text>`
    );
  }

  // 8. Clean OTE Zone Label Pill inside/above OTE box
  const pillW = Math.max(96, zoneDisplayLabel.length * 7.8 + 30);
  const pillH = 22;
  const pillRightMargin = isTightOte ? 88 : 50;
  const pillX = Math.max(oteX1 + 6, oteX2 - pillW - pillRightMargin);
  const pillY = Math.max(
    plotY + 4,
    Math.min(
      plotY + plotH - pillH - 4,
      yBot - yTop >= 30 ? (yTop + yBot) / 2 - pillH / 2 : yTop - pillH - 5
    )
  );
  svg.push(
    `<rect x="${pillX.toFixed(1)}" y="${pillY.toFixed(1)}" width="${pillW}" height="${pillH}" rx="4" fill="#FFFFFF" fill-opacity="0.96" stroke="${pal.line}" stroke-width="1.4"/>`,
    arrowSvg(pillX + 12, pillY + 11, isBull, pal.text),
    `<text x="${(pillX + 22 + (pillW - 22) / 2).toFixed(1)}" y="${(pillY + 15).toFixed(1)}" text-anchor="middle" font-family="${SANS_FONT}" font-size="11.5" font-weight="700" fill="${pal.text}">${esc(zoneDisplayLabel)}</text>`
  );

  // 9. Live candle highlight ring + dotted price line
  const liveColor = latest.close >= latest.open ? '#089981' : '#F23645';
  svg.push(
    `<line x1="${plotX}" y1="${liveY.toFixed(1)}" x2="${plotX + plotW}" y2="${liveY.toFixed(1)}" stroke="${liveColor}" stroke-width="1.2" stroke-dasharray="3 2" stroke-opacity="0.85"/>`,
    `<circle cx="${liveX.toFixed(1)}" cy="${liveY.toFixed(1)}" r="7" fill="none" stroke="#F59E0B" stroke-width="2.2"/>`
  );

  svg.push(`</g>`); // close plotClip

  // Right price axis subtle OTE boundary price badges (0.618 & 0.786) if not colliding with live price
  for (const bound of [
    { y: y618, price: zone.fib618 },
    { y: y786, price: zone.fib786 },
  ]) {
    if (bound.y < plotY + 10 || bound.y > plotY + plotH - 10) continue;
    if (Math.abs(bound.y - liveTagY) < 21) continue;
    svg.push(
      `<rect x="${plotX + plotW + 1}" y="${(bound.y - 9).toFixed(1)}" width="${rightAxisW - 5}" height="18" rx="3" fill="${pal.pillBg}" stroke="${pal.pillBorder}" stroke-width="0.9"/>`,
      `<text x="${plotX + plotW + 7}" y="${(bound.y + 3.8).toFixed(1)}" font-family="${MONO_FONT}" font-size="10.5" font-weight="700" fill="${pal.text}">${esc(formatPrice(bound.price, symDef.id))}</text>`
    );
  }

  // Live price pill on right axis (always on top)
  svg.push(
    `<rect x="${plotX + plotW + 1}" y="${(liveTagY - 11).toFixed(1)}" width="${rightAxisW - 5}" height="22" rx="3" fill="${liveColor}"/>`,
    `<text x="${plotX + plotW + 7}" y="${(liveTagY + 4.2).toFixed(1)}" font-family="${MONO_FONT}" font-size="11.5" font-weight="700" fill="#FFFFFF">${esc(livePriceStr)}</text>`
  );

  svg.push(`</svg>`);

  const resvg = new Resvg(svg.join(''), {
    fitTo: { mode: 'width', value: outW },
    font: {
      fontFiles: RESOLVED_FONT_FILES,
      loadSystemFonts: RESOLVED_FONT_FILES.length === 0,
      defaultFontFamily: SANS_FONT,
      sansSerifFamily: SANS_FONT,
      monospaceFamily: MONO_FONT,
    },
  });
  const png = Buffer.from(resvg.render().asPng());
  return {
    png,
    framing,
    fromTime: visibleBars[0]?.time ?? 0,
    toTime: latest?.time ?? 0,
    width: outW,
    height: outH,
    renderMs: Date.now() - startedAt,
  };
}

export function renderOteChartPng(opts: ChartSnapshotOptions): Buffer {
  return renderOteChartSnapshot(opts).png;
}
