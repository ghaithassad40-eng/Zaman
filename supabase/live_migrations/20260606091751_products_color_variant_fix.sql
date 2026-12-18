drop index if exists public.products_sku_color_key;
update public.products set color = '' where color is null;
alter table public.products alter column color set default '';
alter table public.products alter column color set not null;
create unique index if not exists products_sku_color_key on public.products (sku, color);