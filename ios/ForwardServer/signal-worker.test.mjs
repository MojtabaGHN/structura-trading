import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createSignalWorker } from './signal-worker.mjs';

const token = 'a'.repeat(64);
const request = (authorization, method = 'POST') => new Request('https://worker.example', {
  method, headers: authorization ? { authorization } : {},
});
test('worker rejects missing or invalid scheduler authentication without reading feed', async () => {
  let calls = 0;
  const handler = createSignalWorker({ projectURL: 'https://db.example', marketURL: 'https://market.example', secretKey: 'secret',
    fetcher: async () => { calls++; return Response.json(false); } });
  assert.equal((await handler(request())).status, 401);
  assert.equal(calls, 0);
  assert.equal((await handler(request(`Bearer ${token}`))).status, 401);
  assert.equal(calls, 1);
  assert.equal((await handler(request(`Bearer ${token}`, 'GET'))).status, 405);
});
test('authorized request archives feed and never returns credentials', async () => {
  const handler = createSignalWorker({ projectURL: 'https://db.example', marketURL: 'https://market.example', secretKey: 'private-secret',
    botToken: '123456:abcdefghijklmnopqrstuvwxyz', chatId: '12345',
    fetcher: async url => String(url).includes('authorize_forward_request') ? Response.json(true) :
      String(url).includes('ingest_signal_scan') ? Response.json([]) :
      Response.json({ ok: true, items: [], totalActiveCount: 0, lastScanAtMs: 123,
        scanCoverage: { scanAtMs: 123, successfulPairs: [] } }) });
  const response = await handler(request(`Bearer ${token}`));
  assert.equal(response.status, 200);
  const body = await response.text();
  assert.doesNotMatch(body, /private-secret|aaaa/);
  assert.equal(JSON.parse(body).observed, 0);
});

test('diagnostic returns known errors and hides arbitrary secret-bearing failures', async () => {
  let calls = 0;
  const handler = createSignalWorker({ projectURL: 'https://db.example', marketURL: 'https://market.example',
    secretKey: 'private-secret', botToken: '123456:abcdefghijklmnopqrstuvwxyz', chatId: '12345',
    fetcher: async () => { calls++; if (calls === 1) return Response.json(true); throw new Error('private-secret'); } });
  const response = await handler(request(`Bearer ${token}`));
  assert.equal(response.status, 503);
  assert.doesNotMatch(await response.text(), /private-secret/);
});

test('authorized test sends one clearly labeled Telegram test message', async () => {
  const calls = [];
  const handler = createSignalWorker({ projectURL: 'https://db.example', marketURL: 'https://market.example',
    secretKey: 'private-secret', botToken: '123456:abcdefghijklmnopqrstuvwxyz', chatId: '12345',
    fetcher: async (url, options) => { calls.push({ url: String(url), options }); return Response.json(calls.length === 1 ? true : { ok: true }); } });
  const response = await handler(new Request('https://worker.example/signal-worker/test', {
    method: 'POST', headers: { authorization: `Bearer ${token}` },
  }));
  assert.equal(response.status, 200);
  assert.equal(calls.length, 2);
  assert.match(JSON.parse(calls[1].options.body).text, /آزمایشی/);
  assert.doesNotMatch(await response.text(), /private-secret|abcdefghijklmnopqrstuvwxyz/);
});
