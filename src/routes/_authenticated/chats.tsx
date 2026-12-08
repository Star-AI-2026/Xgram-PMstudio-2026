import { createFileRoute, Outlet, useRouterState } from "@tanstack/react-router";
import { useEffect } from "react";

import { ChatSidebar } from "@/components/chat/ChatSidebar";
import { useChats } from "@/lib/useChats";
import { cn } from "@/lib/utils";

export const Route = createFileRoute("/_authenticated/chats")({
  head: () => ({
    meta: [
      { title: "Chats — Xgram" },
      { name: "description", content: "Your Xgram conversations, groups and channels in one place." },
      { property: "og:title", content: "Chats — Xgram" },
      { property: "og:description", content: "Your Xgram conversations, groups and channels in one place." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: ChatsLayout,
});

function ChatsLayout() {
  const { summaries, loading, refresh } = useChats();
  const pathname = useRouterState({ select: (state) => state.location.pathname });
  const activeChatId = pathname.startsWith("/chats/") ? pathname.split("/")[2] : undefined;

  // The messenger is an app-like full-screen surface. Prevent the document
  // itself from scrolling; only the chat list and message canvas may scroll.
  useEffect(() => {
    const html = document.documentElement;
    const body = document.body;
    const previous = {
      htmlOverflow: html.style.overflow,
      bodyOverflow: body.style.overflow,
      htmlHeight: html.style.height,
      bodyHeight: body.style.height,
    };
    html.classList.add("xgram-chat-route");
    html.style.overflow = "hidden";
    body.style.overflow = "hidden";
    html.style.height = "100%";
    body.style.height = "100%";
    window.scrollTo({ top: 0, left: 0, behavior: "instant" });
    return () => {
      html.classList.remove("xgram-chat-route");
      html.style.overflow = previous.htmlOverflow;
      body.style.overflow = previous.bodyOverflow;
      html.style.height = previous.htmlHeight;
      body.style.height = previous.bodyHeight;
    };
  }, []);

  // A previous scrollIntoView() could have moved the document. Reset the
  // document viewport whenever the selected conversation changes.
  useEffect(() => {
    window.scrollTo({ top: 0, left: 0, behavior: "instant" });
    document.documentElement.scrollTop = 0;
    document.body.scrollTop = 0;
  }, [activeChatId]);

  return (
    <div className="xgram-messenger-shell flex h-[100dvh] w-full overflow-hidden bg-background">
      <div
        className={cn(
          "xgram-sidebar-pane h-full min-h-0 w-full min-w-0 overflow-hidden border-r border-border md:w-80 lg:w-96",
          activeChatId ? "hidden md:block" : "block",
        )}
      >
        <ChatSidebar
          summaries={summaries}
          loading={loading}
          activeChatId={activeChatId}
          onRefresh={() => void refresh()}
        />
      </div>
      <div className={cn("xgram-chat-pane flex h-full min-h-0 min-w-0 flex-1 flex-col overflow-hidden", activeChatId ? "flex" : "hidden md:flex")}>
        <Outlet />
      </div>
    </div>
  );
}
