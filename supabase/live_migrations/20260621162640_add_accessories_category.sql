-- Add an "Accessories" product category. watch_type is the product category
-- field (battery/automatic/smartwatch/digital/other); widen its CHECK so
-- non-watch items (boxes, bags, straps, cards) can be classified as accessories.
alter table public.products
  drop constraint if exists products_watch_type_check;

alter table public.products
  add constraint products_watch_type_check
  check (watch_type = any (array['battery','automatic','smartwatch','digital','other','accessories']));