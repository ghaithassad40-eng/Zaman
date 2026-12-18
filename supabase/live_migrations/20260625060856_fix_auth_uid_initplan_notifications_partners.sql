
-- Fix: notifications.user_reads_own - inline auth.uid() → init-plan form
DROP POLICY IF EXISTS user_reads_own ON public.notifications;
CREATE POLICY user_reads_own ON public.notifications
  FOR SELECT USING (user_id = (SELECT auth.uid()));

-- Fix: notifications.user_updates_own - inline auth.uid() → init-plan form
DROP POLICY IF EXISTS user_updates_own ON public.notifications;
CREATE POLICY user_updates_own ON public.notifications
  FOR UPDATE USING (user_id = (SELECT auth.uid()))
  WITH CHECK (user_id = (SELECT auth.uid()));

-- Fix: partners.partners_self_read - inline auth.uid() → init-plan form
DROP POLICY IF EXISTS partners_self_read ON public.partners;
CREATE POLICY partners_self_read ON public.partners
  FOR SELECT USING ((user_id = (SELECT auth.uid())) OR is_partner());
