import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  CandlestickSeries,
  ColorType,
  createChart,
  createSeriesMarkers,
  CrosshairMode,
  HistogramSeries,
  IChartApi,
  IPriceLine,
  ISeriesApi,
  ISeriesMarkersPluginApi,
  LineStyle,
  PriceScaleMode,
  SeriesMarker,
  TickMarkType,
  Time,
  UTCTimestamp,
} from 'lightweight-charts';
import {
  Edit3,
  Maximize2,
  PanelTopClose,
  PanelTopOpen,
  RotateCcw,
  Trash2,
  ZoomIn,
  ZoomOut,
} from 'lucide-react';
import {
  Candle,
  CycleFrame,
  HtfLevel,
  OteZone,
  OverlayVisibility,
  PendingChochTarget,
  ProjectedPivotOverlay,
  StructureAnalysisResult,
  StructureBreak,
  SymbolId,
  TimeframeId,
  WaveLegPower,
} from '../types/market';
import {
  ChartAnchor,
  ChartDrawing,
  DRAWING_COLORS,
  DrawingTool,
} from '../types/drawings';
import {
  hitTestDrawings,
  logicalToX,
  pixelToAnchor,
  renderCorrectiveTrendlineOverlay,
  renderDrawingsOverlay,
  renderStructureOverlay,
} from '../engine/chartDrawings';
import {
  computeCorrectiveTrendline,
  type CorrectiveTrendline,
} from '../engine/correctiveTrendline';
import { DrawingToolbar } from './DrawingToolbar';
import { CHOCH_TF_LABELS, formatPrice } from '../engine/marketStructure';
import { AnalysisTrendlineBreak, detectPullbackTrendlineBreak } from '../engine/signalAnalysis';
import { getSymbolInfo } from '../engine/symbolCatalog';
import {
  formatAxisPrice,
  formatAxisTickmarksBatch,
  formatReadableTimeTick,
  NicePriceAxisPrimitive,
} from '../engine/chartAxis';

interface CandlestickChartProps {
  symbol: SymbolId;
  timeframe: TimeframeId;
  lowerTimeframe?: TimeframeId | null;
  lowerTimeframes?: TimeframeId[];
  analysis: StructureAnalysisResult;
  overlayBreaks: StructureBreak[];
  overlayPendingTargets: PendingChochTarget[];
  overlayPivots: ProjectedPivotOverlay[];
  htfLevels: HtfLevel[];
  overlays: OverlayVisibility;
  darkMode: boolean;
  focusedBreakId: string | null;
  onSelectBreak?: (brk: StructureBreak) => void;
  onResetToLive?: () => void | Promise<void>;
  isRefreshingLive?: boolean;
  isFocusMode?: boolean;
  onToggleFocusMode?: () => void;
}

function formatVolume(vol: number): string {
  if (vol >= 1_000_000) return `${(vol / 1_000_000).toFixed(2)}M`;
  if (vol >= 1_000) return `${(vol / 1_000).toFixed(1)}K`;
  return String(Math.round(vol));
}

/**
 * Smart Signal-Aware Auto-Framing (v49):
 * Automatically zooms IN or OUT when loading/selecting any coin or signal so the viewport
 * cleanly shows:
 *   1) Active OTE signal(s) + live price with comfortable right breathing space
 *   2) The signal's structural launch origin (startIndex) & broken BOS/CHoCH pivot (cause)
 *   3) At least 2 prior structural legs before that origin/cause for full market context.
 */
function computeSmartVisibleRange(analysis: StructureAnalysisResult): {
  from: number;
  to: number;
  rightOffset: number;
} {
  const n = analysis.candles.length;
  if (n <= 0) return { from: 0, to: 120, rightOffset: 10 };
  const lastIdx = n - 1;
  const latest = analysis.candles[lastIdx];

  // 1. Identify the signal's origin & structural cause (broken pivot) index
  let causeIdx: number | null = null;
  const oteZones = analysis.oteZones;

  if (oteZones.length > 0) {
    // Prefer zones that live price is currently inside/touching, plus any parent major OTE within reasonable range
    const liveTouched = oteZones.filter((z) => {
      const lo = Math.min(z.fib618, z.fib786);
      const hi = Math.max(z.fib618, z.fib786);
      return latest.low <= hi && latest.high >= lo;
    });
    const majorZone = oteZones.find((z) => z.scope === 'major') ?? null;

    const focusZones: OteZone[] = liveTouched.length > 0 ? [...liveTouched] : [...oteZones];
    if (
      majorZone &&
      !focusZones.includes(majorZone) &&
      lastIdx - majorZone.startIndex <= 260
    ) {
      focusZones.push(majorZone);
    }

    let earliestAnchor = lastIdx;
    for (const z of focusZones) {
      const brk = analysis.breaks.find((b) => b.id === z.breakId);
      const brkAnchor =
        brk && lastIdx - brk.pivotIndex <= 320 ? brk.pivotIndex : z.startIndex;
      const zoneAnchor = Math.min(z.startIndex, brkAnchor);
      if (zoneAnchor < earliestAnchor) earliestAnchor = zoneAnchor;
    }
    causeIdx = earliestAnchor;
  } else {
    const confirmed = analysis.breaks.filter((b) => b.bodyConfirmed && !b.isLowerTfOverlay);
    const lastBrk = confirmed.length > 0 ? confirmed[confirmed.length - 1] : null;
    if (lastBrk) {
      causeIdx = Math.min(lastBrk.pivotIndex, lastBrk.breakIndex);
    }
  }

  // Fallback when no breaks/OTE exist
  if (causeIdx === null || causeIdx >= lastIdx) {
    const fallbackBars = Math.min(n, 130);
    return {
      from: Math.max(0, n - fallbackBars),
      to: n + 12,
      rightOffset: 10,
    };
  }

  // 2. Keep tight context (1 prior structural leg within budget) so signal candles stay large and clear
  const signalSpan = Math.max(12, lastIdx - causeIdx);
  const autoContextBudget = Math.max(22, Math.min(140, Math.round(signalSpan * 0.45)));
  const maxWindowFromCause = signalSpan + autoContextBudget;

  const majorPivotsBefore = analysis.pivots.filter(
    (p) => (p.tier ?? 'major') === 'major' && p.index < causeIdx! - 1
  );
  const allPivotsBefore = analysis.pivots.filter((p) => p.index < causeIdx! - 1);

  const oneMajorBack =
    majorPivotsBefore.length >= 1 ? majorPivotsBefore[majorPivotsBefore.length - 1].index : null;
  const twoAllBack =
    allPivotsBefore.length >= 2
      ? allPivotsBefore[allPivotsBefore.length - 2].index
      : allPivotsBefore.length === 1
        ? allPivotsBefore[0].index
        : null;

  let contextIdx: number | null = null;
  if (oneMajorBack !== null && lastIdx - oneMajorBack <= maxWindowFromCause) {
    contextIdx = oneMajorBack;
  } else if (twoAllBack !== null && lastIdx - twoAllBack <= maxWindowFromCause) {
    contextIdx = twoAllBack;
  }
  if (contextIdx === null) {
    contextIdx = Math.max(0, causeIdx - Math.min(48, Math.max(10, Math.round(signalSpan * 0.30))));
  }

  // 3. Add crisp left & right breathing space and enforce readable min/max zoom bounds
  const rawSpan = Math.max(12, lastIdx - contextIdx);
  const minReadableSpan = 48;
  const maxReadableSpan = Math.max(180, Math.min(420, lastIdx - causeIdx + 36));
  const clampedSpan = Math.max(minReadableSpan, Math.min(maxReadableSpan, rawSpan));

  const leftPad = Math.max(6, Math.min(22, Math.round(clampedSpan * 0.08)));
  const rightPad = Math.max(10, Math.min(26, Math.round(clampedSpan * 0.11)));

  let from = contextIdx - leftPad;
  // If rawSpan was narrower than minReadableSpan, expand slightly leftward so we zoom IN cleanly
  if (lastIdx - from < minReadableSpan) {
    from = lastIdx - minReadableSpan;
  }
  from = Math.max(0, Math.min(from, Math.max(0, causeIdx - 6)));
  const to = lastIdx + rightPad;

  return {
    from,
    to,
    rightOffset: Math.max(8, Math.min(20, Math.round(rightPad * 0.85))),
  };
}

export const CandlestickChart: React.FC<CandlestickChartProps> = ({
  symbol,
  timeframe,
  lowerTimeframe = null,
  lowerTimeframes,
  analysis,
  overlayBreaks,
  overlayPendingTargets,
  overlayPivots,
  htfLevels,
  overlays,
  darkMode,
  focusedBreakId,
  onResetToLive,
  isRefreshingLive = false,
  isFocusMode = false,
  onToggleFocusMode,
}) => {
  const containerRef = useRef<HTMLDivElement>(null);
  const stageRef = useRef<HTMLDivElement>(null);
  const overlayCanvasRef = useRef<HTMLCanvasElement>(null);
  const chartRef = useRef<IChartApi | null>(null);
  const candleSeriesRef = useRef<ISeriesApi<'Candlestick'> | null>(null);
  const volumeSeriesRef = useRef<ISeriesApi<'Histogram'> | null>(null);
  const markersPluginRef = useRef<ISeriesMarkersPluginApi<Time> | null>(null);
  const htfPriceLinesRef = useRef<IPriceLine[]>([]);
  const chochTriggerLineRef = useRef<IPriceLine | null>(null);
  const candleMapRef = useRef<Map<number, Candle>>(new Map());
  const prevDatasetKeyRef = useRef<string>('');
  const prevViewKeyRef = useRef<string>('');
  const paneSizeRef = useRef<{ width: number; height: number }>({ width: 900, height: 500 });

  const candles = analysis.candles;
  const latestCandle = candles[candles.length - 1] ?? null;
  const [hoveredCandle, setHoveredCandle] = useState<Candle | null>(latestCandle);
  const hoveredCandleTimeRef = useRef<number | null>(latestCandle?.time ?? null);
  const [isAwayFromLive, setIsAwayFromLive] = useState(false);
  const [isRefreshing, setIsRefreshing] = useState(false);
  const [isLogScale, setIsLogScale] = useState(false);
  const isLogScaleRef = useRef<boolean>(false);
  const priceAxisPrimitiveRef = useRef<NicePriceAxisPrimitive | null>(null);
  const activePriceStepRef = useRef<number | undefined>(undefined);
  const lastSyncViewportKeyRef = useRef<string>('');
  const isAwayFromLiveRef = useRef<boolean>(false);

  // Interactive TradingView-style Drawing State
  const storageKey = `structura_drawings_v1_${symbol}_${timeframe}`;
  const [activeTool, setActiveTool] = useState<DrawingTool>('cursor');
  const [activeColor, setActiveColor] = useState<string>('#2962FF');
  const [lineWidth, setLineWidth] = useState<number>(2);
  const [magnetSnap, setMagnetSnap] = useState<boolean>(true);
  const [keepDrawingMode, setKeepDrawingMode] = useState<boolean>(false);

  const [drawings, setDrawings] = useState<ChartDrawing[]>([]);
  const [undoStack, setUndoStack] = useState<ChartDrawing[][]>([]);
  const [draftDrawing, setDraftDrawing] = useState<ChartDrawing | null>(null);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [hoveredId, setHoveredId] = useState<string | null>(null);
  const [cursorStyle, setCursorStyle] = useState<string>('crosshair');
  const [paneDims, setPaneDims] = useState<{ width: number; height: number }>({
    width: 900,
    height: 500,
  });
  const [textEditor, setTextEditor] = useState<{
    anchor: ChartAnchor;
    x: number;
    y: number;
    value: string;
    editingId?: string;
  } | null>(null);

  const correctiveTrendline = useMemo<CorrectiveTrendline | null>(
    () => computeCorrectiveTrendline(candles, analysis),
    [candles, analysis]
  );

  // Refs synced for 60fps overlay redraws inside Lightweight Charts callbacks
  const drawingsRef = useRef<ChartDrawing[]>(drawings);
  const draftRef = useRef<ChartDrawing | null>(draftDrawing);
  const selectedIdRef = useRef<string | null>(selectedId);
  const hoveredIdRef = useRef<string | null>(hoveredId);
  const darkModeRef = useRef<boolean>(darkMode);
  const symbolRef = useRef<SymbolId>(symbol);
  const timeframeRef = useRef<TimeframeId>(timeframe);
  const candlesRef = useRef<Candle[]>(candles);
  const breaksRef = useRef<StructureBreak[]>(overlayBreaks);
  const pendingTargetsRef = useRef<PendingChochTarget[]>(overlayPendingTargets);
  const cyclesRef = useRef<CycleFrame[]>(analysis.cycles);
  const overlayPivotsRef = useRef<ProjectedPivotOverlay[]>(overlayPivots);
  const waveLegsRef = useRef<WaveLegPower[]>(analysis.waveLegs);
  const oteZonesRef = useRef<OteZone[]>(analysis.oteZones);
  const activeTrendlineBreak = React.useMemo<AnalysisTrendlineBreak | null>(() => {
    if (candles.length < 12) return null;
    const latest = candles[candles.length - 1];
    const zones = analysis.oteZones;
    const targetZone =
      zones.find((z) => {
        const lo = Math.min(z.fib618, z.fib786);
        const hi = Math.max(z.fib618, z.fib786);
        return latest.low <= hi && latest.high >= lo;
      }) ?? zones[0];
    if (targetZone) {
      return detectPullbackTrendlineBreak({
        candles,
        direction: targetZone.direction,
        originIndex: targetZone.startIndex,
        extremeIndex: targetZone.endIndex,
        originPrice: targetZone.startPrice,
        extremePrice: targetZone.endPrice,
      });
    }
    const confirmed = analysis.breaks.filter((b) => b.bodyConfirmed && !b.isLowerTfOverlay);
    const lastBrk = confirmed.length > 0 ? confirmed[confirmed.length - 1] : null;
    if (!lastBrk) return null;
    const isBull = lastBrk.direction === 'bullish';
    const startIdx = Math.max(0, lastBrk.pivotIndex - 12);
    let bestExtIdx = lastBrk.breakIndex;
    let bestExtPrice = isBull ? candles[bestExtIdx].high : candles[bestExtIdx].low;
    for (let i = lastBrk.breakIndex; i < candles.length - 3; i++) {
      if (isBull && candles[i].high > bestExtPrice) {
        bestExtPrice = candles[i].high;
        bestExtIdx = i;
      } else if (!isBull && candles[i].low < bestExtPrice) {
        bestExtPrice = candles[i].low;
        bestExtIdx = i;
      }
    }
    return detectPullbackTrendlineBreak({
      candles,
      direction: lastBrk.direction,
      originIndex: startIdx,
      extremeIndex: bestExtIdx,
      originPrice: isBull ? candles[startIdx].low : candles[startIdx].high,
      extremePrice: bestExtPrice,
    });
  }, [candles, analysis.oteZones, analysis.breaks]);
  const trendlineBreakRef = useRef<AnalysisTrendlineBreak | null>(activeTrendlineBreak);
  const correctiveTrendlineRef = useRef<CorrectiveTrendline | null>(correctiveTrendline);
  const lastCandleIdxRef = useRef<number>(candles.length - 1);
  const showBreaksRef = useRef<boolean>(overlays.breaks);
  const showSwingsRef = useRef<boolean>(overlays.swings);
  const showSweepsRef = useRef<boolean>(overlays.liquiditySweeps);
  const showCyclesRef = useRef<boolean>(overlays.cycleFrames);
  const showWavePowerRef = useRef<boolean>(overlays.wavePower);
  const showOteBosRef = useRef<boolean>(overlays.oteBos);
  const showOteChochRef = useRef<boolean>(overlays.oteChoch);
  const showCorrectiveTrendlineRef = useRef<boolean>(overlays.correctiveTrendline ?? true);
  const focusedBreakIdRef = useRef<string | null>(focusedBreakId);
  const dragCreateStartPxRef = useRef<{ x: number; y: number } | null>(null);
  const lastBrushPxRef = useRef<{ x: number; y: number } | null>(null);
  const editDragRef = useRef<{
    drawingId: string;
    handleIndex: number | null;
    startAnchor: ChartAnchor;
    origPoints: ChartAnchor[];
  } | null>(null);
  const rafIdRef = useRef<number | null>(null);
  const axisSyncRafRef = useRef<number | null>(null);
  const settleRafRef = useRef<number | null>(null);
  const isContinuousSyncActiveRef = useRef<boolean>(false);

  drawingsRef.current = drawings;
  draftRef.current = draftDrawing;
  selectedIdRef.current = selectedId;
  hoveredIdRef.current = hoveredId;
  darkModeRef.current = darkMode;
  symbolRef.current = symbol;
  timeframeRef.current = timeframe;
  candlesRef.current = candles;
  breaksRef.current = overlayBreaks;
  pendingTargetsRef.current = overlayPendingTargets;
  cyclesRef.current = analysis.cycles;
  overlayPivotsRef.current = overlayPivots;
  waveLegsRef.current = analysis.waveLegs;
  oteZonesRef.current = analysis.oteZones;
  trendlineBreakRef.current = activeTrendlineBreak;
  correctiveTrendlineRef.current = correctiveTrendline;
  lastCandleIdxRef.current = candles.length - 1;
  showBreaksRef.current = overlays.breaks;
  showSwingsRef.current = overlays.swings;
  showSweepsRef.current = overlays.liquiditySweeps;
  showCyclesRef.current = overlays.cycleFrames;
  showWavePowerRef.current = overlays.wavePower;
  showOteBosRef.current = overlays.oteBos;
  showOteChochRef.current = overlays.oteChoch;
  showCorrectiveTrendlineRef.current = overlays.correctiveTrendline ?? true;
  focusedBreakIdRef.current = focusedBreakId;
  isLogScaleRef.current = isLogScale;

  // Load persisted drawings per symbol + timeframe
  useEffect(() => {
    try {
      const raw = localStorage.getItem(storageKey);
      if (raw) {
        const parsed = JSON.parse(raw);
        setDrawings(Array.isArray(parsed) ? parsed : []);
      } else {
        setDrawings([]);
      }
    } catch {
      setDrawings([]);
    }
    setUndoStack([]);
    setDraftDrawing(null);
    setSelectedId(null);
    setHoveredId(null);
    setTextEditor(null);
  }, [storageKey]);

  // Persist drawings whenever modified
  useEffect(() => {
    try {
      localStorage.setItem(storageKey, JSON.stringify(drawings));
    } catch {
      // Ignore storage quota errors
    }
  }, [drawings, storageKey]);

  const drawNow = useCallback(() => {
    const canvas = overlayCanvasRef.current;
    const chart = chartRef.current;
    const series = candleSeriesRef.current;
    if (!canvas || !chart || !series) return;

    const ps = chart.paneSize();
    const w = Math.max(1, Math.floor(ps.width));
    const h = Math.max(1, Math.floor(ps.height));
    if (paneSizeRef.current.width !== w || paneSizeRef.current.height !== h) {
      paneSizeRef.current = { width: w, height: h };
      setPaneDims({ width: w, height: h });
    }

    const dpr = window.devicePixelRatio || 1;
    const targetW = Math.floor(w * dpr);
    const targetH = Math.floor(h * dpr);
    if (canvas.width !== targetW || canvas.height !== targetH) {
      canvas.width = targetW;
      canvas.height = targetH;
    }

    const ctx = canvas.getContext('2d');
    if (!ctx) return;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    renderStructureOverlay(
      ctx,
      w,
      h,
      candlesRef.current,
      breaksRef.current,
      pendingTargetsRef.current,
      cyclesRef.current,
      overlayPivotsRef.current,
      waveLegsRef.current,
      oteZonesRef.current,
      lastCandleIdxRef.current,
      showBreaksRef.current,
      showSwingsRef.current,
      showSweepsRef.current,
      showCyclesRef.current,
      showWavePowerRef.current,
      showOteBosRef.current,
      showOteChochRef.current,
      focusedBreakIdRef.current,
      chart.timeScale(),
      series,
      darkModeRef.current,
      timeframeRef.current === '4h' ||
        timeframeRef.current === '1d' ||
        timeframeRef.current === '1w' ||
        timeframeRef.current === '1M',
      showCorrectiveTrendlineRef.current && !correctiveTrendlineRef.current ? trendlineBreakRef.current : null
    );

    renderCorrectiveTrendlineOverlay(
      ctx,
      w,
      h,
      correctiveTrendlineRef.current,
      showCorrectiveTrendlineRef.current,
      chart.timeScale(),
      series,
      darkModeRef.current
    );

    renderDrawingsOverlay(
      ctx,
      w,
      h,
      drawingsRef.current,
      draftRef.current,
      selectedIdRef.current,
      hoveredIdRef.current,
      chart.timeScale(),
      series,
      symbolRef.current,
      darkModeRef.current
    );
  }, []);

  const scheduleRedraw = useCallback(() => {
    if (rafIdRef.current !== null) return;
    rafIdRef.current = window.requestAnimationFrame(() => {
      rafIdRef.current = null;
      drawNow();
    });
  }, [drawNow]);

  const scheduleSettleRedraw = useCallback(
    (frames = 4) => {
      if (settleRafRef.current !== null) {
        cancelAnimationFrame(settleRafRef.current);
        settleRafRef.current = null;
      }
      let remaining = frames;
      const step = () => {
        drawNow();
        remaining -= 1;
        if (remaining > 0) {
          settleRafRef.current = window.requestAnimationFrame(step);
        } else {
          settleRafRef.current = null;
        }
      };
      settleRafRef.current = window.requestAnimationFrame(step);
    },
    [drawNow]
  );

  const stopContinuousOverlaySync = useCallback(() => {
    isContinuousSyncActiveRef.current = false;
    if (axisSyncRafRef.current !== null) {
      cancelAnimationFrame(axisSyncRafRef.current);
      axisSyncRafRef.current = null;
    }
    scheduleSettleRedraw(4);
  }, [scheduleSettleRedraw]);

  const startContinuousOverlaySync = useCallback(() => {
    if (settleRafRef.current !== null) {
      cancelAnimationFrame(settleRafRef.current);
      settleRafRef.current = null;
    }
    if (isContinuousSyncActiveRef.current) return;
    isContinuousSyncActiveRef.current = true;
    lastSyncViewportKeyRef.current = '';

    const tick = () => {
      if (!isContinuousSyncActiveRef.current) {
        axisSyncRafRef.current = null;
        return;
      }
      const chart = chartRef.current;
      const series = candleSeriesRef.current;
      if (chart && series) {
        const range = chart.timeScale().getVisibleLogicalRange();
        const ps = chart.paneSize();
        const topP = series.coordinateToPrice(0);
        const botP = series.coordinateToPrice(Math.max(1, ps.height - 1));
        const vpKey = `${range ? `${range.from.toFixed(2)}:${range.to.toFixed(2)}` : ''}|${topP ?? ''}|${botP ?? ''}|${Math.floor(ps.width)}x${Math.floor(ps.height)}`;
        if (vpKey !== lastSyncViewportKeyRef.current) {
          lastSyncViewportKeyRef.current = vpKey;
          drawNow();
        }
      }
      axisSyncRafRef.current = window.requestAnimationFrame(tick);
    };
    axisSyncRafRef.current = window.requestAnimationFrame(tick);

    const handleGlobalEnd = () => {
      window.removeEventListener('pointerup', handleGlobalEnd);
      window.removeEventListener('pointercancel', handleGlobalEnd);
      window.removeEventListener('touchend', handleGlobalEnd);
      window.removeEventListener('touchcancel', handleGlobalEnd);
      stopContinuousOverlaySync();
    };
    window.addEventListener('pointerup', handleGlobalEnd, { passive: true });
    window.addEventListener('pointercancel', handleGlobalEnd, { passive: true });
    window.addEventListener('touchend', handleGlobalEnd, { passive: true });
    window.addEventListener('touchcancel', handleGlobalEnd, { passive: true });
  }, [drawNow, stopContinuousOverlaySync]);

  useEffect(() => {
    scheduleRedraw();
  }, [
    drawings,
    draftDrawing,
    selectedId,
    hoveredId,
    darkMode,
    symbol,
    candles,
    overlayBreaks,
    overlayPendingTargets,
    overlayPivots,
    analysis.cycles,
    analysis.waveLegs,
    analysis.oteZones,
    correctiveTrendline,
    overlays.breaks,
    overlays.swings,
    overlays.liquiditySweeps,
    overlays.cycleFrames,
    overlays.wavePower,
    overlays.oteBos,
    overlays.oteChoch,
    overlays.correctiveTrendline,
    focusedBreakId,
    scheduleRedraw,
  ]);

  const pushUndo = useCallback((snapshot: ChartDrawing[]) => {
    setUndoStack((prev) => [...prev.slice(-29), snapshot]);
  }, []);

  const handleUndo = useCallback(() => {
    setUndoStack((prev) => {
      if (prev.length === 0) return prev;
      const last = prev[prev.length - 1];
      setDrawings(last);
      setSelectedId(null);
      return prev.slice(0, -1);
    });
  }, []);

  const handleDeleteSelected = useCallback(() => {
    if (!selectedId) return;
    pushUndo(drawings);
    setDrawings((prev) => prev.filter((d) => d.id !== selectedId));
    setSelectedId(null);
  }, [selectedId, drawings, pushUndo]);

  const handleClearAll = useCallback(() => {
    if (drawings.length === 0) return;
    pushUndo(drawings);
    setDrawings([]);
    setSelectedId(null);
  }, [drawings, pushUndo]);

  // Global keyboard shortcuts (Escape, Delete/Backspace, Ctrl/Cmd+Z)
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      const target = e.target as HTMLElement | null;
      const isInput =
        target?.tagName === 'INPUT' ||
        target?.tagName === 'TEXTAREA' ||
        target?.tagName === 'SELECT';
      if (isInput) return;

      if (e.key === 'Escape') {
        setDraftDrawing(null);
        setTextEditor(null);
        setSelectedId(null);
        setActiveTool('cursor');
      } else if (e.altKey && e.key.toLowerCase() === 'r') {
        e.preventDefault();
        resetLatestRef.current();
      } else if ((e.key === 'Delete' || e.key === 'Backspace') && selectedIdRef.current) {
        e.preventDefault();
        handleDeleteSelected();
      } else if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'z') {
        e.preventDefault();
        handleUndo();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [handleDeleteSelected, handleUndo]);

  // Sync hovered candle fallback when symbol/timeframe/data updates
  useEffect(() => {
    const latest = candles[candles.length - 1] ?? null;
    hoveredCandleTimeRef.current = latest?.time ?? null;
    setHoveredCandle(latest);
    const map = new Map<number, Candle>();
    for (const c of candles) {
      map.set(c.time, c);
    }
    candleMapRef.current = map;
  }, [candles]);

  // 1. Initialize TradingView Lightweight Charts once
  useEffect(() => {
    const el = containerRef.current;
    if (!el) return;

    const initialSymInfo = getSymbolInfo(symbolRef.current);

    const chart = createChart(el, {
      width: el.clientWidth || 960,
      height: el.clientHeight || 540,
      layout: {
        background: { type: ColorType.Solid, color: darkMode ? '#131722' : '#FFFFFF' },
        textColor: darkMode ? '#94A3B8' : '#475569',
        fontFamily: '"JetBrains Mono", "Plus Jakarta Sans", -apple-system, BlinkMacSystemFont, sans-serif',
        fontSize: 10.5,
        attributionLogo: false,
      },
      grid: {
        vertLines: { color: darkMode ? 'rgba(42, 46, 57, 0.55)' : '#F0F3FA' },
        horzLines: { visible: false },
      },
      crosshair: {
        mode: CrosshairMode.Normal,
        vertLine: {
          color: darkMode ? 'rgba(178, 181, 190, 0.4)' : 'rgba(19, 23, 34, 0.25)',
          labelBackgroundColor: darkMode ? '#2A2E39' : '#131722',
        },
        horzLine: {
          color: darkMode ? 'rgba(178, 181, 190, 0.4)' : 'rgba(19, 23, 34, 0.25)',
          labelBackgroundColor: darkMode ? '#2A2E39' : '#131722',
        },
      },
      rightPriceScale: {
        borderColor: darkMode ? '#2A2E39' : '#E0E3EB',
        scaleMargins: { top: 0.1, bottom: 0.12 },
        autoScale: true,
        mode: isLogScaleRef.current ? PriceScaleMode.Logarithmic : PriceScaleMode.Normal,
        alignLabels: true,
        entireTextOnly: true,
        ticksVisible: false,
        textColor: 'rgba(0, 0, 0, 0)',
        minimumWidth: 44,
      },
      timeScale: {
        borderColor: darkMode ? '#2A2E39' : '#E0E3EB',
        timeVisible: timeframe !== '1d' && timeframe !== '1w' && timeframe !== '1M',
        secondsVisible: false,
        rightOffset: 12,
        barSpacing: 7,
        minBarSpacing: 0.5,
        minimumHeight: 24,
        tickMarkMaxCharacterLength: 8,
        uniformDistribution: true,
        tickMarkFormatter: (time: Time, tickMarkType: TickMarkType) =>
          formatReadableTimeTick(time, tickMarkType, timeframeRef.current),
      },
      handleScroll: {
        mouseWheel: true,
        pressedMouseMove: true,
        horzTouchDrag: true,
        vertTouchDrag: true,
      },
      handleScale: {
        axisPressedMouseMove: { time: true, price: true },
        axisDoubleClickReset: { time: true, price: true },
        mouseWheel: true,
        pinch: true,
      },
    });

    const candleSeries = chart.addSeries(CandlestickSeries, {
      upColor: '#089981',
      downColor: '#F23645',
      borderVisible: false,
      wickUpColor: '#089981',
      wickDownColor: '#F23645',
      priceFormat: {
        type: 'custom',
        minMove: initialSymInfo.minMove,
        formatter: (p: number) =>
          formatAxisPrice(p, getSymbolInfo(symbolRef.current), {
            step: activePriceStepRef.current,
            isSideTag: true,
          }),
        tickmarksFormatter: (prices: readonly number[]) =>
          formatAxisTickmarksBatch(prices, getSymbolInfo(symbolRef.current)),
      },
      priceLineVisible: true,
      priceLineColor: '#089981',
      priceLineStyle: LineStyle.Dotted,
      lastValueVisible: true,
    });

    const niceAxisPrimitive = new NicePriceAxisPrimitive(
      initialSymInfo,
      darkModeRef.current,
      (step) => {
        activePriceStepRef.current = step;
      }
    );
    candleSeries.attachPrimitive(niceAxisPrimitive);
    priceAxisPrimitiveRef.current = niceAxisPrimitive;

    const volumeSeries = chart.addSeries(HistogramSeries, {
      priceFormat: { type: 'volume' },
      priceScaleId: 'volume',
      lastValueVisible: false,
      priceLineVisible: false,
    });
    chart.priceScale('volume').applyOptions({
      scaleMargins: { top: 0.82, bottom: 0 },
    });

    const markersPlugin = createSeriesMarkers(candleSeries, []);

    chartRef.current = chart;
    candleSeriesRef.current = candleSeries;
    volumeSeriesRef.current = volumeSeries;
    markersPluginRef.current = markersPlugin;

    const handleRangeChange = () => {
      scheduleRedraw();
      const range = chart.timeScale().getVisibleLogicalRange();
      const lastIdx = lastCandleIdxRef.current;
      if (!range || lastIdx < 0) return;
      const span = range.to - range.from;
      const scrolledLeft = range.to < lastIdx - 2;
      const scrolledFarRight = range.from > lastIdx - 5 || range.to > lastIdx + 45;
      const zoomedExtreme = span > 320 || span < 25;
      const nextAway = scrolledLeft || scrolledFarRight || zoomedExtreme;
      if (nextAway !== isAwayFromLiveRef.current) {
        isAwayFromLiveRef.current = nextAway;
        setIsAwayFromLive(nextAway);
      }
    };
    chart.timeScale().subscribeVisibleLogicalRangeChange(handleRangeChange);

    chart.subscribeCrosshairMove((param) => {
      if (!param.time || typeof param.time !== 'number') {
        const latest = candlesRef.current[candlesRef.current.length - 1] ?? null;
        const latestTime = latest?.time ?? null;
        if (hoveredCandleTimeRef.current !== latestTime) {
          hoveredCandleTimeRef.current = latestTime;
          setHoveredCandle(latest);
        }
        return;
      }
      if (hoveredCandleTimeRef.current === param.time) return;
      const match = candleMapRef.current.get(param.time);
      if (match) {
        hoveredCandleTimeRef.current = match.time;
        setHoveredCandle(match);
      }
    });

    const ro = new ResizeObserver((entries) => {
      for (const entry of entries) {
        const { width, height } = entry.contentRect;
        if (width > 10 && height > 10) {
          chart.applyOptions({ width: Math.floor(width), height: Math.floor(height) });
          scheduleRedraw();
        }
      }
    });
    ro.observe(el);

    return () => {
      chart.timeScale().unsubscribeVisibleLogicalRangeChange(handleRangeChange);
      if (priceAxisPrimitiveRef.current) {
        try {
          candleSeries.detachPrimitive(priceAxisPrimitiveRef.current);
        } catch {
          // Ignore detach on teardown
        }
        priceAxisPrimitiveRef.current = null;
      }
      if (rafIdRef.current !== null) {
        cancelAnimationFrame(rafIdRef.current);
        rafIdRef.current = null;
      }
      isContinuousSyncActiveRef.current = false;
      if (axisSyncRafRef.current !== null) {
        cancelAnimationFrame(axisSyncRafRef.current);
        axisSyncRafRef.current = null;
      }
      if (settleRafRef.current !== null) {
        cancelAnimationFrame(settleRafRef.current);
        settleRafRef.current = null;
      }
      ro.disconnect();
      chart.remove();
      chartRef.current = null;
      candleSeriesRef.current = null;
      volumeSeriesRef.current = null;
      markersPluginRef.current = null;
      htfPriceLinesRef.current = [];
      chochTriggerLineRef.current = null;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // 2. Sync Light / Dark theme, Logarithmic mode & Timeframe axis formatting cleanly without destroying chart
  useEffect(() => {
    const chart = chartRef.current;
    if (!chart) return;

    chart.applyOptions({
      layout: {
        background: { type: ColorType.Solid, color: darkMode ? '#131722' : '#FFFFFF' },
        textColor: darkMode ? '#94A3B8' : '#475569',
      },
      grid: {
        vertLines: { color: darkMode ? 'rgba(42, 46, 57, 0.55)' : '#F0F3FA' },
        horzLines: { visible: false },
      },
      crosshair: {
        vertLine: {
          color: darkMode ? 'rgba(178, 181, 190, 0.4)' : 'rgba(19, 23, 34, 0.25)',
          labelBackgroundColor: darkMode ? '#2A2E39' : '#131722',
        },
        horzLine: {
          color: darkMode ? 'rgba(178, 181, 190, 0.4)' : 'rgba(19, 23, 34, 0.25)',
          labelBackgroundColor: darkMode ? '#2A2E39' : '#131722',
        },
      },
      rightPriceScale: {
        borderColor: darkMode ? '#2A2E39' : '#E0E3EB',
        mode: isLogScale ? PriceScaleMode.Logarithmic : PriceScaleMode.Normal,
        textColor: 'rgba(0, 0, 0, 0)',
        ticksVisible: false,
      },
      timeScale: {
        borderColor: darkMode ? '#2A2E39' : '#E0E3EB',
        timeVisible: timeframe !== '1d' && timeframe !== '1w' && timeframe !== '1M',
        secondsVisible: false,
      },
    });

    priceAxisPrimitiveRef.current?.setConfig(getSymbolInfo(symbol), darkMode);
    priceAxisPrimitiveRef.current?.invalidate();
    scheduleRedraw();
  }, [darkMode, timeframe, isLogScale, symbol, scheduleRedraw]);

  // 3. Feed OHLCV candles & reset to crisp default exchange zoom (~150 candles) on symbol/tf switch
  useEffect(() => {
    const chart = chartRef.current;
    const candleSeries = candleSeriesRef.current;
    const volumeSeries = volumeSeriesRef.current;
    if (!chart || !candleSeries || !volumeSeries) return;

    const formattedCandles = candles.map((c) => ({
      time: c.time as UTCTimestamp,
      open: c.open,
      high: c.high,
      low: c.low,
      close: c.close,
    }));

    const symInfo = getSymbolInfo(symbol);
    activePriceStepRef.current = undefined;
    priceAxisPrimitiveRef.current?.setConfig(symInfo, darkModeRef.current);

    candleSeries.applyOptions({
      priceFormat: {
        type: 'custom',
        minMove: symInfo.minMove,
        formatter: (p: number) =>
          formatAxisPrice(p, symInfo, {
            step: activePriceStepRef.current,
            isSideTag: true,
          }),
        tickmarksFormatter: (prices: readonly number[]) =>
          formatAxisTickmarksBatch(prices, symInfo),
      },
    });

    candleSeries.setData(formattedCandles);
    const lastBar = formattedCandles[formattedCandles.length - 1];
    if (lastBar) {
      candleSeries.applyOptions({
        priceLineColor: lastBar.close >= lastBar.open ? '#089981' : '#F23645',
      });
    }

    if (overlays.volume) {
      volumeSeries.setData(
        candles.map((c) => ({
          time: c.time as UTCTimestamp,
          value: c.volume,
          color:
            c.close >= c.open
              ? 'rgba(8, 153, 129, 0.30)'
              : 'rgba(242, 54, 69, 0.30)',
        }))
      );
      volumeSeries.applyOptions({ visible: true });
    } else {
      volumeSeries.setData([]);
      volumeSeries.applyOptions({ visible: false });
    }

    const viewKey = `${symbol}-${timeframe}`;
    const firstTime = candles[0]?.time ?? 0;
    const lastTime = candles[candles.length - 1]?.time ?? 0;
    const datasetKey = `${viewKey}-${candles.length}-${firstTime}-${lastTime}`;
    const viewChanged = prevViewKeyRef.current !== viewKey;
    const datasetChanged = prevDatasetKeyRef.current !== datasetKey;

    if ((viewChanged || datasetChanged) && candles.length > 0) {
      prevViewKeyRef.current = viewKey;
      prevDatasetKeyRef.current = datasetKey;
      // Auto-reset price auto-scale & smartly frame the signal's origin, cause, and 2 prior legs
      chart.priceScale('right').applyOptions({
        autoScale: true,
        scaleMargins: { top: 0.1, bottom: 0.12 },
      });
      const smartRange = computeSmartVisibleRange(analysis);
      chart.timeScale().applyOptions({ rightOffset: smartRange.rightOffset });
      chart.timeScale().setVisibleLogicalRange({
        from: smartRange.from,
        to: smartRange.to,
      });
      setHoveredCandle(candles[candles.length - 1] ?? null);
      isAwayFromLiveRef.current = false;
      setIsAwayFromLive(false);
      scheduleRedraw();
      window.requestAnimationFrame(() => {
        scheduleRedraw();
      });
    } else if (viewChanged) {
      prevViewKeyRef.current = viewKey;
    }
  }, [analysis, candles, symbol, timeframe, overlays.volume, scheduleRedraw]);

  // 4. Render Active-TF Major Swing Pivots as Larger Trend-Colored Circles (minor & lower-TF pivots render smaller on canvas)
  useEffect(() => {
    const markersPlugin = markersPluginRef.current;
    if (!markersPlugin) return;

    const markers: SeriesMarker<Time>[] = [];

    if (overlays.swings) {
      for (const piv of analysis.pivots) {
        if ((piv.tier ?? 'major') !== 'major') continue;
        markers.push({
          time: piv.time as UTCTimestamp,
          position: piv.type === 'high' ? 'aboveBar' : 'belowBar',
          color: piv.regime === 'bullish' ? '#089981' : '#F23645',
          shape: 'circle',
          size: piv.isProtected ? 1.35 : 1.05,
        });
      }
    }

    markers.sort((a, b) => Number(a.time) - Number(b.time));
    markersPlugin.setMarkers(markers);
  }, [analysis.pivots, overlays.swings]);

  // 5. Optional Higher-Timeframe (HTF) Key Levels
  useEffect(() => {
    const candleSeries = candleSeriesRef.current;
    if (!candleSeries) return;

    if (chochTriggerLineRef.current) {
      try {
        candleSeries.removePriceLine(chochTriggerLineRef.current);
      } catch {
        // Ignore
      }
      chochTriggerLineRef.current = null;
    }

    for (const pl of htfPriceLinesRef.current) {
      try {
        candleSeries.removePriceLine(pl);
      } catch {
        // Ignore
      }
    }
    htfPriceLinesRef.current = [];

    if (!overlays.htfLevels) return;

    for (const lvl of htfLevels) {
      const pl = candleSeries.createPriceLine({
        price: lvl.price,
        color: darkMode ? 'rgba(178, 181, 190, 0.45)' : 'rgba(120, 123, 134, 0.5)',
        lineWidth: 1,
        lineStyle: LineStyle.Dashed,
        axisLabelVisible: true,
        title: lvl.label,
      });
      htfPriceLinesRef.current.push(pl);
    }
  }, [htfLevels, overlays.htfLevels, darkMode]);

  // 6. Focus chart smoothly when a break is clicked in the right Structure Ledger
  useEffect(() => {
    const chart = chartRef.current;
    if (!chart || !focusedBreakId) return;
    const brk = analysis.breaks.find((b) => b.id === focusedBreakId);
    if (!brk) return;
    const span = Math.max(45, (brk.breakIndex - brk.pivotIndex) * 2.2 + 30);
    const center = (brk.pivotIndex + brk.breakIndex) / 2;
    chart.timeScale().setVisibleLogicalRange({
      from: Math.max(0, center - span * 0.5),
      to: Math.min(candles.length + 12, center + span * 0.5),
    });
  }, [focusedBreakId, analysis.breaks, candles.length]);

  const zoomBy = useCallback(
    (factor: number) => {
      const chart = chartRef.current;
      if (!chart) return;
      const range = chart.timeScale().getVisibleLogicalRange();
      if (!range) return;
      const span = range.to - range.from;
      const nextSpan = Math.min(Math.max(20, span * factor), Math.max(candles.length + 30, 150));
      const rightAnchor = range.to;
      chart.timeScale().setVisibleLogicalRange({
        from: rightAnchor - nextSpan,
        to: rightAnchor,
      });
    },
    [candles.length]
  );

  const fitAll = useCallback(() => {
    chartRef.current?.timeScale().fitContent();
  }, []);

  const resetLatest = useCallback(() => {
    const chart = chartRef.current;
    if (!chart || candles.length === 0) return;
    // Restore TradingView auto-scale on price axis + smartly frame signal origin, cause & 2 prior legs
    chart.priceScale('right').applyOptions({
      autoScale: true,
      scaleMargins: { top: 0.1, bottom: 0.12 },
    });
    const smartRange = computeSmartVisibleRange(analysis);
    chart.timeScale().applyOptions({ rightOffset: smartRange.rightOffset });
    chart.timeScale().setVisibleLogicalRange({
      from: smartRange.from,
      to: smartRange.to,
    });
    setHoveredCandle(candles[candles.length - 1] ?? null);
    isAwayFromLiveRef.current = false;
    setIsAwayFromLive(false);
    scheduleRedraw();
    scheduleSettleRedraw(3);
    const maybePromise = onResetToLive?.();
    if (maybePromise && typeof (maybePromise as Promise<void>).finally === 'function') {
      setIsRefreshing(true);
      (maybePromise as Promise<void>).finally(() => setIsRefreshing(false));
    }
  }, [analysis, candles, onResetToLive, scheduleRedraw, scheduleSettleRedraw]);

  const resetLatestRef = useRef<() => void>(resetLatest);
  resetLatestRef.current = resetLatest;

  const getStageCoords = (clientX: number, clientY: number) => {
    const stage = stageRef.current;
    if (!stage) return null;
    const rect = stage.getBoundingClientRect();
    return { x: clientX - rect.left, y: clientY - rect.top };
  };

  // Pointer interactions when a drawing tool is active (on overlay canvas)
  const isFreehandTool = (t: DrawingTool): t is 'brush' | 'highlighter' =>
    t === 'brush' || t === 'highlighter';

  const handleCanvasPointerDown = (e: React.PointerEvent<HTMLCanvasElement>) => {
    if (activeTool === 'cursor' || e.button !== 0) return;
    const chart = chartRef.current;
    const series = candleSeriesRef.current;
    const coords = getStageCoords(e.clientX, e.clientY);
    if (!chart || !series || !coords) return;

    const freehand = isFreehandTool(activeTool);
    const anchor = pixelToAnchor(
      coords.x,
      coords.y,
      chart.timeScale(),
      series,
      candles,
      magnetSnap && !freehand
    );
    if (!anchor) return;

    e.stopPropagation();
    e.preventDefault();

    if (activeTool === 'hline' || activeTool === 'vline') {
      const next: ChartDrawing = {
        id: `drw-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
        tool: activeTool,
        color: activeColor,
        lineWidth,
        points: [anchor],
      };
      pushUndo(drawings);
      setDrawings((prev) => [...prev, next]);
      setSelectedId(next.id);
      if (!keepDrawingMode) setActiveTool('cursor');
      return;
    }

    if (activeTool === 'text') {
      setTextEditor({ anchor, x: coords.x, y: coords.y, value: '' });
      return;
    }

    if (freehand) {
      e.currentTarget.setPointerCapture(e.pointerId);
      setSelectedId(null);
      lastBrushPxRef.current = coords;
      const stroke: ChartDrawing = {
        id: `drw-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
        tool: activeTool,
        color: activeColor,
        lineWidth: activeTool === 'highlighter' ? Math.max(12, lineWidth * 6) : lineWidth,
        points: [anchor],
      };
      draftRef.current = stroke;
      setDraftDrawing(stroke);
      scheduleRedraw();
      return;
    }

    // 2-point tools: support both drag-to-draw and click-move-click
    if (!draftDrawing) {
      e.currentTarget.setPointerCapture(e.pointerId);
      dragCreateStartPxRef.current = coords;
      setDraftDrawing({
        id: `drw-${Date.now()}`,
        tool: activeTool,
        color: activeColor,
        lineWidth,
        points: [anchor, anchor],
      });
    } else {
      const finalized: ChartDrawing = {
        ...draftDrawing,
        points: [draftDrawing.points[0], anchor],
      };
      pushUndo(drawings);
      setDrawings((prev) => [...prev, finalized]);
      setDraftDrawing(null);
      dragCreateStartPxRef.current = null;
      setSelectedId(finalized.id);
      if (!keepDrawingMode) setActiveTool('cursor');
    }
  };

  const handleCanvasPointerMove = (e: React.PointerEvent<HTMLCanvasElement>) => {
    const activeDraft = draftRef.current;
    if (activeTool === 'cursor' || !activeDraft) return;
    const chart = chartRef.current;
    const series = candleSeriesRef.current;
    const coords = getStageCoords(e.clientX, e.clientY);
    if (!chart || !series || !coords) return;

    const freehand = isFreehandTool(activeDraft.tool);

    if (freehand) {
      const nativeEv = e.nativeEvent;
      const samples =
        typeof nativeEv.getCoalescedEvents === 'function'
          ? nativeEv.getCoalescedEvents()
          : [nativeEv];
      const eventList = samples.length > 0 ? samples : [nativeEv];
      let added = false;

      for (const sample of eventList) {
        const rawCoords = getStageCoords(sample.clientX, sample.clientY);
        if (!rawCoords) continue;
        const prevPx = lastBrushPxRef.current;
        if (!prevPx) {
          const anchor = pixelToAnchor(
            rawCoords.x,
            rawCoords.y,
            chart.timeScale(),
            series,
            candles,
            false
          );
          if (anchor) {
            lastBrushPxRef.current = rawCoords;
            activeDraft.points.push(anchor);
            added = true;
          }
          continue;
        }
        const dist = Math.hypot(rawCoords.x - prevPx.x, rawCoords.y - prevPx.y);
        if (dist >= 2.5) {
          // Gentle exponential low-pass filter damps micro-jitter while tracking curves smoothly
          const smoothX = prevPx.x * 0.3 + rawCoords.x * 0.7;
          const smoothY = prevPx.y * 0.3 + rawCoords.y * 0.7;
          const anchor = pixelToAnchor(
            smoothX,
            smoothY,
            chart.timeScale(),
            series,
            candles,
            false
          );
          if (anchor) {
            lastBrushPxRef.current = { x: smoothX, y: smoothY };
            activeDraft.points.push(anchor);
            added = true;
          }
        }
      }
      if (added) scheduleRedraw();
    } else {
      const anchor = pixelToAnchor(
        coords.x,
        coords.y,
        chart.timeScale(),
        series,
        candles,
        magnetSnap
      );
      if (!anchor) return;
      setDraftDrawing((prev) =>
        prev ? { ...prev, points: [prev.points[0], anchor] } : null
      );
    }
  };

  const handleCanvasPointerUp = (e: React.PointerEvent<HTMLCanvasElement>) => {
    const activeDraft = draftRef.current;
    if (activeTool === 'cursor' || !activeDraft) return;
    if (e.currentTarget.hasPointerCapture(e.pointerId)) {
      e.currentTarget.releasePointerCapture(e.pointerId);
    }

    if (isFreehandTool(activeDraft.tool)) {
      // Capture final release position so tiny flicks & micro-checkmarks stay crisp
      const chart = chartRef.current;
      const series = candleSeriesRef.current;
      const coords = getStageCoords(e.clientX, e.clientY);
      if (chart && series && coords) {
        const prevPx = lastBrushPxRef.current;
        if (!prevPx || Math.hypot(coords.x - prevPx.x, coords.y - prevPx.y) >= 0.5) {
          const endAnchor = pixelToAnchor(
            coords.x,
            coords.y,
            chart.timeScale(),
            series,
            candles,
            false
          );
          if (endAnchor) activeDraft.points.push(endAnchor);
        }
      }

      pushUndo(drawings);
      const committed: ChartDrawing = {
        ...activeDraft,
        points: [...activeDraft.points],
      };
      draftRef.current = null;
      lastBrushPxRef.current = null;
      setDrawings((prev) => [...prev, committed]);
      setDraftDrawing(null);
      // Exact TradingView Brush/Highlighter UX: stay ready to draw continuously without auto-selecting
      setSelectedId(null);
      return;
    }

    const coords = getStageCoords(e.clientX, e.clientY);
    const startPx = dragCreateStartPxRef.current;
    if (coords && startPx && Math.hypot(coords.x - startPx.x, coords.y - startPx.y) >= 10) {
      pushUndo(drawings);
      const committed = activeDraft;
      setDrawings((prev) => [...prev, committed]);
      setDraftDrawing(null);
      dragCreateStartPxRef.current = null;
      setSelectedId(committed.id);
      if (!keepDrawingMode) setActiveTool('cursor');
    }
  };

  // Capture-phase selection & dragging in Cursor mode without breaking native chart pan/zoom
  const handleStagePointerDownCapture = (e: React.PointerEvent<HTMLDivElement>) => {
    const targetEl = e.target as HTMLElement | null;
    if (targetEl?.closest('[data-chart-ui="true"]')) return;

    const chart = chartRef.current;
    const series = candleSeriesRef.current;
    const coords = getStageCoords(e.clientX, e.clientY);
    if (!chart || !series || !coords) return;

    const livePaneW = paneSizeRef.current.width;
    const livePaneH = paneSizeRef.current.height;
    const isOnRightPriceAxis = coords.x >= livePaneW - 2 && coords.y <= livePaneH;

    if (isOnRightPriceAxis) {
      startContinuousOverlaySync();
      if (!isAwayFromLiveRef.current) {
        isAwayFromLiveRef.current = true;
        setIsAwayFromLive(true);
      }
      return;
    }

    if (activeTool !== 'cursor' || e.button !== 0) return;

    if (coords.x > livePaneW || coords.y > livePaneH) {
      return;
    }

    const hit = hitTestDrawings(
      coords.x,
      coords.y,
      drawings,
      selectedId,
      chart.timeScale(),
      series,
      paneDims.width,
      paneDims.height
    );

    if (!hit) {
      if (selectedId !== null) setSelectedId(null);
      return; // Let Lightweight Charts handle native panning
    }

    const hitDrawing = drawings.find((d) => d.id === hit.drawingId);
    if (!hitDrawing) return;

    const startAnchor = pixelToAnchor(
      coords.x,
      coords.y,
      chart.timeScale(),
      series,
      candles,
      false
    );
    if (!startAnchor) return;

    e.stopPropagation();
    e.preventDefault();
    setSelectedId(hit.drawingId);
    pushUndo(drawings);
    editDragRef.current = {
      drawingId: hit.drawingId,
      handleIndex: hit.handleIndex,
      startAnchor,
      origPoints: hitDrawing.points.map((p) => ({ ...p })),
    };
  };

  const handleStagePointerMoveCapture = (e: React.PointerEvent<HTMLDivElement>) => {
    const dragging = editDragRef.current;
    if ((e.buttons !== 0 && !isContinuousSyncActiveRef.current) || dragging) {
      scheduleRedraw();
    }
    if (activeTool !== 'cursor') return;
    if (!dragging && drawings.length === 0) return;
    const chart = chartRef.current;
    const series = candleSeriesRef.current;
    const coords = getStageCoords(e.clientX, e.clientY);
    if (!chart || !series || !coords) return;

    if (dragging) {
      e.stopPropagation();
      const curAnchor = pixelToAnchor(
        coords.x,
        coords.y,
        chart.timeScale(),
        series,
        candles,
        magnetSnap && dragging.handleIndex !== null
      );
      if (!curAnchor) return;

      setDrawings((prev) =>
        prev.map((d) => {
          if (d.id !== dragging.drawingId) return d;
          if (dragging.handleIndex !== null) {
            const nextPts = d.points.map((p, idx) =>
              idx === dragging.handleIndex ? curAnchor : p
            );
            return { ...d, points: nextPts };
          }
          const dLog = curAnchor.logical - dragging.startAnchor.logical;
          const dPrice = curAnchor.price - dragging.startAnchor.price;
          return {
            ...d,
            points: dragging.origPoints.map((p) => ({
              logical: p.logical + dLog,
              price: p.price + dPrice,
            })),
          };
        })
      );
      return;
    }

    if (coords.x > paneDims.width || coords.y > paneDims.height) {
      if (hoveredId !== null) setHoveredId(null);
      setCursorStyle('default');
      return;
    }

    const hit = hitTestDrawings(
      coords.x,
      coords.y,
      drawings,
      selectedId,
      chart.timeScale(),
      series,
      paneDims.width,
      paneDims.height
    );
    const nextHover = hit ? hit.drawingId : null;
    if (nextHover !== hoveredId) setHoveredId(nextHover);
    setCursorStyle(hit ? (hit.handleIndex !== null ? 'pointer' : 'grab') : 'crosshair');
  };

  const handleStagePointerUpCapture = () => {
    if (editDragRef.current) {
      editDragRef.current = null;
    }
    if (isContinuousSyncActiveRef.current) {
      stopContinuousOverlaySync();
    } else {
      scheduleRedraw();
    }
  };

  const handleStageTouchStartCapture = (e: React.TouchEvent<HTMLDivElement>) => {
    const targetEl = e.target as HTMLElement | null;
    if (targetEl?.closest('[data-chart-ui="true"]')) return;
    const touch = e.touches[0];
    if (!touch) return;
    const coords = getStageCoords(touch.clientX, touch.clientY);
    if (!coords) return;
    const livePaneW = paneSizeRef.current.width;
    const livePaneH = paneSizeRef.current.height;
    if (coords.x >= livePaneW - 2 && coords.y <= livePaneH && !isAwayFromLiveRef.current) {
      isAwayFromLiveRef.current = true;
      setIsAwayFromLive(true);
    }
    startContinuousOverlaySync();
  };

  const handleStageTouchMoveCapture = () => {
    if (!isContinuousSyncActiveRef.current) {
      scheduleRedraw();
    }
  };

  const handleStageTouchEndCapture = () => {
    if (isContinuousSyncActiveRef.current) {
      stopContinuousOverlaySync();
    } else {
      scheduleSettleRedraw(4);
    }
  };

  const handleStageDoubleClick = (e: React.MouseEvent<HTMLDivElement>) => {
    const targetEl = e.target as HTMLElement | null;
    if (targetEl?.closest('[data-chart-ui="true"]')) return;
    const chart = chartRef.current;
    const series = candleSeriesRef.current;
    const coords = getStageCoords(e.clientX, e.clientY);
    if (!chart || !series || !coords) return;

    // Double-click on price/time axis resets scale in Lightweight Charts — resync overlays
    if (coords.x >= paneSizeRef.current.width - 2 || coords.y >= paneSizeRef.current.height - 2) {
      scheduleSettleRedraw(4);
      return;
    }

    if (activeTool !== 'cursor') return;

    const hit = hitTestDrawings(
      coords.x,
      coords.y,
      drawings,
      selectedId,
      chart.timeScale(),
      series,
      paneDims.width,
      paneDims.height
    );
    if (!hit) return;
    const hitDrawing = drawings.find((d) => d.id === hit.drawingId);
    if (hitDrawing?.tool === 'text') {
      setTextEditor({
        anchor: hitDrawing.points[0],
        x: coords.x,
        y: coords.y,
        value: hitDrawing.text ?? '',
        editingId: hitDrawing.id,
      });
    }
  };

  const commitTextEditor = () => {
    if (!textEditor) return;
    const txt = textEditor.value.trim();
    if (txt) {
      pushUndo(drawings);
      if (textEditor.editingId) {
        setDrawings((prev) =>
          prev.map((d) => (d.id === textEditor.editingId ? { ...d, text: txt } : d))
        );
      } else {
        const next: ChartDrawing = {
          id: `drw-${Date.now()}`,
          tool: 'text',
          color: activeColor,
          lineWidth,
          points: [textEditor.anchor],
          text: txt,
        };
        setDrawings((prev) => [...prev, next]);
        setSelectedId(next.id);
      }
    }
    setTextEditor(null);
    if (!keepDrawingMode) setActiveTool('cursor');
  };

  const selectedDrawing = selectedId ? drawings.find((d) => d.id === selectedId) ?? null : null;

  const activeBar = hoveredCandle ?? latestCandle;
  const changePct =
    activeBar && activeBar.open > 0
      ? ((activeBar.close - activeBar.open) / activeBar.open) * 100
      : 0;
  const isPositive = changePct >= 0;

  return (
    <div className="flex flex-col flex-1 w-full h-full min-h-0 bg-white dark:bg-[#131722] select-none overflow-hidden">
      {/* Top Chart Bar (Strictly Single-Line h-8): Live OHLCV Strip + Zoom / Fit / Refresh & Focus Controls */}
      <div
        data-chart-ui="true"
        className="h-8 flex flex-nowrap items-center justify-between gap-2 px-2.5 border-b border-slate-200 dark:border-slate-800 bg-slate-50/70 dark:bg-[#161a25] shrink-0"
      >
        {/* Left: Symbol, Timeframe, Live OHLCV & Trend */}
        <div className="flex flex-nowrap items-center gap-x-2.5 text-[11px] min-w-0 overflow-hidden">
          <span className="font-semibold text-slate-900 dark:text-slate-100 tracking-tight whitespace-nowrap shrink-0">
            {getSymbolInfo(symbol).ticker} · {CHOCH_TF_LABELS[timeframe]}
            {(lowerTimeframes ?? (lowerTimeframe ? [lowerTimeframe] : []))
              .map((tf) => `+${CHOCH_TF_LABELS[tf]}`)
              .join('')}
          </span>
          {activeBar && (
            <div className="flex flex-nowrap items-center gap-x-2 font-mono tabular-nums text-[11px] text-slate-600 dark:text-slate-400 whitespace-nowrap overflow-hidden">
              <span className="hidden sm:inline">
                O{' '}
                <strong className="font-medium text-slate-900 dark:text-slate-200">
                  {formatPrice(activeBar.open, symbol)}
                </strong>
              </span>
              <span className="hidden md:inline">
                H{' '}
                <strong className="font-medium text-slate-900 dark:text-slate-200">
                  {formatPrice(activeBar.high, symbol)}
                </strong>
              </span>
              <span className="hidden md:inline">
                L{' '}
                <strong className="font-medium text-slate-900 dark:text-slate-200">
                  {formatPrice(activeBar.low, symbol)}
                </strong>
              </span>
              <span>
                C{' '}
                <strong
                  className={
                    isPositive
                      ? 'font-semibold text-emerald-700 dark:text-emerald-400'
                      : 'font-semibold text-rose-600 dark:text-rose-400'
                  }
                >
                  {formatPrice(activeBar.close, symbol)}
                </strong>
              </span>
              <span
                className={
                  isPositive
                    ? 'text-emerald-700 dark:text-emerald-400'
                    : 'text-rose-600 dark:text-rose-400'
                }
              >
                {isPositive ? '+' : ''}
                {changePct.toFixed(2)}%
              </span>
              <span className="hidden 2xl:inline text-slate-400 dark:text-slate-500">
                Vol {formatVolume(activeBar.volume)}
              </span>
            </div>
          )}
          <span
            className={`hidden xl:inline-flex items-center text-[11px] font-medium whitespace-nowrap shrink-0 ${
              analysis.trend === 'bullish'
                ? 'text-emerald-700 dark:text-emerald-400'
                : analysis.trend === 'bearish'
                  ? 'text-rose-600 dark:text-rose-400'
                  : 'text-amber-700 dark:text-amber-400'
            }`}
          >
            {analysis.trend === 'bullish'
              ? 'Bullish'
              : analysis.trend === 'bearish'
                ? 'Bearish'
                : 'Transition'}
          </span>
          {activeTrendlineBreak && (
            <span
              title={activeTrendlineBreak.badgeTextFa}
              className="hidden sm:inline-flex items-center gap-1 px-1.5 py-0.5 rounded bg-sky-100 dark:bg-sky-950/60 border border-sky-300/80 dark:border-sky-700/80 text-sky-800 dark:text-sky-200 text-[10px] font-semibold whitespace-nowrap shrink-0"
            >
              <span>✓ خط روند</span>
              <span dir="ltr" className="font-mono font-bold">
                {activeTrendlineBreak.direction === 'bearish' ? '↘' : '↗'}
              </span>
            </span>
          )}
        </div>

        {/* Right: Chart Viewport, Refresh & Focus Mode Controls */}
        <div className="flex flex-nowrap items-center gap-1 shrink-0">
          <div className="flex items-center gap-0.5 bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-700 rounded p-0.5">
            <button
              type="button"
              onClick={() => zoomBy(0.75)}
              title="بزرگ‌نمایی (Zoom in)"
              aria-label="Zoom in"
              className="p-0.5 text-slate-600 dark:text-slate-300 hover:text-slate-950 dark:hover:text-white hover:bg-slate-100 dark:hover:bg-slate-800 rounded transition-colors cursor-pointer"
            >
              <ZoomIn className="w-3.5 h-3.5" />
            </button>
            <button
              type="button"
              onClick={() => zoomBy(1.32)}
              title="کوچک‌نمایی (Zoom out)"
              aria-label="Zoom out"
              className="p-0.5 text-slate-600 dark:text-slate-300 hover:text-slate-950 dark:hover:text-white hover:bg-slate-100 dark:hover:bg-slate-800 rounded transition-colors cursor-pointer"
            >
              <ZoomOut className="w-3.5 h-3.5" />
            </button>
            <button
              type="button"
              onClick={fitAll}
              title="نمایش کل تاریخچه (Fit full history)"
              aria-label="Fit full history"
              className="p-0.5 text-slate-600 dark:text-slate-300 hover:text-slate-950 dark:hover:text-white hover:bg-slate-100 dark:hover:bg-slate-800 rounded transition-colors cursor-pointer"
            >
              <Maximize2 className="w-3.5 h-3.5" />
            </button>
            <span className="w-px h-3.5 bg-slate-200 dark:bg-slate-700 mx-0.5" />
            <button
              type="button"
              onClick={() => setIsLogScale((prev) => !prev)}
              title={
                isLogScale
                  ? 'مقیاس لگاریتمی فعال است (کلیک برای خطی)'
                  : 'تغییر به مقیاس لگاریتمی (Logarithmic scale)'
              }
              aria-label="Toggle logarithmic price scale"
              aria-pressed={isLogScale}
              className={`px-1.5 py-0.5 text-[10px] font-mono font-semibold rounded transition-colors cursor-pointer ${
                isLogScale
                  ? 'bg-slate-900 dark:bg-slate-100 text-white dark:text-slate-950'
                  : 'text-slate-600 dark:text-slate-300 hover:text-slate-950 dark:hover:text-white hover:bg-slate-100 dark:hover:bg-slate-800'
              }`}
            >
              Log
            </button>
          </div>

          <button
            type="button"
            dir="rtl"
            onClick={resetLatest}
            disabled={isRefreshing || isRefreshingLive}
            title="رفرش نمودار، ریست مقیاس و بازگشت به قیمت لایو (Alt+R)"
            aria-label="رفرش نمودار و بازگشت به قیمت لایو"
            className={`inline-flex items-center gap-1 px-2 py-0.5 text-[11px] font-medium rounded border transition-colors cursor-pointer whitespace-nowrap disabled:opacity-60 ${
              isAwayFromLive
                ? 'bg-slate-900 dark:bg-slate-100 text-white dark:text-slate-950 border-slate-900 dark:border-slate-100 shadow-xs hover:bg-slate-800 dark:hover:bg-slate-200'
                : 'bg-white dark:bg-slate-900 text-slate-700 dark:text-slate-200 border-slate-200 dark:border-slate-700 hover:text-slate-950 dark:hover:text-white hover:border-slate-300 dark:hover:border-slate-600 hover:bg-slate-50 dark:hover:bg-slate-800'
            }`}
          >
            <RotateCcw
              className={`w-3 h-3 shrink-0 ${isRefreshing || isRefreshingLive ? 'animate-spin' : ''}`}
            />
            <span>رفرش و ریست</span>
          </button>

          {onToggleFocusMode && (
            <button
              type="button"
              dir="rtl"
              onClick={onToggleFocusMode}
              title={
                isFocusMode
                  ? 'بازگشت به نمایش عادی نوارها (Alt+F)'
                  : 'بزرگ‌نمایی و تمرکز روی چارت با پنهان‌کردن نوارهای بالا و پایین (Alt+F)'
              }
              aria-label={isFocusMode ? 'خروج از حالت تمرکز چارت' : 'تمرکز و بزرگ‌نمایی چارت'}
              className={`inline-flex items-center gap-1 px-2 py-0.5 text-[11px] font-medium rounded border transition-colors cursor-pointer whitespace-nowrap ${
                isFocusMode
                  ? 'bg-blue-600 text-white border-blue-600 hover:bg-blue-700'
                  : 'bg-white dark:bg-slate-900 text-slate-700 dark:text-slate-200 border-slate-200 dark:border-slate-700 hover:text-slate-950 dark:hover:text-white hover:border-slate-300 dark:hover:border-slate-600 hover:bg-slate-50 dark:hover:bg-slate-800'
              }`}
            >
              {isFocusMode ? (
                <PanelTopOpen className="w-3 h-3 shrink-0" />
              ) : (
                <PanelTopClose className="w-3 h-3 shrink-0" />
              )}
              <span>{isFocusMode ? 'نمایش نوارها' : 'بزرگ‌نمایی چارت'}</span>
            </button>
          )}
        </div>
      </div>

      {/* Main Chart Body: Left Drawing Toolbar + Interactive Chart Plot Stage */}
      <div className="flex flex-1 min-h-0 overflow-hidden">
        {/* Left TradingView-Style Drawing Toolbar */}
        <DrawingToolbar
          activeTool={activeTool}
          onSelectTool={(t) => {
            draftRef.current = null;
            setDraftDrawing(null);
            setTextEditor(null);
            if (t !== 'cursor') setSelectedId(null);
            setActiveTool(t);
          }}
          activeColor={activeColor}
          onSelectColor={setActiveColor}
          lineWidth={lineWidth}
          onSelectLineWidth={setLineWidth}
          magnetSnap={magnetSnap}
          onToggleMagnet={() => setMagnetSnap((m) => !m)}
          keepDrawingMode={keepDrawingMode}
          onToggleKeepDrawing={() => setKeepDrawingMode((k) => !k)}
          canUndo={undoStack.length > 0}
          onUndo={handleUndo}
          hasSelection={selectedId !== null}
          onDeleteSelected={handleDeleteSelected}
          drawingCount={drawings.length}
          onClearAll={handleClearAll}
        />

        {/* Interactive Chart Plot Stage */}
        <div
          ref={stageRef}
          data-testid="chart-plot-stage"
          onPointerDownCapture={handleStagePointerDownCapture}
          onPointerMoveCapture={handleStagePointerMoveCapture}
          onPointerUpCapture={handleStagePointerUpCapture}
          onPointerCancelCapture={handleStagePointerUpCapture}
          onTouchStartCapture={handleStageTouchStartCapture}
          onTouchMoveCapture={handleStageTouchMoveCapture}
          onTouchEndCapture={handleStageTouchEndCapture}
          onTouchCancelCapture={handleStageTouchEndCapture}
          onDoubleClick={handleStageDoubleClick}
          style={{ cursor: activeTool === 'cursor' ? cursorStyle : 'crosshair' }}
          className="relative flex-1 min-h-0 h-full overflow-hidden touch-none"
        >
        {/* Floating Style / Edit Strip when a drawing is selected */}
        {selectedDrawing && !textEditor && (
          <div
            data-chart-ui="true"
            className="absolute top-2.5 left-1/2 -translate-x-1/2 z-10 flex items-center gap-1.5 px-2 py-1 rounded-md border border-slate-200 dark:border-slate-700 bg-white/95 dark:bg-slate-900/95 shadow-sm backdrop-blur-xs text-[11px]"
          >
          {DRAWING_COLORS.map((c) => (
            <button
              key={c.id}
              type="button"
              title={c.label}
              onClick={() => {
                pushUndo(drawings);
                setDrawings((prev) =>
                  prev.map((d) => (d.id === selectedDrawing.id ? { ...d, color: c.hex } : d))
                );
              }}
              className={`w-3.5 h-3.5 rounded-full cursor-pointer transition-transform ${
                selectedDrawing.color === c.hex
                  ? 'ring-2 ring-offset-1 ring-slate-900 dark:ring-white scale-110'
                  : ''
              }`}
              style={{ backgroundColor: c.hex }}
            />
          ))}
          <span className="w-px h-3.5 bg-slate-200 dark:bg-slate-700 mx-0.5" />
          {(selectedDrawing.tool === 'highlighter' ? [12, 18, 26] : [1, 2, 3, 4]).map((w) => (
            <button
              key={w}
              type="button"
              onClick={() => {
                pushUndo(drawings);
                setDrawings((prev) =>
                  prev.map((d) => (d.id === selectedDrawing.id ? { ...d, lineWidth: w } : d))
                );
              }}
              className={`px-1.5 py-0.5 font-mono text-[10px] rounded cursor-pointer ${
                selectedDrawing.lineWidth === w
                  ? 'bg-slate-900 dark:bg-slate-100 text-white dark:text-slate-950'
                  : 'text-slate-500 hover:text-slate-900 dark:hover:text-white'
              }`}
            >
              {w}px
            </button>
          ))}
          {selectedDrawing.tool === 'text' && (
            <button
              type="button"
              title="ویرایش متن"
              onClick={() => {
                const chart = chartRef.current;
                const series = candleSeriesRef.current;
                if (!chart || !series) return;
                const x = logicalToX(chart.timeScale(), selectedDrawing.points[0].logical) ?? 120;
                const y = series.priceToCoordinate(selectedDrawing.points[0].price) ?? 120;
                setTextEditor({
                  anchor: selectedDrawing.points[0],
                  x: Number(x),
                  y: Number(y),
                  value: selectedDrawing.text ?? '',
                  editingId: selectedDrawing.id,
                });
              }}
              className="p-1 text-slate-600 dark:text-slate-300 hover:text-slate-950 dark:hover:text-white cursor-pointer"
            >
              <Edit3 className="w-3.5 h-3.5" />
            </button>
          )}
          <button
            type="button"
            title="حذف رسم"
            onClick={handleDeleteSelected}
            className="p-1 text-rose-600 dark:text-rose-400 hover:bg-rose-50 dark:hover:bg-rose-950/40 rounded cursor-pointer"
          >
            <Trash2 className="w-3.5 h-3.5" />
          </button>
        </div>
      )}

      {/* Inline Floating Text Input for Text Annotation Tool */}
      {textEditor && (
        <div
          data-chart-ui="true"
          style={{
            left: Math.max(8, Math.min(paneDims.width - 210, textEditor.x)),
            top: Math.max(8, Math.min(paneDims.height - 44, textEditor.y - 16)),
          }}
          className="absolute z-20 flex items-center gap-1 p-1 rounded-md border border-slate-300 dark:border-slate-600 bg-white dark:bg-slate-900 shadow-md"
        >
          <input
            type="text"
            autoFocus
            value={textEditor.value}
            onChange={(e) => setTextEditor({ ...textEditor, value: e.target.value })}
            onKeyDown={(e) => {
              if (e.key === 'Enter') commitTextEditor();
              if (e.key === 'Escape') setTextEditor(null);
            }}
            placeholder="متن یادداشت..."
            className="w-36 px-2 py-1 text-xs bg-transparent text-slate-900 dark:text-slate-100 focus:outline-none"
          />
          <button
            type="button"
            onClick={commitTextEditor}
            className="px-2 py-1 text-[11px] font-medium bg-slate-900 dark:bg-slate-100 text-white dark:text-slate-950 rounded cursor-pointer"
          >
            ثبت
          </button>
        </div>
      )}

      {/* Price/Time-Anchored Interactive Drawing Overlay Canvas */}
      <canvas
        ref={overlayCanvasRef}
        onPointerDown={handleCanvasPointerDown}
        onPointerMove={handleCanvasPointerMove}
        onPointerUp={handleCanvasPointerUp}
        onPointerCancel={handleCanvasPointerUp}
        style={{ width: paneDims.width, height: paneDims.height }}
        className={`absolute top-0 left-0 z-[5] touch-none ${
          activeTool === 'cursor' ? 'pointer-events-none' : 'pointer-events-auto cursor-crosshair'
        }`}
      />

        {/* TradingView Lightweight Charts Container */}
        <div ref={containerRef} className="absolute inset-0 w-full h-full touch-none" />
        </div>
      </div>
    </div>
  );
};
