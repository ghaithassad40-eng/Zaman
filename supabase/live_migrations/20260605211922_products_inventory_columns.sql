alter table products add column if not exists opening_qty integer not null default 0;
alter table products add column if not exists actual_cost numeric(14,3);
alter table products add column if not exists avg_selling_price numeric(14,3);