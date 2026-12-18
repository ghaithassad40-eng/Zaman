
-- Issue inventory to a partner as a drawing (no tax, no revenue).
-- Accounting: DR Drawings (equity), CR Inventory.
-- One cash_transaction (drawing OUT) on the partner's chosen equity account
-- per call, summing the cost of all items. One inventory_movement per item.
create or replace function public.issue_to_partner(
  p_partner_id uuid,
  p_account_id uuid,
  p_date date,
  p_items  jsonb,       -- [{product_id: uuid, qty: int}]
  p_note   text default null
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  it record;
  v_cost numeric(14,3);
  v_total_cost numeric(14,3) := 0;
  v_txn_id uuid;
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  if p_partner_id is null then raise exception 'partner required'; end if;
  if p_account_id is null then raise exception 'account required'; end if;
  if jsonb_array_length(coalesce(p_items,'[]'::jsonb)) = 0 then raise exception 'no items'; end if;

  -- Validate stock + compute total cost
  for it in
    select (e->>'product_id')::uuid as product_id,
           coalesce((e->>'qty')::int, 0) as qty
    from jsonb_array_elements(p_items) e
  loop
    if it.qty <= 0 then continue; end if;
    select coalesce(avg_unit_cost,0) into v_cost from inventory where product_id = it.product_id for update;
    if v_cost is null then raise exception 'product % not in inventory', it.product_id; end if;
    if (select coalesce(qty_on_hand,0) from inventory where product_id = it.product_id) < it.qty then
      raise exception 'insufficient stock for product %', it.product_id;
    end if;
    v_total_cost := v_total_cost + round(v_cost * it.qty, 3);
  end loop;

  if v_total_cost <= 0 then raise exception 'total cost must be > 0'; end if;

  -- Post the drawing cash transaction (out from partner's equity)
  insert into cash_transactions(account_id, txn_date, direction, amount, category,
                                partner_id, note, created_by)
  values (p_account_id, p_date, 'out', v_total_cost, 'drawing',
          p_partner_id,
          coalesce(p_note, 'Partner withdrawal (in kind)'),
          auth.uid())
  returning id into v_txn_id;

  -- Decrement inventory + log a movement per item
  for it in
    select (e->>'product_id')::uuid as product_id,
           coalesce((e->>'qty')::int, 0) as qty
    from jsonb_array_elements(p_items) e
  loop
    if it.qty <= 0 then continue; end if;
    select coalesce(avg_unit_cost,0) into v_cost from inventory where product_id = it.product_id;
    update inventory
      set qty_on_hand = qty_on_hand - it.qty,
          updated_at = now()
      where product_id = it.product_id;
    insert into inventory_movements(product_id, movement_type, qty, unit_cost, ref_table, ref_id, created_by, note)
    values (it.product_id, 'partner_withdrawal', -it.qty, v_cost,
            'cash_transactions', v_txn_id, auth.uid(),
            'Issued to partner');
  end loop;

  return v_txn_id;
end; $$;

grant execute on function public.issue_to_partner(uuid, uuid, date, jsonb, text) to authenticated;
