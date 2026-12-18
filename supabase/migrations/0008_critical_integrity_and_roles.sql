-- ============================================================================
-- Zaman Watch — Critical fixes: sale integrity, roles, anonymous access
--
-- The live database has drifted from this folder (many tables and functions
-- exist only in production). This migration is therefore written to be
-- ADDITIVE: it does not redefine confirm_sale / pack_sale / claim_partner_seat
-- or any other function whose live body is not in this repo. It adds guard
-- triggers, RESTRICTIVE policies and grants instead, and skips any table that
-- does not exist.
--
--   1. Anonymous callers can no longer execute business functions
--      (e.g. next_doc_no, which let anyone burn invoice numbers). Functions
--      used inside RLS policies stay executable so the public shop keeps
--      working (see 0006).
--   2. The public shop (anon) can read only the product and company columns it
--      displays — never cost prices or the Shein import key.
--   3. Anonymous / non-partner review submissions are forced to "pending".
--   4. Sales: totals are recalculated in the database from sale_items, and a
--      sale cannot be confirmed twice (no double stock deduction / cash).
--   5. create_sale(): one transaction for customer + sale + items + confirm +
--      packaging. Any failure rolls everything back, including the sale
--      number, so there are no duplicate sales and no numbering gaps.
--   6. Roles: "staff" can no longer see or change banks, cash, dividends,
--      fiscal closes, etc., can't edit company settings, and no non-admin can
--      change anyone's role, admin flag or ownership share (including their
--      own).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Role helpers
-- ----------------------------------------------------------------------------

-- Admin partner: is_admin flag or role = 'admin'.
create or replace function public.zw_is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from partners p
    where p.user_id = auth.uid() and p.deleted_at is null
      and (p.is_admin or p.role = 'admin')
  );
$$;

-- Finance access: any partner row that is NOT a plain staff member.
-- Rows with a NULL role predate roles and are treated as partners.
create or replace function public.zw_is_finance_user() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from partners p
    where p.user_id = auth.uid() and p.deleted_at is null
      and (p.is_admin or coalesce(p.role, 'partner') <> 'staff')
  );
$$;

-- True when the statement comes straight from the REST API (PostgREST runs
-- as anon / authenticated). Inside a SECURITY DEFINER function current_user
-- is the function owner, so trusted server-side functions pass.
create or replace function public.zw_is_direct_api_call() returns boolean
language sql stable as $$
  select current_user in ('anon', 'authenticated');
$$;

-- ----------------------------------------------------------------------------
-- 1. Function execute privileges
-- ----------------------------------------------------------------------------
do $$
declare f record;
begin
  -- Keep authenticated / service_role access, remove PUBLIC + anon.
  for f in
    select p.oid::regprocedure as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f'
      and not exists (select 1 from pg_depend d
                      where d.objid = p.oid and d.deptype = 'e')  -- skip extension functions
  loop
    execute format('grant execute on function %s to authenticated', f.sig);
    if exists (select 1 from pg_roles where rolname = 'service_role') then
      execute format('grant execute on function %s to service_role', f.sig);
    end if;
    execute format('revoke execute on function %s from public', f.sig);
    if exists (select 1 from pg_roles where rolname = 'anon') then
      execute format('revoke execute on function %s from anon', f.sig);
    end if;
  end loop;

  if not exists (select 1 from pg_roles where rolname = 'anon') then return; end if;

  -- Re-grant to anon: functions referenced by RLS policies (anon evaluates
  -- policies on the shop tables — see 0006), plus the shop's own RPCs.
  for f in
    select distinct p.oid::regprocedure as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f'
      and (
        p.proname in ('submit_product_request')
        or exists (
          select 1 from pg_policies pol
          where pol.schemaname = 'public'
            and (coalesce(pol.qual, '') || ' ' || coalesce(pol.with_check, ''))
                ~ ('(^|[^a-z0-9_])' || p.proname || '\s*\(')
        )
      )
  loop
    execute format('grant execute on function %s to anon', f.sig);
  end loop;
end $$;

-- ----------------------------------------------------------------------------
-- 2. Anonymous column access for the public shop
-- ----------------------------------------------------------------------------
do $$
declare cols text;
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then return; end if;

  -- products: only what the catalogue shows or filters on.
  select string_agg(quote_ident(column_name), ', ') into cols
  from information_schema.columns
  where table_schema = 'public' and table_name = 'products'
    and column_name in ('id','name','name_ar','brand','model','color','gender','watch_type',
                        'image_urls','default_selling_price','expected_selling_price',
                        'description','is_active','visible_on_shop','deleted_at','created_at');
  if cols is not null then
    execute 'revoke select, insert, update, delete on public.products from anon';
    execute format('grant select (%s) on public.products to anon', cols);
  end if;

  -- company_settings: contact details only. Never import_api_key.
  select string_agg(quote_ident(column_name), ', ') into cols
  from information_schema.columns
  where table_schema = 'public' and table_name = 'company_settings'
    and column_name in ('name','name_ar','phone','email','address','address_ar',
                        'instagram_handle','whatsapp_number','facebook_url',
                        'tiktok_url','show_shop_prices');
  if cols is not null then
    execute 'revoke select, insert, update, delete on public.company_settings from anon';
    execute format('grant select (%s) on public.company_settings to anon', cols);
  end if;
end $$;

-- ----------------------------------------------------------------------------
-- 3. Reviews from the public are always pending
-- ----------------------------------------------------------------------------
create or replace function public.zw_tg_review_force_pending() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not is_partner() then
    new.status := 'pending';
    new.approved_at := null;
    new.approved_by := null;
  end if;
  return new;
end; $$;

do $$ begin
  if to_regclass('public.product_reviews') is not null then
    drop trigger if exists zw_review_force_pending on public.product_reviews;
    create trigger zw_review_force_pending
      before insert or update on public.product_reviews
      for each row execute function public.zw_tg_review_force_pending();
  end if;
end $$;

-- ----------------------------------------------------------------------------
-- 4. Sale integrity
-- ----------------------------------------------------------------------------

-- Line totals are always qty × unit price.
create or replace function public.zw_tg_sale_item_line_total() returns trigger
language plpgsql as $$
begin
  new.line_total := round(coalesce(new.qty, 0) * coalesce(new.unit_price, 0), 3);
  return new;
end; $$;

drop trigger if exists zw_sale_item_line_total on public.sale_items;
create trigger zw_sale_item_line_total
  before insert or update of qty, unit_price, line_total on public.sale_items
  for each row execute function public.zw_tg_sale_item_line_total();

-- Sale header totals are recomputed from the lines on every update, so a
-- client can never post a total that doesn't match its items.
create or replace function public.zw_tg_sale_totals() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_sub numeric; v_rate numeric; v_taxable numeric;
begin
  -- Draft → confirmed: lock the tax rate to the company setting.
  if new.status = 'confirmed' and old.status = 'draft' then
    select gst_rate into v_rate from company_settings limit 1;
    if v_rate is not null then new.gst_rate := v_rate; end if;
  end if;

  select round(sum(qty * unit_price), 3) into v_sub
    from sale_items where sale_id = new.id;
  if v_sub is null then
    return new;  -- no lines yet (header inserted first) — nothing to recompute
  end if;

  new.discount     := least(greatest(coalesce(new.discount, 0), 0), v_sub);
  new.subtotal     := v_sub;
  v_taxable        := v_sub - new.discount;
  new.gst_amount   := round(v_taxable * coalesce(new.gst_rate, 0) / 100, 3);
  new.total        := round(v_taxable + new.gst_amount + coalesce(new.delivery_billed, 0), 3);
  new.gross_profit := round(v_taxable - coalesce(new.total_cost, 0), 3);
  return new;
end; $$;

drop trigger if exists zw_sale_totals on public.sales;
create trigger zw_sale_totals
  before update on public.sales
  for each row execute function public.zw_tg_sale_totals();

-- Only a draft can be confirmed. Confirming twice would deduct stock and post
-- cash twice. Fires only when a statement SETs status (UPDATE OF status), so
-- ordinary edits to a confirmed sale are unaffected.
create or replace function public.zw_tg_sale_confirm_once() returns trigger
language plpgsql as $$
begin
  if new.status = 'confirmed' and old.status <> 'draft' then
    raise exception 'Sale % is already %', old.sale_no, old.status;
  end if;
  return new;
end; $$;

drop trigger if exists zw_sale_confirm_once on public.sales;
create trigger zw_sale_confirm_once
  before update of status on public.sales
  for each row execute function public.zw_tg_sale_confirm_once();

-- Belt and braces: a sale can only take a product out of stock once.
create or replace function public.zw_tg_no_double_sale_out() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.movement_type = 'sale_out' and new.ref_table = 'sales' and exists (
    select 1 from inventory_movements m
    where m.movement_type = 'sale_out' and m.ref_table = 'sales'
      and m.ref_id = new.ref_id and m.product_id = new.product_id
      and m.created_at < now()  -- an earlier transaction, not another line of this one
  ) and not exists (
    select 1 from inventory_movements m
    where m.movement_type = 'return_in' and m.ref_table = 'sales'
      and m.ref_id = new.ref_id and m.product_id = new.product_id
  ) then
    raise exception 'Stock for this sale was already deducted';
  end if;
  return new;
end; $$;

drop trigger if exists zw_no_double_sale_out on public.inventory_movements;
create trigger zw_no_double_sale_out
  before insert on public.inventory_movements
  for each row execute function public.zw_tg_no_double_sale_out();

-- ----------------------------------------------------------------------------
-- 5. create_sale — the whole checkout in one transaction
--
-- p_customer: null, or {first_name,last_name,phone,instagram_handle,address,city}
--             (ignored when p_customer_id is given)
-- p_sale:     {discount, delivery_fee, delivery_billed}
-- p_items:    [{product_id, description, qty, unit_price}, ...]
-- p_pack:     [{asset_id, qty}, ...]  (may be empty)
-- Returns the new sale id. Totals are computed here, not by the client.
-- SECURITY INVOKER: the caller's RLS applies to every write.
-- ----------------------------------------------------------------------------
create or replace function public.create_sale(
  p_sale        jsonb,
  p_items       jsonb,
  p_customer_id uuid  default null,
  p_customer    jsonb default null,
  p_pack        jsonb default '[]'::jsonb
) returns uuid
language plpgsql security invoker set search_path = public as $$
declare
  v_cust uuid := p_customer_id;
  v_partner uuid;
  v_no text;
  v_sale uuid;
  v_name text;
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'No products selected';
  end if;
  if exists (select 1 from jsonb_array_elements(p_items) i
             where coalesce((i->>'qty')::int, 0) < 1
                or coalesce((i->>'unit_price')::numeric, -1) < 0) then
    raise exception 'Every line needs a quantity of at least 1 and a price of 0 or more';
  end if;

  if v_cust is null and p_customer is not null then
    v_name := btrim(coalesce(p_customer->>'first_name', '') || ' ' || coalesce(p_customer->>'last_name', ''));
    if v_name <> '' then
      insert into customers (first_name, last_name, name, phone, instagram_handle, address, city)
      values (nullif(btrim(p_customer->>'first_name'), ''), nullif(btrim(p_customer->>'last_name'), ''),
              v_name, nullif(btrim(p_customer->>'phone'), ''), nullif(btrim(p_customer->>'instagram_handle'), ''),
              nullif(btrim(p_customer->>'address'), ''), nullif(btrim(p_customer->>'city'), ''))
      returning id into v_cust;
    end if;
  end if;

  select id into v_partner from partners where user_id = auth.uid() and deleted_at is null;
  v_no := next_doc_no('sale');

  insert into sales (sale_no, customer_id, sold_by, status, payment_status,
                     subtotal, discount, delivery_fee, delivery_billed,
                     gst_rate, gst_amount, total, created_by)
  values (v_no, v_cust, v_partner, 'draft', 'paid',
          0, round(greatest(coalesce((p_sale->>'discount')::numeric, 0), 0), 3),
          round(greatest(coalesce((p_sale->>'delivery_fee')::numeric, 0), 0), 3),
          round(greatest(coalesce((p_sale->>'delivery_billed')::numeric, 0), 0), 3),
          coalesce((select gst_rate from company_settings limit 1), 16), 0, 0, auth.uid())
  returning id into v_sale;

  insert into sale_items (sale_id, product_id, description, qty, unit_price, line_total)
  select v_sale, (i->>'product_id')::uuid, i->>'description',
         (i->>'qty')::int, round((i->>'unit_price')::numeric, 3), 0
  from jsonb_array_elements(p_items) i;

  -- Recalculate header totals from the lines (zw_sale_totals trigger).
  update sales set updated_at = now() where id = v_sale;

  perform confirm_sale(v_sale);

  if p_pack is not null and jsonb_typeof(p_pack) = 'array' and jsonb_array_length(p_pack) > 0 then
    perform pack_sale(v_sale, p_pack);
  end if;

  return v_sale;
end; $$;

revoke execute on function public.create_sale(jsonb, jsonb, uuid, jsonb, jsonb) from public;
grant execute on function public.create_sale(jsonb, jsonb, uuid, jsonb, jsonb) to authenticated;

-- ----------------------------------------------------------------------------
-- 6. Roles
-- ----------------------------------------------------------------------------

-- 6a. Partners table: only admins may add/remove partners or change anyone's
--     role, admin flag or ownership share. Everyone else may edit only the
--     contact details on their own row. Trusted SECURITY DEFINER functions
--     (e.g. claim_partner_seat) and the service role are not affected.
-- SECURITY INVOKER on purpose: current_user must be the caller's role.
create or replace function public.zw_tg_partners_guard() returns trigger
language plpgsql security invoker set search_path = public as $$
begin
  if not zw_is_direct_api_call() or zw_is_admin() then
    return coalesce(new, old);
  end if;

  if tg_op = 'INSERT' or tg_op = 'DELETE' then
    raise exception 'Only an admin can add or remove users';
  end if;

  if old.user_id is distinct from auth.uid() then
    raise exception 'You can only edit your own profile';
  end if;
  if new.is_admin is distinct from old.is_admin
     or new.role is distinct from old.role
     or new.ownership_pct is distinct from old.ownership_pct
     or new.user_id is distinct from old.user_id
     or new.deleted_at is distinct from old.deleted_at then
    raise exception 'Only an admin can change roles, admin rights or ownership';
  end if;
  return new;
end; $$;

drop trigger if exists zw_partners_guard on public.partners;
create trigger zw_partners_guard
  before insert or update or delete on public.partners
  for each row execute function public.zw_tg_partners_guard();

-- 6b. Finance tables: staff are shut out (RESTRICTIVE = ANDed with the
--     existing partner policies). Staff may still see/update the cash rows
--     that belong to a sale, so editing a sale keeps its cash in sync.
do $$
declare t text;
begin
  foreach t in array array[
    'accounts','bank_statement_lines','dividends','dividend_shares',
    'fiscal_closes','depreciation_postings','vendor_transactions'
  ] loop
    if to_regclass('public.' || t) is not null then
      execute format('drop policy if exists zw_finance_only on public.%I', t);
      execute format($p$
        create policy zw_finance_only on public.%I as restrictive
        for all to authenticated
        using (zw_is_finance_user()) with check (zw_is_finance_user())
      $p$, t);
    end if;
  end loop;

  if to_regclass('public.cash_transactions') is not null then
    drop policy if exists zw_finance_only on public.cash_transactions;
    drop policy if exists zw_finance_read on public.cash_transactions;
    drop policy if exists zw_finance_ins on public.cash_transactions;
    drop policy if exists zw_finance_upd on public.cash_transactions;
    drop policy if exists zw_finance_del on public.cash_transactions;
    create policy zw_finance_read on public.cash_transactions as restrictive
      for select to authenticated using (zw_is_finance_user() or ref_table = 'sales');
    create policy zw_finance_upd on public.cash_transactions as restrictive
      for update to authenticated
      using (zw_is_finance_user() or ref_table = 'sales')
      with check (zw_is_finance_user() or ref_table = 'sales');
    create policy zw_finance_ins on public.cash_transactions as restrictive
      for insert to authenticated with check (zw_is_finance_user());
    create policy zw_finance_del on public.cash_transactions as restrictive
      for delete to authenticated using (zw_is_finance_user());
  end if;
end $$;

-- 6c. Company settings: everyone signed in may read (the sell screen needs the
--     tax rate), only finance users may change them.
drop policy if exists zw_settings_write_ins on public.company_settings;
drop policy if exists zw_settings_write_upd on public.company_settings;
drop policy if exists zw_settings_write_del on public.company_settings;
create policy zw_settings_write_ins on public.company_settings as restrictive
  for insert to authenticated with check (zw_is_finance_user());
create policy zw_settings_write_upd on public.company_settings as restrictive
  for update to authenticated using (zw_is_finance_user()) with check (zw_is_finance_user());
create policy zw_settings_write_del on public.company_settings as restrictive
  for delete to authenticated using (zw_is_finance_user());

-- Helpers are needed by authenticated users and by policies.
grant execute on function public.zw_is_admin(), public.zw_is_finance_user(),
  public.zw_is_direct_api_call() to authenticated;
revoke execute on function public.zw_is_admin(), public.zw_is_finance_user(),
  public.zw_is_direct_api_call() from public;

-- Supabase's default privileges grant new functions to anon. None of the
-- functions created here are for anonymous use.
do $$
declare f text;
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then return; end if;
  foreach f in array array[
    'public.zw_is_admin()', 'public.zw_is_finance_user()', 'public.zw_is_direct_api_call()',
    'public.zw_tg_review_force_pending()', 'public.zw_tg_sale_item_line_total()',
    'public.zw_tg_sale_totals()', 'public.zw_tg_sale_confirm_once()', 'public.zw_tg_no_double_sale_out()',
    'public.zw_tg_partners_guard()', 'public.create_sale(jsonb, jsonb, uuid, jsonb, jsonb)'
  ] loop
    execute format('revoke execute on function %s from anon, public', f);
  end loop;
end $$;
