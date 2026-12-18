
-- Fix: bulk_price_changes - split p_write_changes (ALL) into INSERT+UPDATE+DELETE
DROP POLICY IF EXISTS p_write_changes ON public.bulk_price_changes;
CREATE POLICY p_write_changes_insert ON public.bulk_price_changes FOR INSERT WITH CHECK (is_partner());
CREATE POLICY p_write_changes_update ON public.bulk_price_changes FOR UPDATE USING (is_partner()) WITH CHECK (is_partner());
CREATE POLICY p_write_changes_delete ON public.bulk_price_changes FOR DELETE USING (is_partner());

-- Fix: bulk_price_runs - split p_write_runs (ALL) into INSERT+UPDATE+DELETE
DROP POLICY IF EXISTS p_write_runs ON public.bulk_price_runs;
CREATE POLICY p_write_runs_insert ON public.bulk_price_runs FOR INSERT WITH CHECK (is_partner());
CREATE POLICY p_write_runs_update ON public.bulk_price_runs FOR UPDATE USING (is_partner()) WITH CHECK (is_partner());
CREATE POLICY p_write_runs_delete ON public.bulk_price_runs FOR DELETE USING (is_partner());

-- Fix: depreciation_postings - split partners_write_dep_postings (ALL) into INSERT+UPDATE+DELETE
DROP POLICY IF EXISTS partners_write_dep_postings ON public.depreciation_postings;
CREATE POLICY partners_write_dep_postings_insert ON public.depreciation_postings FOR INSERT WITH CHECK (is_partner());
CREATE POLICY partners_write_dep_postings_update ON public.depreciation_postings FOR UPDATE USING (is_partner()) WITH CHECK (is_partner());
CREATE POLICY partners_write_dep_postings_delete ON public.depreciation_postings FOR DELETE USING (is_partner());

-- Fix: inventory - split inventory_partner_all (ALL) into INSERT+UPDATE+DELETE
DROP POLICY IF EXISTS inventory_partner_all ON public.inventory;
CREATE POLICY inventory_partner_all_insert ON public.inventory FOR INSERT WITH CHECK (is_partner());
CREATE POLICY inventory_partner_all_update ON public.inventory FOR UPDATE USING (is_partner()) WITH CHECK (is_partner());
CREATE POLICY inventory_partner_all_delete ON public.inventory FOR DELETE USING (is_partner());

-- Fix: partners - split partners_manage (ALL) into INSERT+UPDATE+DELETE
DROP POLICY IF EXISTS partners_manage ON public.partners;
CREATE POLICY partners_manage_insert ON public.partners FOR INSERT WITH CHECK (is_partner());
CREATE POLICY partners_manage_update ON public.partners FOR UPDATE USING (is_partner()) WITH CHECK (is_partner());
CREATE POLICY partners_manage_delete ON public.partners FOR DELETE USING (is_partner());

-- Fix: product_requests - split partners_all_requests (ALL) into INSERT+UPDATE+DELETE
DROP POLICY IF EXISTS partners_all_requests ON public.product_requests;
CREATE POLICY partners_all_requests_insert ON public.product_requests FOR INSERT WITH CHECK (is_partner());
CREATE POLICY partners_all_requests_update ON public.product_requests FOR UPDATE USING (is_partner()) WITH CHECK (is_partner());
CREATE POLICY partners_all_requests_delete ON public.product_requests FOR DELETE USING (is_partner());

-- Fix: product_reviews - split partners_all_reviews (ALL) into INSERT+UPDATE+DELETE
DROP POLICY IF EXISTS partners_all_reviews ON public.product_reviews;
CREATE POLICY partners_all_reviews_insert ON public.product_reviews FOR INSERT WITH CHECK (is_partner());
CREATE POLICY partners_all_reviews_update ON public.product_reviews FOR UPDATE USING (is_partner()) WITH CHECK (is_partner());
CREATE POLICY partners_all_reviews_delete ON public.product_reviews FOR DELETE USING (is_partner());

-- Fix: products - split products_partner_all (ALL) into INSERT+UPDATE+DELETE
DROP POLICY IF EXISTS products_partner_all ON public.products;
CREATE POLICY products_partner_all_insert ON public.products FOR INSERT WITH CHECK (is_partner());
CREATE POLICY products_partner_all_update ON public.products FOR UPDATE USING (is_partner()) WITH CHECK (is_partner());
CREATE POLICY products_partner_all_delete ON public.products FOR DELETE USING (is_partner());
