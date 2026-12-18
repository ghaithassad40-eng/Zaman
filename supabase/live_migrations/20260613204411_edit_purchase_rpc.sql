
/**
 * Edit a purchase's lines (name, qty, unit cost) and overhead, then resync
 * every downstream number atomically:
 *
 *   - recompute items_total, per-line overhead allocation, landed_unit_cost,
 *     and total_landed
 *   - update (or insert) the single bank cash_transactions row so the bank
 *     balance matches the new total_landed, on the (possibly new) paid account
 *   - if the purchase is already received, recompute each affected product's
 *     qty_on_hand and weighted-average cost FROM SOURCE (received purchase
 *     lines minus sales), so inventory and valuation stay correct.
 *
 * p_lines is a JSON array of:  { id, name, qty, unit_cost_jod }
 * Lines whose id is omitted from the array are deleted.
 *
 * Selling/marketing prices on products are NOT touched here.
 */
create or replace function public.edit_purchase(
  p_purchase_id uuid,
  p_lines jsonb,
  p_reference text default null,
  p_vendor_id uuid default null,
  p_paid_account_id uuid default null,
  p_order_date date default null,
  p_notes text default null,
  p_shipping numeric default 0,
  p_customs numeric default 0,
  p_clearance numeric default 0,
  p_other numeric default 0
) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_status text;
  v_overhead numeric;
  v_items_total numeric := 0;
  v_total_landed numeric;
  v_acc uuid;
  v_order_date date;
  v_keep uuid[];
  r jsonb;
  v_line_value numeric;
  v_alloc numeric;
  v_landed_unit numeric;
  v_affected uuid[];
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  select status, order_date into v_status, v_order_date from purchases where id = p_purchase_id for update;
  if v_status is null then raise exception 'purchase not found'; end if;

  v_overhead := round(coalesce(p_shipping,0)+coalesce(p_customs,0)+coalesce(p_clearance,0)+coalesce(p_other,0), 3);
  v_order_date := coalesce(p_order_date, v_order_date);

  -- Pass 1: items_total (qty * unit_cost_jod) over the incoming lines.
  for r in select * from jsonb_array_elements(p_lines) loop
    v_items_total := v_items_total + (coalesce((r->>'qty')::numeric,0) * coalesce((r->>'unit_cost_jod')::numeric,0));
  end loop;
  v_items_total := round(v_items_total, 3);
  v_total_landed := round(v_items_total + v_overhead, 3);

  -- Collect product ids touched by the edit so we can resync them after.
  select array_agg(distinct product_id) into v_affected
  from purchase_items where purchase_id = p_purchase_id;

  -- Delete lines the caller dropped.
  select array_agg((x->>'id')::uuid) into v_keep
  from jsonb_array_elements(p_lines) x where x ? 'id' and (x->>'id') is not null;
  delete from purchase_items
   where purchase_id = p_purchase_id
     and (v_keep is null or id <> all(v_keep));

  -- Pass 2: update each surviving line with its share of overhead.
  for r in select * from jsonb_array_elements(p_lines) loop
    if not (r ? 'id') or (r->>'id') is null then continue; end if;
    v_line_value := coalesce((r->>'qty')::numeric,0) * coalesce((r->>'unit_cost_jod')::numeric,0);
    if v_items_total > 0 then
      v_alloc := round(v_overhead * (v_line_value / v_items_total), 3);
    else
      v_alloc := 0;
    end if;
    if coalesce((r->>'qty')::numeric,0) > 0 then
      v_landed_unit := round(coalesce((r->>'unit_cost_jod')::numeric,0) + v_alloc / (r->>'qty')::numeric, 3);
    else
      v_landed_unit := round(coalesce((r->>'unit_cost_jod')::numeric,0), 3);
    end if;
    update purchase_items set
      name = nullif(r->>'name',''),
      qty = (r->>'qty')::int,
      unit_cost_jod = round(coalesce((r->>'unit_cost_jod')::numeric,0), 3),
      allocated_overhead = v_alloc,
      landed_unit_cost = v_landed_unit
    where id = (r->>'id')::uuid and purchase_id = p_purchase_id;
  end loop;

  -- Header + overhead.
  update purchases set
    reference = coalesce(nullif(p_reference,''), reference),
    vendor_id = coalesce(p_vendor_id, vendor_id),
    paid_account_id = coalesce(p_paid_account_id, paid_account_id),
    order_date = v_order_date,
    notes = p_notes,
    shipping_cost = round(coalesce(p_shipping,0),3),
    customs_cost = round(coalesce(p_customs,0),3),
    clearance_cost = round(coalesce(p_clearance,0),3),
    other_cost = round(coalesce(p_other,0),3),
    items_total = v_items_total,
    total_landed = v_total_landed,
    updated_at = now()
  where id = p_purchase_id;

  -- Sync the bank deduction. There should be exactly one cash row for the
  -- purchase (posted by tg_purchase_cashout on insert). Update it; if it's
  -- missing (e.g. total was 0 at insert) create one now.
  v_acc := coalesce(p_paid_account_id, (select paid_account_id from purchases where id = p_purchase_id), default_account_id());
  if exists (select 1 from cash_transactions where ref_table='purchases' and ref_id=p_purchase_id) then
    update cash_transactions set
      account_id = v_acc,
      txn_date = v_order_date,
      amount = v_total_landed,
      note = coalesce(p_reference, (select doc_no from purchases where id=p_purchase_id))
    where ref_table='purchases' and ref_id=p_purchase_id;
  elsif v_acc is not null and v_total_landed > 0 then
    insert into cash_transactions(account_id, txn_date, direction, amount, category, ref_table, ref_id, note, created_by)
    values (v_acc, v_order_date, 'out', v_total_landed, 'purchase', 'purchases', p_purchase_id, coalesce(p_reference,(select doc_no from purchases where id=p_purchase_id)), auth.uid());
  end if;

  -- If received, resync inventory qty + weighted-avg cost for affected
  -- products from source (received purchase lines minus sales).
  if v_status = 'received' then
    -- include products that might have been on dropped lines too
    select array_agg(distinct pid) into v_affected from (
      select unnest(coalesce(v_affected, array[]::uuid[])) as pid
      union
      select product_id from purchase_items where purchase_id = p_purchase_id
    ) s where pid is not null;

    if v_affected is not null then
      -- qty_on_hand from opening + received - sold
      perform recompute_inventory(pid) from unnest(v_affected) as pid;
      -- weighted-average cost from all received purchase lines for the product
      update inventory inv set
        avg_unit_cost = coalesce((
          select round(sum(pi.qty * pi.landed_unit_cost) / nullif(sum(pi.qty),0), 3)
          from purchase_items pi
          join purchases pu on pu.id = pi.purchase_id
          where pi.product_id = inv.product_id
            and pu.deleted_at is null and pu.status = 'received'
            and coalesce(pi.is_asset,false) = false
        ), inv.avg_unit_cost),
        updated_at = now()
      where inv.product_id = any(v_affected);
    end if;
  end if;
end $$;
revoke execute on function public.edit_purchase(uuid, jsonb, text, uuid, uuid, date, text, numeric, numeric, numeric, numeric) from public, anon;
grant execute on function public.edit_purchase(uuid, jsonb, text, uuid, uuid, date, text, numeric, numeric, numeric, numeric) to authenticated;
