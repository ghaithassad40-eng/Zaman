
-- Table that records when depreciation expense was actually "booked" for a
-- given asset and month. The v_assets view computes a theoretical monthly
-- figure; this table is the audit-grade record of what was actually posted.
create table if not exists public.depreciation_postings (
  id uuid primary key default gen_random_uuid(),
  asset_ref uuid not null,            -- v_assets.id (purchase_items.id OR purchases.id)
  asset_name text not null,
  period_year int not null check (period_year between 2000 and 2100),
  period_month int not null check (period_month between 1 and 12),
  amount numeric(14, 3) not null check (amount >= 0),
  note text,
  posted_at timestamptz not null default now(),
  posted_by uuid references auth.users(id) on delete set null,
  unique (asset_ref, period_year, period_month)
);

create index if not exists idx_dep_postings_period
  on public.depreciation_postings (period_year, period_month);

-- RLS: only authenticated partners can read/write. Use the existing
-- is_partner() predicate.
alter table public.depreciation_postings enable row level security;
revoke select, insert, update, delete on public.depreciation_postings from anon, public;
grant select, insert, update, delete on public.depreciation_postings to authenticated;

drop policy if exists "partners_read_dep_postings" on public.depreciation_postings;
create policy "partners_read_dep_postings"
  on public.depreciation_postings for select to authenticated
  using (public.is_partner());
drop policy if exists "partners_write_dep_postings" on public.depreciation_postings;
create policy "partners_write_dep_postings"
  on public.depreciation_postings for all to authenticated
  using (public.is_partner()) with check (public.is_partner());

-- RPC that processes depreciation for a chosen month. For every active
-- asset whose depreciation_start_date is on/before the last day of the
-- chosen month, and whose total depreciable months haven't been exhausted
-- by the chosen period, insert a depreciation_postings row. UNIQUE
-- constraint prevents double-posting the same (asset, year, month).
create or replace function public.process_depreciation(
  p_year int,
  p_month int
) returns table (posted_count int, total_amount numeric, skipped_count int)
language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_posted int := 0;
  v_skipped int := 0;
  v_total numeric := 0;
  v_period_end date := (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day')::date;
  v_period_start date := make_date(p_year, p_month, 1);
  r record;
begin
  if not public.is_partner() then
    raise exception 'Not authorised';
  end if;
  for r in
    select
      v.id, v.name, v.monthly_depreciation, v.start_date, v.months_total
    from public.v_assets v
    where v.start_date <= v_period_end
      and v.monthly_depreciation > 0
      and (
        -- Has the asset already finished depreciating before this period?
        -- months between start and the end of the chosen period:
        ((extract(year from age(v_period_end, v.start_date)) * 12
        + extract(month from age(v_period_end, v.start_date))) <= v.months_total)
      )
  loop
    -- Skip if already posted for this period (UNIQUE will reject, but
    -- explicit check lets us count the skip).
    if exists (
      select 1 from public.depreciation_postings dp
      where dp.asset_ref = r.id
        and dp.period_year = p_year
        and dp.period_month = p_month
    ) then
      v_skipped := v_skipped + 1;
      continue;
    end if;
    insert into public.depreciation_postings (asset_ref, asset_name, period_year, period_month, amount, posted_by)
    values (r.id, r.name, p_year, p_month, r.monthly_depreciation, v_uid);
    v_posted := v_posted + 1;
    v_total := v_total + r.monthly_depreciation;
  end loop;
  return query select v_posted, v_total::numeric(14,3), v_skipped;
end $$;
revoke execute on function public.process_depreciation(int, int) from public, anon;
grant execute on function public.process_depreciation(int, int) to authenticated;
