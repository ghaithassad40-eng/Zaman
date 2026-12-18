
-- Atomic transfer: posts one OUT and one IN cash_transactions row, linked to
-- each other via ref_table='cash_transactions' so a delete on one will clean
-- up its sibling (and so reverse_purchase-style consumers can navigate the
-- pair). Both rows share the same txn_date and amount.
create or replace function public.transfer_between_accounts(
  p_from_account uuid,
  p_to_account   uuid,
  p_amount       numeric,
  p_date         date,
  p_note         text default null
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare v_out uuid; v_in uuid;
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  if p_from_account is null or p_to_account is null then raise exception 'both accounts are required'; end if;
  if p_from_account = p_to_account then raise exception 'from and to accounts must differ'; end if;
  if coalesce(p_amount, 0) <= 0 then raise exception 'amount must be > 0'; end if;

  insert into cash_transactions(account_id, txn_date, direction, amount, category, note, created_by)
  values (p_from_account, p_date, 'out', round(p_amount, 3), 'transfer', p_note, auth.uid())
  returning id into v_out;

  insert into cash_transactions(account_id, txn_date, direction, amount, category, note, ref_table, ref_id, created_by)
  values (p_to_account, p_date, 'in', round(p_amount, 3), 'transfer', p_note, 'cash_transactions', v_out, auth.uid())
  returning id into v_in;

  -- Back-link the OUT row to the IN row so either side knows about its sibling.
  update cash_transactions set ref_table='cash_transactions', ref_id=v_in where id=v_out;
end; $$;

grant execute on function public.transfer_between_accounts(uuid, uuid, numeric, date, text) to authenticated;
