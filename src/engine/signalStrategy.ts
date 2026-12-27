import type {
  BreakType,
  OtePairConfluence,
  OtePowerComparison,
} from '../types/market.ts';

export const SIGNAL_CLASSIFICATION_VERSION = '1.0' as const;

export type SignalStrategyId =
  | 'ote_choch_major'
  | 'ote_choch_minor'
  | 'ote_bos_major'
  | 'ote_bos_internal';

export type SignalStrategyFamily = 'BOS' | 'CHoCH';

export type SignalStrategySubtype =
  | 'CHoCH M'
  | 'CHoCH m'
  | 'BOS Major'
  | 'BOS Internal';

export interface SignalStrategyInfo {
  id: SignalStrategyId;
  name: string;
  nameFa: string;
  family: SignalStrategyFamily;
  subtype: SignalStrategySubtype;
  scope: 'major' | 'sub';
  version: typeof SIGNAL_CLASSIFICATION_VERSION;
  classificationMode: 'existing_signal_classification';
}

export type SignalReasonCode =
  | 'structure_choch_major'
  | 'structure_choch_minor'
  | 'structure_bos_major'
  | 'structure_bos_internal'
  | 'trigger_break_body_confirmed'
  | 'ote_touch_inside'
  | 'ote_touch_wick'
  | 'ote_level_618'
  | 'ote_level_705'
  | 'ote_level_786'
  | 'impulse_gt_pullback'
  | 'witness_strong_ote'
  | 'origin_liquidity_sweep';

export interface SignalReasonVerifiedMetrics {
  triggerBreakType?: BreakType;
  triggerBreakLevel?: number;
  triggerBreakTime?: number;
  bosNumber?: number;
  touchType?: 'inside' | 'wick';
  touchLevel?: 1 | 2 | 3;
  retracementPct?: number;
  impulsePower?: number;
  pullbackPower?: number;
  powerRatio?: number;
  grade?: OtePowerComparison['grade'];
  score?: number;
  witnessTicker?: string;
  witnessStatus?: OtePairConfluence['status'];
  hasOriginLiquiditySweep?: boolean;
  originSweepPrice?: number;
}

export interface SignalReasonInfo {
  summary: string;
  codes: SignalReasonCode[];
  verifiedMetrics: SignalReasonVerifiedMetrics;
}

export interface VerifiedTriggerBreakInput {
  type: BreakType;
  level: number;
  bodyConfirmed: boolean;
  breakTime?: number;
  endTime?: number;
  bosNumber?: number;
}

export interface BuildSignalReasonInput {
  kind: 'BOS' | 'CHoCH';
  scope: 'major' | 'sub';
  direction: 'bullish' | 'bearish';
  bosNumber?: number | null;
  triggerBreak?: VerifiedTriggerBreakInput | null;
  touchType?: 'inside' | 'wick' | null;
  touchLevel?: 1 | 2 | 3 | null;
  retracementPct?: number | null;
  comparison?: OtePowerComparison | null;
  confluence?: OtePairConfluence | null;
  hasOriginLiquiditySweep?: boolean | null;
  originSweepPrice?: number | null;
}

const CLASSIFICATION_REGISTRY: Record<SignalStrategyId, Readonly<SignalStrategyInfo>> = {
  ote_choch_major: Object.freeze({
    id: 'ote_choch_major',
    name: 'OTE CHoCH Major',
    nameFa: 'OTE CHoCH ماژور',
    family: 'CHoCH',
    subtype: 'CHoCH M',
    scope: 'major',
    version: SIGNAL_CLASSIFICATION_VERSION,
    classificationMode: 'existing_signal_classification',
  }),
  ote_choch_minor: Object.freeze({
    id: 'ote_choch_minor',
    name: 'OTE CHoCH Minor',
    nameFa: 'OTE CHoCH مینور',
    family: 'CHoCH',
    subtype: 'CHoCH m',
    scope: 'sub',
    version: SIGNAL_CLASSIFICATION_VERSION,
    classificationMode: 'existing_signal_classification',
  }),
  ote_bos_major: Object.freeze({
    id: 'ote_bos_major',
    name: 'OTE BOS Major',
    nameFa: 'OTE BOS ماژور',
    family: 'BOS',
    subtype: 'BOS Major',
    scope: 'major',
    version: SIGNAL_CLASSIFICATION_VERSION,
    classificationMode: 'existing_signal_classification',
  }),
  ote_bos_internal: Object.freeze({
    id: 'ote_bos_internal',
    name: 'OTE BOS Internal',
    nameFa: 'OTE BOS داخلی',
    family: 'BOS',
    subtype: 'BOS Internal',
    scope: 'sub',
    version: SIGNAL_CLASSIFICATION_VERSION,
    classificationMode: 'existing_signal_classification',
  }),
};

/**
 * Classifies an existing OTE signal deterministically from its (kind, scope) pair.
 * Does NOT alter detection logic or stableZoneId.
 */
export function buildSignalStrategyInfo(
  kind: 'BOS' | 'CHoCH',
  scope: 'major' | 'sub'
): SignalStrategyInfo {
  if (kind === 'CHoCH') {
    return scope === 'major'
      ? { ...CLASSIFICATION_REGISTRY.ote_choch_major }
      : { ...CLASSIFICATION_REGISTRY.ote_choch_minor };
  }
  return scope === 'major'
    ? { ...CLASSIFICATION_REGISTRY.ote_bos_major }
    : { ...CLASSIFICATION_REGISTRY.ote_bos_internal };
}

function getStructureReasonCode(kind: 'BOS' | 'CHoCH', scope: 'major' | 'sub'): SignalReasonCode {
  if (kind === 'CHoCH') {
    return scope === 'major' ? 'structure_choch_major' : 'structure_choch_minor';
  }
  return scope === 'major' ? 'structure_bos_major' : 'structure_bos_internal';
}

function getTouchLevelTag(level: 1 | 2 | 3): '0.618' | '0.705' | '0.786' {
  if (level === 3) return '0.786';
  if (level === 2) return '0.705';
  return '0.618';
}

function getTouchLevelCode(level: 1 | 2 | 3): SignalReasonCode {
  if (level === 3) return 'ote_level_786';
  if (level === 2) return 'ote_level_705';
  return 'ote_level_618';
}

function formatBosSequenceFa(bosNumber: number): string {
  const faNum = String(bosNumber).replace(/\d/g, (d) => '۰۱۲۳۴۵۶۷۸۹'[Number(d)] ?? d);
  if (bosNumber === 1) return `BOS شماره ${faNum} (تازه)`;
  if (bosNumber === 2) return `BOS شماره ${faNum}`;
  return `BOS شماره ${faNum} (ادامه‌دار/اشباع‌تر)`;
}

/**
 * Builds a strictly fact-based signalReason derived ONLY from conditions
 * explicitly verified in the provided signal data. Never guesses unconfirmed facts.
 */
export function buildSignalReasonInfo(input: BuildSignalReasonInput): SignalReasonInfo {
  const strategy = buildSignalStrategyInfo(input.kind, input.scope);
  const codes: SignalReasonCode[] = [getStructureReasonCode(input.kind, input.scope)];
  const verifiedMetrics: SignalReasonVerifiedMetrics = {};
  const parts: string[] = [];

  const dirFa = input.direction === 'bullish' ? 'صعودی' : 'نزولی';
  parts.push(`دسته‌بندی ${strategy.nameFa} (${dirFa})`);

  if (input.kind === 'BOS') {
    const rawBosNumber = input.bosNumber ?? input.triggerBreak?.bosNumber ?? null;
    if (
      typeof rawBosNumber === 'number' &&
      Number.isInteger(rawBosNumber) &&
      rawBosNumber >= 1
    ) {
      verifiedMetrics.bosNumber = rawBosNumber;
      parts.push(formatBosSequenceFa(rawBosNumber));
    }
  }

  // 1. Structural trigger break body confirmation — ONLY if explicitly verified in data
  if (
    input.triggerBreak &&
    input.triggerBreak.bodyConfirmed === true &&
    Number.isFinite(input.triggerBreak.level)
  ) {
    codes.push('trigger_break_body_confirmed');
    verifiedMetrics.triggerBreakType = input.triggerBreak.type;
    verifiedMetrics.triggerBreakLevel = input.triggerBreak.level;
    const brkTime = input.triggerBreak.breakTime ?? input.triggerBreak.endTime;
    if (typeof brkTime === 'number' && Number.isFinite(brkTime) && brkTime > 0) {
      verifiedMetrics.triggerBreakTime = brkTime;
    }
    parts.push(`شکست بدنه ${input.triggerBreak.type} تأیید شده`);
  }

  // 2. OTE zone touch — ONLY if touchType is explicitly confirmed as inside or wick
  if (input.touchType === 'inside' || input.touchType === 'wick') {
    codes.push(input.touchType === 'inside' ? 'ote_touch_inside' : 'ote_touch_wick');
    verifiedMetrics.touchType = input.touchType;

    const touchDetailParts: string[] = [];
    if (typeof input.retracementPct === 'number' && Number.isFinite(input.retracementPct)) {
      const pct = Number(input.retracementPct.toFixed(1));
      verifiedMetrics.retracementPct = pct;
      touchDetailParts.push(`${pct}%`);
    }
    if (input.touchLevel === 1 || input.touchLevel === 2 || input.touchLevel === 3) {
      codes.push(getTouchLevelCode(input.touchLevel));
      verifiedMetrics.touchLevel = input.touchLevel;
      touchDetailParts.push(getTouchLevelTag(input.touchLevel));
    }

    const touchVerb = input.touchType === 'inside' ? 'کلوز داخل ناحیه OTE' : 'لمس شدویی ناحیه OTE';
    parts.push(
      touchDetailParts.length > 0
        ? `${touchVerb} (${touchDetailParts.join(' · ')})`
        : touchVerb
    );
  }

  // 3. Wave power dominance (Impulse > Pullback) — ONLY if comparison explicitly proves it
  if (
    input.comparison &&
    Number.isFinite(input.comparison.impulsePower) &&
    Number.isFinite(input.comparison.pullbackPower) &&
    input.comparison.impulsePower > input.comparison.pullbackPower
  ) {
    codes.push('impulse_gt_pullback');
    verifiedMetrics.impulsePower = input.comparison.impulsePower;
    verifiedMetrics.pullbackPower = input.comparison.pullbackPower;
    if (Number.isFinite(input.comparison.powerRatio)) {
      verifiedMetrics.powerRatio = input.comparison.powerRatio;
    }
    verifiedMetrics.grade = input.comparison.grade;
    if (Number.isFinite(input.comparison.score)) {
      verifiedMetrics.score = input.comparison.score;
    }
    parts.push(
      `برتری قدرت ایمپالس به پولبک (${input.comparison.impulsePower.toFixed(1)} > ${input.comparison.pullbackPower.toFixed(1)})`
    );
  }

  // 4. Witness pair OTE confluence — ONLY if status is explicitly 'strong_ote'
  if (input.confluence && input.confluence.status === 'strong_ote') {
    codes.push('witness_strong_ote');
    verifiedMetrics.witnessStatus = 'strong_ote';
    if (input.confluence.pairTicker) {
      verifiedMetrics.witnessTicker = input.confluence.pairTicker;
      parts.push(`تأیید گواه ${input.confluence.pairTicker} در OTE`);
    } else {
      parts.push('تأیید گواه در OTE');
    }
  }

  // 5. Origin Liquidity Sweep — ONLY if explicitly verified at the impulse wave origin
  if (input.hasOriginLiquiditySweep === true) {
    codes.push('origin_liquidity_sweep');
    verifiedMetrics.hasOriginLiquiditySweep = true;
    if (typeof input.originSweepPrice === 'number' && Number.isFinite(input.originSweepPrice)) {
      verifiedMetrics.originSweepPrice = input.originSweepPrice;
    }
    parts.push('تأیید جمع‌آوری نقدینگی (Liq) در مبدأ موج');
  }

  return {
    summary: parts.join(' · '),
    codes,
    verifiedMetrics,
  };
}
