
-- Prefer user-picked paid_account_id; fall back to default. This makes the
-- trigger the single source of truth, so the wizard no longer needs to
-- post its own cash transaction (which was producing duplicates).
create or replace function public.tg_purchase_cashout()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare acc uuid := coalesce(NEW.paid_account_id, default_account_id());
begin
  if acc is not null and coalesce(NEW.total_landed,0) > 0 then
    insert into cash_transactions(account_id, txn_date, direction, amount, category, ref_table, ref_id, note, created_by)
    values (acc, NEW.order_date, 'out', NEW.total_landed, 'purchase', 'purchases', NEW.id, coalesce(NEW.reference, NEW.doc_no), auth.uid());
  end if;
  return NEW;
end; $$;
