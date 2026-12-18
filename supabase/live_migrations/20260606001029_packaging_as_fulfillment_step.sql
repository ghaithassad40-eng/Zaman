-- Packaging is now a step in fulfilment, not part of the cart.
-- pack_sale applies the chosen materials to an already-confirmed order:
-- restores any prior packaging stock, deducts the new materials, books the
-- packaging cost, recomputes profit, and marks the order "packed" (ready to hand over).
create or replace function public.pack_sale(p_sale_id uuid, p_items jsonb)
  returns void language plpgsql security definer set search_path to 'public' as $$
declare s sales%rowtype; rec record; v_unit numeric(14,3); v_pack numeric(14,3) := 0; v_product_cogs numeric(14,3);
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  select * into s from sales where id = p_sale_id for update;
  if s.id is null then raise exception 'sale not found'; end if;

  -- restore stock of any previously-applied packaging, then clear it
  for rec in select * from sale_packaging where sale_id = p_sale_id loop
    update packaging_assets set qty_remaining = coalesce(qty_remaining,0) + rec.qty, updated_at = now()
      where id = rec.asset_id and kind = 'consumable' and qty_remaining is not null;
  end loop;
  delete from sale_packaging where sale_id = p_sale_id;

  -- apply the chosen materials
  for rec in select * from jsonb_to_recordset(coalesce(p_items,'[]'::jsonb)) as x(asset_id uuid, qty int) loop
    if rec.asset_id is null or rec.qty is null or rec.qty <= 0 then continue; end if;
    select case
             when pa.kind = 'consumable' and pa.qty_purchased > 0 then pa.purchase_cost / pa.qty_purchased
             when pa.kind = 'equipment' and coalesce(pa.expected_uses,0) > 0 then pa.purchase_cost / pa.expected_uses
             else 0 end
      into v_unit from packaging_assets pa where pa.id = rec.asset_id;
    v_unit := round(coalesce(v_unit,0), 3);
    insert into sale_packaging(sale_id, asset_id, qty, unit_cost) values (p_sale_id, rec.asset_id, rec.qty, v_unit);
    update packaging_assets set qty_remaining = greatest(0, coalesce(qty_remaining,0) - rec.qty), updated_at = now()
      where id = rec.asset_id and kind = 'consumable' and qty_remaining is not null;
    v_pack := v_pack + round(v_unit * rec.qty, 3);
  end loop;

  v_product_cogs := coalesce(s.total_cost,0) - coalesce(s.packaging_cost,0);
  update sales set
    packaging_cost = v_pack,
    total_cost = v_product_cogs + v_pack,
    gross_profit = s.subtotal - s.discount - (v_product_cogs + v_pack),
    status = case when status in ('draft','confirmed') then 'packed' else status end,
    fulfillment_stage = greatest(fulfillment_stage, 2),
    updated_at = now()
  where id = p_sale_id;
end; $$;
revoke execute on function public.pack_sale(uuid, jsonb) from anon;

-- confirm_sale: do NOT charge packaging at sale time (packaging is applied later
-- in the packing step). Stock-out, COGS and COD posting are unchanged.
create or replace function public.confirm_sale(p_sale_id uuid)
  returns void language plpgsql security definer set search_path to 'public'
as $function$
declare
  r record; v_qty int; v_cost numeric(14,3); v_total_cost numeric(14,3) := 0;
  v_acc uuid; v_vendor uuid; v_sale sales%rowtype;
begin
  if not is_partner() then raise exception 'not authorized'; end if;

  for r in select * from sale_items where sale_id = p_sale_id loop
    if r.product_id is not null then
      select qty_on_hand, avg_unit_cost into v_qty, v_cost from inventory where product_id = r.product_id for update;
      if v_qty is null then raise exception 'No inventory for product %', r.product_id; end if;
      if v_qty < r.qty then raise exception 'Insufficient stock for product % (have %, need %)', r.product_id, v_qty, r.qty; end if;
      update inventory set qty_on_hand = v_qty - r.qty, updated_at = now() where product_id = r.product_id;
      update sale_items set unit_cost = v_cost where id = r.id;
      insert into inventory_movements(product_id, movement_type, qty, unit_cost, ref_table, ref_id, created_by)
      values (r.product_id, 'sale_out', -r.qty, v_cost, 'sales', p_sale_id, auth.uid());
      v_total_cost := v_total_cost + (v_cost * r.qty);
    end if;
  end loop;

  update sales set status='confirmed', packaging_cost=0, total_cost=v_total_cost,
    gross_profit = subtotal - discount - v_total_cost, updated_at=now()
    where id=p_sale_id returning * into v_sale;

  if v_sale.payment_status = 'paid' and coalesce(v_sale.total,0) > 0 then
    v_vendor := coalesce(v_sale.delivery_vendor_id, default_delivery_vendor());
    if v_vendor is not null then
      insert into vendor_transactions(vendor_id, txn_date, category, debit, ref_table, ref_id, note, created_by)
      values (v_vendor, v_sale.sale_date, 'cod_collected', v_sale.total, 'sales', v_sale.id, v_sale.sale_no, auth.uid());
      if coalesce(v_sale.delivery_fee,0) > 0 then
        insert into vendor_transactions(vendor_id, txn_date, category, credit, ref_table, ref_id, note, created_by)
        values (v_vendor, v_sale.sale_date, 'delivery_fee', v_sale.delivery_fee, 'sales', v_sale.id, 'Delivery fee '||v_sale.sale_no, auth.uid());
      end if;
    else
      v_acc := default_account_id();
      if v_acc is not null then
        insert into cash_transactions(account_id, txn_date, direction, amount, category, ref_table, ref_id, note, created_by)
        values (v_acc, v_sale.sale_date, 'in', v_sale.total, 'sale', 'sales', v_sale.id, v_sale.sale_no, auth.uid());
      end if;
    end if;
  end if;
end; $function$;