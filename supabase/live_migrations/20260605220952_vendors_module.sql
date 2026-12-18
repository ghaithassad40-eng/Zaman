do $$ begin create type vendor_kind as enum ('delivery','service','supplier','other'); exception when duplicate_object then null; end $$;

create table if not exists vendors (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  name_ar text,
  kind vendor_kind not null default 'delivery',
  phone text,
  email text,
  notes text,
  opening_balance numeric(14,3) not null default 0,   -- + = vendor owes us at start
  is_default_delivery boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id),
  deleted_at timestamptz
);
create unique index if not exists uq_vendor_default_delivery on vendors(is_default_delivery) where is_default_delivery;
drop trigger if exists trg_vendors_updated on vendors;
create trigger trg_vendors_updated before update on vendors for each row execute function set_updated_at();

-- Statement entries. debit raises what the vendor owes us; credit lowers it.
create table if not exists vendor_transactions (
  id uuid primary key default gen_random_uuid(),
  vendor_id  uuid not null references vendors(id) on delete cascade,
  txn_date   date not null default current_date,
  category   text,                          -- cod_collected | delivery_fee | transfer | charge | payment | adjustment
  debit      numeric(14,3) not null default 0,
  credit     numeric(14,3) not null default 0,
  account_id uuid references accounts(id),  -- bank account used to settle (optional)
  note       text,
  ref_table  text,
  ref_id     uuid,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id)
);
create index if not exists idx_vendor_txn_vendor on vendor_transactions(vendor_id);

alter table sales add column if not exists delivery_vendor_id uuid references vendors(id);

alter table vendors enable row level security;
alter table vendor_transactions enable row level security;
create policy vendors_partner_all on vendors for all using (is_partner()) with check (is_partner());
create policy vendor_txn_partner_all on vendor_transactions for all using (is_partner()) with check (is_partner());

create or replace function default_delivery_vendor() returns uuid
language sql stable security definer set search_path = public as $$
  select id from vendors where is_default_delivery and is_active and deleted_at is null limit 1;
$$;
revoke execute on function default_delivery_vendor() from anon, authenticated, public;