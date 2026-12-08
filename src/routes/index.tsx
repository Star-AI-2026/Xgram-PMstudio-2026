import { useEffect } from "react";
import { createFileRoute, useNavigate } from "@tanstack/react-router";
import { Loader2 } from "lucide-react";

import { useAuth } from "@/lib/auth";

export const Route = createFileRoute("/")({
  head: () => ({
    meta: [
      { title: "Xgram — Fast, private messaging" },
      {
        name: "description",
        content: "Sign in to Xgram or continue directly to your conversations.",
      },
    ],
  }),
  component: HomeRedirect,
});

function HomeRedirect() {
  const { user, loading } = useAuth();
  const navigate = useNavigate();

  useEffect(() => {
    if (loading) return;
    void navigate({ to: user ? "/chats" : "/auth", replace: true });
  }, [loading, user, navigate]);

  return (
    <main
      className="flex min-h-screen items-center justify-center bg-background"
      aria-busy="true"
      aria-label="Opening Xgram"
    >
      <Loader2 className="size-7 animate-spin text-primary" />
    </main>
  );
}
