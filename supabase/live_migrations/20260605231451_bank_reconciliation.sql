-- Uploaded bank statement lines, matched against system cash transactions.
create table if not exists public.bank_statement_lines (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.accounts(id) on delete cascade,
  txn_date date not null,
  description text,
  amount numeric(14,3) not null,
  direction public.txn_direction not null,
  matched boolean not null default false,
  matched_txn_id uuid references public.cash_transactions(id),
  created_at timestamptz not null default now(),
  created_by uuid
);
create index if not exists bank_statement_lines_account_idx on public.bank_statement_lines(account_id);

alter table public.bank_statement_lines enable row level security;
drop policy if exists bsl_all on public.bank_statement_lines;
create policy bsl_all on public.bank_statement_lines for all using (is_partner()) with check (is_partner());

alter table public.cash_transactions add column if not exists reconciled boolean not null default false;
alter table public.cash_transactions add column if not exists statement_line_id uuid references public.bank_statement_lines(id);

-- Match a statement line to a system transaction (1:1), clearing any prior links.
create or replace function public.match_bank_line(p_line uuid, p_txn uuid)
  returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  update cash_transactions set reconciled=false, statement_line_id=null where statement_line_id = p_line;
  update bank_statement_lines set matched=false, matched_txn_id=null where matched_txn_id = p_txn;
  update bank_statement_lines set matched=true, matched_txn_id=p_txn where id = p_line;
  update cash_transactions set reconciled=true, statement_line_id=p_line where id = p_txn;
end; $$;

create or replace function public.unmatch_bank_line(p_line uuid)
  returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  update cash_transactions set reconciled=false, statement_line_id=null where statement_line_id = p_line;
  update bank_statement_lines set matched=false, matched_txn_id=null where id = p_line;
end; $$;

-- Mark a system transaction reconciled/cleared without a specific statement line.
create or replace function public.set_txn_reconciled(p_txn uuid, p_value boolean)
  returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not is_partner() then raise exception 'not authorized'; end if;
  if p_value then
    update cash_transactions set reconciled=true where id = p_txn;
  else
    update cash_transactions set reconciled=false, statement_line_id=null where id = p_txn;
    update bank_statement_lines set matched=false, matched_txn_id=null where matched_txn_id = p_txn;
  end if;
end; $$;