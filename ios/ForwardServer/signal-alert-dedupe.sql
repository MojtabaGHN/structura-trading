-- Apply after signal-multiwitness.sql. Archive each zone once and track visits separately.
begin;
create table if not exists public.signal_alert_visits (
  visit_key text primary key,
  last_scan_ms bigint not null,
  consumed boolean not null
);
alter table public.signal_alert_visits enable row level security;
revoke all on public.signal_alert_visits from public, anon, authenticated;
grant select, insert, update on public.signal_alert_visits to service_role;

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
  visit_id text;
  prior_visit public.signal_alert_visits%rowtype;
  eligible_now boolean;
  is_return boolean;
  sent_groups text[] := '{}';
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
    eligible_now := coalesce(item->>'notify_eligible' = 'true', false);
    paired_continuous := continuous and eligible_now
      and symbol_key = any(previous.successful_pairs) and symbol_key = any(successful_pairs)
      and (coalesce(item->>'notify_hunt' = 'true', false) or
        (witness_key = any(previous.successful_pairs) and witness_key = any(successful_pairs)));
    multi_continuous := paired_continuous and item->>'notify_multi' = 'true'
      and btc_key = any(previous.successful_pairs) and btc_key = any(successful_pairs);
    is_return := item->'snapshot'->>'returnTime' is not null;
    dedupe_group_key := symbol_key || ':' || (item->>'direction');
    visit_id := (item->>'stable_zone_id') || ':' || coalesce(item->'snapshot'->>'returnTime', 'first');
    select * into prior_visit from public.signal_alert_visits where visit_key = visit_id;
    -- Remember silent baselines too. Only a continuously observed pending visit can qualify later.
    insert into public.signal_alert_visits values (visit_id, scan_ms, eligible_now)
      on conflict (visit_key) do update set last_scan_ms = excluded.last_scan_ms,
        consumed = signal_alert_visits.consumed or excluded.consumed;
    if paired_continuous and not (dedupe_group_key = any(sent_groups))
      and ((prior_visit.visit_key is null and (saved_id is not null or is_return)) or
           (prior_visit.last_scan_ms = previous.scan_at_ms and not prior_visit.consumed))
      and (is_return or not exists (select 1 from public.signal_market_alerts
        where stable_zone_id = item->>'stable_zone_id')) then
      sent_groups := array_append(sent_groups, dedupe_group_key);
      insert into public.signal_market_alerts (stable_zone_id, initial_scan_ms, initial_snapshot, promoted_scan_ms, promoted_snapshot)
        values (item->>'stable_zone_id', scan_ms, item->'snapshot', case when multi_continuous then scan_ms end,
          case when multi_continuous then item->'snapshot' end)
        on conflict (stable_zone_id) do nothing;
      new_alerts := new_alerts || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
        'type', case when multi_continuous then 'initial_multi' else 'initial' end, 'signal', item->'snapshot'));
    elsif not is_return and multi_continuous and not (dedupe_group_key = any(sent_groups)) then
      promoted_id := null;
      update public.signal_market_alerts set promoted_scan_ms=scan_ms, promoted_snapshot=item->'snapshot'
        where stable_zone_id=item->>'stable_zone_id' and promoted_scan_ms is null
          and scan_ms >= initial_scan_ms and scan_ms - initial_scan_ms <= 1800000
        returning stable_zone_id into promoted_id;
      if promoted_id is not null then
        sent_groups := array_append(sent_groups, dedupe_group_key);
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
