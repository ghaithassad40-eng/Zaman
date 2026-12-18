-- Approximations of live-only objects (not in repo migrations)
alter type sale_status add value if not exists 'returned';
alter table partners add column if not exists role text not null default 'partner';
alter table products add column if not exists actual_cost numeric;
alter table products add column if not exists watch_type text;
alter table products add column if not exists visible_on_shop boolean not null default true;
alter table customers add column if not exists first_name text, add column if not exists last_name text;
alter table company_settings add column if not exists import_api_key text, add column if not exists whatsapp_number text, add column if not exists show_shop_prices boolean default true;
alter table sales add column if not exists fulfillment_stage int not null default 0;
create table if not exists product_reviews(id uuid primary key default gen_random_uuid(), product_id uuid, customer_name text not null, rating int not null, comment text, status text not null default 'pending', approved_at timestamptz, approved_by uuid, created_at timestamptz default now());
alter table product_reviews enable row level security;
create policy anon_insert_reviews on product_reviews for insert to anon, authenticated with check (true);
create policy reviews_read on product_reviews for select using (status='approved' or is_partner());
create policy partners_all_reviews on product_reviews for all using (is_partner()) with check (is_partner());
create policy products_shop_read on products for select to anon using (is_active and visible_on_shop and deleted_at is null);
create policy settings_shop_read on company_settings for select to anon using (true);
create or replace view v_shop_availability as select product_id, qty_on_hand as on_hand, 0 as reserved, qty_on_hand as available from inventory;
create or replace function pack_sale(p_sale_id uuid, p_items jsonb) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  if exists (select 1 from jsonb_array_elements(p_items) i where (i->>'qty')::int > 100) then raise exception 'pack failed: not enough packaging'; end if;
  update sales set status='packed' where id=p_sale_id;
end $$;
create or replace function submit_product_request(p_name text) returns void language sql as $$ select $$;
