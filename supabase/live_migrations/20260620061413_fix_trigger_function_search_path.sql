-- Fix mutable search_path on tg_request_rate_limit
CREATE OR REPLACE FUNCTION public.tg_request_rate_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = 'public'
AS $function$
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
end; $function$;

REVOKE EXECUTE ON FUNCTION public.tg_request_rate_limit() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.tg_request_rate_limit() FROM anon;
REVOKE EXECUTE ON FUNCTION public.tg_request_rate_limit() FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.tg_request_rate_limit() FROM service_role;

-- Fix mutable search_path on tg_review_rate_limit
CREATE OR REPLACE FUNCTION public.tg_review_rate_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = 'public'
AS $function$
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
end; $function$;

REVOKE EXECUTE ON FUNCTION public.tg_review_rate_limit() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.tg_review_rate_limit() FROM anon;
REVOKE EXECUTE ON FUNCTION public.tg_review_rate_limit() FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.tg_review_rate_limit() FROM service_role;