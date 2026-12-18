
-- The (sku, color) partial uniqueness merged real variants: same SKU with
-- different names (different colors encoded in the name) collided whenever
-- the user-typed flow didn't capture a color. Switch the canonical
-- uniqueness key to (sku, name) which is how the operator actually thinks
-- about a variant. Existing data already has unique (sku, name) — verified
-- before applying.
drop index if exists public.products_sku_color_active_key;

create unique index if not exists products_sku_name_active_key
  on public.products (sku, name)
  where deleted_at is null;
