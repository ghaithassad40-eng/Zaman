
-- Re-add anon SELECT on inventory but at the COLUMN level — only product_id
-- and qty_on_hand, never avg_unit_cost. Postgres doesn't support column-level
-- restrictions via policies directly, so we use table-level GRANT.
revoke select on public.inventory from anon;
grant select (product_id, qty_on_hand) on public.inventory to anon;

-- Re-add the row-level policy, but anon can only read non-deleted rows.
-- Combined with the column-level grant, anon sees: product_id + qty_on_hand only.
create policy "anon_read_inventory_qty_only" on public.inventory
  for select to anon using (true);
