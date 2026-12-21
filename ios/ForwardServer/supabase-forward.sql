begin;

create table if not exists public.forward_trades (
    owner text not null,
    signal_id text not null,
    snapshot jsonb not null,
    status text not null check (status in ('open', 'target', 'stop', 'unresolved')),
    cursor bigint not null,
    reason text,
    outcome_candle bigint,
    updated_at bigint not null,
    primary key (owner, signal_id)
);

alter table public.forward_trades enable row level security;
revoke all on public.forward_trades from public, anon, authenticated;
grant select, insert, update, delete on public.forward_trades to service_role;

create or replace function public.sync_forward_trades(trades jsonb)
returns void
language sql
security invoker
set search_path = ''
as $$
    insert into public.forward_trades as current_trade
        (owner, signal_id, snapshot, status, cursor, reason, outcome_candle, updated_at)
    select source.owner, source.signal_id, source.snapshot, source.status, source.cursor,
           source.reason, source.outcome_candle, source.updated_at
    from pg_catalog.jsonb_populate_recordset(null::public.forward_trades, trades) as source
    on conflict (owner, signal_id) do update
    set status = excluded.status,
        cursor = excluded.cursor,
        reason = excluded.reason,
        outcome_candle = excluded.outcome_candle,
        updated_at = excluded.updated_at
    where current_trade.snapshot = excluded.snapshot
        and current_trade.updated_at < excluded.updated_at;
$$;

revoke all on function public.sync_forward_trades(jsonb) from public, anon, authenticated;
grant execute on function public.sync_forward_trades(jsonb) to service_role;

commit;
