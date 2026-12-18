
-- ============================================================
-- 1. Stop leaking cost basis through anon-readable inventory.
-- The shop only needs qty for "available stock", which lives in
-- v_shop_availability (no avg_unit_cost). Drop the broad policy.
-- ============================================================
drop policy if exists "anon_read_inventory_qty" on public.inventory;

-- v_shop_availability view stays granted to anon — that view only exposes
-- product_id + on_hand + reserved + available, no cost data.

-- ============================================================
-- 2. Revoke anon EXECUTE on every public function except those
-- explicitly intended for anon. Defense in depth — even if the
-- in-function is_partner() check were ever weakened, anon couldn't
-- reach the function at all.
-- ============================================================
do $$
declare r record;
begin
  for r in
    select n.nspname, p.proname, pg_get_function_identity_arguments(p.oid) as args
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and has_function_privilege('anon', p.oid, 'execute')
      -- Functions that must stay anon-callable (shop catalogue uses them)
      and p.proname not in ('submit_product_request')
  loop
    execute format('revoke execute on function %I.%I(%s) from anon',
                   r.nspname, r.proname, r.args);
  end loop;
end$$;

-- ============================================================
-- 6. Remove is_partner / is_admin_partner from anon's reach as well.
-- These are internal helpers; no client should call them directly.
-- (The DO block above already revoked them since they weren't in the
-- exception list — listing here is documentation.)
-- ============================================================
-- (no-op, already done by the loop)

-- ============================================================
-- 4a. Rate limit anon review/request submissions at the DB layer.
-- Add a check that limits to 5 submissions per phone per hour for
-- requests, and one review per product per name per day for reviews.
-- ============================================================
create or replace function public.tg_request_rate_limit()
returns trigger
language plpgsql
as $$
declare v_count int;
begin
  select count(*) into v_count
  from product_requests
  where customer_phone = NEW.customer_phone
    and created_at > now() - interval '1 hour';
  if v_count >= 5 then
    raise exception 'Rate limit: too many requests in the last hour. Please wait before submitting again.';
  end if;
  return NEW;
end; $$;

drop trigger if exists trg_request_rate_limit on public.product_requests;
create trigger trg_request_rate_limit
before insert on public.product_requests
for each row execute function public.tg_request_rate_limit();

create or replace function public.tg_review_rate_limit()
returns trigger
language plpgsql
as $$
declare v_count int;
begin
  -- One review per (product, customer_name) per 24h
  select count(*) into v_count
  from product_reviews
  where product_id = NEW.product_id
    and lower(customer_name) = lower(NEW.customer_name)
    and created_at > now() - interval '24 hours';
  if v_count >= 1 then
    raise exception 'You already submitted a review for this product recently.';
  end if;
  -- Hard cap: max 200 chars comment, max 60 chars name
  if length(coalesce(NEW.comment, '')) > 2000 then
    raise exception 'Review comment too long (max 2000 chars).';
  end if;
  if length(coalesce(NEW.customer_name, '')) > 80 then
    raise exception 'Reviewer name too long (max 80 chars).';
  end if;
  return NEW;
end; $$;

drop trigger if exists trg_review_rate_limit on public.product_reviews;
create trigger trg_review_rate_limit
before insert on public.product_reviews
for each row execute function public.tg_review_rate_limit();
