\set QUIET on
\pset tuples_only on
-- seed (as postgres)
insert into auth.users values ('00000000-0000-0000-0000-00000000000a'),('00000000-0000-0000-0000-00000000000b');
insert into partners(user_id, full_name, is_admin, role) values ('00000000-0000-0000-0000-00000000000a','Admin',true,'admin'),('00000000-0000-0000-0000-00000000000b','Staff',false,'staff');
insert into company_settings(gst_rate, import_api_key) values (16,'SECRET');
insert into accounts(name, is_default) select 'Bank', true where exists (select 1 from information_schema.columns where table_name='accounts' and column_name='is_default');
insert into products(id, sku, name, actual_cost) values ('10000000-0000-0000-0000-000000000001','W1','Watch',10);
insert into inventory(product_id, qty_on_hand, avg_unit_cost) values ('10000000-0000-0000-0000-000000000001',10,10);

create function pg_temp.t(label text, q text) returns text language plpgsql as $$
declare r text; begin execute q into r; return label||': '||coalesce(r,'NULL'); exception when others then return label||': ERROR '||sqlerrm; end $$;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
select pg_temp.t('T1 create_sale', $q$select create_sale(p_customer => '{"first_name":"Sara","last_name":"K","phone":"079"}', p_sale => '{"discount":10,"delivery_billed":3,"delivery_fee":2}', p_items => '[{"product_id":"10000000-0000-0000-0000-000000000001","description":"Watch","qty":2,"unit_price":50}]')::text$q$);
select pg_temp.t('T1 totals (sub,gst,total,status)', $q$select subtotal||','||gst_amount||','||total||','||status from sales order by created_at desc limit 1$q$);
select pg_temp.t('T1 stock (expect 8)', $q$select qty_on_hand::text from inventory$q$);
select pg_temp.t('T1 customer', $q$select name from customers$q$);
select pg_temp.t('T2 confirm again', $q$select confirm_sale((select id from sales limit 1))::text$q$);
select pg_temp.t('T2 stock still 8', $q$select qty_on_hand::text from inventory$q$);
select pg_temp.t('T3 tamper total=1 (expect 107.4)', $q$with u as (update sales set total=1, subtotal=1 returning total) select total::text from u$q$);
select pg_temp.t('T3b re-confirm via status', $q$update sales set status='confirmed' returning 'UPDATED'$q$);
select pg_temp.t('T3c fulfillment stage edit', $q$update sales set fulfillment_stage=2 returning 'ok'$q$);
select pg_temp.t('T4 pack fails -> rollback', $q$select create_sale(p_sale => '{}', p_items => '[{"product_id":"10000000-0000-0000-0000-000000000001","qty":1,"unit_price":50}]', p_pack => '[{"asset_id":"10000000-0000-0000-0000-000000000009","qty":500}]')::text$q$);
select pg_temp.t('T4 sales count (expect 1)', $q$select count(*)::text from sales$q$);
select pg_temp.t('T4 next sale counter (expect 2 = no gap)', $q$select next_val::text from doc_counters where doc_type='sale'$q$);
select pg_temp.t('T4 stock (expect 8)', $q$select qty_on_hand::text from inventory$q$);
select pg_temp.t('T5 two lines same product', $q$select create_sale(p_sale => '{}', p_items => '[{"product_id":"10000000-0000-0000-0000-000000000001","qty":1,"unit_price":20},{"product_id":"10000000-0000-0000-0000-000000000001","qty":1,"unit_price":30}]')::text is not null$q$);
select pg_temp.t('T5 stock (expect 6)', $q$select qty_on_hand::text from inventory$q$);
select pg_temp.t('T6 bad qty', $q$select create_sale(p_sale => '{}', p_items => '[{"product_id":"10000000-0000-0000-0000-000000000001","qty":0,"unit_price":20}]')::text$q$);
select pg_temp.t('T7 admin sees accounts', $q$select count(*)::text from accounts$q$);
select pg_temp.t('T7 admin edits staff role', $q$with u as (update partners set ownership_pct=10 where role='staff' returning 1) select count(*)::text from u$q$);
reset role;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000b';
set role authenticated;
select pg_temp.t('S1 staff accounts (expect 0)', $q$select count(*)::text from accounts$q$);
select pg_temp.t('S2 staff self-promote', $q$update partners set is_admin=true where role='staff' returning 'UPDATED'$q$);
select pg_temp.t('S3 staff edits own phone', $q$update partners set phone='1' where role='staff' returning 'ok'$q$);
select pg_temp.t('S4 staff edits admin row', $q$update partners set phone='1' where role='admin' returning 'UPDATED'$q$);
select pg_temp.t('S5 staff edits settings', $q$with u as (update company_settings set gst_rate=0 returning 1) select count(*)::text||' rows' from u$q$);
select pg_temp.t('S6 staff reads settings', $q$select gst_rate::text from company_settings$q$);
select pg_temp.t('S7 staff sale-cash rows visible', $q$select count(*)::text from cash_transactions$q$);
select pg_temp.t('S8 staff inserts cash', $q$insert into cash_transactions(account_id, direction, amount, category, ref_table) values ((select account_id from cash_transactions limit 1),'in',5,'x','sales') returning 'INSERTED'$q$);
select pg_temp.t('S11 staff edits confirmed sale (expect 50,20,4.800,34.800)', $q$update sales set discount=20, total=1 where sale_no='ZW-000002' returning subtotal||','||discount||','||gst_amount||','||total$q$);
select pg_temp.t('S9 staff can sell', $q$select create_sale(p_sale => '{}', p_items => '[{"product_id":"10000000-0000-0000-0000-000000000001","qty":1,"unit_price":20}]') is not null$q$);
select pg_temp.t('S10 staff add user', $q$insert into partners(full_name) values ('x') returning 'INSERTED'$q$);
reset role;

set request.jwt.claim.sub = '';
set role anon;
select pg_temp.t('A1 anon product names', $q$select count(*)::text from (select id, name, default_selling_price from products) x$q$);
select pg_temp.t('A2 anon product cost', $q$select actual_cost::text from products limit 1$q$);
select pg_temp.t('A3 anon import key', $q$select import_api_key from company_settings$q$);
select pg_temp.t('A4 anon contact', $q$select coalesce(phone,'-') from company_settings$q$);
select pg_temp.t('A5 anon next_doc_no', $q$select next_doc_no('invoice')$q$);
select pg_temp.t('A6 anon create_sale', $q$select create_sale(p_sale => '{}', p_items => '[]')::text$q$);
select pg_temp.t('A7 anon availability', $q$select count(*)::text from v_shop_availability$q$);
select pg_temp.t('A8 anon review approved', $q$insert into product_reviews(customer_name, rating, status) values ('x',5,'approved') returning 'inserted'$q$);
reset role;
select pg_temp.t('A8 stored status', $q$select status from product_reviews$q$);
