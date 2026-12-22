-- Run after signal-reports.sql and after deploying signal-worker with JWT verification disabled.
-- This uses the existing private monitor token and authorization RPC from supabase-cloud-journal.sql.
begin;
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.schedule(
  'signal-observation-monitor', '* * * * *',
  $schedule$
    select net.http_post(
      url := 'https://mjrubxmysidzcmbvawys.supabase.co/functions/v1/signal-worker',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || decrypted_secret),
      timeout_milliseconds := 145000
    ) from vault.decrypted_secrets where name = 'forward_journal_monitor';
  $schedule$
);
commit;
