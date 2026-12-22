import { observation } from './signal-archive.mjs';
import { isSignalNotificationEligible } from './signal-notification-filter.mjs';
import { hasMultiWitness, totalWitnessStatus } from './market-confirmation.mjs';

export async function collectSignalNotifications({ marketURL, projectURL, secretKey, botToken, chatId, fetcher = fetch }) {
  if (!/^\d{5,15}:[A-Za-z0-9_-]{20,}$/.test(botToken ?? '')) throw new Error('Telegram bot token missing or invalid');
  if (!/^(?:-?\d+|@[A-Za-z0-9_]{5,})$/.test(chatId ?? '')) throw new Error('Telegram chat ID missing or invalid');
  const response = await fetcher(new URL('/api/v1/signals/feed?refresh=1', marketURL), {
    redirect: 'error', signal: AbortSignal.timeout(100_000),
  });
  if (!response.ok) throw new Error('Signal feed unavailable');
  const feed = await response.json();
  if (feed.ok !== true || !Array.isArray(feed.items) || feed.items.length !== feed.totalActiveCount ||
      !Number.isSafeInteger(feed.lastScanAtMs) || feed.scanCoverage?.scanAtMs !== feed.lastScanAtMs ||
      !Array.isArray(feed.scanCoverage.successfulPairs) ||
      !feed.scanCoverage.successfulPairs.every(value => typeof value === 'string')) {
    throw new Error('Signal feed has no verified scan coverage');
  }
  const rows = feed.items.map(item => ({ ...observation(item), notify_eligible: isSignalNotificationEligible(item), notify_multi: hasMultiWitness(item) }));
  const result = await fetcher(new URL('/rest/v1/rpc/ingest_signal_scan_v2', projectURL), {
    method: 'POST', redirect: 'error', signal: AbortSignal.timeout(20_000),
    headers: { apikey: secretKey, 'Content-Type': 'application/json' },
    body: JSON.stringify({ scan_ms: feed.lastScanAtMs, successful_pairs: feed.scanCoverage.successfulPairs, observations: rows }),
  });
  if (!result.ok) throw new Error('Could not save signal scan');
  const alerts = await result.json();
  if (!Array.isArray(alerts)) throw new Error('Invalid signal scan response');
  let sent = 0;
  for (const event of alerts) {
    const item = event?.signal;
    if (!['initial', 'initial_multi', 'promotion'].includes(event?.type)) continue;
    if (!isSignalNotificationEligible(item)) continue;
    if (event.type !== 'initial' && !hasMultiWitness(item)) continue;
    const multi = event.type !== 'initial';
    const heading = event.type === 'promotion' ? 'تأیید چندگانه جدید' : 'سیگنال جدید';
    const market = multi ? `\nبیت‌کوین: هم‌جهت در OTE\nTOTAL2: ${totalWitnessStatus(item, 'TOTAL2')}\nTOTAL3: ${totalWitnessStatus(item, 'TOTAL3')}` : '';
    const text = `${heading} ${item.ticker}\nتایم‌فریم: ${item.timeframe}\nجهت: ${item.direction === 'bullish' ? 'خرید' : 'فروش'}\nاستراتژی: ${item.strategy?.name ?? item.kind}\nگواه: ${item.confluence.pairTicker ?? item.confluence.pairSymbol}${market}`;
    try {
      const tg = await fetcher(`https://api.telegram.org/bot${botToken}/sendMessage`, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10_000),
        headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ chat_id: chatId, text }),
      });
      if (tg.ok && (await tg.json()).ok === true) sent++;
    } catch { /* A claimed message is not retried after an ambiguous result. */ }
  }
  return { observed: rows.length, claimed: alerts.length, sent };
}
