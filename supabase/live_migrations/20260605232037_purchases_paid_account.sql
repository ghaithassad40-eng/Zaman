alter table public.purchases
  add column if not exists paid_account_id uuid references public.accounts(id);