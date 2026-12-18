
-- The original constraint blocks every (sku, color) combo across all rows,
-- including ones the user already soft-deleted. That means re-creating a
-- product after deleting it fails — and importing/typing a SKU that exists
-- only as a tombstone fails too. Make it partial on non-deleted rows so the
-- soft-delete + recreate pattern works without surfacing tombstones.
alter table public.products
  drop constraint if exists products_sku_color_key;

create unique index if not exists products_sku_color_active_key
  on public.products (sku, color)
  where deleted_at is null;
