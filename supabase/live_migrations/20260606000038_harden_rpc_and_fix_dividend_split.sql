-- 1) Defense-in-depth: the privileged business RPCs must never be callable by
--    unauthenticated (anon) clients. (They run as authenticated when signed in.)
revoke execute on function public.adjust_inventory(uuid, integer, text) from anon;
revoke execute on function public.claim_partner_seat(text, text) from anon;
revoke execute on function public.confirm_dividend_share(uuid) from anon;
revoke execute on function public.confirm_sale(uuid) from anon;
revoke execute on function public.declare_dividend(numeric, date, text) from anon;
revoke execute on function public.delete_dividend(uuid) from anon;
revoke execute on function public.finalize_receiving(uuid) from anon;
revoke execute on function public.get_financials(date, date) from anon;
revoke execute on function public.match_bank_line(uuid, uuid) from anon;
revoke execute on function public.next_doc_no(text) from anon;
revoke execute on function public.pay_dividend_share(uuid, uuid, date) from anon;
revoke execute on function public.receive_purchase(uuid) from anon;
revoke execute on function public.return_sale(uuid) from anon;
revoke execute on function public.set_txn_reconciled(uuid, boolean) from anon;
revoke execute on function public.unmatch_bank_line(uuid) from anon;
revoke execute on function public.is_partner() from anon;

-- sync_customer_name is a trigger function — it should never be invoked as an RPC.
revoke execute on function public.sync_customer_name() from anon, authenticated;

-- 2) declare_dividend: only split profit among partners that actually hold an
--    ownership share (previously every staff member got a zero-value share row).
create or replace function public.declare_dividend(p_total numeric, p_date date, p_note text)
  returns uuid language plpgsql security definer set search_path to 'public' as $$
declare v_id uuid; v_sum numeric; r record;
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  if coalesce(p_total,0) <= 0 then raise exception 'amount must be positive'; end if;
  select coalesce(sum(ownership_pct),0) into v_sum
    from partners where deleted_at is null and ownership_pct > 0;
  if v_sum <= 0 then raise exception 'no partners with ownership share'; end if;

  insert into dividends(declared_on, total_amount, note, created_by)
    values (coalesce(p_date, current_date), round(p_total,3), nullif(p_note,''), auth.uid())
    returning id into v_id;

  for r in select id, ownership_pct from partners
           where deleted_at is null and ownership_pct > 0 order by created_at loop
    insert into dividend_shares(dividend_id, partner_id, pct, amount)
      values (v_id, r.id, r.ownership_pct, round(p_total * (r.ownership_pct / v_sum), 3));
  end loop;
  return v_id;
end; $$;