-- Prerequisites for scheduled-message policies and functions.
-- The full user-blocking migration runs later (20261208093000), but scheduled
-- messages already need the access helper and the referenced table.
CREATE TABLE IF NOT EXISTS public.user_blocks (
  blocker_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  blocked_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (blocker_id, blocked_id),
  CONSTRAINT user_blocks_no_self CHECK (blocker_id <> blocked_id)
);

ALTER TABLE public.user_blocks ENABLE ROW LEVEL SECURITY;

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
