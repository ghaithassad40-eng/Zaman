
-- Fix regression from 2026-06-20: notification_audit_log policies used inline
-- auth.uid() causing a correlated subplan re-execution on every row.
-- Replace with (SELECT auth.uid()) to execute once per statement.

DROP POLICY auth_writes_audit ON public.notification_audit_log;
CREATE POLICY auth_writes_audit ON public.notification_audit_log
  FOR INSERT TO authenticated
  WITH CHECK (user_id = (SELECT auth.uid()));

DROP POLICY user_reads_own_audit ON public.notification_audit_log;
CREATE POLICY user_reads_own_audit ON public.notification_audit_log
  FOR SELECT TO authenticated
  USING ((user_id = (SELECT auth.uid())) OR is_admin_partner());
