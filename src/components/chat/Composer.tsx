import { useEffect, useRef, useState } from "react";
import { BarChart3, Bold, Clock, Code, EyeOff, Italic, Loader2, Mic, Paperclip, Send, Square, Underline, VolumeX, X } from "lucide-react";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import { Popover, PopoverContent, PopoverTrigger } from "@/components/ui/popover";
import { Progress } from "@/components/ui/progress";
import { AttachmentSheet } from "@/components/chat/AttachmentSheet";
import { useI18n } from "@/lib/i18n";
import { formatBytes } from "@/lib/media";
import { cn } from "@/lib/utils";
import type { Message } from "@/lib/xgram";

function defaultScheduleValue() {
  const local = new Date(Date.now() + 15 * 60 * 1000);
  local.setSeconds(0, 0);
  return new Date(local.getTime() - local.getTimezoneOffset() * 60_000).toISOString().slice(0, 16);
}

const EMOJIS = [
  "😀","😂","😍","😎","🤔","😴","👍","🙏","🔥","🎉","❤️","✨","💡","✅","🚀","📎","🎧","📷","😅","😇",
];

export function Composer({
  onSend,
  onTyping,
  onRecordingChange,
  replyTo,
  onCancelReply,
  editing,
  onCancelEdit,
  disabled,
  onCreatePoll,
  onScheduleMessage,
}: {
  onSend: (payload: { content: string; file?: File | undefined; silent?: boolean; onUploadProgress?: (percent: number) => void; signal?: AbortSignal }) => Promise<void>;
  onTyping: () => void;
  onRecordingChange?: ((recording: boolean) => void) | undefined;
  replyTo: Message | null;
  onCancelReply: () => void;
  editing: Message | null;
  onCancelEdit: () => void;
  disabled?: boolean | undefined;
  onCreatePoll?: (payload: { question: string; options: string[]; multiple: boolean; anonymous: boolean; quiz?: boolean; correctOption?: number }) => Promise<void>;
  onScheduleMessage?: (payload: {
    content: string;
    file?: File;
    silent: boolean;
    sendAt: string;
    replyTo: string | null;
    onUploadProgress?: (percent: number) => void;
    signal?: AbortSignal;
  }) => Promise<void>;
}) {
  const { t } = useI18n();
  const [value, setValue] = useState("");
  const [file, setFile] = useState<File | null>(null);
  const [sending, setSending] = useState(false);
  const [uploadProgress, setUploadProgress] = useState<number | null>(null);
  const [uploadFailed, setUploadFailed] = useState(false);
  const uploadAbortRef = useRef<AbortController | null>(null);
  const [recording, setRecording] = useState(false);
  const [seconds, setSeconds] = useState(0);
  const [pollOpen, setPollOpen] = useState(false); 
  const [scheduleOpen, setScheduleOpen] = useState(false);
  const [scheduleAt, setScheduleAt] = useState(defaultScheduleValue);
  const [pollQuestion, setPollQuestion] = useState("");
  const [pollOptions, setPollOptions] = useState(["", ""]);
  const [pollMultiple, setPollMultiple] = useState(false);
  const [pollQuiz, setPollQuiz] = useState(false);
  const [correctOption, setCorrectOption] = useState(0);
  const [pollSending, setPollSending] = useState(false);
  const [silent, setSilent] = useState(false);
  const [attachmentOpen, setAttachmentOpen] = useState(false);
  const textareaRef = useRef<HTMLTextAreaElement>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const recorderRef = useRef<MediaRecorder | null>(null);

  useEffect(() => {
    if (editing) {
      setValue(editing.content ?? "");
      textareaRef.current?.focus();
    }
  }, [editing]);

  useEffect(() => {
    if (!recording) return;
    const timer = setInterval(() => setSeconds((s) => s + 1), 1000);
    return () => clearInterval(timer);
  }, [recording]);

  // Tell the other side when recording starts and stops, and always clear it on unmount.
  useEffect(() => {
    onRecordingChange?.(recording);
  }, [recording, onRecordingChange]);

  useEffect(
    () => () => {
      try {
        recorderRef.current?.stop();
      } catch {
        // recorder already stopped
      }
      onRecordingChange?.(false);
    },
    [onRecordingChange],
  );

  const applyFormat = (prefix: string, suffix = prefix) => {
    const textarea = textareaRef.current;
    const start = textarea?.selectionStart ?? value.length;
    const end = textarea?.selectionEnd ?? value.length;
    const selected = value.slice(start, end);
    const content = selected || "text";
    const next = `${value.slice(0, start)}${prefix}${content}${suffix}${value.slice(end)}`;
    setValue(next);
    const selectionStart = start + prefix.length;
    const selectionEnd = selectionStart + content.length;
    requestAnimationFrame(() => {
      textarea?.focus();
      textarea?.setSelectionRange(selectionStart, selectionEnd);
    });
  };

  const submit = async () => {
    if (sending || disabled) return;
    if (!value.trim() && !file) return;
    setSending(true);
    setUploadFailed(false);
    setUploadProgress(file ? 0 : null);
    const uploadController = file ? new AbortController() : null;
    uploadAbortRef.current = uploadController;
    try {
      await onSend({
        content: value.trim(),
        file: file ?? undefined,
        silent,
        onUploadProgress: file ? setUploadProgress : undefined,
        signal: uploadController?.signal,
      });
      setValue("");
      setFile(null);
      setUploadProgress(null);
      setUploadFailed(false);
    } catch (error) {
      if ((error as Error).name === "AbortError") {
        toast.info("Upload cancelled. Your file is still selected.");
      } else {
        setUploadFailed(Boolean(file));
        toast.error("Message not sent", { description: (error as Error).message });
      }
      setUploadProgress(null);
    } finally {
      uploadAbortRef.current = null;
      setSending(false);
    }
  };

  const submitPoll = async () => {
    const question = pollQuestion.trim();
    const options = pollOptions.map((option) => option.trim()).filter(Boolean);
    if (!question || options.length < 2 || options.length > 10 || !onCreatePoll || pollSending) return;
    setPollSending(true);
    try {
      const correctAnswer = pollOptions[correctOption]?.trim();
      const correctIndex = pollQuiz ? options.indexOf(correctAnswer ?? "") : undefined;
      if (pollQuiz && (correctIndex === undefined || correctIndex < 0)) { toast.error("Choose the correct answer"); return; }
      await onCreatePoll({ question, options, multiple: pollQuiz ? false : pollMultiple, anonymous: false, quiz: pollQuiz, correctOption: correctIndex });
      setPollQuestion(""); setPollOptions(["", ""]); setPollMultiple(false); setPollQuiz(false); setCorrectOption(0); setPollOpen(false);
    } catch (error) {
      toast.error("Poll could not be created", { description: (error as Error).message });
    } finally { setPollSending(false); }
  };

  const submitScheduled = async () => {
    if (!onScheduleMessage || sending || disabled || (!value.trim() && !file)) return;
    const scheduledDate = new Date(scheduleAt);
    if (!Number.isFinite(scheduledDate.getTime()) || scheduledDate.getTime() <= Date.now() + 30_000) {
      toast.error("Choose a time at least 30 seconds in the future.");
      return;
    }

    setSending(true);
    setUploadFailed(false);
    setUploadProgress(file ? 0 : null);
    const uploadController = file ? new AbortController() : null;
    uploadAbortRef.current = uploadController;
    try {
      await onScheduleMessage({
        content: value.trim(),
        file: file ?? undefined,
        silent,
        sendAt: scheduledDate.toISOString(),
        replyTo: replyTo?.id ?? null,
        onUploadProgress: file ? setUploadProgress : undefined,
        signal: uploadController?.signal,
      });
      setValue("");
      setFile(null);
      setUploadProgress(null);
      setUploadFailed(false);
      setScheduleOpen(false);
      toast.success("Message scheduled.");
    } catch (error) {
      if ((error as Error).name === "AbortError") {
        toast.info("Upload cancelled. Your file is still selected.");
      } else {
        setUploadFailed(Boolean(file));
        toast.error("Message could not be scheduled", { description: (error as Error).message });
      }
      setUploadProgress(null);
    } finally {
      uploadAbortRef.current = null;
      setSending(false);
    }
  };

  const startRecording = async () => {
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      const recorder = new MediaRecorder(stream);
      const chunks: BlobPart[] = [];
      recorder.ondataavailable = (event) => chunks.push(event.data);
      recorder.onstop = () => {
        stream.getTracks().forEach((track) => track.stop());
        const blob = new Blob(chunks, { type: "audio/webm" });
        setFile(new File([blob], `voice-${Date.now()}.webm`, { type: "audio/webm" }));
        setRecording(false);
      };
      recorderRef.current = recorder;
      recorder.start();
      setSeconds(0);
      setRecording(true);
    } catch {
      toast.error("Microphone unavailable", { description: "Allow microphone access to record voice notes." });
    }
  };

  return (
    <div className="composer-shell">
      {replyTo || editing ? (
        <div className="flex items-center gap-2 border-b border-border px-4 py-2 text-xs">
          <span className="font-medium text-primary">{editing ? "Editing" : "Replying to"}</span>
          <span className="min-w-0 flex-1 truncate text-muted-foreground">
            {(editing ?? replyTo)?.content ?? t("chat.attachment")}
          </span>
          <Button
            size="icon"
            variant="ghost"
            className="size-6"
            onClick={() => {
              if (editing) {
                onCancelEdit();
                setValue("");
              } else {
                onCancelReply();
              }
            }}
            aria-label={t("common.cancel")}
          >
            <X className="size-3.5" />
          </Button>
        </div>
      ) : null}

      {file ? (
        <div className="flex items-center gap-2 border-b border-border px-4 py-2 text-xs">
          <Paperclip className="size-3.5 text-primary" />
          <span className="min-w-0 flex-1 truncate">{file.name}</span>
          <span className="text-muted-foreground">{formatBytes(file.size)}</span>
          {uploadFailed ? <Button type="button" size="sm" variant="outline" className="h-7" onClick={() => void submit()}>Retry upload</Button> : null}
          {sending ? <Button type="button" size="icon" variant="ghost" className="size-6" onClick={() => uploadAbortRef.current?.abort()} aria-label="Cancel upload"><X className="size-3.5" /></Button> : null}
          <Button size="icon" variant="ghost" className="size-6" onClick={() => setFile(null)} disabled={sending} aria-label="Remove file">
            <X className="size-3.5" />
          </Button>
        </div>
      ) : null}

      {sending && file ? <div className="relative"><Progress value={uploadProgress ?? 0} className="h-1 rounded-none" /><span className="absolute end-2 -top-4 text-[10px] tabular-nums text-muted-foreground">{uploadProgress ?? 0}%</span></div> : null}

      <div className="composer-inner flex items-end gap-1.5">
        <input
          ref={fileInputRef}
          type="file"
          hidden
          onChange={(event) => {
            const selected = event.target.files?.[0];
            if (selected) setFile(selected);
            event.target.value = "";
            setAttachmentOpen(false);
          }}
        />

        <Popover>
          <PopoverTrigger asChild>
            <Button size="icon" variant="ghost" className="size-9 shrink-0" aria-label="Emoji">
              <span className="text-lg">🙂</span>
            </Button>
          </PopoverTrigger>
          <PopoverContent align="start" className="w-64">
            <div className="grid grid-cols-8 gap-1">
              {EMOJIS.map((emoji) => (
                <button
                  key={emoji}
                  type="button"
                  className="rounded-md p-1 text-lg transition-transform hover:scale-125"
                  onClick={() => setValue((prev) => prev + emoji)}
                >
                  {emoji}
                </button>
              ))}
            </div>
          </PopoverContent>
        </Popover>

        <Popover>
          <PopoverTrigger asChild>
            <Button size="icon" variant="ghost" className="size-9 shrink-0" aria-label="Format text" title="Format text">
              <Bold className="size-4" />
            </Button>
          </PopoverTrigger>
          <PopoverContent align="start" className="w-auto p-2">
            <div className="flex items-center gap-1">
              <Button type="button" size="icon" variant="ghost" title="Bold" aria-label="Bold" onClick={() => applyFormat("**")}><Bold className="size-4" /></Button>
              <Button type="button" size="icon" variant="ghost" title="Italic" aria-label="Italic" onClick={() => applyFormat("*")}><Italic className="size-4" /></Button>
              <Button type="button" size="icon" variant="ghost" title="Underline" aria-label="Underline" onClick={() => applyFormat("__")}><Underline className="size-4" /></Button>
              <Button type="button" size="icon" variant="ghost" title="Monospace" aria-label="Monospace" onClick={() => applyFormat("`")}><Code className="size-4" /></Button>
              <Button type="button" size="icon" variant="ghost" title="Spoiler" aria-label="Spoiler" onClick={() => applyFormat("||")}><EyeOff className="size-4" /></Button>
            </div>
          </PopoverContent>
        </Popover>

        {onCreatePoll ? <Button size="icon" variant="ghost" className="size-9 shrink-0" onClick={() => setPollOpen(true)} aria-label="Create poll"><BarChart3 className="size-5" /></Button> : null}

        <Button
          size="icon"
          variant={attachmentOpen ? "secondary" : "ghost"}
          className="size-9 shrink-0"
          onClick={() => setAttachmentOpen(true)}
          aria-label="Open attachments"
          title="Attach media"
        >
          <Paperclip className="size-5" />
        </Button>

        <Textarea
          ref={textareaRef}
          value={recording ? `${t("chat.recording")} ${seconds}s` : value}
          disabled={recording}
          onChange={(event) => {
            setValue(event.target.value);
            onTyping();
          }}
          onKeyDown={(event) => {
            if (event.key === "Enter" && !event.shiftKey) {
              event.preventDefault();
              void submit();
            }
          }}
          placeholder={t("chat.writeMessage")}
          rows={1}
          className={cn(
            "composer-input max-h-40 min-h-11 flex-1 resize-none rounded-[1.4rem] border-border bg-background/80 py-2.5",
            recording && "text-destructive",
          )}
        />

        <Button size="icon" variant={silent ? "secondary" : "ghost"} className={`size-9 shrink-0 ${silent ? "text-primary" : ""}`} onClick={() => setSilent((current) => !current)} aria-label={silent ? "Turn off silent message" : "Send silently"} title={silent ? "Silent message is on" : "Send silently"}><VolumeX className="size-4" /></Button>

        {onScheduleMessage && (value.trim() || file) ? (
          <Button
            size="icon"
            variant="ghost"
            className="size-9 shrink-0"
            disabled={sending}
            onClick={() => { setScheduleAt(defaultScheduleValue()); setScheduleOpen(true); }}
            aria-label="Schedule message"
            title="Schedule message"
          >
            <Clock className="size-4" />
          </Button>
        ) : null}

        {value.trim() || file ? (
          <Button
            size="icon"
            className="size-10 shrink-0 rounded-full"
            onClick={() => void submit()}
            disabled={sending}
            aria-label={t("chat.sendMessage")}
          >
            {sending ? <Loader2 className="size-4 animate-spin" /> : <Send className="size-4 rtl:rotate-180" />}
          </Button>
        ) : (
          <Button
            size="icon"
            variant={recording ? "destructive" : "default"}
            className="size-10 shrink-0 rounded-full"
            onClick={() => (recording ? recorderRef.current?.stop() : void startRecording())}
            aria-label={recording ? "Stop recording" : "Record voice message"}
          >
            {recording ? <Square className="size-4" /> : <Mic className="size-4" />}
          </Button>
        )}
      </div>
      <AttachmentSheet
        open={attachmentOpen}
        onOpenChange={setAttachmentOpen}
        onPickFile={(accept, capture) => {
          if (!fileInputRef.current) return;
          fileInputRef.current.accept = accept;
          if (capture) fileInputRef.current.setAttribute("capture", capture);
          else fileInputRef.current.removeAttribute("capture");
          fileInputRef.current.click();
        }}
        onPoll={() => { setAttachmentOpen(false); setPollOpen(true); }}
        onLocation={(url) => setValue((current) => (current ? current + "\n" : "") + url)}
        onChecklist={() => { setValue((current) => (current ? current + "\n" : "") + "☐ "); setAttachmentOpen(false); textareaRef.current?.focus(); }}
        onArticle={() => { setAttachmentOpen(false); toast.info("Paste a link in the message field to share an article."); textareaRef.current?.focus(); }}
      />
      <Dialog open={pollOpen} onOpenChange={setPollOpen}>
        <DialogContent className="max-w-md">
          <DialogHeader><DialogTitle>Create a poll</DialogTitle><DialogDescription>Ask a question and add at least two options.</DialogDescription></DialogHeader>
          <label className="text-sm font-medium" htmlFor="poll-question">Question</label>
          <input id="poll-question" value={pollQuestion} onChange={(event) => setPollQuestion(event.target.value)} maxLength={240} placeholder="What should we do?" className="h-10 w-full rounded-md border border-input bg-background px-3 text-sm" />
          <div className="space-y-2">
            {pollOptions.map((option, index) => <div key={index} className="flex gap-2"><input value={option} onChange={(event) => setPollOptions((current) => current.map((item, i) => i === index ? event.target.value : item))} maxLength={120} placeholder={`Option ${index + 1}`} className="h-10 min-w-0 flex-1 rounded-md border border-input bg-background px-3 text-sm" /><Button type="button" size="icon" variant="ghost" disabled={pollOptions.length <= 2} onClick={() => setPollOptions((current) => current.filter((_, i) => i !== index))}><X className="size-4" /></Button></div>)}
            {pollOptions.length < 10 ? <Button type="button" size="sm" variant="outline" onClick={() => setPollOptions((current) => [...current, ""])}>Add option</Button> : null}
          </div>
          <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={pollQuiz} onChange={(event) => { setPollQuiz(event.target.checked); if (event.target.checked) setPollMultiple(false); }} /> Quiz mode (one correct answer)</label>
          {pollQuiz ? <div className="space-y-2 rounded-lg border border-border p-3"><p className="text-sm font-medium">Choose the correct answer</p>{pollOptions.map((option, index) => option.trim() ? <label key={index} className="flex items-center gap-2 text-sm"><input type="radio" name="poll-correct-answer" checked={correctOption === index} onChange={() => setCorrectOption(index)} />{option.trim()}</label> : null)}</div> : <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={pollMultiple} onChange={(event) => setPollMultiple(event.target.checked)} /> Allow multiple answers</label>}
          <div className="flex justify-end gap-2"><Button variant="ghost" onClick={() => setPollOpen(false)}>Cancel</Button><Button onClick={() => void submitPoll()} disabled={!pollQuestion.trim() || pollOptions.filter((option) => option.trim()).length < 2 || pollSending}>{pollSending ? <Loader2 className="mr-2 size-4 animate-spin" /> : null}Create poll</Button></div>
        </DialogContent>
      </Dialog>
      <Dialog open={scheduleOpen} onOpenChange={setScheduleOpen}>
        <DialogContent className="max-w-sm">
          <DialogHeader>
            <DialogTitle>Schedule message</DialogTitle>
            <DialogDescription>Choose when Xgram should send this message. It will be delivered even when your browser is closed.</DialogDescription>
          </DialogHeader>
          <label htmlFor="scheduled-send-at" className="text-sm font-medium">Date and time</label>
          <input
            id="scheduled-send-at"
            type="datetime-local"
            value={scheduleAt}
            min={defaultScheduleValue()}
            onChange={(event) => setScheduleAt(event.target.value)}
            className="h-11 w-full rounded-md border border-input bg-background px-3 text-sm"
          />
          <div className="flex justify-end gap-2">
            <Button type="button" variant="ghost" onClick={() => setScheduleOpen(false)} disabled={sending}>Cancel</Button>
            <Button type="button" onClick={() => void submitScheduled()} disabled={sending || !scheduleAt}>
              {sending ? <Loader2 className="size-4 animate-spin" /> : <Clock className="size-4" />}
              Schedule
            </Button>
          </div>
        </DialogContent>
      </Dialog>
    </div>
  );
}
