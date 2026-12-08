import { useEffect, useRef, useState, type ChangeEvent, type PointerEvent } from "react";
import { Download, FileText, Loader2, Play, Pause, ChevronLeft, ChevronRight, ZoomIn, ZoomOut, AudioLines, Volume2, Languages } from "lucide-react";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogTitle } from "@/components/ui/dialog";
import { attachmentKind, getMediaUrl } from "@/lib/media";

type GalleryItem = { path: string; name: string | null };

export function MessageAttachment({
  path,
  mime,
  name,
  gallery = [],
}: {
  path: string;
  mime: string | null;
  name: string | null;
  gallery?: GalleryItem[];
}) {
  const [url, setUrl] = useState<string | null>(null);
  const [failed, setFailed] = useState(false);
  const [viewerOpen, setViewerOpen] = useState(false);
  const [zoom, setZoom] = useState(1);
  const [activeIndex, setActiveIndex] = useState(0);
  const [galleryUrls, setGalleryUrls] = useState<(string | null)[]>([]);
  const audioRef = useRef<HTMLAudioElement>(null);
  const [audioPlaying, setAudioPlaying] = useState(false);
  const [audioReady, setAudioReady] = useState(false);
  const [audioBuffering, setAudioBuffering] = useState(true);
  const [audioDuration, setAudioDuration] = useState(0);
  const [audioTime, setAudioTime] = useState(0);
  const [audioBuffered, setAudioBuffered] = useState(0);
  const [audioError, setAudioError] = useState(false);
  const pointers = useRef(new Map<number, { x: number; y: number }>());
  const pinchStart = useRef<{ distance: number; zoom: number } | null>(null);
  const kind = attachmentKind(mime);
  const items = gallery.length ? gallery : [{ path, name }];

  useEffect(() => {
    let active = true;
    getMediaUrl(path)
      .then((value) => active && setUrl(value))
      .catch(() => active && setFailed(true));
    return () => { active = false; };
  }, [path]);

  useEffect(() => {
    let active = true;
    if (kind !== "image") return;
    Promise.all(items.map((item) => getMediaUrl(item.path).catch(() => null)))
      .then((urls) => { if (active) setGalleryUrls(urls); });
    return () => { active = false; };
  }, [kind, items.map((item) => item.path).join("|")]);

  useEffect(() => {
    const index = items.findIndex((item) => item.path === path);
    setActiveIndex(index < 0 ? 0 : index);
  }, [path, items.length]);

  const resetViewer = () => {
    setZoom(1);
    pointers.current.clear();
    pinchStart.current = null;
  };

  const onPointerDown = (event: PointerEvent<HTMLDivElement>) => {
    pointers.current.set(event.pointerId, { x: event.clientX, y: event.clientY });
    if (pointers.current.size === 2) {
      const points = Array.from(pointers.current.values());
      const distance = Math.hypot(points[0].x - points[1].x, points[0].y - points[1].y);
      pinchStart.current = { distance, zoom };
    }
  };

  const onPointerMove = (event: PointerEvent<HTMLDivElement>) => {
    if (!pointers.current.has(event.pointerId)) return;
    pointers.current.set(event.pointerId, { x: event.clientX, y: event.clientY });
    if (pointers.current.size === 2 && pinchStart.current) {
      const points = Array.from(pointers.current.values());
      const distance = Math.hypot(points[0].x - points[1].x, points[0].y - points[1].y);
      setZoom(Math.min(4, Math.max(1, pinchStart.current.zoom * distance / pinchStart.current.distance)));
    }
  };

  const onPointerUp = (event: PointerEvent<HTMLDivElement>) => {
    pointers.current.delete(event.pointerId);
    if (pointers.current.size < 2) pinchStart.current = null;
  };

  if (failed) return <p className="text-xs opacity-70">Attachment unavailable.</p>;
  if (!url) return <div className="flex h-24 w-48 items-center justify-center rounded-xl bg-black/10"><Loader2 className="size-4 animate-spin opacity-70" /></div>;

  if (kind === "image") {
    const currentUrl = galleryUrls[activeIndex] ?? url;
    const currentName = items[activeIndex]?.name ?? name ?? "Shared image";
    return (
      <>
        <button type="button" onClick={() => { setViewerOpen(true); resetViewer(); }} className="block overflow-hidden rounded-xl">
          <img src={url} alt={name ?? "Shared image"} loading="lazy" className="max-h-72 w-full max-w-xs rounded-xl object-cover transition-transform hover:scale-[1.01]" />
        </button>
        <Dialog open={viewerOpen} onOpenChange={(open) => { setViewerOpen(open); if (!open) resetViewer(); }}>
          <DialogContent className="xgram-media-viewer h-[min(92dvh,900px)] w-[min(96vw,1200px)] max-w-none border-none bg-black/95 p-2 text-white shadow-none">
            <DialogTitle className="sr-only">{currentName}</DialogTitle>
            <div className="flex min-h-0 flex-1 flex-col items-center justify-center gap-3">
              <div
                className="flex min-h-0 w-full flex-1 touch-none select-none items-center justify-center overflow-hidden"
                onPointerDown={onPointerDown}
                onPointerMove={onPointerMove}
                onPointerUp={onPointerUp}
                onPointerCancel={onPointerUp}
              >
                <img
                  src={currentUrl ?? url}
                  alt={currentName}
                  draggable={false}
                  className="max-h-full max-w-full select-none object-contain"
                  style={{ transform: `scale(${zoom})`, touchAction: "none", pointerEvents: "none" }}
                />
              </div>
              <div className="flex shrink-0 items-center justify-center gap-3">
                <Button size="icon" variant="ghost" disabled={activeIndex <= 0} onClick={() => { setActiveIndex((i) => i - 1); resetViewer(); }} aria-label="Previous image"><ChevronLeft /></Button>
                <span className="min-w-16 text-center text-xs text-white/80">{activeIndex + 1} / {items.length}</span>
                <Button size="icon" variant="ghost" disabled={activeIndex >= items.length - 1} onClick={() => { setActiveIndex((i) => i + 1); resetViewer(); }} aria-label="Next image"><ChevronRight /></Button>
                <span className="mx-1 h-5 w-px bg-white/20" />
                <Button size="icon" variant="ghost" onClick={() => setZoom((z) => Math.max(1, z - 0.25))} aria-label="Zoom out"><ZoomOut /></Button>
                <span className="w-10 text-center text-xs">{Math.round(zoom * 100)}%</span>
                <Button size="icon" variant="ghost" onClick={() => setZoom((z) => Math.min(4, z + 0.25))} aria-label="Zoom in"><ZoomIn /></Button>
              </div>
            </div>
          </DialogContent>
        </Dialog>
      </>
    );
  }

  if (kind === "video") return <video src={url} controls className="max-h-72 w-full max-w-xs rounded-xl" />;
  if (kind === "audio") {
    const formatTime = (seconds: number) => {
      if (!Number.isFinite(seconds) || seconds < 0) return "0:00";
      return Math.floor(seconds / 60) + ":" + Math.floor(seconds % 60).toString().padStart(2, "0");
    };
    const seekAudio = (event: ChangeEvent<HTMLInputElement>) => {
      const nextTime = Number(event.target.value);
      if (audioRef.current && Number.isFinite(nextTime)) { audioRef.current.currentTime = nextTime; setAudioTime(nextTime); }
    };
    const toggleAudio = async () => {
      const audio = audioRef.current;
      if (!audio) return;
      if (audio.paused) { try { await audio.play(); } catch { setAudioError(true); } }
      else audio.pause();
    };
    const waveform = [8,13,10,19,12,24,15,29,18,12,22,32,17,26,13,21,30,16,25,12,19,28,15,23,34,20,13,27,17,31,22,14,25,18,30,12,21,33,17,26,14,23,31,18,27,12,20,29];
    const playedPercent = audioDuration > 0 ? Math.min(100, audioTime / audioDuration * 100) : 0;
    const bufferedPercent = Math.max(playedPercent, audioBuffered);
    return (
      <div className="xgram-voice-player flex w-[min(100%,280px)] min-w-0 items-center gap-2 rounded-2xl bg-primary/10 px-2 py-2 ring-1 ring-white/10 backdrop-blur-xl sm:w-[min(100%,300px)] sm:gap-2.5 sm:px-2.5 sm:py-2.5">
        <audio ref={audioRef} src={url} preload="auto" className="hidden"
          onLoadedMetadata={(event) => { setAudioDuration(event.currentTarget.duration || 0); setAudioReady(true); setAudioBuffering(false); }}
          onDurationChange={(event) => setAudioDuration(event.currentTarget.duration || 0)}
          onTimeUpdate={(event) => setAudioTime(event.currentTarget.currentTime)}
          onProgress={(event) => { const audio = event.currentTarget; if (audio.duration > 0 && audio.buffered.length) setAudioBuffered(Math.min(100, audio.buffered.end(audio.buffered.length - 1) / audio.duration * 100)); }}
          onCanPlay={() => { setAudioReady(true); setAudioBuffering(false); }} onWaiting={() => setAudioBuffering(true)}
          onPlaying={() => { setAudioPlaying(true); setAudioBuffering(false); }} onPause={() => setAudioPlaying(false)}
          onEnded={() => { setAudioPlaying(false); setAudioTime(0); }} onError={() => { setAudioError(true); setAudioBuffering(false); }} />
        <button type="button" onClick={toggleAudio} disabled={audioError} aria-label={audioPlaying ? "Pause voice message" : "Play voice message"} className="xgram-voice-play relative flex size-12 shrink-0 items-center justify-center rounded-full bg-white text-primary shadow-lg ring-4 ring-white/20 transition-transform hover:scale-[1.03] active:scale-95 disabled:opacity-50">
          {audioBuffering && !audioReady ? <Loader2 className="size-5 animate-spin" /> : audioPlaying ? <Pause className="size-6 fill-current" /> : <Play className="ml-1 size-6 fill-current" />}
        </button>
        <div className="min-w-0 flex-1">
          <div className="mb-0.5 flex items-center justify-between gap-1">
            <div className="flex min-w-0 items-center gap-1 text-[11px] font-medium sm:text-xs"><AudioLines className="size-3.5 opacity-70" /><span>{audioError ? "Audio unavailable" : audioBuffering && !audioReady ? "Loading audio…" : audioPlaying ? "Playing voice message" : "Voice message"}</span></div>
            <button type="button" disabled className="rounded-full bg-white/15 p-1.5 text-current/50" aria-label="Voice transcription service not configured" title="Voice-to-text service is not configured yet"><Languages className="size-3.5" /></button>
          </div>
          <div className="relative flex h-7 items-center sm:h-8">
            <div className="absolute inset-x-0 flex h-full items-center justify-between gap-[2px]" aria-hidden="true">
              {waveform.map((height, index) => { const position = ((index + 0.5) / waveform.length) * 100; const played = position <= playedPercent; const buffered = position <= bufferedPercent; return <span key={index} className={"min-w-[2px] flex-1 rounded-full transition-colors " + (played ? "bg-current" : buffered ? "bg-current/45" : "bg-current/20")} style={{ height: `min(${height}px, 20px)` }} />; })}
            </div>
            <input type="range" min={0} max={audioDuration || 1} step="0.05" value={Math.min(audioTime, audioDuration || 0)} onChange={seekAudio} aria-label="Seek voice message" disabled={!audioReady || audioError} className="absolute inset-0 h-full w-full cursor-pointer opacity-[0.01]" />
          </div>
          <div className="mt-0.5 flex items-center justify-between text-[11px] tabular-nums opacity-80 sm:text-xs"><span>{audioError ? "Could not load" : audioBuffering && audioReady ? "Buffering…" : formatTime(audioTime)}</span><span className="flex items-center gap-1"><Volume2 className="size-3.5" />{formatTime(audioDuration)}</span></div>
          {audioBuffering && audioReady && <div className="mt-1 h-1 overflow-hidden rounded-full bg-current/15"><div className="h-full rounded-full bg-current/60 transition-[width]" style={{ width: bufferedPercent + "%" }} /></div>}
        </div>
      </div>
    );
  }

  return (
    <a href={url} target="_blank" rel="noreferrer" className="flex items-center gap-3 rounded-xl bg-black/10 px-3 py-2 transition-colors hover:bg-black/20">
      <FileText className="size-5 shrink-0 opacity-80" />
      <span className="min-w-0 flex-1 truncate text-sm">{name ?? "Attachment"}</span>
      <Button size="icon" variant="ghost" className="size-7" tabIndex={-1} aria-label="Download"><Download className="size-4" /></Button>
    </a>
  );
}
