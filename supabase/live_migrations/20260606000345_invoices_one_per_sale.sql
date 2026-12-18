-- One active invoice per sale (prevents the check-then-insert race in the app).
create unique index if not exists invoices_sale_id_key
  on public.invoices (sale_id)
  where deleted_at is null and sale_id is not null;