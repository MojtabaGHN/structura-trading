import { isSignalNotificationEligible } from './signal-notification-filter.mjs';

export function hasMultiWitness(item) {
  if (!isSignalNotificationEligible(item)) return false;
  return Array.isArray(item.confluence?.marketWitnesses) && item.confluence.marketWitnesses.some(w =>
    w?.symbol === 'BTCUSDT' && w.status === 'aligned_ote' && w.direction === item.direction);
}

export function totalWitnessStatus(item, symbol) {
  const status = item.confluence?.marketWitnesses?.find(w => w.symbol === symbol)?.status;
  return status === 'aligned_ote' ? 'هم‌جهت در OTE' : status === 'waiting_ote' ? 'در انتظار OTE' :
    status === 'not_aligned' ? 'تأیید نشده' : 'نامشخص';
}
