# Signal archive and Telegram worker

This is a deployment candidate, not an active service. The updated Structura server
must be deployed first: its unified feed exposes per-symbol/timeframe scan coverage.
The worker fails closed if coverage is absent or does not match the feed snapshot.
After installing signal-reports.sql and signal-ingest.sql, deploying signal-worker,
and setting SIGNAL_TELEGRAM_BOT_TOKEN and SIGNAL_TELEGRAM_CHAT_ID as Supabase
function secrets, signal-schedule.sql can run the worker every minute. Use only one
automatic signal sender for a destination: disable the server's SQLite signal
sender when this worker is enabled. Confirmation and forward-result delivery are
separate and must not be disabled.

The database transaction serializes scans and archives each stable signal once.
The first scan is a silent baseline. A later new USDT altcoin signal is claimed
only when the BTC witness is strong, same-direction and on the same timeframe,
both pairs succeeded in consecutive scans, and the gap is at most five minutes.
Following an outage or an incomplete pair scan, baseline signals are suppressed.
This can miss signals during gaps or between scans. Upstream data may be stale even
when a fetch succeeds, so absence of stale signals cannot be guaranteed solely by
scan coverage. First observation is not the original market event time.

Claims are committed before the Telegram request to avoid duplicate delivery after
an ambiguous network failure. As a result an interrupted worker or a failed send
can permanently lose an alert. The HTTP response reports incomplete deliveries;
monitor Edge Function logs and pg_net responses (a successful Cron job by itself
only means that the HTTP request was queued). This is at-most-once, not guaranteed
delivery. The function uses server-only environment secrets; do not place tokens in
source, Git, screenshots, or chat. No production operation is performed by this file.
