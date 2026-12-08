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
