-- v2: historical sales also book a cash inflow to the default account, so the
-- balance sheet reflects the actual money from those sales (not absorbed by
-- the opening_capital plug).
create or replace function public.convert_historicals_to_sales(p_date date)
  returns table(converted int, units int, revenue numeric, profit numeric)
  language plpgsql security definer set search_path to 'public' as $$
declare
  r record; v_sale_no text; v_sale_id uuid; v_price numeric; v_cost numeric;
  v_subtotal numeric; v_gp numeric; v_acc uuid;
  v_count int := 0; v_units int := 0; v_revenue numeric := 0; v_profit numeric := 0;
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  if p_date is null then raise exception 'date is required'; end if;
  v_acc := default_account_id();

  for r in
    select id, name, sku, historical_units_sold, historical_revenue,
           avg_selling_price, default_selling_price, expected_selling_price, actual_cost
    from products
    where deleted_at is null and historical_units_sold > 0
  loop
    v_price := coalesce(r.avg_selling_price, r.default_selling_price, r.expected_selling_price, 0);
    if v_price <= 0 then continue; end if;
    v_cost := coalesce(r.actual_cost, 0);
    v_subtotal := round(r.historical_units_sold * v_price, 3);
    v_gp := round(v_subtotal - r.historical_units_sold * v_cost, 3);
    v_sale_no := next_doc_no('sale');

    insert into sales(
      sale_no, sale_date, customer_id, status, payment_status,
      subtotal, discount, delivery_fee, delivery_billed,
      gst_rate, gst_amount, total, total_cost, packaging_cost, gross_profit,
      fulfillment_stage, notes, created_by
    ) values (
      v_sale_no, p_date, null, 'completed', 'paid',
      v_subtotal, 0, 0, 0,
      0, 0, v_subtotal, round(r.historical_units_sold * v_cost, 3), 0, v_gp,
      6, 'Historical (imported) — ' || r.sku, auth.uid()
    ) returning id into v_sale_id;

    insert into sale_items(sale_id, product_id, description, qty, unit_price, line_total, unit_cost)
    values (v_sale_id, r.id, r.name, r.historical_units_sold, v_price, v_subtotal, v_cost);

    -- Cash inflow so the balance sheet shows the money (not absorbed by the plug).
    if v_acc is not null then
      insert into cash_transactions(account_id, txn_date, direction, amount, category, ref_table, ref_id, note, created_by)
      values (v_acc, p_date, 'in', v_subtotal, 'sale', 'sales', v_sale_id, v_sale_no || ' (historical)', auth.uid());
    end if;

    insert into inventory_movements(product_id, movement_type, qty, unit_cost, ref_table, ref_id, note, created_by)
    values (r.id, 'historical_sale', -r.historical_units_sold, v_cost, 'sales', v_sale_id, 'Historical import → sale '||v_sale_no, auth.uid());

    update products set historical_units_sold = 0, historical_revenue = 0 where id = r.id;

    v_count := v_count + 1;
    v_units := v_units + r.historical_units_sold;
    v_revenue := v_revenue + v_subtotal;
    v_profit := v_profit + v_gp;
  end loop;

  return query select v_count, v_units, round(v_revenue,3), round(v_profit,3);
end; $$;
revoke execute on function public.convert_historicals_to_sales(date) from anon;