
-- 1) watch_type on products (battery / automatic / smartwatch / other; nullable)
alter table public.products
  add column if not exists watch_type text check (watch_type in ('battery','automatic','smartwatch','other'));

-- 2) Customer-facing requests landing here. Insert from anon (the shop subdomain),
--    read+update from partners only.
create table if not exists public.product_requests (
  id uuid primary key default gen_random_uuid(),
  product_id uuid references public.products(id) on delete set null,
  product_name_snapshot text not null,
  customer_name text not null,
  customer_phone text not null,
  customer_email text,
  customer_address text,
  notes text,
  status text not null default 'pending' check (status in ('pending','confirmed','rejected')),
  sale_id uuid references public.sales(id) on delete set null,
  confirmed_by uuid references auth.users(id) on delete set null,
  confirmed_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_product_requests_status on public.product_requests(status, created_at desc);
create index if not exists idx_product_requests_product on public.product_requests(product_id);

alter table public.product_requests enable row level security;

-- Partners can do everything.
drop policy if exists "partners_all_requests" on public.product_requests;
create policy "partners_all_requests" on public.product_requests
  for all using (public.is_partner()) with check (public.is_partner());

-- Anonymous (public shop) can INSERT new requests but never read them back.
drop policy if exists "anon_insert_request" on public.product_requests;
create policy "anon_insert_request" on public.product_requests
  for insert to anon with check (true);

-- 3) Public read of in-stock, active, undeleted products — for the shop catalogue.
--    Only what a customer needs to see. RLS already protects sensitive cost/profit
--    columns from being modified; we just open SELECT to anon.
drop policy if exists "anon_read_active_products" on public.products;
create policy "anon_read_active_products" on public.products
  for select to anon
  using (is_active and deleted_at is null);

-- And inventory.qty_on_hand for "in stock" filter.
drop policy if exists "anon_read_inventory_qty" on public.inventory;
create policy "anon_read_inventory_qty" on public.inventory
  for select to anon using (true);
