import { useEffect, useState } from "react";
import { createFileRoute, Link, useNavigate } from "@tanstack/react-router";
import { ArrowLeft, Bell, Check, Globe, Loader2, LogOut, Monitor, Moon, ShieldCheck, Sparkles, Sun, User } from "lucide-react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Label } from "@/components/ui/label";
import { Switch } from "@/components/ui/switch";
import { UserAvatar } from "@/components/UserAvatar";
import { useAuth } from "@/lib/auth";
import { supabase } from "@/integrations/supabase/client";
import { LANGUAGES, useI18n, type Language } from "@/lib/i18n";
import { useTheme, type ThemeMode } from "@/lib/theme";
import { cn } from "@/lib/utils";
import { isSupabaseRelationUnavailable } from "@/lib/profile-privacy";

export const Route = createFileRoute("/_authenticated/settings")({
  head: () => ({
    meta: [
      { title: "Settings — Xgram" },
      { name: "description", content: "Manage your Xgram appearance, notifications, language and account." },
      { property: "og:title", content: "Settings — Xgram" },
      { property: "og:description", content: "Manage appearance, notifications, language and account." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: SettingsPage,
});

type PrivacyField = "show_last_seen" | "show_profile_photo" | "show_bio" | "show_phone";
type PrivacyPreferences = Record<PrivacyField, boolean>;

const DEFAULT_PRIVACY: PrivacyPreferences = {
  show_last_seen: true,
  show_profile_photo: true,
  show_bio: true,
  show_phone: false,
};

const PRIVACY_OPTIONS: { key: PrivacyField; label: string; description: string }[] = [
  { key: "show_last_seen", label: "Last seen and online status", description: "Let other users see when you were last active." },
  { key: "show_profile_photo", label: "Profile photo", description: "Show your profile picture to other users." },
  { key: "show_bio", label: "Bio", description: "Show your profile biography to other users." },
  { key: "show_phone", label: "Phone number", description: "Show your phone number on your public profile." },
];

const THEMES: { value: ThemeMode; key: "settings.light" | "settings.dark" | "settings.system"; icon: typeof Sun }[] = [
  { value: "light", key: "settings.light", icon: Sun },
  { value: "dark", key: "settings.dark", icon: Moon },
  { value: "system", key: "settings.system", icon: Monitor },
];

function SettingsPage() {
  const { profile, user, signOut } = useAuth();
  const { theme, setTheme, glassEnabled, setGlassEnabled, powerSaving, setPowerSaving } = useTheme();
  const { t, language, setLanguage } = useI18n();
  const navigate = useNavigate();
  const [notifications, setNotifications] = useState(
    typeof Notification !== "undefined" && Notification.permission === "granted",
  );
  const [sounds, setSounds] = useState(true);
  const [privacy, setPrivacy] = useState<PrivacyPreferences>(DEFAULT_PRIVACY);
  const [privacyLoading, setPrivacyLoading] = useState(true);
  const [privacySaving, setPrivacySaving] = useState(false);
  const [blockedUsers, setBlockedUsers] = useState<Array<{ id: string; display_name: string; username: string; avatar_url: string | null }>>([]);
  const [blockedLoading, setBlockedLoading] = useState(false);
  const [unblockingId, setUnblockingId] = useState<string | null>(null);

  useEffect(() => {
    if (!user) {
      setBlockedUsers([]);
      return;
    }
    let active = true;
    setBlockedLoading(true);
    void (async () => {
      const { data: blocks, error: blockError } = await supabase
        .from("user_blocks")
        .select("blocked_id")
        .eq("blocker_id", user.id)
        .order("created_at", { ascending: false });
      if (blockError && !isSupabaseRelationUnavailable(blockError)) throw blockError;
      const ids = (blocks ?? []).map((item) => item.blocked_id);
      if (!ids.length) {
        if (active) setBlockedUsers([]);
        return;
      }
      const publicResult = await supabase
        .from("profiles_public")
        .select("id,display_name,username,avatar_url")
        .in("id", ids);
      let profileData = publicResult.data;
      if (publicResult.error) {
        if (!isSupabaseRelationUnavailable(publicResult.error)) throw publicResult.error;
        const compatibilityResult = await supabase
          .from("profiles")
          .select("id,display_name,username,avatar_url")
          .in("id", ids);
        if (compatibilityResult.error) throw compatibilityResult.error;
        profileData = compatibilityResult.data;
      }
      if (active) {
        const profileMap = new Map((profileData ?? []).map((profile) => [profile.id, profile]));
        setBlockedUsers(ids.flatMap((id) => {
          const profile = profileMap.get(id);
          return profile ? [{ id, display_name: profile.display_name, username: profile.username, avatar_url: profile.avatar_url }] : [];
        }));
      }
    })().catch((error) => {
      if (active) toast.error("Could not load blocked users", { description: error instanceof Error ? error.message : "Unknown error" });
    }).finally(() => {
      if (active) setBlockedLoading(false);
    });
    return () => { active = false; };
  }, [user?.id]);

  const unblockUser = async (targetId: string) => {
    if (!user || unblockingId) return;
    setUnblockingId(targetId);
    const { error } = await supabase
      .from("user_blocks")
      .delete()
      .eq("blocker_id", user.id)
      .eq("blocked_id", targetId);
    setUnblockingId(null);
    if (error) {
      toast.error("Could not unblock user", { description: error.message });
      return;
    }
    setBlockedUsers((current) => current.filter((person) => person.id !== targetId));
    toast.success("User unblocked");
  };

  useEffect(() => {
    if (!user) {
      setPrivacyLoading(false);
      return;
    }
    let active = true;
    setPrivacyLoading(true);
    void supabase
      .from("profile_privacy_settings")
      .select("show_last_seen,show_profile_photo,show_bio,show_phone")
      .eq("user_id", user.id)
      .maybeSingle()
      .then(({ data, error }) => {
        if (!active) return;
        if (error && !isSupabaseRelationUnavailable(error)) {
          toast.error("Could not load privacy settings", { description: error.message });
        } else if (data) {
          setPrivacy({
            show_last_seen: data.show_last_seen,
            show_profile_photo: data.show_profile_photo,
            show_bio: data.show_bio,
            show_phone: data.show_phone,
          });
        }
        setPrivacyLoading(false);
      });
    return () => { active = false; };
  }, [user?.id]);

  const updatePrivacy = async (key: PrivacyField, value: boolean) => {
    if (!user || privacySaving) return;
    const previous = privacy;
    const next = { ...privacy, [key]: value };
    setPrivacy(next);
    setPrivacySaving(true);
    const { error } = await supabase.from("profile_privacy_settings").upsert(
      { user_id: user.id, ...next },
      { onConflict: "user_id" },
    );
    setPrivacySaving(false);
    if (error) {
      setPrivacy(previous);
      toast.error("Privacy setting could not be saved", { description: error.message });
      return;
    }
    toast.success("Privacy settings saved");
  };

  const currentLabel = LANGUAGES.find((entry) => entry.code === language)?.label ?? "English";

  const pickLanguage = (next: Language) => {
    if (next === language) return;
    setLanguage(next);
    toast.success(next === "fa" ? "زبان با موفقیت تغییر کرد" : "Language changed successfully");
  };

  const toggleNotifications = async (next: boolean) => {
    if (!next) {
      setNotifications(false);
      return;
    }
    if (typeof Notification === "undefined") {
      toast.error("Notifications aren't supported in this browser");
      return;
    }
    const permission = await Notification.requestPermission();
    setNotifications(permission === "granted");
    if (permission !== "granted") toast.error("Notification permission was declined");
  };

  return (
    <main className="mx-auto flex h-[100dvh] w-full max-w-xl flex-col">
      <header className="flex items-center gap-2 border-b border-border px-3 py-3">
        <Button asChild size="icon" variant="ghost" className="size-9" aria-label={t("chat.backToChats")}>
          <Link to="/chats">
            <ArrowLeft className="size-5 rtl:rotate-180" />
          </Link>
        </Button>
        <h1 className="font-display text-lg font-semibold">{t("settings.title")}</h1>
      </header>

      <div className="scroll-slim min-h-0 flex-1 space-y-6 overflow-y-auto p-5">
        <Link to="/profile" className="flex items-center gap-3 rounded-2xl border border-border p-4 hover:bg-accent/60">
          <UserAvatar name={profile?.display_name ?? "You"} src={profile?.avatar_url} className="size-14" />
          <div className="min-w-0 flex-1">
            <p className="truncate text-sm font-semibold">{profile?.display_name ?? t("common.profile")}</p>
            <p className="truncate text-xs text-muted-foreground">
              @{profile?.username ?? "username"} · {user?.email}
            </p>
          </div>
          <User className="size-4 text-muted-foreground" />
        </Link>

        <section className="space-y-3">
          <h2 className="flex items-center gap-2 text-xs font-semibold tracking-wide text-muted-foreground uppercase">
            <Globe className="size-3.5" /> {t("common.languages")}
          </h2>
          <p className="text-xs text-muted-foreground">
            {t("settings.currentLanguage")}: <span className="font-medium text-foreground">{currentLabel}</span>
          </p>
          <div className="overflow-hidden rounded-2xl border border-border">
            {LANGUAGES.map((entry, index) => (
              <button
                key={entry.code}
                type="button"
                onClick={() => pickLanguage(entry.code)}
                className={cn(
                  "flex w-full items-center gap-3 p-4 text-start text-sm transition-colors hover:bg-accent",
                  index > 0 && "border-t border-border",
                  language === entry.code && "bg-primary/10",
                )}
              >
                <span className="text-lg">{entry.flag}</span>
                <span className="flex-1 font-medium">{entry.label}</span>
                {language === entry.code ? <Check className="size-4 text-primary" /> : null}
              </button>
            ))}
          </div>
        </section>

        <section className="space-y-3">
          <h2 className="text-xs font-semibold tracking-wide text-muted-foreground uppercase">
            {t("settings.appearance")}
          </h2>
          <div className="grid grid-cols-3 gap-2">
            {THEMES.map((entry) => (
              <button
                key={entry.value}
                type="button"
                onClick={() => setTheme(entry.value)}
                className={cn(
                  "flex flex-col items-center gap-2 rounded-2xl border p-4 text-xs font-medium transition-colors",
                  theme === entry.value
                    ? "border-primary bg-primary/10 text-foreground"
                    : "border-border text-muted-foreground hover:bg-accent",
                )}
              >
                <entry.icon className="size-5" />
                {t(entry.key)}
              </button>
            ))}
          </div>
        </section>

        <section className="space-y-3">
          <div>
            <h2 className="text-xs font-semibold tracking-wide text-muted-foreground uppercase">Power Saving</h2>
            <p className="mt-1 text-xs text-muted-foreground">Reduce visual effects and background activity to save battery. This setting is stored on this device.</p>
          </div>
          <div className="flex items-center justify-between gap-4 rounded-2xl border border-border p-4">
            <div className="min-w-0">
              <Label htmlFor="power-saving" className="text-sm font-semibold">Power Saving Mode</Label>
              <p className="mt-1 text-xs text-muted-foreground">{powerSaving ? "On — Liquid Glass is disabled" : "Off"}</p>
            </div>
            <Switch id="power-saving" checked={powerSaving} onCheckedChange={setPowerSaving} />
          </div>
        </section>

        <section className="space-y-3">
          <div>
            <h2 className="flex items-center gap-2 text-xs font-semibold tracking-wide text-muted-foreground uppercase">
              <Sparkles className="size-3.5" /> {t("settings.liquidGlass")}
            </h2>
            <p className="mt-1 text-xs text-muted-foreground">{t("settings.liquidGlassHint")}</p>
          </div>
          <div className="xgram-setting-glass-row flex items-center gap-4 rounded-2xl border border-border p-4">
            <div className="flex size-11 shrink-0 items-center justify-center rounded-2xl bg-primary/10 text-primary">
              <Sparkles className="size-5" />
            </div>
            <div className="min-w-0 flex-1">
              <Label htmlFor="liquid-glass" className="text-sm font-semibold">
                {t("settings.enableLiquidGlass")}
              </Label>
              <p className="mt-1 text-xs leading-relaxed text-muted-foreground">
                {t("settings.enableLiquidGlassHint")}
              </p>
            </div>
            <Switch
              id="liquid-glass"
              checked={glassEnabled && !powerSaving}
              disabled={powerSaving}
              onCheckedChange={setGlassEnabled}
              aria-label={t("settings.enableLiquidGlass")}
            />
          </div>
        </section>

        <section className="space-y-3">
          <div>
            <h2 className="text-xs font-semibold tracking-wide text-muted-foreground uppercase">Privacy</h2>
            <p className="mt-1 text-xs text-muted-foreground">These settings are enforced when other users load your public profile.</p>
          </div>
          <div className="overflow-hidden rounded-2xl border border-border">
            {PRIVACY_OPTIONS.map((option, index) => (
              <div key={option.key} className={cn("flex items-center justify-between gap-4 p-4", index > 0 && "border-t border-border")}>
                <div className="min-w-0">
                  <Label htmlFor={`privacy-${option.key}`} className="text-sm">{option.label}</Label>
                  <p className="mt-1 text-xs text-muted-foreground">{option.description}</p>
                </div>
                <Switch
                  id={`privacy-${option.key}`}
                  checked={privacy[option.key]}
                  disabled={privacyLoading || privacySaving}
                  onCheckedChange={(checked) => void updatePrivacy(option.key, checked)}
                />
              </div>
            ))}
          </div>
        </section>

        <section className="space-y-3">
          <div className="flex items-center justify-between gap-3">
            <div>
              <h2 className="text-xs font-semibold tracking-wide text-muted-foreground uppercase">Blocked users</h2>
              <p className="mt-1 text-xs text-muted-foreground">People you block cannot message you in private chats.</p>
            </div>
            <span className="text-xs tabular-nums text-muted-foreground">{blockedUsers.length}</span>
          </div>
          <div className="overflow-hidden rounded-2xl border border-border">
            {blockedLoading ? (
              <div className="flex items-center justify-center gap-2 p-6 text-sm text-muted-foreground"><Loader2 className="size-4 animate-spin" />Loading blocked users…</div>
            ) : blockedUsers.length ? (
              blockedUsers.map((person, index) => (
                <div key={person.id} className={cn("flex items-center gap-3 p-3", index > 0 && "border-t border-border")}>
                  <UserAvatar name={person.display_name} src={person.avatar_url} className="size-9" />
                  <div className="min-w-0 flex-1">
                    <p className="truncate text-sm font-medium">{person.display_name}</p>
                    <p className="truncate text-xs text-muted-foreground">@{person.username}</p>
                  </div>
                  <Button size="sm" variant="outline" disabled={unblockingId === person.id} onClick={() => void unblockUser(person.id)}>
                    {unblockingId === person.id ? <Loader2 className="size-4 animate-spin" /> : <ShieldCheck className="size-4" />}
                    Unblock
                  </Button>
                </div>
              ))
            ) : (
              <p className="p-5 text-center text-sm text-muted-foreground">You have not blocked anyone.</p>
            )}
          </div>
        </section>

        <section className="space-y-3">
          <h2 className="text-xs font-semibold tracking-wide text-muted-foreground uppercase">
            {t("settings.notifications")}
          </h2>
          <div className="space-y-1 rounded-2xl border border-border">
            <div className="flex items-center justify-between gap-4 p-4">
              <div>
                <Label htmlFor="push" className="text-sm">
                  {t("settings.desktopNotifications")}
                </Label>
                <p className="text-xs text-muted-foreground">{t("settings.desktopNotificationsHint")}</p>
              </div>
              <Switch id="push" checked={notifications} onCheckedChange={(v) => void toggleNotifications(v)} />
            </div>
            <div className="flex items-center justify-between gap-4 border-t border-border p-4">
              <div>
                <Label htmlFor="sounds" className="text-sm">
                  {t("settings.sounds")}
                </Label>
                <p className="text-xs text-muted-foreground">{t("settings.soundsHint")}</p>
              </div>
              <Switch id="sounds" checked={sounds} onCheckedChange={setSounds} />
            </div>
          </div>
          <p className="flex items-center gap-2 text-xs text-muted-foreground">
            <Bell className="size-3.5" /> {t("settings.deviceNote")}
          </p>
        </section>

        <Button
          variant="destructive"
          className="w-full"
          onClick={async () => {
            await signOut();
            void navigate({ to: "/auth", replace: true });
          }}
        >
          <LogOut className="size-4" /> {t("common.signOut")}
        </Button>
      </div>
    </main>
  );
}
