import { useEffect, useRef, useState } from "react";
import { Capacitor, registerPlugin } from "@capacitor/core";
import { createFileRoute, Link, useNavigate } from "@tanstack/react-router";
import { ArrowLeft, BadgeCheck, ContactRound, Flag, Loader2, MessageSquarePlus, RefreshCw, Search, ShieldBan, ShieldCheck } from "lucide-react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { supabase } from "@/integrations/supabase/client";
import { UserAvatar } from "@/components/UserAvatar";
import { useAuth } from "@/lib/auth";
import { getOrCreateDirectChat } from "@/lib/xgram";
import { searchProfiles, type ContactSearchResult } from "@/lib/contact-search";
import { useI18n } from "@/lib/i18n";
import { usePresence } from "@/lib/presence";
import { isSupabaseRelationUnavailable } from "@/lib/profile-privacy";
import { normalizePhoneToE164 } from "@/lib/countries";

export const Route = createFileRoute("/_authenticated/contacts")({
  head: () => ({
    meta: [
      { title: "Contacts — Xgram" },
      { name: "description", content: "Find people on Xgram and start a private conversation instantly." },
      { property: "og:title", content: "Contacts — Xgram" },
      { property: "og:description", content: "Find people on Xgram and start a private conversation." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: ContactsPage,
});

type NativePhoneContact = {
  displayName?: string;
  phoneNumbers?: Array<{ value?: string }>;
};

type XgramContactsBridge = {
  getPhoneContacts: () => Promise<{ contacts: NativePhoneContact[] }>;
};

const XgramContacts = registerPlugin<XgramContactsBridge>("XgramContacts");

function ContactsPage() {
  const { user, profile } = useAuth();
  const navigate = useNavigate();
  const { t } = useI18n();
  const { isUserOnline } = usePresence();
  type ContactResult = ContactSearchResult;
  const [people, setPeople] = useState<ContactResult[]>([]);
  const [query, setQuery] = useState("");
  const [searched, setSearched] = useState(false);
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(false);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [blockedIds, setBlockedIds] = useState<Set<string>>(new Set());
  const [reportTarget, setReportTarget] = useState<ContactResult | null>(null);
  const [reportReason, setReportReason] = useState<"spam" | "harassment" | "impersonation" | "inappropriate" | "other">("spam");
  const [reportDetails, setReportDetails] = useState("");
  const [reportBusy, setReportBusy] = useState(false);
  const [mutualContacts, setMutualContacts] = useState<ContactResult[]>([]);
  const [mutualLoading, setMutualLoading] = useState(true);
  const [mutualError, setMutualError] = useState("");
  const [syncingPhonebook, setSyncingPhonebook] = useState(false);
  const requestId = useRef(0);
  const searchedQuery = useRef("");

  useEffect(() => {
    let active = true;
    if (!user) {
      setMutualContacts([]);
      setMutualLoading(false);
      return;
    }
    setMutualLoading(true);
    setMutualError("");
    void supabase.rpc("get_mutual_contacts").then(({ data, error: resultError }) => {
      if (!active) return;
      if (resultError) {
        setMutualError("Contact matching is not set up yet. Apply the Xgram phone/contact database migration.");
        setMutualContacts([]);
      } else {
        setMutualContacts((data ?? []) as ContactResult[]);
      }
    }).finally(() => {
      if (active) setMutualLoading(false);
    });
    return () => { active = false; };
  }, [user?.id]);

  const syncPhonebook = async () => {
    if (!user || syncingPhonebook) return;
    if (Capacitor.getPlatform() !== "android") {
      toast.info("Phone contact sync is available in the Xgram Android app.");
      return;
    }
    if (!profile?.phone) {
      toast.error("Add your phone number to your Xgram profile before syncing contacts.");
      void navigate({ to: "/profile" });
      return;
    }

    setSyncingPhonebook(true);
    setMutualError("");
    try {
      // The Android bridge requests READ_CONTACTS at runtime. Only normalized
      // phone numbers are sent for matching; names and raw contact records stay local.
      const result = await XgramContacts.getPhoneContacts();
      const country = profile.phone_country || "IR";
      const phoneNumbers = Array.from(new Set(
        result.contacts
          .flatMap((contact) => (contact.phoneNumbers ?? []).map((field) =>
            normalizePhoneToE164(field.value ?? "", country),
          ))
          .filter((phone): phone is string => Boolean(phone)),
      )).slice(0, 10000);

      if (!phoneNumbers.length) {
        const { error: clearError } = await supabase.rpc("sync_device_contacts", { _phone_numbers: [] });
        if (clearError) throw clearError;
        setMutualContacts([]);
        toast.info("No phone numbers were found in your device contacts.");
        return;
      }

      const { error: syncError } = await supabase.rpc("sync_device_contacts", {
        _phone_numbers: phoneNumbers,
      });
      if (syncError) throw syncError;

      const { data, error: matchError } = await supabase.rpc("get_mutual_contacts");
      if (matchError) throw matchError;
      const matched = (data ?? []) as ContactResult[];
      setMutualContacts(matched);
      toast.success(`Checked ${phoneNumbers.length} saved numbers. ${matched.length} mutual Xgram contacts found.`);
    } catch (syncFailure) {
      const message = syncFailure instanceof Error ? syncFailure.message : "Could not read or sync device contacts.";
      toast.error("Phone contacts could not be synchronized", { description: message });
    } finally {
      setSyncingPhonebook(false);
    }
  };

  const search = async () => {
    const term = query.trim();
    const current = ++requestId.current;
    searchedQuery.current = "";
    setPeople([]);
    setSearched(false);
    setLoading(false);
    const usernameValid = /^@[\p{L}\p{N}_]{3,32}$/u.test(term);
    const nameValid = !term.startsWith("@") && term.length >= 3 && term.length <= 100 && !term.includes("@");
    if (!usernameValid && !nameValid) {
      setError(term.includes("@") ? t("contacts.emailUnavailable") : t("contacts.invalid"));
      return;
    }
    searchedQuery.current = term;
    setError("");
    setSearched(true);
    setLoading(true);
    try {
      const data = await searchProfiles(term, user?.id ?? "");
      if (current !== requestId.current) return;
      setPeople(data);
      if (user && data.length) {
        const { data: blocks, error: blockError } = await supabase
          .from("user_blocks")
          .select("blocked_id")
          .eq("blocker_id", user.id)
          .in("blocked_id", data.map((person) => person.id));
        if (blockError && !isSupabaseRelationUnavailable(blockError)) throw blockError;
        if (current !== requestId.current) return;
        setBlockedIds(new Set((blocks ?? []).map((item) => item.blocked_id)));
      } else {
        setBlockedIds(new Set());
      }
    } catch {
      if (current === requestId.current) setError(t("contacts.searchError"));
    } finally {
      if (current === requestId.current) setLoading(false);
    }
  };

  useEffect(() => {
    const resync = (event: Event) => {
      const term = searchedQuery.current;
      if (!term) return;
      const current = ++requestId.current;
      const task = searchProfiles(term, user?.id ?? "").then((data) => {
        if (current !== requestId.current) return;
        setPeople(data);
      });
      (event as CustomEvent<{ waitUntil?: (task: Promise<unknown>) => void }>).detail?.waitUntil?.(task);
    };
    window.addEventListener("xgram:resync", resync);
    return () => window.removeEventListener("xgram:resync", resync);
  }, [user?.id]);

  const toggleBlock = async (person: ContactResult) => {
    if (!user || busyId) return;
    setBusyId(person.id);
    const isBlocked = blockedIds.has(person.id);
    const result = isBlocked
      ? await supabase.from("user_blocks").delete().eq("blocker_id", user.id).eq("blocked_id", person.id)
      : await supabase.from("user_blocks").insert({ blocker_id: user.id, blocked_id: person.id });
    setBusyId(null);
    if (result.error) {
      toast.error(isBlocked ? "Could not unblock this user" : "Could not block this user", {
        description: result.error.message,
      });
      return;
    }
    setBlockedIds((previous) => {
      const next = new Set(previous);
      if (isBlocked) next.delete(person.id);
      else next.add(person.id);
      return next;
    });
    toast.success(isBlocked ? "User unblocked" : "User blocked");
  };

  const submitReport = async () => {
    if (!user || !reportTarget || reportBusy) return;
    setReportBusy(true);
    const { error } = await supabase.from("user_reports").insert({
      reporter_id: user.id,
      reported_user_id: reportTarget.id,
      reason: reportReason,
      details: reportDetails.trim() || null,
    });
    setReportBusy(false);
    if (error) {
      toast.error("Report could not be submitted", { description: error.message });
      return;
    }
    toast.success("Report submitted for review");
    setReportTarget(null);
    setReportDetails("");
    setReportReason("spam");
  };

  const openChat = async (person: ContactResult) => {
    if (!user) return;
    setBusyId(person.id);
    try {
      const chatId = await getOrCreateDirectChat(user.id, person.id);
      void navigate({ to: "/chats/$chatId", params: { chatId } });
    } catch (error) {
      toast.error("Could not open chat", { description: (error as Error).message });
    } finally {
      setBusyId(null);
    }
  };

  return (
    <main className="mx-auto flex h-[100dvh] w-full max-w-2xl flex-col">
      <header className="flex items-center gap-2 border-b border-border px-3 py-3">
        <Button asChild size="icon" variant="ghost" className="size-9" aria-label={t("common.back")}>
          <Link to="/chats">
            <ArrowLeft className="size-5" />
          </Link>
        </Button>
        <h1 className="font-display text-lg font-semibold">{t("contacts.title")}</h1>
      </header>

      <form className="flex gap-2 p-3" onSubmit={(event) => { event.preventDefault(); void search(); }}>
        <div className="relative min-w-0 flex-1">
          <Search className="absolute top-1/2 left-3 size-4 -translate-y-1/2 text-muted-foreground" />
          <Input
            value={query}
            onChange={(event) => {
              requestId.current++;
              searchedQuery.current = "";
              setQuery(event.target.value);
              setPeople([]);
              setSearched(false);
              setError("");
              setLoading(false);
            }}
            placeholder={t("contacts.searchPlaceholder")}
            aria-label={t("contacts.searchPlaceholder")}
            aria-invalid={Boolean(error)}
            className="pl-9"
          />
        </div>
        <Button type="submit" disabled={loading || !query.trim()}>
          <Search className="size-4" /> {t("common.search")}
        </Button>
      </form>
      {error && <p role="alert" className="px-4 pb-2 text-sm text-destructive">{error}</p>}

      <div className="scroll-slim min-h-0 flex-1 overflow-y-auto px-2 pb-6">
        <section className="rounded-2xl border border-border bg-card/60 p-3">
          <div className="flex flex-wrap items-center justify-between gap-3">
            <div className="flex min-w-0 items-center gap-2">
              <ContactRound className="size-5 text-primary" />
              <div>
                <h2 className="text-sm font-semibold">Mutual phone contacts ({mutualContacts.length})</h2>
                <p className="text-xs text-muted-foreground">Both of you must have each other saved and sync contacts in Xgram.</p>
              </div>
            </div>
            <Button type="button" size="sm" variant="secondary" onClick={() => void syncPhonebook()} disabled={syncingPhonebook}>
              {syncingPhonebook ? <Loader2 className="size-4 animate-spin" /> : <RefreshCw className="size-4" />}
              {syncingPhonebook ? "Syncing…" : "Sync phone contacts"}
            </Button>
          </div>
          {mutualError ? (
            <p role="status" className="mt-3 text-xs text-destructive">{mutualError}</p>
          ) : mutualLoading ? (
            <div className="flex justify-center py-5"><Loader2 className="size-4 animate-spin text-muted-foreground" /></div>
          ) : mutualContacts.length ? (
            <div className="mt-3 divide-y divide-border">
              {mutualContacts.map((person) => (
                <div key={person.id} className="flex items-center gap-3 py-2.5">
                  <UserAvatar
                    name={person.display_name}
                    src={person.avatar_url}
                    online={isUserOnline(person.id, person.last_seen)}
                    showPresence
                  />
                  <div className="min-w-0 flex-1">
                    <p className="flex items-center gap-1 truncate text-sm font-semibold">
                      {person.display_name}
                      {person.is_verified ? <BadgeCheck className="size-4 text-primary" /> : null}
                    </p>
                    <p className="truncate text-xs text-muted-foreground">@{person.username} · Mutual contact</p>
                  </div>
                  <Button size="sm" variant="secondary" onClick={() => void openChat(person)} disabled={busyId === person.id}>
                    {busyId === person.id ? <Loader2 className="size-4 animate-spin" /> : <MessageSquarePlus className="size-4" />}
                    {t("contacts.message")}
                  </Button>
                </div>
              ))}
            </div>
          ) : (
            <p className="mt-3 rounded-xl bg-muted/40 p-3 text-center text-xs text-muted-foreground">
              No mutual contacts yet. Sync your phonebook; people appear here only after both accounts have synced each other’s saved numbers.
            </p>
          )}
          {!profile?.phone ? (
            <p className="mt-2 text-xs text-muted-foreground">
              Add your phone number first in <Link to="/profile" className="font-medium text-primary underline">Profile</Link>.
            </p>
          ) : null}
          {Capacitor.getPlatform() !== "android" ? (
            <p className="mt-2 text-xs text-muted-foreground">Device phonebook access is available in the Android app.</p>
          ) : null}
        </section>

        <div className="mt-4">
          {loading ? (
            <div className="flex justify-center py-16">
              <Loader2 className="size-5 animate-spin text-muted-foreground" />
            </div>
          ) : searched && people.length === 0 && !error ? (
            <p className="py-16 text-center text-sm text-muted-foreground">{t("contacts.empty")}</p>
          ) : (
            people.map((person) => (
              <div key={person.id} className="flex items-center gap-3 rounded-xl px-2 py-2.5 hover:bg-accent/60">
                <UserAvatar
                  name={person.display_name}
                  src={person.avatar_url}
                  online={isUserOnline(person.id, person.last_seen)}
                  showPresence
                />
                <div className="min-w-0 flex-1">
                  <p className="flex items-center gap-1 truncate text-sm font-semibold">
                    {person.display_name}
                    {person.is_verified ? <BadgeCheck className="size-4 text-primary" /> : null}
                  </p>
                  <p className="truncate text-xs text-muted-foreground">
                    @{person.username} · {isUserOnline(person.id, person.last_seen) ? t("chat.online") : t("chat.offline")}
                  </p>
                </div>
                <div className="flex shrink-0 items-center gap-1">
                  <Button size="sm" variant="secondary" onClick={() => void openChat(person)} disabled={busyId === person.id || blockedIds.has(person.id)}>
                    {busyId === person.id ? <Loader2 className="size-4 animate-spin" /> : <MessageSquarePlus className="size-4" />}
                    {t("contacts.message")}
                  </Button>
                  <Button
                    size="icon"
                    variant={blockedIds.has(person.id) ? "secondary" : "ghost"}
                    className="size-9"
                    onClick={() => void toggleBlock(person)}
                    disabled={busyId === person.id}
                    aria-label={blockedIds.has(person.id) ? "Unblock user" : "Block user"}
                    title={blockedIds.has(person.id) ? "Unblock user" : "Block user"}
                  >
                    {blockedIds.has(person.id) ? <ShieldCheck className="size-4" /> : <ShieldBan className="size-4" />}
                  </Button>
                  <Button
                    size="icon"
                    variant="ghost"
                    className="size-9"
                    onClick={() => setReportTarget(person)}
                    aria-label="Report user"
                    title="Report user"
                  >
                    <Flag className="size-4" />
                  </Button>
                </div>
              </div>
            ))
          )}
        </div>
      </div>

      <Dialog open={Boolean(reportTarget)} onOpenChange={(open) => { if (!open) setReportTarget(null); }}>
        <DialogContent className="max-w-md">
          <DialogHeader>
            <DialogTitle>Report user</DialogTitle>
            <DialogDescription>
              Report {reportTarget?.display_name ?? "this user"} to the Xgram moderation team.
            </DialogDescription>
          </DialogHeader>
          <label htmlFor="report-reason" className="text-sm font-medium">Reason</label>
          <select
            id="report-reason"
            value={reportReason}
            onChange={(event) => setReportReason(event.target.value as typeof reportReason)}
            className="h-10 w-full rounded-md border border-input bg-background px-3 text-sm"
          >
            <option value="spam">Spam</option>
            <option value="harassment">Harassment or bullying</option>
            <option value="impersonation">Impersonation</option>
            <option value="inappropriate">Inappropriate content</option>
            <option value="other">Other</option>
          </select>
          <label htmlFor="report-details" className="text-sm font-medium">Additional details (optional)</label>
          <Textarea
            id="report-details"
            value={reportDetails}
            onChange={(event) => setReportDetails(event.target.value)}
            maxLength={2000}
            rows={4}
            placeholder="Describe what happened…"
          />
          <div className="flex justify-end gap-2">
            <Button type="button" variant="ghost" onClick={() => setReportTarget(null)} disabled={reportBusy}>Cancel</Button>
            <Button type="button" onClick={() => void submitReport()} disabled={reportBusy}>
              {reportBusy ? <Loader2 className="size-4 animate-spin" /> : <Flag className="size-4" />}
              Submit report
            </Button>
          </div>
        </DialogContent>
      </Dialog>
    </main>
  );
}
