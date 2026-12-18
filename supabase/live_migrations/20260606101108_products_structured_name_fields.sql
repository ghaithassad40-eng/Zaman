alter table public.products
  add column if not exists model text,
  add column if not exists feature text,
  add column if not exists gender text;