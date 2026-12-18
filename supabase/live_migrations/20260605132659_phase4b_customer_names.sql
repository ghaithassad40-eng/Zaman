alter table customers add column if not exists first_name text;
alter table customers add column if not exists last_name  text;

-- Keep the combined `name` in sync from first/last (so all existing
-- name-based displays and invoices keep working).
create or replace function sync_customer_name() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (coalesce(new.first_name,'') <> '') or (coalesce(new.last_name,'') <> '') then
    new.name := trim(coalesce(new.first_name,'') || ' ' || coalesce(new.last_name,''));
  end if;
  return new;
end; $$;

drop trigger if exists trg_customer_name on customers;
create trigger trg_customer_name before insert or update on customers
  for each row execute function sync_customer_name();