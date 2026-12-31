import type {
  SignalReasonInfo,
  SignalStrategyInfo,
} from '../engine/signalStrategy.ts';
import type { ChartAnalysisGeometry } from '../engine/signalAnalysis.ts';

export type SymbolId = string;

export type TimeframeId = '5m' | '15m' | '30m' | '4h' | '1d' | '1w' | '1M';

export type SensitivityMode = 'strict' | 'balanced' | 'internal';

export type DataSourceMode = 'cycle' | 'live';

export type TrendDirection = 'bullish' | 'bearish' | 'transition';

export interface Candle {
  time: number; // Unix seconds
  open: number;
  high: number;
  low: number;
  close: number;
  volume: number;
}

export type PivotLabel = 'HH' | 'HL' | 'LH' | 'LL' | 'SH' | 'SL';

export interface SwingPivot {
  id: string;
  index: number;
  time: number;
  price: number;
  type: 'high' | 'low';
  label: PivotLabel;
  regime: 'bullish' | 'bearish';
  tier?: 'major' | 'minor';
  isProtected: boolean;
  displacementPct: number;
  displacementAtr: number;
}

export interface ProjectedPivotOverlay {
  id: string;
  logicalIndex: number;
  price: number;
  type: 'high' | 'low';
  regime: 'bullish' | 'bearish';
  tier: 'major' | 'minor';
  isProtected: boolean;
  isLowerTf: boolean;
}

export type BreakType = 'BOS' | 'CHoCH' | 'CHoCH M' | 'CHoCH m' | 'CHoCH / Liq';

export interface StructureBreak {
  sweptLevel?: 'CHoCH M' | 'CHoCH m' | 'BOS';
  id: string;
  type: BreakType;
  direction: 'bullish' | 'bearish';
  pivotId: string;
  pivotIndex: number;
  pivotTime: number;
  breakIndex: number;
  breakTime: number;
  level: number;
  breakClose: number;
  breakWick: number;
  bodyConfirmed: boolean; // true = candle body closed beyond level; false = wick-only liquidity sweep
  note: string;
  approxTf?: string;
  sourceTf?: TimeframeId;
  isLowerTfOverlay?: boolean;
  isConfluence?: boolean;
  isInternal?: boolean;
  bosNumber?: number;
}

export type PendingTargetKind = 'CHoCH M' | 'CHoCH m' | 'BOS' | 'BOS m';

export interface PendingChochTarget {
  kind: PendingTargetKind;
  direction: 'bullish' | 'bearish';
  pivotId: string;
  pivotIndex: number;
  pivotTime: number;
  level: number;
  approxTf?: string;
  sourceTf?: TimeframeId;
  isLowerTfOverlay?: boolean;
  isConfluence?: boolean;
  bosNumber?: number;
}

export interface CycleFrame {
  id: string;
  label: string;
  direction: 'bullish' | 'bearish';
  kind?: 'macro' | 'pullback';
  startIndex: number;
  endIndex: number;
  high: number;
  low: number;
}

export interface HtfLevel {
  id: string;
  timeframe: TimeframeId;
  price: number;
  label: string;
  kind: 'protected-high' | 'protected-low' | 'break-level';
  direction: 'bullish' | 'bearish';
}

export interface WaveLegPower {
  id: string;
  startIndex: number;
  endIndex: number;
  startTime: number;
  endTime: number;
  startPrice: number;
  endPrice: number;
  bars: number;
  distancePct: number;
  power: number;
  vsPrevRatio?: number;
  direction: 'bullish' | 'bearish';
  isLive?: boolean;
}

export type OteGrade = 'A+' | 'A' | 'B' | 'C';

export interface OtePowerComparison {
  impulsePower: number;
  pullbackPower: number;
  impulseBars: number;
  pullbackBars: number;
  powerRatio: number;
  speedRatio: number;
  efficiencyRatio: number;
  brakeRatio: number;
  score: number;
  grade: OteGrade;
  dominantSide: 'impulse' | 'balanced' | 'pullback';
  peakIndex?: number;
  peakPrice?: number;
}

export interface OteFlagPattern {
  direction: 'bullish' | 'bearish';
  startIndex: number;
  endIndex: number;
  upperStart: number;
  upperEnd: number;
  lowerStart: number;
  lowerEnd: number;
  r2: number;
  timeRatio: number;
}

export type OteLabel = 'OTE BOS' | 'OTE CH M' | 'OTE CH m' | 'OTE CH';

export interface OriginHunt {
  kind: 'Liq' | 'BOS' | 'CHoCH';
  level: number;
  pivotTime: number;
  time: number;
  count: number;
}

export interface OteZone {
  returnIndex?: number;
  returnPrice?: number;
  returnTime?: number;
  returnHunt?: boolean;
  originHunt?: OriginHunt;
  id: string;
  kind: 'BOS' | 'CHoCH';
  scope: 'major' | 'sub';
  label: OteLabel;
  direction: 'bullish' | 'bearish';
  breakId: string;
  bosNumber?: number;
  startIndex: number;
  endIndex: number;
  startTime: number;
  endTime: number;
  startPrice: number;
  endPrice: number;
  fib618: number;
  fib786: number;
  comparison?: OtePowerComparison;
  flag?: OteFlagPattern;
  hasOriginLiquiditySweep?: boolean;
  originSweepPrice?: number;
  originSweepTime?: number;
}

export interface StructureAnalysisResult {
  candles: Candle[];
  pivots: SwingPivot[];
  breaks: StructureBreak[];
  cycles: CycleFrame[];
  waveLegs: WaveLegPower[];
  oteZones: OteZone[];
  trend: TrendDirection;
  wavePhase: string;
  protectedHigh: SwingPivot | null;
  protectedLow: SwingPivot | null;
  pendingMajorChoch: PendingChochTarget | null;
  pendingMinorChoch: PendingChochTarget | null;
  pendingMajorBos: PendingChochTarget | null;
  pendingMinorBos: PendingChochTarget | null;
  lastBreak: StructureBreak | null;
  filteredNoiseCount: number;
  atrCurrent: number;
}

export interface MtfRow {
  timeframe: TimeframeId;
  label: string;
  trend: TrendDirection;
  wavePhase: string;
  lastEvent: BreakType | 'None';
  lastEventDirection: 'bullish' | 'bearish' | null;
  lastEventLevel: number | null;
  protectedLevel: number | null;
  protectedType: 'Protected High' | 'Protected Low' | null;
  alignment: 'Aligned' | 'Counter-Trend Pullback' | 'Reversal Shift';
  pivotCount: number;
  sweepCount: number;
}

export interface AiStructureReport {
  headline: string;
  marketBias: string;
  wavePhase: string;
  swingEvaluation: {
    summary: string;
    majorHighs: string[];
    majorLows: string[];
    noiseFiltered: string;
  };
  breakValidation: {
    summary: string;
    confirmedBreaks: Array<{
      type: string;
      level: string;
      validation: string;
    }>;
    liquidityTraps: string;
  };
  mtfAlignment: {
    summary: string;
    htfBias: string;
    ltfExecutionContext: string;
    cyclePosition: string;
  };
  keyLevels: Array<{
    label: string;
    price: string;
    role: string;
  }>;
  invalidation: string;
}

export interface OverlayVisibility {
  swings: boolean;
  correctiveTrendline?: boolean;
  breaks: boolean;
  liquiditySweeps: boolean;
  cycleFrames: boolean;
  wavePower: boolean;
  oteBos: boolean;
  oteChoch: boolean;
  htfLevels: boolean;
  volume: boolean;
}

export type OteMarketScope = 'crypto' | 'all';

export type WitnessRole = 'pair' | 'btc' | 'usdtd' | 'total' | 'total2' | 'total3' | 'btcd';

export interface WitnessOteSnapshot {
  kind: 'BOS' | 'CHoCH';
  scope: 'major' | 'sub';
  label: OteLabel;
  direction: 'bullish' | 'bearish';
  startIndex: number;
  endIndex: number;
  startPrice: number;
  endPrice: number;
  fib618: number;
  fib786: number;
  retracementPct: number;
}

export interface WitnessPendingOte {
  kind: 'BOS' | 'CHoCH';
  label: OteLabel;
  direction: 'bullish' | 'bearish';
  fib618: number;
  fib786: number;
  distancePct: number;
}

export interface WitnessChartSummary {
  symbol: SymbolId;
  ticker: string;
  faName: string;
  role: WitnessRole;
  relation: 'same' | 'inverse';
  trend: TrendDirection;
  price: number;
  ote: WitnessOteSnapshot | null;
  pendingOte?: WitnessPendingOte | null;
  aligned: boolean;
  strongOte: boolean;
  verdictFa: string;
  geometry?: ChartAnalysisGeometry | null;
}

export interface MarketConfluenceSnapshot {
  symbol: SymbolId;
  timeframe: TimeframeId;
  primaryDirection: 'bullish' | 'bearish';
  primaryInOte: boolean;
  witnesses: WitnessChartSummary[];
  alignedCount: number;
  totalCount: number;
  updatedAt: number;
}

export type OteMarketWitnessStatus =
  | 'aligned_ote'
  | 'waiting_ote'
  | 'not_aligned'
  | 'unavailable';

export interface OteMarketWitness {
  symbol: SymbolId;
  status: OteMarketWitnessStatus;
  direction?: 'bullish' | 'bearish';
}

export interface OtePairConfluence {
  pairHunt?: boolean;
  pairSymbol: SymbolId;
  pairTicker: string;
  relation: 'inverse' | 'same';
  status: 'strong_ote' | 'waiting_ote' | 'trend_aligned' | 'conflict' | 'neutral';
  pairDirection?: TrendDirection;
  pairOteLabel?: OteLabel;
  pairRetracementPct?: number;
  shortTag?: string;
  marketSummaryFa?: string;
  alignedLeaders?: number;
  totalLeaders?: number;
  marketWitnesses?: OteMarketWitness[];
  noteFa: string;
}

export interface AnalysisTrendlineBreak {
  direction: 'bullish' | 'bearish';
  startTime: number; // Unix seconds (anchor 1)
  startPrice: number;
  touchTime: number; // Unix seconds (anchor 2)
  touchPrice: number;
  breakTime: number; // Unix seconds (first body-confirmed breakout bar)
  breakPrice: number;
  endTime: number; // Unix seconds (short visual projection past breakout)
  endPrice: number;
  touches: number;
  bodyConfirmed: boolean;
  label: string;
  badgeTextFa: string;
  colorHex: string;
}

export interface OteScanHit {
  returnTime?: number;
  returnHunt?: boolean;
  originHunt?: OriginHunt;
  id: string;
  dedupeKey: string;
  symbol: SymbolId;
  ticker: string;
  faName: string;
  category: 'crypto' | 'crypto_btc' | 'crypto_irr' | 'stocks' | 'forex' | 'indices' | 'iran_stocks';
  timeframe: TimeframeId;
  tfLabel: string;
  kind: 'BOS' | 'CHoCH';
  scope: 'major' | 'sub';
  label: OteLabel;
  bosNumber?: number;
  direction: 'bullish' | 'bearish';
  price: number;
  fib618: number;
  fib786: number;
  zoneLow: number;
  zoneHigh: number;
  retracementPct: number;
  touchType: 'inside' | 'wick';
  touchLevel?: 1 | 2 | 3;
  touchLevelLabel?: string;
  waveStartPrice: number;
  waveEndPrice: number;
  detectedAt: number;
  notifiedTelegram: boolean;
  stableZoneId?: string;
  decision?: 'pending' | 'confirm' | 'reject';
  journalRegistered?: boolean;
  telegramStatus?: 'not_sent' | 'sent' | 'failed';
  comparison?: OtePowerComparison;
  flag?: OteFlagPattern;
  confluence?: OtePairConfluence;
  strategy?: SignalStrategyInfo;
  signalReason?: SignalReasonInfo;
  hasOriginLiquiditySweep?: boolean;
  originSweepPrice?: number;
  trendlineBreak?: AnalysisTrendlineBreak | null;
}

export interface TelegramScannerConfig {
  configured: boolean;
  maskedToken: string;
  chatId: string;
  autoScanEnabled: boolean;
  intervalSec: number;
  timeframes: TimeframeId[];
  marketScope: OteMarketScope;
  includeBos: boolean;
  includeChoch: boolean;
  sensitivity: SensitivityMode;
  isScanning: boolean;
  lastScanAt: number | null;
  lastScanDurationMs: number | null;
  scannedPairs: number;
  sentCount: number;
  lastTelegramError: string | null;
}

export interface TelegramSignalLog extends Pick<OteScanHit, 'returnHunt' | 'hasOriginLiquiditySweep' | 'originHunt' | 'trendlineBreak'> {
  id: string;
  dedupeKey: string;
  symbol: SymbolId;
  ticker: string;
  faName: string;
  timeframe: TimeframeId;
  tfLabel: string;
  kind: 'BOS' | 'CHoCH';
  label: OteLabel;
  direction: 'bullish' | 'bearish';
  touchLevel: 1 | 2 | 3;
  retracementPct: number;
  price: number;
  sentAt: number;
  impulsePower?: number;
  pullbackPower?: number;
  powerRatio?: number;
  grade?: OteGrade;
  confluence?: OtePairConfluence;
  stableZoneId?: string;
  decision?: 'pending' | 'confirm' | 'reject';
  journalRegistered?: boolean;
  telegramStatus?: 'not_sent' | 'sent' | 'failed';
}


