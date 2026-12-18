
-- Per-product flag controlling visibility on the public shop catalogue.
-- Independent of `is_active` (which controls whether the product is sellable
-- at all in the admin app). A product can be active + on-hand but still hidden
-- from the shop, e.g. wholesale-only items or reserved-for-walk-in.
alter table public.products
  add column if not exists visible_on_shop boolean not null default true;

create index if not exists idx_products_shop_visible
  on public.products(visible_on_shop)
  where deleted_at is null and is_active and visible_on_shop;

-- Tighten anon SELECT policy so hidden products are invisible at the row level.
-- (Belt-and-braces with the client-side filter in the shop query.)
drop policy if exists "anon_read_active_products" on public.products;
create policy "anon_read_active_products" on public.products
  for select to anon
  using (is_active and visible_on_shop and deleted_at is null);
