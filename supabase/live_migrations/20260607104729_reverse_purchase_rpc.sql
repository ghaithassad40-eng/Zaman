
-- Safely reverse a received purchase: undo inventory adds and delete linked cash txn.
-- Refuses if items have been sold (qty_on_hand would go negative).
create or replace function public.reverse_purchase(p_purchase_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare r record; v_old_qty int; v_old_cost numeric(14,3); v_new_qty int; v_new_cost numeric(14,3); v_status purchase_status;
begin
  if not is_partner() then raise exception 'not authorized'; end if;

  select status into v_status from purchases where id = p_purchase_id and deleted_at is null;
  if v_status is null then raise exception 'purchase not found'; end if;

  -- For 'ordered' / 'shipped': nothing to reverse, just clear linked cash txn.
  if v_status in ('ordered','shipped','cancelled') then
    delete from cash_transactions where ref_table = 'purchases' and ref_id = p_purchase_id;
    return;
  end if;

  -- v_status = 'received': pre-flight check that no items were oversold.
  for r in
    select pi.product_id, pi.qty, pi.landed_unit_cost, coalesce(i.qty_on_hand,0) as on_hand
    from purchase_items pi
    left join inventory i on i.product_id = pi.product_id
    where pi.purchase_id = p_purchase_id
  loop
    if r.on_hand < r.qty then
      raise exception 'cannot reverse: % units already sold from product %', (r.qty - r.on_hand), r.product_id;
    end if;
  end loop;

  -- Safe to reverse: decrement inventory and log reversing movements.
  for r in
    select pi.product_id, pi.qty, pi.landed_unit_cost
    from purchase_items pi
    where pi.purchase_id = p_purchase_id
  loop
    select qty_on_hand, avg_unit_cost into v_old_qty, v_old_cost
    from inventory where product_id = r.product_id for update;

    v_new_qty := v_old_qty - r.qty;
    if v_new_qty <= 0 then
      v_new_cost := 0;
    else
      -- back out the contribution of this lot from the moving average
      v_new_cost := round(greatest(0, ((v_old_qty * v_old_cost) - (r.qty * r.landed_unit_cost)) / v_new_qty), 3);
    end if;

    update inventory
      set qty_on_hand = v_new_qty,
          avg_unit_cost = v_new_cost,
          updated_at = now()
    where product_id = r.product_id;

    insert into inventory_movements(product_id, movement_type, qty, unit_cost, ref_table, ref_id, created_by)
    values (r.product_id, 'adjustment', -r.qty, r.landed_unit_cost, 'purchases', p_purchase_id, auth.uid());
  end loop;

  delete from cash_transactions where ref_table = 'purchases' and ref_id = p_purchase_id;
  update purchases set status = 'cancelled', updated_at = now() where id = p_purchase_id;
end; $$;

grant execute on function public.reverse_purchase(uuid) to authenticated;
