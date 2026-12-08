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
