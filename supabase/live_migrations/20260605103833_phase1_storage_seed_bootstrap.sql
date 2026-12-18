-- Seed the single company settings row
insert into company_settings (name, name_ar, gst_rate, currency, default_delivery_fee, instagram_handle)
values ('Zaman Watch', 'زمن', 16.00, 'JOD', 2.000, '@zamanwatch')
on conflict do nothing;

-- Storage bucket for product / watch images (public read)
insert into storage.buckets (id, name, public)
values ('product-images', 'product-images', true)
on conflict (id) do nothing;

-- Storage policies: public can read; partners can write/update/delete
create policy "product_images_public_read" on storage.objects
  for select using (bucket_id = 'product-images');
create policy "product_images_partner_insert" on storage.objects
  for insert with check (bucket_id = 'product-images' and is_partner());
create policy "product_images_partner_update" on storage.objects
  for update using (bucket_id = 'product-images' and is_partner());
create policy "product_images_partner_delete" on storage.objects
  for delete using (bucket_id = 'product-images' and is_partner());

-- Partner bootstrap: an authenticated user may claim a partner seat while
-- fewer than 2 active partners exist. After that, only existing partners can
-- add/manage partners (per RLS). Keeps the 50/50 LLC closed to outsiders.
create or replace function claim_partner_seat(p_full_name text, p_name_ar text default null)
returns partners
language plpgsql security definer set search_path = public as $$
declare v_count int; v_row partners;
begin
  if auth.uid() is null then raise exception 'must be signed in'; end if;

  if exists (select 1 from partners where user_id = auth.uid() and deleted_at is null) then
    select * into v_row from partners where user_id = auth.uid() and deleted_at is null;
    return v_row;
  end if;

  select count(*) into v_count from partners where deleted_at is null;
  if v_count >= 2 then
    raise exception 'All partner seats are taken';
  end if;

  insert into partners (user_id, full_name, name_ar, email, ownership_pct, is_admin)
  values (
    auth.uid(),
    p_full_name,
    p_name_ar,
    (select email from auth.users where id = auth.uid()),
    50.00,
    true
  )
  returning * into v_row;

  return v_row;
end; $$;