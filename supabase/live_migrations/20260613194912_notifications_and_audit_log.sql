
-- Per-user notifications. One row per (recipient, event) — fanned-out so each
-- partner has their own read/dismissed state. Payload is a denormalised JSON
-- copy of the moment so the row stays meaningful even after the source row
-- changes (e.g. request status flipping).
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null,
  -- Request shortcuts (denormalised + still FK so we can join when needed)
  ref_request_id uuid references public.product_requests(id) on delete set null,
  title text not null,
  body text,
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  read_at timestamptz,
  dismissed_at timestamptz
);
create index if not exists idx_notifications_user
  on public.notifications (user_id, dismissed_at, created_at desc);

-- Append-only audit log of every notification life-cycle event (created,
-- email_sent, opened, dismissed, clicked). Stays even if the notification
-- row is deleted because we capture the user_id and notification_id and
-- never enforce a hard FK on the audit log.
create table if not exists public.notification_audit_log (
  id uuid primary key default gen_random_uuid(),
  notification_id uuid not null,
  user_id uuid,
  action text not null,
  occurred_at timestamptz not null default now(),
  meta jsonb not null default '{}'::jsonb
);
create index if not exists idx_notif_audit_notif
  on public.notification_audit_log (notification_id, occurred_at);
create index if not exists idx_notif_audit_user
  on public.notification_audit_log (user_id, occurred_at desc);

-- RLS
alter table public.notifications enable row level security;
alter table public.notification_audit_log enable row level security;
revoke all on public.notifications, public.notification_audit_log from anon, public;
grant select, insert, update on public.notifications to authenticated;
grant select, insert on public.notification_audit_log to authenticated;

drop policy if exists "user_reads_own" on public.notifications;
create policy "user_reads_own" on public.notifications
  for select to authenticated using (user_id = auth.uid());
drop policy if exists "user_updates_own" on public.notifications;
create policy "user_updates_own" on public.notifications
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
-- Inserts via SECURITY DEFINER triggers/RPC only — no anon path.

drop policy if exists "user_reads_own_audit" on public.notification_audit_log;
create policy "user_reads_own_audit" on public.notification_audit_log
  for select to authenticated using (user_id = auth.uid() or public.is_admin_partner());
drop policy if exists "auth_writes_audit" on public.notification_audit_log;
create policy "auth_writes_audit" on public.notification_audit_log
  for insert to authenticated with check (true);

/**
 * Trigger: when a customer submits a new product_request, create one
 * notification per active partner with a denormalised payload, then log a
 * "created" row in the audit log for each.
 */
create or replace function public.tg_notify_new_request()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_partner record;
  v_notif uuid;
  v_request_no text;
  v_product_name text;
  v_payload jsonb;
begin
  -- Generate a human-readable request number from the row's created order.
  -- We use a short prefix + last 6 hex chars of the id to keep it predictable
  -- without an extra sequence.
  v_request_no := 'REQ-' || upper(substr(replace(new.id::text, '-', ''), 1, 6));

  select coalesce(p.name, new.product_name_snapshot, '(unknown)')
    into v_product_name
    from products p where p.id = new.product_id;

  v_payload := jsonb_build_object(
    'request_id', new.id,
    'request_no', v_request_no,
    'customer_name', new.customer_name,
    'customer_phone', new.customer_phone,
    'product_id', new.product_id,
    'product_name', v_product_name,
    'qty', new.qty,
    'kind', 'product_request',
    'status', new.status,
    'submitted_at', new.created_at
  );

  for v_partner in
    select p.user_id, p.email, p.full_name
    from partners p
    where p.user_id is not null
      and p.deleted_at is null
  loop
    insert into notifications (user_id, kind, ref_request_id, title, body, payload)
    values (
      v_partner.user_id,
      'new_request',
      new.id,
      'New request · ' || v_request_no,
      v_product_name || ' × ' || new.qty || ' — ' || new.customer_name,
      v_payload
    ) returning id into v_notif;

    insert into notification_audit_log (notification_id, user_id, action, meta)
    values (v_notif, v_partner.user_id, 'created', jsonb_build_object('source', 'tg_notify_new_request'));
  end loop;
  return new;
end $$;

drop trigger if exists trg_notify_new_request on public.product_requests;
create trigger trg_notify_new_request
  after insert on public.product_requests
  for each row execute function public.tg_notify_new_request();

/**
 * RPC: mark notifications opened / dismissed by the calling user. We use a
 * single RPC for both actions to keep the audit log writes consistent.
 */
create or replace function public.mark_notification(
  p_id uuid,
  p_action text
) returns void language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_owns boolean;
begin
  select user_id = v_uid into v_owns from notifications where id = p_id;
  if not v_owns then raise exception 'Not authorised'; end if;
  if p_action = 'opened' or p_action = 'clicked' then
    update notifications set read_at = coalesce(read_at, now()) where id = p_id;
  elsif p_action = 'dismissed' then
    update notifications set dismissed_at = now(), read_at = coalesce(read_at, now()) where id = p_id;
  else
    raise exception 'Bad action';
  end if;
  insert into notification_audit_log (notification_id, user_id, action)
  values (p_id, v_uid, p_action);
end $$;
revoke execute on function public.mark_notification(uuid, text) from public, anon;
grant execute on function public.mark_notification(uuid, text) to authenticated;

-- Make sure new notification rows are broadcast via the realtime channel.
alter publication supabase_realtime add table public.notifications;
