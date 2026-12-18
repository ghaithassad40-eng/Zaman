create policy products_partner_select on public.products for select to authenticated using ((select public.is_partner()));
create policy inventory_partner_select on public.inventory for select to authenticated using ((select public.is_partner()));
create policy product_requests_partner_select on public.product_requests for select to authenticated using ((select public.is_partner()));
create policy product_reviews_partner_select on public.product_reviews for select to authenticated using ((select public.is_partner()));