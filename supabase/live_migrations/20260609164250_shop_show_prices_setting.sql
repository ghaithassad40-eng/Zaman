
alter table public.company_settings
  add column if not exists show_shop_prices boolean not null default true;

-- Allow anon to read this column too (settings row is already readable by anon
-- via the existing shop_company_settings policy).
