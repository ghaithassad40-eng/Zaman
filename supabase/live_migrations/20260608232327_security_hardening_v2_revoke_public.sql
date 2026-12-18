
-- Lock down EXECUTE on every public function: revoke from PUBLIC + anon,
-- then explicitly grant back to authenticated. Anon-facing functions stay
-- on the allowlist below.
do $$
declare r record;
  v_anon_allowed text[] := array['submit_product_request'];
begin
  for r in
    select n.nspname, p.proname, pg_get_function_identity_arguments(p.oid) as args
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      -- skip trigger functions (returns trigger), they don't get user-called
      and not exists (
        select 1 from pg_type t where t.oid = p.prorettype and t.typname = 'trigger'
      )
  loop
    -- revoke from public + anon
    execute format('revoke execute on function %I.%I(%s) from public, anon',
                   r.nspname, r.proname, r.args);
    -- grant to authenticated unconditionally (partner check is inside each function)
    execute format('grant execute on function %I.%I(%s) to authenticated',
                   r.nspname, r.proname, r.args);
    -- conditionally re-grant to anon
    if r.proname = any(v_anon_allowed) then
      execute format('grant execute on function %I.%I(%s) to anon',
                     r.nspname, r.proname, r.args);
    end if;
  end loop;
end$$;

-- Storage bucket hardening — 5MB cap, only image MIME types
update storage.buckets
set file_size_limit = 5242880,                          -- 5 MB
    allowed_mime_types = array['image/jpeg','image/png','image/webp','image/gif']
where id = 'product-images';
