// Read-only check. Exit 1 on HTTP/JSON errors, unhealthy status or stale scans.
import { pathToFileURL } from 'node:url';
export function checkHealth(body, maxAgeSeconds, now = Date.now()) {
  if (!Number.isFinite(maxAgeSeconds) || maxAgeSeconds <= 0) throw Error('Invalid maximum scan age');
  if (body?.ok !== true || body.service !== 'structura') throw Error('Unexpected service or failed health check');
  if (!Number.isFinite(body.lastScanAt) || body.lastScanAt <= 0) throw Error('No scan timestamp');
  const age = (now - body.lastScanAt) / 1000;
  if (age < -60) throw Error('Clock mismatch');
  if (age > maxAgeSeconds) throw Error('Last scan too old: ' + Math.floor(age) + 's');
  return { scanAgeSeconds: Math.max(0, Math.floor(age)), activeSignals: body.activeSignals };
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const endpoint = new URL('/health', process.argv[2] || 'https://remix-remix-structura-6724.ai.studio');
    const response = await fetch(endpoint, {signal: AbortSignal.timeout(10000), cache: 'no-store'});
    if (!response.ok) throw Error('HTTP ' + response.status);
    console.log(checkHealth(await response.json(), Number(process.argv[3] ?? 300)));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
