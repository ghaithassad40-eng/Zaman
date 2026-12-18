
-- Fix: product_requests INSERT overlap (anon_insert_request + partners_all_requests_insert both fire for anon)
-- Merge into one INSERT policy covering both cases
DROP POLICY IF EXISTS anon_insert_request ON public.product_requests;
DROP POLICY IF EXISTS partners_all_requests_insert ON public.product_requests;
CREATE POLICY product_requests_insert ON public.product_requests
  FOR INSERT WITH CHECK ((status = 'pending') OR is_partner());

-- Fix: product_reviews INSERT overlap (anon_insert_review + partners_all_reviews_insert both fire for anon)
DROP POLICY IF EXISTS anon_insert_review ON public.product_reviews;
DROP POLICY IF EXISTS partners_all_reviews_insert ON public.product_reviews;
CREATE POLICY product_reviews_insert ON public.product_reviews
  FOR INSERT WITH CHECK ((status = 'pending') OR is_partner());

-- Fix: 32 unindexed FKs across Zaman Watch financial/operational tables
CREATE INDEX IF NOT EXISTS idx_accounts_created_by ON public.accounts(created_by);
CREATE INDEX IF NOT EXISTS idx_bank_stmt_lines_matched_txn_id ON public.bank_statement_lines(matched_txn_id);
CREATE INDEX IF NOT EXISTS idx_bulk_price_runs_applied_by ON public.bulk_price_runs(applied_by);
CREATE INDEX IF NOT EXISTS idx_bulk_price_runs_reversed_by ON public.bulk_price_runs(reversed_by);
CREATE INDEX IF NOT EXISTS idx_cash_txns_created_by ON public.cash_transactions(created_by);
CREATE INDEX IF NOT EXISTS idx_cash_txns_partner_id ON public.cash_transactions(partner_id);
CREATE INDEX IF NOT EXISTS idx_cash_txns_statement_line_id ON public.cash_transactions(statement_line_id);
CREATE INDEX IF NOT EXISTS idx_customers_created_by ON public.customers(created_by);
CREATE INDEX IF NOT EXISTS idx_dep_postings_posted_by ON public.depreciation_postings(posted_by);
CREATE INDEX IF NOT EXISTS idx_dividend_shares_account_id ON public.dividend_shares(account_id);
CREATE INDEX IF NOT EXISTS idx_inventory_movements_created_by ON public.inventory_movements(created_by);
CREATE INDEX IF NOT EXISTS idx_invoices_created_by ON public.invoices(created_by);
CREATE INDEX IF NOT EXISTS idx_invoices_customer_id ON public.invoices(customer_id);
CREATE INDEX IF NOT EXISTS idx_notifications_ref_request_id ON public.notifications(ref_request_id);
CREATE INDEX IF NOT EXISTS idx_packaging_assets_created_by ON public.packaging_assets(created_by);
CREATE INDEX IF NOT EXISTS idx_product_requests_confirmed_by ON public.product_requests(confirmed_by);
CREATE INDEX IF NOT EXISTS idx_product_requests_sale_id ON public.product_requests(sale_id);
CREATE INDEX IF NOT EXISTS idx_product_reviews_approved_by ON public.product_reviews(approved_by);
CREATE INDEX IF NOT EXISTS idx_products_created_by ON public.products(created_by);
CREATE INDEX IF NOT EXISTS idx_products_updated_by ON public.products(updated_by);
CREATE INDEX IF NOT EXISTS idx_purchase_items_product_id ON public.purchase_items(product_id);
CREATE INDEX IF NOT EXISTS idx_purchases_created_by ON public.purchases(created_by);
CREATE INDEX IF NOT EXISTS idx_purchases_paid_account_id ON public.purchases(paid_account_id);
CREATE INDEX IF NOT EXISTS idx_purchases_updated_by ON public.purchases(updated_by);
CREATE INDEX IF NOT EXISTS idx_sale_items_product_id ON public.sale_items(product_id);
CREATE INDEX IF NOT EXISTS idx_sales_created_by ON public.sales(created_by);
CREATE INDEX IF NOT EXISTS idx_sales_delivery_vendor_id ON public.sales(delivery_vendor_id);
CREATE INDEX IF NOT EXISTS idx_sales_sold_by ON public.sales(sold_by);
CREATE INDEX IF NOT EXISTS idx_sales_updated_by ON public.sales(updated_by);
CREATE INDEX IF NOT EXISTS idx_vendor_txns_account_id ON public.vendor_transactions(account_id);
CREATE INDEX IF NOT EXISTS idx_vendor_txns_created_by ON public.vendor_transactions(created_by);
CREATE INDEX IF NOT EXISTS idx_vendors_created_by ON public.vendors(created_by);
