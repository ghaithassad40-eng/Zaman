drop view if exists public.v_assets;

alter table public.purchase_items
  add column if not exists is_asset boolean not null default false,
  add column if not exists asset_name text,
  add column if not exists depreciation_years numeric(5,2),
  add column if not exists depreciation_start_date date,
  add column if not exists salvage_value numeric(14,3) not null default 0;

create or replace function public.finalize_receiving(p_purchase_id uuid)
  returns void language plpgsql security definer set search_path to 'public'
as $function$
declare
  r record; v_old_qty int; v_old_cost numeric(14,3); v_new_cost numeric(14,3); v_status text;
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  select status into v_status from purchases where id = p_purchase_id for update;
  if v_status is null then raise exception 'purchase not found'; end if;
  if v_status = 'received' then return; end if;

  for r in
    select pi.*, p.id as prod_id
    from purchase_items pi join products p on p.id = pi.product_id
    where pi.purchase_id = p_purchase_id and pi.received = true and pi.to_return = false
  loop
    if r.is_asset then
      insert into inventory_movements(product_id, movement_type, qty, unit_cost, ref_table, ref_id, note, created_by)
      values (r.prod_id, 'capitalised', 0, r.landed_unit_cost, 'purchase_items', r.id, 'Capitalised as asset', auth.uid());
      continue;
    end if;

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
end; $function$;

create or replace view public.v_assets as
select
  pi.id,
  pi.purchase_id,
  coalesce(pi.asset_name, pi.name, 'Asset') as name,
  p.vendor_id,
  v.name as vendor_name,
  round(pi.qty * pi.landed_unit_cost, 3) as cost,
  coalesce(pi.salvage_value, 0) as salvage_value,
  coalesce(pi.depreciation_years, 1) as years,
  coalesce(pi.depreciation_start_date, p.order_date) as start_date,
  least(greatest(0, (extract(year from age(current_date, coalesce(pi.depreciation_start_date, p.order_date))) * 12
       + extract(month from age(current_date, coalesce(pi.depreciation_start_date, p.order_date))))),
        coalesce(pi.depreciation_years, 1) * 12)::numeric as months_elapsed,
  coalesce(pi.depreciation_years, 1) * 12 as months_total,
  round(case when coalesce(pi.depreciation_years, 0) > 0
        then (pi.qty * pi.landed_unit_cost - coalesce(pi.salvage_value, 0)) / (pi.depreciation_years * 12)
        else 0 end, 3) as monthly_depreciation,
  round(case when coalesce(pi.depreciation_years, 0) > 0
        then (pi.qty * pi.landed_unit_cost - coalesce(pi.salvage_value, 0)) / (pi.depreciation_years * 12)
             * least(greatest(0, (extract(year from age(current_date, coalesce(pi.depreciation_start_date, p.order_date))) * 12
                 + extract(month from age(current_date, coalesce(pi.depreciation_start_date, p.order_date))))),
                 pi.depreciation_years * 12)
        else 0 end, 3) as accumulated_depreciation,
  round(greatest(coalesce(pi.salvage_value, 0),
    pi.qty * pi.landed_unit_cost
    - case when coalesce(pi.depreciation_years, 0) > 0
        then (pi.qty * pi.landed_unit_cost - coalesce(pi.salvage_value, 0)) / (pi.depreciation_years * 12)
             * least(greatest(0, (extract(year from age(current_date, coalesce(pi.depreciation_start_date, p.order_date))) * 12
                 + extract(month from age(current_date, coalesce(pi.depreciation_start_date, p.order_date))))),
                 pi.depreciation_years * 12)
        else 0 end), 3) as book_value
from public.purchase_items pi
join public.purchases p on p.id = pi.purchase_id
left join public.vendors v on v.id = p.vendor_id
where pi.is_asset = true and p.deleted_at is null
union all
select
  p.id as id, p.id as purchase_id,
  coalesce(p.asset_name, p.reference, p.doc_no, 'Asset') as name,
  p.vendor_id, v.name as vendor_name,
  p.total_landed as cost, coalesce(p.salvage_value, 0) as salvage_value,
  coalesce(p.depreciation_years, 1) as years,
  coalesce(p.depreciation_start_date, p.order_date) as start_date,
  least(greatest(0, (extract(year from age(current_date, coalesce(p.depreciation_start_date, p.order_date))) * 12
       + extract(month from age(current_date, coalesce(p.depreciation_start_date, p.order_date))))),
        coalesce(p.depreciation_years, 1) * 12)::numeric as months_elapsed,
  coalesce(p.depreciation_years, 1) * 12 as months_total,
  round(case when coalesce(p.depreciation_years, 0) > 0
        then (p.total_landed - coalesce(p.salvage_value, 0)) / (p.depreciation_years * 12) else 0 end, 3) as monthly_depreciation,
  round(case when coalesce(p.depreciation_years, 0) > 0
        then (p.total_landed - coalesce(p.salvage_value, 0)) / (p.depreciation_years * 12)
             * least(greatest(0, (extract(year from age(current_date, coalesce(p.depreciation_start_date, p.order_date))) * 12
                 + extract(month from age(current_date, coalesce(p.depreciation_start_date, p.order_date))))),
                 p.depreciation_years * 12)
        else 0 end, 3) as accumulated_depreciation,
  round(greatest(coalesce(p.salvage_value, 0),
    p.total_landed -
    case when coalesce(p.depreciation_years, 0) > 0
         then (p.total_landed - coalesce(p.salvage_value, 0)) / (p.depreciation_years * 12)
              * least(greatest(0, (extract(year from age(current_date, coalesce(p.depreciation_start_date, p.order_date))) * 12
                  + extract(month from age(current_date, coalesce(p.depreciation_start_date, p.order_date))))),
                  p.depreciation_years * 12)
         else 0 end), 3) as book_value
from public.purchases p
left join public.vendors v on v.id = p.vendor_id
where p.is_asset = true and p.deleted_at is null
  and not exists (select 1 from purchase_items pi where pi.purchase_id = p.id and pi.is_asset);