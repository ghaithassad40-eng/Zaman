
alter table public.company_settings
  add column if not exists warranty_months integer not null default 12,
  add column if not exists terms_extra_en text,
  add column if not exists terms_extra_ar text;
