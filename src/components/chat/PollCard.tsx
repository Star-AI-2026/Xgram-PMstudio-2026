import { useEffect, useState } from "react";
import { BarChart3, Check } from "lucide-react";
import { Button } from "@/components/ui/button";
import type { Message } from "@/lib/xgram";
import { supabase } from "@/integrations/supabase/client";

export const POLL_PREFIX = "__XGRAM_POLL__:";
export type PollData = { question: string; options: string[]; multiple: boolean; anonymous: boolean; quiz?: boolean; correctOption?: number };
export type PollVote = { id: string; message_id: string; user_id: string; emoji: string };

export function parsePoll(content: string | null): PollData | null {
  if (!content?.startsWith(POLL_PREFIX)) return null;
  try {
    const value = JSON.parse(content.slice(POLL_PREFIX.length)) as PollData;
    if (!value.question || !Array.isArray(value.options) || value.options.length < 2) return null;
    return value;
  } catch { return null; }
}

export function PollCard({ message, userId, votes, onVote }: { message: Message; userId: string; votes: PollVote[]; onVote: (index: number) => void }) {
  const poll = parsePoll(message.content);
  if (!poll) return null;
  const mine = votes.filter((vote) => vote.user_id === userId).map((vote) => Number(vote.emoji.slice(5)));
  const total = votes.length;
  const counts = poll.options.map((_, index) => votes.filter((vote) => vote.emoji === `poll:${index}`).length);
  const [quizResult, setQuizResult] = useState<{ correct: boolean; correctOption: number } | null>(null);

  useEffect(() => {
    if (!poll.quiz || !mine.length || typeof poll.correctOption === "number") {
      setQuizResult(null);
      return;
    }
    let active = true;
    void supabase.rpc("get_quiz_vote_result", { _message_id: message.id }).then(({ data, error }) => {
      if (!active || error || !data) return;
      setQuizResult(data as { correct: boolean; correctOption: number });
    });
    return () => { active = false; };
  }, [message.id, poll.quiz, poll.correctOption, mine.length, userId]);

  const revealedCorrectOption = typeof poll.correctOption === "number"
    ? poll.correctOption
    : quizResult?.correctOption;
  return <section className="min-w-[220px] space-y-3 rounded-xl border border-border/70 bg-background/35 p-3 sm:min-w-[280px]">
    <div className="flex items-center gap-2"><BarChart3 className="size-4 text-primary" /><p className="text-sm font-semibold">{poll.question}</p></div>
    <div className="space-y-2">{poll.options.map((option, index) => {
      const count = counts[index] ?? 0; const percent = total ? Math.round(count / total * 100) : 0; const selected = mine.includes(index); const revealed = Boolean(poll.quiz && mine.length && revealedCorrectOption !== undefined); const correct = revealed && revealedCorrectOption === index;
      return <button key={index} type="button" disabled={Boolean(poll.quiz && mine.length)} onClick={() => onVote(index)} className={`relative w-full overflow-hidden rounded-lg border px-3 py-2 text-left text-sm ${correct ? "border-emerald-500 bg-emerald-500/10" : selected ? "border-primary bg-primary/10" : "border-border bg-card/60 hover:bg-accent"}`}>
        <span className="absolute inset-y-0 left-0 bg-primary/10 transition-all" style={{ width: `${percent}%` }} />
        <span className="relative flex items-center justify-between gap-2"><span className="flex min-w-0 items-center gap-2">{correct ? <Check className="size-3.5 text-emerald-500" /> : selected ? <Check className="size-3.5 text-primary" /> : null}<span className="break-words">{option}</span></span><span className="shrink-0 text-xs text-muted-foreground">{percent}% · {count}</span></span>
      </button>;
    })}</div>
    <div className="flex items-center justify-between text-[11px] text-muted-foreground"><span>{total} vote{total === 1 ? "" : "s"} · {poll.quiz ? "Quiz" : poll.multiple ? "Multiple answers" : "Single answer"}</span><span>{poll.anonymous ? "Anonymous" : "Public"}</span></div>
    <p className="text-[10px] text-muted-foreground">{poll.quiz ? (mine.length ? (revealedCorrectOption !== undefined ? (mine[0] === revealedCorrectOption ? "Correct answer!" : `Correct answer: ${poll.options[revealedCorrectOption]}`) : "Answer recorded.") : "Choose one answer. Your answer cannot be changed.") : `Tap an option to ${poll.multiple ? "toggle your vote" : "vote or change your answer"}.`}</p>
  </section>;
}
