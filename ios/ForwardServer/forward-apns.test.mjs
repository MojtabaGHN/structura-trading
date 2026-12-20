import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createForwardAPNs } from './forward-apns.mjs';

test('sends an APNs alert to the matching environment and reuses the provider token', async () => {
  const keys = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
  const exported = await crypto.subtle.exportKey('pkcs8', keys.privateKey);
  const privateKey = `-----BEGIN PRIVATE KEY-----\n${Buffer.from(exported).toString('base64')}\n-----END PRIVATE KEY-----`;
  const requests = [];
  const sendPush = createForwardAPNs({
    teamID: 'TESTTEAM', keyID: 'TESTKEY', topic: 'example.app', privateKey,
    now: () => 1_800_000_000_000,
    fetcher: async (url, options) => {
      requests.push({ url, ...options });
      return requests.length === 1 ? new Response(null, { status: 200 }) :
        Response.json({ reason: 'Unregistered' }, { status: 410 });
    },
  });
  const job = {
    job_id: '601a6b6d-b783-4044-869a-92065c58d368', token: 'a'.repeat(64),
    environment: 'development', outcome: 'target', ticker: 'BTC', signal_id: 'signal-1',
  };
  assert.equal(await sendPush(job), 'sent');
  assert.equal(await sendPush({ ...job, environment: 'production', outcome: 'stop' }), 'invalid');
  assert.equal(new URL(requests[0].url).hostname, 'api.sandbox.push.apple.com');
  assert.equal(new URL(requests[1].url).hostname, 'api.push.apple.com');
  const headers = requests[0].headers;
  assert.equal(headers['apns-topic'], 'example.app');
  assert.equal(headers['apns-push-type'], 'alert');
  assert.equal(headers.authorization, requests[1].headers.authorization);
  assert.equal(JSON.parse(requests[0].body).aps.alert.title, 'تارگت ثبت شد');
  assert.equal(JSON.parse(requests[1].body).aps.alert.title, 'حد ضرر ثبت شد');
  const [header, payload, signature] = headers.authorization.slice(7).split('.');
  assert.equal(JSON.parse(Buffer.from(header, 'base64url')).alg, 'ES256');
  assert.equal(await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, keys.publicKey,
    Buffer.from(signature, 'base64url'), Buffer.from(header + '.' + payload)), true);
});
