-- Install before deploying forward-journal. Only the service role reads this view.
begin;
create or replace view public.forward_trade_summaries
with (security_invoker = true) as
select owner, signal_id, snapshot - 'frozenAnalysis' as snapshot,
       status, reason, outcome_candle, updated_at
from public.forward_trades;
revoke all on public.forward_trade_summaries from public, anon, authenticated;
grant select on public.forward_trade_summaries to service_role;
notify pgrst, 'reload schema';
commit;
