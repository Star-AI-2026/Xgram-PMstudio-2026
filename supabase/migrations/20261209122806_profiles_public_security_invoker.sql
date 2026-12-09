-- Make the public profile view invoker-secure while retaining field-level privacy.
-- The private helper is not in an exposed API schema; it is only called by the view.
CREATE OR REPLACE FUNCTION xgram_private.profiles_public_rows()
RETURNS TABLE (
  id uuid,
  username text,
  display_name text,
  avatar_url text,
  bio text,
  phone text,
  is_verified boolean,
  last_seen timestamptz,
  created_at timestamptz,
  updated_at timestamptz,
  language text,
  phone_country text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT
    p.id,
    p.username,
    p.display_name,
    CASE
      WHEN p.id = auth.uid() OR COALESCE(s.show_profile_photo, true)
      THEN p.avatar_url ELSE NULL::text
    END AS avatar_url,
    CASE
      WHEN p.id = auth.uid() OR COALESCE(s.show_bio, true)
      THEN p.bio ELSE NULL::text
    END AS bio,
    CASE
      WHEN p.id = auth.uid() OR COALESCE(s.show_phone, false)
      THEN p.phone ELSE NULL::text
    END AS phone,
    p.is_verified,
    CASE
      WHEN p.id = auth.uid() OR COALESCE(s.show_last_seen, true)
      THEN p.last_seen ELSE NULL::timestamptz
    END AS last_seen,
    p.created_at,
    p.updated_at,
    p.language,
    CASE
      WHEN p.id = auth.uid() OR COALESCE(s.show_phone, false)
      THEN p.phone_country ELSE NULL::text
    END AS phone_country
  FROM public.profiles AS p
  LEFT JOIN public.profile_privacy_settings AS s ON s.user_id = p.id;
$function$;

REVOKE ALL ON FUNCTION xgram_private.profiles_public_rows() FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA xgram_private TO authenticated;
GRANT EXECUTE ON FUNCTION xgram_private.profiles_public_rows() TO authenticated;

CREATE OR REPLACE VIEW public.profiles_public
WITH (security_invoker = true)
AS
SELECT *
FROM xgram_private.profiles_public_rows();

GRANT SELECT ON public.profiles_public TO authenticated;

NOTIFY pgrst, 'reload schema';
