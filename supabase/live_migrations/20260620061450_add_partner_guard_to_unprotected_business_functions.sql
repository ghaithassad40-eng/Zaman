-- Add is_partner() guard to business functions that were missing it.
-- Also revoke fan_out_request_email from authenticated (internal trigger helper only).

-- 1. default_account_id: convert SQL→plpgsql to allow is_partner() check
CREATE OR REPLACE FUNCTION public.default_account_id()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path = 'public'
AS $function$
begin
  if not is_partner() then raise exception 'permission denied: partners only'; end if;
  return (select id from accounts where is_default and is_active and deleted_at is null limit 1);
end; $function$;

-- 2. default_delivery_vendor: same pattern
CREATE OR REPLACE FUNCTION public.default_delivery_vendor()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path = 'public'
AS $function$
begin
  if not is_partner() then raise exception 'permission denied: partners only'; end if;
  return (select id from vendors where is_default_delivery and is_active and deleted_at is null limit 1);
end; $function$;

-- 3. next_doc_no: generates sequential document numbers — partners only
CREATE OR REPLACE FUNCTION public.next_doc_no(p_type text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = 'public'
AS $function$
declare v_prefix text; v_val bigint;
begin
  if not is_partner() then raise exception 'permission denied: partners only'; end if;
  update doc_counters set next_val = next_val + 1
   where doc_type = p_type
   returning prefix, next_val - 1 into v_prefix, v_val;
  if v_prefix is null then
    raise exception 'unknown doc type %', p_type;
  end if;
  return v_prefix || '-' || to_char(v_val, 'FM000000');
end; $function$;

-- 4. recompute_packaging_cost: updates company_settings — partners only
CREATE OR REPLACE FUNCTION public.recompute_packaging_cost()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = 'public'
AS $function$
declare v numeric(14,3);
begin
  if not is_partner() then raise exception 'permission denied: partners only'; end if;
  select coalesce(sum(
    case
      when kind = 'consumable' and qty_purchased > 0
        then (purchase_cost / qty_purchased) * qty_per_order
      when kind = 'equipment' and coalesce(expected_uses,0) > 0
        then (purchase_cost / expected_uses) * qty_per_order
      else 0
    end
  ), 0) into v
  from packaging_assets
  where is_active and deleted_at is null;
  update company_settings set packaging_cost_per_order = round(v, 3);
end; $function$;

-- Revoke fan_out_request_email from authenticated (internal — only postgres/trigger callers need it)
REVOKE EXECUTE ON FUNCTION public.fan_out_request_email(uuid) FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.fan_out_request_email(uuid) FROM service_role;