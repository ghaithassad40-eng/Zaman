-- Profit distribution / dividends to partners (owners).
create table if not exists public.dividends (
  id uuid primary key default gen_random_uuid(),
  declared_on date not null default current_date,
  total_amount numeric(14,3) not null,
  note text,
  status text not null default 'declared', -- declared | paid | completed
  created_by uuid,
  created_at timestamptz not null default now()
);

create table if not exists public.dividend_shares (
  id uuid primary key default gen_random_uuid(),
  dividend_id uuid not null references public.dividends(id) on delete cascade,
  partner_id uuid not null references public.partners(id),
  pct numeric(6,3) not null default 0,
  amount numeric(14,3) not null default 0,
  account_id uuid references public.accounts(id),
  paid boolean not null default false,
  paid_on date,
  paid_by uuid,
  cash_txn_id uuid,
  confirmed boolean not null default false,
  confirmed_on timestamptz,
  confirmed_by uuid,
  note text,
  created_at timestamptz not null default now()
);
create index if not exists dividend_shares_dividend_id_idx on public.dividend_shares(dividend_id);
create index if not exists dividend_shares_partner_id_idx on public.dividend_shares(partner_id);

alter table public.dividends enable row level security;
alter table public.dividend_shares enable row level security;
drop policy if exists dividends_sel on public.dividends;
drop policy if exists dividend_shares_sel on public.dividend_shares;
create policy dividends_sel on public.dividends for select using (is_partner());
create policy dividend_shares_sel on public.dividend_shares for select using (is_partner());

-- Declare a distribution: split the total across partners by ownership %.
create or replace function public.declare_dividend(p_total numeric, p_date date, p_note text)
  returns uuid language plpgsql security definer set search_path to 'public' as $$
declare v_id uuid; v_sum numeric; r record;
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  if coalesce(p_total,0) <= 0 then raise exception 'amount must be positive'; end if;
  select coalesce(sum(ownership_pct),0) into v_sum from partners where deleted_at is null;
  if v_sum <= 0 then raise exception 'no partners with ownership share'; end if;

  insert into dividends(declared_on, total_amount, note, created_by)
    values (coalesce(p_date, current_date), round(p_total,3), nullif(p_note,''), auth.uid())
    returning id into v_id;

  for r in select id, ownership_pct from partners where deleted_at is null order by created_at loop
    insert into dividend_shares(dividend_id, partner_id, pct, amount)
      values (v_id, r.id, r.ownership_pct, round(p_total * (r.ownership_pct / v_sum), 3));
  end loop;
  return v_id;
end; $$;

-- Pay one partner's share out of a company account (booked as a drawing).
create or replace function public.pay_dividend_share(p_share_id uuid, p_account_id uuid, p_date date)
  returns void language plpgsql security definer set search_path to 'public' as $$
declare s dividend_shares%rowtype; v_txn uuid; v_name text;
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  select * into s from dividend_shares where id = p_share_id for update;
  if s.id is null then raise exception 'share not found'; end if;
  if s.paid then raise exception 'already paid'; end if;
  if p_account_id is null then raise exception 'choose an account to pay from'; end if;
  select full_name into v_name from partners where id = s.partner_id;

  insert into cash_transactions(account_id, txn_date, direction, amount, category, partner_id, ref_table, ref_id, note, created_by)
    values (p_account_id, coalesce(p_date, current_date), 'out', s.amount, 'drawing', s.partner_id, 'dividend_shares', s.id,
            'Dividend to '||coalesce(v_name,'partner'), auth.uid())
    returning id into v_txn;

  update dividend_shares set paid=true, paid_on=coalesce(p_date,current_date), paid_by=auth.uid(),
    account_id=p_account_id, cash_txn_id=v_txn where id=s.id;

  update dividends d set status = case
      when not exists(select 1 from dividend_shares ds where ds.dividend_id=d.id and not ds.paid) then 'paid'
      else 'declared' end
    where d.id = s.dividend_id;
end; $$;

-- The owner confirms they received their amount.
create or replace function public.confirm_dividend_share(p_share_id uuid)
  returns void language plpgsql security definer set search_path to 'public' as $$
declare s dividend_shares%rowtype; v_me uuid;
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  select * into s from dividend_shares where id = p_share_id for update;
  if s.id is null then raise exception 'share not found'; end if;
  if not s.paid then raise exception 'not paid yet'; end if;
  select id into v_me from partners where user_id = auth.uid();
  if v_me is null or v_me <> s.partner_id then raise exception 'only the owner can confirm receipt'; end if;

  update dividend_shares set confirmed=true, confirmed_on=now(), confirmed_by=auth.uid() where id=s.id;
  update dividends d set status='completed'
    where d.id=s.dividend_id
      and not exists(select 1 from dividend_shares ds where ds.dividend_id=d.id and not ds.confirmed);
end; $$;

-- Delete a distribution that has not been paid yet.
create or replace function public.delete_dividend(p_id uuid)
  returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  if exists(select 1 from dividend_shares where dividend_id=p_id and paid) then
    raise exception 'cannot delete — a share is already paid';
  end if;
  delete from dividends where id=p_id;
end; $$;