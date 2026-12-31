import { ISeriesApi, ITimeScaleApi, Logical, Time } from 'lightweight-charts';
import {
  Candle,
  CycleFrame,
  OteZone,
  PendingChochTarget,
  ProjectedPivotOverlay,
  StructureBreak,
  SymbolId,
  WaveLegPower,
} from '../types/market';
import { ChartAnchor, ChartDrawing, DrawingHitResult } from '../types/drawings';
import type { AnalysisTrendlineBreak } from './signalAnalysis';
import type { CorrectiveTrendline } from './correctiveTrendline';
import { formatPrice } from './marketStructure';

export interface PixelPoint {
  x: number;
  y: number;
}

const FIB_LEVELS: Array<{ ratio: number; color: string; band: string }> = [
  { ratio: 0, color: '#787B86', band: 'rgba(120, 123, 134, 0.06)' },
  { ratio: 0.236, color: '#F23645', band: 'rgba(242, 54, 69, 0.06)' },
  { ratio: 0.382, color: '#F59E0B', band: 'rgba(245, 158, 11, 0.07)' },
  { ratio: 0.5, color: '#089981', band: 'rgba(8, 153, 129, 0.08)' },
  { ratio: 0.618, color: '#2962FF', band: 'rgba(41, 98, 255, 0.08)' },
  { ratio: 0.786, color: '#8B5CF6', band: 'rgba(139, 92, 246, 0.06)' },
  { ratio: 1, color: '#787B86', band: 'rgba(120, 123, 134, 0.05)' },
];

export function hexToRgba(hex: string, alpha: number): string {
  const clean = hex.replace('#', '');
  if (clean.length !== 6) return `rgba(41, 98, 255, ${alpha})`;
  const r = parseInt(clean.slice(0, 2), 16);
  const g = parseInt(clean.slice(2, 4), 16);
  const b = parseInt(clean.slice(4, 6), 16);
  return `rgba(${r}, ${g}, ${b}, ${alpha})`;
}

/**
 * Converts any integer or fractional logical index to a canvas X coordinate.
 * Lightweight Charts v5's `logicalToCoordinate()` requires an exact integer (`t % 1 === 0`)
 * and silently returns `0` for fractional values (such as lower-timeframe projected indices),
 * which otherwise stretches lines from the far-left edge (x = 0) across the entire chart.
 */
export function logicalToX(
  timeScale: ITimeScaleApi<Time>,
  logical: number
): number | null {
  if (!Number.isFinite(logical)) return null;
  const base = Math.floor(logical);
  const frac = logical - base;
  const x0 = timeScale.logicalToCoordinate(base as Logical);
  if (x0 === null || !Number.isFinite(x0)) return null;
  if (frac === 0) return Number(x0);
  const x1 = timeScale.logicalToCoordinate((base + 1) as Logical);
  if (x1 === null || !Number.isFinite(x1)) return Number(x0);
  return Number(x0) + (Number(x1) - Number(x0)) * frac;
}

export function anchorToPixel(
  anchor: ChartAnchor,
  timeScale: ITimeScaleApi<Time>,
  series: ISeriesApi<'Candlestick'>
): PixelPoint | null {
  const x = logicalToX(timeScale, anchor.logical);
  const y = series.priceToCoordinate(anchor.price);
  if (x === null || y === null || !Number.isFinite(x) || !Number.isFinite(y)) {
    return null;
  }
  return { x, y };
}

export function pixelToAnchor(
  x: number,
  y: number,
  timeScale: ITimeScaleApi<Time>,
  series: ISeriesApi<'Candlestick'>,
  candles: Candle[],
  magnetSnap: boolean
): ChartAnchor | null {
  const rawLogical = timeScale.coordinateToLogical(x);
  const price = series.coordinateToPrice(y);
  if (rawLogical === null || price === null || !Number.isFinite(rawLogical) || !Number.isFinite(price)) {
    return null;
  }

  // Lightweight Charts v5 coordinateToLogical() quantizes to integer bar indices.
  // Recover exact sub-pixel fractional logical position so freehand brush strokes stay silky-smooth
  // instead of stair-stepping horizontally across discrete candle columns.
  let outLogical = Number(rawLogical);
  const baseLogical = Math.round(outLogical);
  const x0 = timeScale.logicalToCoordinate(baseLogical as Logical);
  if (x0 !== null && Number.isFinite(x0)) {
    const xNext = timeScale.logicalToCoordinate((baseLogical + 1) as Logical);
    const xPrev = timeScale.logicalToCoordinate((baseLogical - 1) as Logical);
    const barWidth =
      xNext !== null && Number.isFinite(xNext) && Number(xNext) !== Number(x0)
        ? Number(xNext) - Number(x0)
        : xPrev !== null && Number.isFinite(xPrev) && Number(xPrev) !== Number(x0)
          ? Number(x0) - Number(xPrev)
          : 0;
    if (Math.abs(barWidth) > 1e-4) {
      outLogical = baseLogical + (x - Number(x0)) / barWidth;
    }
  }
  let outPrice = Number(price);

  if (magnetSnap && candles.length > 0) {
    const barIdx = Math.max(0, Math.min(candles.length - 1, Math.round(outLogical)));
    const barX = logicalToX(timeScale, barIdx);
    if (barX !== null && Math.abs(barX - x) <= 28) {
      const c = candles[barIdx];
      const candidates = [c.high, c.low, c.open, c.close];
      let bestPrice = outPrice;
      let bestDist = 28;
      for (const p of candidates) {
        const py = series.priceToCoordinate(p);
        if (py !== null) {
          const dist = Math.abs(py - y);
          if (dist < bestDist) {
            bestDist = dist;
            bestPrice = p;
          }
        }
      }
      if (bestDist < 28) {
        outLogical = barIdx;
        outPrice = bestPrice;
      }
    }
  }

  return { logical: outLogical, price: outPrice };
}

function distToSegment(px: number, py: number, x1: number, y1: number, x2: number, y2: number): number {
  const dx = x2 - x1;
  const dy = y2 - y1;
  const lenSq = dx * dx + dy * dy;
  if (lenSq === 0) return Math.hypot(px - x1, py - y1);
  const t = Math.max(0, Math.min(1, ((px - x1) * dx + (py - y1) * dy) / lenSq));
  return Math.hypot(px - (x1 + t * dx), py - (y1 + t * dy));
}

function drawHandle(ctx: CanvasRenderingContext2D, x: number, y: number, color: string, darkMode: boolean) {
  ctx.save();
  ctx.beginPath();
  ctx.arc(x, y, 5, 0, Math.PI * 2);
  ctx.fillStyle = darkMode ? '#131722' : '#FFFFFF';
  ctx.fill();
  ctx.lineWidth = 2;
  ctx.strokeStyle = color;
  ctx.stroke();
  ctx.restore();
}

export function hitTestDrawings(
  px: number,
  py: number,
  drawings: ChartDrawing[],
  selectedId: string | null,
  timeScale: ITimeScaleApi<Time>,
  series: ISeriesApi<'Candlestick'>,
  width: number,
  height: number
): DrawingHitResult | null {
  const TOL = 8;

  // Check selected drawing handles first for effortless editing (never on freehand brush/highlighter)
  if (selectedId) {
    const sel = drawings.find((d) => d.id === selectedId);
    if (sel && sel.tool !== 'brush' && sel.tool !== 'highlighter') {
      for (let i = 0; i < sel.points.length; i++) {
        const pt = anchorToPixel(sel.points[i], timeScale, series);
        if (pt && Math.hypot(px - pt.x, py - pt.y) <= TOL + 3) {
          return { drawingId: sel.id, handleIndex: i };
        }
      }
    }
  }

  // Hit-test bodies from topmost (latest) down
  for (let idx = drawings.length - 1; idx >= 0; idx--) {
    const d = drawings[idx];
    const pts = d.points
      .map((p) => anchorToPixel(p, timeScale, series))
      .filter((p): p is PixelPoint => p !== null);
    if (pts.length === 0) continue;

    // Check endpoint handles for non-freehand tools
    if (d.tool !== 'brush' && d.tool !== 'highlighter') {
      for (let i = 0; i < pts.length; i++) {
        if (Math.hypot(px - pts[i].x, py - pts[i].y) <= TOL + 2) {
          return { drawingId: d.id, handleIndex: i };
        }
      }
    }

    if (d.tool === 'hline') {
      if (Math.abs(py - pts[0].y) <= TOL) {
        return { drawingId: d.id, handleIndex: 0 };
      }
    } else if (d.tool === 'vline') {
      if (Math.abs(px - pts[0].x) <= TOL) {
        return { drawingId: d.id, handleIndex: 0 };
      }
    } else if ((d.tool === 'trendline' || d.tool === 'arrow') && pts.length >= 2) {
      if (distToSegment(px, py, pts[0].x, pts[0].y, pts[1].x, pts[1].y) <= TOL) {
        return { drawingId: d.id, handleIndex: null };
      }
    } else if (d.tool === 'ray' && pts.length >= 2) {
      const dx = pts[1].x - pts[0].x;
      const dy = pts[1].y - pts[0].y;
      const len = Math.hypot(dx, dy);
      if (len > 1) {
        const ext = Math.max(width, height) * 2;
        const ex = pts[0].x + (dx / len) * ext;
        const ey = pts[0].y + (dy / len) * ext;
        if (distToSegment(px, py, pts[0].x, pts[0].y, ex, ey) <= TOL) {
          return { drawingId: d.id, handleIndex: null };
        }
      }
    } else if ((d.tool === 'rect' || d.tool === 'measure') && pts.length >= 2) {
      const minX = Math.min(pts[0].x, pts[1].x);
      const maxX = Math.max(pts[0].x, pts[1].x);
      const minY = Math.min(pts[0].y, pts[1].y);
      const maxY = Math.max(pts[0].y, pts[1].y);
      if (px >= minX - TOL && px <= maxX + TOL && py >= minY - TOL && py <= maxY + TOL) {
        return { drawingId: d.id, handleIndex: null };
      }
    } else if (d.tool === 'fib' && pts.length >= 2) {
      const minX = Math.min(pts[0].x, pts[1].x);
      const maxX = Math.max(pts[0].x, pts[1].x);
      const minY = Math.min(pts[0].y, pts[1].y);
      const maxY = Math.max(pts[0].y, pts[1].y);
      if (px >= minX - TOL && px <= maxX + 80 && py >= minY - TOL && py <= maxY + TOL) {
        return { drawingId: d.id, handleIndex: null };
      }
    } else if (d.tool === 'brush' || d.tool === 'highlighter') {
      const strokeWidth = d.tool === 'highlighter' ? Math.max(12, d.lineWidth) : d.lineWidth;
      const strokeTol = TOL + Math.max(2, strokeWidth * 0.5);
      for (let i = 1; i < pts.length; i++) {
        if (distToSegment(px, py, pts[i - 1].x, pts[i - 1].y, pts[i].x, pts[i].y) <= strokeTol) {
          return { drawingId: d.id, handleIndex: null };
        }
      }
      if (pts.length === 1 && Math.hypot(px - pts[0].x, py - pts[0].y) <= strokeTol) {
        return { drawingId: d.id, handleIndex: null };
      }
    } else if (d.tool === 'text') {
      const textWidth = Math.max(60, (d.text?.length ?? 4) * 7.5 + 16);
      if (
        px >= pts[0].x - 6 &&
        px <= pts[0].x + textWidth &&
        py >= pts[0].y - 22 &&
        py <= pts[0].y + 10
      ) {
        return { drawingId: d.id, handleIndex: 0 };
      }
    }
  }

  return null;
}

interface LabelRect {
  x1: number;
  y1: number;
  x2: number;
  y2: number;
}

function rectsOverlap(a: LabelRect, b: LabelRect): boolean {
  return !(a.x2 < b.x1 || a.x1 > b.x2 || a.y2 < b.y1 || a.y1 > b.y2);
}

export function renderStructureOverlay(
  ctx: CanvasRenderingContext2D,
  width: number,
  height: number,
  candles: Candle[],
  breaks: StructureBreak[],
  pendingTargets: PendingChochTarget[],
  cycles: CycleFrame[],
  overlayPivots: ProjectedPivotOverlay[],
  waveLegs: WaveLegPower[],
  oteZones: OteZone[],
  lastCandleIndex: number,
  showBreaks: boolean,
  showSwings: boolean,
  showLiquiditySweeps: boolean,
  showCycleFrames: boolean,
  showWavePower: boolean,
  showOteBos: boolean,
  showOteChoch: boolean,
  focusedBreakId: string | null,
  timeScale: ITimeScaleApi<Time>,
  series: ISeriesApi<'Candlestick'>,
  darkMode: boolean,
  showOteMidline = false,
  trendlineBreak: AnalysisTrendlineBreak | null = null
) {
  const placedLabels: LabelRect[] = [];

  // 1. Macro Trend Boxes & Pullback Consolidation Boxes (when Cycles overlay is enabled)
  if (showCycleFrames && cycles.length > 0) {
    for (const cyc of cycles) {
      const rawX1 = logicalToX(timeScale, cyc.startIndex);
      const rawX2 = logicalToX(timeScale, cyc.endIndex);
      const rawYTop = series.priceToCoordinate(cyc.high);
      const rawYBot = series.priceToCoordinate(cyc.low);
      if (
        rawX1 === null ||
        rawX2 === null ||
        rawYTop === null ||
        rawYBot === null ||
        !Number.isFinite(rawX1) ||
        !Number.isFinite(rawX2) ||
        !Number.isFinite(rawYTop) ||
        !Number.isFinite(rawYBot)
      ) {
        continue;
      }

      const x1 = Math.min(Number(rawX1), Number(rawX2));
      const x2 = Math.max(Number(rawX1), Number(rawX2));
      const y1 = Math.min(Number(rawYTop), Number(rawYBot));
      const y2 = Math.max(Number(rawYTop), Number(rawYBot));
      if (x2 < -4 || x1 > width + 4 || y2 < -4 || y1 > height + 4) continue;

      const boxW = x2 - x1;
      const boxH = y2 - y1;
      if (boxW < 10 || boxH < 8) continue;

      const isPullback = cyc.kind === 'pullback';
      const isBull = cyc.direction === 'bullish';
      const tone = isBull ? '#089981' : '#F23645';

      ctx.save();
      ctx.fillStyle = hexToRgba(tone, isPullback ? (darkMode ? 0.05 : 0.035) : (darkMode ? 0.035 : 0.024));
      ctx.fillRect(x1, y1, boxW, boxH);

      ctx.strokeStyle = hexToRgba(tone, isPullback ? 0.5 : 0.38);
      ctx.lineWidth = 1;
      ctx.setLineDash(isPullback ? [4, 3] : []);
      ctx.strokeRect(Math.round(x1) + 0.5, Math.round(y1) + 0.5, Math.round(boxW), Math.round(boxH));

      if (boxW >= 48 && boxH >= 24) {
        const tag = isPullback ? 'Pullback' : isBull ? 'Bullish Wave' : 'Bearish Wave';
        ctx.setLineDash([]);
        ctx.font = '600 7.5px "Plus Jakarta Sans", -apple-system, BlinkMacSystemFont, sans-serif';
        ctx.fillStyle = hexToRgba(tone, isPullback ? 0.85 : 0.72);
        ctx.textAlign = 'left';
        ctx.textBaseline = 'top';
        const lx = Math.max(4, x1 + 5);
        const ly = Math.max(4, y1 + 4);
        if (lx < width - 48 && ly < height - 14) {
          ctx.fillText(tag, lx, ly);
        }
      }
      ctx.restore();
    }
  }

  // 1b. Subtle Pivot-to-Pivot Wave Spine (underneath BOS/CHoCH lines) when Wave Power is enabled
  interface ResolvedWaveLeg {
    leg: WaveLegPower;
    x1: number;
    y1: number;
    x2: number;
    y2: number;
    len: number;
  }
  const visibleWaveLegs: ResolvedWaveLeg[] = [];
  if (showWavePower && waveLegs.length > 0) {
    for (const leg of waveLegs) {
      const rawX1 = logicalToX(timeScale, leg.startIndex);
      const rawX2 = logicalToX(timeScale, leg.endIndex);
      const rawY1 = series.priceToCoordinate(leg.startPrice);
      const rawY2 = series.priceToCoordinate(leg.endPrice);
      if (
        rawX1 === null ||
        rawX2 === null ||
        rawY1 === null ||
        rawY2 === null ||
        !Number.isFinite(rawX1) ||
        !Number.isFinite(rawX2) ||
        !Number.isFinite(rawY1) ||
        !Number.isFinite(rawY2)
      ) {
        continue;
      }
      const x1 = Number(rawX1);
      const y1 = Number(rawY1);
      const x2 = Number(rawX2);
      const y2 = Number(rawY2);
      if (Math.max(x1, x2) < -12 || Math.min(x1, x2) > width + 12) continue;
      if (Math.max(y1, y2) < -24 || Math.min(y1, y2) > height + 24) continue;
      const len = Math.hypot(x2 - x1, y2 - y1);
      const minWaveLen = leg.id.startsWith('wave-ote-') ? 16 : 34;
      if (len < minWaveLen) continue;

      visibleWaveLegs.push({ leg, x1, y1, x2, y2, len });

      const tone = leg.direction === 'bullish' ? '#089981' : '#F23645';
      ctx.save();
      ctx.strokeStyle = tone;
      ctx.globalAlpha = leg.isLive
        ? darkMode
          ? 0.24
          : 0.18
        : darkMode
          ? 0.28
          : 0.2;
      ctx.lineWidth = 1;
      ctx.setLineDash(leg.isLive ? [2, 4] : [3, 4]);
      ctx.beginPath();
      ctx.moveTo(x1, y1);
      ctx.lineTo(x2, y2);
      ctx.stroke();
      ctx.restore();
    }
  }

  // 1c. Fibonacci OTE Zones (0.618 - 0.786) with distinct Buy/Sell & BOS/CHoCH colors
  const getOtePalette = (kind: 'BOS' | 'CHoCH', direction: 'bullish' | 'bearish') => {
    if (direction === 'bullish') {
      if (kind === 'BOS') {
        return {
          text: darkMode ? '#2DD4BF' : '#0D9488',
          line: darkMode ? 'rgba(45, 212, 191, 0.72)' : 'rgba(13, 148, 136, 0.65)',
          fill: darkMode ? 'rgba(20, 184, 166, 0.11)' : 'rgba(13, 148, 136, 0.075)',
          border: darkMode ? 'rgba(45, 212, 191, 0.55)' : 'rgba(13, 148, 136, 0.45)',
        };
      }
      return {
        text: darkMode ? '#60A5FA' : '#2962FF',
        line: darkMode ? 'rgba(96, 165, 250, 0.72)' : 'rgba(41, 98, 255, 0.65)',
        fill: darkMode ? 'rgba(59, 130, 246, 0.11)' : 'rgba(41, 98, 255, 0.075)',
        border: darkMode ? 'rgba(96, 165, 250, 0.55)' : 'rgba(41, 98, 255, 0.45)',
      };
    }
    if (kind === 'BOS') {
      return {
        text: darkMode ? '#FB923C' : '#EA580C',
        line: darkMode ? 'rgba(251, 146, 60, 0.72)' : 'rgba(234, 88, 12, 0.65)',
        fill: darkMode ? 'rgba(249, 115, 22, 0.11)' : 'rgba(234, 88, 12, 0.075)',
        border: darkMode ? 'rgba(251, 146, 60, 0.55)' : 'rgba(234, 88, 12, 0.45)',
      };
    }
    return {
      text: darkMode ? '#C084FC' : '#9333EA',
      line: darkMode ? 'rgba(192, 132, 252, 0.72)' : 'rgba(147, 51, 234, 0.62)',
      fill: darkMode ? 'rgba(168, 85, 247, 0.11)' : 'rgba(147, 51, 234, 0.075)',
      border: darkMode ? 'rgba(192, 132, 252, 0.55)' : 'rgba(147, 51, 234, 0.45)',
    };
  };

  interface ResolvedOte {
    kind: 'BOS' | 'CHoCH';
    direction: 'bullish' | 'bearish';
    label: string;
    segX1: number;
    segX2: number;
    yTop: number;
    yBot: number;
    comparison?: OteZone['comparison'];
    flag?: OteZone['flag'];
  }
  const resolvedOtes: ResolvedOte[] = [];
  const activeOteInputs = oteZones.filter((z) =>
    z.kind === 'BOS' ? showOteBos : showOteChoch
  );

  if (activeOteInputs.length > 0) {
    const rawLastX = logicalToX(timeScale, lastCandleIndex);
    const hasLast = rawLastX !== null && Number.isFinite(rawLastX);

    for (const oteZone of activeOteInputs) {
      const rawOriginX = logicalToX(timeScale, oteZone.endIndex);
      const rawY618 = series.priceToCoordinate(oteZone.fib618);
      const rawY786 = series.priceToCoordinate(oteZone.fib786);
      if (
        rawOriginX === null ||
        rawY618 === null ||
        rawY786 === null ||
        !Number.isFinite(rawOriginX) ||
        !Number.isFinite(rawY618) ||
        !Number.isFinite(rawY786)
      ) {
        continue;
      }

      const y618 = Math.round(Number(rawY618)) + 0.5;
      const y786 = Math.round(Number(rawY786)) + 0.5;
      const yTop = Math.min(y618, y786);
      const yBot = Math.max(y618, y786);
      if (yBot < -12 || yTop > height + 12) continue;

      const segX1 = Math.max(0, Number(rawOriginX));
      const segX2 = hasLast
        ? Math.min(width - 4, Math.max(segX1 + 52, Number(rawLastX) + 74))
        : Math.min(width - 4, segX1 + 96);
      if (segX2 - segX1 < 10 || segX1 >= width - 6 || segX2 <= 6) continue;

      const oteDisplayLabel =
        oteZone.kind === 'BOS' &&
        typeof oteZone.bosNumber === 'number' &&
        Number.isInteger(oteZone.bosNumber) &&
        oteZone.bosNumber >= 1
          ? `${oteZone.label} ${oteZone.bosNumber}`
          : oteZone.label;

      resolvedOtes.push({
        kind: oteZone.kind,
        direction: oteZone.direction,
        label: oteZone.returnHunt ? `${oteDisplayLabel} ↺` : oteDisplayLabel,
        segX1,
        segX2,
        yTop,
        yBot,
        comparison: oteZone.comparison,
        flag: oteZone.flag,
      });

      const pal = getOtePalette(oteZone.kind, oteZone.direction);

      ctx.save();
      ctx.fillStyle = pal.fill;
      ctx.fillRect(segX1, yTop, segX2 - segX1, Math.max(1, yBot - yTop));

      ctx.strokeStyle = pal.line;
      const isMajorZone = oteZone.scope === 'major';
      ctx.lineWidth = isMajorZone ? 1.25 : 0.95;
      ctx.setLineDash(isMajorZone ? [] : [4, 3]);
      ctx.beginPath();
      ctx.moveTo(segX1, y618);
      ctx.lineTo(segX2, y618);
      ctx.moveTo(segX1, y786);
      ctx.lineTo(segX2, y786);
      ctx.stroke();

      // Subtle dashed 0.705 midline shown ONLY on higher timeframes (4H & 1D) matching alert rules
      const y705 = Math.round((y618 + y786) / 2) + 0.5;
      if (showOteMidline && Math.abs(yBot - yTop) >= 10) {
        ctx.save();
        ctx.strokeStyle = pal.border;
        ctx.globalAlpha = 0.65;
        ctx.lineWidth = 0.85;
        ctx.setLineDash([3, 3]);
        ctx.beginPath();
        ctx.moveTo(segX1, y705);
        ctx.lineTo(segX2, y705);
        ctx.stroke();
        ctx.restore();
      }

      // Subtle hollow rings marking the exact wave start & end pivots for this OTE
      const anchorPts = [
        { idx: oteZone.startIndex, price: oteZone.startPrice, isOrigin: true },
        { idx: oteZone.endIndex, price: oteZone.endPrice, isOrigin: false },
      ];
      ctx.strokeStyle = pal.line;
      ctx.lineWidth = 1.25;
      for (const ap of anchorPts) {
        const ax = logicalToX(timeScale, ap.idx);
        const ay = series.priceToCoordinate(ap.price);
        if (
          ax !== null &&
          ay !== null &&
          Number.isFinite(ax) &&
          Number.isFinite(ay) &&
          ax >= -6 &&
          ax <= width + 6 &&
          ay >= -6 &&
          ay <= height + 6
        ) {
          ctx.beginPath();
          ctx.arc(Number(ax), Number(ay), 3.1, 0, Math.PI * 2);
          ctx.stroke();

          if (ap.isOrigin && oteZone.hasOriginLiquiditySweep === true) {
            const liqText = oteZone.originHunt?.kind ?? 'Liq';
            ctx.save();
            ctx.setLineDash([]);
            ctx.font = '700 8.5px "JetBrains Mono", ui-monospace, monospace';
            const tw = ctx.measureText(liqText).width;
            const bw = Math.ceil(tw + 8);
            const bh = 13;
            const isOriginLow = oteZone.direction === 'bullish';
            const bx = Math.max(4, Math.min(width - bw - 4, Number(ax) + 6));
            const by = isOriginLow
              ? Math.min(height - bh - 4, Number(ay) + 3)
              : Math.max(4, Number(ay) - bh - 3);
            ctx.fillStyle = darkMode ? 'rgba(245, 158, 11, 0.22)' : 'rgba(254, 243, 199, 0.94)';
            ctx.strokeStyle = darkMode ? '#F59E0B' : '#D97706';
            ctx.lineWidth = 0.9;
            ctx.beginPath();
            ctx.roundRect(bx, by, bw, bh, 3);
            ctx.fill();
            ctx.stroke();
            ctx.fillStyle = darkMode ? '#FCD34D' : '#92400E';
            ctx.textAlign = 'center';
            ctx.textBaseline = 'middle';
            ctx.fillText(liqText, bx + bw / 2, by + bh / 2 + 0.5);
            ctx.restore();
          }
        }
      }

      // Draw explicit amber hunt lines + rings + labels in AI Studio chart
      const amber = darkMode ? '#F59E0B' : '#D97706';
      const amberText = darkMode ? '#FCD34D' : '#92400E';
      const amberBg = darkMode ? 'rgba(245, 158, 11, 0.20)' : 'rgba(254, 243, 199, 0.94)';
      const drawHuntPill = (text: string, cx: number, cy: number) => {
        ctx.save();
        ctx.setLineDash([]);
        ctx.font = '700 8.5px "JetBrains Mono", ui-monospace, monospace';
        const tw = ctx.measureText(text).width;
        const bw = Math.ceil(tw + 10);
        const bh = 14;
        const bx = Math.max(4, Math.min(width - bw - 4, cx - bw / 2));
        const by = Math.max(4, Math.min(height - bh - 4, cy - bh / 2));
        ctx.fillStyle = amberBg;
        ctx.strokeStyle = amber;
        ctx.lineWidth = 1;
        ctx.beginPath();
        ctx.roundRect(bx, by, bw, bh, 3.5);
        ctx.fill();
        ctx.stroke();
        ctx.fillStyle = amberText;
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillText(text, bx + bw / 2, by + bh / 2 + 0.5);
        ctx.restore();
      };

      const findIdxByTime = (t: number): number => {
        let best = -1;
        let bestDiff = Infinity;
        for (let i = 0; i < candles.length; i++) {
          const diff = Math.abs(candles[i].time - t);
          if (diff < bestDiff) {
            bestDiff = diff;
            best = i;
          }
        }
        return best;
      };

      // 1) Origin Hunt (origin candle swept a prior Liq / BOS / CHoCH pivot)
      if (oteZone.originHunt && Number.isFinite(oteZone.originHunt.level)) {
        const oh = oteZone.originHunt;
        const pivIdx = findIdxByTime(oh.pivotTime);
        const swIdx = findIdxByTime(oh.time);
        const rawPivX = pivIdx >= 0 ? logicalToX(timeScale, pivIdx) : null;
        const rawSwX = swIdx >= 0 ? logicalToX(timeScale, swIdx) : null;
        const rawLevelY = series.priceToCoordinate(oh.level);
        if (rawLevelY !== null && Number.isFinite(rawLevelY) && rawSwX !== null && Number.isFinite(rawSwX)) {
          const ly = Math.round(Number(rawLevelY)) + 0.5;
          const sx = Number(rawSwX);
          const px = rawPivX !== null && Number.isFinite(rawPivX) ? Number(rawPivX) : 0;
          const x1 = Math.max(0, Math.min(px, sx));
          const x2 = Math.min(width - 2, Math.max(px, sx));
          if (x2 >= 2 && x1 <= width - 2 && ly >= -6 && ly <= height + 6) {
            ctx.save();
            ctx.strokeStyle = amber;
            ctx.lineWidth = 1.5;
            ctx.setLineDash([5, 3]);
            ctx.beginPath();
            ctx.moveTo(x1, ly);
            ctx.lineTo(x2, ly);
            ctx.stroke();
            ctx.setLineDash([]);
            if (rawPivX !== null && Number(rawPivX) >= 0 && Number(rawPivX) <= width) {
              ctx.fillStyle = darkMode ? '#131722' : '#FFFFFF';
              ctx.beginPath();
              ctx.arc(px, ly, 3.2, 0, Math.PI * 2);
              ctx.fill();
              ctx.stroke();
            }
            if (sx >= 0 && sx <= width) {
              ctx.fillStyle = amberBg;
              ctx.beginPath();
              ctx.arc(sx, ly, 4.0, 0, Math.PI * 2);
              ctx.fill();
              ctx.stroke();
            }
            ctx.restore();
            const baseLiq = !oh.kind || oh.kind.toLowerCase() === 'liq' ? 'LIQ' : `LIQ · ${oh.kind}`;
            const label = oh.count > 1 ? `${baseLiq} ×${oh.count}` : baseLiq;
            drawHuntPill(label, (x1 + x2) / 2, oteZone.direction === 'bullish' ? ly + 13 : ly - 13);
          }
        }
      }

      // 2) Return Hunt (pullback wicked past wave origin price and returned to OTE)
      if (oteZone.returnHunt === true && oteZone.returnIndex != null && oteZone.returnPrice != null) {
        const rawOriginLineX = logicalToX(timeScale, oteZone.startIndex);
        const rawTurnX = logicalToX(timeScale, oteZone.returnIndex);
        const rawOriginY = series.priceToCoordinate(oteZone.startPrice);
        const rawTurnY = series.priceToCoordinate(oteZone.returnPrice);
        if (
          rawTurnX !== null && Number.isFinite(rawTurnX) &&
          rawOriginY !== null && Number.isFinite(rawOriginY) &&
          rawTurnY !== null && Number.isFinite(rawTurnY)
        ) {
          const tx = Number(rawTurnX);
          const ox = rawOriginLineX !== null && Number.isFinite(rawOriginLineX) ? Math.max(0, Number(rawOriginLineX)) : 0;
          const oy = Math.round(Number(rawOriginY)) + 0.5;
          const ty = Number(rawTurnY);
          const x1 = Math.max(0, Math.min(ox, tx));
          const x2 = Math.min(width - 2, Math.max(ox, tx));
          if (x2 >= 2 && x1 <= width - 2 && Math.min(oy, ty) <= height + 10 && Math.max(oy, ty) >= -10) {
            ctx.save();
            ctx.strokeStyle = amber;
            ctx.lineWidth = 1.6;
            ctx.setLineDash([5, 3]);
            ctx.beginPath();
            ctx.moveTo(x1, oy);
            ctx.lineTo(x2, oy);
            ctx.stroke();
            ctx.setLineDash([]);
            // Vertical wick marker from swept origin level to actual wick extreme
            ctx.beginPath();
            ctx.moveTo(tx, oy);
            ctx.lineTo(tx, ty);
            ctx.stroke();
            if (tx >= 0 && tx <= width) {
              ctx.fillStyle = amberBg;
              ctx.beginPath();
              ctx.arc(tx, ty, 4.2, 0, Math.PI * 2);
              ctx.fill();
              ctx.stroke();
            }
            ctx.restore();
            drawHuntPill(
              'LIQ',
              (x1 + x2) / 2,
              oteZone.direction === 'bullish' ? Math.max(oy, ty) + 12 : Math.min(oy, ty) - 12
            );
          }
        }
      }
      ctx.restore();
    }
  }

  // 2. Smaller Directional Swing Pivot Circles for Internal Pullbacks & Immediate Lower-TF Swings
  if (showSwings && overlayPivots.length > 0) {
    const haloColor = darkMode ? 'rgba(19, 23, 34, 0.9)' : 'rgba(255, 255, 255, 0.92)';
    for (const piv of overlayPivots) {
      if (piv.tier !== 'minor' && !piv.isLowerTf) continue;
      const rawX = logicalToX(timeScale, piv.logicalIndex);
      const rawY = series.priceToCoordinate(piv.price);
      if (rawX === null || rawY === null || !Number.isFinite(rawX) || !Number.isFinite(rawY)) {
        continue;
      }

      const x = Number(rawX);
      const y = Number(rawY);
      if (x < -8 || x > width + 8 || y < -14 || y > height + 14) continue;

      const isFineMinorLtf = Boolean(piv.isLowerTf && piv.tier === 'minor');
      const offsetPx = isFineMinorLtf ? 4.5 : 6;
      const dotY = piv.type === 'high' ? y - offsetPx : y + offsetPx;
      const fill = piv.regime === 'bullish' ? '#089981' : '#F23645';
      const radius = isFineMinorLtf ? 1.55 : piv.isLowerTf ? 2.15 : 2.5;

      ctx.save();
      ctx.beginPath();
      ctx.arc(x, dotY, radius, 0, Math.PI * 2);
      ctx.fillStyle = fill;
      ctx.globalAlpha = isFineMinorLtf ? 0.74 : piv.isLowerTf ? 0.84 : 0.88;
      ctx.fill();
      ctx.lineWidth = isFineMinorLtf ? 0.7 : 0.9;
      ctx.strokeStyle = haloColor;
      ctx.globalAlpha = isFineMinorLtf ? 0.85 : 0.9;
      ctx.stroke();
      ctx.restore();
    }
  }

  interface QueuedLabel {
    priority: number; // higher = drawn first (active TF > lower TF)
    isBull: boolean;
    isLowerTf: boolean;
    isMajorChoch: boolean;
    isMinorChoch: boolean;
    color: string;
    labelText: string;
    tfSuffix: string;
    midX: number;
    y: number;
    isPending: boolean;
  }

  const labelQueue: QueuedLabel[] = [];

  if (showBreaks || showLiquiditySweeps) {
    for (const brk of breaks) {
      if (brk.bodyConfirmed && !showBreaks) continue;
      if (!brk.bodyConfirmed && !showLiquiditySweeps) continue;
      if (brk.breakIndex <= brk.pivotIndex) continue;

      const rawX1 = logicalToX(timeScale, brk.pivotIndex);
      const rawX2 = logicalToX(timeScale, brk.breakIndex);
      const rawY = series.priceToCoordinate(brk.level);
      if (
        rawX1 === null ||
        rawX2 === null ||
        rawY === null ||
        !Number.isFinite(rawX1) ||
        !Number.isFinite(rawX2) ||
        !Number.isFinite(rawY)
      ) {
        continue;
      }

      const isLowerTf = Boolean(brk.isLowerTfOverlay);
      const x1 = Number(rawX1);
      let x2 = Number(rawX2);
      const y = Math.round(Number(rawY)) + 0.5;

      if (Math.max(x1, x2) < -4 || Math.min(x1, x2) > width + 4) continue;
      if (y < -20 || y > height + 20) continue;

      const isFocused = focusedBreakId === brk.id;
      const rawSpanPx = Math.abs(x2 - x1);
      if (rawSpanPx < (isLowerTf ? 1.5 : 3) && !isFocused) continue;

      // Ensure narrow lower-TF breaks inside a higher-TF leg still draw a crisp readable tick
      if (isLowerTf && x2 - x1 < 12) {
        x2 = x1 + 12;
      }

      const visX1 = Math.max(2, Math.min(x1, x2));
      const visX2 = Math.min(width - 2, Math.max(x1, x2));
      const visSpan = visX2 - visX1;
      if (visSpan <= 1) continue;

      const isMajorChoch = brk.type === 'CHoCH M' || brk.type === 'CHoCH';
      const isMinorChoch = brk.type === 'CHoCH m';
      const isLowerOrInternalBos = brk.type === 'BOS' && (isLowerTf || Boolean(brk.isInternal));
      const isBull = brk.direction === 'bullish';
      const color = !brk.bodyConfirmed
        ? '#D97706'
        : isBull
          ? '#089981'
          : '#F23645';

      ctx.save();
      ctx.strokeStyle = color;
      ctx.globalAlpha = isFocused
        ? 1
        : !brk.bodyConfirmed
          ? 0.78
          : isLowerTf
            ? isMajorChoch
              ? 0.74
              : isLowerOrInternalBos
                ? 0.66
                : 0.62
            : isMajorChoch
              ? 0.94
              : isMinorChoch
                ? 0.88
                : 0.84;
      ctx.lineWidth = isFocused
        ? 2.2
        : isLowerTf
          ? isMajorChoch
            ? 1.15
            : 1
          : isMajorChoch
            ? 1.6
            : isMinorChoch
              ? 1.25
              : 1.15;
      if (!brk.bodyConfirmed) {
        ctx.setLineDash([3, 3]);
      } else if (isLowerTf) {
        ctx.setLineDash(isMajorChoch ? [4, 3] : isLowerOrInternalBos ? [2.5, 2.5] : [2, 3]);
      } else if (isMinorChoch) {
        ctx.setLineDash([5, 3.5]);
      } else {
        ctx.setLineDash([]);
      }

      ctx.beginPath();
      ctx.moveTo(x1, y);
      ctx.lineTo(x2, y);
      ctx.stroke();

      if (isFocused) {
        ctx.fillStyle = color;
        ctx.beginPath();
        ctx.arc(x1, y, 2.8, 0, Math.PI * 2);
        ctx.arc(x2, y, 2.8, 0, Math.PI * 2);
        ctx.fill();
      }
      ctx.restore();

      if (visSpan >= (isLowerTf ? 8 : 14) || isFocused) {
        const labelText =
          brk.type === 'BOS'
            ? !isLowerTf &&
              typeof brk.bosNumber === 'number' &&
              Number.isInteger(brk.bosNumber) &&
              brk.bosNumber >= 1
              ? `BOS ${brk.bosNumber}`
              : 'BOS'
            : brk.type === 'CHoCH M'
              ? 'CH M'
              : brk.type === 'CHoCH m'
                ? 'CH m'
                : brk.type === 'CHoCH'
                  ? 'CH'
                  : brk.sweptLevel ? `Liq · ${brk.sweptLevel}` : 'Liq';
        const tfSuffix =
          (brk.type === 'BOS' || isMajorChoch || isMinorChoch || isLowerOrInternalBos) &&
          brk.approxTf
            ? brk.approxTf
            : '';

        labelQueue.push({
          priority: isFocused
            ? 100
            : !isLowerTf
              ? isMajorChoch
                ? 50
                : isMinorChoch
                  ? 42
                  : 36
              : isMajorChoch
                ? 24
                : isLowerOrInternalBos
                  ? 18
                  : 16,
          isBull,
          isLowerTf,
          isMajorChoch,
          isMinorChoch,
          color,
          labelText,
          tfSuffix,
          midX: (visX1 + visX2) / 2,
          y,
          isPending: false,
        });
      }
    }
  }

  // Render Live Future CHoCH & BOS Targets (active TF + 1-step lower TF extending cleanly past latest candle)
  if ((showBreaks || showSwings) && lastCandleIndex >= 0 && pendingTargets.length > 0) {
    const rawLastX = logicalToX(timeScale, lastCandleIndex);
    const hasLastX = rawLastX !== null && Number.isFinite(rawLastX);
    const lastX = hasLastX ? Number(rawLastX) : null;

    for (const tgt of pendingTargets) {
      const rawPivotX = logicalToX(timeScale, tgt.pivotIndex);
      const rawY = series.priceToCoordinate(tgt.level);
      if (
        rawPivotX === null ||
        rawY === null ||
        !Number.isFinite(rawPivotX) ||
        !Number.isFinite(rawY)
      ) {
        continue;
      }

      const xPivot = Number(rawPivotX);
      const y = Math.round(Number(rawY)) + 0.5;
      if (y < -18 || y > height + 18) continue;

      const isLowerTf = Boolean(tgt.isLowerTfOverlay);
      const futureExt = isLowerTf ? 38 : 54;

      let segX1: number;
      let segX2: number;
      let showPivotDot = false;

      if (xPivot >= 2 && xPivot <= width - 10) {
        segX1 = xPivot;
        segX2 =
          lastX !== null
            ? Math.min(width - 6, Math.max(xPivot + 32, lastX + futureExt))
            : Math.min(width - 6, xPivot + 56);
        showPivotDot = true;
      } else if (xPivot < 2 && lastX !== null && lastX > 18 && lastX <= width - 10) {
        segX1 = Math.max(6, lastX - 28);
        segX2 = Math.min(width - 6, lastX + futureExt);
      } else {
        continue;
      }

      if (segX2 - segX1 < 14) continue;

      const isMajorChoch = tgt.kind === 'CHoCH M';
      const isMinorChoch = tgt.kind === 'CHoCH m';
      const isMajorBos = tgt.kind === 'BOS';
      const isMajor = isMajorChoch || isMajorBos;
      const isBull = tgt.direction === 'bullish';
      const color = isBull ? '#089981' : '#F23645';

      ctx.save();
      ctx.strokeStyle = color;
      ctx.globalAlpha = isLowerTf ? 0.72 : isMajor ? 0.86 : 0.78;
      ctx.lineWidth = isLowerTf ? 1.05 : isMajor ? 1.35 : 1.1;
      ctx.setLineDash(isLowerTf ? [3.5, 3.5] : [6, 4]);
      ctx.beginPath();
      ctx.moveTo(segX1, y);
      ctx.lineTo(segX2, y);
      ctx.stroke();

      if (showPivotDot) {
        ctx.setLineDash([]);
        ctx.fillStyle = color;
        ctx.globalAlpha = isLowerTf ? 0.78 : 0.92;
        ctx.beginPath();
        ctx.arc(segX1, y, isLowerTf ? 1.8 : isMajor ? 2.4 : 2.0, 0, Math.PI * 2);
        ctx.fill();
      }
      ctx.restore();

      const tfSuffix =
        (isMajorChoch || isMinorChoch || isMajorBos || isLowerTf) && tgt.approxTf
          ? tgt.approxTf
          : '';
      const hasPendingBosNum =
        (tgt.kind === 'BOS' || tgt.kind === 'BOS m') &&
        !isLowerTf &&
        typeof tgt.bosNumber === 'number' &&
        Number.isInteger(tgt.bosNumber) &&
        tgt.bosNumber >= 1;
      const shortPendingKind =
        tgt.kind === 'CHoCH M'
          ? 'CH M'
          : tgt.kind === 'CHoCH m'
            ? 'CH m'
            : hasPendingBosNum
              ? `${tgt.kind} ${tgt.bosNumber}`
              : tgt.kind;

      // Anchor pending label cleanly on the right-hand future extension so it stays clear of candles
      const labelMidX =
        lastX !== null && segX2 > lastX + 10
          ? Math.min(segX2 - 14, lastX + Math.max(18, futureExt * 0.55))
          : (segX1 + segX2) / 2;

      labelQueue.push({
        priority: !isLowerTf ? (isMajor ? 60 : 48) : isMajorChoch ? 30 : 22,
        isBull,
        isLowerTf,
        isMajorChoch,
        isMinorChoch,
        color,
        labelText: shortPendingKind,
        tfSuffix,
        midX: labelMidX,
        y,
        isPending: true,
      });
    }
  }

  // Draw all labels in priority order (active TF first, then lower TF) with 2D overlap protection
  labelQueue.sort((a, b) => b.priority - a.priority);

  for (const item of labelQueue) {
    ctx.save();
    ctx.setLineDash([]);

    const isLowerMicroBos = item.isLowerTf && item.labelText === 'BOS';
    const mainFont = isLowerMicroBos
      ? '600 6.8px "Plus Jakarta Sans", -apple-system, BlinkMacSystemFont, sans-serif'
      : item.isLowerTf
        ? '600 7.5px "Plus Jakarta Sans", -apple-system, BlinkMacSystemFont, sans-serif'
        : item.isMajorChoch
          ? '700 8.5px "Plus Jakarta Sans", -apple-system, BlinkMacSystemFont, sans-serif'
          : item.isMinorChoch
            ? '600 8.5px "Plus Jakarta Sans", -apple-system, BlinkMacSystemFont, sans-serif'
            : '600 8px "Plus Jakarta Sans", -apple-system, BlinkMacSystemFont, sans-serif';
    const suffixFont = isLowerMicroBos
      ? '600 6.2px "JetBrains Mono", monospace'
      : item.isLowerTf
        ? '600 7px "JetBrains Mono", monospace'
        : '600 7.2px "JetBrains Mono", monospace';

    ctx.font = mainFont;
    const mainW = ctx.measureText(item.labelText).width;
    let suffixW = 0;
    const suffixGap = item.tfSuffix ? 2.5 : 0;
    if (item.tfSuffix) {
      ctx.font = suffixFont;
      suffixW = ctx.measureText(item.tfSuffix).width;
    }
    const totalW = mainW + suffixGap + suffixW;

    const clampedX = Math.max(totalW / 2 + 4, Math.min(width - totalW / 2 - 4, item.midX));
    const startX = clampedX - totalW / 2;

    const padX = 2;
    const textH = item.isLowerTf ? 8.5 : 9.5;
    const lineGap = 2.5;
    let placeAbove = item.isBull;
    const makeRect = (above: boolean): { bgY: number; rect: LabelRect } => {
      const yBg = above ? item.y - textH - lineGap : item.y + lineGap;
      return {
        bgY: yBg,
        rect: {
          x1: startX - padX - 1,
          y1: yBg - 1,
          x2: startX + totalW + padX + 1,
          y2: yBg + textH + 1,
        },
      };
    };

    let { bgY, rect } = makeRect(placeAbove);

    // Skip colliding lower-priority labels so text never stacks or smears;
    // for close pending targets (e.g. CH m just above CH M), try the opposite side of the line first.
    let collides = placedLabels.some((p) => rectsOverlap(rect, p));
    if (collides && item.isPending) {
      const alt = makeRect(!placeAbove);
      if (!placedLabels.some((p) => rectsOverlap(alt.rect, p))) {
        placeAbove = !placeAbove;
        bgY = alt.bgY;
        rect = alt.rect;
        collides = false;
      }
    }
    if (collides && item.priority < 90) {
      ctx.restore();
      continue;
    }
    placedLabels.push(rect);

    ctx.globalAlpha = item.isLowerTf ? 0.88 : 0.96;
    ctx.fillStyle = darkMode ? 'rgba(19, 23, 34, 0.84)' : 'rgba(255, 255, 255, 0.88)';
    ctx.fillRect(startX - padX, bgY, totalW + padX * 2, textH);

    ctx.fillStyle = item.color;
    ctx.globalAlpha = item.isLowerTf ? 0.84 : 1;
    ctx.textAlign = 'left';
    ctx.textBaseline = placeAbove ? 'bottom' : 'top';
    ctx.font = mainFont;
    ctx.fillText(item.labelText, startX, placeAbove ? item.y - lineGap : item.y + lineGap);

    if (item.tfSuffix) {
      ctx.font = suffixFont;
      ctx.globalAlpha = item.isLowerTf ? 0.8 : 0.92;
      ctx.fillText(
        item.tfSuffix,
        startX + mainW + suffixGap,
        placeAbove ? item.y - lineGap - 0.3 : item.y + lineGap + 0.5
      );
    }

    ctx.restore();
  }

  // 3b. Clean OTE Labels with large, bold vector Buy (↗) / Sell (↘) directional arrows
  if (resolvedOtes.length > 0) {
    const oteFont = '700 9.5px "Plus Jakarta Sans", -apple-system, BlinkMacSystemFont, sans-serif';
    for (const ro of [...resolvedOtes].reverse()) {
      const { kind, direction, label, segX1, segX2, yTop, yBot } = ro;
      const pal = getOtePalette(kind, direction);
      const isBull = direction === 'bullish';
      const zoneH = yBot - yTop;
      const rightX = segX2 - 5;

      ctx.save();
      ctx.setLineDash([]);
      ctx.font = oteFont;
      const textW = ctx.measureText(label).width;
      const padLeft = 6;
      const padRight = 6;
      const arrowSize = 11;
      const arrowGap = 4.5;
      const oteBoxW = padLeft + arrowSize + arrowGap + textW + padRight;
      const oteBoxH = 18;
      const baseX = Math.max(segX1 + 4, rightX - oteBoxW);
      const midY = (yTop + yBot) / 2 - oteBoxH / 2;

      const candidateSlots = [
        { x: baseX, y: zoneH >= 16 ? midY : yTop - oteBoxH - 2 },
        { x: Math.max(segX1 + 4, baseX - oteBoxW - 6), y: zoneH >= 16 ? midY : yTop - oteBoxH - 2 },
        { x: baseX, y: yTop - oteBoxH - 2 },
        { x: baseX, y: yBot + 2 },
        ...[1, 2, 3].flatMap(step => [
          { x: baseX, y: yTop - oteBoxH - 2 - 21 * step },
          { x: baseX, y: yBot + 2 + 21 * step },
        ]),
      ].map((s) => {
        const bx = Math.max(4, Math.min(width - oteBoxW - 4, s.x));
        const by = Math.max(4, Math.min(height - oteBoxH - 4, s.y));
        const rect: LabelRect = {
          x1: bx - 1,
          y1: by - 1,
          x2: bx + oteBoxW + 1,
          y2: by + oteBoxH + 1,
        };
        return { bx, by, rect };
      });

      const chosen = candidateSlots.find((c) => !placedLabels.some((p) => rectsOverlap(c.rect, p)));
      if (chosen) {
        placedLabels.push(chosen.rect);
        ctx.fillStyle = darkMode ? 'rgba(19, 23, 34, 0.90)' : 'rgba(255, 255, 255, 0.92)';
        ctx.strokeStyle = pal.border;
        ctx.lineWidth = 0.95;
        ctx.beginPath();
        ctx.roundRect(chosen.bx, chosen.by, oteBoxW, oteBoxH, 3);
        ctx.fill();
        ctx.stroke();

        // Bold crisp vector directional arrow (↗ Buy / ↘ Sell)
        const acx = chosen.bx + padLeft + arrowSize / 2;
        const acy = chosen.by + oteBoxH / 2;
        const half = arrowSize * 0.44;
        const sx = acx - half;
        const sy = isBull ? acy + half : acy - half;
        const ex = acx + half;
        const ey = isBull ? acy - half : acy + half;

        ctx.strokeStyle = pal.text;
        ctx.fillStyle = pal.text;
        ctx.lineWidth = 2;
        ctx.lineCap = 'round';
        ctx.lineJoin = 'round';
        ctx.beginPath();
        ctx.moveTo(sx, sy);
        ctx.lineTo(ex - (isBull ? 1.2 : 1.2), ey + (isBull ? 1.2 : -1.2));
        ctx.stroke();

        // Crisp filled arrowhead
        const headLen = 5.4;
        const angle = Math.atan2(ey - sy, ex - sx);
        ctx.beginPath();
        ctx.moveTo(ex, ey);
        ctx.lineTo(
          ex - headLen * Math.cos(angle - Math.PI / 5.2),
          ey - headLen * Math.sin(angle - Math.PI / 5.2)
        );
        ctx.lineTo(
          ex - headLen * Math.cos(angle + Math.PI / 5.2),
          ey - headLen * Math.sin(angle + Math.PI / 5.2)
        );
        ctx.closePath();
        ctx.fill();

        // Crisp OTE BOS / OTE CH label (clean, no extra comparison clutter on chart)
        ctx.fillStyle = pal.text;
        ctx.textAlign = 'left';
        ctx.textBaseline = 'middle';
        ctx.fillText(label, chosen.bx + padLeft + arrowSize + arrowGap, acy + 0.4);
      }
      ctx.restore();
    }
  }

  // 3c. Auto-Detected Pullback Counter-Trendline Break (گواه شکست خط روند اصلاحی)
  if (trendlineBreak && candles.length > 0) {
    const startIdx = candles.findIndex((c) => c.time >= trendlineBreak.startTime);
    const touchIdx = candles.findIndex((c) => c.time >= trendlineBreak.touchTime);
    const endIdx = candles.findIndex((c) => c.time >= trendlineBreak.endTime);
    const brkIdx = candles.findIndex((c) => c.time >= trendlineBreak.breakTime);
    if (startIdx >= 0 && touchIdx > startIdx) {
      const x1 = logicalToX(timeScale, startIdx);
      const y1 = series.priceToCoordinate(trendlineBreak.startPrice);
      const x2 = logicalToX(timeScale, touchIdx);
      const y2 = series.priceToCoordinate(trendlineBreak.touchPrice);
      const ex = endIdx > touchIdx ? logicalToX(timeScale, endIdx) : null;
      const ey = endIdx > touchIdx ? series.priceToCoordinate(trendlineBreak.endPrice) : null;
      const bx = brkIdx >= 0 ? logicalToX(timeScale, brkIdx) : null;
      const by = brkIdx >= 0 ? series.priceToCoordinate(trendlineBreak.breakPrice) : null;
      if (
        x1 !== null &&
        y1 !== null &&
        x2 !== null &&
        y2 !== null &&
        Number.isFinite(x1) &&
        Number.isFinite(y1) &&
        Number.isFinite(x2) &&
        Number.isFinite(y2)
      ) {
        const tlColor = trendlineBreak.colorHex || '#0284C7';
        ctx.save();
        ctx.strokeStyle = tlColor;
        ctx.lineWidth = 2.0;
        ctx.lineCap = 'round';
        ctx.setLineDash([]);
        ctx.beginPath();
        ctx.moveTo(Number(x1), Number(y1));
        ctx.lineTo(Number(x2), Number(y2));
        ctx.stroke();

        // Dashed breakout extension through breakout candle
        if (ex !== null && ey !== null && Number.isFinite(ex) && Number.isFinite(ey)) {
          ctx.setLineDash([4, 3]);
          ctx.globalAlpha = 0.85;
          ctx.beginPath();
          ctx.moveTo(Number(x2), Number(y2));
          ctx.lineTo(Number(ex), Number(ey));
          ctx.stroke();
          ctx.setLineDash([]);
        } else if (
          bx !== null &&
          brkIdx > touchIdx &&
          Number.isFinite(bx) &&
          Math.abs(Number(x2) - Number(x1)) > 1e-4
        ) {
          const slope = (Number(y2) - Number(y1)) / (Number(x2) - Number(x1));
          const extY = Number(y2) + slope * (Number(bx) - Number(x2));
          ctx.setLineDash([4, 3]);
          ctx.globalAlpha = 0.85;
          ctx.beginPath();
          ctx.moveTo(Number(x2), Number(y2));
          ctx.lineTo(Number(bx), extY);
          ctx.stroke();
          ctx.setLineDash([]);
        }

        if (bx !== null && by !== null && Number.isFinite(bx) && Number.isFinite(by)) {
          ctx.globalAlpha = 1;
          ctx.fillStyle = tlColor;
          ctx.beginPath();
          ctx.arc(Number(bx), Number(by), 3.6, 0, Math.PI * 2);
          ctx.fill();
          ctx.strokeStyle = darkMode ? '#131722' : '#FFFFFF';
          ctx.lineWidth = 1.2;
          ctx.stroke();

          const labelTxt = trendlineBreak.label || (trendlineBreak.direction === 'bearish' ? 'TL ↘' : 'TL ↗');
          ctx.font = '700 9px "JetBrains Mono", monospace';
          const tw = ctx.measureText(labelTxt).width;
          const pw = tw + 10;
          const ph = 15;
          const isBear = trendlineBreak.direction === 'bearish';
          const px = Math.max(4, Math.min(width - pw - 4, Number(bx) - pw / 2));
          const py = Math.max(4, Math.min(height - ph - 4, isBear ? Number(by) + 7 : Number(by) - ph - 7));
          ctx.fillStyle = darkMode ? 'rgba(14, 116, 144, 0.92)' : tlColor;
          ctx.beginPath();
          ctx.roundRect(px, py, pw, ph, 4);
          ctx.fill();
          ctx.fillStyle = '#FFFFFF';
          ctx.textAlign = 'center';
          ctx.textBaseline = 'middle';
          ctx.fillText(labelTxt, px + pw / 2, py + ph / 2 + 0.3);
          placedLabels.push({ x1: px, y1: py, x2: px + pw, y2: py + ph });
        }
        ctx.restore();
      }
    }
  }

  // 4. Wave Power Badges — positioned cleanly in open whitespace beside each pivot-to-pivot wave
  if (showWavePower && visibleWaveLegs.length > 0) {
    const mainFont = '700 9.5px "JetBrains Mono", monospace';
    for (const item of visibleWaveLegs) {
      const { leg, x1, y1, x2, y2, len } = item;
      const dx = x2 - x1;
      const dy = y2 - y1;
      const ux = dx / len;
      const uy = dy / len;
      const nx = -uy;
      const ny = ux;

      // Restrict anchor t along the wave segment to the visible viewport interior (staying clear of pivots)
      let tMin = 0.22;
      let tMax = 0.78;
      if (Math.abs(dx) > 1e-3) {
        const txA = (18 - x1) / dx;
        const txB = (width - 18 - x1) / dx;
        tMin = Math.max(tMin, Math.min(txA, txB));
        tMax = Math.min(tMax, Math.max(txA, txB));
      } else if (x1 < 18 || x1 > width - 18) {
        continue;
      }
      if (Math.abs(dy) > 1e-3) {
        const tyA = (18 - y1) / dy;
        const tyB = (height - 18 - y1) / dy;
        tMin = Math.max(tMin, Math.min(tyA, tyB));
        tMax = Math.min(tMax, Math.max(tyA, tyB));
      } else if (y1 < 18 || y1 > height - 18) {
        continue;
      }
      if (tMax < tMin) continue;

      const tMid = (tMin + tMax) / 2;

      // Measure candle wick excursion on both perpendicular sides near the wave midpoint
      // so the badge always sits cleanly on the clearer, open-whitespace side of the wave.
      let maxPosBulge = 0;
      let maxNegBulge = 0;
      const spanBars = Math.max(1, leg.endIndex - leg.startIndex);
      const sampleStep = Math.max(1, Math.floor(spanBars / 24));
      for (let k = leg.startIndex + 1; k < leg.endIndex; k += sampleStep) {
        const tBar = (k - leg.startIndex) / spanBars;
        if (Math.abs(tBar - tMid) > 0.34) continue;
        const bar = candles[k];
        if (!bar) continue;
        const cx = logicalToX(timeScale, k);
        const cyH = series.priceToCoordinate(bar.high);
        const cyL = series.priceToCoordinate(bar.low);
        if (cx === null || cyH === null || cyL === null) continue;
        const dH = (Number(cx) - x1) * nx + (Number(cyH) - y1) * ny;
        const dL = (Number(cx) - x1) * nx + (Number(cyL) - y1) * ny;
        if (dH > maxPosBulge) maxPosBulge = dH;
        if (dL > maxPosBulge) maxPosBulge = dL;
        if (-dH > maxNegBulge) maxNegBulge = -dH;
        if (-dL > maxNegBulge) maxNegBulge = -dL;
      }

      const primarySide = maxPosBulge <= maxNegBulge ? 1 : -1;
      const primaryBulge = primarySide === 1 ? maxPosBulge : maxNegBulge;
      const altBulge = primarySide === 1 ? maxNegBulge : maxPosBulge;
      const primaryOffset = Math.min(48, Math.max(22, primaryBulge + 15));
      const altOffset = Math.min(48, Math.max(22, altBulge + 15));

      const isBull = leg.direction === 'bullish';
      const tone = isBull ? '#089981' : '#F23645';
      const mainText = leg.power.toFixed(1);

      ctx.save();
      ctx.font = mainFont;
      const mainW = ctx.measureText(mainText).width;

      const padX = 5;
      const boxW = mainW + padX * 2;
      const boxH = 16;

      const buildCandidate = (t: number, side: number, offset: number) => {
        const ax = x1 + t * dx;
        const ay = y1 + t * dy;
        const rawCx = ax + nx * side * offset;
        const rawCy = ay + ny * side * offset;
        const bx = Math.max(6, Math.min(width - boxW - 6, rawCx - boxW / 2));
        const by = Math.max(6, Math.min(height - boxH - 6, rawCy - boxH / 2));
        const rect: LabelRect = {
          x1: bx - 2,
          y1: by - 2,
          x2: bx + boxW + 2,
          y2: by + boxH + 2,
        };
        return { ax, ay, bx, by, rect };
      };

      const candidates = [
        buildCandidate(tMid, primarySide, primaryOffset),
        buildCandidate(tMid, -primarySide, altOffset),
        buildCandidate(Math.min(tMax, tMid + 0.14), primarySide, primaryOffset),
        buildCandidate(Math.max(tMin, tMid - 0.14), primarySide, primaryOffset),
        buildCandidate(tMid, primarySide, Math.min(60, primaryOffset + 15)),
        buildCandidate(tMid, -primarySide, Math.min(60, altOffset + 15)),
      ];

      let chosen = candidates.find((c) => !placedLabels.some((p) => rectsOverlap(c.rect, p)));
      if (!chosen) {
        if (len < 68) {
          ctx.restore();
          continue;
        }
        chosen = candidates[0];
      }

      placedLabels.push(chosen.rect);

      // Subtle dotted pointer from wave spine anchor to nearest edge of the power badge
      const badgeCy = chosen.by + boxH / 2;
      const nearX = Math.max(chosen.bx, Math.min(chosen.bx + boxW, chosen.ax));
      const nearY = Math.max(chosen.by, Math.min(chosen.by + boxH, chosen.ay));
      const pointerDist = Math.hypot(nearX - chosen.ax, nearY - chosen.ay);
      if (pointerDist >= 5) {
        ctx.strokeStyle = hexToRgba(tone, darkMode ? 0.42 : 0.36);
        ctx.lineWidth = 0.85;
        ctx.setLineDash([2, 2]);
        ctx.beginPath();
        ctx.moveTo(chosen.ax, chosen.ay);
        ctx.lineTo(nearX, nearY);
        ctx.stroke();

        ctx.setLineDash([]);
        ctx.fillStyle = hexToRgba(tone, 0.58);
        ctx.beginPath();
        ctx.arc(chosen.ax, chosen.ay, 1.75, 0, Math.PI * 2);
        ctx.fill();
      }

      // Frosted compact badge (clean rectangular corners, zero pill bloat)
      ctx.setLineDash(leg.isLive ? [3, 2] : []);
      ctx.fillStyle = darkMode ? 'rgba(19, 23, 34, 0.90)' : 'rgba(255, 255, 255, 0.92)';
      ctx.strokeStyle = hexToRgba(tone, leg.isLive ? 0.52 : 0.46);
      ctx.lineWidth = 0.9;
      ctx.beginPath();
      ctx.roundRect(chosen.bx, chosen.by, boxW, boxH, 3);
      ctx.fill();
      ctx.stroke();

      // Single clean power number
      ctx.setLineDash([]);
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.font = mainFont;
      ctx.fillStyle = tone;
      ctx.globalAlpha = leg.isLive ? 0.88 : 1;
      ctx.fillText(mainText, chosen.bx + boxW / 2, badgeCy + 0.3);

      ctx.restore();
    }
  }
}

/**
 * Renders the automatic corrective trendline on the web chart canvas:
 * - Solid outer-edge segment from anchor1 through the latest confirmed touch
 * - Exact same slope continued forward as a dashed ray
 * - Distinct rings on all confirmed edge touches (2+ pivots; filled highlight on 3rd+ touch)
 * - Separate breakout marker ONLY when breakout is confirmed (decoupled from line drawing)
 */
export function renderCorrectiveTrendlineOverlay(
  ctx: CanvasRenderingContext2D,
  width: number,
  height: number,
  trendline: CorrectiveTrendline | null,
  showCorrectiveTrendline: boolean,
  timeScale: ITimeScaleApi<Time>,
  series: ISeriesApi<'Candlestick'>,
  darkMode: boolean
) {
  if (!showCorrectiveTrendline || !trendline) return;

  const rawX1 = logicalToX(timeScale, trendline.anchor1.index);
  const rawY1 = series.priceToCoordinate(trendline.anchor1.price);
  const rawX2 = logicalToX(timeScale, trendline.anchor2.index);
  const rawY2 = series.priceToCoordinate(trendline.anchor2.price);
  if (
    rawX1 === null ||
    rawY1 === null ||
    rawX2 === null ||
    rawY2 === null ||
    !Number.isFinite(rawX1) ||
    !Number.isFinite(rawY1) ||
    !Number.isFinite(rawX2) ||
    !Number.isFinite(rawY2)
  ) {
    return;
  }

  const x1 = Number(rawX1);
  const y1 = Number(rawY1);
  const x2 = Number(rawX2);
  const y2 = Number(rawY2);
  const dx = x2 - x1;
  if (Math.abs(dx) < 0.5) return;

  // Constant pixel slope matching the exact (anchor1 -> anchor2) line slope
  const slopePx = (y2 - y1) / dx;
  const yAtX = (x: number) => y1 + slopePx * (x - x1);

  const rawExtX = logicalToX(timeScale, trendline.extendedEndIndex);
  const rawTargetEndX =
    rawExtX !== null && Number.isFinite(rawExtX) ? Number(rawExtX) : width - 6;
  const endX = Math.min(width - 4, Math.max(x2 + 24, rawTargetEndX));
  if (endX <= 0 || x1 >= width + 24) return;

  // Last confirmed touch point along the line
  const lastTouch =
    trendline.touches.length > 0
      ? trendline.touches[trendline.touches.length - 1]
      : trendline.anchor2;
  const rawLastTouchX = logicalToX(timeScale, lastTouch.index);
  const solidEndX =
    rawLastTouchX !== null && Number.isFinite(rawLastTouchX)
      ? Math.max(x2, Number(rawLastTouchX))
      : x2;

  const isBearishCorrection = trendline.correctionDirection === 'bearish';
  const strokeColor = isBearishCorrection
    ? darkMode
      ? '#38BDF8'
      : '#0284C7'
    : darkMode
      ? '#FB7185'
      : '#E11D48';
  const haloBg = darkMode ? '#131722' : '#FFFFFF';
  const badgeBg = isBearishCorrection
    ? darkMode
      ? 'rgba(14, 165, 233, 0.16)'
      : 'rgba(224, 242, 254, 0.94)'
    : darkMode
      ? 'rgba(244, 63, 94, 0.16)'
      : 'rgba(255, 228, 230, 0.94)';
  const badgeText = isBearishCorrection
    ? darkMode
      ? '#7DD3FC'
      : '#0369A1'
    : darkMode
      ? '#FDA4AF'
      : '#BE123C';

  // Helper to clip any segment cleanly to canvas bounds without altering slope
  const clipToCanvas = (ax: number, bx: number): [number, number] | null => {
    const clampedA = Math.max(-12, ax);
    const clampedB = Math.min(width + 12, bx);
    if (clampedB <= clampedA) return null;
    const ya = yAtX(clampedA);
    const yb = yAtX(clampedB);
    if (Math.max(ya, yb) < -24 || Math.min(ya, yb) > height + 24) return null;
    return [clampedA, clampedB];
  };

  ctx.save();
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';

  // 1. Solid outer-edge segment from P0 (anchor1) through the latest confirmed touch
  const solidSeg = clipToCanvas(x1, Math.min(solidEndX, endX));
  if (solidSeg) {
    ctx.strokeStyle = strokeColor;
    ctx.lineWidth = trendline.hasThirdTouch ? 2.0 : 1.7;
    ctx.setLineDash([]);
    ctx.beginPath();
    ctx.moveTo(solidSeg[0], yAtX(solidSeg[0]));
    ctx.lineTo(solidSeg[1], yAtX(solidSeg[1]));
    ctx.stroke();
  }

  // 2. Exact same slope continued forward as a dashed ray projection
  if (endX > solidEndX + 2) {
    const extSeg = clipToCanvas(solidEndX, endX);
    if (extSeg) {
      ctx.strokeStyle = hexToRgba(strokeColor, darkMode ? 0.78 : 0.72);
      ctx.lineWidth = 1.4;
      ctx.setLineDash([6, 4]);
      ctx.beginPath();
      ctx.moveTo(extSeg[0], yAtX(extSeg[0]));
      ctx.lineTo(extSeg[1], yAtX(extSeg[1]));
      ctx.stroke();
    }
  }

  // 3. Pivot touch markers directly on the confirmed outer-edge touches
  ctx.setLineDash([]);
  trendline.touches.forEach((pt, idx) => {
    const tx = logicalToX(timeScale, pt.index);
    const ty = series.priceToCoordinate(pt.price);
    if (tx === null || ty === null || !Number.isFinite(tx) || !Number.isFinite(ty)) return;
    const px = Number(tx);
    const py = Number(ty);
    if (px < -8 || px > width + 8 || py < -8 || py > height + 8) return;

    const isThirdOrMore = idx >= 2;
    ctx.beginPath();
    ctx.arc(px, py, isThirdOrMore ? 4.0 : 3.4, 0, Math.PI * 2);
    ctx.fillStyle = isThirdOrMore ? strokeColor : haloBg;
    ctx.fill();
    ctx.strokeStyle = isThirdOrMore ? haloBg : strokeColor;
    ctx.lineWidth = 1.6;
    ctx.stroke();
  });

  // 4. Separate breakout confirmation marker (ONLY when confirmed; never modifies the drawn line)
  if (trendline.breakout) {
    const bxRaw = logicalToX(timeScale, trendline.breakout.index);
    const byRaw = series.priceToCoordinate(trendline.breakout.linePriceAtBreakout);
    if (bxRaw !== null && byRaw !== null && Number.isFinite(bxRaw) && Number.isFinite(byRaw)) {
      const bx = Number(bxRaw);
      const by = Number(byRaw);
      if (bx >= 4 && bx <= width - 4 && by >= 4 && by <= height - 4) {
        const brkColor = trendline.breakout.direction === 'bullish' ? '#089981' : '#F23645';
        const r = 4.6;
        ctx.beginPath();
        ctx.moveTo(bx, by - r);
        ctx.lineTo(bx + r, by);
        ctx.lineTo(bx, by + r);
        ctx.lineTo(bx - r, by);
        ctx.closePath();
        ctx.fillStyle = brkColor;
        ctx.fill();
        ctx.strokeStyle = haloBg;
        ctx.lineWidth = 1.3;
        ctx.stroke();
      }
    }
  }

  // 5. Compact label near the right tip of the projected line
  const labelAnchorX = Math.min(width - 10, Math.max(24, endX - 6));
  const labelAnchorY = yAtX(labelAnchorX);
  if (labelAnchorX >= 12 && labelAnchorX <= width - 8 && labelAnchorY >= 14 && labelAnchorY <= height - 14) {
    const tagParts = [
      `خط روند اصلاحی`,
      `${trendline.touchCount} برخورد`,
      ...(trendline.breakout ? ['شکست'] : []),
    ];
    const tagText = tagParts.join(' · ');
    ctx.font = '600 9.5px "Vazirmatn", "Plus Jakarta Sans", -apple-system, sans-serif';
    const tw = ctx.measureText(tagText).width;
    const bw = Math.ceil(tw + 12);
    const bh = 16;
    const bx = Math.max(6, Math.min(width - bw - 6, labelAnchorX - bw));
    const offsetY = isBearishCorrection ? -bh - 5 : 6;
    const by = Math.max(6, Math.min(height - bh - 6, labelAnchorY + offsetY));

    ctx.fillStyle = badgeBg;
    ctx.strokeStyle = hexToRgba(strokeColor, 0.72);
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.roundRect(bx, by, bw, bh, 3.5);
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = badgeText;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText(tagText, bx + bw / 2, by + bh / 2 + 0.5);
  }

  ctx.restore();
}

export function renderDrawingsOverlay(
  ctx: CanvasRenderingContext2D,
  width: number,
  height: number,
  drawings: ChartDrawing[],
  draft: ChartDrawing | null,
  selectedId: string | null,
  hoveredId: string | null,
  timeScale: ITimeScaleApi<Time>,
  series: ISeriesApi<'Candlestick'>,
  symbol: SymbolId,
  darkMode: boolean
) {
  const list = draft ? [...drawings, draft] : drawings;
  for (const d of list) {
    const isSelected = d.id === selectedId;
    const isHovered = d.id === hoveredId;
    const pts = d.points.map((p) => anchorToPixel(p, timeScale, series));
    if (pts.some((p) => p === null)) continue;
    const resolved = pts as PixelPoint[];
    if (resolved.length === 0) continue;

    ctx.save();
    ctx.strokeStyle = d.color;
    ctx.fillStyle = d.color;
    ctx.lineWidth = isHovered && !isSelected ? d.lineWidth + 0.75 : d.lineWidth;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';

    if (d.tool === 'trendline' && resolved.length >= 2) {
      const [p1, p2] = resolved;
      ctx.beginPath();
      ctx.moveTo(p1.x, p1.y);
      ctx.lineTo(p2.x, p2.y);
      ctx.stroke();

      if (isSelected || isHovered) {
        drawHandle(ctx, p1.x, p1.y, d.color, darkMode);
        drawHandle(ctx, p2.x, p2.y, d.color, darkMode);
      }
    } else if (d.tool === 'ray' && resolved.length >= 2) {
      const [p1, p2] = resolved;
      const dx = p2.x - p1.x;
      const dy = p2.y - p1.y;
      const len = Math.hypot(dx, dy);
      ctx.beginPath();
      ctx.moveTo(p1.x, p1.y);
      if (len > 0.5) {
        const scale = (Math.max(width, height) * 2.5) / len;
        ctx.lineTo(p1.x + dx * scale, p1.y + dy * scale);
      } else {
        ctx.lineTo(width, p1.y);
      }
      ctx.stroke();

      if (isSelected || isHovered) {
        drawHandle(ctx, p1.x, p1.y, d.color, darkMode);
        drawHandle(ctx, p2.x, p2.y, d.color, darkMode);
      }
    } else if (d.tool === 'arrow' && resolved.length >= 2) {
      const [p1, p2] = resolved;
      ctx.beginPath();
      ctx.moveTo(p1.x, p1.y);
      ctx.lineTo(p2.x, p2.y);
      ctx.stroke();

      const angle = Math.atan2(p2.y - p1.y, p2.x - p1.x);
      const headLen = Math.max(10, d.lineWidth * 4.2);
      ctx.beginPath();
      ctx.moveTo(p2.x, p2.y);
      ctx.lineTo(
        p2.x - headLen * Math.cos(angle - Math.PI / 6),
        p2.y - headLen * Math.sin(angle - Math.PI / 6)
      );
      ctx.lineTo(
        p2.x - headLen * Math.cos(angle + Math.PI / 6),
        p2.y - headLen * Math.sin(angle + Math.PI / 6)
      );
      ctx.closePath();
      ctx.fill();

      if (isSelected || isHovered) {
        drawHandle(ctx, p1.x, p1.y, d.color, darkMode);
        drawHandle(ctx, p2.x, p2.y, d.color, darkMode);
      }
    } else if (d.tool === 'hline') {
      const p1 = resolved[0];
      ctx.beginPath();
      ctx.moveTo(0, p1.y);
      ctx.lineTo(width, p1.y);
      ctx.stroke();

      // Price tag pill on right side of chart area
      const priceLabel = formatPrice(d.points[0].price, symbol);
      ctx.font = '600 10px "JetBrains Mono", monospace';
      const tw = ctx.measureText(priceLabel).width;
      const boxW = tw + 10;
      ctx.fillStyle = d.color;
      ctx.fillRect(width - boxW - 4, p1.y - 9, boxW, 18);
      ctx.fillStyle = '#FFFFFF';
      ctx.textAlign = 'left';
      ctx.textBaseline = 'middle';
      ctx.fillText(priceLabel, width - boxW + 1, p1.y);

      if (isSelected || isHovered) {
        drawHandle(ctx, p1.x, p1.y, d.color, darkMode);
      }
    } else if (d.tool === 'vline') {
      const p1 = resolved[0];
      ctx.beginPath();
      ctx.setLineDash([4, 4]);
      ctx.moveTo(p1.x, 0);
      ctx.lineTo(p1.x, height);
      ctx.stroke();
      ctx.setLineDash([]);

      if (isSelected || isHovered) {
        drawHandle(ctx, p1.x, p1.y, d.color, darkMode);
      }
    } else if (d.tool === 'rect' && resolved.length >= 2) {
      const [p1, p2] = resolved;
      const x = Math.min(p1.x, p2.x);
      const y = Math.min(p1.y, p2.y);
      const w = Math.abs(p2.x - p1.x);
      const h = Math.abs(p2.y - p1.y);

      ctx.fillStyle = hexToRgba(d.color, 0.14);
      ctx.fillRect(x, y, w, h);
      ctx.strokeRect(x, y, w, h);

      if (isSelected || isHovered) {
        drawHandle(ctx, p1.x, p1.y, d.color, darkMode);
        drawHandle(ctx, p2.x, p2.y, d.color, darkMode);
      }
    } else if (d.tool === 'fib' && resolved.length >= 2) {
      const [p1, p2] = resolved;
      const anchor1 = d.points[0];
      const anchor2 = d.points[1];
      const leftX = Math.min(p1.x, p2.x);
      const rightX = Math.max(p1.x, p2.x, leftX + 120);

      // Diagonal dashed guide from P1 to P2
      ctx.save();
      ctx.setLineDash([4, 4]);
      ctx.strokeStyle = darkMode ? 'rgba(203, 213, 225, 0.5)' : 'rgba(71, 85, 105, 0.5)';
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.moveTo(p1.x, p1.y);
      ctx.lineTo(p2.x, p2.y);
      ctx.stroke();
      ctx.restore();

      const levelPoints: Array<{ ratio: number; price: number; y: number; color: string; band: string }> = [];
      for (const lvl of FIB_LEVELS) {
        // ratio 0 = end point P2, ratio 1 = start point P1 (TradingView standard retracement)
        const price = anchor2.price + (anchor1.price - anchor2.price) * lvl.ratio;
        const y = series.priceToCoordinate(price);
        if (y !== null && Number.isFinite(y)) {
          levelPoints.push({ ratio: lvl.ratio, price, y, color: lvl.color, band: lvl.band });
        }
      }

      // Shaded bands between adjacent levels
      for (let i = 0; i < levelPoints.length - 1; i++) {
        const cur = levelPoints[i];
        const nxt = levelPoints[i + 1];
        const top = Math.min(cur.y, nxt.y);
        const bandH = Math.abs(nxt.y - cur.y);
        ctx.fillStyle = cur.band;
        ctx.fillRect(leftX, top, rightX - leftX, bandH);
      }

      // Horizontal level lines + crisp labels
      ctx.font = '500 10.5px "JetBrains Mono", monospace';
      ctx.textBaseline = 'bottom';
      ctx.textAlign = 'left';
      for (const lp of levelPoints) {
        ctx.strokeStyle = lp.color;
        ctx.lineWidth = lp.ratio === 0.5 || lp.ratio === 0.618 ? 1.5 : 1;
        ctx.beginPath();
        ctx.moveTo(leftX, lp.y);
        ctx.lineTo(rightX, lp.y);
        ctx.stroke();

        const txt = `${lp.ratio} (${formatPrice(lp.price, symbol)})`;
        ctx.fillStyle = lp.color;
        ctx.fillText(txt, leftX + 4, lp.y - 2);
      }

      if (isSelected || isHovered) {
        drawHandle(ctx, p1.x, p1.y, d.color, darkMode);
        drawHandle(ctx, p2.x, p2.y, d.color, darkMode);
      }
    } else if (d.tool === 'brush' || d.tool === 'highlighter') {
      const isHighlighter = d.tool === 'highlighter';
      const baseWidth = isHighlighter ? Math.max(10, d.lineWidth) : d.lineWidth;

      // Light 2-pass weighted spatial smoothing (endpoints pinned) eliminates mouse-DPI jitter
      // while preserving crisp handwriting, arrows, circles, and checkmarks.
      let pts = resolved;
      if (pts.length >= 4) {
        let cur = pts;
        for (let pass = 0; pass < 2; pass++) {
          const next: PixelPoint[] = [cur[0]];
          for (let i = 1; i < cur.length - 1; i++) {
            next.push({
              x: cur[i - 1].x * 0.22 + cur[i].x * 0.56 + cur[i + 1].x * 0.22,
              y: cur[i - 1].y * 0.22 + cur[i].y * 0.56 + cur[i + 1].y * 0.22,
            });
          }
          next.push(cur[cur.length - 1]);
          cur = next;
        }
        pts = cur;
      }

      ctx.lineCap = 'round';
      ctx.lineJoin = 'round';
      const buildFreehandPath = () => {
        ctx.beginPath();
        if (pts.length === 1) {
          ctx.arc(pts[0].x, pts[0].y, baseWidth / 2, 0, Math.PI * 2);
        } else if (pts.length === 2) {
          ctx.moveTo(pts[0].x, pts[0].y);
          ctx.lineTo(pts[1].x, pts[1].y);
        } else {
          ctx.moveTo(pts[0].x, pts[0].y);
          for (let i = 1; i < pts.length - 1; i++) {
            const midX = (pts[i].x + pts[i + 1].x) / 2;
            const midY = (pts[i].y + pts[i + 1].y) / 2;
            ctx.quadraticCurveTo(pts[i].x, pts[i].y, midX, midY);
          }
          const last = pts[pts.length - 1];
          ctx.lineTo(last.x, last.y);
        }
      };

      // Subtle selection halo (no start/end endpoint handles — exact TradingView Brush/Highlighter behavior)
      if (isSelected) {
        ctx.save();
        ctx.globalAlpha = 0.22;
        ctx.strokeStyle = d.color;
        ctx.fillStyle = d.color;
        ctx.lineWidth = baseWidth + 5;
        buildFreehandPath();
        if (resolved.length === 1) {
          ctx.beginPath();
          ctx.arc(resolved[0].x, resolved[0].y, baseWidth / 2 + 2.5, 0, Math.PI * 2);
          ctx.fill();
        } else {
          ctx.stroke();
        }
        ctx.restore();
      }

      ctx.globalAlpha = isHighlighter ? 0.34 : 1;
      ctx.lineWidth = isHovered && !isSelected ? baseWidth + 0.75 : baseWidth;
      buildFreehandPath();
      if (resolved.length === 1) {
        ctx.fill();
      } else {
        ctx.stroke();
      }
    } else if (d.tool === 'text') {
      const p1 = resolved[0];
      const text = d.text?.trim() || 'Note';
      ctx.font = '600 12px "Plus Jakarta Sans", sans-serif';
      const padX = 8;
      const boxH = 24;
      const boxW = ctx.measureText(text).width + padX * 2;
      const rx = p1.x;
      const ry = p1.y - boxH / 2;

      ctx.fillStyle = darkMode ? 'rgba(15, 23, 42, 0.88)' : 'rgba(255, 255, 255, 0.92)';
      ctx.strokeStyle = isSelected ? d.color : darkMode ? 'rgba(148, 163, 184, 0.45)' : 'rgba(148, 163, 184, 0.6)';
      ctx.lineWidth = isSelected ? 1.5 : 1;
      ctx.beginPath();
      ctx.roundRect(rx, ry, boxW, boxH, 4);
      ctx.fill();
      ctx.stroke();

      ctx.fillStyle = d.color;
      ctx.textAlign = 'left';
      ctx.textBaseline = 'middle';
      ctx.fillText(text, rx + padX, p1.y);
    } else if (d.tool === 'measure' && resolved.length >= 2) {
      const [p1, p2] = resolved;
      const a1 = d.points[0];
      const a2 = d.points[1];
      const diff = a2.price - a1.price;
      const pct = a1.price !== 0 ? (diff / a1.price) * 100 : 0;
      const bars = Math.round(Math.abs(a2.logical - a1.logical));
      const isUp = diff >= 0;
      const tone = isUp ? '#089981' : '#F23645';

      const x = Math.min(p1.x, p2.x);
      const y = Math.min(p1.y, p2.y);
      const w = Math.abs(p2.x - p1.x);
      const h = Math.abs(p2.y - p1.y);

      ctx.fillStyle = hexToRgba(tone, 0.14);
      ctx.fillRect(x, y, w, h);
      ctx.strokeStyle = tone;
      ctx.lineWidth = 1;
      ctx.strokeRect(x, y, w, h);

      // Center cross arrows
      const midX = x + w / 2;
      const midY = y + h / 2;
      ctx.beginPath();
      ctx.moveTo(x, midY);
      ctx.lineTo(x + w, midY);
      ctx.moveTo(midX, y);
      ctx.lineTo(midX, y + h);
      ctx.stroke();

      // Summary info pill
      const sign = diff >= 0 ? '+' : '';
      const summary = `${sign}${formatPrice(diff, symbol)} (${sign}${pct.toFixed(2)}%) · ${bars} bars`;
      ctx.font = '600 10.5px "JetBrains Mono", monospace';
      const sw = ctx.measureText(summary).width + 14;
      const sy = isUp ? y - 24 : y + h + 6;
      const sx = Math.max(4, Math.min(width - sw - 4, midX - sw / 2));
      ctx.fillStyle = tone;
      ctx.beginPath();
      ctx.roundRect(sx, sy, sw, 20, 4);
      ctx.fill();
      ctx.fillStyle = '#FFFFFF';
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText(summary, sx + sw / 2, sy + 10);

      if (isSelected || isHovered) {
        drawHandle(ctx, p1.x, p1.y, tone, darkMode);
        drawHandle(ctx, p2.x, p2.y, tone, darkMode);
      }
    }

    ctx.restore();
  }
}
