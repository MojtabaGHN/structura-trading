const url = new URL('/api/v1/chart/structure?symbol=BTCUSDT&interval=15m&includeZone=1',
  process.argv[2] || 'https://remix-remix-structura-6724.ai.studio');
const start = performance.now();
const response = await fetch(url, { signal: AbortSignal.timeout(20000), cache: 'no-store' });
if (!response.ok) throw Error('Chart structure HTTP ' + response.status);
const body = await response.json();
if (body.ok !== true || body.symbol !== 'BTCUSDT' || body.timeframe !== '15m' ||
    !(body.geometry?.viewport?.visibleBarCount > 0) || !Number.isFinite(body.geometry?.liveCandle?.close)) {
  throw Error('Unexpected chart structure response');
}
console.log('BTCUSDT 15m', body.geometry.viewport.visibleBarCount, 'candles', Math.round(performance.now() - start), 'ms');
