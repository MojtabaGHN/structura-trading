import assert from 'node:assert/strict';
import { TickMarkType } from 'lightweight-charts';
import {
  formatAxisPrice,
  formatAxisTickmarksBatch,
  formatCompactIranianPrice,
  formatReadableTimeTick,
  generateNicePriceTicks,
  isCompactIranianSymbol,
  niceStep125,
  type AxisSymbolMeta,
} from '../src/engine/chartAxis.ts';
import { formatPrice } from '../src/engine/marketStructure.ts';
import { getSymbolInfo, SYMBOL_CATALOG } from '../src/engine/symbolCatalog.ts';

function assertMantissa125(step: number, label: string): void {
  assert.ok(Number.isFinite(step) && step > 0, `${label}: step must be positive finite (${step})`);
  const exp = Math.floor(Math.log10(step));
  const mantissa = step / Math.pow(10, exp);
  const ok =
    Math.abs(mantissa - 1) < 1e-6 ||
    Math.abs(mantissa - 2) < 1e-6 ||
    Math.abs(mantissa - 5) < 1e-6 ||
    Math.abs(mantissa - 10) < 1e-6;
  assert.ok(ok, `${label}: step=${step} has non-1/2/5 mantissa=${mantissa}`);
}

function linearMapper(min: number, max: number, h: number) {
  return (p: number) => ((max - p) / (max - min)) * h;
}

function logMapper(min: number, max: number, h: number) {
  const lMin = Math.log10(min);
  const lMax = Math.log10(max);
  return (p: number) => (p <= 0 ? null : ((lMax - Math.log10(p)) / (lMax - lMin)) * h);
}

console.log('=== 1. Iranian Symbol Detection (IR / IRR / TMN / IRT / TSE / Nobitex) ===');
const mustCompact: AxisSymbolMeta[] = [
  getSymbolInfo('GOLD18IRR'),
  getSymbolInfo('BTCIRR'),
  getSymbolInfo('USDTTMN'),
  getSymbolInfo('USDTMN'),
  getSymbolInfo('فولاد'),
  { id: 'TESTIRT', quote: 'IRT', unit: 'usd', category: 'crypto', precision: 0, minMove: 1 },
  { id: 'COIN/IR', quote: 'IR', unit: 'usd', category: 'crypto', precision: 0, minMove: 1 },
];
for (const m of mustCompact) {
  assert.equal(isCompactIranianSymbol(m), true, `Expected compact Iranian symbol: ${m.id}`);
}
const mustNotCompact: AxisSymbolMeta[] = [
  getSymbolInfo('BTCUSDT'),
  getSymbolInfo('ETHBTC'),
  getSymbolInfo('BTC.D'),
  getSymbolInfo('EURUSD'),
  getSymbolInfo('TOTAL'),
];
for (const m of mustNotCompact) {
  assert.equal(isCompactIranianSymbol(m), false, `Expected non-Iranian symbol: ${m.id}`);
}
// Verify ALL catalog Iranian symbols are detected
const iranCatalog = SYMBOL_CATALOG.filter(
  (s) => s.unit === 'irr' || s.unit === 'tmn' || s.category === 'iran_stocks' || s.category === 'crypto_irr'
);
assert.ok(iranCatalog.length >= 25, `Expected >=25 Iranian symbols in catalog, got ${iranCatalog.length}`);
for (const s of iranCatalog) {
  assert.equal(isCompactIranianSymbol(s), true, `Catalog symbol ${s.id} must use compact formatting`);
}
console.log(`PASS: ${iranCatalog.length} catalog Iranian symbols + custom IR/IRT detected, non-Iranian excluded.`);

console.log('\n=== 2. Compact K/M/B/T Formatting ===');
assert.equal(formatCompactIranianPrice(137_000_000, { step: 5_000_000 }), '137M');
assert.equal(formatCompactIranianPrice(137_500_000, { step: 500_000 }), '137.5M');
assert.equal(formatCompactIranianPrice(137_250_000, { step: 50_000 }), '137.25M');
assert.equal(formatCompactIranianPrice(146_000_000_000, { step: 2_000_000_000 }), '146B');
assert.equal(formatCompactIranianPrice(146_352_290_000, { isSideTag: true }), '146.4B');
assert.equal(formatCompactIranianPrice(301_890, { isSideTag: true }), '301.9K');
assert.equal(formatCompactIranianPrice(85_000, { step: 5_000 }), '85K');
assert.equal(formatCompactIranianPrice(999_990, { step: 1_000 }), '1M');
assert.equal(formatCompactIranianPrice(500, { step: 100 }), '500');
assert.equal(formatCompactIranianPrice(1_250_000_000_000, { step: 50_000_000_000 }), '1.25T');
console.log('PASS: K/M/B/T compact formatting exact & crisp.');

console.log('\n=== 3. Strict 1, 2, 5 × 10^n Tick Intervals (Linear Scale) ===');
for (const raw of [0.00014, 0.0031, 0.072, 0.85, 8, 14, 21, 37, 62, 115, 240, 4800, 1370000]) {
  const s = niceStep125(raw);
  assert.ok(s >= raw - 1e-12, `niceStep125(${raw})=${s} must be >= raw`);
  assertMantissa125(s, `niceStep125(${raw})`);
}

const linearCases: Array<{ name: string; meta: AxisSymbolMeta; min: number; max: number; h: number }> = [
  { name: 'Small linear 0..100 (10,20,30)', meta: { id: 'LIN', quote: 'USD', unit: 'usd', category: 'stocks', precision: 0, minMove: 1 }, min: 0, max: 100, h: 420 },
  { name: 'GOLD18IRR wide 110M..150M', meta: getSymbolInfo('GOLD18IRR'), min: 110_000_000, max: 150_000_000, h: 420 },
  { name: 'BTCIRR wide 120B..160B', meta: getSymbolInfo('BTCIRR'), min: 120_000_000_000, max: 160_000_000_000, h: 420 },
  { name: 'USDTTMN 80K..140K', meta: getSymbolInfo('USDTTMN'), min: 80_000, max: 140_000, h: 420 },
  { name: 'BTCUSDT 75K..95K', meta: getSymbolInfo('BTCUSDT'), min: 75_000, max: 95_000, h: 420 },
  { name: 'ETHBTC 0.018..0.028', meta: getSymbolInfo('ETHBTC'), min: 0.018, max: 0.028, h: 420 },
];

for (const c of linearCases) {
  const { ticks, activeStep } = generateNicePriceTicks({
    minPrice: c.min,
    maxPrice: c.max,
    heightPx: c.h,
    isLog: false,
    meta: c.meta,
    priceToY: linearMapper(c.min, c.max, c.h),
  });
  assertMantissa125(activeStep, c.name);
  assert.ok(ticks.length >= 4, `${c.name}: expected >=4 ticks, got ${ticks.length}`);
  for (let i = 1; i < ticks.length; i++) {
    const dy = Math.abs(ticks[i].y - ticks[i - 1].y);
    assert.ok(dy >= 34 * 0.9 - 1e-6, `${c.name}: overlapping ticks dy=${dy}`);
    assert.notEqual(ticks[i].label, ticks[i - 1].label, `${c.name}: duplicate label ${ticks[i].label}`);
  }
  console.log(`  [${c.name}] step=${activeStep} -> ${ticks.map((t) => t.label).join(', ')}`);
}

console.log('\n=== 4. Tight Zoom Precision Preservation (Distinguishable Labels) ===');
const zoomCases: Array<{ name: string; meta: AxisSymbolMeta; min: number; max: number }> = [
  { name: 'GOLD18IRR tight zoom (137M..137.4M)', meta: getSymbolInfo('GOLD18IRR'), min: 137_000_000, max: 137_400_000 },
  { name: 'BTCIRR ultra-tight zoom (146.35B..146.36B)', meta: getSymbolInfo('BTCIRR'), min: 146_350_000_000, max: 146_360_000_000 },
  { name: 'USDTTMN tight zoom (92.1K..92.4K)', meta: getSymbolInfo('USDTTMN'), min: 92_100, max: 92_400 },
];
for (const c of zoomCases) {
  const { ticks, activeStep } = generateNicePriceTicks({
    minPrice: c.min,
    maxPrice: c.max,
    heightPx: 420,
    isLog: false,
    meta: c.meta,
    priceToY: linearMapper(c.min, c.max, 420),
  });
  assertMantissa125(activeStep, c.name);
  assert.ok(ticks.length >= 4, `${c.name}: expected >=4 ticks`);
  const uniqueLabels = new Set(ticks.map((t) => t.label));
  assert.equal(uniqueLabels.size, ticks.length, `${c.name}: labels must be 100% unique: ${ticks.map((t) => t.label).join(', ')}`);
  for (const t of ticks) {
    assert.ok(t.label.length <= 9, `${c.name}: label too wide (${t.label})`);
  }
  console.log(`  [${c.name}] step=${activeStep} -> ${ticks.map((t) => t.label).join(', ')}`);
}

console.log('\n=== 5. Logarithmic Scale (Multi-decade, Single-decade & Tight Zoom) ===');
const logCases: Array<{ name: string; meta: AxisSymbolMeta; min: number; max: number; h: number }> = [
  { name: 'Log multi-decade 100..100,000', meta: getSymbolInfo('USDTTMN'), min: 100, max: 100_000, h: 420 },
  { name: 'Log wide 10M..200M (GOLD18IRR)', meta: getSymbolInfo('GOLD18IRR'), min: 10_000_000, max: 200_000_000, h: 420 },
  { name: 'Log moderate 50..150', meta: { id: 'LIN', quote: 'USD', unit: 'usd', category: 'stocks', precision: 0, minMove: 1 }, min: 50, max: 150, h: 420 },
  { name: 'Log tight zoom 137M..138M', meta: getSymbolInfo('GOLD18IRR'), min: 137_000_000, max: 138_000_000, h: 420 },
];
for (const c of logCases) {
  const { ticks } = generateNicePriceTicks({
    minPrice: c.min,
    maxPrice: c.max,
    heightPx: c.h,
    isLog: true,
    meta: c.meta,
    priceToY: logMapper(c.min, c.max, c.h),
  });
  assert.ok(ticks.length >= 3, `${c.name}: expected >=3 ticks, got ${ticks.length}`);
  const uniqueLabels = new Set(ticks.map((t) => t.label));
  assert.equal(uniqueLabels.size, ticks.length, `${c.name}: log labels must be distinct`);
  for (let i = 0; i < ticks.length; i++) {
    assertMantissa125(ticks[i].step, `${c.name} tick ${ticks[i].label}`);
    for (let j = i + 1; j < ticks.length; j++) {
      const dy = Math.abs(ticks[i].y - ticks[j].y);
      assert.ok(dy >= 34 * 0.9 - 1e-6, `${c.name}: log tick overlap between ${ticks[i].label} and ${ticks[j].label} (dy=${dy.toFixed(1)})`);
    }
  }
  console.log(`  [${c.name}] -> ${ticks.map((t) => t.label).join(', ')}`);
}

console.log('\n=== 6. Batch tickmarksFormatter & Narrow Strip Check ===');
const batchLabels = formatAxisTickmarksBatch(
  [137_000_000, 137_100_000, 137_200_000, 137_300_000],
  getSymbolInfo('GOLD18IRR')
);
assert.deepEqual(batchLabels, ['137M', '137.1M', '137.2M', '137.3M']);
const maxBatchChars = Math.max(...batchLabels.map((s) => s.length));
assert.ok(maxBatchChars <= 6, `Expected compact width <=6 chars, got ${maxBatchChars}`);
console.log(`PASS: batch tickmarks -> ${batchLabels.join(', ')} (max ${maxBatchChars} chars vs 11 chars full).`);

console.log('\n=== 7. Readable Time Axis Formatting ===');
const ts2026Jan = Date.UTC(2026, 0, 1, 0, 0) / 1000;
const ts2026Dec30 = Date.UTC(2026, 11, 30, 14, 30) / 1000;
assert.equal(formatReadableTimeTick(ts2026Jan as any, TickMarkType.Year, '1d'), '2026');
assert.equal(formatReadableTimeTick(ts2026Jan as any, TickMarkType.Month, '1d'), "Jan '26");
assert.equal(formatReadableTimeTick(ts2026Dec30 as any, TickMarkType.Month, '1d'), 'Dec');
assert.equal(formatReadableTimeTick(ts2026Dec30 as any, TickMarkType.DayOfMonth, '4h'), '30 Dec');
assert.equal(formatReadableTimeTick(ts2026Dec30 as any, TickMarkType.Time, '15m'), '14:30');
console.log('PASS: time axis labels clean & readable.');

console.log('\n=== 8. Exact Detail Numbers Preserved (formatPrice untouched) ===');
assert.equal(formatPrice(137_000_000, 'GOLD18IRR'), '137,000,000');
assert.equal(formatPrice(146_352_290_000, 'BTCIRR'), '146,352,290,000');
assert.equal(formatPrice(92_450, 'USDTTMN'), '92,450');
console.log('PASS: full exact prices preserved in detail views.');

console.log('\nALL CHART AXIS TESTS PASSED!');
