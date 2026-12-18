create or replace function adjust_inventory(p_product_id uuid, p_new_qty integer, p_note text default null)
returns void
language plpgsql security definer set search_path = public as $$
declare v_qty int; v_avg numeric(14,3); v_delta int;
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  if p_new_qty < 0 then raise exception 'quantity cannot be negative'; end if;

  insert into inventory(product_id, qty_on_hand, avg_unit_cost)
  values (p_product_id, 0, 0)
  on conflict (product_id) do nothing;

  select qty_on_hand, avg_unit_cost into v_qty, v_avg
  from inventory where product_id = p_product_id for update;

  v_delta := p_new_qty - v_qty;
  if v_delta = 0 then return; end if;

  update inventory set qty_on_hand = p_new_qty, updated_at = now() where product_id = p_product_id;

  insert into inventory_movements(product_id, movement_type, qty, unit_cost, ref_table, note, created_by)
  values (p_product_id, 'adjustment', v_delta, v_avg, 'manual', p_note, auth.uid());
end; $$;

revoke execute on function adjust_inventory(uuid, integer, text) from anon;