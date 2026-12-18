
-- Verify pg_net is available; needed to call the edge function from inside
-- the trigger.
create extension if not exists pg_net with schema extensions;

-- Settings table for the project URL / service role key so the trigger can
-- authenticate the call without hardcoding secrets. The values are loaded
-- by `set_config` from the migration runner's session — for production,
-- run the same statements via Supabase SQL editor with your real values.
-- We're storing the URL only (publicly known) and rely on the function
-- being protected by `verify_jwt = true` + a service-role bearer at call time.

create or replace function public.fan_out_request_email(p_request_id uuid)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare
  v_payload jsonb;
  v_recipients jsonb;
  v_url text := coalesce(current_setting('app.functions_url', true), 'https://gbdktacfxleqgfxrsnfo.supabase.co/functions/v1');
  v_key text := coalesce(current_setting('app.service_role_key', true), '');
  v_req record;
  v_request_no text;
  v_product_name text;
begin
  select * into v_req from product_requests where id = p_request_id;
  if not found then return; end if;
  v_request_no := 'REQ-' || upper(substr(replace(v_req.id::text, '-', ''), 1, 6));
  select coalesce(p.name, v_req.product_name_snapshot, '(unknown)') into v_product_name
    from products p where p.id = v_req.product_id;
  select coalesce(jsonb_agg(jsonb_build_object('email', p.email, 'name', p.full_name)) filter (where p.email is not null), '[]'::jsonb)
    into v_recipients
  from partners p where p.user_id is not null and p.deleted_at is null;
  v_payload := jsonb_build_object(
    'request_id', v_req.id,
    'request_no', v_request_no,
    'customer_name', v_req.customer_name,
    'product_name', v_product_name,
    'qty', v_req.qty,
    'submitted_at', v_req.created_at,
    'recipients', v_recipients
  );
  -- Fire-and-forget. The edge function logs / sends via Resend.
  if v_key <> '' then
    perform extensions.http_post(
      url := v_url || '/send-request-email',
      body := v_payload::text,
      headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer ' || v_key)
    );
  else
    -- Without a service-role key configured we just record an audit entry
    -- so the operator can verify the trigger fired but no email left.
    insert into notification_audit_log (notification_id, user_id, action, meta)
    values (
      v_req.id, null, 'email_skipped',
      jsonb_build_object('reason', 'app.service_role_key not configured', 'payload', v_payload)
    );
  end if;
exception when others then
  -- Never let email failures block the request insert. Log the failure to
  -- the audit log so an operator can spot it later.
  insert into notification_audit_log (notification_id, user_id, action, meta)
  values (p_request_id, null, 'email_failed', jsonb_build_object('error', SQLERRM));
end $$;

-- Extend the notify trigger to also fan out emails. Doing this as a single
-- trigger keeps the order deterministic: notification rows insert first,
-- then the email goes out.
create or replace function public.tg_notify_new_request()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_partner record;
  v_notif uuid;
  v_request_no text;
  v_product_name text;
  v_payload jsonb;
begin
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
      v_partner.user_id, 'new_request', new.id,
      'New request · ' || v_request_no,
      v_product_name || ' × ' || new.qty || ' — ' || new.customer_name,
      v_payload
    ) returning id into v_notif;
    insert into notification_audit_log (notification_id, user_id, action, meta)
    values (v_notif, v_partner.user_id, 'created', jsonb_build_object('source','tg_notify_new_request'));
  end loop;

  -- Outbound email fan-out (audited inside the helper).
  perform public.fan_out_request_email(new.id);
  return new;
end $$;
