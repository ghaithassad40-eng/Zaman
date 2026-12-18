-- Revoke anon from role-helper functions (authenticated OK — used in RLS policy evaluation)
REVOKE EXECUTE ON FUNCTION public.is_partner() FROM anon;
REVOKE EXECUTE ON FUNCTION public.is_admin_partner() FROM anon;

-- Revoke anon from email fan-out (internal — called by trigger and submit_product_request)
REVOKE EXECUTE ON FUNCTION public.fan_out_request_email(uuid) FROM anon;

-- Revoke trigger functions from all non-owner roles
-- lock_closed_period is a trigger function (RETURNS trigger), not meant for direct RPC calls
REVOKE EXECUTE ON FUNCTION public.lock_closed_period() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.lock_closed_period() FROM anon;
REVOKE EXECUTE ON FUNCTION public.lock_closed_period() FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.lock_closed_period() FROM service_role;

-- sync_customer_name is a trigger function
REVOKE EXECUTE ON FUNCTION public.sync_customer_name() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.sync_customer_name() FROM anon;
REVOKE EXECUTE ON FUNCTION public.sync_customer_name() FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.sync_customer_name() FROM service_role;

-- tg_notify_new_request is a trigger function
REVOKE EXECUTE ON FUNCTION public.tg_notify_new_request() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.tg_notify_new_request() FROM anon;
REVOKE EXECUTE ON FUNCTION public.tg_notify_new_request() FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.tg_notify_new_request() FROM service_role;