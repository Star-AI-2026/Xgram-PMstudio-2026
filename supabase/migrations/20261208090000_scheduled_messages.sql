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
