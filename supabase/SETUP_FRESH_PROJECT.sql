-- Xgram Supabase fresh-project bootstrap
-- Run this file ONCE in the Supabase SQL Editor for a NEW/EMPTY Xgram project.
-- It applies every checked-in Supabase migration in chronological order,
-- then creates missing profiles for users already present in auth.users.
-- Do NOT run this against a database that already has Xgram tables/policies.
-- It does not copy data or storage objects from an older Supabase project.

BEGIN;

-- =====================================================================
-- Source migration: 20260823161002_d01cc322-20bd-4e22-918a-d6e66ba169f5.sql
-- =====================================================================
-- PROFILES
CREATE TABLE public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  username text UNIQUE NOT NULL,
  display_name text NOT NULL,
  avatar_url text,
  bio text,
  phone text,
  is_verified boolean NOT NULL DEFAULT false,
  last_seen timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE ON public.profiles TO authenticated;
GRANT ALL ON public.profiles TO service_role;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "profiles_select_authenticated" ON public.profiles FOR SELECT TO authenticated USING (true);
CREATE POLICY "profiles_insert_own" ON public.profiles FOR INSERT TO authenticated WITH CHECK (auth.uid() = id);
CREATE POLICY "profiles_update_own" ON public.profiles FOR UPDATE TO authenticated USING (auth.uid() = id) WITH CHECK (auth.uid() = id);

-- CHATS
CREATE TABLE public.chats (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  type text NOT NULL DEFAULT 'direct',
  title text,
  description text,
  photo_url text,
  username text UNIQUE,
  is_public boolean NOT NULL DEFAULT false,
  created_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.chats TO authenticated;
GRANT ALL ON public.chats TO service_role;
ALTER TABLE public.chats ENABLE ROW LEVEL SECURITY;

-- CHAT MEMBERS
CREATE TABLE public.chat_members (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  chat_id uuid NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role text NOT NULL DEFAULT 'member',
  is_pinned boolean NOT NULL DEFAULT false,
  is_muted boolean NOT NULL DEFAULT false,
  is_archived boolean NOT NULL DEFAULT false,
  last_read_at timestamptz NOT NULL DEFAULT now(),
  joined_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (chat_id, user_id)
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.chat_members TO authenticated;
GRANT ALL ON public.chat_members TO service_role;
ALTER TABLE public.chat_members ENABLE ROW LEVEL SECURITY;

-- MESSAGES
CREATE TABLE public.messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  chat_id uuid NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  sender_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  content text,
  attachment_url text,
  attachment_type text,
  attachment_name text,
  reply_to uuid REFERENCES public.messages(id) ON DELETE SET NULL,
  is_pinned boolean NOT NULL DEFAULT false,
  edited_at timestamptz,
  deleted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX messages_chat_created_idx ON public.messages (chat_id, created_at DESC);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.messages TO authenticated;
GRANT ALL ON public.messages TO service_role;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;

-- REACTIONS
CREATE TABLE public.message_reactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  message_id uuid NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  emoji text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (message_id, user_id, emoji)
);
GRANT SELECT, INSERT, DELETE ON public.message_reactions TO authenticated;
GRANT ALL ON public.message_reactions TO service_role;
ALTER TABLE public.message_reactions ENABLE ROW LEVEL SECURITY;

-- HELPERS
CREATE OR REPLACE FUNCTION public.is_chat_member(_chat_id uuid, _user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.chat_members WHERE chat_id = _chat_id AND user_id = _user_id);
$$;

CREATE OR REPLACE FUNCTION public.is_chat_admin(_chat_id uuid, _user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.chat_members WHERE chat_id = _chat_id AND user_id = _user_id AND role IN ('owner','admin'));
$$;

-- CHAT POLICIES
CREATE POLICY "chats_select_member_or_public" ON public.chats FOR SELECT TO authenticated
  USING (is_public OR public.is_chat_member(id, auth.uid()));
CREATE POLICY "chats_insert_own" ON public.chats FOR INSERT TO authenticated WITH CHECK (auth.uid() = created_by);
CREATE POLICY "chats_update_admin" ON public.chats FOR UPDATE TO authenticated
  USING (public.is_chat_admin(id, auth.uid())) WITH CHECK (public.is_chat_admin(id, auth.uid()));
CREATE POLICY "chats_delete_owner" ON public.chats FOR DELETE TO authenticated USING (auth.uid() = created_by);

-- MEMBER POLICIES
CREATE POLICY "members_select_same_chat" ON public.chat_members FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR public.is_chat_member(chat_id, auth.uid()));
CREATE POLICY "members_insert" ON public.chat_members FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = user_id
    OR public.is_chat_admin(chat_id, auth.uid())
    OR EXISTS (SELECT 1 FROM public.chats c WHERE c.id = chat_id AND c.created_by = auth.uid())
  );
CREATE POLICY "members_update_self_or_admin" ON public.chat_members FOR UPDATE TO authenticated
  USING (user_id = auth.uid() OR public.is_chat_admin(chat_id, auth.uid()))
  WITH CHECK (user_id = auth.uid() OR public.is_chat_admin(chat_id, auth.uid()));
CREATE POLICY "members_delete_self_or_admin" ON public.chat_members FOR DELETE TO authenticated
  USING (user_id = auth.uid() OR public.is_chat_admin(chat_id, auth.uid()));

-- MESSAGE POLICIES
CREATE POLICY "messages_select_member" ON public.messages FOR SELECT TO authenticated
  USING (public.is_chat_member(chat_id, auth.uid()));
CREATE POLICY "messages_insert_member" ON public.messages FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = sender_id AND public.is_chat_member(chat_id, auth.uid()));
CREATE POLICY "messages_update_own_or_admin" ON public.messages FOR UPDATE TO authenticated
  USING (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()))
  WITH CHECK (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()));
CREATE POLICY "messages_delete_own_or_admin" ON public.messages FOR DELETE TO authenticated
  USING (auth.uid() = sender_id OR public.is_chat_admin(chat_id, auth.uid()));

-- REACTION POLICIES
CREATE POLICY "reactions_select_member" ON public.message_reactions FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.messages m WHERE m.id = message_id AND public.is_chat_member(m.chat_id, auth.uid())));
CREATE POLICY "reactions_insert_own" ON public.message_reactions FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id AND EXISTS (SELECT 1 FROM public.messages m WHERE m.id = message_id AND public.is_chat_member(m.chat_id, auth.uid())));
CREATE POLICY "reactions_delete_own" ON public.message_reactions FOR DELETE TO authenticated USING (auth.uid() = user_id);

-- TIMESTAMPS
CREATE OR REPLACE FUNCTION public.set_updated_at() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN NEW.updated_at = now(); RETURN NEW; END; $$;
CREATE TRIGGER profiles_updated_at BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER chats_updated_at BEFORE UPDATE ON public.chats FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- BUMP CHAT ON NEW MESSAGE
CREATE OR REPLACE FUNCTION public.bump_chat() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN UPDATE public.chats SET updated_at = now() WHERE id = NEW.chat_id; RETURN NEW; END; $$;
CREATE TRIGGER messages_bump_chat AFTER INSERT ON public.messages FOR EACH ROW EXECUTE FUNCTION public.bump_chat();

-- AUTO PROFILE
CREATE OR REPLACE FUNCTION public.handle_new_user() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE base_username text;
BEGIN
  base_username := COALESCE(NEW.raw_user_meta_data->>'username', split_part(NEW.email, '@', 1));
  base_username := regexp_replace(lower(base_username), '[^a-z0-9_]', '', 'g');
  IF base_username = '' OR base_username IS NULL THEN base_username := 'user'; END IF;
  IF EXISTS (SELECT 1 FROM public.profiles WHERE username = base_username) THEN
    base_username := base_username || substr(replace(NEW.id::text, '-', ''), 1, 5);
  END IF;
  INSERT INTO public.profiles (id, username, display_name)
  VALUES (NEW.id, base_username, COALESCE(NEW.raw_user_meta_data->>'display_name', base_username));
  RETURN NEW;
END; $$;
CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- REALTIME
ALTER TABLE public.messages REPLICA IDENTITY FULL;
ALTER TABLE public.chat_members REPLICA IDENTITY FULL;
ALTER TABLE public.message_reactions REPLICA IDENTITY FULL;
ALTER PUBLICATION supabase_realtime ADD TABLE public.messages;
ALTER PUBLICATION supabase_realtime ADD TABLE public.chat_members;
ALTER PUBLICATION supabase_realtime ADD TABLE public.message_reactions;

-- =====================================================================
-- Source migration: 20260823161016_cfaf22ce-19ef-4e6a-bfe5-0fa5478a9aab.sql
-- =====================================================================
REVOKE ALL ON FUNCTION public.set_updated_at() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.bump_chat() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.is_chat_member(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_chat_admin(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_chat_member(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_chat_admin(uuid, uuid) TO authenticated;

-- =====================================================================
-- Source migration: 20260824032539_1167b5af-e8e0-43fe-a917-45b0d4b2172f.sql
-- =====================================================================
CREATE POLICY "xgram_media_read" ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id = 'xgram-media');
CREATE POLICY "xgram_media_insert_own" ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'xgram-media' AND (storage.foldername(name))[1] = auth.uid()::text);
CREATE POLICY "xgram_media_update_own" ON storage.objects FOR UPDATE TO authenticated
  USING (bucket_id = 'xgram-media' AND (storage.foldername(name))[1] = auth.uid()::text)
  WITH CHECK (bucket_id = 'xgram-media' AND (storage.foldername(name))[1] = auth.uid()::text);
CREATE POLICY "xgram_media_delete_own" ON storage.objects FOR DELETE TO authenticated
  USING (bucket_id = 'xgram-media' AND (storage.foldername(name))[1] = auth.uid()::text);

-- =====================================================================
-- Source migration: 20260827082400_930ab1f0-cc3e-4b71-88b4-da866ae79afe.sql
-- =====================================================================
-- 1) Creator can always read their own chat (fixes INSERT ... RETURNING failing RLS SELECT)
DROP POLICY IF EXISTS chats_select_member_or_public ON public.chats;
CREATE POLICY chats_select_member_or_public ON public.chats
  FOR SELECT TO authenticated
  USING (is_public OR created_by = auth.uid() OR public.is_chat_member(id, auth.uid()));

-- 2) Atomic, secure chat creation
CREATE OR REPLACE FUNCTION public.create_chat_with_members(
  _type text,
  _title text DEFAULT NULL,
  _description text DEFAULT NULL,
  _member_ids uuid[] DEFAULT '{}'::uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  _uid uuid := auth.uid();
  _chat_id uuid;
  _member uuid;
BEGIN
  IF _uid IS NULL THEN
    RAISE EXCEPTION 'not authenticated';
  END IF;
  IF _type NOT IN ('direct','group','channel') THEN
    RAISE EXCEPTION 'invalid chat type: %', _type;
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

REVOKE ALL ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) TO authenticated;

-- =====================================================================
-- Source migration: 20260828201548_ddb8385e-eb73-43d3-a1e2-ed33e1828814.sql
-- =====================================================================
CREATE TABLE public.calls (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  chat_id uuid NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  caller_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  receiver_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  kind text NOT NULL DEFAULT 'audio',
  status text NOT NULL DEFAULT 'ringing',
  started_at timestamptz NOT NULL DEFAULT now(),
  answered_at timestamptz,
  ended_at timestamptz,
  ended_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX calls_chat_id_created_at_idx ON public.calls (chat_id, created_at DESC);

GRANT SELECT, INSERT, UPDATE ON public.calls TO authenticated;
GRANT ALL ON public.calls TO service_role;

ALTER TABLE public.calls ENABLE ROW LEVEL SECURITY;

CREATE POLICY calls_select_participant ON public.calls
  FOR SELECT TO authenticated
  USING (auth.uid() = caller_id OR auth.uid() = receiver_id);

CREATE POLICY calls_insert_caller ON public.calls
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = caller_id
    AND caller_id <> receiver_id
    AND public.is_chat_member(chat_id, auth.uid())
    AND public.is_chat_member(chat_id, receiver_id)
  );

CREATE POLICY calls_update_participant ON public.calls
  FOR UPDATE TO authenticated
  USING (auth.uid() = caller_id OR auth.uid() = receiver_id)
  WITH CHECK (auth.uid() = caller_id OR auth.uid() = receiver_id);

CREATE TRIGGER calls_updated_at BEFORE UPDATE ON public.calls
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

ALTER PUBLICATION supabase_realtime ADD TABLE public.calls;
ALTER TABLE public.calls REPLICA IDENTITY FULL;

-- =====================================================================
-- Source migration: 20260906194957_801d3e98-4402-47fd-ad33-ea4a0944aea8.sql
-- =====================================================================
CREATE TABLE public.message_reads (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  message_id uuid NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  chat_id uuid NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  read_at timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (message_id, user_id)
);

CREATE INDEX message_reads_chat_user_idx ON public.message_reads (chat_id, user_id);
CREATE INDEX message_reads_message_idx ON public.message_reads (message_id);

GRANT SELECT, INSERT, DELETE ON public.message_reads TO authenticated;
GRANT ALL ON public.message_reads TO service_role;

ALTER TABLE public.message_reads ENABLE ROW LEVEL SECURITY;

CREATE POLICY message_reads_select_member ON public.message_reads
  FOR SELECT TO authenticated
  USING (public.is_chat_member(chat_id, auth.uid()));

CREATE POLICY message_reads_insert_own ON public.message_reads
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = user_id
    AND public.is_chat_member(chat_id, auth.uid())
    AND EXISTS (
      SELECT 1 FROM public.messages m
      WHERE m.id = message_id AND m.chat_id = message_reads.chat_id AND m.sender_id <> auth.uid()
    )
  );

CREATE POLICY message_reads_delete_own ON public.message_reads
  FOR DELETE TO authenticated
  USING (auth.uid() = user_id);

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
  IF NOT public.is_chat_member(_chat_id, _uid) THEN RAISE EXCEPTION 'not a member'; END IF;

  WITH ins AS (
    INSERT INTO public.message_reads (message_id, chat_id, user_id)
    SELECT m.id, m.chat_id, _uid
    FROM public.messages m
    WHERE m.chat_id = _chat_id
      AND m.sender_id <> _uid
      AND NOT EXISTS (
        SELECT 1 FROM public.message_reads r WHERE r.message_id = m.id AND r.user_id = _uid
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
  JOIN public.chat_members cm ON cm.chat_id = m.chat_id AND cm.user_id = auth.uid()
  WHERE m.sender_id <> auth.uid()
    AND m.deleted_at IS NULL
    AND NOT EXISTS (
      SELECT 1 FROM public.message_reads r
      WHERE r.message_id = m.id AND r.user_id = auth.uid()
    )
  GROUP BY m.chat_id;
$$;

GRANT EXECUTE ON FUNCTION public.mark_messages_as_read(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unread_counts() TO authenticated;

ALTER PUBLICATION supabase_realtime ADD TABLE public.message_reads;
ALTER TABLE public.message_reads REPLICA IDENTITY FULL;

-- =====================================================================
-- Source migration: 20260906195008_f1815a1b-9210-43ef-b08a-e072dcd65dfa.sql
-- =====================================================================
REVOKE EXECUTE ON FUNCTION public.mark_messages_as_read(uuid) FROM anon, public;
REVOKE EXECUTE ON FUNCTION public.unread_counts() FROM anon, public;
GRANT EXECUTE ON FUNCTION public.mark_messages_as_read(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unread_counts() TO authenticated;

-- =====================================================================
-- Source migration: 20260908023326_47b5b791-c685-44b4-9ac4-1085706efac8.sql
-- =====================================================================
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS language text NOT NULL DEFAULT 'fa';

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'profiles_language_check'
  ) THEN
    ALTER TABLE public.profiles
      ADD CONSTRAINT profiles_language_check CHECK (language IN ('fa','en'));
  END IF;
END $$;

ALTER TABLE public.profiles REPLICA IDENTITY FULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'profiles'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.profiles;
  END IF;
END $$;

-- =====================================================================
-- Source migration: 20260911020853_fcb12070-28bd-4d53-b094-f92313d172e6.sql
-- =====================================================================
-- 1. New accounts default to English
ALTER TABLE public.profiles ALTER COLUMN language SET DEFAULT 'en';

-- 2. Group / channel permission settings
ALTER TABLE public.chats
  ADD COLUMN IF NOT EXISTS send_messages_policy text NOT NULL DEFAULT 'everyone',
  ADD COLUMN IF NOT EXISTS send_media_policy text NOT NULL DEFAULT 'everyone',
  ADD COLUMN IF NOT EXISTS send_files_policy text NOT NULL DEFAULT 'everyone',
  ADD COLUMN IF NOT EXISTS send_links_policy text NOT NULL DEFAULT 'everyone';

DO $$ BEGIN
  ALTER TABLE public.chats ADD CONSTRAINT chats_permission_values CHECK (
    send_messages_policy IN ('everyone','admins')
    AND send_media_policy IN ('everyone','admins')
    AND send_files_policy IN ('everyone','admins')
    AND send_links_policy IN ('everyone','admins')
  );
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- 3. Posting permission enforced in the database
CREATE OR REPLACE FUNCTION public.can_post_in_chat(
  _chat_id uuid,
  _user_id uuid,
  _has_attachment boolean DEFAULT false,
  _attachment_type text DEFAULT NULL,
  _content text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE c record;
BEGIN
  IF NOT public.is_chat_member(_chat_id, _user_id) THEN RETURN false; END IF;
  IF public.is_chat_admin(_chat_id, _user_id) THEN RETURN true; END IF;

  SELECT type, send_messages_policy, send_media_policy, send_files_policy, send_links_policy
    INTO c FROM public.chats WHERE id = _chat_id;
  IF NOT FOUND THEN RETURN false; END IF;
  IF c.type = 'direct' THEN RETURN true; END IF;

  IF c.send_messages_policy = 'admins' THEN RETURN false; END IF;

  IF _has_attachment THEN
    IF COALESCE(_attachment_type,'') LIKE 'image/%'
       OR COALESCE(_attachment_type,'') LIKE 'video/%'
       OR COALESCE(_attachment_type,'') LIKE 'audio/%' THEN
      IF c.send_media_policy = 'admins' THEN RETURN false; END IF;
    ELSE
      IF c.send_files_policy = 'admins' THEN RETURN false; END IF;
    END IF;
  END IF;

  IF c.send_links_policy = 'admins' AND COALESCE(_content,'') ~* '(https?://|www\.)' THEN
    RETURN false;
  END IF;

  RETURN true;
END; $$;

GRANT EXECUTE ON FUNCTION public.can_post_in_chat(uuid, uuid, boolean, text, text) TO authenticated;

DROP POLICY IF EXISTS messages_insert_member ON public.messages;
CREATE POLICY messages_insert_member ON public.messages
FOR INSERT TO authenticated
WITH CHECK (
  auth.uid() = sender_id
  AND public.can_post_in_chat(chat_id, auth.uid(), attachment_url IS NOT NULL, attachment_type, content)
);

-- 4. Members must never be able to promote themselves
CREATE OR REPLACE FUNCTION public.guard_member_role_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NEW.role IS DISTINCT FROM OLD.role
     AND COALESCE(current_setting('xgram.role_change', true), '') <> 'on' THEN
    RAISE EXCEPTION 'roles can only be changed through set_member_role()';
  END IF;
  RETURN NEW;
END; $$;

DROP TRIGGER IF EXISTS chat_members_guard_role ON public.chat_members;
CREATE TRIGGER chat_members_guard_role
BEFORE UPDATE ON public.chat_members
FOR EACH ROW EXECUTE FUNCTION public.guard_member_role_change();

CREATE OR REPLACE FUNCTION public.set_member_role(_chat_id uuid, _user_id uuid, _role text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  _uid uuid := auth.uid();
  _target_role text;
BEGIN
  IF _uid IS NULL THEN RAISE EXCEPTION 'not authenticated'; END IF;
  IF _role NOT IN ('admin','member') THEN RAISE EXCEPTION 'invalid role'; END IF;
  IF NOT public.is_chat_admin(_chat_id, _uid) THEN RAISE EXCEPTION 'not allowed'; END IF;

  SELECT role INTO _target_role FROM public.chat_members
   WHERE chat_id = _chat_id AND user_id = _user_id;
  IF _target_role IS NULL THEN RAISE EXCEPTION 'not a member of this chat'; END IF;
  IF _target_role = 'owner' THEN RAISE EXCEPTION 'the owner role cannot be changed'; END IF;

  IF _target_role = 'admin' AND _role = 'member'
     AND NOT EXISTS (
       SELECT 1 FROM public.chat_members
        WHERE chat_id = _chat_id AND user_id = _uid AND role = 'owner'
     ) THEN
    RAISE EXCEPTION 'only the owner can remove an admin';
  END IF;

  PERFORM set_config('xgram.role_change', 'on', true);
  UPDATE public.chat_members SET role = _role
   WHERE chat_id = _chat_id AND user_id = _user_id;
  PERFORM set_config('xgram.role_change', 'off', true);
END; $$;

GRANT EXECUTE ON FUNCTION public.set_member_role(uuid, uuid, text) TO authenticated;

-- 5. Adding members is an admin action
CREATE OR REPLACE FUNCTION public.add_chat_members(_chat_id uuid, _member_ids uuid[])
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  _uid uuid := auth.uid();
  _member uuid;
  _added integer := 0;
BEGIN
  IF _uid IS NULL THEN RAISE EXCEPTION 'not authenticated'; END IF;
  IF NOT public.is_chat_admin(_chat_id, _uid) THEN RAISE EXCEPTION 'not allowed'; END IF;

  FOREACH _member IN ARRAY COALESCE(_member_ids, '{}'::uuid[]) LOOP
    INSERT INTO public.chat_members (chat_id, user_id, role)
    VALUES (_chat_id, _member, 'member')
    ON CONFLICT DO NOTHING;
    IF FOUND THEN _added := _added + 1; END IF;
  END LOOP;

  UPDATE public.chats SET updated_at = now() WHERE id = _chat_id;
  RETURN _added;
END; $$;

GRANT EXECUTE ON FUNCTION public.add_chat_members(uuid, uuid[]) TO authenticated;

DROP POLICY IF EXISTS members_insert ON public.chat_members;
CREATE POLICY members_insert ON public.chat_members
FOR INSERT TO authenticated
WITH CHECK (
  public.is_chat_admin(chat_id, auth.uid())
  OR EXISTS (SELECT 1 FROM public.chats c WHERE c.id = chat_id AND c.created_by = auth.uid())
  OR (
    user_id = auth.uid()
    AND EXISTS (SELECT 1 FROM public.chats c WHERE c.id = chat_id AND c.is_public)
  )
);

-- 6. Live updates for group settings and membership
ALTER TABLE public.chats REPLICA IDENTITY FULL;
ALTER TABLE public.chat_members REPLICA IDENTITY FULL;

DO $$ BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.chats;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.chat_members;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- =====================================================================
-- Source migration: 20260911020927_dc6eb423-036e-49a8-aa79-320b20a407ac.sql
-- =====================================================================
-- Trigger-only functions: not callable through the API at all
REVOKE ALL ON FUNCTION public.guard_member_role_change() FROM anon, authenticated, public;
REVOKE ALL ON FUNCTION public.handle_new_user() FROM anon, authenticated, public;
REVOKE ALL ON FUNCTION public.bump_chat() FROM anon, authenticated, public;
REVOKE ALL ON FUNCTION public.set_updated_at() FROM anon, authenticated, public;

-- Policy helpers: keep EXECUTE for signed-in users (RLS needs it), drop anonymous access
REVOKE ALL ON FUNCTION public.is_chat_member(uuid, uuid) FROM anon, public;
REVOKE ALL ON FUNCTION public.is_chat_admin(uuid, uuid) FROM anon, public;
REVOKE ALL ON FUNCTION public.can_post_in_chat(uuid, uuid, boolean, text, text) FROM anon, public;
GRANT EXECUTE ON FUNCTION public.is_chat_member(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_chat_admin(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_post_in_chat(uuid, uuid, boolean, text, text) TO authenticated;

-- App actions: signed-in users only
REVOKE ALL ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) FROM anon, public;
REVOKE ALL ON FUNCTION public.mark_messages_as_read(uuid) FROM anon, public;
REVOKE ALL ON FUNCTION public.unread_counts() FROM anon, public;
REVOKE ALL ON FUNCTION public.set_member_role(uuid, uuid, text) FROM anon, public;
REVOKE ALL ON FUNCTION public.add_chat_members(uuid, uuid[]) FROM anon, public;
GRANT EXECUTE ON FUNCTION public.create_chat_with_members(text, text, text, uuid[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_messages_as_read(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unread_counts() TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_member_role(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.add_chat_members(uuid, uuid[]) TO authenticated;

-- =====================================================================
-- Source migration: 20261208090000_scheduled_messages.sql
-- =====================================================================
-- Durable scheduled-message queue. Delivery is performed by pg_cron,
-- not by an open browser tab or a client-side timer.

CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA pg_catalog;

CREATE TABLE IF NOT EXISTS public.scheduled_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  chat_id uuid NOT NULL REFERENCES public.chats(id) ON DELETE CASCADE,
  sender_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  content text,
  attachment_url text,
  attachment_type text,
  attachment_name text,
  reply_to uuid REFERENCES public.messages(id) ON DELETE SET NULL,
  send_at timestamptz NOT NULL,
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'sent', 'cancelled', 'failed')),
  sent_message_id uuid REFERENCES public.messages(id) ON DELETE SET NULL,
  last_error text,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT scheduled_messages_has_payload
    CHECK (NULLIF(btrim(content), '') IS NOT NULL OR attachment_url IS NOT NULL),
  CONSTRAINT scheduled_messages_send_at_future
    CHECK (send_at > created_at)
);

CREATE INDEX IF NOT EXISTS scheduled_messages_due_idx
  ON public.scheduled_messages (send_at)
  WHERE status = 'pending';

CREATE INDEX IF NOT EXISTS scheduled_messages_chat_sender_idx
  ON public.scheduled_messages (chat_id, sender_id, send_at DESC);

ALTER TABLE public.scheduled_messages ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, DELETE ON public.scheduled_messages TO authenticated;
GRANT ALL ON public.scheduled_messages TO service_role;

CREATE POLICY scheduled_messages_select_own
  ON public.scheduled_messages FOR SELECT TO authenticated
  USING (sender_id = auth.uid());

CREATE POLICY scheduled_messages_insert_own
  ON public.scheduled_messages FOR INSERT TO authenticated
  WITH CHECK (
    sender_id = auth.uid()
    AND send_at > now()
    AND public.can_access_chat(chat_id, auth.uid())
    AND public.can_post_in_chat(
      chat_id,
      auth.uid(),
      attachment_url IS NOT NULL,
      attachment_type,
      content
    )
  );

CREATE POLICY scheduled_messages_cancel_own_pending
  ON public.scheduled_messages FOR DELETE TO authenticated
  USING (sender_id = auth.uid() AND status = 'pending');

CREATE OR REPLACE FUNCTION public.deliver_due_scheduled_messages()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  queued public.scheduled_messages%ROWTYPE;
  chat_settings public.chats%ROWTYPE;
  inserted_message_id uuid;
  delivered_count integer := 0;
  sender_is_admin boolean;
  can_deliver boolean;
  delivery_error text;
BEGIN
  FOR queued IN
    SELECT *
      FROM public.scheduled_messages
     WHERE status = 'pending'
       AND send_at <= now()
     ORDER BY send_at
     FOR UPDATE SKIP LOCKED
     LIMIT 50
  LOOP
    BEGIN
      can_deliver := true;
      delivery_error := NULL;

      SELECT *
        INTO chat_settings
        FROM public.chats
       WHERE id = queued.chat_id;

      IF NOT FOUND THEN
        can_deliver := false;
        delivery_error := 'The chat no longer exists.';
      ELSIF public.is_account_banned(queued.sender_id) THEN
        can_deliver := false;
        delivery_error := 'The sender account is restricted.';
      ELSIF NOT EXISTS (
        SELECT 1 FROM public.chat_members
         WHERE chat_id = queued.chat_id
           AND user_id = queued.sender_id
      ) THEN
        can_deliver := false;
        delivery_error := 'The sender is no longer a member of this chat.';
      ELSIF chat_settings.type = 'direct' AND EXISTS (
        SELECT 1
          FROM public.chat_members cm
          JOIN public.user_blocks b
            ON (b.blocker_id = queued.sender_id AND b.blocked_id = cm.user_id)
            OR (b.blocker_id = cm.user_id AND b.blocked_id = queued.sender_id)
         WHERE cm.chat_id = queued.chat_id
           AND cm.user_id <> queued.sender_id
      ) THEN
        can_deliver := false;
        delivery_error := 'This private conversation is unavailable.';
      ELSE
        SELECT EXISTS (
          SELECT 1 FROM public.chat_members
           WHERE chat_id = queued.chat_id
             AND user_id = queued.sender_id
             AND role IN ('owner', 'admin')
        ) INTO sender_is_admin;

        IF NOT sender_is_admin THEN
          IF chat_settings.send_messages_policy = 'admins' THEN
            can_deliver := false;
            delivery_error := 'Only administrators can post in this chat.';
          ELSIF queued.attachment_url IS NOT NULL
            AND COALESCE(queued.attachment_type, '') ~ '^(image/|video/|audio/)' 
            AND chat_settings.send_media_policy = 'admins' THEN
            can_deliver := false;
            delivery_error := 'Only administrators can send media in this chat.';
          ELSIF queued.attachment_url IS NOT NULL
            AND COALESCE(queued.attachment_type, '') !~ '^(image/|video/|audio/)'
            AND chat_settings.send_files_policy = 'admins' THEN
            can_deliver := false;
            delivery_error := 'Only administrators can send files in this chat.';
          ELSIF chat_settings.send_links_policy = 'admins'
            AND COALESCE(queued.content, '') ~* '(https?://|www\\.)' THEN
            can_deliver := false;
            delivery_error := 'Only administrators can send links in this chat.';
          END IF;
        END IF;
      END IF;

      IF NOT can_deliver THEN
        UPDATE public.scheduled_messages
           SET status = 'failed',
               last_error = delivery_error
         WHERE id = queued.id;
      ELSE
        INSERT INTO public.messages (
          chat_id,
          sender_id,
          content,
          attachment_url,
          attachment_type,
          attachment_name,
          reply_to
        )
        VALUES (
          queued.chat_id,
          queued.sender_id,
          queued.content,
          queued.attachment_url,
          queued.attachment_type,
          queued.attachment_name,
          queued.reply_to
        )
        RETURNING id INTO inserted_message_id;

        UPDATE public.scheduled_messages
           SET status = 'sent',
               sent_message_id = inserted_message_id,
               last_error = NULL
         WHERE id = queued.id;

        delivered_count := delivered_count + 1;
      END IF;
    EXCEPTION WHEN OTHERS THEN
      UPDATE public.scheduled_messages
         SET status = 'failed',
             last_error = left(SQLERRM, 500)
       WHERE id = queued.id;
    END;
  END LOOP;

  RETURN delivered_count;
END;
$$;

REVOKE ALL ON FUNCTION public.deliver_due_scheduled_messages() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.deliver_due_scheduled_messages() TO service_role;

-- Replace any prior job with the same stable name, then run once per minute.
DO $$
DECLARE
  existing_job_id bigint;
BEGIN
  SELECT jobid
    INTO existing_job_id
    FROM cron.job
   WHERE jobname = 'xgram-deliver-scheduled-messages'
   LIMIT 1;

  IF existing_job_id IS NOT NULL THEN
    PERFORM cron.unschedule(existing_job_id);
  END IF;

  PERFORM cron.schedule(
    'xgram-deliver-scheduled-messages',
    '* * * * *',
    'select public.deliver_due_scheduled_messages();'
  );
END;
$$;

-- =====================================================================
-- Source migration: 20261208091000_secure_quiz_polls.sql
-- =====================================================================
-- Keep quiz answer keys out of the public message payload.
CREATE TABLE IF NOT EXISTS public.poll_answer_keys (
  message_id uuid PRIMARY KEY REFERENCES public.messages(id) ON DELETE CASCADE,
  created_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  correct_option integer NOT NULL CHECK (correct_option >= 0),
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.poll_answer_keys ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, DELETE ON public.poll_answer_keys TO authenticated;
GRANT ALL ON public.poll_answer_keys TO service_role;

CREATE POLICY poll_answer_keys_select_creator
  ON public.poll_answer_keys FOR SELECT TO authenticated
  USING (created_by = auth.uid());

CREATE POLICY poll_answer_keys_insert_creator
  ON public.poll_answer_keys FOR INSERT TO authenticated
  WITH CHECK (
    created_by = auth.uid()
    AND EXISTS (
      SELECT 1
        FROM public.messages m
       WHERE m.id = message_id
         AND m.sender_id = auth.uid()
         AND m.content LIKE '__XGRAM_POLL__:%'
         AND COALESCE(
           (substring(m.content FROM char_length('__XGRAM_POLL__:') + 1)::jsonb ->> 'quiz')::boolean,
           false
         )
         AND correct_option < jsonb_array_length(
           substring(m.content FROM char_length('__XGRAM_POLL__:') + 1)::jsonb -> 'options'
         )
    )
  );

CREATE POLICY poll_answer_keys_delete_creator
  ON public.poll_answer_keys FOR DELETE TO authenticated
  USING (created_by = auth.uid());

CREATE OR REPLACE FUNCTION public.vote_quiz_poll(
  _message_id uuid,
  _option_index integer
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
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

  IF _chat_id IS NULL THEN RAISE EXCEPTION 'poll not found'; END IF;
  IF NOT public.is_chat_member(_chat_id, _uid) THEN RAISE EXCEPTION 'not a chat member'; END IF;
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
$$;

CREATE OR REPLACE FUNCTION public.get_quiz_vote_result(_message_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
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

  IF _chat_id IS NULL OR NOT public.is_chat_member(_chat_id, _uid) THEN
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
$$;

REVOKE ALL ON FUNCTION public.vote_quiz_poll(uuid, integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_quiz_vote_result(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.vote_quiz_poll(uuid, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_quiz_vote_result(uuid) TO authenticated;

-- =====================================================================
-- =====================================================================
-- Source migration: 20261208092000_profile_privacy.sql
-- =====================================================================
-- User-controlled profile privacy. Public profile reads must go through
-- profiles_public so private fields are masked before they reach the browser.

CREATE TABLE IF NOT EXISTS public.profile_privacy_settings (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  show_last_seen boolean NOT NULL DEFAULT true,
  show_profile_photo boolean NOT NULL DEFAULT true,
  show_bio boolean NOT NULL DEFAULT true,
  show_phone boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.profile_privacy_settings ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE ON public.profile_privacy_settings TO authenticated;
GRANT ALL ON public.profile_privacy_settings TO service_role;

CREATE POLICY profile_privacy_select_own
  ON public.profile_privacy_settings FOR SELECT TO authenticated
  USING (user_id = auth.uid());

CREATE POLICY profile_privacy_insert_own
  ON public.profile_privacy_settings FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());

CREATE POLICY profile_privacy_update_own
  ON public.profile_privacy_settings FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

CREATE OR REPLACE VIEW public.profiles_public AS
SELECT
  p.id,
  p.username,
  p.display_name,
  CASE WHEN p.id = auth.uid() OR COALESCE(s.show_profile_photo, true) THEN p.avatar_url ELSE NULL END AS avatar_url,
  CASE WHEN p.id = auth.uid() OR COALESCE(s.show_bio, true) THEN p.bio ELSE NULL END AS bio,
  CASE WHEN p.id = auth.uid() OR COALESCE(s.show_phone, false) THEN p.phone ELSE NULL END AS phone,
  p.is_verified,
  CASE WHEN p.id = auth.uid() OR COALESCE(s.show_last_seen, true) THEN p.last_seen ELSE NULL END AS last_seen,
  p.created_at,
  p.updated_at,
  p.language
FROM public.profiles p
LEFT JOIN public.profile_privacy_settings s ON s.user_id = p.id;

GRANT SELECT ON public.profiles_public TO authenticated;

-- Prevent clients from bypassing the privacy-aware view by reading the raw
-- profiles table. Profile updates and the own-row policies remain available.
REVOKE SELECT ON public.profiles FROM authenticated;


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
     WHERE pubname = 'supabase_realtime'
       AND schemaname = 'public'
       AND tablename = 'profile_privacy_settings'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.profile_privacy_settings;
  END IF;
END;
$$;

NOTIFY pgrst, 'reload schema';

-- =====================================================================
-- Source migration: 20261208093000_user_blocks_and_reports.sql
-- =====================================================================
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

-- =====================================================================
-- Source migration: 20261208110000_message_hidden_for.sql
-- =====================================================================
-- Per-user message hiding ("Delete for me").
-- A hidden message remains available to other chat members; only the requesting
-- user loses it from their own message history.
CREATE TABLE IF NOT EXISTS public.message_hidden_for (
  message_id uuid NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  hidden_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (message_id, user_id)
);

CREATE INDEX IF NOT EXISTS message_hidden_for_user_hidden_idx
  ON public.message_hidden_for (user_id, hidden_at DESC);

ALTER TABLE public.message_hidden_for ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, DELETE ON public.message_hidden_for TO authenticated;
GRANT ALL ON public.message_hidden_for TO service_role;

DROP POLICY IF EXISTS message_hidden_for_select_own ON public.message_hidden_for;
CREATE POLICY message_hidden_for_select_own
  ON public.message_hidden_for
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    AND EXISTS (
      SELECT 1
      FROM public.messages m
      WHERE m.id = message_id
        AND public.can_access_chat(m.chat_id, auth.uid())
    )
  );

DROP POLICY IF EXISTS message_hidden_for_insert_own ON public.message_hidden_for;
CREATE POLICY message_hidden_for_insert_own
  ON public.message_hidden_for
  FOR INSERT TO authenticated
  WITH CHECK (
    user_id = auth.uid()
    AND EXISTS (
      SELECT 1
      FROM public.messages m
      WHERE m.id = message_id
        AND public.can_access_chat(m.chat_id, auth.uid())
    )
  );

DROP POLICY IF EXISTS message_hidden_for_delete_own ON public.message_hidden_for;
CREATE POLICY message_hidden_for_delete_own
  ON public.message_hidden_for
  FOR DELETE TO authenticated
  USING (user_id = auth.uid());



-- =====================================================================
-- Backfill profiles for users who already existed before the auth trigger
-- was installed. Signup metadata is preserved where available.
-- =====================================================================
WITH missing AS (
  SELECT
    u.id,
    COALESCE(
      NULLIF(BTRIM(u.raw_user_meta_data ->> 'username'), ''),
      NULLIF(split_part(COALESCE(u.email, ''), '@', 1), ''),
      'user'
    ) AS raw_username,
    COALESCE(
      NULLIF(BTRIM(u.raw_user_meta_data ->> 'display_name'), ''),
      NULLIF(split_part(COALESCE(u.email, ''), '@', 1), ''),
      'Xgram User'
    ) AS display_name,
    u.created_at
  FROM auth.users AS u
  LEFT JOIN public.profiles AS p ON p.id = u.id
  WHERE p.id IS NULL
),
normalized AS (
  SELECT
    id,
    NULLIF(LEFT(regexp_replace(lower(raw_username), '[^a-z0-9_]', '', 'g'), 17), '') AS base_username,
    display_name,
    row_number() OVER (
      PARTITION BY NULLIF(LEFT(regexp_replace(lower(raw_username), '[^a-z0-9_]', '', 'g'), 17), '')
      ORDER BY created_at, id
    ) AS duplicate_rank
  FROM missing
)
INSERT INTO public.profiles (id, username, display_name)
SELECT
  n.id,
  CASE
    WHEN n.base_username IS NOT NULL
      AND n.duplicate_rank = 1
      AND NOT EXISTS (
        SELECT 1 FROM public.profiles AS existing
        WHERE existing.username = n.base_username
      )
    THEN n.base_username
    ELSE LEFT(COALESCE(n.base_username, 'user'), 17)
      || '_' || LEFT(replace(n.id::text, '-', ''), 6)
  END AS username,
  n.display_name
FROM normalized AS n
ON CONFLICT (id) DO NOTHING;

NOTIFY pgrst, 'reload schema';


COMMIT;
