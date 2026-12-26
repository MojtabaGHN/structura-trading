import { collectSignalNotifications } from './signal-collection.mjs';

export function createSignalWorker({ projectURL, secretKey, marketURL, botToken, chatId, fetcher = fetch }) {
  return async request => {
    if (request.method !== 'POST') return Response.json({ ok: false }, { status: 405 });
    const match = /^Bearer ([A-Za-z0-9_-]{32,256})$/.exec(request.headers.get('authorization') ?? '');
    if (!match) return Response.json({ ok: false }, { status: 401 });
    try {
      const authorization = await fetcher(new URL('/rest/v1/rpc/authorize_forward_request', projectURL), {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10_000),
        headers: { apikey: secretKey, 'Content-Type': 'application/json' },
        body: JSON.stringify({ token: match[1], scheduled: true }),
      });
      if (!authorization.ok) throw new Error('Scheduler authorization service failed');
      if (await authorization.json() !== true) return Response.json({ ok: false }, { status: 401 });
      if (new URL(request.url).pathname.endsWith('/test')) {
        if (!/^\d{5,15}:[A-Za-z0-9_-]{20,}$/.test(botToken ?? '') || !/^(?:-?\d+|@[A-Za-z0-9_]{5,})$/.test(chatId ?? '')) {
          return Response.json({ ok: false, error: 'Telegram configuration invalid' }, { status: 503 });
        }
        const test = await fetcher(`https://api.telegram.org/bot${botToken}/sendMessage`, {
          method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10_000),
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ chat_id: chatId, text: 'پیام آزمایشی اعلان Structura؛ این پیام سیگنال معامله نیست.' }),
        });
        const delivered = test.ok && (await test.json()).ok === true;
        return Response.json({ ok: delivered }, { status: delivered ? 200 : 502 });
      }
      const result = await collectSignalNotifications({ projectURL, secretKey, marketURL, botToken, chatId, fetcher });
      const expected = result.claimed - (result.deduplicated ?? 0);
      return Response.json({ ok: result.sent === expected, ...result },
        { status: result.sent === expected ? 200 : 502 });
    } catch (error) {
      // Never return arbitrary errors: a network exception can contain a secret-bearing URL.
      const safeErrors = new Set(['Telegram bot token missing or invalid', 'Telegram chat ID missing or invalid', 'Signal feed unavailable',
        'Signal feed has no verified scan coverage', 'Could not save signal scan', 'Invalid signal scan response',
        'Invalid signal classification or identity', 'Scheduler authorization service failed']);
      const reason = error instanceof Error && safeErrors.has(error.message) ? error.message : 'Signal collection failed';
      return Response.json({ ok: false, error: reason }, { status: 503 });
    }
  };
}
