// A writer's post video (Q-86), attached to their "Your video is ready" email. Read from the
// private bucket by the email sender with the server's key.

// Resend takes up to 40 MB a message; a Short is a few MB.
export const MAX_VIDEO_BYTES = 25 * 1024 * 1024;

interface Download {
  download(path: string): Promise<{ data: Blob | null; error: unknown }>;
}

/**
 * The attachment for the email's data, null when there is none to attach (no file named, or too
 * big), or "missing" when the file cannot be read now, so the email is tried again later.
 */
export async function videoAttachment(bucket: Download, data: { file?: unknown; slug?: unknown } | null) {
  const file = typeof data?.file === "string" ? data.file : "";
  if (!/^[0-9a-f-]{36}\/[A-Za-z0-9-]+\.mp4$/.test(file)) return null;
  const { data: blob, error } = await bucket.download(file);
  if (error || !blob) return "missing" as const;
  if (blob.size > MAX_VIDEO_BYTES) return null;
  const slug = typeof data?.slug === "string" && /^[a-z0-9-]{1,120}$/.test(data.slug) ? data.slug : "biqbaq-video";
  return [{ filename: `${slug}.mp4`, content: new Uint8Array(await blob.arrayBuffer()) }];
}
