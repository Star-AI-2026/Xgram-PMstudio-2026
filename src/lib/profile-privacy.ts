/**
 * The public-profile view is introduced by a Supabase migration. During a
 * staged frontend deployment the view may not exist yet; allow a temporary
 * compatibility read in that case only. Once the migration is applied, raw
 * profile SELECT is revoked and this fallback is intentionally not used.
 */
export function isProfilesPublicViewUnavailable(error: { code?: string } | null | undefined) {
  return error?.code === "PGRST205" || error?.code === "42P01";
}
