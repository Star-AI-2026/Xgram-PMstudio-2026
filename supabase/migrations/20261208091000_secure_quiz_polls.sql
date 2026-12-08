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
