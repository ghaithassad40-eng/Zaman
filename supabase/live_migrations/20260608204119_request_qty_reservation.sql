
-- 1) Add qty to product_requests (default 1 for backward compat)
alter table public.product_requests
  add column if not exists qty integer not null default 1 check (qty > 0);

-- 2) View: available qty per product = on_hand − sum(qty of pending requests)
create or replace view public.v_shop_availability as
select p.id as product_id,
       coalesce(i.qty_on_hand, 0) as on_hand,
       coalesce((
         select sum(pr.qty)::int from product_requests pr
         where pr.product_id = p.id and pr.status = 'pending'
       ), 0) as reserved,
       greatest(0,
         coalesce(i.qty_on_hand, 0)
         - coalesce((
             select sum(pr.qty)::int from product_requests pr
             where pr.product_id = p.id and pr.status = 'pending'
           ), 0)
       ) as available
from products p
left join inventory i on i.product_id = p.id
where p.is_active and p.deleted_at is null;

-- Anon needs to read the view to see availability on the shop
grant select on public.v_shop_availability to anon, authenticated;

-- 3) Race-safe submit RPC. Locks the inventory row, checks
-- (on_hand − pending) >= requested qty, then inserts. Two simultaneous
-- requests for the last unit can't both succeed.
create or replace function public.submit_product_request(
  p_product_id  uuid,
  p_qty         int,
  p_name        text,
  p_phone       text,
  p_email       text default null,
  p_address     text default null,
  p_notes       text default null
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_on_hand int;
  v_reserved int;
  v_available int;
  v_prod_name text;
  v_req_id uuid;
begin
  if p_product_id is null then raise exception 'product required'; end if;
  if coalesce(p_qty,0) <= 0 then raise exception 'qty must be > 0'; end if;
  if coalesce(p_name,'') = '' then raise exception 'name required'; end if;
  if coalesce(p_phone,'') = '' then raise exception 'phone required'; end if;

  -- Lock the inventory row so concurrent calls serialize on this product.
  select coalesce(qty_on_hand, 0) into v_on_hand
  from inventory
  where product_id = p_product_id
  for update;

  if v_on_hand is null then v_on_hand := 0; end if;

  -- Compute current pending reservations (locked rows update too)
  select coalesce(sum(qty)::int, 0) into v_reserved
  from product_requests
  where product_id = p_product_id and status = 'pending';

  v_available := greatest(0, v_on_hand - v_reserved);

  if p_qty > v_available then
    raise exception 'only % available — % requested', v_available, p_qty;
  end if;

  -- Snapshot product name for the request row
  select name into v_prod_name from products where id = p_product_id;

  insert into product_requests (
    product_id, product_name_snapshot, qty,
    customer_name, customer_phone, customer_email, customer_address, notes
  )
  values (
    p_product_id, coalesce(v_prod_name, 'Product'), p_qty,
    p_name, p_phone, p_email, p_address, p_notes
  )
  returning id into v_req_id;

  return v_req_id;
end; $$;

-- Anon needs to call this (it's the only path anon should use; raw INSERT
-- still works via the existing policy but doesn't have the reservation check).
grant execute on function public.submit_product_request(uuid, int, text, text, text, text, text) to anon, authenticated;
