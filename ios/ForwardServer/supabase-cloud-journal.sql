begin;

create extension if not exists pg_cron;
create extension if not exists pg_net;

alter table public.forward_trades add column if not exists last_checked_at bigint;
grant usage on schema public to service_role;
create index if not exists forward_trades_monitor
    on public.forward_trades (owner, last_checked_at asc nulls first, signal_id)
    where status = 'open';

select vault.create_secret(
    replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), secret_name
)
from (values ('forward_journal_access'), ('forward_journal_monitor')) as required(secret_name)
where not exists (select 1 from vault.secrets where name = secret_name);

create or replace function public.authorize_forward_request(token text, scheduled boolean)
returns boolean
language sql
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from vault.decrypted_secrets
        where name = case when scheduled then 'forward_journal_monitor' else 'forward_journal_access' end
          and decrypted_secret = token
    );
$$;

revoke all on function public.authorize_forward_request(text, boolean) from public, anon, authenticated;
grant execute on function public.authorize_forward_request(text, boolean) to service_role;

-- After cutover, only the cloud worker should write trade outcomes.
revoke execute on function public.sync_forward_trades(jsonb) from service_role;

select cron.schedule(
    'forward-journal-monitor',
    '1-59/5 * * * *',
    $schedule$
        select net.http_post(
            url := 'https://mjrubxmysidzcmbvawys.supabase.co/functions/v1/forward-journal/monitor',
            headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || decrypted_secret),
            timeout_milliseconds := 95000
        )
        from vault.decrypted_secrets
        where name = 'forward_journal_monitor';
    $schedule$
);

commit;

select decrypted_secret as journal_access_key
from vault.decrypted_secrets
where name = 'forward_journal_access';
