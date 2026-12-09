-- Required phone number at signup and privacy-preserving mutual phonebook matching.
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS phone_country text;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1
      FROM public.profiles
     WHERE phone IS NOT NULL AND phone <> ''
     GROUP BY phone
    HAVING count(*) > 1
  ) THEN
    RAISE EXCEPTION 'Duplicate profile phone numbers exist. Resolve them before applying the Xgram phone registration migration.';
  END IF;
END;
$$;

CREATE UNIQUE INDEX IF NOT EXISTS profiles_phone_e164_unique_idx
  ON public.profiles (phone)
  WHERE phone IS NOT NULL AND phone <> '';

-- Country code is not private by itself; the phone remains privacy-masked.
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
  p.language,
  CASE WHEN p.id = auth.uid() OR COALESCE(s.show_phone, false) THEN p.phone_country ELSE NULL END AS phone_country
FROM public.profiles p
LEFT JOIN public.profile_privacy_settings s ON s.user_id = p.id;

GRANT SELECT ON public.profiles_public TO authenticated;

-- Keep the raw profiles table restricted. The client needs to filter its own
-- profile row for UPDATE, but does not need read access to anyone else's data.
REVOKE SELECT ON TABLE public.profiles FROM authenticated;
GRANT SELECT (id) ON TABLE public.profiles TO authenticated;

DROP POLICY IF EXISTS profiles_select_authenticated ON public.profiles;
DROP POLICY IF EXISTS profiles_select_own_id ON public.profiles;
CREATE POLICY profiles_select_own_id
  ON public.profiles
  FOR SELECT
  TO authenticated
  USING ((select auth.uid()) = id);

-- New account creation is rejected unless a valid E.164 phone and ISO-3166-1
-- alpha-2 country code are included in Supabase Auth user metadata.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  base_username text;
  signup_phone text;
  signup_country text;
BEGIN
  signup_phone := NULLIF(BTRIM(NEW.raw_user_meta_data->>'phone'), '');
  signup_country := UPPER(NULLIF(BTRIM(NEW.raw_user_meta_data->>'phone_country'), ''));

  IF signup_phone IS NULL OR signup_phone !~ '^\+[1-9][0-9]{6,14}$' THEN
    RAISE EXCEPTION 'A valid phone number with country code is required to create an Xgram account.';
  END IF;

  IF signup_country IS NULL OR signup_country !~ '^[A-Z]{2}$' THEN
    RAISE EXCEPTION 'Choose a valid country before creating your Xgram account.';
  END IF;

  IF EXISTS (SELECT 1 FROM public.profiles p WHERE p.phone = signup_phone) THEN
    RAISE EXCEPTION 'This phone number is already connected to an Xgram account.';
  END IF;

  base_username := COALESCE(NEW.raw_user_meta_data->>'username', split_part(NEW.email, '@', 1));
  base_username := regexp_replace(lower(base_username), '[^a-z0-9_]', '', 'g');
  IF base_username = '' OR base_username IS NULL THEN base_username := 'user'; END IF;
  IF EXISTS (SELECT 1 FROM public.profiles WHERE username = base_username) THEN
    base_username := base_username || substr(replace(NEW.id::text, '-', ''), 1, 5);
  END IF;

  INSERT INTO public.profiles (id, username, display_name, phone, phone_country)
  VALUES (
    NEW.id,
    base_username,
    COALESCE(NEW.raw_user_meta_data->>'display_name', base_username),
    signup_phone,
    signup_country
  );
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;

-- The phonebook is stored as keyed HMAC fingerprints, never as raw phone numbers.
-- The HMAC key is generated once and stays inside a non-exposed schema.
CREATE SCHEMA IF NOT EXISTS xgram_private;
REVOKE ALL ON SCHEMA xgram_private FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS xgram_private.contact_hash_key (
  id smallint PRIMARY KEY CHECK (id = 1),
  secret bytea NOT NULL
);

INSERT INTO xgram_private.contact_hash_key (id, secret)
VALUES (1, extensions.gen_random_bytes(32))
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS xgram_private.contact_number_hashes (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  phone_hash text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, phone_hash)
);

REVOKE ALL ON TABLE xgram_private.contact_hash_key FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE xgram_private.contact_number_hashes FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.sync_device_contacts(_phone_numbers text[])
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller_id uuid := auth.uid();
  hmac_key bytea;
  saved_count integer := 0;
BEGIN
  IF caller_id IS NULL THEN
    RAISE EXCEPTION 'You must be signed in to sync contacts.';
  END IF;

  IF COALESCE(cardinality(_phone_numbers), 0) > 10000 THEN
    RAISE EXCEPTION 'The phonebook sync is limited to 10,000 numbers at a time.';
  END IF;

  SELECT secret INTO hmac_key
    FROM xgram_private.contact_hash_key
   WHERE id = 1;

  IF hmac_key IS NULL THEN
    RAISE EXCEPTION 'Contact matching is not configured.';
  END IF;

  DELETE FROM xgram_private.contact_number_hashes
   WHERE user_id = caller_id;

  INSERT INTO xgram_private.contact_number_hashes (user_id, phone_hash)
  SELECT caller_id,
         encode(extensions.hmac(convert_to(phone_number, 'UTF8'), hmac_key, 'sha256'), 'hex')
    FROM (
      SELECT DISTINCT BTRIM(number_value) AS phone_number
        FROM unnest(COALESCE(_phone_numbers, ARRAY[]::text[])) AS number_value
    ) AS normalized
   WHERE phone_number ~ '^\+[1-9][0-9]{6,14}$'
  ON CONFLICT DO NOTHING;

  GET DIAGNOSTICS saved_count = ROW_COUNT;
  RETURN saved_count;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_mutual_contacts()
RETURNS TABLE (
  id uuid,
  username text,
  display_name text,
  avatar_url text,
  is_verified boolean,
  last_seen timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller_id uuid := auth.uid();
  caller_phone text;
  caller_phone_hash text;
  hmac_key bytea;
BEGIN
  IF caller_id IS NULL THEN
    RAISE EXCEPTION 'You must be signed in to view mutual contacts.';
  END IF;

  SELECT p.phone INTO caller_phone
    FROM public.profiles p
   WHERE p.id = caller_id;

  IF caller_phone IS NULL OR caller_phone !~ '^\+[1-9][0-9]{6,14}$' THEN
    RETURN;
  END IF;

  SELECT secret INTO hmac_key
    FROM xgram_private.contact_hash_key
   WHERE id = 1;

  IF hmac_key IS NULL THEN
    RAISE EXCEPTION 'Contact matching is not configured.';
  END IF;

  caller_phone_hash := encode(
    extensions.hmac(convert_to(caller_phone, 'UTF8'), hmac_key, 'sha256'),
    'hex'
  );

  RETURN QUERY
  SELECT p.id, public_profile.username, public_profile.display_name,
         public_profile.avatar_url, public_profile.is_verified, public_profile.last_seen
    FROM xgram_private.contact_number_hashes mine
    JOIN public.profiles p
      ON p.id <> caller_id
     AND p.phone IS NOT NULL
     AND encode(extensions.hmac(convert_to(p.phone, 'UTF8'), hmac_key, 'sha256'), 'hex') = mine.phone_hash
    JOIN public.profiles_public public_profile ON public_profile.id = p.id
   WHERE mine.user_id = caller_id
     AND EXISTS (
       SELECT 1
         FROM xgram_private.contact_number_hashes theirs
        WHERE theirs.user_id = p.id
          AND theirs.phone_hash = caller_phone_hash
     )
     AND NOT EXISTS (
       SELECT 1
         FROM public.user_blocks b
        WHERE (b.blocker_id = caller_id AND b.blocked_id = p.id)
           OR (b.blocker_id = p.id AND b.blocked_id = caller_id)
     )
   ORDER BY public_profile.display_name;
END;
$$;

REVOKE ALL ON FUNCTION public.sync_device_contacts(text[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_mutual_contacts() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_device_contacts(text[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_mutual_contacts() TO authenticated;

NOTIFY pgrst, 'reload schema';
