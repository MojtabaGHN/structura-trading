-- Review and deploy separately. This does not start signal collection.
begin;
create table if not exists public.signal_observations (
  stable_zone_id text primary key,
  signal_id text not null,
  symbol text not null,
  timeframe text not null,
  direction text not null check (direction in ('bullish', 'bearish')),
  kind text not null check (kind in ('BOS', 'CHoCH')),
  scope text not null check (scope in ('major', 'sub')),
  strategy_id text not null,
  classification_version text not null,
  candle_open_ms bigint not null,
  first_observed_at timestamptz not null default now(),
  snapshot jsonb not null
);
alter table public.signal_observations enable row level security;
revoke all on public.signal_observations from public, anon, authenticated;
grant select, insert on public.signal_observations to service_role;
create index if not exists signal_observations_report_idx
  on public.signal_observations (strategy_id, classification_version, timeframe, first_observed_at);

-- Confirmed forward trades are a selected subset, not a backtest of all observations.
create or replace view public.signal_strategy_report with (security_invoker = true) as
select s.strategy_id, s.classification_version, s.kind, s.scope, s.timeframe,
  count(*) as observed_signals,
  count(t.signal_id) as confirmed_forward_trades,
  count(*) filter (where t.status = 'target') as targets,
  count(*) filter (where t.status = 'stop') as stops,
  count(*) filter (where t.status = 'open') as open_trades,
  count(*) filter (where t.status = 'unresolved') as unresolved_trades
from public.signal_observations s
left join public.forward_trades t on t.signal_id = s.signal_id and t.owner = 'private-journal'
group by s.strategy_id, s.classification_version, s.kind, s.scope, s.timeframe;
revoke all on public.signal_strategy_report from public, anon, authenticated;
grant select on public.signal_strategy_report to service_role;
commit;
