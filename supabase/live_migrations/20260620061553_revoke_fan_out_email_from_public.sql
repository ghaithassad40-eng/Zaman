-- fan_out_request_email had a PUBLIC grant that survived the role-specific revoke.
-- Internal callers (SECURITY DEFINER trigger, submit_product_request running as postgres) do not need this grant.
REVOKE EXECUTE ON FUNCTION public.fan_out_request_email(uuid) FROM PUBLIC;