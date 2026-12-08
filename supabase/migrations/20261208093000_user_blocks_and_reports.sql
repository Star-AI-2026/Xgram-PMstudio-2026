-- Blocking and reporting are enforced on direct-chat access at the database layer.
CREATE TABLE IF NOT EXISTS public.user_blocks (
  blocker_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  blocked_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (blocker_id, blocked_id),
  CONSTRAINT user_blocks_no_self CHECK (blocker_id <> blocked_id)
);

ALTER TABLE public.user_blocks ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, DELETE ON public.user_blocks TO authenticated;
GRANT ALL ON public.user_blocks TO service_role;

CREATE POLICY user_blocks_select_own
  ON public.user_blocks FOR SELECT TO authenticated
  USING (blocker_id = auth.uid());

CREATE POLICY user_blocks_insert_own
  ON public.user_blocks FOR INSERT TO authenticated
  WITH CHECK (blocker_id = auth.uid() AND blocker_id <> blocked_id);

CREATE POLICY user_blocks_delete_own
  ON public.user_blocks FOR DELETE TO authenticated
  USING (blocker_id = auth.uid());

CREATE TABLE IF NOT EXISTS public.user_reports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reporter_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  reported_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  reason text NOT NULL CHECK (reason IN ('spam', 'harassment', 'impersonation', 'inappropriate', 'other')),
  details text,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'reviewing', 'resolved', 'dismissed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  reviewed_at timestamptz,
  reviewed_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  CONSTRAINT user_reports_no_self CHECK (reporter_id <> reported_user_id),
  CONSTRAINT user_reports_details_length CHECK (details IS NULL OR length(details) <= 2000)
);

CREATE INDEX IF NOT EXISTS user_reports_status_created_idx
  ON public.user_reports (status, created_at DESC);
CREATE INDEX IF NOT EXISTS user_reports_target_created_idx
  ON public.user_reports (reported_user_id, created_at DESC);

ALTER TABLE public.user_reports ENABLE ROW LEVEL SECURITY;
GRANT INSERT ON public.user_reports TO authenticated;
GRANT ALL ON public.user_reports TO service_role;

CREATE POLICY user_reports_insert_own
  ON public.user_reports FOR INSERT TO authenticated
  WITH CHECK (reporter_id = auth.uid() AND reporter_id <> reported_user_id);

CREATE OR REPLACE FUNCTION public.can_access_chat(_chat_id uuid, _user_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  _type text;
BEGIN
  IF _user_id IS NULL OR NOT public.is_chat_member(_chat_id, _user_id) THEN
    RETURN false;
  END IF;

  SELECT type INTO _type FROM public.chats WHERE id = _chat_id;
  IF NOT FOUND THEN RETURN false; END IF;
  IF _type <> 'direct' THEN RETURN true; END IF;

  RETURN NOT EXISTS (
    SELECT 1
      FROM public.chat_members cm
      JOIN public.user_blocks b
        ON (b.blocker_id = _user_id AND b.blocked_id = cm.user_id)
        OR (b.blocker_id = cm.user_id AND b.blocked_id = _user_id)
     WHERE cm.chat_id = _chat_id
       AND cm.user_id <> _user_id
  );
END;
$$;

REVOKE ALL ON FUNCTION public.can_access_chat(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_access_chat(uuid, uuid) TO authenticated;

-- Public groups/channels remain discoverable. A blocked direct conversation
-- is no longer readable or selectable by either participant.
DROP POLICY IF EXISTS chats_select_member_or_public ON public.chats;
CREATE POLICY chats_select_member_or_public ON public.chats
  FOR SELECT TO authenticated
  USING (
    is_public
    OR created_by = auth.uid()
    OR public.can_access_chat(id, auth.uid())
  );

DROP POLICY IF EXISTS members_select_same_chat ON public.chat_members;
CREATE POLICY members_select_same_chat ON public.chat_members
  FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR public.can_access_chat(chat_id, auth.uid()));

DROP POLICY IF EXISTS messages_select_member ON public.messages;
CREATE POLICY messages_select_member ON public.messages
  FOR SELECT TO authenticated
  USING (public.can_access_chat(chat_id, auth.uid()));

DROP POLICY IF EXISTS messages_insert_member ON public.messages;
CREATE POLICY messages_insert_member ON public.messages
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.can_access_chat(chat_id, auth.uid())
    AND public.can_post_in_chat(chat_id, auth.uid(), attachment_url IS NOT NULL, attachment_type, content)
  );

DROP POLICY IF EXISTS reactions_select_member ON public.message_reactions;
CREATE POLICY reactions_select_member ON public.message_reactions
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.messages m
       WHERE m.id = message_id
         AND public.can_access_chat(m.chat_id, auth.uid())
    )
  );

DROP POLICY IF EXISTS reactions_insert_own ON public.message_reactions;
CREATE POLICY reactions_insert_own ON public.message_reactions
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = user_id
    AND EXISTS (
      SELECT 1 FROM public.messages m
       WHERE m.id = message_id
         AND public.can_access_chat(m.chat_id, auth.uid())
    )
  );

DROP POLICY IF EXISTS message_reads_select_member ON public.message_reads;
CREATE POLICY message_reads_select_member ON public.message_reads
  FOR SELECT TO authenticated
  USING (public.can_access_chat(chat_id, auth.uid()));

DROP POLICY IF EXISTS message_reads_insert_own ON public.message_reads;
CREATE POLICY message_reads_insert_own ON public.message_reads
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = user_id
    AND public.can_access_chat(chat_id, auth.uid())
    AND EXISTS (
      SELECT 1 FROM public.messages m
       WHERE m.id = message_id
         AND m.chat_id = message_reads.chat_id
         AND m.sender_id <> auth.uid()
    )
  );

CREATE OR REPLACE FUNCTION public.mark_messages_as_read(_chat_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  _uid uuid := auth.uid();
  _inserted integer := 0;
BEGIN
  IF _uid IS NULL THEN RAISE EXCEPTION 'not authenticated'; END IF;
  IF NOT public.can_access_chat(_chat_id, _uid) THEN RAISE EXCEPTION 'not allowed'; END IF;

  WITH ins AS (
    INSERT INTO public.message_reads (message_id, chat_id, user_id)
    SELECT m.id, m.chat_id, _uid
      FROM public.messages m
     WHERE m.chat_id = _chat_id
       AND m.sender_id <> _uid
       AND m.deleted_at IS NULL
       AND NOT EXISTS (
         SELECT 1 FROM public.message_reads r
          WHERE r.message_id = m.id AND r.user_id = _uid
       )
    ON CONFLICT (message_id, user_id) DO NOTHING
    RETURNING 1
  )
  SELECT count(*) INTO _inserted FROM ins;

  UPDATE public.chat_members
     SET last_read_at = now()
   WHERE chat_id = _chat_id AND user_id = _uid;

  RETURN _inserted;
END;
$$;

CREATE OR REPLACE FUNCTION public.unread_counts()
RETURNS TABLE (chat_id uuid, unread_count bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT m.chat_id, count(*)::bigint
    FROM public.messages m
    JOIN public.chat_members cm
      ON cm.chat_id = m.chat_id
     AND cm.user_id = auth.uid()
   WHERE m.sender_id <> auth.uid()
     AND m.deleted_at IS NULL
     AND public.can_access_chat(m.chat_id, auth.uid())
     AND NOT EXISTS (
       SELECT 1 FROM public.message_reads r
        WHERE r.message_id = m.id AND r.user_id = auth.uid()
     )
   GROUP BY m.chat_id;
$$;

REVOKE EXECUTE ON FUNCTION public.mark_messages_as_read(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.unread_counts() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_messages_as_read(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unread_counts() TO authenticated;

-- A caller cannot start a call to a user they have blocked, or who blocked them.
DROP POLICY IF EXISTS calls_insert_caller ON public.calls;
CREATE POLICY calls_insert_caller ON public.calls
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = caller_id
    AND caller_id <> receiver_id
    AND public.can_access_chat(chat_id, auth.uid())
    AND public.can_access_chat(chat_id, receiver_id)
  );

NOTIFY pgrst, 'reload schema';
