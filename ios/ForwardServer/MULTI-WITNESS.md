# Multi-witness alerts

As of 2026-12-23, the v2 migration and worker have been deployed to Supabase, the
updated iOS app was installed, and AI Studio changes were published. The public feed
returned structured `marketWitnesses` and matching `scanCoverage`; recent scheduled
worker responses succeeded. A real multi-witness promotion and the physical device
layout have not yet been verified. Existing signal notifications remain separate.

The special state means a USDT/BTC altcoin pair has same-direction strong OTE
confluence and BTCUSDT is also in a same-direction OTE on that same timeframe.
This is a descriptive condition, not a proven performance ranking. TOTAL2 and
TOTAL3 are shown separately as aligned, waiting, unconfirmed, or unknown; neither
is required for the BTC special state. Missing or failed scans are not confirmations.

The new `signal_market_alerts` table stores the initial alert snapshot and optional
promotion snapshot for later research. `signal_market_confirmation_report` reports
observed alert counts and separately counts selected confirmed forward trades; it
is not a backtest. Existing observations are not retroactively promoted. Once an
initial eligible signal has been alerted under the new version, a later BTC OTE
confirmation may generate at most one promotion while the signal is still present,
both scans cover all three pairs, and no more than 30 minutes have elapsed since
the initial alert. On an outage, long scan gap or missing data, the alert is skipped.
Claims commit before delivery: ambiguous failures can lose a message, without retry.

The new worker calls `ingest_signal_scan_v2`; deploy its SQL migration first, then
the server's structured `marketWitnesses` coverage and the worker. The old worker
continues using v1 until replaced. Supabase, server and iOS are separate releases;
the published AI Studio server has an atomic scanCoverage implementation that
differs from local server.ts and must retain it. Verify with real data before use.
This file does not deploy anything and never contains Telegram credentials.
