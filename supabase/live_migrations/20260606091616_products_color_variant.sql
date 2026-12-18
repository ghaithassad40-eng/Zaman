-- Color makes a product variant: the same SKU may exist in different colors.
alter table public.products add column if not exists color text;

-- Replace the SKU-only uniqueness with (SKU + color) uniqueness.
alter table public.products drop constraint if exists products_sku_key;
drop index if exists public.products_sku_key;
create unique index if not exists products_sku_color_key
  on public.products (sku, lower(coalesce(color, '')))
  where deleted_at is null;