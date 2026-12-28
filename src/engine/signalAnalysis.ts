import type {
  BreakType,
  Candle,
  OteLabel,
  OtePairConfluence,
  OtePowerComparison,
  OteScanHit,
  OteZone,
  PivotLabel,
  SensitivityMode,
  StructureAnalysisResult,
  StructureBreak,
  TimeframeId,
  TrendDirection,
  WitnessPendingOte,
} from '../types/market.ts';
import { evaluateWitnessOte, formatPrice, TIMEFRAME_LABELS } from './marketStructure.ts';
import type { SignalReasonInfo, SignalStrategyInfo } from './signalStrategy.ts';
import type { SymbolDefinition } from './symbolCatalog.ts';

export const SIGNAL_ANALYSIS_SCHEMA_VERSION = '1.0' as const;
export const TIMESTAMP_UNIT = 'unix_seconds' as const;
export const METADATA_TIMESTAMP_UNIT = 'unix_ms' as const;

export interface OteColorPalette {
  text: string;
  line: string;
  fillHex: string;
  pillBg: string;
  pillBorder: string;
}

export function getOteColors(
  kind: 'BOS' | 'CHoCH',
  direction: 'bullish' | 'bearish'
): OteColorPalette {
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
      text: '#1D4ED8',
      line: '#2563EB',
      fillHex: '#2563EB',
      pillBg: '#EFF6FF',
      pillBorder: '#93C5FD',
    };
  }
  if (kind === 'BOS') {
    return {
      text: '#C2410C',
      line: '#EA580C',
      fillHex: '#EA580C',
      pillBg: '#FFF7ED',
      pillBorder: '#FDBA74',
    };
  }
  return {
    text: '#7E22CE',
    line: '#9333EA',
    fillHex: '#9333EA',
    pillBg: '#FAF5FF',
    pillBorder: '#D8B4FE',
  };
}

/**
 * Canonical, immutable zone identity derived from symbol, timeframe, structure metadata,
 * and exact Unix-second timestamps of origin & wave extreme.
 */
export function buildStableZoneId(
  symbol: string,
  timeframe: TimeframeId,
  zone: Pick<OteZone, 'scope' | 'kind' | 'direction' | 'startTime' | 'endTime'>
): string {
  return `${symbol}:${timeframe}:${zone.scope}:${zone.kind}:${zone.direction}:${zone.startTime}:${zone.endTime}`;
}

export function parseStableZoneId(stableZoneId: string): {
  symbol: string;
  timeframe: TimeframeId;
  scope: 'major' | 'sub';
  kind: 'BOS' | 'CHoCH';
  direction: 'bullish' | 'bearish';
  startTime: number;
  endTime: number;
} | null {
  const parts = stableZoneId.split(':');
  if (parts.length !== 7) return null;
  const [symbol, timeframe, scope, kind, direction, startRaw, endRaw] = parts;
  if (
    !symbol ||
    (timeframe !== '5m' &&
      timeframe !== '15m' &&
      timeframe !== '30m' &&
      timeframe !== '4h' &&
      timeframe !== '1d') ||
    (scope !== 'major' && scope !== 'sub') ||
    (kind !== 'BOS' && kind !== 'CHoCH') ||
    (direction !== 'bullish' && direction !== 'bearish')
  ) {
    return null;
  }
  const startTime = Number(startRaw);
  const endTime = Number(endRaw);
  if (!Number.isFinite(startTime) || !Number.isFinite(endTime)) return null;
  return { symbol, timeframe, scope, kind, direction, startTime, endTime };
}

/**
 * Find the exact structural BOS / CHoCH break that created this OTE zone.
 * Never invents or guesses an unrelated break if none matches.
 */
export function findTriggerBreak(
  analysis: StructureAnalysisResult,
  zone: OteZone
): StructureBreak | null {
  const byId = analysis.breaks.find((b) => b.id === zone.breakId);
  if (byId) return byId;

  const candidates = analysis.breaks.filter(
    (b) =>
      b.bodyConfirmed &&
      !b.isLowerTfOverlay &&
      b.direction === zone.direction &&
      (zone.kind === 'BOS' ? b.type === 'BOS' : b.type !== 'BOS') &&
      b.breakIndex >= zone.startIndex &&
      b.breakIndex <= zone.endIndex + 2
  );
  return candidates.length === 1 ? candidates[0] : null;
}

export type ChartZoomMode = 'auto' | 'out';

export interface ChartFramingOptions {
  zoom?: ChartZoomMode;
  /** Optional minimum number of visible candles requested by caller (e.g. ?bars=500). */
  minBars?: number;
}

export type ChartHistoryStatus = 'complete' | 'context_truncated' | 'insufficient';

export type ChartAnchorName =
  | 'origin_pivot'
  | 'wave_extreme'
  | 'ote_zone'
  | 'trigger_break_start'
  | 'trigger_break_end';

export interface SmartSnapshotWindowResult {
  startIdx: number;
  endIdx: number;
  visibleBarCount: number;
  totalAvailableBars: number;
  rightPadBars: number;
  zoom: ChartZoomMode;
  yPaddingRatio: number;
  requiredEarliestIdx: number;
  desiredStartIdx: number;
  allAnchorsInFrame: boolean;
  missingAnchors: ChartAnchorName[];
  priorContextTruncated: boolean;
  historyStatus: ChartHistoryStatus;
  historyNotice: string | null;
}

/**
 * Exact Signal-Aware Full-Wave Auto-Framing (shared by renderOteChartPng and the JSON Analysis API):
 * Guarantees that for THIS EXACT signal:
 *   1) Origin pivot (zone.startIndex), wave extreme (zone.endIndex), OTE zone (0.618-0.786),
 *      and triggering BOS/CHoCH break line (triggerBreak.pivotIndex -> breakIndex) are ALL inside the frame
 *      with NO 320-bar or 520-bar truncation on long waves (e.g., TOTAL1).
 *   2) Automatically expands displayed candles for long waves and for `zoom: 'out'` / `minBars`.
 *   3) Explicitly reports `historyStatus` ('complete' | 'context_truncated' | 'insufficient') and
 *      `missingAnchors` when available candle history is too short — NEVER guesses another wave.
 */
export function computeSmartSnapshotWindow(
  candles: Candle[],
  analysis: StructureAnalysisResult,
  zone: OteZone,
  triggerBreak: StructureBreak | null,
  options?: ChartFramingOptions
): SmartSnapshotWindowResult {
  const zoom: ChartZoomMode = options?.zoom === 'out' ? 'out' : 'auto';
  const requestedMinBars =
    typeof options?.minBars === 'number' && Number.isFinite(options.minBars)
      ? Math.max(65, Math.min(2500, Math.round(options.minBars)))
      : null;

  const n = candles.length;
  if (n <= 0) {
    return {
      startIdx: 0,
      endIdx: 0,
      visibleBarCount: 0,
      totalAvailableBars: 0,
      rightPadBars: 14,
      zoom,
      yPaddingRatio: zoom === 'out' ? 0.15 : 0.12,
      requiredEarliestIdx: 0,
      desiredStartIdx: 0,
      allAnchorsInFrame: false,
      missingAnchors: ['origin_pivot', 'wave_extreme', 'ote_zone'],
      priorContextTruncated: true,
      historyStatus: 'insufficient',
      historyNotice: 'داده کندل برای رسم این سیگنال موجود نیست.',
    };
  }

  const lastIdx = n - 1;
  const earliestCandleTime = candles[0].time;
  const missingAnchors: ChartAnchorName[] = [];

  if (
    zone.startIndex < 0 ||
    zone.startIndex > lastIdx ||
    (Number.isFinite(zone.startTime) && zone.startTime > 0 && zone.startTime < earliestCandleTime)
  ) {
    missingAnchors.push('origin_pivot');
  }
  if (
    zone.endIndex < 0 ||
    zone.endIndex > lastIdx ||
    (Number.isFinite(zone.endTime) && zone.endTime > 0 && zone.endTime < earliestCandleTime)
  ) {
    missingAnchors.push('wave_extreme');
  }
  if (triggerBreak) {
    if (
      triggerBreak.pivotIndex < 0 ||
      triggerBreak.pivotIndex > lastIdx ||
      (Number.isFinite(triggerBreak.pivotTime) &&
        triggerBreak.pivotTime > 0 &&
        triggerBreak.pivotTime < earliestCandleTime)
    ) {
      missingAnchors.push('trigger_break_start');
    }
    if (
      triggerBreak.breakIndex < 0 ||
      triggerBreak.breakIndex > lastIdx ||
      (Number.isFinite(triggerBreak.breakTime) &&
        triggerBreak.breakTime > 0 &&
        triggerBreak.breakTime < earliestCandleTime)
    ) {
      missingAnchors.push('trigger_break_end');
    }
  }

  // Mandatory earliest index MUST include origin pivot, wave extreme, AND full triggering break line
  // with NO 320-bar drop or 520-bar cap!
  const mandatoryCandidates: number[] = [];
  if (zone.startIndex >= 0 && zone.startIndex <= lastIdx) mandatoryCandidates.push(zone.startIndex);
  if (zone.endIndex >= 0 && zone.endIndex <= lastIdx) mandatoryCandidates.push(zone.endIndex);
  if (triggerBreak) {
    if (triggerBreak.pivotIndex >= 0 && triggerBreak.pivotIndex <= lastIdx) {
      mandatoryCandidates.push(triggerBreak.pivotIndex);
    }
    if (triggerBreak.breakIndex >= 0 && triggerBreak.breakIndex <= lastIdx) {
      mandatoryCandidates.push(triggerBreak.breakIndex);
    }
  }

  const requiredEarliestIdx =
    mandatoryCandidates.length > 0 ? Math.min(...mandatoryCandidates) : Math.max(0, lastIdx - 129);

  // Optional enrichment: if viewing a nested sub-zone, include its nearby parent major zone when close
  let causeIdx = requiredEarliestIdx;
  const majorZone = analysis.oteZones.find((z) => z.scope === 'major') ?? null;
  if (
    majorZone &&
    majorZone !== zone &&
    majorZone.direction === zone.direction &&
    majorZone.startIndex >= 0 &&
    requiredEarliestIdx - majorZone.startIndex > 0 &&
    requiredEarliestIdx - majorZone.startIndex <= 180
  ) {
    const majorBreak = analysis.breaks.find((b) => b.id === majorZone.breakId) ?? null;
    const majorAnchor =
      majorBreak &&
      majorBreak.pivotIndex >= 0 &&
      requiredEarliestIdx - majorBreak.pivotIndex <= 220
        ? Math.min(majorZone.startIndex, majorBreak.pivotIndex)
        : majorZone.startIndex;
    if (majorAnchor < causeIdx) causeIdx = majorAnchor;
  }

  const signalSpan = Math.max(12, lastIdx - requiredEarliestIdx);
  const autoLeftPad = Math.max(8, Math.min(48, Math.round(signalSpan * 0.08)));
  const wideLeftPad = Math.max(16, Math.min(80, Math.round(signalSpan * 0.14)));
  const leftPad = zoom === 'out' ? wideLeftPad : autoLeftPad;

  // Absolute upper bound for startIdx so the earliest mandatory anchor always has left breathing room
  const mandatoryStartIdx = requiredEarliestIdx - leftPad;

  const majorPivotsBefore = analysis.pivots.filter(
    (p) => (p.tier ?? 'major') === 'major' && p.index < causeIdx - 1
  );
  const allPivotsBefore = analysis.pivots.filter((p) => p.index < causeIdx - 1);

  const pickLegsBack = (pivs: typeof analysis.pivots, legs: number): number | null => {
    if (pivs.length >= legs) return pivs[pivs.length - legs].index;
    if (pivs.length >= 1) return pivs[0].index;
    return null;
  };

  // Auto mode: include at least 2 prior structural legs when reasonably near the signal cause,
  // scaling context budget smoothly with signalSpan (no hard 320/520 truncation!)
  const autoContextBudget = Math.max(180, Math.round(signalSpan * 0.75));
  let autoContextIdx = pickLegsBack(majorPivotsBefore, 2);

  if (autoContextIdx === null || causeIdx - autoContextIdx > autoContextBudget) {
    const allTwoBack = pickLegsBack(allPivotsBefore, 2);
    const oneMajorBack = pickLegsBack(majorPivotsBefore, 1);
    if (allTwoBack !== null && causeIdx - allTwoBack <= autoContextBudget) {
      autoContextIdx = allTwoBack;
    } else if (
      oneMajorBack !== null &&
      causeIdx - oneMajorBack <= Math.round(autoContextBudget * 1.15)
    ) {
      autoContextIdx = oneMajorBack;
    } else {
      autoContextIdx = causeIdx - Math.min(90, Math.max(18, Math.round(signalSpan * 0.22)));
    }
  }

  const minReadableSpan = 65;
  let desiredStartIdx = Math.min(autoContextIdx - autoLeftPad, requiredEarliestIdx - autoLeftPad);
  if (lastIdx - desiredStartIdx < minReadableSpan) {
    desiredStartIdx = lastIdx - minReadableSpan;
  }

  // Wide / zoom=out mode: expand visibly (~1.9x auto span, at least +180 bars and >= 280 bars total,
  // or up to 5 prior structural pivots) while keeping the signal & macro context readable.
  if (zoom === 'out') {
    const autoSpan = Math.max(minReadableSpan, lastIdx - desiredStartIdx + 1);
    const wideTargetBars = Math.max(Math.round(autoSpan * 1.9), autoSpan + 180, 280);
    const wideMaxBars = Math.max(wideTargetBars, Math.round(autoSpan * 2.35));
    const fiveMajorBack = pickLegsBack(majorPivotsBefore, 5);
    const sixAllBack = pickLegsBack(allPivotsBefore, 6);
    const pivotCandidate =
      fiveMajorBack !== null && lastIdx - fiveMajorBack + 1 <= wideMaxBars
        ? fiveMajorBack - wideLeftPad
        : sixAllBack !== null && lastIdx - sixAllBack + 1 <= wideMaxBars
          ? sixAllBack - wideLeftPad
          : null;

    const targetStartByBars = lastIdx - wideTargetBars + 1;
    desiredStartIdx = Math.min(
      desiredStartIdx - Math.max(60, Math.round(signalSpan * 0.35)),
      targetStartByBars,
      mandatoryStartIdx,
      pivotCandidate ?? targetStartByBars
    );
  }

  // Honor explicit ?bars= minimum count without ever clipping mandatory anchors
  if (requestedMinBars !== null) {
    desiredStartIdx = Math.min(desiredStartIdx, lastIdx - requestedMinBars + 1, mandatoryStartIdx);
  }

  const startIdx = Math.max(0, Math.min(lastIdx, desiredStartIdx));
  const visibleBarCount = Math.max(1, lastIdx - startIdx + 1);

  // Verify every mandatory anchor is actually inside [startIdx, lastIdx]
  if (
    !missingAnchors.includes('origin_pivot') &&
    (zone.startIndex < startIdx || zone.startIndex > lastIdx)
  ) {
    missingAnchors.push('origin_pivot');
  }
  if (
    !missingAnchors.includes('wave_extreme') &&
    (zone.endIndex < startIdx || zone.endIndex > lastIdx)
  ) {
    missingAnchors.push('wave_extreme');
  }
  if (triggerBreak) {
    if (
      !missingAnchors.includes('trigger_break_start') &&
      (triggerBreak.pivotIndex < startIdx || triggerBreak.pivotIndex > lastIdx)
    ) {
      missingAnchors.push('trigger_break_start');
    }
    if (
      !missingAnchors.includes('trigger_break_end') &&
      (triggerBreak.breakIndex < startIdx || triggerBreak.breakIndex > lastIdx)
    ) {
      missingAnchors.push('trigger_break_end');
    }
  }

  const allAnchorsInFrame = missingAnchors.length === 0;
  const priorContextTruncated = desiredStartIdx < 0;
  const historyStatus: ChartHistoryStatus = !allAnchorsInFrame
    ? 'insufficient'
    : priorContextTruncated
      ? 'context_truncated'
      : 'complete';

  const historyNotice =
    historyStatus === 'insufficient'
      ? `تاریخچه کندل موجود (${n} کندل) برای نمایش کامل همه نقاط این سیگنال کافی نیست.`
      : historyStatus === 'context_truncated'
        ? `تمام نقاط اصلی سیگنال داخل قاب هستند، اما تاریخچه موجود (${n} کندل) در ابتدای چارت به سقف رسیده است.`
        : null;

  const rightPadBars =
    zoom === 'out'
      ? Math.max(18, Math.min(44, Math.round(visibleBarCount * 0.085)))
      : Math.max(14, Math.min(34, Math.round(visibleBarCount * 0.08)));

  return {
    startIdx,
    endIdx: lastIdx,
    visibleBarCount,
    totalAvailableBars: n,
    rightPadBars,
    zoom,
    yPaddingRatio: zoom === 'out' ? 0.15 : 0.12,
    requiredEarliestIdx,
    desiredStartIdx,
    allAnchorsInFrame,
    missingAnchors,
    priorContextTruncated,
    historyStatus,
    historyNotice,
  };
}

export type ZoneMatchStatus = 'exact' | 'origin_extended' | 'unavailable';

/**
 * Strictly matches an OTE zone by stable identity without guessing across different waves.
 * Priority:
 *   1) Exact match on (scope, kind, direction, startTime, endTime) === targetStableZoneId
 *   2) Same exact (scope, kind, direction, startTime) when wave extreme extended on live candles
 *      (ONLY if uniquely 1 candidate matches!)
 *   3) Otherwise returns null (unavailable) — NEVER attaches another zone with a similar label.
 */
export function matchOteZoneStrictly(
  symbol: string,
  timeframe: TimeframeId,
  zones: OteZone[],
  targetStableZoneId: string
): { zone: OteZone | null; matchStatus: ZoneMatchStatus; unavailableReason: string | null } {
  const exactMatches = zones.filter(
    (z) => buildStableZoneId(symbol, timeframe, z) === targetStableZoneId
  );
  if (exactMatches.length === 1) {
    return { zone: exactMatches[0], matchStatus: 'exact', unavailableReason: null };
  }
  if (exactMatches.length > 1) {
    return {
      zone: null,
      matchStatus: 'unavailable',
      unavailableReason: 'duplicate_zone_identity',
    };
  }

  const parsed = parseStableZoneId(targetStableZoneId);
  if (!parsed) {
    return {
      zone: null,
      matchStatus: 'unavailable',
      unavailableReason: 'invalid_stable_zone_id',
    };
  }

  const sameOriginMatches = zones.filter(
    (z) =>
      z.scope === parsed.scope &&
      z.kind === parsed.kind &&
      z.direction === parsed.direction &&
      z.startTime === parsed.startTime
  );
  if (sameOriginMatches.length === 1) {
    return {
      zone: sameOriginMatches[0],
      matchStatus: 'origin_extended',
      unavailableReason: null,
    };
  }
  if (sameOriginMatches.length > 1) {
    return {
      zone: null,
      matchStatus: 'unavailable',
      unavailableReason: 'ambiguous_origin_zones',
    };
  }

  return {
    zone: null,
    matchStatus: 'unavailable',
    unavailableReason: 'exact_zone_not_found',
  };
}

export interface AnalysisViewport {
  fromTime: number; // Unix seconds
  toTime: number; // Unix seconds
  visibleBarCount: number;
  totalAvailableBars: number;
  rightPadBars: number;
  zoom: ChartZoomMode;
  allAnchorsInFrame: boolean;
  historyStatus: ChartHistoryStatus;
  priorContextTruncated: boolean;
  missingAnchors: ChartAnchorName[];
  historyNotice: string | null;
  minPrice: number;
  maxPrice: number;
  paddedMinPrice: number;
  paddedMaxPrice: number;
  yPaddingRatio: number;
}

export interface AnalysisLiveCandle {
  time: number; // Unix seconds
  open: number;
  high: number;
  low: number;
  close: number;
  isBullish: boolean;
  retracementPct: number | null;
  touchLevel: 1 | 2 | 3 | null;
  touchLevelCode: string | null;
  touchType: 'inside' | 'wick' | null;
}

export interface AnalysisWaveAnchor {
  time: number; // Unix seconds
  price: number;
  priceFormatted: string;
  kind: 'high' | 'low';
  badgeText: string | null;
  hasLiquiditySweep?: boolean;
  sweepPrice?: number;
  sweepTime?: number;
  liqBadgeText?: string | null;
}

export interface AnalysisOteLevel {
  level: 1 | 2 | 3;
  ratio: 0.618 | 0.705 | 0.786;
  tag: '0.618' | '0.705' | '0.786';
  price: number;
  priceFormatted: string;
  isHitLevel: boolean;
  lineStyle: 'solid' | 'dashed';
}

export interface AnalysisOteZoneGeometry {
  stableZoneId: string;
  kind: 'BOS' | 'CHoCH';
  scope: 'major' | 'sub';
  label: OteLabel;
  displayLabel?: string;
  bosNumber?: number;
  direction: 'bullish' | 'bearish';
  boxStartTime: number; // Unix seconds (wave extreme time)
  boxEndTime: number; // Unix seconds (live candle time; extend right by extendRightBars)
  extendRightBars: number;
  fib618: number;
  fib705: number;
  fib786: number;
  zoneLow: number;
  zoneHigh: number;
  borderStyle: 'solid' | 'dashed';
  levels: AnalysisOteLevel[];
  colors: OteColorPalette;
  hasOriginLiquiditySweep?: boolean;
  originSweepPrice?: number;
  originSweepTime?: number;
  originHunt?: {
    kind: 'Liq' | 'BOS' | 'CHoCH';
    level: number;
    pivotTime: number;
    time: number;
    count: number;
  };
  returnHunt?: boolean;
  returnTime?: number;
  returnTurnTime?: number;
  returnPrice?: number;
}

export interface AnalysisBreakLine {
  id: string;
  type: BreakType;
  shortLabel: 'BOS' | 'CH M' | 'CH m' | 'Liq';
  badgeText: string;
  bosNumber?: number;
  direction: 'bullish' | 'bearish';
  level: number;
  levelFormatted: string;
  startTime: number; // Unix seconds (broken pivot time)
  endTime: number; // Unix seconds (break candle time)
  pivotId: string;
  bodyConfirmed: boolean;
  isTrigger: boolean;
  lineStyle: 'solid' | 'dashed';
  colorHex: string;
  drawLayer: 'above_candles' | 'behind_candles';
}

export interface AnalysisPendingTarget {
  kind: 'CHoCH M' | 'CHoCH m' | 'BOS' | 'BOS m';
  shortLabel: string;
  badgeText: string;
  bosNumber?: number;
  direction: 'bullish' | 'bearish';
  level: number;
  levelFormatted: string;
  startTime: number; // Unix seconds (anchor pivot time)
  pivotId: string;
  lineStyle: 'dashed';
  colorHex: string;
}

export interface AnalysisPivotMarker {
  id: string;
  time: number; // Unix seconds
  price: number;
  type: 'high' | 'low';
  label: PivotLabel;
  tier: 'major' | 'minor';
  isProtected: boolean;
  isOriginPivot: boolean;
  isWaveExtreme: boolean;
  colorHex: string;
}

export interface AnalysisWaveLegOverlay {
  id: string;
  startTime: number; // Unix seconds
  endTime: number; // Unix seconds
  startPrice: number;
  endPrice: number;
  direction: 'bullish' | 'bearish';
  power: number;
  bars: number;
  distancePct: number;
  isSignalImpulse: boolean;
  isSignalPullback: boolean;
  colorHex: string;
}

export interface AnalysisPowerCallout {
  label: string;
  value: number;
  startTime: number; // Unix seconds
  endTime: number; // Unix seconds
  startPrice: number;
  endPrice: number;
  bgHex: string;
  borderHex: string;
  textHex: string;
}

export interface AnalysisRenderRules {
  timestampUnit: typeof TIMESTAMP_UNIT;
  yPaddingRatio: number;
  showMidLevel705: boolean;
  majorZoneBorder: 'solid';
  subZoneBorder: 'dashed';
  oteBoxHorizontalRule: string;
  triggerBreakHighlight: boolean;
  originMarkerHighlight: boolean;
  liveCandleHighlightColorHex: string;
  hideWaveLegPowerWhenCalloutPresent: boolean;
  palette: OteColorPalette;
}

export interface ChartAnalysisGeometry {
  viewport: AnalysisViewport;
  liveCandle: AnalysisLiveCandle;
  wave: {
    origin: AnalysisWaveAnchor;
    extreme: AnalysisWaveAnchor;
    impulseGuideStyle: {
      dashed: true;
      colorHex: string;
    };
  };
  oteZone: AnalysisOteZoneGeometry;
  triggerBreak: AnalysisBreakLine | null;
  breaks: AnalysisBreakLine[];
  pendingTargets?: AnalysisPendingTarget[];
  pivots: AnalysisPivotMarker[];
  waveLegs: AnalysisWaveLegOverlay[];
  powerComparison: OtePowerComparison | null;
  powerCallouts: {
    impulse: AnalysisPowerCallout | null;
    pullback: AnalysisPowerCallout | null;
  };
  renderRules: AnalysisRenderRules;
}

export interface WitnessCandidateZoneSummary {
  stableZoneId: string;
  kind: 'BOS' | 'CHoCH';
  scope: 'major' | 'sub';
  label: OteLabel;
  bosNumber?: number;
  direction: 'bullish' | 'bearish';
  startTime: number; // Unix seconds
  endTime: number; // Unix seconds
  startPrice: number;
  endPrice: number;
  fib618: number;
  fib786: number;
  retracementPct: number;
}

export type WitnessAnalysisStatus =
  | 'in_ote'
  | 'waiting_ote'
  | 'conflict'
  | 'outside_ote'
  | 'ambiguous'
  | 'unavailable';

export interface WitnessPairAnalysis {
  status: WitnessAnalysisStatus;
  identificationStatus: 'exact' | 'ambiguous' | 'none' | 'unavailable';
  unavailableReason: string | null;
  symbol: string | null;
  ticker: string | null;
  faName: string | null;
  timeframe: TimeframeId;
  tfLabel: string;
  relation: 'same' | 'inverse' | null;
  expectedDirection: 'bullish' | 'bearish' | null;
  actualDirection: TrendDirection | null;
  price: number | null;
  priceFormatted: string | null;
  reasonFa: string;
  stableZoneId: string | null;
  retracementPct: number | null;
  geometry: ChartAnalysisGeometry | null;
  pendingOte: WitnessPendingOte | null;
  conflictingOte: WitnessCandidateZoneSummary | null;
  alternativeZones: WitnessCandidateZoneSummary[];
  candidateZones: WitnessCandidateZoneSummary[];
}

export type AnalysisCacheState =
  | 'confirmed_snapshot'
  | 'live_fresh'
  | 'prewarmed_cache'
  | 'warm_cache'
  | 'stale_fallback';

export interface AnalysisFreshnessInfo {
  cacheState: AnalysisCacheState;
  isFromCache: boolean;
  isStale: boolean;
  computedAtMs: number;
  ageMs: number;
  maxFreshAgeMs: number;
  scanAtMs: number | null;
  fallbackReason: string | null;
}

export interface SignalAnalysisResponse {
  ok: true;
  schemaVersion: typeof SIGNAL_ANALYSIS_SCHEMA_VERSION;
  timestampUnit: typeof TIMESTAMP_UNIT;
  metadataTimestampUnit: typeof METADATA_TIMESTAMP_UNIT;
  source: 'confirmed_snapshot' | 'live' | 'cached_stale';
  isFrozenSnapshot: boolean;
  analyzedAtMs: number;
  detectedAtMs: number | null;
  confirmedAtMs: number | null;
  decision: 'pending' | 'confirm' | 'reject';
  decisionNote: string | null;
  decisionSource: 'telegram' | 'ios' | 'web' | 'api' | null;
  freshness?: AnalysisFreshnessInfo;
  signal: {
    signalId: string;
    stableZoneId: string;
    symbol: string;
    ticker: string;
    faName: string;
    category: OteScanHit['category'];
    timeframe: TimeframeId;
    tfLabel: string;
    direction: 'bullish' | 'bearish';
    structureKind: 'BOS' | 'CHoCH';
    structureScope: 'major' | 'sub';
    label: OteLabel;
    bosNumber?: number;
    hasOriginLiquiditySweep?: boolean;
    originSweepPrice?: number;
    strategy?: SignalStrategyInfo;
    signalReason?: SignalReasonInfo;
    sensitivity: SensitivityMode;
    precision: number;
    minMove: number;
    status: 'available' | 'unavailable';
    zoneMatchStatus: ZoneMatchStatus;
    unavailableReason: string | null;
    confluenceSummary: OtePairConfluence | null;
    geometry: ChartAnalysisGeometry | null;
  };
  witness: WitnessPairAnalysis;
}

function getBreakShortLabel(type: BreakType): 'BOS' | 'CH M' | 'CH m' {
  if (type === 'BOS') return 'BOS';
  if (type === 'CHoCH M' || type === 'CHoCH') return 'CH M';
  return 'CH m';
}

function toBreakLine(
  brk: StructureBreak,
  symbol: string,
  isTrigger: boolean
): AnalysisBreakLine {
  const shortLabel = brk.bodyConfirmed ? getBreakShortLabel(brk.type) : 'Liq';
  const isCh = brk.type !== 'BOS';
  const colorHex = brk.direction === 'bullish' ? '#059669' : '#DC2626';
  const validBosNumber =
    brk.type === 'BOS' &&
    typeof brk.bosNumber === 'number' &&
    Number.isInteger(brk.bosNumber) &&
    brk.bosNumber >= 1
      ? brk.bosNumber
      : undefined;
  const displayShort = validBosNumber !== undefined ? `BOS ${validBosNumber}` : shortLabel;
  return {
    id: brk.id,
    type: brk.type,
    shortLabel,
    badgeText: brk.sweptLevel ? `Liq · ${brk.sweptLevel}` : isTrigger ? `${displayShort} BREAK` : displayShort,
    ...(validBosNumber !== undefined ? { bosNumber: validBosNumber } : {}),
    direction: brk.direction,
    level: brk.level,
    levelFormatted: formatPrice(brk.level, symbol),
    startTime: brk.pivotTime,
    endTime: brk.breakTime,
    pivotId: brk.pivotId,
    bodyConfirmed: brk.bodyConfirmed,
    isTrigger,
    lineStyle: isTrigger ? (isCh ? 'dashed' : 'solid') : 'dashed',
    colorHex: brk.bodyConfirmed ? colorHex : '#D97706',
    drawLayer: isTrigger ? 'above_candles' : 'behind_candles',
  };
}

/**
 * Pure geometry builder producing the EXACT structured chart overlay data that renderOteChartPng draws.
 * Every coordinate uses Unix seconds (`time`) + exact price (`price`) so iOS charts align 1:1 with `/api/klines`.
 */
export function buildChartAnalysisGeometry(params: {
  candles: Candle[];
  analysis: StructureAnalysisResult;
  zone: OteZone;
  symDef: SymbolDefinition;
  timeframe: TimeframeId;
  touchLevel?: 1 | 2 | 3 | null;
  retracementPct?: number | null;
  touchType?: 'inside' | 'wick' | null;
  framing?: ChartFramingOptions;
}): ChartAnalysisGeometry | null {
  const { candles, analysis, zone, symDef, timeframe } = params;
  if (!candles.length) return null;

  const latestIdx = candles.length - 1;
  const latest = candles[latestIdx];
  const triggerBreak = findTriggerBreak(analysis, zone);

  const windowInfo = computeSmartSnapshotWindow(
    candles,
    analysis,
    zone,
    triggerBreak,
    params.framing
  );
  const { startIdx, rightPadBars } = windowInfo;
  const visibleBars = candles.slice(startIdx);
  if (!visibleBars.length) return null;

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
    return null;
  }

  const yPaddingRatio = windowInfo.yPaddingRatio;
  const priceRange = maxPrice - minPrice;
  const yPad = priceRange * yPaddingRatio;
  const paddedMinPrice = minPrice - yPad;
  const paddedMaxPrice = maxPrice + yPad;

  const pal = getOteColors(zone.kind, zone.direction);
  const isBull = zone.direction === 'bullish';
  const fib705 = (zone.fib618 + zone.fib786) / 2;
  const zoneLow = Math.min(zone.fib618, zone.fib786);
  const zoneHigh = Math.max(zone.fib618, zone.fib786);

  // Derive live retracement & touch status from candles if not explicitly passed
  const span = Math.abs(zone.endPrice - zone.startPrice);
  const isInsideClose = latest.close >= zoneLow && latest.close <= zoneHigh;
  const isWickTouch = latest.low <= zoneHigh && latest.high >= zoneLow;
  const computedTouchType: 'inside' | 'wick' | null =
    params.touchType !== undefined
      ? params.touchType
      : isInsideClose
        ? 'inside'
        : isWickTouch
          ? 'wick'
          : null;

  let retracementPct: number | null =
    typeof params.retracementPct === 'number' && Number.isFinite(params.retracementPct)
      ? Number(params.retracementPct.toFixed(1))
      : null;
  if (retracementPct === null && span > 1e-12 && computedTouchType !== null) {
    const refPrice = isBull
      ? isInsideClose
        ? latest.close
        : Math.min(zoneHigh, Math.max(zoneLow, latest.low))
      : isInsideClose
        ? latest.close
        : Math.min(zoneHigh, Math.max(zoneLow, latest.high));
    const rawPct = isBull
      ? ((zone.endPrice - refPrice) / span) * 100
      : ((refPrice - zone.endPrice) / span) * 100;
    retracementPct = Number(Math.max(0, Math.min(100, rawPct)).toFixed(1));
  }

  const touchLevel: 1 | 2 | 3 | null =
    params.touchLevel === 1 || params.touchLevel === 2 || params.touchLevel === 3
      ? params.touchLevel
      : retracementPct !== null
        ? retracementPct >= 78.0
          ? 3
          : retracementPct >= 70.0 && (timeframe === '4h' || timeframe === '1d')
            ? 2
            : 1
        : null;

  const touchLevelCode =
    touchLevel === 3
      ? 'L3 · 0.786'
      : touchLevel === 2
        ? 'L2 · 0.705'
        : touchLevel === 1
          ? 'L1 · 0.618'
          : null;

  const stableZoneId = buildStableZoneId(symDef.id, timeframe, zone);
  const originTime =
    Number.isFinite(zone.startTime) && zone.startTime > 0
      ? zone.startTime
      : (candles[zone.startIndex]?.time ?? 0);
  const extremeTime =
    Number.isFinite(zone.endTime) && zone.endTime > 0
      ? zone.endTime
      : (candles[zone.endIndex]?.time ?? 0);

  if (!originTime || !extremeTime) return null;

  const triggerBreakOverlay = triggerBreak ? toBreakLine(triggerBreak, symDef.id, true) : null;

  const visibleBreaks: AnalysisBreakLine[] = [];
  for (const brk of analysis.breaks) {
    if (brk.isLowerTfOverlay || (!brk.bodyConfirmed && !brk.sweptLevel)) continue;
    if (brk.breakIndex < startIdx || brk.pivotIndex > latestIdx) continue;
    if (brk.pivotTime <= 0 || brk.breakTime <= 0) continue;
    const isTrig = Boolean(triggerBreak && brk.id === triggerBreak.id);
    visibleBreaks.push(toBreakLine(brk, symDef.id, isTrig));
  }
  // Ensure trigger break is always included in breaks list if visible
  if (
    triggerBreakOverlay &&
    triggerBreak &&
    triggerBreak.breakIndex >= startIdx &&
    triggerBreak.pivotIndex <= latestIdx &&
    !visibleBreaks.some((b) => b.id === triggerBreakOverlay.id)
  ) {
    visibleBreaks.push(triggerBreakOverlay);
  }

  const visiblePivots: AnalysisPivotMarker[] = [];
  for (const piv of analysis.pivots) {
    if (piv.index < startIdx || piv.index > latestIdx) continue;
    if (!piv.time) continue;
    visiblePivots.push({
      id: piv.id,
      time: piv.time,
      price: piv.price,
      type: piv.type,
      label: piv.label,
      tier: piv.tier ?? 'major',
      isProtected: piv.isProtected,
      isOriginPivot: piv.time === originTime && Math.abs(piv.price - zone.startPrice) <= Math.max(1e-12, priceRange * 0.002),
      isWaveExtreme: piv.time === extremeTime && Math.abs(piv.price - zone.endPrice) <= Math.max(1e-12, priceRange * 0.002),
      colorHex: piv.type === 'high' ? '#F23645' : '#089981',
    });
  }

  const visibleWaveLegs: AnalysisWaveLegOverlay[] = [];
  for (const leg of analysis.waveLegs) {
    if (leg.endIndex < startIdx || leg.startIndex > latestIdx) continue;
    if (!leg.startTime || !leg.endTime) continue;
    const isSignalImpulse =
      leg.startTime === originTime && leg.endTime === extremeTime;
    const isSignalPullback =
      leg.startTime === extremeTime && leg.endIndex >= latestIdx - 3;
    visibleWaveLegs.push({
      id: leg.id,
      startTime: leg.startTime,
      endTime: leg.endTime,
      startPrice: leg.startPrice,
      endPrice: leg.endPrice,
      direction: leg.direction,
      power: Number(leg.power.toFixed(2)),
      bars: leg.bars,
      distancePct: Number(leg.distancePct.toFixed(2)),
      isSignalImpulse,
      isSignalPullback,
      colorHex: leg.direction === 'bullish' ? '#047857' : '#DC2626',
    });
  }

  const powerComparison = zone.comparison ?? null;
  const impulseCallout: AnalysisPowerCallout | null = powerComparison
    ? {
        label: `IMP ${powerComparison.impulsePower.toFixed(1)}`,
        value: Number(powerComparison.impulsePower.toFixed(2)),
        startTime: originTime,
        endTime: extremeTime,
        startPrice: zone.startPrice,
        endPrice: zone.endPrice,
        bgHex: '#ECFDF5',
        borderHex: '#059669',
        textHex: '#065F46',
      }
    : null;
  const pullbackCallout: AnalysisPowerCallout | null =
    powerComparison && latest.time > extremeTime
      ? {
          label: `PB ${powerComparison.pullbackPower.toFixed(1)}`,
          value: Number(powerComparison.pullbackPower.toFixed(2)),
          startTime: zone.returnIndex == null ? extremeTime : candles[zone.returnIndex].time,
          endTime: latest.time,
          startPrice: zone.returnPrice ?? zone.endPrice,
          endPrice: latest.close,
          bgHex: '#FFF7ED',
          borderHex: '#EA580C',
          textHex: '#9A3412',
        }
      : null;

  const levels: AnalysisOteLevel[] = [
    {
      level: 1,
      ratio: 0.618,
      tag: '0.618',
      price: zone.fib618,
      priceFormatted: formatPrice(zone.fib618, symDef.id),
      isHitLevel: touchLevel === 1,
      lineStyle: 'solid',
    },
    {
      level: 2,
      ratio: 0.705,
      tag: '0.705',
      price: fib705,
      priceFormatted: formatPrice(fib705, symDef.id),
      isHitLevel: touchLevel === 2,
      lineStyle: 'dashed',
    },
    {
      level: 3,
      ratio: 0.786,
      tag: '0.786',
      price: zone.fib786,
      priceFormatted: formatPrice(zone.fib786, symDef.id),
      isHitLevel: touchLevel === 3,
      lineStyle: 'solid',
    },
  ];

  return {
    viewport: {
      fromTime: visibleBars[0].time,
      toTime: latest.time,
      visibleBarCount: visibleBars.length,
      totalAvailableBars: windowInfo.totalAvailableBars,
      rightPadBars,
      zoom: windowInfo.zoom,
      allAnchorsInFrame: windowInfo.allAnchorsInFrame,
      historyStatus: windowInfo.historyStatus,
      priorContextTruncated: windowInfo.priorContextTruncated,
      missingAnchors: windowInfo.missingAnchors,
      historyNotice: windowInfo.historyNotice,
      minPrice,
      maxPrice,
      paddedMinPrice,
      paddedMaxPrice,
      yPaddingRatio,
    },
    liveCandle: {
      time: latest.time,
      open: latest.open,
      high: latest.high,
      low: latest.low,
      close: latest.close,
      isBullish: latest.close >= latest.open,
      retracementPct,
      touchLevel,
      touchLevelCode,
      touchType: computedTouchType,
    },
    wave: {
      origin: {
        time: originTime,
        price: zone.startPrice,
        priceFormatted: formatPrice(zone.startPrice, symDef.id),
        kind: isBull ? 'low' : 'high',
        badgeText: `ORIGIN ${formatPrice(zone.startPrice, symDef.id)}`,
        ...(zone.hasOriginLiquiditySweep === true
          ? {
              hasLiquiditySweep: true,
              ...(typeof zone.originSweepPrice === 'number' && Number.isFinite(zone.originSweepPrice)
                ? { sweepPrice: zone.originSweepPrice }
                : {}),
              ...(typeof zone.originSweepTime === 'number' && zone.originSweepTime > 0
                ? { sweepTime: zone.originSweepTime }
                : {}),
              liqBadgeText: zone.originHunt?.kind ?? 'Liq',
            }
          : {}),
      },
      extreme: {
        time: extremeTime,
        price: zone.endPrice,
        priceFormatted: formatPrice(zone.endPrice, symDef.id),
        kind: isBull ? 'high' : 'low',
        badgeText: null,
      },
      impulseGuideStyle: {
        dashed: true,
        colorHex: pal.line,
      },
    },
    oteZone: (() => {
      const rawZoneBosNum =
        zone.kind === 'BOS'
          ? (zone.bosNumber ?? (triggerBreak?.type === 'BOS' ? triggerBreak.bosNumber : undefined))
          : undefined;
      const zoneBosNumber =
        typeof rawZoneBosNum === 'number' && Number.isInteger(rawZoneBosNum) && rawZoneBosNum >= 1
          ? rawZoneBosNum
          : undefined;
      const displayLabel =
        zoneBosNumber !== undefined ? `${zone.label} ${zoneBosNumber}` : zone.label;
      return {
        stableZoneId,
        kind: zone.kind,
        scope: zone.scope,
        label: zone.label,
        displayLabel,
        ...(zoneBosNumber !== undefined ? { bosNumber: zoneBosNumber } : {}),
        direction: zone.direction,
        boxStartTime: extremeTime,
        boxEndTime: latest.time,
        extendRightBars: Math.max(10, rightPadBars - 2),
        fib618: zone.fib618,
        fib705,
        fib786: zone.fib786,
        zoneLow,
        zoneHigh,
        borderStyle: zone.scope === 'sub' ? 'dashed' : 'solid',
        levels,
        colors: pal,
        ...(zone.hasOriginLiquiditySweep === true
          ? {
              hasOriginLiquiditySweep: true,
              ...(typeof zone.originSweepPrice === 'number' && Number.isFinite(zone.originSweepPrice)
                ? { originSweepPrice: zone.originSweepPrice }
                : {}),
              ...(typeof zone.originSweepTime === 'number' && zone.originSweepTime > 0
                ? { originSweepTime: zone.originSweepTime }
                : {}),
              ...(zone.originHunt ? { originHunt: zone.originHunt } : {}),
            }
          : {}),
        ...(zone.returnHunt === true
          ? {
              returnHunt: true,
              ...(typeof zone.returnTime === 'number' && zone.returnTime > 0
                ? { returnTime: zone.returnTime }
                : {}),
              ...(typeof zone.returnIndex === 'number' && candles[zone.returnIndex]
                ? { returnTurnTime: candles[zone.returnIndex].time }
                : {}),
              ...(typeof zone.returnPrice === 'number' && Number.isFinite(zone.returnPrice)
                ? { returnPrice: zone.returnPrice }
                : {}),
            }
          : {}),
      };
    })(),
    triggerBreak: triggerBreakOverlay,
    breaks: visibleBreaks,
    pendingTargets: [
      analysis.pendingMajorChoch,
      analysis.pendingMinorChoch,
      analysis.pendingMajorBos,
      analysis.pendingMinorBos,
    ]
      .filter((t): t is NonNullable<typeof t> => Boolean(t && t.pivotTime > 0 && Number.isFinite(t.level)))
      .map((t): AnalysisPendingTarget => {
        const validBosNum =
          (t.kind === 'BOS' || t.kind === 'BOS m') &&
          typeof t.bosNumber === 'number' &&
          Number.isInteger(t.bosNumber) &&
          t.bosNumber >= 1
            ? t.bosNumber
            : undefined;
        const shortLabel =
          t.kind === 'CHoCH M'
            ? 'CH M'
            : t.kind === 'CHoCH m'
              ? 'CH m'
              : validBosNum !== undefined
                ? `${t.kind} ${validBosNum}`
                : t.kind;
        return {
          kind: t.kind,
          shortLabel,
          badgeText: shortLabel,
          ...(validBosNum !== undefined ? { bosNumber: validBosNum } : {}),
          direction: t.direction,
          level: t.level,
          levelFormatted: formatPrice(t.level, symDef.id),
          startTime: t.pivotTime,
          pivotId: t.pivotId,
          lineStyle: 'dashed',
          colorHex: t.direction === 'bullish' ? '#059669' : '#DC2626',
        };
      }),
    pivots: visiblePivots,
    waveLegs: visibleWaveLegs,
    powerComparison,
    powerCallouts: {
      impulse: impulseCallout,
      pullback: pullbackCallout,
    },
    renderRules: {
      timestampUnit: TIMESTAMP_UNIT,
      yPaddingRatio,
      showMidLevel705: true,
      majorZoneBorder: 'solid',
      subZoneBorder: 'dashed',
      oteBoxHorizontalRule:
        'Start horizontally at wave.extreme.time; extend right to liveCandle.time + extendRightBars',
      triggerBreakHighlight: true,
      originMarkerHighlight: true,
      liveCandleHighlightColorHex: '#F59E0B',
      hideWaveLegPowerWhenCalloutPresent: true,
      palette: pal,
    },
  };
}

function toWitnessCandidateSummary(
  symbol: string,
  timeframe: TimeframeId,
  z: OteZone,
  retracementPct: number
): WitnessCandidateZoneSummary {
  return {
    stableZoneId: buildStableZoneId(symbol, timeframe, z),
    kind: z.kind,
    scope: z.scope,
    label: z.label,
    ...(z.kind === 'BOS' && typeof z.bosNumber === 'number' && z.bosNumber >= 1
      ? { bosNumber: z.bosNumber }
      : {}),
    direction: z.direction,
    startTime: z.startTime,
    endTime: z.endTime,
    startPrice: z.startPrice,
    endPrice: z.endPrice,
    fib618: z.fib618,
    fib786: z.fib786,
    retracementPct: Number(retracementPct.toFixed(1)),
  };
}

/**
 * Pure witness-pair evaluator returning full witness status, reason, and exact chart geometry
 * when the witness pair is unambiguously inside a matching OTE zone.
 * Handles multiple simultaneous OTE zones explicitly and marks status='ambiguous' when
 * deterministic disambiguation is not possible (never silently guesses).
 */
export function buildWitnessPairAnalysis(params: {
  primaryDirection: 'bullish' | 'bearish';
  timeframe: TimeframeId;
  relation: 'same' | 'inverse' | null;
  witnessDef: SymbolDefinition | null;
  witnessCandles: Candle[] | null;
  witnessAnalysis: StructureAnalysisResult | null;
  expectedPairOteLabel?: OteLabel | null;
}): WitnessPairAnalysis {
  const { primaryDirection, timeframe, relation, witnessDef, witnessCandles, witnessAnalysis } = params;
  const tfLabel = TIMEFRAME_LABELS[timeframe] ?? timeframe;
  const dirFa = (d: 'bullish' | 'bearish') => (d === 'bullish' ? 'خرید' : 'فروش');
  const moveFa = (d: 'bullish' | 'bearish') => (d === 'bullish' ? 'صعود' : 'ریزش');
  const trendFa = (t: TrendDirection) => (t === 'bullish' ? 'صعودی' : t === 'bearish' ? 'نزولی' : 'خنثی');

  if (!relation || !witnessDef) {
    return {
      status: 'unavailable',
      identificationStatus: 'unavailable',
      unavailableReason: 'no_related_pair',
      symbol: null,
      ticker: null,
      faName: null,
      timeframe,
      tfLabel,
      relation: null,
      expectedDirection: null,
      actualDirection: null,
      price: null,
      priceFormatted: null,
      reasonFa: 'برای این نماد جفت گواه مکمل تعریف نشده است.',
      stableZoneId: null,
      retracementPct: null,
      geometry: null,
      pendingOte: null,
      conflictingOte: null,
      alternativeZones: [],
      candidateZones: [],
    };
  }

  const expectedDirection: 'bullish' | 'bearish' =
    relation === 'inverse'
      ? primaryDirection === 'bullish'
        ? 'bearish'
        : 'bullish'
      : primaryDirection;

  if (!witnessCandles || witnessCandles.length < 40 || !witnessAnalysis) {
    return {
      status: 'unavailable',
      identificationStatus: 'unavailable',
      unavailableReason: 'insufficient_witness_candle_data',
      symbol: witnessDef.id,
      ticker: witnessDef.ticker,
      faName: witnessDef.faName,
      timeframe,
      tfLabel,
      relation,
      expectedDirection,
      actualDirection: null,
      price: null,
      priceFormatted: null,
      reasonFa: `داده کندل کافی برای بررسی جفت گواه ${witnessDef.ticker} در دسترس نیست.`,
      stableZoneId: null,
      retracementPct: null,
      geometry: null,
      pendingOte: null,
      conflictingOte: null,
      alternativeZones: [],
      candidateZones: [],
    };
  }

  const latest = witnessCandles[witnessCandles.length - 1];
  const price = latest.close;
  const priceFormatted = formatPrice(price, witnessDef.id);
  const { witnessZones, activeOtes, pendingOtes } = evaluateWitnessOte(
    witnessCandles,
    witnessAnalysis
  );

  // Pair each active WitnessOteSnapshot with its exact OteZone by (direction, startIndex, endIndex, kind, scope)
  const activeEntries: Array<{ zone: OteZone; retracementPct: number }> = [];
  const usedZoneKeys = new Set<string>();
  for (const snap of activeOtes) {
    const matched = witnessZones.find(
      (z) =>
        z.direction === snap.direction &&
        z.kind === snap.kind &&
        z.scope === snap.scope &&
        z.startIndex === snap.startIndex &&
        z.endIndex === snap.endIndex
    );
    if (!matched) continue;
    const stableId = buildStableZoneId(witnessDef.id, timeframe, matched);
    if (usedZoneKeys.has(stableId)) continue;
    usedZoneKeys.add(stableId);
    activeEntries.push({ zone: matched, retracementPct: snap.retracementPct });
  }

  const matchingActive = activeEntries.filter((e) => e.zone.direction === expectedDirection);
  const conflictingActive = activeEntries.filter((e) => e.zone.direction !== expectedDirection);
  const matchingPending = pendingOtes.find((p) => p.direction === expectedDirection) ?? null;

  // Case 1: One or more active witness OTEs in the expected confirming direction
  if (matchingActive.length === 1) {
    const chosen = matchingActive[0];
    const stableZoneId = buildStableZoneId(witnessDef.id, timeframe, chosen.zone);
    const geometry = buildChartAnalysisGeometry({
      candles: witnessCandles,
      analysis: witnessAnalysis,
      zone: chosen.zone,
      symDef: witnessDef,
      timeframe,
      retracementPct: chosen.retracementPct,
    });
    const pct = Math.round(chosen.retracementPct);
    const reasonFa =
      relation === 'inverse'
        ? `گواه معکوس قوی: ${witnessDef.ticker} در ناحیه ${chosen.zone.label} ${dirFa(chosen.zone.direction)} (${pct}%) — جای مناسب ${moveFa(primaryDirection)}`
        : `گواه قوی جفت‌ارز: ${witnessDef.ticker} هم در ناحیه ${chosen.zone.label} ${dirFa(chosen.zone.direction)} (${pct}%) است — جای مناسب ${moveFa(primaryDirection)}`;

    return {
      status: geometry ? 'in_ote' : 'unavailable',
      identificationStatus: geometry ? 'exact' : 'unavailable',
      unavailableReason: geometry ? null : 'witness_geometry_unavailable',
      symbol: witnessDef.id,
      ticker: witnessDef.ticker,
      faName: witnessDef.faName,
      timeframe,
      tfLabel,
      relation,
      expectedDirection,
      actualDirection: chosen.zone.direction,
      price,
      priceFormatted,
      reasonFa,
      stableZoneId,
      retracementPct: Number(chosen.retracementPct.toFixed(1)),
      geometry,
      pendingOte: null,
      conflictingOte: null,
      alternativeZones: [],
      candidateZones: [
        toWitnessCandidateSummary(witnessDef.id, timeframe, chosen.zone, chosen.retracementPct),
      ],
    };
  }

  if (matchingActive.length > 1) {
    // Multiple simultaneous confirming OTE zones on the witness pair!
    // Try strict disambiguation:
    //   1) If expectedPairOteLabel uniquely selects 1 zone -> exact match + expose alternativeZones
    //   2) If there is exactly 1 major + 1 sub (nested Major/Minor) -> still check if ambiguous when >1 share same scope
    const candidateZones = matchingActive.map((e) =>
      toWitnessCandidateSummary(witnessDef.id, timeframe, e.zone, e.retracementPct)
    );

    let disambiguated: { zone: OteZone; retracementPct: number } | null = null;
    if (params.expectedPairOteLabel) {
      const byLabel = matchingActive.filter((e) => e.zone.label === params.expectedPairOteLabel);
      if (byLabel.length === 1) {
        disambiguated = byLabel[0];
      }
    }

    if (disambiguated) {
      const chosenId = buildStableZoneId(witnessDef.id, timeframe, disambiguated.zone);
      const geometry = buildChartAnalysisGeometry({
        candles: witnessCandles,
        analysis: witnessAnalysis,
        zone: disambiguated.zone,
        symDef: witnessDef,
        timeframe,
        retracementPct: disambiguated.retracementPct,
      });
      const pct = Math.round(disambiguated.retracementPct);
      return {
        status: geometry ? 'in_ote' : 'unavailable',
        identificationStatus: geometry ? 'exact' : 'unavailable',
        unavailableReason: geometry ? null : 'witness_geometry_unavailable',
        symbol: witnessDef.id,
        ticker: witnessDef.ticker,
        faName: witnessDef.faName,
        timeframe,
        tfLabel,
        relation,
        expectedDirection,
        actualDirection: disambiguated.zone.direction,
        price,
        priceFormatted,
        reasonFa:
          relation === 'inverse'
            ? `گواه معکوس قوی: ${witnessDef.ticker} در ناحیه ${disambiguated.zone.label} ${dirFa(disambiguated.zone.direction)} (${pct}%) (هم‌زمان با ${candidateZones.length - 1} ناحیه OTE دیگر)`
            : `گواه قوی جفت‌ارز: ${witnessDef.ticker} در ناحیه ${disambiguated.zone.label} ${dirFa(disambiguated.zone.direction)} (${pct}%) (هم‌زمان با ${candidateZones.length - 1} ناحیه OTE دیگر)`,
        stableZoneId: chosenId,
        retracementPct: Number(disambiguated.retracementPct.toFixed(1)),
        geometry,
        pendingOte: null,
        conflictingOte: null,
        alternativeZones: candidateZones.filter((c) => c.stableZoneId !== chosenId),
        candidateZones,
      };
    }

    // Cannot uniquely disambiguate -> explicitly report status = 'ambiguous' and DO NOT guess geometry!
    return {
      status: 'ambiguous',
      identificationStatus: 'ambiguous',
      unavailableReason: 'multiple_active_witness_ote_zones',
      symbol: witnessDef.id,
      ticker: witnessDef.ticker,
      faName: witnessDef.faName,
      timeframe,
      tfLabel,
      relation,
      expectedDirection,
      actualDirection: expectedDirection,
      price,
      priceFormatted,
      reasonFa: `تشخیص قطعی ناحیه گواه ممکن نیست: برای ${witnessDef.ticker} در تایم‌فریم ${tfLabel} هم‌زمان ${candidateZones.length} ناحیه OTE فعال در جهت ${dirFa(expectedDirection)} وجود دارد.`,
      stableZoneId: null,
      retracementPct: null,
      geometry: null,
      pendingOte: null,
      conflictingOte: null,
      alternativeZones: candidateZones,
      candidateZones,
    };
  }

  // Case 2: Conflicting active OTE on witness pair
  if (conflictingActive.length > 0) {
    const conf = conflictingActive[0];
    const confSummary = toWitnessCandidateSummary(
      witnessDef.id,
      timeframe,
      conf.zone,
      conf.retracementPct
    );
    return {
      status: 'conflict',
      identificationStatus: 'none',
      unavailableReason: null,
      symbol: witnessDef.id,
      ticker: witnessDef.ticker,
      faName: witnessDef.faName,
      timeframe,
      tfLabel,
      relation,
      expectedDirection,
      actualDirection: conf.zone.direction,
      price,
      priceFormatted,
      reasonFa:
        relation === 'inverse'
          ? `مخالف (معکوس): ${witnessDef.ticker} در ${conf.zone.label} ${dirFa(conf.zone.direction)} است — مخالف جهت سیگنال.`
          : `مخالف: ${witnessDef.ticker} در ناحیه مخالف (${conf.zone.label} ${dirFa(conf.zone.direction)}) قرار دارد.`,
      stableZoneId: null,
      retracementPct: null,
      geometry: null,
      pendingOte: null,
      conflictingOte: confSummary,
      alternativeZones: [],
      candidateZones: [],
    };
  }

  // Case 3: Matching OTE exists on witness pair, but live price has NOT reached it yet (strict v47 rule: NOT confirmed)
  if (matchingPending) {
    return {
      status: 'waiting_ote',
      identificationStatus: 'none',
      unavailableReason: null,
      symbol: witnessDef.id,
      ticker: witnessDef.ticker,
      faName: witnessDef.faName,
      timeframe,
      tfLabel,
      relation,
      expectedDirection,
      actualDirection: witnessAnalysis.trend,
      price,
      priceFormatted,
      reasonFa:
        relation === 'inverse'
          ? `گواه نیست: ${witnessDef.ticker} (معکوس) هنوز به ناحیه ${matchingPending.label} ${dirFa(matchingPending.direction)} نرسیده است.`
          : `گواه نیست: ${witnessDef.ticker} هنوز به ناحیه ${matchingPending.label} ${dirFa(matchingPending.direction)} نرسیده است (فاصله ${Math.round(matchingPending.distancePct)}%).`,
      stableZoneId: null,
      retracementPct: null,
      geometry: null,
      pendingOte: matchingPending,
      conflictingOte: null,
      alternativeZones: [],
      candidateZones: [],
    };
  }

  // Case 4: Witness pair is outside OTE
  return {
    status: 'outside_ote',
    identificationStatus: 'none',
    unavailableReason: null,
    symbol: witnessDef.id,
    ticker: witnessDef.ticker,
    faName: witnessDef.faName,
    timeframe,
    tfLabel,
    relation,
    expectedDirection,
    actualDirection: witnessAnalysis.trend,
    price,
    priceFormatted,
    reasonFa:
      relation === 'inverse'
        ? `گواه نیست: ${witnessDef.ticker} (معکوس) خارج از ناحیه OTE ${dirFa(expectedDirection)} است (روند ${trendFa(witnessAnalysis.trend)}).`
        : `گواه نیست: ${witnessDef.ticker} در این تایم‌فریم خارج از ناحیه OTE ${dirFa(expectedDirection)} است (روند ${trendFa(witnessAnalysis.trend)}).`,
    stableZoneId: null,
    retracementPct: null,
    geometry: null,
    pendingOte: null,
    conflictingOte: null,
    alternativeZones: [],
    candidateZones: [],
  };
}
