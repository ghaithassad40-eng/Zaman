
-- Revoke anon/PUBLIC execute on is_partner() SECURITY DEFINER function.
-- Unauthenticated callers should not be able to probe partner status.
-- authenticated retains access (used internally by other SECURITY DEFINER fns and RLS).
-- submit_product_request() is intentionally left anon-accessible (public storefront flow).
REVOKE EXECUTE ON FUNCTION public.is_partner() FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.is_partner() TO authenticated, service_role;
