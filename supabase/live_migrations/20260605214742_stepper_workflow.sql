-- Receiving + QC flags per purchased item
alter table purchase_items add column if not exists received     boolean not null default false;
alter table purchase_items add column if not exists qc_quality   boolean not null default false;
alter table purchase_items add column if not exists qc_working   boolean not null default false;
alter table purchase_items add column if not exists qc_repackage boolean not null default false;
alter table purchase_items add column if not exists to_return    boolean not null default false;

-- Order fulfillment + return progress on sales (stage = steps completed)
alter table sales add column if not exists fulfillment_stage integer not null default 2;
alter table sales add column if not exists return_stage integer not null default 0;

-- Receive only the items that were checked received and not flagged for return,
-- into stock at moving-average cost.
create or replace function finalize_receiving(p_purchase_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r record; v_old_qty int; v_old_cost numeric(14,3); v_new_cost numeric(14,3);
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  for r in
    select pi.*, p.id as prod_id
    from purchase_items pi join products p on p.id = pi.product_id
    where pi.purchase_id = p_purchase_id and pi.received = true and pi.to_return = false
  loop
    insert into inventory(product_id, qty_on_hand, avg_unit_cost) values (r.prod_id, 0, 0)
      on conflict (product_id) do nothing;
    select qty_on_hand, avg_unit_cost into v_old_qty, v_old_cost from inventory where product_id = r.prod_id for update;
    if (v_old_qty + r.qty) = 0 then v_new_cost := r.landed_unit_cost;
    else v_new_cost := round(((v_old_qty*v_old_cost)+(r.qty*r.landed_unit_cost))/(v_old_qty+r.qty),3); end if;
    update inventory set qty_on_hand = v_old_qty + r.qty, avg_unit_cost = v_new_cost, updated_at = now() where product_id = r.prod_id;
    insert into inventory_movements(product_id, movement_type, qty, unit_cost, ref_table, ref_id, created_by)
    values (r.prod_id, 'purchase_in', r.qty, r.landed_unit_cost, 'purchases', p_purchase_id, auth.uid());
  end loop;
  update purchases set status = 'received', updated_at = now() where id = p_purchase_id;
end; $$;
revoke execute on function finalize_receiving(uuid) from anon;