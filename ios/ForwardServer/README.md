# Forward testing server preparation

This directory contains the development copy and tests. The service is mounted in the local server,
but it remains disabled until configured and is not deployed to AI Studio. The iOS app has an optional
client for the endpoints. It requires Node.js 22.13 or newer with `node:sqlite` support.
`trade-service.mjs` exposes a private single-owner journal protected by a configured bearer token.

To enable on an appropriately hosted server, set both `FORWARD_DB_PATH` (absolute path on a durable
volume) and `FORWARD_API_TOKEN` (a randomly generated private ASCII token of at least 32 characters).
Use the same token in the iOS app settings; the app stores it in Keychain for that server address.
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
