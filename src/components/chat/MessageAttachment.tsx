import { useEffect, useRef, useState, type PointerEvent } from "react";
import { Download, FileText, Loader2, Play, ChevronLeft, ChevronRight, ZoomIn, ZoomOut } from "lucide-react";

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

  const onPointerMove = (event: React.PointerEvent<HTMLDivElement>) => {
    if (!pointers.current.has(event.pointerId)) return;
    pointers.current.set(event.pointerId, { x: event.clientX, y: event.clientY });
    if (pointers.current.size === 2 && pinchStart.current) {
      const points = Array.from(pointers.current.values());
      const distance = Math.hypot(points[0].x - points[1].x, points[0].y - points[1].y);
      setZoom(Math.min(4, Math.max(1, pinchStart.current.zoom * distance / pinchStart.current.distance)));
    }
  };

  const onPointerUp = (event: React.PointerEvent<HTMLDivElement>) => {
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
          <DialogContent className="h-[min(92dvh,900px)] w-[min(96vw,1200px)] max-w-none border-none bg-black/95 p-2 text-white shadow-none">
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
  if (kind === "audio") return <div className="flex items-center gap-2 rounded-xl bg-black/10 px-3 py-2"><Play className="size-4 opacity-70" /><audio src={url} controls className="h-8 max-w-[220px]" /></div>;

  return (
    <a href={url} target="_blank" rel="noreferrer" className="flex items-center gap-3 rounded-xl bg-black/10 px-3 py-2 transition-colors hover:bg-black/20">
      <FileText className="size-5 shrink-0 opacity-80" />
      <span className="min-w-0 flex-1 truncate text-sm">{name ?? "Attachment"}</span>
      <Button size="icon" variant="ghost" className="size-7" tabIndex={-1} aria-label="Download"><Download className="size-4" /></Button>
    </a>
  );
}
