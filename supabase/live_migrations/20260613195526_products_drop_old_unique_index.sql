
-- The original constraint was created as a plain unique index, not a table
-- constraint, so `alter table ... drop constraint` skipped it. Drop the
-- index directly so the new partial unique becomes the only enforcer.
drop index if exists public.products_sku_color_key;
