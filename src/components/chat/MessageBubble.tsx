import { useState, type ReactNode } from "react";
import { Check, CheckCheck, Pencil, Pin, Reply, SmilePlus, Trash2, Copy, MoreVertical, BadgeCheck, BookmarkPlus, CheckCircle2, Share2 } from "lucide-react";
import { toast } from "sonner";

import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import { Button } from "@/components/ui/button";
import { UserAvatar } from "@/components/UserAvatar";
import { MessageAttachment } from "@/components/chat/MessageAttachment";
import { cn } from "@/lib/utils";
import { formatTime, type Message, type Profile } from "@/lib/xgram";
import { usePresence } from "@/lib/presence";
import { PollCard, type PollVote } from "@/components/chat/PollCard";

function SpoilerText({ children }: { children: string }) {
  const [revealed, setRevealed] = useState(false);
  return (
    <button
      type="button"
      onClick={() => setRevealed((value) => !value)}
      aria-label={revealed ? "Hide spoiler" : "Reveal spoiler"}
      className={cn(
        "rounded px-0.5 transition-[filter,background-color]",
        revealed ? "bg-muted/50" : "bg-foreground/80 text-transparent blur-[5px] hover:blur-[3px]",
      )}
    >
      {children}
    </button>
  );
}

function renderLinkedText(value: string, keyPrefix: string) {
  const nodes: ReactNode[] = [];
  const matcher = /https?:\/\/[^\s<>"']+/gi;
  let cursor = 0;
  let match: RegExpExecArray | null;

  while ((match = matcher.exec(value)) !== null) {
    const raw = match[0];
    const href = raw.replace(/[),.!?;:]+$/g, "");
    if (!href) continue;

    let safeUrl: URL | null = null;
    try {
      const parsed = new URL(href);
      if (parsed.protocol === "http:" || parsed.protocol === "https:") safeUrl = parsed;
    } catch {
      // Invalid URLs remain ordinary text.
    }
    if (!safeUrl) continue;

    if (match.index > cursor) nodes.push(value.slice(cursor, match.index));
    nodes.push(
      <a
        key={keyPrefix + "-link-" + match.index}
        href={safeUrl.href}
        target="_blank"
        rel="noopener noreferrer nofollow"
        className="break-all text-primary underline decoration-primary/40 underline-offset-2 hover:decoration-primary"
      >
        {href}
      </a>,
    );
    const trailing = raw.slice(href.length);
    if (trailing) nodes.push(trailing);
    cursor = match.index + raw.length;
  }

  if (cursor < value.length) nodes.push(value.slice(cursor));
  return nodes.length ? nodes : value;
}

function FormattedMessageText({ text }: { text: string }) {
  const tokens = text.split(/(\*\*[^*]+\*\*|\*[^*]+\*|__[^_]+__|\u0060[^\u0060]+\u0060|\|\|[^|]+\|\|)/g);
  return (
    <>
      {tokens.map((part, index) => {
        if (part.startsWith("**") && part.endsWith("**")) return <strong key={index}>{renderLinkedText(part.slice(2, -2), "bold-" + index)}</strong>;
        if (part.startsWith("__") && part.endsWith("__")) return <u key={index}>{renderLinkedText(part.slice(2, -2), "underline-" + index)}</u>;
        if (part.startsWith("*") && part.endsWith("*")) return <em key={index}>{renderLinkedText(part.slice(1, -1), "italic-" + index)}</em>;
        if (part.startsWith("\u0060") && part.endsWith("\u0060")) return <code key={index} className="rounded bg-black/10 px-1 py-0.5 font-mono text-[0.9em]">{part.slice(1, -1)}</code>;
        if (part.startsWith("||") && part.endsWith("||")) return <SpoilerText key={index}>{part.slice(2, -2)}</SpoilerText>;
        return <span key={index}>{renderLinkedText(part, "text-" + index)}</span>;
      })}
    </>
  );
}

export type ReactionSummary = { emoji: string; count: number; mine: boolean };

const QUICK_REACTIONS = ["👍", "❤️", "🔥", "😂", "🙏", "🎉"];

export type MessageStatus = "sent" | "delivered" | "read";

export function MessageBubble({
  message,
  sender,
  own,
  status,
  showAvatar,
  replyTo,
  reactions,
  onReply,
  onEdit,
  onDelete,
  onDeleteForMe,
  onPin,
  onReact,
  onSave,
  onForward,
  selected,
  onSelect,
  imageGallery,
  userId,
  pollVotes,
  onVotePoll,
}: {
  message: Message;
  sender: Profile | null;
  own: boolean;
  status: MessageStatus;
  showAvatar: boolean;
  replyTo: Message | null;
  reactions: ReactionSummary[];
  onReply: (message: Message) => void;
  onEdit: (message: Message) => void;
  onDelete: (message: Message) => void;
  onDeleteForMe: (message: Message) => void;
  onPin: (message: Message) => void;
  onReact: (message: Message, emoji: string) => void;
  onSave: (message: Message) => void;
  onForward: (message: Message) => void;
  selected: boolean;
  onSelect: (message: Message) => void;
  imageGallery: { path: string; name: string | null }[];
  userId: string;
  pollVotes: PollVote[];
  onVotePoll: (message: Message, optionIndex: number) => void;
}) {
  const deleted = Boolean(message.deleted_at);
  const { live } = usePresence();
  const freshSender = live(sender);
  const silentMessage = Boolean(message.content?.startsWith("__XGRAM_SILENT__:"));
  const visibleContent = silentMessage ? message.content?.slice("__XGRAM_SILENT__:".length) : message.content;

  return (
    <div className={cn("group flex w-full items-center gap-2 px-3", own ? "flex-row-reverse" : "flex-row", selected && "rounded-xl bg-primary/5")}>
      <Button size="icon" variant={selected ? "secondary" : "ghost"} className="size-7 shrink-0 opacity-60 transition-opacity md:opacity-0 md:group-hover:opacity-100 md:focus:opacity-100" onClick={() => onSelect(message)} aria-label={selected ? "Deselect message" : "Select message"}><CheckCircle2 className={cn("size-4", selected && "text-primary")} /></Button>
      <div className="w-8 shrink-0">
        {!own && showAvatar ? (
          <UserAvatar
            name={freshSender?.display_name ?? "Unknown"}
            src={freshSender?.avatar_url}
            className="size-8"
          />
        ) : null}
      </div>

      <div className={cn("flex max-w-[min(78%,34rem)] flex-col gap-1", own ? "items-end" : "items-start")}>
        {!own && showAvatar ? (
          <span className="flex items-center gap-1 px-1 text-xs font-medium text-muted-foreground">
            {freshSender?.display_name ?? "Unknown"}
            {freshSender?.is_verified ? <BadgeCheck className="size-3.5 text-primary" aria-label="Verified" /> : null}
          </span>
        ) : null}

        <div
          className={cn(
            "xgram-message-bubble animate-bubble-in relative rounded-2xl px-3 py-2 shadow-soft",
            selected && "ring-2 ring-primary ring-offset-2 ring-offset-chat-canvas",
            own
              ? "xgram-message-own rounded-br-md bg-bubble-out text-bubble-out-foreground"
              : "xgram-message-incoming rounded-bl-md bg-bubble-in text-bubble-in-foreground",
            deleted && "opacity-70 italic",
          )}
        >
          {replyTo && !deleted ? (
            <div
              className={cn(
                "mb-1 rounded-lg border-l-2 px-2 py-1 text-xs",
                own ? "border-primary-foreground/60 bg-black/10" : "border-primary bg-black/5",
              )}
            >
              <span className="line-clamp-2 opacity-80">
                {replyTo.deleted_at ? "Deleted message" : (replyTo.content ?? "Attachment")}
              </span>
            </div>
          ) : null}

          {deleted ? (
            <p className="text-sm">This message was deleted</p>
          ) : (
            <>
              {message.attachment_url ? (
                <div className="mb-1">
                  <MessageAttachment
                    path={message.attachment_url}
                    mime={message.attachment_type}
                    name={message.attachment_name}
                    gallery={imageGallery}
                  />
                </div>
              ) : null}
              {visibleContent?.startsWith("__XGRAM_POLL__:") ? (
                <PollCard message={message} userId={userId} votes={pollVotes} onVote={(index) => onVotePoll(message, index)} />
              ) : message.content ? (
                <p className="text-sm whitespace-pre-wrap break-words"><FormattedMessageText text={visibleContent ?? ""} /></p>
              ) : null}
            </>
          )}

          <span
            className={cn(
              "mt-1 flex items-center justify-end gap-1 text-[10px]",
              own ? "text-primary-foreground/80" : "text-muted-foreground",
            )}
          >
            {message.is_pinned ? <Pin className="size-3" /> : null}
            {silentMessage ? <span title="Sent silently" aria-label="Sent silently">· silent</span> : null}
            {message.edited_at && !deleted ? <span>edited</span> : null}
            {formatTime(message.created_at)}
            {own && !deleted ? (
              status === "sent" ? (
                <Check className="size-3.5 opacity-70" aria-label="Sent" />
              ) : (
                <CheckCheck
                  className={cn("size-3.5", status === "read" ? "text-read-receipt" : "opacity-70")}
                  aria-label={status === "read" ? "Read" : "Delivered"}
                />
              )
            ) : null}
          </span>
        </div>

        {reactions.length ? (
          <div className={cn("flex flex-wrap gap-1", own ? "justify-end" : "justify-start")}>
            {reactions.map((reaction) => (
              <button
                key={reaction.emoji}
                type="button"
                onClick={() => onReact(message, reaction.emoji)}
                className={cn(
                  "rounded-full border px-2 py-0.5 text-xs transition-colors",
                  reaction.mine
                    ? "border-primary bg-primary/15 text-foreground"
                    : "border-border bg-card text-muted-foreground hover:bg-accent",
                )}
              >
                {reaction.emoji} {reaction.count}
              </button>
            ))}
          </div>
        ) : null}
      </div>

      {!deleted ? (
        <div className="self-center opacity-0 transition-opacity group-hover:opacity-100 focus-within:opacity-100">
          <DropdownMenu>
            <DropdownMenuTrigger asChild>
              <Button size="icon" variant="ghost" className="size-7" aria-label="Message actions">
                <MoreVertical className="size-4" />
              </Button>
            </DropdownMenuTrigger>
            <DropdownMenuContent align={own ? "end" : "start"} className="w-48">
              <div className="flex justify-between px-2 py-1.5">
                {QUICK_REACTIONS.map((emoji) => (
                  <button
                    key={emoji}
                    type="button"
                    className="rounded-md px-1 text-lg transition-transform hover:scale-125"
                    onClick={() => onReact(message, emoji)}
                  >
                    {emoji}
                  </button>
                ))}
              </div>
              <DropdownMenuSeparator />
              <DropdownMenuItem onClick={() => onReply(message)}>
                <Reply className="size-4" /> Reply
              </DropdownMenuItem>
              <DropdownMenuItem onClick={() => onSave(message)}>
                <BookmarkPlus className="size-4" /> Save to Saved Messages
              </DropdownMenuItem>
              <DropdownMenuItem onClick={() => onForward(message)}>
                <Share2 className="size-4" /> Forward
              </DropdownMenuItem>
              <DropdownMenuItem
                onClick={() => {
                  void navigator.clipboard.writeText(message.content ?? "");
                  toast.success("Copied to clipboard");
                }}
              >
                <Copy className="size-4" /> Copy
              </DropdownMenuItem>
              <DropdownMenuItem onClick={() => onPin(message)}>
                <Pin className="size-4" /> {message.is_pinned ? "Unpin" : "Pin"}
              </DropdownMenuItem>
              <DropdownMenuItem className="text-destructive focus:text-destructive" onClick={() => onDeleteForMe(message)}>
                <Trash2 className="size-4" /> Delete for me
              </DropdownMenuItem>
              {own ? (
                <>
                  <DropdownMenuItem onClick={() => onEdit(message)}>
                    <Pencil className="size-4" /> Edit
                  </DropdownMenuItem>
                  <DropdownMenuItem className="text-destructive focus:text-destructive" onClick={() => onDelete(message)}>
                    <Trash2 className="size-4" /> Delete for everyone
                  </DropdownMenuItem>
                </>
              ) : (
                <DropdownMenuItem onClick={() => onReact(message, "👍")}>
                  <SmilePlus className="size-4" /> React 👍
                </DropdownMenuItem>
              )}
            </DropdownMenuContent>
          </DropdownMenu>
        </div>
      ) : (
        <div className="w-7" />
      )}
    </div>
  );
}
