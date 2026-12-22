// Resumes on portfolios (Q-87, step 3): one PDF per member, up to 2 MB, in a private bucket.

export const RESUME_BUCKET = "portfolio-resumes";
export const MAX_RESUME_BYTES = 2 * 1024 * 1024;
/** How long a download link works. Making a resume private stops new links at once. */
export const RESUME_LINK_SECONDS = 60;

/** Where a member's upload waits while the server checks it. */
export const pendingResumePath = (userId: string) => `${userId}/pending.pdf`;

/** Every PDF starts with "%PDF-". Anything else is refused, whatever its name or type says. */
export function isPdf(bytes: Uint8Array) {
  const signature = [0x25, 0x50, 0x44, 0x46, 0x2d];
  return bytes.length >= signature.length && signature.every((byte, index) => bytes[index] === byte);
}

/** The file a member picked, checked before uploading. The server checks again. */
export function resumeFileProblem(file: { size: number; type: string; name: string }): "type" | "size" | null {
  if (file.type !== "application/pdf" && !file.name.toLowerCase().endsWith(".pdf")) return "type";
  if (file.size === 0 || file.size > MAX_RESUME_BYTES) return "size";
  return null;
}
