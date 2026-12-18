alter table public.company_settings
  add column if not exists auditor_name text,
  add column if not exists auditor_name_ar text,
  add column if not exists auditor_firm text,
  add column if not exists auditor_license text,
  add column if not exists commercial_reg text;