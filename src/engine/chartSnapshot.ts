import { existsSync } from 'node:fs';
import { Resvg } from '@resvg/resvg-js';
import { Candle, OteZone, StructureAnalysisResult, TimeframeId } from '../types/market';
import { formatPrice, TIMEFRAME_LABELS } from './marketStructure';
import { SymbolDefinition } from './symbolCatalog';

const FONT_CANDIDATES = [
  '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf',
  '/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf',
  '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
  '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf',
];

const RESOLVED_FONT_FILES = FONT_CANDIDATES.filter((p) => existsSync(p));

function esc(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

function getOteColors(kind: 'BOS' | 'CHoCH', direction: 'bullish' | 'bearish') {
  if (direction === 'bullish') {
    if (kind === 'BOS') {
      return {
        text: '#0D9488',
        line: '#0D9488',
        fillHex: '#0D9488',
        pillBg: '#F0FDFA',
        pillBorder: '#5EEAD4',
      };
    }
    return {
      text: '#2962FF',
      line: '#2962FF',
      fillHex: '#2962FF',
      pillBg: '#EFF6FF',
      pillBorder: '#93C5FD',
    };
  }
  if (kind === 'BOS') {
    return {
      text: '#EA580C',
      line: '#EA580C',
      fillHex: '#EA580C',
      pillBg: '#FFF7ED',
      pillBorder: '#FDBA74',
    };
  }
  return {
    text: '#9333EA',
    line: '#9333EA',
    fillHex: '#9333EA',
    pillBg: '#FAF5FF',
    pillBorder: '#D8B4FE',
  };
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
    // Crisp ↗ vector arrow
    return (
      `<path d="M ${(cx - 4).toFixed(1)} ${(cy + 4).toFixed(1)} L ${(cx + 3.5).toFixed(1)} ${(cy - 3.5).toFixed(1)}" stroke="${color}" stroke-width="1.8" stroke-linecap="round"/>` +
      `<path d="M ${(cx - 1.5).toFixed(1)} ${(cy - 4).toFixed(1)} L ${(cx + 4.2).toFixed(1)} ${(cy - 4.2).toFixed(1)} L ${(cx + 4).toFixed(1)} ${(cy + 1.5).toFixed(1)} Z" fill="${color}"/>`
    );
  }
  // Crisp ↘ vector arrow
  return (
    `<path d="M ${(cx - 4).toFixed(1)} ${(cy - 4).toFixed(1)} L ${(cx + 3.5).toFixed(1)} ${(cy + 3.5).toFixed(1)}" stroke="${color}" stroke-width="1.8" stroke-linecap="round"/>` +
    `<path d="M ${(cx + 4).toFixed(1)} ${(cy - 1.5).toFixed(1)} L ${(cx + 4.2).toFixed(1)} ${(cy + 4.2).toFixed(1)} L ${(cx - 1.5).toFixed(1)} ${(cy + 4).toFixed(1)} Z" fill="${color}"/>`
  );
}

export interface TradeChartLevels {
  entryPrice: number;
  stopLoss: number;
  takeProfit: number;
}

export interface ChartSnapshotOptions {
  candles: Candle[];
  analysis: StructureAnalysisResult;
  zone: OteZone;
  symDef: SymbolDefinition;
  timeframe: TimeframeId;
  touchLevel: 1 | 2 | 3;
  retracementPct: number;
  tradeLevels?: TradeChartLevels;
}

/**
 * Renders a crisp, clean TradingView-style PNG chart screenshot directly in memory
 * showing candlesticks, pivots, structural BOS/CH lines, wave power numbers,
 * the active OTE zone with its 3 levels (0.618 / 0.705 / 0.786), and live price marker.
 */
export function renderOteChartPng(opts: ChartSnapshotOptions): Buffer {
  const { candles, analysis, zone, symDef, timeframe, touchLevel, retracementPct, tradeLevels } = opts;
  const W = 1200;
  const H = 680;
  const headerH = 52;
  const padLeft = 16;
  const rightAxisW = 104;
  const bottomAxisH = 30;
  const plotX = padLeft;
  const plotY = headerH + 8;
  const plotW = W - padLeft - rightAxisW;
  const plotH = H - plotY - bottomAxisH;

  const totalBars = candles.length;
  const latestIdx = totalBars - 1;

  // Smart framing: include full OTE impulse wave (startIndex -> endIndex) + prior context, up to 250 bars
  const minContextBeforeWave = 18;
  const idealStart = Math.min(latestIdx - 95, zone.startIndex - minContextBeforeWave);
  const startIdx = Math.max(0, Math.min(latestIdx - 40, Math.max(latestIdx - 250, idealStart)));
  const visibleBars = candles.slice(startIdx);
  const rightPadBars = 14;
  const slotCount = visibleBars.length + rightPadBars;
  const barStep = plotW / Math.max(1, slotCount);
  const candleW = Math.max(2.0, Math.min(9.5, barStep * 0.68));

  // Price range across visible candles + OTE wave anchors
  let minPrice = Infinity;
  let maxPrice = -Infinity;
  for (const c of visibleBars) {
    if (c.low < minPrice) minPrice = c.low;
    if (c.high > maxPrice) maxPrice = c.high;
  }
  const keyPrices = [zone.startPrice, zone.endPrice, zone.fib618, zone.fib786];
  if (tradeLevels) keyPrices.push(tradeLevels.entryPrice, tradeLevels.stopLoss, tradeLevels.takeProfit);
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
  const yPad = priceRange * 0.11;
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
  svg.push(`<defs><clipPath id="plotClip"><rect x="${plotX}" y="${plotY}" width="${plotW}" height="${plotH}"/></clipPath></defs>`);

  // Background
  svg.push(`<rect x="0" y="0" width="${W}" height="${H}" fill="#FFFFFF"/>`);

  // Header bar
  svg.push(`<rect x="0" y="0" width="${W}" height="${headerH}" fill="#F8FAFC"/>`);
  svg.push(`<line x1="0" y1="${headerH}" x2="${W}" y2="${headerH}" stroke="#E2E8F0" stroke-width="1"/>`);

  const tfLabel = TIMEFRAME_LABELS[timeframe] ?? timeframe;
  const dirText = isBull ? 'BUY' : 'SELL';
  const dirBg = isBull ? '#ECFDF5' : '#FEF2F2';
  const dirFg = isBull ? '#047857' : '#DC2626';
  const dirBorder = isBull ? '#A7F3D0' : '#FECACA';
  const levelCode = touchLevel === 3 ? 'L3 - 0.786' : touchLevel === 2 ? 'L2 - 0.705' : 'L1 - 0.618';

  svg.push(
    `<text x="18" y="33" font-family="Noto Sans" font-size="18" font-weight="700" fill="#0F172A">${esc(symDef.ticker)}</text>`
  );
  const tfPillX = Math.round(18 + Math.max(82, symDef.ticker.length * 11.4 + 14));
  svg.push(
    `<rect x="${tfPillX}" y="14" width="48" height="24" rx="5" fill="#0F172A"/>`,
    `<text x="${tfPillX + 24}" y="30" text-anchor="middle" font-family="DejaVu Sans Mono" font-size="12" font-weight="700" fill="#FFFFFF">${esc(tfLabel)}</text>`
  );

  const otePillX = tfPillX + 58;
  svg.push(
    `<rect x="${otePillX}" y="14" width="96" height="24" rx="5" fill="${pal.pillBg}" stroke="${pal.pillBorder}" stroke-width="1"/>`,
    arrowSvg(otePillX + 14, 26, isBull, pal.text),
    `<text x="${otePillX + 56}" y="30" text-anchor="middle" font-family="Noto Sans" font-size="12" font-weight="700" fill="${pal.text}">${esc(zone.label)}</text>`
  );

  const dirPillX = otePillX + 104;
  svg.push(
    `<rect x="${dirPillX}" y="14" width="58" height="24" rx="5" fill="${dirBg}" stroke="${dirBorder}" stroke-width="1"/>`,
    `<text x="${dirPillX + 29}" y="30" text-anchor="middle" font-family="Noto Sans" font-size="12" font-weight="700" fill="${dirFg}">${dirText}</text>`
  );

  const lvlPillX = dirPillX + 66;
  svg.push(
    `<rect x="${lvlPillX}" y="14" width="100" height="24" rx="5" fill="#FEF3C7" stroke="#F59E0B" stroke-width="1"/>`,
    `<text x="${lvlPillX + 50}" y="30" text-anchor="middle" font-family="DejaVu Sans Mono" font-size="11.5" font-weight="700" fill="#92400E">${esc(levelCode)}</text>`
  );

  // Right side of header: Live price + Retracement % + Timestamp
  const livePriceStr = formatPrice(latest.close, symDef.id);
  const utcStamp = new Date(latest.time * 1000).toISOString().slice(0, 16).replace('T', ' ') + ' UTC';
  svg.push(
    `<text x="${W - 18}" y="23" text-anchor="end" font-family="DejaVu Sans Mono" font-size="14" font-weight="700" fill="#0F172A">${esc(livePriceStr)}  (${retracementPct.toFixed(1)}%)</text>`,
    `<text x="${W - 18}" y="41" text-anchor="end" font-family="DejaVu Sans Mono" font-size="10.5" fill="#64748B">Structura Live | ${esc(utcStamp)}</text>`
  );

  // Plot frame & subtle horizontal price gridlines
  const yTicks = 6;
  for (let i = 0; i <= yTicks; i++) {
    const frac = i / yTicks;
    const price = pMax - frac * pSpan;
    const y = plotY + frac * plotH;
    svg.push(`<line x1="${plotX}" y1="${y.toFixed(1)}" x2="${plotX + plotW}" y2="${y.toFixed(1)}" stroke="#F1F5F9" stroke-width="1"/>`);
    svg.push(
      `<text x="${plotX + plotW + 8}" y="${(y + 4).toFixed(1)}" font-family="DejaVu Sans Mono" font-size="10.5" fill="#64748B">${esc(formatPrice(price, symDef.id))}</text>`
    );
  }

  // Subtle vertical time gridlines + bottom time labels (inset first tick so left edge never clips)
  const xTickStep = Math.max(10, Math.round(visibleBars.length / 7));
  const xTickStart = Math.max(4, Math.floor(xTickStep / 2));
  for (let local = xTickStart; local < visibleBars.length; local += xTickStep) {
    const x = idxToX(startIdx + local);
    svg.push(`<line x1="${x.toFixed(1)}" y1="${plotY}" x2="${x.toFixed(1)}" y2="${plotY + plotH}" stroke="#F8FAFC" stroke-width="1"/>`);
    svg.push(
      `<text x="${x.toFixed(1)}" y="${plotY + plotH + 19}" text-anchor="middle" font-family="DejaVu Sans Mono" font-size="10.5" fill="#64748B">${esc(formatAxisTime(visibleBars[local].time, timeframe))}</text>`
    );
  }

  // Axis divider lines
  svg.push(`<line x1="${plotX + plotW}" y1="${plotY}" x2="${plotX + plotW}" y2="${plotY + plotH}" stroke="#E2E8F0" stroke-width="1"/>`);
  svg.push(`<line x1="${plotX}" y1="${plotY + plotH}" x2="${plotX + plotW}" y2="${plotY + plotH}" stroke="#E2E8F0" stroke-width="1"/>`);

  // Open clipped plot group
  svg.push(`<g clip-path="url(#plotClip)">`);

  // 1. OTE Shaded Box + 3 Clear Levels (0.618 / 0.705 / 0.786)
  const y618 = priceToY(zone.fib618);
  const y705 = priceToY(fib705);
  const y786 = priceToY(zone.fib786);
  const yTop = Math.min(y618, y786);
  const yBot = Math.max(y618, y786);
  const oteX1 = Math.max(plotX, Math.min(plotX + plotW - 60, idxToX(zone.endIndex)));
  const oteX2 = Math.min(plotX + plotW - 4, Math.max(oteX1 + 60, idxToX(latestIdx) + barStep * 10));
  const oteW = Math.max(4, oteX2 - oteX1);
  const oteH = Math.max(4, yBot - yTop);

  svg.push(
    `<rect x="${oteX1.toFixed(1)}" y="${yTop.toFixed(1)}" width="${oteW.toFixed(1)}" height="${oteH.toFixed(1)}" fill="${pal.fillHex}" fill-opacity="0.11"/>`
  );

  // Draw OTE levels (0.705 middle line shown ONLY on 4H & 1D higher timeframes)
  const showMidLine = timeframe === '4h' || timeframe === '1d';
  const levelLines: Array<{ lvl: 1 | 2 | 3; y: number; tag: string; dash: string }> = [
    { lvl: 1, y: y618, tag: '0.618', dash: '' },
    ...(showMidLine ? [{ lvl: 2 as const, y: y705, tag: '0.705', dash: '4 3' }] : []),
    { lvl: 3, y: y786, tag: '0.786', dash: '' },
  ];
  for (const ll of levelLines) {
    const isHitLevel = ll.lvl === touchLevel;
    const strokeW = isHitLevel ? 2.1 : 1.1;
    const dashAttr =
      !isHitLevel && ll.dash
        ? ` stroke-dasharray="${ll.dash}"`
        : isHitLevel && ll.lvl === 2
          ? ` stroke-dasharray="6 3"`
          : '';
    svg.push(
      `<line x1="${oteX1.toFixed(1)}" y1="${ll.y.toFixed(1)}" x2="${oteX2.toFixed(1)}" y2="${ll.y.toFixed(1)}" stroke="${pal.line}" stroke-width="${strokeW}"${dashAttr} stroke-opacity="${isHitLevel ? '1' : '0.78'}"/>`
    );
    svg.push(
      `<text x="${(oteX2 - 4).toFixed(1)}" y="${(ll.y - 3).toFixed(1)}" text-anchor="end" font-family="DejaVu Sans Mono" font-size="9.5" font-weight="${isHitLevel ? '700' : '400'}" fill="${pal.text}">${ll.tag}</text>`
    );
  }

  // Hollow anchor rings marking exact OTE impulse start & end pivots
  const startX = idxToX(zone.startIndex);
  const startY = priceToY(zone.startPrice);
  const endX = idxToX(zone.endIndex);
  const endY = priceToY(zone.endPrice);
  svg.push(
    `<circle cx="${startX.toFixed(1)}" cy="${startY.toFixed(1)}" r="4.2" fill="none" stroke="${pal.line}" stroke-width="1.6"/>`,
    `<circle cx="${endX.toFixed(1)}" cy="${endY.toFixed(1)}" r="4.2" fill="none" stroke="${pal.line}" stroke-width="1.6"/>`
  );

  // 2. Structural Break Lines (BOS / CH M / CH m) visible in frame
  for (const brk of analysis.breaks) {
    if (!brk.bodyConfirmed) continue;
    if (brk.breakIndex < startIdx || brk.pivotIndex > latestIdx) continue;
    const bx1 = Math.max(plotX, idxToX(brk.pivotIndex));
    const bx2 = Math.min(plotX + plotW, idxToX(brk.breakIndex));
    if (bx2 - bx1 < 8) continue;
    const by = priceToY(brk.level);
    if (by < plotY - 4 || by > plotY + plotH + 4) continue;
    const color = brk.direction === 'bullish' ? '#089981' : '#F23645';
    const isCh = brk.type !== 'BOS';
    const text =
      brk.type === 'BOS'
        ? 'BOS'
        : brk.type === 'CHoCH M'
          ? 'CH M'
          : 'CH m';
    svg.push(
      `<line x1="${bx1.toFixed(1)}" y1="${by.toFixed(1)}" x2="${bx2.toFixed(1)}" y2="${by.toFixed(1)}" stroke="${color}" stroke-width="${isCh ? 1.25 : 1}" stroke-dasharray="${isCh ? '4 3' : '2 2'}" stroke-opacity="0.88"/>`
    );
    const midX = (bx1 + bx2) / 2;
    const labelY = brk.direction === 'bullish' ? by - 4 : by + 11;
    svg.push(
      `<text x="${midX.toFixed(1)}" y="${labelY.toFixed(1)}" text-anchor="middle" font-family="Noto Sans" font-size="9.5" font-weight="700" fill="${color}">${text}</text>`
    );
  }

  // 3. Candlesticks (crisp wicks & bodies)
  for (let i = 0; i < visibleBars.length; i++) {
    const c = visibleBars[i];
    const cx = idxToX(startIdx + i);
    const yOpen = priceToY(c.open);
    const yClose = priceToY(c.close);
    const yHigh = priceToY(c.high);
    const yLow = priceToY(c.low);
    const up = c.close >= c.open;
    const col = up ? '#089981' : '#F23645';
    const bodyTop = Math.min(yOpen, yClose);
    const bodyH = Math.max(1.2, Math.abs(yClose - yOpen));

    if (Math.abs(yLow - yHigh) > 0.3) {
      svg.push(
        `<line x1="${cx.toFixed(1)}" y1="${yHigh.toFixed(1)}" x2="${cx.toFixed(1)}" y2="${yLow.toFixed(1)}" stroke="${col}" stroke-width="1.25"/>`
      );
    }
    svg.push(
      `<rect x="${(cx - candleW / 2).toFixed(1)}" y="${bodyTop.toFixed(1)}" width="${candleW.toFixed(1)}" height="${bodyH.toFixed(1)}" fill="${col}"/>`
    );
  }

  // 4. Major Swing Pivot Circles
  for (const piv of analysis.pivots) {
    if (piv.index < startIdx || piv.index > latestIdx) continue;
    const px = idxToX(piv.index);
    const py = priceToY(piv.price);
    const dotY = piv.type === 'high' ? py - 7 : py + 7;
    const col = piv.type === 'high' ? '#F23645' : '#089981';
    svg.push(
      `<circle cx="${px.toFixed(1)}" cy="${dotY.toFixed(1)}" r="3.4" fill="${col}" stroke="#FFFFFF" stroke-width="1.2"/>`
    );
  }

  // 5. Single Clean Wave Power Numbers beside visible waves (zero clutter, exact v38 formula)
  for (const leg of analysis.waveLegs) {
    if (leg.endIndex < startIdx || leg.startIndex > latestIdx) continue;
    const x1 = idxToX(leg.startIndex);
    const y1 = priceToY(leg.startPrice);
    const x2 = idxToX(leg.endIndex);
    const y2 = priceToY(leg.endPrice);
    const dx = x2 - x1;
    const dy = y2 - y1;
    const len = Math.hypot(dx, dy);
    if (len < 22) continue;

    const midX = (x1 + x2) / 2;
    const midY = (y1 + y2) / 2;
    const nx = -dy / len;
    const ny = dx / len;
    const sign = ny < 0 ? 1 : -1;
    const lx = Math.max(plotX + 22, Math.min(plotX + plotW - 22, midX + nx * 16 * sign));
    const ly = Math.max(plotY + 14, Math.min(plotY + plotH - 12, midY + ny * 16 * sign));
    const fg = leg.direction === 'bullish' ? '#047857' : '#DC2626';
    const valStr = leg.power.toFixed(1);
    const bw = Math.max(24, valStr.length * 6.4 + 8);
    svg.push(
      `<rect x="${(lx - bw / 2).toFixed(1)}" y="${(ly - 8.5).toFixed(1)}" width="${bw.toFixed(1)}" height="16" rx="3" fill="#FFFFFF" fill-opacity="0.92" stroke="#E2E8F0" stroke-width="0.8"/>`,
      `<text x="${lx.toFixed(1)}" y="${(ly + 3.2).toFixed(1)}" text-anchor="middle" font-family="DejaVu Sans Mono" font-size="9.5" font-weight="700" fill="${fg}">${valStr}</text>`
    );
  }

  // 6. Clean OTE Pill inside/above OTE box (NO comparison text — clean!)
  const pillW = 86;
  const pillH = 20;
  const pillX = Math.max(oteX1 + 6, oteX2 - pillW - 44);
  const pillY = Math.max(
    plotY + 4,
    Math.min(plotY + plotH - pillH - 4, yBot - yTop >= 28 ? (yTop + yBot) / 2 - pillH / 2 : yTop - pillH - 4)
  );
  svg.push(
    `<rect x="${pillX.toFixed(1)}" y="${pillY.toFixed(1)}" width="${pillW}" height="${pillH}" rx="4" fill="#FFFFFF" fill-opacity="0.96" stroke="${pal.line}" stroke-width="1.2"/>`,
    arrowSvg(pillX + 12, pillY + 10, isBull, pal.text),
    `<text x="${(pillX + 51).toFixed(1)}" y="${(pillY + 13.5).toFixed(1)}" text-anchor="middle" font-family="Noto Sans" font-size="10.5" font-weight="700" fill="${pal.text}">${esc(zone.label)}</text>`
  );

  // 7. Highlight ring around the live candle hitting OTE + current price dotted line
  const liveX = idxToX(latestIdx);
  const liveY = priceToY(latest.close);
  const liveColor = latest.close >= latest.open ? '#089981' : '#F23645';
  svg.push(
    `<line x1="${plotX}" y1="${liveY.toFixed(1)}" x2="${plotX + plotW}" y2="${liveY.toFixed(1)}" stroke="${liveColor}" stroke-width="1" stroke-dasharray="2 2" stroke-opacity="0.8"/>`,
    `<circle cx="${liveX.toFixed(1)}" cy="${liveY.toFixed(1)}" r="6" fill="none" stroke="#F59E0B" stroke-width="2"/>`
  );

  svg.push(`</g>`); // close plotClip

  if (tradeLevels) {
    const levels = [
      { label: 'ENTRY', color: '#1D4ED8', price: tradeLevels.entryPrice },
      { label: 'SL', color: '#B91C1C', price: tradeLevels.stopLoss },
      { label: 'TP', color: '#047857', price: tradeLevels.takeProfit },
    ].map(level => ({ ...level, y: priceToY(level.price) })).sort((a, b) => a.y - b.y);
    const labelHeight = 20;
    const axis = plotX + plotW;
    let labelY = plotY - labelHeight;
    for (const [index, level] of levels.entries()) {
      const availableBelow = (levels.length - 1 - index) * labelHeight;
      labelY = Math.min(plotY + plotH - labelHeight / 2 - availableBelow, Math.max(level.y, labelY + labelHeight));
      const label = esc(`${level.label} ${formatPrice(level.price, symDef.id)}`);
      svg.push(
        `<path d="M ${plotX} ${level.y} H ${axis - 8} L ${axis + 4} ${labelY}" fill="none" stroke="${level.color}" stroke-width="1.6" stroke-dasharray="5 3"/>`,
        `<circle cx="${liveX}" cy="${level.y}" r="3.5" fill="${level.color}" stroke="#FFFFFF" stroke-width="1"/>`,
        `<rect x="${axis + 4}" y="${labelY - labelHeight / 2}" width="${rightAxisW - 8}" height="${labelHeight - 2}" rx="3" fill="${level.color}"/>`,
        `<text x="${axis + 8}" y="${labelY + 3}" font-family="DejaVu Sans Mono" font-size="10" font-weight="700" fill="#FFFFFF">${label}</text>`
      );
    }
  } else {
    // Live price tag on right price axis
    const tagY = Math.max(plotY + 10, Math.min(plotY + plotH - 10, liveY));
    svg.push(
      `<rect x="${plotX + plotW + 1}" y="${(tagY - 10).toFixed(1)}" width="${rightAxisW - 5}" height="20" rx="3" fill="${liveColor}"/>`,
      `<text x="${plotX + plotW + 7}" y="${(tagY + 4).toFixed(1)}" font-family="DejaVu Sans Mono" font-size="10.5" font-weight="700" fill="#FFFFFF">${esc(livePriceStr)}</text>`
    );
  }

  svg.push(`</svg>`);

  const resvg = new Resvg(svg.join(''), {
    fitTo: { mode: 'width', value: W },
    font: {
      fontFiles: RESOLVED_FONT_FILES,
      loadSystemFonts: RESOLVED_FONT_FILES.length === 0,
      defaultFontFamily: 'Noto Sans',
    },
  });
  return Buffer.from(resvg.render().asPng());
}
