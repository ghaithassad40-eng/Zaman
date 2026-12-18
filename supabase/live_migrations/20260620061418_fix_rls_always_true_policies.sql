-- Fix 1: notification_audit_log INSERT policy is always TRUE.
-- All legitimate writes are via SECURITY DEFINER functions (tg_notify_new_request, mark_notification)
-- that run as postgres and bypass RLS. Direct authenticated inserts are unintended.
DROP POLICY IF EXISTS auth_writes_audit ON public.notification_audit_log;
CREATE POLICY auth_writes_audit ON public.notification_audit_log
  FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());

-- Fix 2: product_requests INSERT policy for anon has always-TRUE WITH CHECK.
-- New requests must always be submitted in 'pending' status.
DROP POLICY IF EXISTS anon_insert_request ON public.product_requests;
CREATE POLICY anon_insert_request ON public.product_requests
  FOR INSERT TO anon
  WITH CHECK (status = 'pending');