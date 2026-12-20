begin;

create table if not exists public.forward_push_devices (
    id uuid primary key default gen_random_uuid(),
    owner text not null,
    token text not null,
    environment text not null check (environment in ('development', 'production')),
    active boolean not null default true,
    registered_at timestamptz not null default now(),
    unique (owner, token, environment)
);

create table if not exists public.forward_push_jobs (
    id uuid primary key default gen_random_uuid(),
    device_id uuid not null references public.forward_push_devices(id) on delete cascade,
    signal_id text not null,
    ticker text not null,
    outcome text not null check (outcome in ('target', 'stop')),
    attempts integer not null default 0,
    available_at timestamptz not null default now(),
    finished_at timestamptz,
    unique (device_id, signal_id, outcome)
);

create index if not exists forward_push_jobs_ready on public.forward_push_jobs (available_at)
    where finished_at is null;

alter table public.forward_push_devices enable row level security;
alter table public.forward_push_jobs enable row level security;
revoke all on public.forward_push_devices, public.forward_push_jobs from public, anon, authenticated;
grant select, insert, update on public.forward_push_devices to service_role;

create or replace function public.enqueue_forward_push()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    insert into public.forward_push_jobs (device_id, signal_id, ticker, outcome)
    select id, new.signal_id, left(coalesce(new.snapshot ->> 'ticker', new.snapshot ->> 'symbol', new.signal_id), 128), new.status
    from public.forward_push_devices where owner = new.owner and active
    on conflict (device_id, signal_id, outcome) do nothing;
    return new;
end;
$$;

revoke all on function public.enqueue_forward_push() from public, anon, authenticated;
drop trigger if exists enqueue_forward_push on public.forward_trades;
create trigger enqueue_forward_push after update of status on public.forward_trades
for each row when (old.status = 'open' and new.status in ('target', 'stop'))
execute function public.enqueue_forward_push();

create or replace function public.claim_forward_push()
returns table (job_id uuid, device_id uuid, token text, environment text, signal_id text, ticker text, outcome text, attempt integer)
language sql
security definer
set search_path = ''
as $$
    with selected as (
        select j.id
        from public.forward_push_jobs j join public.forward_push_devices d on d.id = j.device_id
        where j.finished_at is null and j.available_at <= now() and d.active
        order by j.available_at, j.id
        limit 25
        for update of j skip locked
    ), leased as (
        update public.forward_push_jobs j
        set attempts = j.attempts + 1, available_at = now() + interval '3 minutes'
        from selected where j.id = selected.id
        returning j.*
    )
    select j.id, d.id, d.token, d.environment, j.signal_id, j.ticker, j.outcome, j.attempts
    from leased j join public.forward_push_devices d on d.id = j.device_id;
$$;

create or replace function public.finish_forward_push(job uuid, attempt integer, result text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
    device uuid;
begin
    if result not in ('sent', 'invalid', 'retry') then return; end if;
    update public.forward_push_jobs j
    set finished_at = case when result in ('sent', 'invalid') then now() end,
        available_at = now() + make_interval(secs => least(3600, 30 * power(2, least(j.attempts, 7)))::double precision)
    where j.id = job and j.attempts = attempt and j.finished_at is null
    returning j.device_id into device;
    if result = 'invalid' and device is not null then
        update public.forward_push_devices set active = false where id = device;
    end if;
end;
$$;

revoke all on function public.claim_forward_push(), public.finish_forward_push(uuid, integer, text)
    from public, anon, authenticated;
grant execute on function public.claim_forward_push(), public.finish_forward_push(uuid, integer, text) to service_role;

commit;
