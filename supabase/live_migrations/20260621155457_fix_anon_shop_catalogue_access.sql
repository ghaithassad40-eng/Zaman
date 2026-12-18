-- Restore the public shop catalogue for anonymous (anon) visitors.
--
-- 1) The partner RLS policies (products_partner_all, company_settings_partner_all,
--    partners_all_requests, partners_all_reviews, inventory partner policy, ...)
--    target role `public`, which also covers `anon`. Their USING clause calls
--    is_partner(). EXECUTE on is_partner() had been revoked from anon, so every
--    anonymous read of products/reviews/requests threw
--    "permission denied for function is_partner" and the catalogue failed to load.
--    is_partner() is SECURITY DEFINER and returns false for an unauthenticated
--    visitor, so granting EXECUTE to anon is safe and does not widen data access.
grant execute on function public.is_partner() to anon;

-- 2) v_shop_availability exposes only safe columns (product_id, on_hand, reserved,
--    available). anon intentionally has NO SELECT grant on the underlying
--    inventory table (cost-basis protection), so the view must run with its
--    owner's privileges. It had been switched to security_invoker=true, which made
--    anon reads of the view fail. Restore security-definer behaviour so the shop
--    can compute availability without exposing inventory directly.
alter view public.v_shop_availability set (security_invoker = false);