
-- Recompute inventory.qty_on_hand for one product (or all active products
-- if p_product_id is null) using the formula:
--   on_hand = opening_qty
--           + sum(received purchase qty)
--           - sum(non-cancelled non-returned non-deleted sale qty)
-- Returns the list of (product_id, before, after) for changed rows so the
-- caller can show the user what was corrected.
create or replace function public.recompute_inventory(p_product_id uuid default null)
returns table(product_id uuid, sku text, before_qty int, after_qty int)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  return query
  with computed as (
    select p.id as pid, p.sku, p.opening_qty,
           coalesce((select sum(pi.qty)::int from purchase_items pi
                     join purchases pu on pu.id=pi.purchase_id
                     where pi.product_id=p.id and pu.deleted_at is null and pu.status='received'),0) as received,
           coalesce((select sum(si.qty)::int from sale_items si
                     join sales s on s.id=si.sale_id
                     where si.product_id=p.id and s.deleted_at is null
                       and s.status not in ('cancelled','returned')),0) as sold,
           i.qty_on_hand as cur,
           coalesce(i.avg_unit_cost, p.actual_cost, 0) as cost
    from products p
    left join inventory i on i.product_id = p.id
    where p.deleted_at is null
      and (p_product_id is null or p.id = p_product_id)
  ),
  upd as (
    insert into inventory(product_id, qty_on_hand, avg_unit_cost)
    select c.pid, greatest(0, c.opening_qty + c.received - c.sold), c.cost
    from computed c
    where c.cur is distinct from greatest(0, c.opening_qty + c.received - c.sold)
       or c.cur is null
    on conflict (product_id) do update
      set qty_on_hand = excluded.qty_on_hand,
          updated_at = now()
    returning inventory.product_id, inventory.qty_on_hand
  )
  select c.pid, c.sku, coalesce(c.cur, 0), u.qty_on_hand
  from upd u join computed c on c.pid = u.product_id;
end; $$;

grant execute on function public.recompute_inventory(uuid) to authenticated;
