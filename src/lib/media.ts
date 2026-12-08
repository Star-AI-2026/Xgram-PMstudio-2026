import { supabase } from "@/integrations/supabase/client";

export const MEDIA_BUCKET = "xgram-media";
export const MAX_UPLOAD_BYTES = 25 * 1024 * 1024;

const signedUrlCache = new Map<string, { url: string; expires: number }>();

export function attachmentKind(mime: string | null | undefined) {
  if (!mime) return "file" as const;
  if (mime.startsWith("image/")) return "image" as const;
  if (mime.startsWith("video/")) return "video" as const;
  if (mime.startsWith("audio/")) return "audio" as const;
  return "file" as const;
}

export function formatBytes(bytes: number) {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(0)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

export type UploadMediaOptions = {
  onProgress?: (percent: number) => void;
  signal?: AbortSignal;
  maxRetries?: number;
};

class UploadAttemptError extends Error {
  constructor(message: string, readonly retryable: boolean) {
    super(message);
    this.name = "UploadAttemptError";
  }
}

function uploadObjectWithProgress(
  url: string,
  apiKey: string,
  accessToken: string,
  path: string,
  file: File,
  onProgress?: (percent: number) => void,
  signal?: AbortSignal,
) {
  return new Promise<void>((resolve, reject) => {
    const xhr = new XMLHttpRequest();
    const encodedPath = path.split("/").map(encodeURIComponent).join("/");
    let settled = false;

    const finish = (error?: Error) => {
      if (settled) return;
      settled = true;
      signal?.removeEventListener("abort", abort);
      if (error) reject(error);
      else resolve();
    };
    const abort = () => {
      xhr.abort();
      finish(new DOMException("Upload cancelled", "AbortError"));
    };

    if (signal?.aborted) {
      finish(new DOMException("Upload cancelled", "AbortError"));
      return;
    }

    xhr.open("POST", `${url.replace(/\/$/, "")}/storage/v1/object/${MEDIA_BUCKET}/${encodedPath}`);
    xhr.timeout = 120_000;
    xhr.setRequestHeader("apikey", apiKey);
    xhr.setRequestHeader("Authorization", `Bearer ${accessToken}`);
    xhr.setRequestHeader("Content-Type", file.type || "application/octet-stream");
    xhr.setRequestHeader("Cache-Control", "max-age=3600");
    // Upsert makes a retry safe when the server accepted the first request but
    // the client lost the response before it arrived.
    xhr.setRequestHeader("x-upsert", "true");

    xhr.upload.onprogress = (event) => {
      if (event.lengthComputable && event.total > 0) {
        onProgress?.(Math.min(99, Math.round((event.loaded / event.total) * 100)));
      }
    };
    xhr.onload = () => {
      if (xhr.status >= 200 && xhr.status < 300) {
        onProgress?.(100);
        finish();
        return;
      }
      let message = `Upload failed (${xhr.status})`;
      try {
        const payload = JSON.parse(xhr.responseText) as { message?: string; error?: string };
        message = payload.message ?? payload.error ?? message;
      } catch {
        if (xhr.responseText) message = xhr.responseText.slice(0, 240);
      }
      finish(new UploadAttemptError(message, xhr.status === 0 || xhr.status >= 500));
    };
    xhr.onerror = () => finish(new UploadAttemptError("Network error while uploading the file.", true));
    xhr.ontimeout = () => finish(new UploadAttemptError("Upload timed out. Please retry.", true));
    xhr.onabort = () => finish(new DOMException("Upload cancelled", "AbortError"));

    signal?.addEventListener("abort", abort, { once: true });
    onProgress?.(0);
    xhr.send(file);
  });
}

export async function uploadMedia(
  file: File,
  userId: string,
  options: UploadMediaOptions = {},
) {
  if (file.size > MAX_UPLOAD_BYTES) {
    throw new Error("Files must be 25 MB or smaller.");
  }

  const supabaseUrl = import.meta.env.VITE_SUPABASE_URL as string | undefined;
  const apiKey = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY as string | undefined;
  if (!supabaseUrl || !apiKey) {
    throw new Error("Supabase upload configuration is missing.");
  }

  const { data, error: sessionError } = await supabase.auth.getSession();
  if (sessionError) throw sessionError;
  const accessToken = data.session?.access_token;
  if (!accessToken) throw new Error("Your session expired. Sign in again to upload.");

  const safeName = file.name.replace(/[^\w.\-]/g, "_").slice(-80);
  const path = `${userId}/${crypto.randomUUID()}-${safeName}`;
  const retries = Math.max(0, Math.min(3, options.maxRetries ?? 2));

  for (let attempt = 0; attempt <= retries; attempt += 1) {
    if (options.signal?.aborted) throw new DOMException("Upload cancelled", "AbortError");
    try {
      await uploadObjectWithProgress(
        supabaseUrl,
        apiKey,
        accessToken,
        path,
        file,
        options.onProgress,
        options.signal,
      );
      return { path, name: file.name, type: file.type || "application/octet-stream", size: file.size };
    } catch (error) {
      if (options.signal?.aborted || (error instanceof Error && error.name === "AbortError")) throw error;
      const retryable = error instanceof UploadAttemptError ? error.retryable : false;
      if (!retryable || attempt === retries) throw error;
      await new Promise((resolve) => window.setTimeout(resolve, 500 * (2 ** attempt)));
    }
  }

  throw new Error("Upload failed.");
}

export async function getMediaUrl(path: string) {
  const cached = signedUrlCache.get(path);
  if (cached && cached.expires > Date.now()) return cached.url;
  const { data, error } = await supabase.storage.from(MEDIA_BUCKET).createSignedUrl(path, 3600);
  if (error || !data) throw error ?? new Error("Could not load media");
  signedUrlCache.set(path, { url: data.signedUrl, expires: Date.now() + 3_000_000 });
  return data.signedUrl;
}

/** Drops a cached signed URL so the next read re-signs the object. */
export function invalidateMediaUrl(path: string) {
  signedUrlCache.delete(path);
}

/** Removes an object from storage; used to clean up a replaced profile photo. */
export async function removeMedia(path: string) {
  invalidateMediaUrl(path);
  await supabase.storage.from(MEDIA_BUCKET).remove([path]);
}
