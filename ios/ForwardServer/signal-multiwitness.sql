-- Apply after signal-ingest.sql. Old worker keeps using ingest_signal_scan until upgraded.
begin;
create table if not exists public.signal_scan_state (
  singleton boolean primary key default true check (singleton),
  scan_at_ms bigint not null,
  successful_pairs text[] not null
);
alter table public.signal_scan_state enable row level security;
revoke all on public.signal_scan_state from public, anon, authenticated;
grant select, insert, update on public.signal_scan_state to service_role;

create table if not exists public.signal_market_alerts (
  stable_zone_id text primary key references public.signal_observations(stable_zone_id),
  initial_scan_ms bigint not null,
  initial_snapshot jsonb not null,
  promoted_scan_ms bigint,
  promoted_snapshot jsonb
);
alter table public.signal_market_alerts enable row level security;
revoke all on public.signal_market_alerts from public, anon, authenticated;
grant select, insert, update on public.signal_market_alerts to service_role;

create table if not exists public.signal_alert_cooldown (
  dedupe_group text primary key,
  stable_zone_id text not null references public.signal_observations(stable_zone_id),
  last_sent_scan_ms bigint not null
);
alter table public.signal_alert_cooldown enable row level security;
revoke all on public.signal_alert_cooldown from public, anon, authenticated;
grant select, insert, update on public.signal_alert_cooldown to service_role;

insert into public.signal_alert_cooldown (dedupe_group, stable_zone_id, last_sent_scan_ms)
select distinct on (s.symbol, s.timeframe, s.direction)
  s.symbol || ':' || s.timeframe || ':' || s.direction,
  a.stable_zone_id,
  a.initial_scan_ms
from public.signal_market_alerts a
join public.signal_observations s on s.stable_zone_id = a.stable_zone_id
order by s.symbol, s.timeframe, s.direction, a.initial_scan_ms desc
on conflict (dedupe_group) do update
  set stable_zone_id = excluded.stable_zone_id,
      last_sent_scan_ms = excluded.last_sent_scan_ms
  where excluded.last_sent_scan_ms > public.signal_alert_cooldown.last_sent_scan_ms;

-- These are observed alerts and selected forward trades, not historical backtests.
create or replace view public.signal_market_confirmation_report with (security_invoker = true) as
select s.strategy_id, s.classification_version, s.timeframe,
  count(*) as initial_alerts,
  count(*) filter (where a.promoted_scan_ms = a.initial_scan_ms) as multi_at_initial,
  count(*) filter (where a.promoted_scan_ms > a.initial_scan_ms) as later_promotions,
  count(t.signal_id) as confirmed_forward_trades,
  count(*) filter (where t.status = 'target') as targets,
  count(*) filter (where t.status = 'stop') as stops,
  count(*) filter (where t.status = 'unresolved') as unresolved_trades
from public.signal_market_alerts a
join public.signal_observations s on s.stable_zone_id = a.stable_zone_id
left join public.forward_trades t on t.owner = 'private-journal' and t.signal_id = s.signal_id
group by s.strategy_id, s.classification_version, s.timeframe;
revoke all on public.signal_market_confirmation_report from public, anon, authenticated;
grant select on public.signal_market_confirmation_report to service_role;

create or replace function public.ingest_signal_scan_v2(scan_ms bigint, successful_pairs text[], observations jsonb)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  previous public.signal_scan_state%rowtype;
  item jsonb;
  saved_id text;
  new_alerts jsonb := '[]'::jsonb;
  continuous boolean;
  symbol_key text;
  witness_key text;
  btc_key text;
  paired_continuous boolean;
  multi_continuous boolean;
  promoted_id text;
  dedupe_group_key text;
  cooldown_ms bigint;
  claimed_group text;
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
  -- Process highest-priority strategy first so BOS Major wins over CHoCH/minor
  -- when multiple strategies trigger on the same symbol/timeframe/direction in one scan.
  for item in
    select value
    from pg_catalog.jsonb_array_elements(observations) as elem(value)
    order by
      case value->>'strategy_id'
        when 'ote_bos_major' then 4
        when 'ote_choch_major' then 3
        when 'ote_bos_internal' then 2
        when 'ote_choch_minor' then 1
        else 0
      end desc,
      case when value->>'notify_multi' = 'true' then 1 else 0 end desc,
      value->>'stable_zone_id' asc
  loop
    saved_id := null;
    insert into public.signal_observations (stable_zone_id, signal_id, symbol, timeframe, direction,
      kind, scope, strategy_id, classification_version, candle_open_ms, snapshot)
    values (item->>'stable_zone_id', item->>'signal_id', item->>'symbol', item->>'timeframe',
      item->>'direction', item->>'kind', item->>'scope', item->>'strategy_id',
      item->>'classification_version', (item->>'candle_open_ms')::bigint, item->'snapshot')
    on conflict (stable_zone_id) do nothing returning stable_zone_id into saved_id;
    symbol_key := (item->>'symbol') || ':' || (item->>'timeframe');
    witness_key := (item->'snapshot'->'confluence'->>'pairSymbol') || ':' || (item->>'timeframe');
    btc_key := 'BTCUSDT:' || (item->>'timeframe');
    paired_continuous := continuous and item->>'notify_eligible' = 'true'
      and symbol_key = any(previous.successful_pairs) and witness_key = any(previous.successful_pairs)
      and symbol_key = any(successful_pairs) and witness_key = any(successful_pairs);
    multi_continuous := paired_continuous and item->>'notify_multi' = 'true'
      and btc_key = any(previous.successful_pairs) and btc_key = any(successful_pairs);
    if saved_id is not null and paired_continuous then
      dedupe_group_key := (item->>'symbol') || ':' || (item->>'timeframe') || ':' || (item->>'direction');
      cooldown_ms := case item->>'timeframe'
        when '5m' then 3600000
        when '15m' then 7200000
        when '30m' then 10800000
        when '4h' then 28800000
        when '1d' then 86400000
        else 3600000
      end;
      claimed_group := null;
      insert into public.signal_alert_cooldown (dedupe_group, stable_zone_id, last_sent_scan_ms)
      values (dedupe_group_key, saved_id, scan_ms)
      on conflict (dedupe_group) do update
        set stable_zone_id = excluded.stable_zone_id,
            last_sent_scan_ms = excluded.last_sent_scan_ms
        where excluded.last_sent_scan_ms - public.signal_alert_cooldown.last_sent_scan_ms >= cooldown_ms
      returning dedupe_group into claimed_group;
      if claimed_group is not null then
        insert into public.signal_market_alerts (stable_zone_id, initial_scan_ms, initial_snapshot, promoted_scan_ms, promoted_snapshot)
        values (saved_id, scan_ms, item->'snapshot', case when multi_continuous then scan_ms end,
          case when multi_continuous then item->'snapshot' end);
        new_alerts := new_alerts || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
          'type', case when multi_continuous then 'initial_multi' else 'initial' end, 'signal', item->'snapshot'));
      end if;
    elsif saved_id is null and multi_continuous then
      promoted_id := null;
      update public.signal_market_alerts set promoted_scan_ms=scan_ms, promoted_snapshot=item->'snapshot'
        where stable_zone_id=item->>'stable_zone_id' and promoted_scan_ms is null
          and scan_ms >= initial_scan_ms and scan_ms - initial_scan_ms <= 1800000
        returning stable_zone_id into promoted_id;
      if promoted_id is not null then
        new_alerts := new_alerts || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
          'type', 'promotion', 'signal', item->'snapshot'));
      end if;
    end if;
  end loop;
  insert into public.signal_scan_state(singleton, scan_at_ms, successful_pairs)
    values (true, scan_ms, successful_pairs)
    on conflict (singleton) do update set scan_at_ms=excluded.scan_at_ms, successful_pairs=excluded.successful_pairs;
  return new_alerts;
end;
$$;
revoke all on function public.ingest_signal_scan_v2(bigint, text[], jsonb) from public, anon, authenticated;
grant execute on function public.ingest_signal_scan_v2(bigint, text[], jsonb) to service_role;
commit;
