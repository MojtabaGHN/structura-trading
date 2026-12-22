# Signal observation worker

The worker requests the public Structura feed, validates its complete snapshot and
stores the first observed snapshot per stable zone. Signal timestamps are candle
open times; database `first_observed_at` is the collection time. Observations begin
only after deployment and can miss signals that appear and disappear between polls,
during downtime or when an upstream market request fails. They are not historical
backtests. Repeated scans do not overwrite the first snapshot.

Prerequisites: the existing `forward_trades` table, `supabase-cloud-journal.sql`
and its private scheduler token, and the public server's unified feed. Review and
apply `signal-reports.sql` and `signal-ingest.sql`, deploy `ios/supabase/functions/signal-worker` with
legacy JWT verification disabled, then apply `signal-schedule.sql`. The worker
authenticates with the existing private scheduler token through the existing RPC.
Use Supabase's environment for project credentials; do not store credentials in
the repository. Review Cron runs, Edge Function errors and database usage.

The report groups observed signals and separately counts confirmed forward trades.
It is not a ranking, and selected trades cannot establish which strategy is best.
The worker can also send new eligible signals to Telegram when its secrets are set.
See SIGNAL-CLOUD.md for its coverage, at-most-once behavior, and deployment order.
Disable the separate SQLite scanner sender when using the worker for the same chat.
