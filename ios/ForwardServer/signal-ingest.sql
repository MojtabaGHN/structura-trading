-- Apply after signal-reports.sql. Do not run against production before review.
begin;
create table if not exists public.signal_scan_state (
  singleton boolean primary key default true check (singleton),
  scan_at_ms bigint not null,
  successful_pairs text[] not null
);
alter table public.signal_scan_state enable row level security;
revoke all on public.signal_scan_state from public, anon, authenticated;
grant select, insert, update on public.signal_scan_state to service_role;

create or replace function public.ingest_signal_scan(scan_ms bigint, successful_pairs text[], observations jsonb)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  previous public.signal_scan_state%rowtype;
  item jsonb;
  saved_id text;
  new_alerts jsonb := '[]'::jsonb;
  continuous boolean;
  symbol_key text;
  witness_key text;
begin
  if scan_ms is null or successful_pairs is null or jsonb_typeof(observations) <> 'array'
     or scan_ms > (extract(epoch from pg_catalog.clock_timestamp()) * 1000)::bigint + 30000
     or scan_ms < (extract(epoch from pg_catalog.clock_timestamp()) * 1000)::bigint - 180000 then
    raise exception 'Invalid scan';
  end if;
  -- Serialize concurrent executions even before the singleton row exists.
  perform pg_catalog.pg_advisory_xact_lock(785940216);
  select * into previous from public.signal_scan_state where singleton = true;
  if previous.scan_at_ms is not null and scan_ms <= previous.scan_at_ms then
    return '[]'::jsonb;
  end if;
  continuous := previous.scan_at_ms is not null and scan_ms - previous.scan_at_ms <= 300000;
  for item in select value from pg_catalog.jsonb_array_elements(observations) loop
    saved_id := null;
    insert into public.signal_observations (stable_zone_id, signal_id, symbol, timeframe, direction,
      kind, scope, strategy_id, classification_version, candle_open_ms, snapshot)
    values (item->>'stable_zone_id', item->>'signal_id', item->>'symbol', item->>'timeframe',
      item->>'direction', item->>'kind', item->>'scope', item->>'strategy_id',
      item->>'classification_version', (item->>'candle_open_ms')::bigint, item->'snapshot')
    on conflict (stable_zone_id) do nothing returning stable_zone_id into saved_id;
    symbol_key := (item->>'symbol') || ':' || (item->>'timeframe');
    witness_key := (item->'snapshot'->'confluence'->>'pairSymbol') || ':' || (item->>'timeframe');
    if saved_id is not null and continuous and item->>'notify_eligible' = 'true'
      and symbol_key = any(previous.successful_pairs) and witness_key = any(previous.successful_pairs)
      and symbol_key = any(successful_pairs) and witness_key = any(successful_pairs) then
      new_alerts := new_alerts || pg_catalog.jsonb_build_array(item->'snapshot');
    end if;
  end loop;
  insert into public.signal_scan_state(singleton, scan_at_ms, successful_pairs)
    values (true, scan_ms, successful_pairs)
    on conflict (singleton) do update set scan_at_ms=excluded.scan_at_ms, successful_pairs=excluded.successful_pairs;
  return new_alerts;
end;
$$;
revoke all on function public.ingest_signal_scan(bigint, text[], jsonb) from public, anon, authenticated;
grant execute on function public.ingest_signal_scan(bigint, text[], jsonb) to service_role;
commit;
