-- Financial-year close: snapshot the official numbers and LOCK the period so no
-- one can back-date entries into an already-filed year.
create table if not exists public.fiscal_closes (
  id uuid primary key default gen_random_uuid(),
  label text not null,
  period_from date not null,
  period_to date not null,
  status text not null default 'closed',           -- closed | reopened
  snapshot jsonb,
  net_profit numeric(14,3),
  retained_earnings numeric(14,3),
  total_equity numeric(14,3),
  closed_by uuid,
  closed_at timestamptz not null default now()
);
create index if not exists fiscal_closes_status_idx on public.fiscal_closes(status, period_to);

alter table public.fiscal_closes enable row level security;
drop policy if exists fiscal_closes_sel on public.fiscal_closes;
create policy fiscal_closes_sel on public.fiscal_closes for select using (is_partner());

create or replace function public.is_admin_partner() returns boolean
  language sql stable security definer set search_path to 'public' as $$
  select exists(select 1 from partners where user_id = auth.uid() and is_admin and deleted_at is null);
$$;

-- Close a completed financial period (admin only).
create or replace function public.close_fiscal_year(p_from date, p_to date, p_label text)
  returns uuid language plpgsql security definer set search_path to 'public' as $$
declare v_id uuid; v_snap jsonb;
begin
  if not is_admin_partner() then raise exception 'only an admin partner can close the financial year'; end if;
  if p_to >= current_date then raise exception 'cannot close a period that has not ended yet'; end if;
  if exists(select 1 from fiscal_closes where status='closed' and period_to >= p_to) then
    raise exception 'this period (or a later one) is already closed';
  end if;
  v_snap := get_financials(p_from, p_to);
  insert into fiscal_closes(label, period_from, period_to, snapshot, net_profit, retained_earnings, total_equity, closed_by)
  values (p_label, p_from, p_to, v_snap,
          (v_snap->'pl'->>'net_profit')::numeric,
          (v_snap->'balance_sheet'->>'retained_earnings')::numeric,
          (v_snap->'balance_sheet'->>'total_equity')::numeric,
          auth.uid())
  returning id into v_id;
  return v_id;
end; $$;
revoke execute on function public.close_fiscal_year(date, date, text) from anon;

-- Reopen a closed year (admin only) — unlocks the period for corrections.
create or replace function public.reopen_fiscal_year(p_id uuid)
  returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not is_admin_partner() then raise exception 'only an admin partner can reopen the financial year'; end if;
  update fiscal_closes set status='reopened' where id = p_id;
end; $$;
revoke execute on function public.reopen_fiscal_year(uuid) from anon;

-- Period lock: block writes dated inside a closed period on the core ledgers.
create or replace function public.lock_closed_period() returns trigger
  language plpgsql security definer set search_path to 'public' as $$
declare v_key text; v_max date; v_date date;
begin
  v_key := case tg_table_name
    when 'sales' then 'sale_date'
    when 'cash_transactions' then 'txn_date'
    when 'vendor_transactions' then 'txn_date'
    when 'purchases' then 'order_date'
    when 'dividends' then 'declared_on'
    else null end;
  if v_key is null then return coalesce(new, old); end if;
  select max(period_to) into v_max from fiscal_closes where status='closed';
  if v_max is null then return coalesce(new, old); end if;
  if tg_op in ('INSERT','UPDATE') then
    v_date := (to_jsonb(new)->>v_key)::date;
    if v_date is not null and v_date <= v_max then
      raise exception 'Financial period is closed: % falls within a locked period (closed through %). Reopen the year to make changes.', v_date, v_max;
    end if;
  end if;
  if tg_op in ('UPDATE','DELETE') then
    v_date := (to_jsonb(old)->>v_key)::date;
    if v_date is not null and v_date <= v_max then
      raise exception 'Financial period is closed: % falls within a locked period (closed through %). Reopen the year to make changes.', v_date, v_max;
    end if;
  end if;
  return coalesce(new, old);
end; $$;

drop trigger if exists trg_lock_period on public.sales;
drop trigger if exists trg_lock_period on public.cash_transactions;
drop trigger if exists trg_lock_period on public.vendor_transactions;
drop trigger if exists trg_lock_period on public.purchases;
drop trigger if exists trg_lock_period on public.dividends;
create trigger trg_lock_period before insert or update or delete on public.sales
  for each row execute function lock_closed_period();
create trigger trg_lock_period before insert or update or delete on public.cash_transactions
  for each row execute function lock_closed_period();
create trigger trg_lock_period before insert or update or delete on public.vendor_transactions
  for each row execute function lock_closed_period();
create trigger trg_lock_period before insert or update or delete on public.purchases
  for each row execute function lock_closed_period();
create trigger trg_lock_period before insert or update or delete on public.dividends
  for each row execute function lock_closed_period();