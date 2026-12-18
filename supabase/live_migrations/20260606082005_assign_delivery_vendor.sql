-- Step 3 "Contact delivery": assign the courier to the order and move the COD
-- (booked at confirm time) onto that courier's statement.
create or replace function public.assign_delivery_vendor(p_sale_id uuid, p_vendor_id uuid)
  returns void language plpgsql security definer set search_path to 'public' as $$
declare v_sale sales%rowtype;
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  if p_vendor_id is null then raise exception 'choose a delivery company'; end if;
  select * into v_sale from sales where id = p_sale_id for update;
  if v_sale.id is null then raise exception 'sale not found'; end if;

  update sales set delivery_vendor_id = p_vendor_id, updated_at = now(),
    fulfillment_stage = greatest(fulfillment_stage, 3) where id = p_sale_id;

  if exists(select 1 from vendor_transactions where ref_table='sales' and ref_id=p_sale_id) then
    update vendor_transactions set vendor_id = p_vendor_id where ref_table='sales' and ref_id=p_sale_id;
  elsif v_sale.payment_status='paid' and coalesce(v_sale.total,0) > 0 then
    -- COD was booked as a bank cash-in (no default courier at confirm). Move it to the courier.
    delete from cash_transactions where ref_table='sales' and ref_id=p_sale_id and category='sale' and direction='in';
    insert into vendor_transactions(vendor_id, txn_date, category, debit, ref_table, ref_id, note, created_by)
      values (p_vendor_id, v_sale.sale_date, 'cod_collected', v_sale.total, 'sales', p_sale_id, v_sale.sale_no, auth.uid());
    if coalesce(v_sale.delivery_fee,0) > 0 then
      insert into vendor_transactions(vendor_id, txn_date, category, credit, ref_table, ref_id, note, created_by)
        values (p_vendor_id, v_sale.sale_date, 'delivery_fee', v_sale.delivery_fee, 'sales', p_sale_id, 'Delivery fee '||v_sale.sale_no, auth.uid());
    end if;
  end if;
end; $$;
revoke execute on function public.assign_delivery_vendor(uuid, uuid) from anon;