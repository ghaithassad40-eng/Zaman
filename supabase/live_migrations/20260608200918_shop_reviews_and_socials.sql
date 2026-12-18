
-- Extra social/contact fields on company_settings
alter table public.company_settings
  add column if not exists whatsapp_number text,
  add column if not exists facebook_url text,
  add column if not exists tiktok_url text;

-- Customer reviews. Anon can submit (pending by default), partners moderate.
-- Approved reviews are visible to anon on the shop.
create table if not exists public.product_reviews (
  id uuid primary key default gen_random_uuid(),
  product_id uuid references public.products(id) on delete cascade,
  customer_name text not null,
  rating int not null check (rating between 1 and 5),
  comment text,
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  approved_by uuid references auth.users(id) on delete set null,
  approved_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_product_reviews_product on public.product_reviews(product_id, status);
create index if not exists idx_product_reviews_status on public.product_reviews(status, created_at desc);

alter table public.product_reviews enable row level security;

-- Partners: full access
drop policy if exists "partners_all_reviews" on public.product_reviews;
create policy "partners_all_reviews" on public.product_reviews
  for all using (public.is_partner()) with check (public.is_partner());

-- Anon: can INSERT only (rating + comment, status auto-pending)
drop policy if exists "anon_insert_review" on public.product_reviews;
create policy "anon_insert_review" on public.product_reviews
  for insert to anon with check (status = 'pending');

-- Anon: can SELECT approved reviews only
drop policy if exists "anon_read_approved_reviews" on public.product_reviews;
create policy "anon_read_approved_reviews" on public.product_reviews
  for select to anon using (status = 'approved');
