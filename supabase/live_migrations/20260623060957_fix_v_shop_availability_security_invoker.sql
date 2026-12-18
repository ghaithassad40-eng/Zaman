
-- v_shop_availability has security_invoker=false (runs as view owner/postgres,
-- bypassing RLS on underlying tables products, inventory, product_requests).
-- Recreate with security_invoker=true so RLS is evaluated as the querying user.
DROP VIEW IF EXISTS public.v_shop_availability;
CREATE VIEW public.v_shop_availability
WITH (security_invoker = true) AS
 SELECT p.id AS product_id,
    COALESCE(i.qty_on_hand, 0) AS on_hand,
    COALESCE(( SELECT sum(pr.qty)::integer AS sum
           FROM product_requests pr
          WHERE pr.product_id = p.id AND pr.status = 'pending'::text), 0) AS reserved,
    GREATEST(0, COALESCE(i.qty_on_hand, 0) - COALESCE(( SELECT sum(pr.qty)::integer AS sum
           FROM product_requests pr
          WHERE pr.product_id = p.id AND pr.status = 'pending'::text), 0)) AS available
   FROM products p
     LEFT JOIN inventory i ON i.product_id = p.id
  WHERE p.is_active AND p.deleted_at IS NULL;

-- Grant anon + authenticated SELECT — this is a public storefront view
-- (inventory availability for public-facing product listings)
GRANT SELECT ON public.v_shop_availability TO anon, authenticated, service_role;
