const encoder = new TextEncoder();

function base64URL(bytes) {
  return btoa(String.fromCharCode(...new Uint8Array(bytes)))
    .replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
}

export function createForwardAPNs({ teamID, keyID, privateKey, topic, fetcher = fetch, now = Date.now }) {
  if (!teamID || !keyID || !privateKey || !topic) return null;
  let authorization;

  async function providerToken() {
    const issuedAt = Math.floor(now() / 1000);
    if (!authorization || issuedAt - authorization.issuedAt >= 3000) {
      const signingKey = privateKey.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, '');
      const unsigned = [ { alg: 'ES256', kid: keyID }, { iss: teamID, iat: issuedAt } ]
        .map(value => base64URL(encoder.encode(JSON.stringify(value)))).join('.');
      const value = (async () => {
        const key = await crypto.subtle.importKey('pkcs8', Uint8Array.from(atob(signingKey), c => c.charCodeAt(0)),
          { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
        const signature = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, encoder.encode(unsigned));
        return unsigned + '.' + base64URL(signature);
      })();
      authorization = { issuedAt, value };
    }
    return authorization.value;
  }

  return async job => {
    const sandbox = job.environment === 'development';
    const host = sandbox ? 'api.sandbox.push.apple.com' : 'api.push.apple.com';
    const collapseID = base64URL(await crypto.subtle.digest('SHA-256', encoder.encode(job.signal_id)));
    const target = job.outcome === 'target';
    try {
      const response = await fetcher(`https://${host}/3/device/${job.token}`, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10_000),
        headers: {
          authorization: 'bearer ' + await providerToken(),
          'apns-topic': topic,
          'apns-push-type': 'alert',
          'apns-priority': '10',
          'apns-expiration': String(Math.floor(now() / 1000) + 86400),
          'apns-id': job.job_id,
          'apns-collapse-id': collapseID,
          'content-type': 'application/json',
        },
        body: JSON.stringify({
          aps: { alert: { title: target ? 'تارگت ثبت شد' : 'حد ضرر ثبت شد', body: job.ticker },
            sound: 'default', 'thread-id': 'forward-trades' },
          signalId: job.signal_id,
        }),
      });
      if (response.ok) return 'sent';
      const payload = await response.json().catch(() => ({}));
      if (response.status === 410 || ['BadDeviceToken', 'DeviceTokenNotForTopic'].includes(payload.reason)) return 'invalid';
      console.warn('Forward APNs delivery was declined', response.status);
    } catch {
      console.warn('Forward APNs delivery did not complete');
    }
    return 'retry';
  };
}
