-- Fix v_shop_availability: recreate without SECURITY DEFINER
-- First add anon column-level read on product_requests so the view can aggregate pending counts
-- (only qty/product_id/status are granted — customer_name/phone/email remain protected)
GRANT SELECT (id, product_id, status, qty) ON public.product_requests TO anon;

DROP POLICY IF EXISTS anon_read_pending_counts ON public.product_requests;
CREATE POLICY anon_read_pending_counts ON public.product_requests
  FOR SELECT TO anon
  USING (status = 'pending');

-- Recreate v_shop_availability as SECURITY INVOKER (default)
CREATE OR REPLACE VIEW public.v_shop_availability
WITH (security_invoker = true)
AS
 SELECT p.id AS product_id,
    COALESCE(i.qty_on_hand, 0) AS on_hand,
    COALESCE(( SELECT (sum(pr.qty))::integer AS sum
           FROM product_requests pr
          WHERE ((pr.product_id = p.id) AND (pr.status = 'pending'::text))), 0) AS reserved,
    GREATEST(0, (COALESCE(i.qty_on_hand, 0) - COALESCE(( SELECT (sum(pr.qty))::integer AS sum
           FROM product_requests pr
          WHERE ((pr.product_id = p.id) AND (pr.status = 'pending'::text))), 0))) AS available
   FROM (products p
     LEFT JOIN inventory i ON ((i.product_id = p.id)))
  WHERE (p.is_active AND (p.deleted_at IS NULL));

-- Recreate v_assets as SECURITY INVOKER (default) — partners-only via underlying table policies
CREATE OR REPLACE VIEW public.v_assets
WITH (security_invoker = true)
AS
 SELECT pi.id,
    pi.purchase_id,
    COALESCE(pi.asset_name, pi.name, 'Asset'::text) AS name,
    p.vendor_id,
    v.name AS vendor_name,
    round(((pi.qty)::numeric * pi.landed_unit_cost), 3) AS cost,
    COALESCE(pi.salvage_value, (0)::numeric) AS salvage_value,
    COALESCE(pi.depreciation_years, (1)::numeric) AS years,
    COALESCE(pi.depreciation_start_date, p.order_date) AS start_date,
    LEAST(GREATEST((0)::numeric, ((EXTRACT(year FROM age((CURRENT_DATE)::timestamp with time zone, (COALESCE(pi.depreciation_start_date, p.order_date))::timestamp with time zone)) * (12)::numeric) + EXTRACT(month FROM age((CURRENT_DATE)::timestamp with time zone, (COALESCE(pi.depreciation_start_date, p.order_date))::timestamp with time zone)))), (COALESCE(pi.depreciation_years, (1)::numeric) * (12)::numeric)) AS months_elapsed,
    (COALESCE(pi.depreciation_years, (1)::numeric) * (12)::numeric) AS months_total,
    round(
        CASE
            WHEN (COALESCE(pi.depreciation_years, (0)::numeric) > (0)::numeric) THEN ((((pi.qty)::numeric * pi.landed_unit_cost) - COALESCE(pi.salvage_value, (0)::numeric)) / (pi.depreciation_years * (12)::numeric))
            ELSE (0)::numeric
        END, 3) AS monthly_depreciation,
    round(
        CASE
            WHEN (COALESCE(pi.depreciation_years, (0)::numeric) > (0)::numeric) THEN (((((pi.qty)::numeric * pi.landed_unit_cost) - COALESCE(pi.salvage_value, (0)::numeric)) / (pi.depreciation_years * (12)::numeric)) * LEAST(GREATEST((0)::numeric, ((EXTRACT(year FROM age((CURRENT_DATE)::timestamp with time zone, (COALESCE(pi.depreciation_start_date, p.order_date))::timestamp with time zone)) * (12)::numeric) + EXTRACT(month FROM age((CURRENT_DATE)::timestamp with time zone, (COALESCE(pi.depreciation_start_date, p.order_date))::timestamp with time zone)))), (pi.depreciation_years * (12)::numeric)))
            ELSE (0)::numeric
        END, 3) AS accumulated_depreciation,
    round(GREATEST(COALESCE(pi.salvage_value, (0)::numeric), (((pi.qty)::numeric * pi.landed_unit_cost) -
        CASE
            WHEN (COALESCE(pi.depreciation_years, (0)::numeric) > (0)::numeric) THEN (((((pi.qty)::numeric * pi.landed_unit_cost) - COALESCE(pi.salvage_value, (0)::numeric)) / (pi.depreciation_years * (12)::numeric)) * LEAST(GREATEST((0)::numeric, ((EXTRACT(year FROM age((CURRENT_DATE)::timestamp with time zone, (COALESCE(pi.depreciation_start_date, p.order_date))::timestamp with time zone)) * (12)::numeric) + EXTRACT(month FROM age((CURRENT_DATE)::timestamp with time zone, (COALESCE(pi.depreciation_start_date, p.order_date))::timestamp with time zone)))), (pi.depreciation_years * (12)::numeric)))
            ELSE (0)::numeric
        END)), 3) AS book_value
   FROM ((purchase_items pi
     JOIN purchases p ON ((p.id = pi.purchase_id)))
     LEFT JOIN vendors v ON ((v.id = p.vendor_id)))
  WHERE ((pi.is_asset = true) AND (p.deleted_at IS NULL))
UNION ALL
 SELECT p.id,
    p.id AS purchase_id,
    COALESCE(p.asset_name, p.reference, p.doc_no, 'Asset'::text) AS name,
    p.vendor_id,
    v.name AS vendor_name,
    p.total_landed AS cost,
    COALESCE(p.salvage_value, (0)::numeric) AS salvage_value,
    COALESCE(p.depreciation_years, (1)::numeric) AS years,
    COALESCE(p.depreciation_start_date, p.order_date) AS start_date,
    LEAST(GREATEST((0)::numeric, ((EXTRACT(year FROM age((CURRENT_DATE)::timestamp with time zone, (COALESCE(p.depreciation_start_date, p.order_date))::timestamp with time zone)) * (12)::numeric) + EXTRACT(month FROM age((CURRENT_DATE)::timestamp with time zone, (COALESCE(p.depreciation_start_date, p.order_date))::timestamp with time zone)))), (COALESCE(p.depreciation_years, (1)::numeric) * (12)::numeric)) AS months_elapsed,
    (COALESCE(p.depreciation_years, (1)::numeric) * (12)::numeric) AS months_total,
    round(
        CASE
            WHEN (COALESCE(p.depreciation_years, (0)::numeric) > (0)::numeric) THEN ((p.total_landed - COALESCE(p.salvage_value, (0)::numeric)) / (p.depreciation_years * (12)::numeric))
            ELSE (0)::numeric
        END, 3) AS monthly_depreciation,
    round(
        CASE
            WHEN (COALESCE(p.depreciation_years, (0)::numeric) > (0)::numeric) THEN (((p.total_landed - COALESCE(p.salvage_value, (0)::numeric)) / (p.depreciation_years * (12)::numeric)) * LEAST(GREATEST((0)::numeric, ((EXTRACT(year FROM age((CURRENT_DATE)::timestamp with time zone, (COALESCE(p.depreciation_start_date, p.order_date))::timestamp with time zone)) * (12)::numeric) + EXTRACT(month FROM age((CURRENT_DATE)::timestamp with time zone, (COALESCE(p.depreciation_start_date, p.order_date))::timestamp with time zone)))), (p.depreciation_years * (12)::numeric)))
            ELSE (0)::numeric
        END, 3) AS accumulated_depreciation,
    round(GREATEST(COALESCE(p.salvage_value, (0)::numeric), (p.total_landed -
        CASE
            WHEN (COALESCE(p.depreciation_years, (0)::numeric) > (0)::numeric) THEN (((p.total_landed - COALESCE(p.salvage_value, (0)::numeric)) / (p.depreciation_years * (12)::numeric)) * LEAST(GREATEST((0)::numeric, ((EXTRACT(year FROM age((CURRENT_DATE)::timestamp with time zone, (COALESCE(p.depreciation_start_date, p.order_date))::timestamp with time zone)) * (12)::numeric) + EXTRACT(month FROM age((CURRENT_DATE)::timestamp with time zone, (COALESCE(p.depreciation_start_date, p.order_date))::timestamp with time zone)))), (p.depreciation_years * (12)::numeric)))
            ELSE (0)::numeric
        END)), 3) AS book_value
   FROM (purchases p
     LEFT JOIN vendors v ON ((v.id = p.vendor_id)))
  WHERE ((p.is_asset = true) AND (p.deleted_at IS NULL) AND (NOT (EXISTS ( SELECT 1
           FROM purchase_items pi
          WHERE ((pi.purchase_id = p.id) AND pi.is_asset)))));