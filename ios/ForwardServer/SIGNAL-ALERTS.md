# Automatic Telegram signal alerts

The server sends a new signal only for a USDT altcoin with a same-direction BTC pair
at the same timeframe whose existing confluence is `strong_ote`. The BTC pair is a
witness; it does not generate a second alert. The first alert scan establishes a
baseline without sending existing signals. A signal's recorded time is its candle
open, not its exact detection time. New signals are identified by their first
appearance between consecutive scans that successfully evaluated both pairs. After
a process restart, a long scan gap, or a failed pair scan, the next observation is
treated as a baseline and not sent. This avoids replay but may miss signals during
the gap. Results still depend on the completeness and correctness of upstream data;
the scanner cannot prove an unseen signal's exact original arrival time.

Run Node 22.13+ as one continuously running instance. Set `SIGNAL_ALERT_DB_PATH` to
an absolute path on a durable, backed-up local volume outside the repository; its
parent directory must already exist and be writable by the server. Configure
`TELEGRAM_BOT_TOKEN` and `TELEGRAM_CHAT_ID` in the host's secret manager and enable
the scanner. Without a usable database, automatic alerts are disabled. Do not put
credentials or the ledger in Git. A temporary container filesystem is not durable.
Do not run multiple independent databases or multiple replicas. An on-demand host
that suspends the process cannot monitor while idle; configure an always-on host.

The ledger claims each signal before the Telegram request. This prevents retries
after an ambiguous response from duplicating a message, but a crash or delivery
failure after the claim can lose that alert. This is separate from confirmation
and forward-result notifications. The Telegram API does not provide an idempotency
key for sending a message, so exactly-once delivery cannot be guaranteed across
network failures. Deploying this code and configuring the host are separate steps;
no deployment is performed by these instructions.
