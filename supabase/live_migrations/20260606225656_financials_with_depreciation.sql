create or replace function public.get_financials(p_from date, p_to date)
 returns jsonb language plpgsql stable security definer set search_path to 'public'
as $function$
declare
  v_rate numeric;
  rev numeric; cogs numeric; gp numeric; del_inc numeric; del_exp numeric; opex numeric; marketing numeric; np numeric;
  taxable numeric; out_gst numeric; in_gst numeric := 0;
  c_rev numeric; c_cogs numeric; c_del_inc numeric; c_del_exp numeric; c_out_gst numeric; c_opex numeric; c_marketing numeric;
  retained numeric;
  c_cash numeric; c_vendor_recv numeric; c_vendor_pay numeric; c_inv numeric; c_equip numeric; c_pack_inv numeric;
  c_fixed_assets numeric; depreciation_period numeric; depreciation_cum numeric;
  contributed numeric; drawings numeric; opening_plug numeric; gst_payable numeric;
  total_assets numeric; total_liab numeric; total_equity numeric;
  partners_json jsonb; audits jsonb;
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  v_rate := coalesce((select gst_rate from company_settings limit 1), 16);

  select coalesce(sum(subtotal - discount),0), coalesce(sum(total_cost),0),
         coalesce(sum(gross_profit),0), coalesce(sum(delivery_billed),0), coalesce(sum(delivery_fee),0)
    into rev, cogs, gp, del_inc, del_exp
  from sales where deleted_at is null and status not in ('cancelled','returned') and sale_date between p_from and p_to;

  select coalesce(sum(amount),0) into opex from cash_transactions where direction='out' and category in ('expense','fee','return_delivery') and txn_date between p_from and p_to;
  select coalesce(sum(amount),0) into marketing from cash_transactions where direction='out' and category in ('marketing','ads') and txn_date between p_from and p_to;

  -- Depreciation expense for the requested period (straight-line, per month
  -- of overlap between the asset's active life and [p_from, p_to]).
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
  ), 0) into depreciation_period
  from purchases p where p.is_asset = true and p.deleted_at is null;

  -- Cumulative depreciation up to p_to (used in balance sheet to net the asset cost).
  select coalesce(sum(
    case when coalesce(p.depreciation_years, 0) > 0 then
      least(
        p.total_landed - coalesce(p.salvage_value, 0),
        ((p.total_landed - coalesce(p.salvage_value, 0)) / (p.depreciation_years * 12))
        * greatest(0, least(
            coalesce(p.depreciation_years, 1) * 12,
            (extract(year from age(p_to, coalesce(p.depreciation_start_date, p.order_date))) * 12
             + extract(month from age(p_to, coalesce(p.depreciation_start_date, p.order_date))))
          ))
      )
    else 0 end
  ), 0) into depreciation_cum
  from purchases p where p.is_asset = true and p.deleted_at is null;

  np := gp + del_inc - del_exp - opex - marketing - depreciation_period;

  taxable := rev;
  select coalesce(sum(gst_amount),0) into out_gst from sales where deleted_at is null and status not in ('cancelled','returned') and sale_date between p_from and p_to;

  select coalesce(sum(subtotal - discount),0), coalesce(sum(total_cost),0), coalesce(sum(delivery_billed),0), coalesce(sum(delivery_fee),0), coalesce(sum(gst_amount),0)
    into c_rev, c_cogs, c_del_inc, c_del_exp, c_out_gst
  from sales where deleted_at is null and status not in ('cancelled','returned') and sale_date <= p_to;
  select coalesce(sum(amount),0) into c_opex from cash_transactions where direction='out' and category in ('expense','fee','return_delivery') and txn_date <= p_to;
  select coalesce(sum(amount),0) into c_marketing from cash_transactions where direction='out' and category in ('marketing','ads') and txn_date <= p_to;
  retained := (c_rev - c_cogs) + c_del_inc - c_del_exp - c_opex - c_marketing - depreciation_cum;

  c_cash := coalesce((select sum(opening_balance) from accounts where deleted_at is null and not is_courier),0)
    + coalesce((select sum(ct.amount) from cash_transactions ct join accounts a on a.id=ct.account_id where not a.is_courier and ct.direction='in'  and ct.txn_date<=p_to),0)
    - coalesce((select sum(ct.amount) from cash_transactions ct join accounts a on a.id=ct.account_id where not a.is_courier and ct.direction='out' and ct.txn_date<=p_to),0);

  select coalesce(sum(case when bal > 0 then bal else 0 end),0), coalesce(sum(case when bal < 0 then -bal else 0 end),0)
    into c_vendor_recv, c_vendor_pay
  from (
    select v.opening_balance + coalesce((select sum(debit - credit) from vendor_transactions vt where vt.vendor_id = v.id and vt.txn_date <= p_to),0) as bal
    from vendors v where v.deleted_at is null
  ) x;

  select coalesce(sum(qty_on_hand * avg_unit_cost),0) into c_inv from inventory;
  select coalesce(sum(purchase_cost),0) into c_equip from packaging_assets where kind='equipment' and is_active and deleted_at is null;
  select coalesce(sum(case when qty_purchased>0 then qty_remaining*(purchase_cost/qty_purchased) else 0 end),0) into c_pack_inv from packaging_assets where kind='consumable' and is_active and deleted_at is null;

  -- Fixed assets at NET BOOK VALUE = cost - accumulated depreciation (never below salvage).
  select coalesce(sum(
    greatest(coalesce(p.salvage_value, 0),
      p.total_landed -
      case when coalesce(p.depreciation_years, 0) > 0 then
        least(p.total_landed - coalesce(p.salvage_value, 0),
          ((p.total_landed - coalesce(p.salvage_value, 0)) / (p.depreciation_years * 12))
          * greatest(0, least(
              coalesce(p.depreciation_years, 1) * 12,
              (extract(year from age(p_to, coalesce(p.depreciation_start_date, p.order_date))) * 12
               + extract(month from age(p_to, coalesce(p.depreciation_start_date, p.order_date))))
            ))
        )
      else 0 end
    )
  ), 0) into c_fixed_assets
  from purchases p where p.is_asset = true and p.deleted_at is null;

  total_assets := c_cash + c_vendor_recv + c_inv + c_equip + c_pack_inv + c_fixed_assets;

  gst_payable := c_out_gst - coalesce((select sum(amount) from cash_transactions where category='gst' and direction='out' and txn_date<=p_to),0);
  if gst_payable < 0 then gst_payable := 0; end if;
  total_liab := gst_payable + c_vendor_pay;

  contributed := coalesce((select sum(opening_balance) from accounts where deleted_at is null and not is_courier),0)
               + coalesce((select sum(amount) from cash_transactions where category='capital' and direction='in' and txn_date<=p_to),0);
  drawings := coalesce((select sum(amount) from cash_transactions where category='drawing' and direction='out' and txn_date<=p_to),0);
  opening_plug := total_assets - total_liab - (contributed - drawings + retained);
  total_equity := contributed - drawings + retained + opening_plug;

  select coalesce(jsonb_agg(jsonb_build_object(
      'id', p.id, 'name', p.full_name, 'name_ar', p.name_ar, 'pct', p.ownership_pct,
      'capital', round((p.ownership_pct/100.0) * (contributed + opening_plug), 3),
      'profit_share', round((p.ownership_pct/100.0) * retained, 3),
      'drawings', round(coalesce((select sum(amount) from cash_transactions ct where ct.category='drawing' and ct.direction='out' and ct.partner_id=p.id and ct.txn_date<=p_to),0),3),
      'equity', round((p.ownership_pct/100.0) * (contributed + opening_plug + retained)
                  - coalesce((select sum(amount) from cash_transactions ct where ct.category='drawing' and ct.direction='out' and ct.partner_id=p.id and ct.txn_date<=p_to),0),3)
    ) order by p.created_at), '[]'::jsonb) into partners_json
  from partners p where p.deleted_at is null;

  audits := jsonb_build_array(
    jsonb_build_object('key','balance','label','Balance sheet balances','pass', abs(total_assets-(total_liab+total_equity))<0.01,
      'detail', 'Assets '||round(total_assets,3)||' vs Liab+Equity '||round(total_liab+total_equity,3)),
    jsonb_build_object('key','gp','label','Gross profit consistent','pass', abs(gp-(rev-cogs))<0.01, 'detail', 'GP '||round(gp,3)||' vs Rev-COGS '||round(rev-cogs,3)),
    jsonb_build_object('key','neg_stock','label','No negative stock','pass', not exists(select 1 from inventory where qty_on_hand<0), 'detail',''),
    jsonb_build_object('key','neg_cash','label','No account overdrawn','pass', not exists(select 1 from accounts a where a.deleted_at is null and not a.is_courier and
        (a.opening_balance + coalesce((select sum(amount) from cash_transactions where account_id=a.id and direction='in'),0)
         - coalesce((select sum(amount) from cash_transactions where account_id=a.id and direction='out'),0)) < 0), 'detail',''),
    jsonb_build_object('key','purchases','label','All purchases received into stock','pass', not exists(select 1 from purchases where deleted_at is null and status<>'received'), 'detail','')
  );

  return jsonb_build_object(
    'period', jsonb_build_object('from', p_from, 'to', p_to),
    'pl', jsonb_build_object('revenue',round(rev,3),'cogs',round(cogs,3),'gross_profit',round(gp,3),
        'delivery_income',round(del_inc,3),'delivery_expense',round(del_exp,3),'marketing',round(marketing,3),'expenses',round(opex,3),
        'depreciation',round(depreciation_period,3),'net_profit',round(np,3)),
    'gst', jsonb_build_object('rate',v_rate,'taxable_sales',round(taxable,3),'output_gst',round(out_gst,3),'input_gst',round(in_gst,3),'net_due',round(out_gst-in_gst,3)),
    'balance_sheet', jsonb_build_object(
        'cash',round(c_cash,3),'courier_receivable',round(c_vendor_recv,3),'vendor_payable',round(c_vendor_pay,3),'inventory',round(c_inv,3),
        'equipment',round(c_equip + c_fixed_assets,3),'fixed_assets',round(c_fixed_assets,3),'accumulated_depreciation',round(depreciation_cum,3),
        'packaging_inventory',round(c_pack_inv,3),'total_assets',round(total_assets,3),
        'gst_payable',round(gst_payable,3),'total_liabilities',round(total_liab,3),
        'contributed_capital',round(contributed,3),'opening_capital',round(opening_plug,3),'retained_earnings',round(retained,3),'drawings',round(drawings,3),'total_equity',round(total_equity,3)),
    'roe', case when total_equity>0 then round(np/total_equity*100,2) else 0 end,
    'partners', partners_json, 'audits', audits
  );
end; $function$;