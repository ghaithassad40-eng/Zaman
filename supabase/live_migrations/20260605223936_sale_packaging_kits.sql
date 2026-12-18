-- Per-sale packaging "kit": which packaging assets shipped with this order.
create table if not exists public.sale_packaging (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references public.sales(id) on delete cascade,
  asset_id uuid not null references public.packaging_assets(id),
  qty integer not null default 1,
  unit_cost numeric(14,3) not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists sale_packaging_sale_id_idx on public.sale_packaging(sale_id);
create index if not exists sale_packaging_asset_id_idx on public.sale_packaging(asset_id);

alter table public.sale_packaging enable row level security;
drop policy if exists sale_packaging_all on public.sale_packaging;
create policy sale_packaging_all on public.sale_packaging
  for all using (is_partner()) with check (is_partner());

-- confirm_sale v5: packaging comes from the per-sale kit (sale_packaging).
-- Deducts consumable packaging stock and books packaging cost from the chosen items.
-- Falls back to the global per-order packaging cost when no kit was selected.
create or replace function public.confirm_sale(p_sale_id uuid)
  returns void
  language plpgsql
  security definer
  set search_path to 'public'
as $function$
declare
  r record; v_qty int; v_cost numeric(14,3); v_total_cost numeric(14,3) := 0;
  v_pack numeric(14,3) := 0; v_auto boolean := true; v_acc uuid; v_vendor uuid; v_sale sales%rowtype;
  v_has_kit boolean := false; v_unit numeric(14,3);
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  select coalesce(packaging_cost_per_order,0), coalesce(auto_packaging,true)
    into v_pack, v_auto from company_settings limit 1;

  -- Product stock-out + COGS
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

  -- Packaging kit selected for this sale?
  select exists(select 1 from sale_packaging where sale_id = p_sale_id) into v_has_kit;
  if v_has_kit then
    v_pack := 0;
    for r in select * from sale_packaging where sale_id = p_sale_id loop
      select case
               when pa.kind = 'consumable' and pa.qty_purchased > 0 then pa.purchase_cost / pa.qty_purchased
               when pa.kind = 'equipment' and coalesce(pa.expected_uses,0) > 0 then pa.purchase_cost / pa.expected_uses
               else 0 end
        into v_unit
        from packaging_assets pa where pa.id = r.asset_id;
      v_unit := round(coalesce(v_unit,0), 3);
      update sale_packaging set unit_cost = v_unit where id = r.id;
      update packaging_assets
         set qty_remaining = greatest(0, coalesce(qty_remaining,0) - r.qty), updated_at = now()
       where id = r.asset_id and kind = 'consumable' and qty_remaining is not null;
      v_pack := v_pack + round(v_unit * r.qty, 3);
    end loop;
  else
    if not v_auto then v_pack := 0; end if;
  end if;

  update sales set status='confirmed', packaging_cost=v_pack, total_cost=v_total_cost+v_pack,
    gross_profit = subtotal - discount - (v_total_cost+v_pack), updated_at=now()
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