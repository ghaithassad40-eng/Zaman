alter table public.packaging_assets
  add column if not exists sku text;

create unique index if not exists packaging_assets_sku_key
  on public.packaging_assets (sku)
  where sku is not null and deleted_at is null;