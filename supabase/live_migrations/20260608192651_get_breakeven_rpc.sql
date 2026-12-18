
-- CVP (Cost-Volume-Profit) break-even analysis.
-- Fixed costs = opex + marketing + depreciation expense for the period.
-- Variable costs = COGS + delivery expense + packaging cost.
-- Contribution margin = revenue − variable. BEP revenue = fixed / CM ratio.
create or replace function public.get_breakeven(p_from date, p_to date)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_rev numeric := 0; v_cogs numeric := 0; v_delivery numeric := 0; v_packaging numeric := 0;
  v_units int := 0;
  v_opex numeric := 0; v_marketing numeric := 0; v_dep numeric := 0;
  v_variable numeric; v_fixed numeric; v_cm numeric; v_cm_ratio numeric;
  v_avg_price numeric; v_bep_rev numeric; v_bep_units numeric;
  per_product jsonb;
begin
  if not is_partner() then raise exception 'not authorized'; end if;

  -- Revenue + variable costs from sales
  select coalesce(sum(subtotal - discount), 0),
         coalesce(sum(total_cost), 0),
         coalesce(sum(delivery_fee), 0),
         coalesce(sum(packaging_cost), 0)
  into v_rev, v_cogs, v_delivery, v_packaging
  from sales
  where deleted_at is null and status not in ('cancelled','returned')
    and sale_date between p_from and p_to;

  -- Units sold
  select coalesce(sum(si.qty), 0) into v_units
  from sale_items si
  join sales s on s.id = si.sale_id
  where s.deleted_at is null and s.status not in ('cancelled','returned')
    and s.sale_date between p_from and p_to;

  -- Fixed costs
  select coalesce(sum(amount), 0) into v_opex
  from cash_transactions
  where direction='out' and category in ('expense','fee','return_delivery')
    and txn_date between p_from and p_to;

  select coalesce(sum(amount), 0) into v_marketing
  from cash_transactions
  where direction='out' and category in ('marketing','ads')
    and txn_date between p_from and p_to;

  -- Period depreciation (same straight-line logic as get_financials, simplified)
  select coalesce(sum(
    case when coalesce(p.depreciation_years, 0) > 0 then
      ((p.total_landed - coalesce(p.salvage_value, 0)) / (p.depreciation_years * 12))
      * greatest(0, least(
          coalesce(p.depreciation_years, 1) * 12,
          (extract(year from age(p_to, coalesce(p.depreciation_start_date, p.order_date))) * 12
           + extract(month from age(p_to, coalesce(p.depreciation_start_date, p.order_date))))
        ) - greatest(0,
          (extract(year from age(p_from - interval '1 day', coalesce(p.depreciation_start_date, p.order_date))) * 12
           + extract(month from age(p_from - interval '1 day', coalesce(p.depreciation_start_date, p.order_date))))
        )
      )
    else 0 end
  ), 0) into v_dep
  from purchases p where p.is_asset = true and p.deleted_at is null;

  v_variable := v_cogs + v_delivery + v_packaging;
  v_fixed    := v_opex + v_marketing + v_dep;
  v_cm       := v_rev - v_variable;
  v_cm_ratio := case when v_rev > 0 then v_cm / v_rev else 0 end;
  v_avg_price := case when v_units > 0 then v_rev / v_units else 0 end;
  v_bep_rev  := case when v_cm_ratio > 0 then v_fixed / v_cm_ratio else null end;
  v_bep_units:= case when v_avg_price > 0 and v_cm_ratio > 0 then v_bep_rev / v_avg_price else null end;

  -- Per-product break-even — units of THIS product needed to cover fixed-cost
  -- allocation, given its unit contribution.
  -- Allocation: each product's share of fixed cost = fixed * (product_revenue / total_revenue).
  -- BEP units for that product = allocated_fixed / unit_contribution.
  with prod_sales as (
    select si.product_id,
           sum(si.qty)::int as qty,
           sum(si.line_total)::numeric as rev,
           coalesce(avg(nullif(si.unit_price, 0)), 0) as avg_price,
           coalesce(avg(nullif(si.unit_cost, 0)), 0) as avg_cost
    from sale_items si
    join sales s on s.id = si.sale_id
    where s.deleted_at is null and s.status not in ('cancelled','returned')
      and s.sale_date between p_from and p_to
    group by si.product_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'product_id', p.id,
    'sku', p.sku,
    'name', p.name,
    'color', p.color,
    'units_sold', ps.qty,
    'revenue', round(ps.rev, 3),
    'unit_price', round(ps.avg_price, 3),
    'unit_cost', round(ps.avg_cost, 3),
    'unit_margin', round(ps.avg_price - ps.avg_cost, 3),
    'margin_pct', case when ps.avg_price > 0 then round(((ps.avg_price - ps.avg_cost) / ps.avg_price) * 100, 1) else 0 end,
    'allocated_fixed', case when v_rev > 0 then round(v_fixed * (ps.rev / v_rev), 3) else 0 end,
    'bep_units', case
      when ps.avg_price - ps.avg_cost > 0 and v_rev > 0
        then ceil((v_fixed * (ps.rev / v_rev)) / (ps.avg_price - ps.avg_cost))
      else null end
  ) order by ps.rev desc), '[]'::jsonb)
  into per_product
  from prod_sales ps
  join products p on p.id = ps.product_id
  where p.deleted_at is null;

  return jsonb_build_object(
    'period', jsonb_build_object('from', p_from, 'to', p_to),
    'revenue', round(v_rev, 3),
    'units_sold', v_units,
    'avg_price_per_unit', round(v_avg_price, 3),
    'variable_costs', jsonb_build_object(
      'cogs', round(v_cogs, 3),
      'delivery', round(v_delivery, 3),
      'packaging', round(v_packaging, 3),
      'total', round(v_variable, 3)
    ),
    'fixed_costs', jsonb_build_object(
      'opex', round(v_opex, 3),
      'marketing', round(v_marketing, 3),
      'depreciation', round(v_dep, 3),
      'total', round(v_fixed, 3)
    ),
    'contribution_margin', round(v_cm, 3),
    'cm_ratio', round(v_cm_ratio * 100, 2),
    'bep_revenue', round(v_bep_rev, 3),
    'bep_units', case when v_bep_units is null then null else ceil(v_bep_units) end,
    'gap_to_bep', case when v_bep_rev is null then null else round(v_bep_rev - v_rev, 3) end,
    'past_bep', v_rev >= coalesce(v_bep_rev, 0),
    'per_product', per_product
  );
end; $$;

grant execute on function public.get_breakeven(date, date) to authenticated;
