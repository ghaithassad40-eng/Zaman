alter table partners add column if not exists role text not null default 'partner';
update partners set role = 'admin' where is_admin = true;
update partners set role = 'partner' where is_admin = false and role is null;