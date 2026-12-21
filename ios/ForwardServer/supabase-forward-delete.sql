-- Allow the authenticated journal Edge Function to remove a trade.
-- Client roles remain unable to access the table directly.
grant delete on public.forward_trades to service_role;
