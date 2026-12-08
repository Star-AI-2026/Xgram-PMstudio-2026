import { freshChannel } from "@/lib/realtime";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createFileRoute, Link, useNavigate, useParams } from "@tanstack/react-router";
import { ArrowLeft, Clock, Loader2, Phone, Search, Video, X, BadgeCheck, Share2, Images } from "lucide-react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Composer } from "@/components/chat/Composer";
import { MessageBubble, type MessageStatus, type ReactionSummary } from "@/components/chat/MessageBubble";
import { MessageAttachment } from "@/components/chat/MessageAttachment";
import { POLL_PREFIX, type PollVote } from "@/components/chat/PollCard";
import { UserAvatar } from "@/components/UserAvatar";
import { GroupProfileDialog } from "@/components/chat/GroupProfileDialog";
import { supabase } from "@/integrations/supabase/client";
import { useAuth } from "@/lib/auth";
import { useCall } from "@/lib/calls";
import { useI18n } from "@/lib/i18n";
import { removeMedia, uploadMedia } from "@/lib/media";
import { getCachedChatSnapshot, saveCachedChatSnapshot } from "@/lib/local-cache";
import { isProfilesPublicViewUnavailable } from "@/lib/profile-privacy";
import { usePresence } from "@/lib/presence";
import {
  fetchMessageReads,
  markMessagesAsRead,
  formatTime,
  type Chat,
  type ChatMember,
  type Message,
  type MessageRead,
  type Profile,
} from "@/lib/xgram";

export const Route = createFileRoute("/_authenticated/chats/$chatId")({
  head: () => ({
    meta: [
      { title: "Conversation — Xgram" },
      { name: "description", content: "View your private Xgram conversation." },
      { property: "og:title", content: "Conversation — Xgram" },
      { property: "og:description", content: "View your private Xgram conversation." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: ChatView,
});

type Reaction = { id: string; message_id: string; user_id: string; emoji: string };
type ActivityKind = "typing" | "recording";
type Activity = { name: string; kind: ActivityKind; expires: number };
type ScheduledMessage = {
  id: string;
  chat_id: string;
  sender_id: string;
  content: string | null;
  attachment_name: string | null;
  attachment_url: string | null;
  send_at: string;
  status: string;
};

/** Live activity (typing / recording) is broadcast only — never stored in the database. */
const ACTIVITY_TTL = 4500;
const SILENT_MESSAGE_PREFIX = "__XGRAM_SILENT__:";

function ChatView() {
  const { chatId } = useParams({ from: "/_authenticated/chats/$chatId" });
  const { user, profile } = useAuth();
  const navigate = useNavigate();
  const { startCall } = useCall();
  const { t } = useI18n();
  const { isUserOnline, live } = usePresence();

  const [chat, setChat] = useState<Chat | null>(null);
  const [members, setMembers] = useState<ChatMember[]>([]);
  const [profiles, setProfiles] = useState<Map<string, Profile>>(new Map());
  const [messages, setMessages] = useState<Message[]>([]);
  const [reactions, setReactions] = useState<Reaction[]>([]);
  const [loading, setLoading] = useState(true);
  const [hasMoreMessages, setHasMoreMessages] = useState(false);
  const [loadingOlderMessages, setLoadingOlderMessages] = useState(false);
  const [replyTo, setReplyTo] = useState<Message | null>(null);
  const [editing, setEditing] = useState<Message | null>(null);
  const [activity, setActivity] = useState<Record<string, Activity>>({});
  const [searchOpen, setSearchOpen] = useState(false);
  const [search, setSearch] = useState("");
  const [reads, setReads] = useState<MessageRead[]>([]);
  const [infoOpen, setInfoOpen] = useState(false);
  const [mediaOpen, setMediaOpen] = useState(false);
  const [mediaFilter, setMediaFilter] = useState<"all" | "images" | "videos" | "audio" | "files">("all");
  const [scheduledOpen, setScheduledOpen] = useState(false);
  const [scheduledMessages, setScheduledMessages] = useState<ScheduledMessage[]>([]);
  const [selectedMessageIds, setSelectedMessageIds] = useState<string[]>([]);
  const [forwardOpen, setForwardOpen] = useState(false);
  const [forwardMessages, setForwardMessages] = useState<Message[]>([]);
  const [forwardTargets, setForwardTargets] = useState<{ id: string; title: string; type: string }[]>([]);
  const [forwardTargetId, setForwardTargetId] = useState("");
  const [forwardBusy, setForwardBusy] = useState(false);

  const bottomRef = useRef<HTMLDivElement>(null);
  const messageCanvasRef = useRef<HTMLDivElement>(null);
  const previousScrollHeightRef = useRef<number | null>(null);
  const olderCursorRef = useRef<string | null>(null);
  const shouldAutoScrollRef = useRef(true);
  const activityChannel = useRef<ReturnType<typeof supabase.channel> | null>(null);
  const lastTypingSent = useRef(0);
  const typingStopTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const cacheHydratedFor = useRef<string | null>(null);
  const myMembershipRef = useRef<ChatMember | undefined>(undefined);
  useEffect(() => {
    myMembershipRef.current = members.find((member) => member.user_id === user?.id);
  }, [members, user?.id]);

  const load = useCallback(async () => {
    const cacheKey = user ? `${user.id}:${chatId}` : null;
    if (user && cacheHydratedFor.current !== cacheKey) {
      cacheHydratedFor.current = cacheKey;
      const cached = await getCachedChatSnapshot(user.id, chatId);
      if (cached) {
        setChat(cached.chat);
        setMembers(cached.members);
        setMessages(cached.messages);
        setHasMoreMessages(cached.messages.length >= 500);
        setProfiles(new Map(cached.profiles.map((item) => [item.id, item])));
        setLoading(false);
      }
    }

    const [chatRes, memberRes, messageRes] = await Promise.all([
      supabase.from("chats").select("*").eq("id", chatId).maybeSingle(),
      supabase.from("chat_members").select("*").eq("chat_id", chatId),
      supabase.from("messages").select("*").eq("chat_id", chatId).order("created_at", { ascending: false }).limit(500),
    ]);
    for (const result of [chatRes, memberRes, messageRes]) {
      if (result.error) throw result.error;
    }

    // During a staged rollout the migration might not be applied yet. In that
    // case keep the existing chat usable, but the Delete for me action will
    // explicitly report that the migration is required.
    let hiddenMessageIds = new Set<string>();
    if (user) {
      const hiddenResult = await supabase
        .from("message_hidden_for")
        .select("message_id")
        .eq("user_id", user.id);
      if (hiddenResult.error && !isProfilesPublicViewUnavailable(hiddenResult.error)) throw hiddenResult.error;
      if (!hiddenResult.error) hiddenMessageIds = new Set((hiddenResult.data ?? []).map((row) => row.message_id));
    }

    const chatRow = (chatRes.data as Chat | null) ?? null;
    const memberRows = (memberRes.data ?? []) as ChatMember[];
    olderCursorRef.current = messageRes.data?.length
      ? messageRes.data[messageRes.data.length - 1].created_at
      : null;
    const messageRows = ((messageRes.data ?? []) as Message[])
      .reverse()
      .filter((message) => !hiddenMessageIds.has(message.id));
    setHasMoreMessages(messageRes.data?.length === 500);

    setChat(chatRow);
    setMembers(memberRows);
    if (!chatRow || messageRows.length < 500) {
      // A short page is the complete server result; replace cached/in-memory data
      // so deleted, revoked or blocked conversations cannot leave stale messages visible.
      setMessages(messageRows);
    } else {
      setMessages((previous) => {
        const byId = new Map(previous.filter((message) => !hiddenMessageIds.has(message.id)).map((message) => [message.id, message]));
        for (const message of messageRows) byId.set(message.id, message);
        return [...byId.values()].sort((a, b) => a.created_at.localeCompare(b.created_at));
      });
    }

    const ids = Array.from(new Set(memberRows.map((m) => m.user_id)));
    let profileRows: Profile[] = [];
    if (ids.length) {
      const publicResult = await supabase.from("profiles_public").select("*").in("id", ids);
      let profileData = publicResult.data;
      if (publicResult.error) {
        if (!isProfilesPublicViewUnavailable(publicResult.error)) throw publicResult.error;
        const compatibilityResult = await supabase.from("profiles").select("*").in("id", ids);
        if (compatibilityResult.error) throw compatibilityResult.error;
        profileData = compatibilityResult.data;
      }
      profileRows = (profileData ?? []) as Profile[];
    }
    setProfiles(new Map(profileRows.map((p) => [p.id, p])));

    if (messageRows.length) {
      const { data, error } = await supabase
        .from("message_reactions")
        .select("*")
        .in("message_id", messageRows.map((m) => m.id));
      if (error) throw error;
      const freshReactions = (data ?? []) as Reaction[];
      const refreshedMessageIds = new Set(messageRows.map((message) => message.id));
      setReactions((previous) => [
        ...previous.filter((reaction) => !refreshedMessageIds.has(reaction.message_id)),
        ...freshReactions,
      ]);
    } else if (!chatRow || !messageRows.length) {
      setReactions([]);
    }

    setReads(await fetchMessageReads(chatId));

    if (user && chatRow) {
      void saveCachedChatSnapshot(user.id, chatId, {
        chat: chatRow,
        members: memberRows,
        messages: messageRows,
        profiles: profileRows,
        savedAt: Date.now(),
      });
    }

    setLoading(false);
  }, [chatId, user?.id]);

  const loadOlderMessages = async () => {
    if (loadingOlderMessages || !hasMoreMessages || !messages.length) return;
    const oldest = messages[0];
    const before = olderCursorRef.current ?? oldest.created_at;
    const canvas = messageCanvasRef.current;
    previousScrollHeightRef.current = canvas?.scrollHeight ?? null;
    setLoadingOlderMessages(true);
    try {
      const { data, error } = await supabase
        .from("messages")
        .select("*")
        .eq("chat_id", chatId)
        .lt("created_at", before)
        .order("created_at", { ascending: false })
        .limit(100);
      if (error) throw error;

      const rawOlderRows = (data ?? []) as Message[];
      if (rawOlderRows.length) olderCursorRef.current = rawOlderRows[rawOlderRows.length - 1].created_at;
      let olderRows = rawOlderRows.reverse();
      if (user) {
        const hiddenResult = await supabase
          .from("message_hidden_for")
          .select("message_id")
          .eq("user_id", user.id)
          .in("message_id", olderRows.map((message) => message.id));
        if (hiddenResult.error && !isProfilesPublicViewUnavailable(hiddenResult.error)) throw hiddenResult.error;
        if (!hiddenResult.error) {
          const hiddenIds = new Set((hiddenResult.data ?? []).map((row) => row.message_id));
          olderRows = olderRows.filter((message) => !hiddenIds.has(message.id));
        }
      }
      setHasMoreMessages(data?.length === 100);
      if (!olderRows.length) {
        previousScrollHeightRef.current = null;
        return;
      }

      setMessages((previous) => {
        const existing = new Set(previous.map((message) => message.id));
        return [...olderRows.filter((message) => !existing.has(message.id)), ...previous];
      });

      const { data: olderReactions, error: reactionError } = await supabase
        .from("message_reactions")
        .select("*")
        .in("message_id", olderRows.map((message) => message.id));
      if (reactionError) throw reactionError;

      const olderIds = new Set(olderRows.map((message) => message.id));
      setReactions((previous) => [
        ...previous.filter((reaction) => !olderIds.has(reaction.message_id)),
        ...((olderReactions ?? []) as Reaction[]),
      ]);
    } catch (error) {
      previousScrollHeightRef.current = null;
      toast.error("Could not load older messages", { description: (error as Error).message });
    } finally {
      setLoadingOlderMessages(false);
    }
  };

  useEffect(() => {
    if (!forwardOpen || !user) return;
    let active = true;
    void (async () => {
      const { data: memberships, error: memberError } = await supabase
        .from("chat_members")
        .select("chat_id")
        .eq("user_id", user.id);
      if (memberError) throw memberError;
      const ids = Array.from(new Set((memberships ?? []).map((item) => item.chat_id))).filter((id) => id !== chatId);
      if (!ids.length) {
        if (active) setForwardTargets([]);
        return;
      }
      const { data: chats, error: chatError } = await supabase
        .from("chats")
        .select("id,title,type")
        .in("id", ids)
        .order("updated_at", { ascending: false });
      if (chatError) throw chatError;
      const directIds = (chats ?? []).filter((item) => item.type === "direct").map((item) => item.id);
      const peerNames = new Map<string, string>();
      if (directIds.length) {
        const { data: directMembers, error: directMembersError } = await supabase
          .from("chat_members")
          .select("chat_id,user_id")
          .in("chat_id", directIds)
          .neq("user_id", user.id);
        if (directMembersError) throw directMembersError;
        const peerIds = Array.from(new Set((directMembers ?? []).map((item) => item.user_id)));
        if (peerIds.length) {
          const publicPeerResult = await supabase
            .from("profiles_public")
            .select("id,display_name")
            .in("id", peerIds);
          let peerProfileRows = publicPeerResult.data;
          if (publicPeerResult.error) {
            if (!isProfilesPublicViewUnavailable(publicPeerResult.error)) throw publicPeerResult.error;
            const compatibilityPeerResult = await supabase
              .from("profiles")
              .select("id,display_name")
              .in("id", peerIds);
            if (compatibilityPeerResult.error) throw compatibilityPeerResult.error;
            peerProfileRows = compatibilityPeerResult.data;
          }
          const namesById = new Map((peerProfileRows ?? []).map((item) => [item.id, item.display_name]));
          for (const member of directMembers ?? []) {
            peerNames.set(member.chat_id, namesById.get(member.user_id) ?? "Personal chat");
          }
        }
      }
      if (active) setForwardTargets((chats ?? []).map((item) => ({
        id: item.id,
        title: item.title ?? (item.type === "direct" ? peerNames.get(item.id) ?? "Personal chat" : "Untitled"),
        type: item.type,
      })));
    })().catch((error) => {
      if (active) toast.error("Could not load chats", { description: (error as Error).message });
    });
    return () => { active = false; };
  }, [forwardOpen, user?.id, chatId]);

  useEffect(() => {
    setLoading(true);
    shouldAutoScrollRef.current = true;
    setReplyTo(null);
    setEditing(null);
    setActivity({});
    setSelectedMessageIds([]);
    setMessages([]);
    setReactions([]);
    setHasMoreMessages(false);
    olderCursorRef.current = null;
    setForwardOpen(false);
    setForwardMessages([]);
    setMediaOpen(false);
    void load();
  }, [load]);

  useEffect(() => {
    const resync = (event: Event) => {
      const task = load();
      (event as CustomEvent<{ waitUntil?: (task: Promise<unknown>) => void }>).detail?.waitUntil?.(task);
    };
    window.addEventListener("xgram:resync", resync);
    return () => window.removeEventListener("xgram:resync", resync);
  }, [load]);

  // Realtime messages, reactions, read state and live activity.
  useEffect(() => {
    // Database changes: unique topic per mount so a re-run never reuses a channel
    // that is still subscribed (supabase.channel() returns existing topics).
    const dbChannel = supabase
      .channel(`chat-db-${chatId}-${crypto.randomUUID()}`, { config: { private: true } })
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "messages", filter: `chat_id=eq.${chatId}` },
        (payload) => {
          const incoming = payload.new as Message;
          if (
            payload.eventType === "INSERT" &&
            incoming?.sender_id &&
            incoming.sender_id !== user?.id &&
            !incoming.content?.startsWith(SILENT_MESSAGE_PREFIX) &&
            document.hidden &&
            typeof Notification !== "undefined" &&
            Notification.permission === "granted" &&
            !myMembershipRef.current?.is_muted
          ) {
            const notification = new Notification("Xgram", {
              body: incoming.content?.replace(SILENT_MESSAGE_PREFIX, "") || (incoming.attachment_name ? `Attachment: ${incoming.attachment_name}` : "New attachment"),
              tag: `xgram-message-${incoming.id}`,
            });
            notification.onclick = () => window.focus();
          }
          void load();
        },
      )
      .on("postgres_changes", { event: "*", schema: "public", table: "message_reactions" }, () => void load())
      .on("postgres_changes", { event: "UPDATE", schema: "public", table: "chats", filter: `id=eq.${chatId}` }, () => void load())
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "message_reads", filter: `chat_id=eq.${chatId}` },
        () => {
          void fetchMessageReads(chatId)
            .then(setReads)
            .catch(() => undefined);
        },
      )
      .subscribe();

    // Live activity is broadcast and needs a topic shared by every member.
    const channel = freshChannel(`chat-${chatId}`, { config: { private: true } })
      .on("broadcast", { event: "activity" }, ({ payload }) => {
        const data = payload as { id?: string; name?: string; kind?: ActivityKind | "idle" };
        if (!data.id || data.id === user?.id) return;
        setActivity((prev) => {
          const next = { ...prev };
          if (!data.kind || data.kind === "idle") delete next[data.id!];
          else next[data.id!] = { name: data.name ?? "Someone", kind: data.kind, expires: Date.now() + ACTIVITY_TTL };
          return next;
        });
      })
      .subscribe();

    activityChannel.current = channel;
    return () => {
      activityChannel.current = null;
      void supabase.removeChannel(dbChannel);
      // Leaving the chat clears any indicator we were showing to others.
      void channel
        .send({ type: "broadcast", event: "activity", payload: { id: user?.id, kind: "idle" } })
        .catch(() => undefined);
      void supabase.removeChannel(channel);
    };
  }, [chatId, load, user?.id]);

  // Drop stale indicators when a peer disconnects without sending "idle".
  useEffect(() => {
    const timer = setInterval(() => {
      setActivity((prev) => {
        const now = Date.now();
        const entries = Object.entries(prev).filter(([, value]) => value.expires > now);
        if (entries.length === Object.keys(prev).length) return prev;
        return Object.fromEntries(entries);
      });
    }, 1000);
    return () => clearInterval(timer);
  }, []);

  // Persist read receipts in the database for every message rendered in this chat.
  useEffect(() => {
    if (!user || !messages.length) return;
    const unreadFromOthers = messages.some(
      (m) => m.sender_id !== user.id && !reads.some((r) => r.message_id === m.id && r.user_id === user.id),
    );
    if (!unreadFromOthers) return;
    void markMessagesAsRead(chatId)
      .then(() => fetchMessageReads(chatId))
      .then(setReads)
      .catch(() => undefined);
  }, [messages, reads, chatId, user]);

  useEffect(() => {
    const canvas = messageCanvasRef.current;
    if (previousScrollHeightRef.current !== null && canvas) {
      const heightDifference = canvas.scrollHeight - previousScrollHeightRef.current;
      canvas.scrollTop += heightDifference;
      previousScrollHeightRef.current = null;
      return;
    }
    // Scroll only the message viewport. scrollIntoView() also scrolls ancestor
    // containers (including the page/router shell), which shifts the whole chat
    // upward when switching conversations.
    if (shouldAutoScrollRef.current && canvas) {
      canvas.scrollTo({ top: canvas.scrollHeight, behavior: "auto" });
    }
  }, [messages.length]);

  const otherMemberCount = useMemo(
    () => members.filter((m) => m.user_id !== user?.id).length,
    [members, user?.id],
  );

  const readerCountByMessage = useMemo(() => {
    const map = new Map<string, number>();
    for (const read of reads) {
      if (read.user_id === user?.id) continue;
      map.set(read.message_id, (map.get(read.message_id) ?? 0) + 1);
    }
    return map;
  }, [reads, user?.id]);

  /** ✓ = stored, ✓✓ = read by every other participant. */
  const messageStatus = useCallback(
    (message: Message): MessageStatus => {
      if (otherMemberCount === 0) return "sent";
      const readers = readerCountByMessage.get(message.id) ?? 0;
      return readers >= otherMemberCount ? "read" : "delivered";
    },
    [otherMemberCount, readerCountByMessage],
  );

  const peer = useMemo(() => {
    if (chat?.type !== "direct") return null;
    const other = members.find((m) => m.user_id !== user?.id);
    return other ? live(profiles.get(other.user_id) ?? null) : null;
  }, [chat?.type, members, profiles, user?.id, live]);

  const isSaved = chat?.type === "direct" && members.length === 1;
  const title = isSaved
    ? t("chat.savedMessages")
    : chat?.type === "direct"
      ? (peer?.display_name ?? "Conversation")
      : (chat?.title ?? "Untitled");

  const peerOnline = isUserOnline(peer?.id, peer?.last_seen);
  const presenceLine = isSaved
    ? t("chat.personalSpace")
    : chat?.type === "direct"
      ? peerOnline
        ? t("chat.online")
        : peer?.last_seen
          ? `${t("chat.lastSeen")} ${formatTime(peer.last_seen)}`
          : t("chat.lastSeenRecently")
      : `${members.length} ${t("chat.members")}`;

  // Recording wins over typing, typing wins over the presence line.
  const activityLine = useMemo(() => {
    const entries = Object.values(activity);
    const recording = entries.find((entry) => entry.kind === "recording");
    if (recording) return `${recording.name} ${t("chat.recording")}`;
    const typing = entries.find((entry) => entry.kind === "typing");
    if (typing) return `${typing.name} ${t("chat.typing")}`;
    return null;
  }, [activity, t]);

  const mediaMessages = useMemo(
    () => messages.filter((message) => message.attachment_url && !message.deleted_at),
    [messages],
  );
  const filteredMediaMessages = useMemo(() => mediaMessages.filter((message) => {
    const mime = message.attachment_type ?? "";
    if (mediaFilter === "all") return true;
    if (mediaFilter === "images") return mime.startsWith("image/");
    if (mediaFilter === "videos") return mime.startsWith("video/");
    if (mediaFilter === "audio") return mime.startsWith("audio/");
    return !mime.startsWith("image/") && !mime.startsWith("video/") && !mime.startsWith("audio/");
  }), [mediaMessages, mediaFilter]);
  const imageGallery = useMemo(
    () => mediaMessages
      .filter((message) => (message.attachment_type ?? "").startsWith("image/"))
      .map((message) => ({ path: message.attachment_url!, name: message.attachment_name })),
    [mediaMessages],
  );

  const visibleMessages = useMemo(() => {
    const term = search.trim().toLowerCase();
    if (!term) return messages;
    return messages.filter((message) => (message.content ?? "").toLowerCase().includes(term));
  }, [messages, search]);

  const sendActivity = useCallback(
    (kind: ActivityKind | "idle") => {
      activityChannel.current?.send({
        type: "broadcast",
        event: "activity",
        payload: { id: user?.id, name: profile?.display_name ?? "Someone", kind },
      });
    },
    [user?.id, profile?.display_name],
  );

  const broadcastTyping = useCallback(() => {
    const now = Date.now();
    if (now - lastTypingSent.current > 1500) {
      lastTypingSent.current = now;
      sendActivity("typing");
    }
    if (typingStopTimer.current) clearTimeout(typingStopTimer.current);
    typingStopTimer.current = setTimeout(() => sendActivity("idle"), 2500);
  }, [sendActivity]);

  const handleRecordingChange = useCallback(
    (recording: boolean) => sendActivity(recording ? "recording" : "idle"),
    [sendActivity],
  );

  useEffect(
    () => () => {
      if (typingStopTimer.current) clearTimeout(typingStopTimer.current);
    },
    [],
  );

  const send = async ({ content, file, silent = false, onUploadProgress, signal }: { content: string; file?: File | undefined; silent?: boolean; onUploadProgress?: (percent: number) => void; signal?: AbortSignal }) => {
    if (!user) return;

    if (typingStopTimer.current) clearTimeout(typingStopTimer.current);
    sendActivity("idle");
    shouldAutoScrollRef.current = true;

    if (editing) {
      const { error } = await supabase
        .from("messages")
        .update({ content, edited_at: new Date().toISOString() })
        .eq("id", editing.id);
      setEditing(null);
      if (error) throw error;
      await load();
      return;
    }

    let attachment: { path: string; name: string; type: string } | null = null;
    if (file) attachment = await uploadMedia(file, user.id, { onProgress: onUploadProgress, signal, maxRetries: 2 });

    const { error } = await supabase.from("messages").insert({
      chat_id: chatId,
      sender_id: user.id,
      content: silent ? `${SILENT_MESSAGE_PREFIX}${content}` : (content || null),
      reply_to: replyTo?.id ?? null,
      attachment_url: attachment?.path ?? null,
      attachment_type: attachment?.type ?? null,
      attachment_name: attachment?.name ?? null,
    });
    if (error) {
      if (attachment?.path) {
        await removeMedia(attachment.path).catch(() => undefined);
      }
      throw error;
    }
    setReplyTo(null);
    await load();
  };

  const scheduleMessage = async ({
    content,
    file,
    silent,
    sendAt,
    replyTo: scheduledReplyTo,
    onUploadProgress,
    signal,
  }: {
    content: string;
    file?: File;
    silent: boolean;
    sendAt: string;
    replyTo: string | null;
    onUploadProgress?: (percent: number) => void;
    signal?: AbortSignal;
  }) => {
    if (!user) throw new Error("Sign in to schedule messages.");

    let attachment: { path: string; name: string; type: string } | null = null;
    if (file) attachment = await uploadMedia(file, user.id, { onProgress: onUploadProgress, signal, maxRetries: 2 });

    const { error } = await supabase.from("scheduled_messages").insert({
      chat_id: chatId,
      sender_id: user.id,
      content: silent ? `${SILENT_MESSAGE_PREFIX}${content}` : (content || null),
      attachment_url: attachment?.path ?? null,
      attachment_type: attachment?.type ?? null,
      attachment_name: attachment?.name ?? null,
      reply_to: scheduledReplyTo,
      send_at: sendAt,
    });

    if (error) {
      if (attachment?.path) await removeMedia(attachment.path).catch(() => undefined);
      throw error;
    }
    setReplyTo(null);
  };

  useEffect(() => {
    if (!scheduledOpen || !user) return;
    let active = true;
    void supabase
      .from("scheduled_messages")
      .select("*")
      .eq("chat_id", chatId)
      .eq("status", "pending")
      .order("send_at", { ascending: true })
      .then(({ data, error }) => {
        if (!active) return;
        if (error) {
          toast.error("Could not load scheduled messages", { description: error.message });
          return;
        }
        setScheduledMessages((data ?? []) as ScheduledMessage[]);
      });
    return () => { active = false; };
  }, [scheduledOpen, chatId, user?.id]);

  const cancelScheduledMessage = async (item: ScheduledMessage) => {
    const { error } = await supabase.from("scheduled_messages").delete().eq("id", item.id);
    if (error) {
      toast.error("Scheduled message could not be cancelled", { description: error.message });
      return;
    }
    if (item.attachment_url) await removeMedia(item.attachment_url).catch(() => undefined);
    setScheduledMessages((current) => current.filter((message) => message.id !== item.id));
    toast.success("Scheduled message cancelled.");
  };

  const openForward = (items: Message[]) => {
    const eligible = items.filter((message) => !message.deleted_at);
    if (!eligible.length) {
      toast.error("Deleted messages cannot be forwarded");
      return;
    }
    setForwardMessages(eligible);
    setForwardTargetId("");
    setForwardOpen(true);
  };

  const forwardSelectedMessages = async () => {
    if (!user || !forwardTargetId || !forwardMessages.length || forwardBusy) return;
    setForwardBusy(true);
    const rows = forwardMessages.map((message) => {
      const senderName = profiles.get(message.sender_id)?.display_name ?? "Unknown";
      return {
        chat_id: forwardTargetId,
        sender_id: user.id,
        content: message.content ? `Forwarded from ${senderName}:\\n${message.content}` : `Forwarded from ${senderName}`,
        attachment_url: message.attachment_url,
        attachment_type: message.attachment_type,
        attachment_name: message.attachment_name,
        reply_to: null,
      };
    });
    const { error } = await supabase.from("messages").insert(rows);
    setForwardBusy(false);
    if (error) {
      toast.error("Forward failed", { description: error.message });
      return;
    }
    toast.success(`Forwarded ${rows.length} message${rows.length === 1 ? "" : "s"}`);
    setForwardOpen(false);
    setForwardMessages([]);
    setSelectedMessageIds([]);
  };

  const toggleMessageSelection = (message: Message) => {
    setSelectedMessageIds((current) =>
      current.includes(message.id) ? current.filter((id) => id !== message.id) : [...current, message.id],
    );
  };

  const deleteSelectedMessages = async () => {
    if (!user || !selectedMessageIds.length) return;
    const ownedIds = messages
      .filter((message) => selectedMessageIds.includes(message.id) && message.sender_id === user.id && !message.deleted_at)
      .map((message) => message.id);
    if (!ownedIds.length) {
      toast.error("You can only delete messages you sent");
      return;
    }
    const { error } = await supabase
      .from("messages")
      .update({ deleted_at: new Date().toISOString(), content: null, attachment_url: null })
      .in("id", ownedIds)
      .eq("sender_id", user.id);
    if (error) {
      toast.error("Could not delete selected messages", { description: error.message });
      return;
    }
    toast.success(`Deleted ${ownedIds.length} message${ownedIds.length === 1 ? "" : "s"}`);
    setSelectedMessageIds([]);
    await load();
  };

  const copySelectedMessages = async () => {
    const selected = messages.filter((message) => selectedMessageIds.includes(message.id));
    const text = selected.map((message) => message.content ?? (message.attachment_name ? `[File: ${message.attachment_name}]` : "[Attachment]")).join("\n\n");
    try {
      await navigator.clipboard.writeText(text);
      toast.success(`Copied ${selected.length} messages`);
      setSelectedMessageIds([]);
    } catch {
      toast.error("Could not copy selected messages");
    }
  };

  const saveMessage = async (message: Message) => {
    if (!user || message.deleted_at) return;
    try {
      const { data: existingChats, error: chatsError } = await supabase
        .from("chats")
        .select("id")
        .eq("type", "direct")
        .eq("created_by", user.id);
      if (chatsError) throw chatsError;

      let savedChatId: string | null = null;
      const candidateIds = (existingChats ?? []).map((item) => item.id);
      if (candidateIds.length) {
        const { data: memberships, error: membershipsError } = await supabase
          .from("chat_members")
          .select("chat_id,user_id")
          .in("chat_id", candidateIds);
        if (membershipsError) throw membershipsError;
        savedChatId = candidateIds.find((id) => {
          const membersInChat = (memberships ?? []).filter((member) => member.chat_id === id);
          return membersInChat.length === 1 && membersInChat[0]?.user_id === user.id;
        }) ?? null;
      }

      if (!savedChatId) {
        const { data: createdId, error: createError } = await supabase.rpc("create_chat_with_members", {
          _type: "direct",
          _member_ids: [],
        });
        if (createError) throw createError;
        savedChatId = createdId as string;
      }

      const { error } = await supabase.from("messages").insert({
        chat_id: savedChatId,
        sender_id: user.id,
        content: message.content,
        attachment_url: message.attachment_url,
        attachment_type: message.attachment_type,
        attachment_name: message.attachment_name,
      });
      if (error) throw error;
      toast.success("Saved to Saved Messages");
      if (savedChatId === chatId) await load();
    } catch (error) {
      toast.error("Could not save message", { description: (error as Error).message });
    }
  };

  const createPoll = async (poll: { question: string; options: string[]; multiple: boolean; anonymous: boolean; quiz?: boolean; correctOption?: number }) => {
    if (!user) throw new Error("Sign in to create a poll");

    // The correct option must never be embedded in the public message content.
    const { correctOption, ...publicPoll } = poll;
    const { data: createdMessage, error } = await supabase
      .from("messages")
      .insert({
        chat_id: chatId,
        sender_id: user.id,
        content: `${POLL_PREFIX}${JSON.stringify({ ...publicPoll, quiz: Boolean(poll.quiz) })}`,
        reply_to: replyTo?.id ?? null,
      })
      .select("id")
      .single();
    if (error) throw error;

    if (poll.quiz) {
      if (typeof correctOption !== "number") {
        await supabase.from("messages").delete().eq("id", createdMessage.id);
        throw new Error("Choose the correct answer for this quiz.");
      }
      const { error: answerKeyError } = await supabase.from("poll_answer_keys").insert({
        message_id: createdMessage.id,
        created_by: user.id,
        correct_option: correctOption,
      });
      if (answerKeyError) {
        await supabase.from("messages").delete().eq("id", createdMessage.id);
        throw answerKeyError;
      }
    }

    setReplyTo(null);
    await load();
  };

  const votePoll = async (message: Message, optionIndex: number) => {
    if (!user) return;
    const emoji = `poll:${optionIndex}`;
    const mine = reactions.filter((reaction) => reaction.message_id === message.id && reaction.user_id === user.id && reaction.emoji.startsWith("poll:"));
    const selected = mine.find((reaction) => reaction.emoji === emoji);
    const pollData = JSON.parse(message.content?.slice(POLL_PREFIX.length) ?? "{}") as { multiple?: boolean; quiz?: boolean; correctOption?: number };

    if (pollData.quiz && typeof pollData.correctOption !== "number") {
      const { error } = await supabase.rpc("vote_quiz_poll", {
        _message_id: message.id,
        _option_index: optionIndex,
      });
      if (error) {
        toast.error("Quiz answer could not be saved", { description: error.message });
        return;
      }
      await load();
      return;
    }
    const removeIds = selected
      ? (pollData.multiple ? [selected.id] : mine.map((reaction) => reaction.id))
      : (pollData.multiple ? [] : mine.map((reaction) => reaction.id));
    if (removeIds.length) {
      const { error } = await supabase.from("message_reactions").delete().in("id", removeIds).eq("user_id", user.id);
      if (error) { toast.error("Vote could not be updated", { description: error.message }); return; }
    }
    if (!selected) {
      const { error } = await supabase.from("message_reactions").insert({ message_id: message.id, user_id: user.id, emoji });
      if (error) { toast.error("Vote could not be saved", { description: error.message }); return; }
    }
    await load();
  };

  const react = async (message: Message, emoji: string) => {
    if (!user) return;
    const existing = reactions.find(
      (r) => r.message_id === message.id && r.user_id === user.id && r.emoji === emoji,
    );
    const { error } = existing
      ? await supabase.from("message_reactions").delete().eq("id", existing.id)
      : await supabase.from("message_reactions").insert({ message_id: message.id, user_id: user.id, emoji });
    if (error) toast.error("Reaction failed", { description: error.message });
    else await load();
  };

  const remove = async (message: Message) => {
    const { error } = await supabase
      .from("messages")
      .update({ deleted_at: new Date().toISOString(), content: null, attachment_url: null })
      .eq("id", message.id);
    if (error) toast.error("Could not delete", { description: error.message });
    else await load();
  };

  const hideMessageForMe = async (message: Message) => {
    if (!user) return;
    const { error } = await supabase.from("message_hidden_for").insert({
      message_id: message.id,
      user_id: user.id,
    });
    if (error) {
      if (isProfilesPublicViewUnavailable(error)) {
        toast.error("Delete for me is not available yet", {
          description: "Apply the message_hidden_for Supabase migration first.",
        });
      } else {
        toast.error("Message could not be hidden", { description: error.message });
      }
      return;
    }
    setMessages((previous) => previous.filter((item) => item.id !== message.id));
    setReactions((previous) => previous.filter((reaction) => reaction.message_id !== message.id));
    setSelectedMessageIds((previous) => previous.filter((id) => id !== message.id));
    toast.success("Message deleted for you");
  };

  const pin = async (message: Message) => {
    const { error } = await supabase
      .from("messages")
      .update({ is_pinned: !message.is_pinned })
      .eq("id", message.id);
    if (error) toast.error("Could not pin", { description: error.message });
    else await load();
  };

  if (loading) {
    return (
      <div className="xgram-chat-view flex h-full items-center justify-center bg-chat-canvas">
        <Loader2 className="size-6 animate-spin text-muted-foreground" />
      </div>
    );
  }

  if (!chat) {
    return (
      <div className="xgram-chat-view flex h-full flex-col items-center justify-center gap-3 bg-chat-canvas text-center">
        <p className="text-sm text-muted-foreground">{t("chat.unavailable")}</p>
        <Button variant="outline" onClick={() => void navigate({ to: "/chats" })}>
          {t("chat.backToChats")}
        </Button>
      </div>
    );
  }

  return (
    <div className="xgram-chat-view flex h-full min-h-0 min-w-0 flex-col overflow-hidden bg-chat-canvas">
      <header className="xgram-glass-header flex shrink-0 items-center gap-2 border-b border-border bg-card/80 px-3 py-2.5 backdrop-blur-sm">
        <Button asChild size="icon" variant="ghost" className="size-9 md:hidden" aria-label={t("common.back")}>
          <Link to="/chats">
            <ArrowLeft className="size-5 rtl:rotate-180" />
          </Link>
        </Button>
        <UserAvatar
          name={title}
          src={chat.type === "direct" ? peer?.avatar_url : chat.photo_url}
          className="size-10"
          online={peerOnline}
          showPresence={chat.type === "direct" && !isSaved}
        />
        <div
          className={chat.type === "direct" ? "min-w-0 flex-1" : "min-w-0 flex-1 cursor-pointer"}
          onClick={() => {
            if (chat.type !== "direct") setInfoOpen(true);
          }}
        >
          <p className="flex items-center gap-1.5 text-sm font-semibold"><span className="truncate">{title}</span>{(chat.type === "direct" ? peer?.is_verified : chat.type === "channel" && chat.is_verified) ? <BadgeCheck className="size-4 shrink-0 text-primary" aria-label="Verified" /> : null}</p>
          <p
            className={cnPresence(Boolean(activityLine), peerOnline && chat.type === "direct" && !isSaved)}
          >
            {activityLine ? null : peerOnline && chat.type === "direct" && !isSaved ? (
              <span className="inline-block size-1.5 rounded-full bg-success align-middle" />
            ) : null}
            {activityLine ?? presenceLine}
          </p>
        </div>
        <Button size="icon" variant="ghost" className="size-9" onClick={() => setSearchOpen((v) => !v)} aria-label={t("common.search")}>
          {searchOpen ? <X className="size-5" /> : <Search className="size-5" />}
        </Button>
        <Button size="icon" variant="ghost" className="size-9" onClick={() => setMediaOpen(true)} aria-label={t("chat.sharedMedia")}>
          <Images className="size-5" />
        </Button>
        <Button size="icon" variant="ghost" className="size-9" onClick={() => setScheduledOpen(true)} aria-label="Scheduled messages" title="Scheduled messages">
          <Clock className="size-5" />
        </Button>
        <Button size="icon" variant="ghost" className="size-9" onClick={() => {
            if (!peer) {
              toast.error("Calls are only available in direct chats");
              return;
            }
            void startCall({
              chatId,
              peer: {
                id: peer.id,
                name: peer.display_name,
                username: peer.username ?? null,
                avatarUrl: peer.avatar_url ?? null,
              },
            });
          }} aria-label={t("common.call")}>
          <Phone className="size-5" />
        </Button>
        <Button size="icon" variant="ghost" className="size-9" onClick={() => toast.info("Video calls are coming soon")} aria-label="Video call">
          <Video className="size-5" />
        </Button>
      </header>
      <Dialog open={forwardOpen} onOpenChange={setForwardOpen}>
        <DialogContent className="max-w-md">
          <DialogHeader>
            <DialogTitle>{t("chat.forwardMessages")}</DialogTitle>
            <DialogDescription>{t("chat.chooseForwardChat")} {forwardMessages.length} {forwardMessages.length === 1 ? "message" : "messages"}.</DialogDescription>
          </DialogHeader>
          <label className="text-sm font-medium" htmlFor="forward-target">Conversation</label>
          <select
            id="forward-target"
            value={forwardTargetId}
            onChange={(event) => setForwardTargetId(event.target.value)}
            className="h-11 w-full rounded-md border border-input bg-background px-3 text-sm"
          >
            <option value="">{t("chat.selectConversationPlaceholder")}</option>
            {forwardTargets.map((target) => (
              <option key={target.id} value={target.id}>
                {target.title} · {target.type}
              </option>
            ))}
          </select>
          {!forwardTargets.length ? <p className="text-xs text-muted-foreground">No other conversations are available.</p> : null}
          <div className="flex justify-end gap-2">
            <Button variant="ghost" onClick={() => setForwardOpen(false)}>{t("common.cancel")}</Button>
            <Button onClick={() => void forwardSelectedMessages()} disabled={!forwardTargetId || forwardBusy}>
              {forwardBusy ? <Loader2 className="mr-2 size-4 animate-spin" /> : <Share2 className="mr-2 size-4" />}
              {t("chat.forward")}
            </Button>
          </div>
        </DialogContent>
      </Dialog>
      <Dialog open={mediaOpen} onOpenChange={setMediaOpen}>
        <DialogContent className="max-h-[85vh] max-w-2xl overflow-hidden">
          <DialogHeader>
            <DialogTitle>{t("chat.sharedMedia")}</DialogTitle>
            <DialogDescription>{filteredMediaMessages.length} / {mediaMessages.length} {t("chat.sharedItems")}</DialogDescription>
          </DialogHeader>
          <div className="flex flex-wrap gap-1.5" role="group" aria-label="Filter shared media">
            {([ ["all", "All"], ["images", "Photos"], ["videos", "Videos"], ["audio", "Audio"], ["files", "Files"] ] as const).map(([key, label]) => (
              <Button key={key} type="button" size="sm" variant={mediaFilter === key ? "default" : "outline"} onClick={() => setMediaFilter(key)}>{label}</Button>
            ))}
          </div>
          {filteredMediaMessages.length ? (
            <div className="scroll-slim grid max-h-[65vh] grid-cols-2 gap-3 overflow-y-auto pr-1 sm:grid-cols-3">
              {filteredMediaMessages.map((message) => (
                <div key={message.id} className="min-w-0 overflow-hidden rounded-xl border border-border p-2">
                  <MessageAttachment
                    path={message.attachment_url!}
                    mime={message.attachment_type}
                    name={message.attachment_name}
                    gallery={imageGallery}
                  />
                  <p className="mt-2 truncate text-xs text-muted-foreground">{message.attachment_name ?? t("chat.attachment")}</p>
                  <p className="mt-0.5 text-[10px] text-muted-foreground">{formatTime(message.created_at)}</p>
                </div>
              ))}
            </div>
          ) : (
            <p className="py-10 text-center text-sm text-muted-foreground">{t("chat.noSharedMedia")}</p>
          )}
        </DialogContent>
      </Dialog>
      <Dialog open={scheduledOpen} onOpenChange={setScheduledOpen}>
        <DialogContent className="max-h-[80dvh] w-[calc(100vw-1rem)] overflow-hidden sm:max-w-lg">
          <DialogHeader>
            <DialogTitle>Scheduled messages</DialogTitle>
            <DialogDescription>Pending messages are sent by the server, even when your browser is closed.</DialogDescription>
          </DialogHeader>
          {scheduledMessages.length ? (
            <div className="scroll-slim max-h-[55dvh] space-y-2 overflow-y-auto overscroll-contain">
              {scheduledMessages.map((item) => (
                <div key={item.id} className="flex items-start gap-3 rounded-xl border border-border p-3">
                  <Clock className="mt-0.5 size-4 shrink-0 text-primary" />
                  <div className="min-w-0 flex-1">
                    <p className="whitespace-pre-wrap break-words text-sm">{item.content?.replace(SILENT_MESSAGE_PREFIX, "") || item.attachment_name || "Attachment"}</p>
                    <p className="mt-1 text-xs text-muted-foreground">{new Date(item.send_at).toLocaleString()}</p>
                  </div>
                  <Button size="sm" variant="ghost" onClick={() => void cancelScheduledMessage(item)}>Cancel</Button>
                </div>
              ))}
            </div>
          ) : (
            <p className="py-8 text-center text-sm text-muted-foreground">No pending scheduled messages in this chat.</p>
          )}
        </DialogContent>
      </Dialog>
      {chat.type !== "direct" ? (
        <GroupProfileDialog
          open={infoOpen}
          onOpenChange={setInfoOpen}
          chat={chat}
          members={members}
          profiles={Object.fromEntries(profiles)}
          onChanged={() => void load()}
        />
      ) : null}

      <div className="xgram-chat-content flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden">
      {searchOpen ? (
        <div className="xgram-glass-subbar border-b border-border bg-card/60 px-3 py-2">
          <Input
            autoFocus
            value={search}
            onChange={(event) => setSearch(event.target.value)}
            placeholder={t("chat.searchInChat")}
            className="rounded-full"
          />
        </div>
      ) : null}

      {selectedMessageIds.length > 0 ? (
        <div className="xgram-selected-messages-bar flex items-center justify-between border-b border-border bg-card/80 px-3 py-2">
          <span className="text-sm font-medium">{selectedMessageIds.length} selected</span>
          <div className="flex gap-2">
            <Button size="sm" variant="outline" onClick={() => openForward(messages.filter((message) => selectedMessageIds.includes(message.id)))}><Share2 className="mr-1 size-4" />Forward</Button>
            <Button size="sm" variant="outline" onClick={() => void copySelectedMessages()}>{t("chat.copySelected")}</Button>
            <Button size="sm" variant="destructive" onClick={() => void deleteSelectedMessages()}>{t("chat.deleteMine")}</Button>
            <Button size="sm" variant="ghost" onClick={() => setSelectedMessageIds([])}>Cancel</Button>
          </div>
        </div>
      ) : null}
      <div ref={messageCanvasRef} onScroll={(event) => { const element = event.currentTarget; shouldAutoScrollRef.current = element.scrollHeight - element.scrollTop - element.clientHeight < 140; }} className="xgram-message-canvas scroll-slim flex min-h-0 flex-1 flex-col gap-2 overflow-y-auto py-4">
        {hasMoreMessages && !search.trim() ? (
          <div className="flex justify-center px-3 pb-2">
            <Button size="sm" variant="outline" disabled={loadingOlderMessages} onClick={() => void loadOlderMessages()}>
              {loadingOlderMessages ? <Loader2 className="mr-2 size-4 animate-spin" /> : null}
              {loadingOlderMessages ? "Loading older messages…" : "Load older messages"}
            </Button>
          </div>
        ) : null}
        {visibleMessages.length === 0 ? (
          <p className="mt-10 text-center text-sm text-muted-foreground">
            {search ? t("chat.noSearchResults") : t("chat.noMessages")}
          </p>
        ) : (
          visibleMessages.map((message, index) => {
            const previous = visibleMessages[index - 1];
            const own = message.sender_id === user?.id;
            const grouped: ReactionSummary[] = Object.values(
              reactions
                .filter((r) => r.message_id === message.id && !r.emoji.startsWith("poll:"))
                .reduce<Record<string, ReactionSummary>>((acc, r) => {
                  const entry = acc[r.emoji] ?? { emoji: r.emoji, count: 0, mine: false };
                  entry.count += 1;
                  if (r.user_id === user?.id) entry.mine = true;
                  acc[r.emoji] = entry;
                  return acc;
                }, {}),
            );

            return (
              <MessageBubble
                key={message.id}
                message={message}
                sender={live(profiles.get(message.sender_id) ?? null)}
                own={own}
                status={messageStatus(message)}
                showAvatar={previous?.sender_id !== message.sender_id}
                replyTo={messages.find((m) => m.id === message.reply_to) ?? null}
                reactions={grouped}
                onReply={setReplyTo}
                onEdit={setEditing}
                onDelete={(m) => void remove(m)}
                onDeleteForMe={(m) => void hideMessageForMe(m)}
                onPin={(m) => void pin(m)}
                onReact={(m, emoji) => void react(m, emoji)}
                onSave={(m) => void saveMessage(m)}
                onForward={(m) => openForward([m])}
                selected={selectedMessageIds.includes(message.id)}
                onSelect={toggleMessageSelection}
                imageGallery={imageGallery}
                userId={user?.id ?? ""}
                pollVotes={reactions.filter((reaction) => reaction.message_id === message.id && reaction.emoji.startsWith("poll:")) as PollVote[]}
                onVotePoll={(pollMessage, optionIndex) => void votePoll(pollMessage, optionIndex)}
              />
            );
          })
        )}
        <div ref={bottomRef} />
      </div>

      </div>

      <Composer
        onSend={send}
        onScheduleMessage={scheduleMessage}
        onCreatePoll={createPoll}
        onTyping={broadcastTyping}
        onRecordingChange={handleRecordingChange}
        replyTo={replyTo}
        onCancelReply={() => setReplyTo(null)}
        editing={editing}
        onCancelEdit={() => setEditing(null)}
      />
    </div>
  );
}

function cnPresence(isActivity: boolean, isOnlineNow: boolean) {
  const base = "flex items-center gap-1.5 truncate text-xs";
  if (isActivity) return `${base} text-primary`;
  return `${base} ${isOnlineNow ? "text-success" : "text-muted-foreground"}`;
}
