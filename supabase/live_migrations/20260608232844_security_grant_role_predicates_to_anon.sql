
-- is_partner/is_admin_partner are pure boolean predicates over auth.uid().
-- They return false for anon (auth.uid() IS NULL), so it's safe to let anon
-- execute them. Without this, RLS policies that reference these helpers throw
-- "permission denied" when evaluating for anon — breaking the public shop.
grant execute on function public.is_partner() to anon;
grant execute on function public.is_admin_partner() to anon;
