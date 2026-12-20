# Forward testing server preparation

## Cloud journal for the current iOS app

The iOS journal uses the project's `forward-journal` Edge Function for confirmations, live journal
reads and CSV export. Supabase is the source of truth. The app does not persist new trade records
on-device and keeps only the journal credential in Keychain. The existing Structura signal API is
updated after the trade has been recorded in Supabase.

1. If `public.forward_trades` has not been created yet, run [supabase-forward.sql](supabase-forward.sql).
2. Deploy `forward-journal` from the iOS workspace using the already authenticated Supabase CLI:
   `supabase functions deploy forward-journal --project-ref mjrubxmysidzcmbvawys --no-verify-jwt`.
   For dashboard deployment, bundle `supabase/functions/forward-journal/index.ts` with esbuild
   and paste the bundle into the Edge Functions editor as `index.ts`. Disable the legacy JWT
   verification toggle for this function. Its handler checks scoped journal and scheduler tokens.
3. Run [supabase-cloud-journal.sql](supabase-cloud-journal.sql) in SQL Editor. Save the returned
   `journal_access_key` privately and enter it once under **ژورنال آنلاین فوروارد تست** in the iOS
   settings. The Supabase service key is provided to the deployed Edge Function by the platform.
4. Confirm one signal, check the row in `public.forward_trades`, check the
   `forward-journal-monitor` Cron run and export the journal from the iOS Forward Test tab.

Cron checks the existing Structura five-minute price feed independently of the iPhone.
`FORWARD_MARKET_URL` can override the Structura server origin for the Edge Function. Feed errors
leave trades open for retry. Ambiguous closed candles produce `unresolved`.
The migration disables the former SQLite mirror write RPC. Existing rows in Supabase remain in
the journal. Older phone-only and SQLite-only history is not imported by this migration.

### iPhone outcome alerts

Enable Push Notifications for Apple App ID `com.mojtaba.mobitexcode123` and refresh its
provisioning profile. Set `STRUCTURA_APNS_ENTITLEMENTS=ForwardServer/ForwardPush.entitlements`
in the signed iOS build. Set `STRUCTURA_APNS_ENVIRONMENT=development` and
`STRUCTURA_APNS_COMPILATION_CONDITION=STRUCTURA_APNS_DEVELOPMENT` for development APNs, or
`production` and `STRUCTURA_APNS_PRODUCTION` for production APNs.

Run [supabase-forward-push.sql](supabase-forward-push.sql), set the Edge Function secrets
`FORWARD_APNS_TEAM_ID`, `FORWARD_APNS_KEY_ID` and `FORWARD_APNS_PRIVATE_KEY` (the complete
APNs .p8 contents), and redeploy `forward-journal`. The app registers its APNs device token
after the user authorizes notifications. The monitor queues an alert with each definitive result
and retries failed deliveries. The app continues using foreground alerts until its push token is
accepted. Verify both APNs environments using the matching signed build, including a result while
the app is closed.

The confirmed Telegram chart is produced by the Structura server. Deploy the matching
`server.ts` and `src/engine/chartSnapshot.ts` to the host serving the app's Structura Base URL.
The iOS app sends the journal's exact entry, stop and target in the existing notify-hit request.

## Legacy local worker

This directory contains the development copy and tests. The service is mounted in the local server,
but it remains disabled until configured and is not deployed to AI Studio. It requires
Node.js 22.13 or newer with `node:sqlite` support.
`trade-service.mjs` exposes a private single-owner journal protected by a configured bearer token.

To enable on an appropriately hosted server, set both `FORWARD_DB_PATH` (absolute path on a durable
volume) and `FORWARD_API_TOKEN` (a randomly generated private ASCII token of at least 32 characters).
The legacy iOS client used the same token and stored it in Keychain for that server address.
The API is `GET /api/forward/trades` and `POST /api/forward/trades`, using `Authorization: Bearer ...`.
The token grants access to the entire journal and is not a multi-user authentication system.

In production the SQLite database **must** be on a durable, backed-up volume. A container-local
filesystem can be lost when an instance restarts, scales, or is redeployed. The polling worker also
requires an always-running server; an on-demand instance cannot provide continuous monitoring.
Do not expose these endpoints without HTTPS and a strong secret held outside source control.

Prices are inspected as closed five-minute candles. A price hit in the entry candle, a missing candle,
or both levels in the same candle is recorded as `unresolved`, since the order cannot be inferred.
Results are not exact tick-level fills. `unresolved` is excluded from wins and losses and requires
manual review or a higher-resolution source. The price provider's history limit also bounds recovery.

Telegram delivery uses a durable retry queue and the existing server bot configuration. An uncertain
result is reported as needing review, not counted as a win or loss. Delivery is at least once: a network
failure after Telegram accepts a message but before it is marked sent can cause a duplicate.

For personal testing, `start-local.command` starts the worker on this Mac with loopback-only binding,
keeps it from idle sleep, and disables the scanner and Telegram callback poller. It stores the SQLite
database and generated API key outside the repository. It prompts for Telegram credentials in the
terminal; they are not included in the repository. The Mac, terminal, internet, and a private HTTPS
connection from the iPhone must remain available. Manually sleeping or shutting down the Mac stops it.

The service does not send APNs notifications or deploy itself. Open local trades are queued for upload
once the iOS client is configured; locally closed sampled trades are not automatically promoted to
server results. Never store credentials or personal trade data in this directory or commit them.

Run the standalone checks with `node --test ForwardServer/*.test.mjs` from the iOS workspace.

## Legacy Supabase journal synchronization

Run [supabase-forward.sql](supabase-forward.sql) once in the project's SQL Editor with the Data API
enabled. Set `FORWARD_SUPABASE_URL` to the project's HTTPS URL and `FORWARD_SUPABASE_SECRET_KEY`
to a server-only `sb_secret_…` key. The local launcher prompts for the secret without displaying it
and defaults to the project's configured URL. On a hosted server, use the host's environment secret
settings. The iOS app uses the existing forward server address and journal token.

The server keeps SQLite as its working journal and sends existing and new trade snapshots and
results to the `forward_trades` table on its polling loop. Each project has its own sync checkpoints.
Failed writes are retried, and repeated uploads use the owner and signal ID to identify the same
record. Run one journal worker per project. Supabase is a one-way copy of the server journal;
restore to a fresh local server is not automatic. Local iOS trades reach Supabase after the existing
forward upload succeeds. Backtest execution and historical iOS-only closed trade import are not wired.
