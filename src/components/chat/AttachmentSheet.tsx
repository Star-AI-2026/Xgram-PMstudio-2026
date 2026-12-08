import { createPortal } from "react-dom";
import { BarChart3, Camera, Contact, FileText, Image as ImageIcon, ListChecks, MapPin, Music2, Newspaper, Wallet, X } from "lucide-react";
import { toast } from "sonner";

type Props = {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  onPickFile: (accept: string, capture?: string) => void;
  onPoll: () => void;
  onLocation: (url: string) => void;
  onChecklist: () => void;
  onArticle: () => void;
};

export function AttachmentSheet({ open, onOpenChange, onPickFile, onPoll, onLocation, onChecklist, onArticle }: Props) {
  if (!open || typeof document === "undefined") return null;

  const shareLocation = () => {
    if (!navigator.geolocation) {
      toast.error("Location is not supported on this device.");
      return;
    }
    navigator.geolocation.getCurrentPosition(
      ({ coords }) => {
        onLocation("https://maps.google.com/?q=" + coords.latitude + "," + coords.longitude);
        onOpenChange(false);
        toast.success("Location link added to message.");
      },
      () => toast.error("Could not access your location. Check browser permission."),
      { enableHighAccuracy: true, timeout: 10000 },
    );
  };

  const tiles = [
    { label: "Gallery", detail: "Photos & videos", icon: ImageIcon, action: () => onPickFile("image/*") },
    { label: "File", detail: "Documents", icon: FileText, action: () => onPickFile("*/*") },
    { label: "Location", detail: "Share current location", icon: MapPin, action: shareLocation },
    { label: "Article", detail: "Share a link", icon: Newspaper, action: onArticle },
    { label: "Poll", detail: "Poll or quiz", icon: BarChart3, action: onPoll },
    { label: "Contact", detail: "Not available yet", icon: Contact, disabled: true, action: () => {} },
    { label: "Music", detail: "Audio files", icon: Music2, action: () => onPickFile("audio/*") },
    { label: "Checklist", detail: "Start a list", icon: ListChecks, action: onChecklist },
    { label: "Wallet", detail: "Not available yet", icon: Wallet, disabled: true, action: () => {} },
  ];

  return createPortal(
    <div className="xgram-attachment-overlay fixed inset-0 z-[10000]" role="presentation">
      <button
        type="button"
        aria-label="Close attachments"
        onClick={() => onOpenChange(false)}
        className="xgram-attachment-backdrop absolute inset-0 h-full w-full bg-black/30"
      />
      <section
        role="dialog"
        aria-modal="true"
        aria-labelledby="xgram-attachment-title"
        className="xgram-attachment-panel xgram-glass-surface absolute inset-x-0 bottom-0 z-[10001] flex max-h-[min(76dvh,620px)] flex-col overflow-hidden rounded-t-[24px] border border-b-0 border-white/15 bg-background text-foreground shadow-[0_-12px_48px_rgba(0,0,0,0.28)]"
        style={{ position: "absolute", left: 0, right: 0, top: "auto", bottom: 0, width: "100%", maxWidth: "none", paddingBottom: "max(env(safe-area-inset-bottom), 12px)" }}
      >
        <div className="mx-auto mt-3 h-1.5 w-12 shrink-0 rounded-full bg-muted-foreground/40" />
        <div className="flex items-center justify-between px-5 pb-3 pt-4">
          <h2 id="xgram-attachment-title" className="text-base font-semibold">Attach</h2>
          <button type="button" onClick={() => onOpenChange(false)} className="rounded-full p-2 text-muted-foreground hover:bg-muted" aria-label="Close">
            <X className="size-5" />
          </button>
        </div>
        <div className="grid flex-1 grid-cols-3 content-start gap-2 overflow-y-auto overscroll-contain px-4 pb-3 sm:grid-cols-4">
          {tiles.map(({ label, detail, icon: Icon, action, disabled }) => (
            <button
              key={label}
              type="button"
              disabled={disabled}
              onClick={() => action()}
              className="xgram-glass-tile flex min-h-[100px] flex-col items-center justify-center gap-2 rounded-xl border border-border bg-muted/40 text-sm transition-colors hover:bg-muted active:scale-[0.98] disabled:cursor-not-allowed disabled:opacity-40"
            >
              <Icon className="size-7 text-primary" />
              <span>{label}</span>
              <span className="text-[10px] text-muted-foreground">{detail}</span>
            </button>
          ))}
        </div>
        <div className="flex shrink-0 items-center justify-between gap-2 border-t border-border px-4 pt-3">
          <button type="button" onClick={() => onPickFile("image/*", "environment")} className="inline-flex items-center gap-2 rounded-full bg-primary/10 px-4 py-2 text-sm text-primary">
            <Camera className="size-4" /> Camera
          </button>
          <span className="text-xs text-muted-foreground">Select an item to share</span>
        </div>
      </section>
    </div>,
    document.body,
  );
}
