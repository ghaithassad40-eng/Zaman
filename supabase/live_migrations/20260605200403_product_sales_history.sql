alter table products add column if not exists historical_units_sold integer not null default 0;
alter table products add column if not exists historical_revenue numeric(14,3) not null default 0;