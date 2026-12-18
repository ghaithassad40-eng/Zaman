
-- Audit-grade record of every bulk-discount application + per-product
-- before/after snapshots so the operator can fully revert one run.
create table if not exists public.bulk_price_runs (
  id uuid primary key default gen_random_uuid(),
  applied_at timestamptz not null default now(),
  applied_by uuid references auth.users(id) on delete set null,
  kind text not null check (kind in ('percent', 'fixed')),
  value numeric(14, 3) not null,
  scope_label text not null,            -- human-readable filter summary
  products_count int not null,
  total_markdown numeric(14, 3) not null,
  reversed_at timestamptz,
  reversed_by uuid references auth.users(id) on delete set null,
  note text
);

create table if not exists public.bulk_price_changes (
  id uuid primary key default gen_random_uuid(),
  run_id uuid not null references public.bulk_price_runs(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  old_price numeric(14, 3) not null,
  new_price numeric(14, 3) not null
);
create index if not exists idx_bulk_changes_run on public.bulk_price_changes(run_id);
create index if not exists idx_bulk_changes_product on public.bulk_price_changes(product_id);

alter table public.bulk_price_runs enable row level security;
alter table public.bulk_price_changes enable row level security;
revoke all on public.bulk_price_runs, public.bulk_price_changes from anon, public;
grant select, insert, update on public.bulk_price_runs to authenticated;
grant select, insert, delete on public.bulk_price_changes to authenticated;
drop policy if exists "p_read_runs" on public.bulk_price_runs;
create policy "p_read_runs" on public.bulk_price_runs for select to authenticated using (public.is_partner());
drop policy if exists "p_write_runs" on public.bulk_price_runs;
create policy "p_write_runs" on public.bulk_price_runs for all to authenticated using (public.is_partner()) with check (public.is_partner());
drop policy if exists "p_read_changes" on public.bulk_price_changes;
create policy "p_read_changes" on public.bulk_price_changes for select to authenticated using (public.is_partner());
drop policy if exists "p_write_changes" on public.bulk_price_changes;
create policy "p_write_changes" on public.bulk_price_changes for all to authenticated using (public.is_partner()) with check (public.is_partner());

/**
 * Apply a bulk discount to default_selling_price.
 *
 * p_kind   'percent' or 'fixed'
 * p_value  % off (0..95) when percent; JOD amount off when fixed
 * p_gender NULL or 'men'/'women'/'unisex'
 * p_watch_type NULL or one of the watch_type values
 * p_brand  NULL or exact brand match
 *
 * Discounts apply only to products whose current default_selling_price > 0
 * (otherwise we'd be discounting from zero). The new price floors at 0.001
 * (we never write a negative or zero price).
 */
create or replace function public.apply_bulk_discount(
  p_kind text,
  p_value numeric,
  p_gender text default null,
  p_watch_type text default null,
  p_brand text default null,
  p_note text default null
) returns table (run_id uuid, products_count int, total_markdown numeric)
language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_run_id uuid;
  v_scope text;
  v_count int := 0;
  v_total numeric := 0;
begin
  if not public.is_partner() then raise exception 'Not authorised'; end if;
  if p_kind not in ('percent','fixed') then raise exception 'Bad kind'; end if;
  if p_value <= 0 then raise exception 'Value must be positive'; end if;
  if p_kind = 'percent' and p_value > 95 then raise exception 'Percent capped at 95'; end if;

  v_scope := coalesce(
    nullif(concat_ws(' · ',
      nullif(p_gender, '')::text,
      nullif(p_watch_type, '')::text,
      nullif(p_brand, '')::text
    ), ''), 'All products');

  insert into bulk_price_runs (kind, value, scope_label, products_count, total_markdown, applied_by, note)
  values (p_kind, p_value, v_scope, 0, 0, v_uid, p_note)
  returning id into v_run_id;

  with eligible as (
    select id, default_selling_price as old_p,
           greatest(0.001,
             case when p_kind = 'percent'
               then round(default_selling_price * (1 - p_value / 100.0), 3)
               else round(default_selling_price - p_value, 3)
             end) as new_p
    from products
    where is_active and deleted_at is null
      and default_selling_price > 0
      and (p_gender is null or gender = p_gender)
      and (p_watch_type is null or watch_type = p_watch_type)
      and (p_brand is null or brand = p_brand)
  ),
  changed as (
    insert into bulk_price_changes (run_id, product_id, old_price, new_price)
    select v_run_id, e.id, e.old_p, e.new_p
    from eligible e where e.new_p < e.old_p
    returning product_id, old_price, new_price
  ),
  upd as (
    update products p
       set default_selling_price = c.new_price
      from changed c
     where p.id = c.product_id
    returning 1
  )
  select count(*)::int, coalesce(sum(old_price - new_price), 0)::numeric(14,3)
    into v_count, v_total
    from changed;

  update bulk_price_runs
    set products_count = v_count, total_markdown = v_total
    where id = v_run_id;

  return query select v_run_id, v_count, v_total;
end $$;
revoke execute on function public.apply_bulk_discount(text, numeric, text, text, text, text) from public, anon;
grant execute on function public.apply_bulk_discount(text, numeric, text, text, text, text) to authenticated;

/**
 * Revert a run by restoring every snapshot row's old_price. Idempotent —
 * a second call returns 0 affected. Marks the run as reversed.
 */
create or replace function public.revert_bulk_discount(p_run_id uuid)
returns table (restored_count int)
language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_count int := 0;
begin
  if not public.is_partner() then raise exception 'Not authorised'; end if;
  if (select reversed_at from bulk_price_runs where id = p_run_id) is not null then
    return query select 0;
    return;
  end if;
  with restored as (
    update products p
       set default_selling_price = c.old_price
      from bulk_price_changes c
     where c.run_id = p_run_id and c.product_id = p.id
    returning 1
  )
  select count(*)::int into v_count from restored;
  update bulk_price_runs
    set reversed_at = now(), reversed_by = v_uid
    where id = p_run_id;
  return query select v_count;
end $$;
revoke execute on function public.revert_bulk_discount(uuid) from public, anon;
grant execute on function public.revert_bulk_discount(uuid) to authenticated;
