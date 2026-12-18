
-- Extend the watch_type domain to include 'digital' (LED / LCD watches that
-- are neither smart watches nor analogue battery quartzes).
alter table public.products
  drop constraint if exists products_watch_type_check;

alter table public.products
  add constraint products_watch_type_check
  check (watch_type = any (array['battery'::text, 'automatic'::text, 'smartwatch'::text, 'digital'::text, 'other'::text]));

-- Auto-classify existing rows whose model/name signals "digital" but were
-- never tagged (the watch_type column was added later than this catalogue
-- was imported, so almost everything is NULL). We classify only when the
-- product name contains the word "Digital" as a separate word; "Digital"
-- inside a brand string is rare but the regex guards against substring hits.
update public.products
set watch_type = 'digital'
where watch_type is null
  and deleted_at is null
  and name ~* '\mdigital\M';
