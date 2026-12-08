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
  -- Callers may only ask about their own access; otherwise this function
  -- would become a membership/block-state probing oracle.
  IF _user_id IS NULL OR _user_id IS DISTINCT FROM auth.uid() THEN
    RETURN false;
  END IF;
  IF NOT public.is_chat_member(_chat_id, _user_id) THEN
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
    AND EXISTS (
      SELECT 1 FROM public.chat_members cm
       WHERE cm.chat_id = calls.chat_id
         AND cm.user_id = calls.receiver_id
    )
    AND NOT EXISTS (
      SELECT 1
        FROM public.user_blocks b
       WHERE (b.blocker_id = auth.uid() AND b.blocked_id = receiver_id)
          OR (b.blocker_id = receiver_id AND b.blocked_id = auth.uid())
    )
  );


-- These SECURITY DEFINER helpers were historically callable with an arbitrary
-- user id. Restrict them to the authenticated caller so they cannot be used to
-- enumerate other people's membership or admin status.
CREATE OR REPLACE FUNCTION public.is_chat_member(_chat_id uuid, _user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $fn$
  SELECT _user_id IS NOT DISTINCT FROM auth.uid()
     AND NOT public.is_account_banned(_user_id)
     AND EXISTS (
       SELECT 1 FROM public.chat_members
        WHERE chat_id = _chat_id AND user_id = _user_id
     )
$fn$;

CREATE OR REPLACE FUNCTION public.is_chat_admin(_chat_id uuid, _user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $fn$
  SELECT _user_id IS NOT DISTINCT FROM auth.uid()
     AND NOT public.is_account_banned(_user_id)
     AND EXISTS (
       SELECT 1 FROM public.chat_members
        WHERE chat_id = _chat_id
          AND user_id = _user_id
          AND role IN ('owner', 'admin')
     )
$fn$;

REVOKE ALL ON FUNCTION public.is_chat_member(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_chat_admin(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_chat_member(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_chat_admin(uuid, uuid) TO authenticated;

-- Quiz voting must also respect direct-chat blocking.
CREATE OR REPLACE FUNCTION public.vote_quiz_poll(
  _message_id uuid,
  _option_index integer
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $quiz$
DECLARE
  _uid uuid := auth.uid();
  _chat_id uuid;
  _content text;
  _poll jsonb;
  _option_count integer;
  _correct_option integer;
BEGIN
  IF _uid IS NULL THEN RAISE EXCEPTION 'not authenticated'; END IF;
  IF _option_index IS NULL OR _option_index < 0 THEN RAISE EXCEPTION 'invalid option'; END IF;

  SELECT m.chat_id, m.content
    INTO _chat_id, _content
    FROM public.messages m
   WHERE m.id = _message_id
     AND m.deleted_at IS NULL;

  IF _chat_id IS NULL OR NOT public.can_access_chat(_chat_id, _uid) THEN
    RAISE EXCEPTION 'poll not found or unavailable';
  END IF;
  IF _content NOT LIKE '__XGRAM_POLL__:%' THEN RAISE EXCEPTION 'not a poll'; END IF;

  _poll := substring(_content FROM char_length('__XGRAM_POLL__:') + 1)::jsonb;
  IF COALESCE((_poll ->> 'quiz')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'not a quiz poll';
  END IF;

  _option_count := jsonb_array_length(_poll -> 'options');
  IF _option_index >= _option_count THEN RAISE EXCEPTION 'invalid option'; END IF;

  SELECT correct_option
    INTO _correct_option
    FROM public.poll_answer_keys
   WHERE message_id = _message_id;

  IF _correct_option IS NULL THEN RAISE EXCEPTION 'quiz answer key is unavailable'; END IF;

  IF EXISTS (
    SELECT 1
      FROM public.message_reactions
     WHERE message_id = _message_id
       AND user_id = _uid
       AND emoji LIKE 'poll:%'
  ) THEN
    RAISE EXCEPTION 'already voted';
  END IF;

  INSERT INTO public.message_reactions (message_id, user_id, emoji)
  VALUES (_message_id, _uid, 'poll:' || _option_index::text);

  RETURN jsonb_build_object(
    'correct', _option_index = _correct_option,
    'correctOption', _correct_option
  );
END;
$quiz$;

CREATE OR REPLACE FUNCTION public.get_quiz_vote_result(_message_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $quiz$
DECLARE
  _uid uuid := auth.uid();
  _chat_id uuid;
  _correct_option integer;
  _my_option integer;
BEGIN
  IF _uid IS NULL THEN RAISE EXCEPTION 'not authenticated'; END IF;

  SELECT chat_id INTO _chat_id
    FROM public.messages
   WHERE id = _message_id
     AND deleted_at IS NULL;

  IF _chat_id IS NULL OR NOT public.can_access_chat(_chat_id, _uid) THEN
    RAISE EXCEPTION 'not allowed';
  END IF;

  SELECT correct_option INTO _correct_option
    FROM public.poll_answer_keys
   WHERE message_id = _message_id;

  IF _correct_option IS NULL THEN RETURN NULL; END IF;

  SELECT substring(emoji FROM 6)::integer INTO _my_option
    FROM public.message_reactions
   WHERE message_id = _message_id
     AND user_id = _uid
     AND emoji LIKE 'poll:%'
   LIMIT 1;

  IF _my_option IS NULL THEN RETURN NULL; END IF;

  RETURN jsonb_build_object(
    'correct', _my_option = _correct_option,
    'correctOption', _correct_option
  );
END;
$quiz$;

REVOKE ALL ON FUNCTION public.vote_quiz_poll(uuid, integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_quiz_vote_result(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.vote_quiz_poll(uuid, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_quiz_vote_result(uuid) TO authenticated;


-- Private Realtime topics for chat broadcasts and postgres-change subscriptions.
-- The topic embeds the chat id; authorization is checked against the same
-- membership/block rule used by message reads.
DROP POLICY IF EXISTS xgram_chat_realtime_read ON realtime.messages;
CREATE POLICY xgram_chat_realtime_read
  ON realtime.messages FOR SELECT TO authenticated
  USING (
    CASE
      WHEN realtime.topic() ~ '^chat-db-[0-9a-f-]{36}-[0-9a-f-]{36}


-- Deny blocked users all message mutation paths in direct chats as well.
DROP POLICY IF EXISTS messages_update_own_or_admin ON public.messages;
CREATE POLICY messages_update_own_or_admin ON public.messages
  FOR UPDATE TO authenticated
  USING (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  )
  WITH CHECK (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  );

DROP POLICY IF EXISTS messages_delete_own_or_admin ON public.messages;
CREATE POLICY messages_delete_own_or_admin ON public.messages
  FOR DELETE TO authenticated
  USING (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  );

DROP POLICY IF EXISTS reactions_delete_own ON public.message_reactions;
CREATE POLICY reactions_delete_own ON public.message_reactions
  FOR DELETE TO authenticated
  USING (
    auth.uid() = user_id
    AND EXISTS (
      SELECT 1 FROM public.messages m
       WHERE m.id = message_id
         AND public.can_access_chat(m.chat_id, auth.uid())
    )
  );

-- Existing Storage policy allowed every signed-in user to read every file in
-- the bucket. A message attachment now requires membership in an accessible
-- chat; avatars and chat photos must be exposed by their privacy-aware records.
DROP POLICY IF EXISTS xgram_media_read ON storage.objects;
CREATE POLICY xgram_media_read ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'xgram-media'
    AND (
      EXISTS (
        SELECT 1 FROM public.messages m
         WHERE m.attachment_url = storage.objects.name
           AND public.can_access_chat(m.chat_id, auth.uid())
      )
      OR EXISTS (
        SELECT 1 FROM public.profiles_public p
         WHERE p.avatar_url = storage.objects.name
      )
      OR EXISTS (
        SELECT 1 FROM public.scheduled_messages sm
         WHERE sm.attachment_url = storage.objects.name
           AND sm.sender_id = auth.uid()
           AND sm.status = 'pending'
      )
      OR EXISTS (
        SELECT 1 FROM public.chats c
         WHERE c.photo_url = storage.objects.name
           AND (c.is_public OR public.can_access_chat(c.id, auth.uid()))
      )
    )
  );

-- Prevent creating a fresh direct chat when either participant has blocked the other.
CREATE OR REPLACE FUNCTION public.create_chat_with_members(
  _type text,
  _title text DEFAULT NULL,
  _description text DEFAULT NULL,
  _member_ids uuid[] DEFAULT '{}'::uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  _uid uuid := auth.uid();
  _chat_id uuid;
  _member uuid;
BEGIN
  IF _uid IS NULL THEN RAISE EXCEPTION 'not authenticated'; END IF;
  IF _type NOT IN ('direct','group','channel') THEN
    RAISE EXCEPTION 'invalid chat type: %', _type;
  END IF;

  IF _type = 'direct' AND EXISTS (
    SELECT 1
      FROM public.user_blocks b
     WHERE (b.blocker_id = _uid AND b.blocked_id = ANY(COALESCE(_member_ids, '{}'::uuid[])))
        OR (b.blocked_id = _uid AND b.blocker_id = ANY(COALESCE(_member_ids, '{}'::uuid[])))
  ) THEN
    RAISE EXCEPTION 'This private conversation is unavailable.';
  END IF;

  INSERT INTO public.chats (type, title, description, created_by)
  VALUES (_type, _title, _description, _uid)
  RETURNING id INTO _chat_id;

  INSERT INTO public.chat_members (chat_id, user_id, role)
  VALUES (_chat_id, _uid, 'owner');

  FOREACH _member IN ARRAY COALESCE(_member_ids, '{}'::uuid[]) LOOP
    IF _member <> _uid THEN
      INSERT INTO public.chat_members (chat_id, user_id, role)
      VALUES (_chat_id, _member, 'member')
      ON CONFLICT DO NOTHING;
    END IF;
  END LOOP;

  RETURN _chat_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) TO authenticated;

DROP POLICY IF EXISTS calls_select_participant ON public.calls;
CREATE POLICY calls_select_participant ON public.calls
  FOR SELECT TO authenticated
  USING (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  );

DROP POLICY IF EXISTS calls_update_participant ON public.calls;
CREATE POLICY calls_update_participant ON public.calls
  FOR UPDATE TO authenticated
  USING (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  )
  WITH CHECK (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  );

        THEN public.can_access_chat(
          substring(realtime.topic() FROM '^chat-db-([0-9a-f-]{36})-')::uuid,
          auth.uid()
        )
      WHEN realtime.topic() ~ '^chat-[0-9a-f-]{36}


-- Deny blocked users all message mutation paths in direct chats as well.
DROP POLICY IF EXISTS messages_update_own_or_admin ON public.messages;
CREATE POLICY messages_update_own_or_admin ON public.messages
  FOR UPDATE TO authenticated
  USING (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  )
  WITH CHECK (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  );

DROP POLICY IF EXISTS messages_delete_own_or_admin ON public.messages;
CREATE POLICY messages_delete_own_or_admin ON public.messages
  FOR DELETE TO authenticated
  USING (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  );

DROP POLICY IF EXISTS reactions_delete_own ON public.message_reactions;
CREATE POLICY reactions_delete_own ON public.message_reactions
  FOR DELETE TO authenticated
  USING (
    auth.uid() = user_id
    AND EXISTS (
      SELECT 1 FROM public.messages m
       WHERE m.id = message_id
         AND public.can_access_chat(m.chat_id, auth.uid())
    )
  );

-- Existing Storage policy allowed every signed-in user to read every file in
-- the bucket. A message attachment now requires membership in an accessible
-- chat; avatars and chat photos must be exposed by their privacy-aware records.
DROP POLICY IF EXISTS xgram_media_read ON storage.objects;
CREATE POLICY xgram_media_read ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'xgram-media'
    AND (
      EXISTS (
        SELECT 1 FROM public.messages m
         WHERE m.attachment_url = storage.objects.name
           AND public.can_access_chat(m.chat_id, auth.uid())
      )
      OR EXISTS (
        SELECT 1 FROM public.profiles_public p
         WHERE p.avatar_url = storage.objects.name
      )
      OR EXISTS (
        SELECT 1 FROM public.scheduled_messages sm
         WHERE sm.attachment_url = storage.objects.name
           AND sm.sender_id = auth.uid()
           AND sm.status = 'pending'
      )
      OR EXISTS (
        SELECT 1 FROM public.chats c
         WHERE c.photo_url = storage.objects.name
           AND (c.is_public OR public.can_access_chat(c.id, auth.uid()))
      )
    )
  );

-- Prevent creating a fresh direct chat when either participant has blocked the other.
CREATE OR REPLACE FUNCTION public.create_chat_with_members(
  _type text,
  _title text DEFAULT NULL,
  _description text DEFAULT NULL,
  _member_ids uuid[] DEFAULT '{}'::uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  _uid uuid := auth.uid();
  _chat_id uuid;
  _member uuid;
BEGIN
  IF _uid IS NULL THEN RAISE EXCEPTION 'not authenticated'; END IF;
  IF _type NOT IN ('direct','group','channel') THEN
    RAISE EXCEPTION 'invalid chat type: %', _type;
  END IF;

  IF _type = 'direct' AND EXISTS (
    SELECT 1
      FROM public.user_blocks b
     WHERE (b.blocker_id = _uid AND b.blocked_id = ANY(COALESCE(_member_ids, '{}'::uuid[])))
        OR (b.blocked_id = _uid AND b.blocker_id = ANY(COALESCE(_member_ids, '{}'::uuid[])))
  ) THEN
    RAISE EXCEPTION 'This private conversation is unavailable.';
  END IF;

  INSERT INTO public.chats (type, title, description, created_by)
  VALUES (_type, _title, _description, _uid)
  RETURNING id INTO _chat_id;

  INSERT INTO public.chat_members (chat_id, user_id, role)
  VALUES (_chat_id, _uid, 'owner');

  FOREACH _member IN ARRAY COALESCE(_member_ids, '{}'::uuid[]) LOOP
    IF _member <> _uid THEN
      INSERT INTO public.chat_members (chat_id, user_id, role)
      VALUES (_chat_id, _member, 'member')
      ON CONFLICT DO NOTHING;
    END IF;
  END LOOP;

  RETURN _chat_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) TO authenticated;

DROP POLICY IF EXISTS calls_select_participant ON public.calls;
CREATE POLICY calls_select_participant ON public.calls
  FOR SELECT TO authenticated
  USING (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  );

DROP POLICY IF EXISTS calls_update_participant ON public.calls;
CREATE POLICY calls_update_participant ON public.calls
  FOR UPDATE TO authenticated
  USING (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  )
  WITH CHECK (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  );

        THEN public.can_access_chat(
          substring(realtime.topic() FROM '^chat-([0-9a-f-]{36})


-- Deny blocked users all message mutation paths in direct chats as well.
DROP POLICY IF EXISTS messages_update_own_or_admin ON public.messages;
CREATE POLICY messages_update_own_or_admin ON public.messages
  FOR UPDATE TO authenticated
  USING (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  )
  WITH CHECK (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  );

DROP POLICY IF EXISTS messages_delete_own_or_admin ON public.messages;
CREATE POLICY messages_delete_own_or_admin ON public.messages
  FOR DELETE TO authenticated
  USING (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  );

DROP POLICY IF EXISTS reactions_delete_own ON public.message_reactions;
CREATE POLICY reactions_delete_own ON public.message_reactions
  FOR DELETE TO authenticated
  USING (
    auth.uid() = user_id
    AND EXISTS (
      SELECT 1 FROM public.messages m
       WHERE m.id = message_id
         AND public.can_access_chat(m.chat_id, auth.uid())
    )
  );

-- Existing Storage policy allowed every signed-in user to read every file in
-- the bucket. A message attachment now requires membership in an accessible
-- chat; avatars and chat photos must be exposed by their privacy-aware records.
DROP POLICY IF EXISTS xgram_media_read ON storage.objects;
CREATE POLICY xgram_media_read ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'xgram-media'
    AND (
      EXISTS (
        SELECT 1 FROM public.messages m
         WHERE m.attachment_url = storage.objects.name
           AND public.can_access_chat(m.chat_id, auth.uid())
      )
      OR EXISTS (
        SELECT 1 FROM public.profiles_public p
         WHERE p.avatar_url = storage.objects.name
      )
      OR EXISTS (
        SELECT 1 FROM public.scheduled_messages sm
         WHERE sm.attachment_url = storage.objects.name
           AND sm.sender_id = auth.uid()
           AND sm.status = 'pending'
      )
      OR EXISTS (
        SELECT 1 FROM public.chats c
         WHERE c.photo_url = storage.objects.name
           AND (c.is_public OR public.can_access_chat(c.id, auth.uid()))
      )
    )
  );

-- Prevent creating a fresh direct chat when either participant has blocked the other.
CREATE OR REPLACE FUNCTION public.create_chat_with_members(
  _type text,
  _title text DEFAULT NULL,
  _description text DEFAULT NULL,
  _member_ids uuid[] DEFAULT '{}'::uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  _uid uuid := auth.uid();
  _chat_id uuid;
  _member uuid;
BEGIN
  IF _uid IS NULL THEN RAISE EXCEPTION 'not authenticated'; END IF;
  IF _type NOT IN ('direct','group','channel') THEN
    RAISE EXCEPTION 'invalid chat type: %', _type;
  END IF;

  IF _type = 'direct' AND EXISTS (
    SELECT 1
      FROM public.user_blocks b
     WHERE (b.blocker_id = _uid AND b.blocked_id = ANY(COALESCE(_member_ids, '{}'::uuid[])))
        OR (b.blocked_id = _uid AND b.blocker_id = ANY(COALESCE(_member_ids, '{}'::uuid[])))
  ) THEN
    RAISE EXCEPTION 'This private conversation is unavailable.';
  END IF;

  INSERT INTO public.chats (type, title, description, created_by)
  VALUES (_type, _title, _description, _uid)
  RETURNING id INTO _chat_id;

  INSERT INTO public.chat_members (chat_id, user_id, role)
  VALUES (_chat_id, _uid, 'owner');

  FOREACH _member IN ARRAY COALESCE(_member_ids, '{}'::uuid[]) LOOP
    IF _member <> _uid THEN
      INSERT INTO public.chat_members (chat_id, user_id, role)
      VALUES (_chat_id, _member, 'member')
      ON CONFLICT DO NOTHING;
    END IF;
  END LOOP;

  RETURN _chat_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) TO authenticated;

DROP POLICY IF EXISTS calls_select_participant ON public.calls;
CREATE POLICY calls_select_participant ON public.calls
  FOR SELECT TO authenticated
  USING (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  );

DROP POLICY IF EXISTS calls_update_participant ON public.calls;
CREATE POLICY calls_update_participant ON public.calls
  FOR UPDATE TO authenticated
  USING (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  )
  WITH CHECK (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  );
)::uuid,
          auth.uid()
        )
      ELSE false
    END
  );

DROP POLICY IF EXISTS xgram_chat_realtime_write ON realtime.messages;
CREATE POLICY xgram_chat_realtime_write
  ON realtime.messages FOR INSERT TO authenticated
  WITH CHECK (
    realtime.topic() ~ '^chat-[0-9a-f-]{36}


-- Deny blocked users all message mutation paths in direct chats as well.
DROP POLICY IF EXISTS messages_update_own_or_admin ON public.messages;
CREATE POLICY messages_update_own_or_admin ON public.messages
  FOR UPDATE TO authenticated
  USING (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  )
  WITH CHECK (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  );

DROP POLICY IF EXISTS messages_delete_own_or_admin ON public.messages;
CREATE POLICY messages_delete_own_or_admin ON public.messages
  FOR DELETE TO authenticated
  USING (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  );

DROP POLICY IF EXISTS reactions_delete_own ON public.message_reactions;
CREATE POLICY reactions_delete_own ON public.message_reactions
  FOR DELETE TO authenticated
  USING (
    auth.uid() = user_id
    AND EXISTS (
      SELECT 1 FROM public.messages m
       WHERE m.id = message_id
         AND public.can_access_chat(m.chat_id, auth.uid())
    )
  );

-- Existing Storage policy allowed every signed-in user to read every file in
-- the bucket. A message attachment now requires membership in an accessible
-- chat; avatars and chat photos must be exposed by their privacy-aware records.
DROP POLICY IF EXISTS xgram_media_read ON storage.objects;
CREATE POLICY xgram_media_read ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'xgram-media'
    AND (
      EXISTS (
        SELECT 1 FROM public.messages m
         WHERE m.attachment_url = storage.objects.name
           AND public.can_access_chat(m.chat_id, auth.uid())
      )
      OR EXISTS (
        SELECT 1 FROM public.profiles_public p
         WHERE p.avatar_url = storage.objects.name
      )
      OR EXISTS (
        SELECT 1 FROM public.scheduled_messages sm
         WHERE sm.attachment_url = storage.objects.name
           AND sm.sender_id = auth.uid()
           AND sm.status = 'pending'
      )
      OR EXISTS (
        SELECT 1 FROM public.chats c
         WHERE c.photo_url = storage.objects.name
           AND (c.is_public OR public.can_access_chat(c.id, auth.uid()))
      )
    )
  );

-- Prevent creating a fresh direct chat when either participant has blocked the other.
CREATE OR REPLACE FUNCTION public.create_chat_with_members(
  _type text,
  _title text DEFAULT NULL,
  _description text DEFAULT NULL,
  _member_ids uuid[] DEFAULT '{}'::uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  _uid uuid := auth.uid();
  _chat_id uuid;
  _member uuid;
BEGIN
  IF _uid IS NULL THEN RAISE EXCEPTION 'not authenticated'; END IF;
  IF _type NOT IN ('direct','group','channel') THEN
    RAISE EXCEPTION 'invalid chat type: %', _type;
  END IF;

  IF _type = 'direct' AND EXISTS (
    SELECT 1
      FROM public.user_blocks b
     WHERE (b.blocker_id = _uid AND b.blocked_id = ANY(COALESCE(_member_ids, '{}'::uuid[])))
        OR (b.blocked_id = _uid AND b.blocker_id = ANY(COALESCE(_member_ids, '{}'::uuid[])))
  ) THEN
    RAISE EXCEPTION 'This private conversation is unavailable.';
  END IF;

  INSERT INTO public.chats (type, title, description, created_by)
  VALUES (_type, _title, _description, _uid)
  RETURNING id INTO _chat_id;

  INSERT INTO public.chat_members (chat_id, user_id, role)
  VALUES (_chat_id, _uid, 'owner');

  FOREACH _member IN ARRAY COALESCE(_member_ids, '{}'::uuid[]) LOOP
    IF _member <> _uid THEN
      INSERT INTO public.chat_members (chat_id, user_id, role)
      VALUES (_chat_id, _member, 'member')
      ON CONFLICT DO NOTHING;
    END IF;
  END LOOP;

  RETURN _chat_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) TO authenticated;

DROP POLICY IF EXISTS calls_select_participant ON public.calls;
CREATE POLICY calls_select_participant ON public.calls
  FOR SELECT TO authenticated
  USING (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  );

DROP POLICY IF EXISTS calls_update_participant ON public.calls;
CREATE POLICY calls_update_participant ON public.calls
  FOR UPDATE TO authenticated
  USING (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  )
  WITH CHECK (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  );

    AND public.can_access_chat(
      substring(realtime.topic() FROM '^chat-([0-9a-f-]{36})


-- Deny blocked users all message mutation paths in direct chats as well.
DROP POLICY IF EXISTS messages_update_own_or_admin ON public.messages;
CREATE POLICY messages_update_own_or_admin ON public.messages
  FOR UPDATE TO authenticated
  USING (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  )
  WITH CHECK (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  );

DROP POLICY IF EXISTS messages_delete_own_or_admin ON public.messages;
CREATE POLICY messages_delete_own_or_admin ON public.messages
  FOR DELETE TO authenticated
  USING (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  );

DROP POLICY IF EXISTS reactions_delete_own ON public.message_reactions;
CREATE POLICY reactions_delete_own ON public.message_reactions
  FOR DELETE TO authenticated
  USING (
    auth.uid() = user_id
    AND EXISTS (
      SELECT 1 FROM public.messages m
       WHERE m.id = message_id
         AND public.can_access_chat(m.chat_id, auth.uid())
    )
  );

-- Existing Storage policy allowed every signed-in user to read every file in
-- the bucket. A message attachment now requires membership in an accessible
-- chat; avatars and chat photos must be exposed by their privacy-aware records.
DROP POLICY IF EXISTS xgram_media_read ON storage.objects;
CREATE POLICY xgram_media_read ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'xgram-media'
    AND (
      EXISTS (
        SELECT 1 FROM public.messages m
         WHERE m.attachment_url = storage.objects.name
           AND public.can_access_chat(m.chat_id, auth.uid())
      )
      OR EXISTS (
        SELECT 1 FROM public.profiles_public p
         WHERE p.avatar_url = storage.objects.name
      )
      OR EXISTS (
        SELECT 1 FROM public.scheduled_messages sm
         WHERE sm.attachment_url = storage.objects.name
           AND sm.sender_id = auth.uid()
           AND sm.status = 'pending'
      )
      OR EXISTS (
        SELECT 1 FROM public.chats c
         WHERE c.photo_url = storage.objects.name
           AND (c.is_public OR public.can_access_chat(c.id, auth.uid()))
      )
    )
  );

-- Prevent creating a fresh direct chat when either participant has blocked the other.
CREATE OR REPLACE FUNCTION public.create_chat_with_members(
  _type text,
  _title text DEFAULT NULL,
  _description text DEFAULT NULL,
  _member_ids uuid[] DEFAULT '{}'::uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  _uid uuid := auth.uid();
  _chat_id uuid;
  _member uuid;
BEGIN
  IF _uid IS NULL THEN RAISE EXCEPTION 'not authenticated'; END IF;
  IF _type NOT IN ('direct','group','channel') THEN
    RAISE EXCEPTION 'invalid chat type: %', _type;
  END IF;

  IF _type = 'direct' AND EXISTS (
    SELECT 1
      FROM public.user_blocks b
     WHERE (b.blocker_id = _uid AND b.blocked_id = ANY(COALESCE(_member_ids, '{}'::uuid[])))
        OR (b.blocked_id = _uid AND b.blocker_id = ANY(COALESCE(_member_ids, '{}'::uuid[])))
  ) THEN
    RAISE EXCEPTION 'This private conversation is unavailable.';
  END IF;

  INSERT INTO public.chats (type, title, description, created_by)
  VALUES (_type, _title, _description, _uid)
  RETURNING id INTO _chat_id;

  INSERT INTO public.chat_members (chat_id, user_id, role)
  VALUES (_chat_id, _uid, 'owner');

  FOREACH _member IN ARRAY COALESCE(_member_ids, '{}'::uuid[]) LOOP
    IF _member <> _uid THEN
      INSERT INTO public.chat_members (chat_id, user_id, role)
      VALUES (_chat_id, _member, 'member')
      ON CONFLICT DO NOTHING;
    END IF;
  END LOOP;

  RETURN _chat_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) TO authenticated;

DROP POLICY IF EXISTS calls_select_participant ON public.calls;
CREATE POLICY calls_select_participant ON public.calls
  FOR SELECT TO authenticated
  USING (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  );

DROP POLICY IF EXISTS calls_update_participant ON public.calls;
CREATE POLICY calls_update_participant ON public.calls
  FOR UPDATE TO authenticated
  USING (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  )
  WITH CHECK (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  );
)::uuid,
      auth.uid()
    )
  );

NOTIFY pgrst, 'reload schema';


-- Deny blocked users all message mutation paths in direct chats as well.
DROP POLICY IF EXISTS messages_update_own_or_admin ON public.messages;
CREATE POLICY messages_update_own_or_admin ON public.messages
  FOR UPDATE TO authenticated
  USING (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  )
  WITH CHECK (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  );

DROP POLICY IF EXISTS messages_delete_own_or_admin ON public.messages;
CREATE POLICY messages_delete_own_or_admin ON public.messages
  FOR DELETE TO authenticated
  USING (
    public.can_access_chat(chat_id, auth.uid())
    AND (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  );

DROP POLICY IF EXISTS reactions_delete_own ON public.message_reactions;
CREATE POLICY reactions_delete_own ON public.message_reactions
  FOR DELETE TO authenticated
  USING (
    auth.uid() = user_id
    AND EXISTS (
      SELECT 1 FROM public.messages m
       WHERE m.id = message_id
         AND public.can_access_chat(m.chat_id, auth.uid())
    )
  );

-- Existing Storage policy allowed every signed-in user to read every file in
-- the bucket. A message attachment now requires membership in an accessible
-- chat; avatars and chat photos must be exposed by their privacy-aware records.
DROP POLICY IF EXISTS xgram_media_read ON storage.objects;
CREATE POLICY xgram_media_read ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'xgram-media'
    AND (
      EXISTS (
        SELECT 1 FROM public.messages m
         WHERE m.attachment_url = storage.objects.name
           AND public.can_access_chat(m.chat_id, auth.uid())
      )
      OR EXISTS (
        SELECT 1 FROM public.profiles_public p
         WHERE p.avatar_url = storage.objects.name
      )
      OR EXISTS (
        SELECT 1 FROM public.scheduled_messages sm
         WHERE sm.attachment_url = storage.objects.name
           AND sm.sender_id = auth.uid()
           AND sm.status = 'pending'
      )
      OR EXISTS (
        SELECT 1 FROM public.chats c
         WHERE c.photo_url = storage.objects.name
           AND (c.is_public OR public.can_access_chat(c.id, auth.uid()))
      )
    )
  );

-- Prevent creating a fresh direct chat when either participant has blocked the other.
CREATE OR REPLACE FUNCTION public.create_chat_with_members(
  _type text,
  _title text DEFAULT NULL,
  _description text DEFAULT NULL,
  _member_ids uuid[] DEFAULT '{}'::uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  _uid uuid := auth.uid();
  _chat_id uuid;
  _member uuid;
BEGIN
  IF _uid IS NULL THEN RAISE EXCEPTION 'not authenticated'; END IF;
  IF _type NOT IN ('direct','group','channel') THEN
    RAISE EXCEPTION 'invalid chat type: %', _type;
  END IF;

  IF _type = 'direct' AND EXISTS (
    SELECT 1
      FROM public.user_blocks b
     WHERE (b.blocker_id = _uid AND b.blocked_id = ANY(COALESCE(_member_ids, '{}'::uuid[])))
        OR (b.blocked_id = _uid AND b.blocker_id = ANY(COALESCE(_member_ids, '{}'::uuid[])))
  ) THEN
    RAISE EXCEPTION 'This private conversation is unavailable.';
  END IF;

  INSERT INTO public.chats (type, title, description, created_by)
  VALUES (_type, _title, _description, _uid)
  RETURNING id INTO _chat_id;

  INSERT INTO public.chat_members (chat_id, user_id, role)
  VALUES (_chat_id, _uid, 'owner');

  FOREACH _member IN ARRAY COALESCE(_member_ids, '{}'::uuid[]) LOOP
    IF _member <> _uid THEN
      INSERT INTO public.chat_members (chat_id, user_id, role)
      VALUES (_chat_id, _member, 'member')
      ON CONFLICT DO NOTHING;
    END IF;
  END LOOP;

  RETURN _chat_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) TO authenticated;

DROP POLICY IF EXISTS calls_select_participant ON public.calls;
CREATE POLICY calls_select_participant ON public.calls
  FOR SELECT TO authenticated
  USING (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  );

DROP POLICY IF EXISTS calls_update_participant ON public.calls;
CREATE POLICY calls_update_participant ON public.calls
  FOR UPDATE TO authenticated
  USING (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  )
  WITH CHECK (
    (auth.uid() = caller_id OR auth.uid() = receiver_id)
    AND public.can_access_chat(chat_id, auth.uid())
  );
