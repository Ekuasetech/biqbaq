// YouTube Data API calls for blog videos (Q-85): refreshing the channel's access, and uploading a
// Short as unlisted. Plain HTTPS, so the website and the worker share it without extra libraries.

export const YOUTUBE_SCOPE = "https://www.googleapis.com/auth/youtube.upload";

export interface GoogleClient {
  clientId: string;
  clientSecret: string;
}

/** Google's consent page, asking once for permission to upload to the channel. */
export function consentUrl(client: GoogleClient, redirectUri: string, state: string) {
  const params = new URLSearchParams({
    client_id: client.clientId,
    redirect_uri: redirectUri,
    response_type: "code",
    scope: YOUTUBE_SCOPE,
    access_type: "offline",
    prompt: "select_account consent",
    include_granted_scopes: "true",
    state,
  });
  return `https://accounts.google.com/o/oauth2/v2/auth?${params}`;
}

async function tokenRequest(body: Record<string, string>) {
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(body),
    cache: "no-store",
  });
  const json = (await response.json().catch(() => null)) as { access_token?: string; refresh_token?: string; error?: string } | null;
  if (!response.ok || !json) throw new Error(`Google token request failed: ${json?.error ?? response.status}`);
  return json;
}

/** Exchanges the consent code for a refresh token (kept, encrypted) and an access token. */
export async function exchangeCode(client: GoogleClient, code: string, redirectUri: string) {
  const json = await tokenRequest({
    code,
    client_id: client.clientId,
    client_secret: client.clientSecret,
    redirect_uri: redirectUri,
    grant_type: "authorization_code",
  });
  if (!json.refresh_token) throw new Error("Google sent no refresh token");
  return json.refresh_token;
}

export async function accessToken(client: GoogleClient, refreshToken: string) {
  const json = await tokenRequest({
    refresh_token: refreshToken,
    client_id: client.clientId,
    client_secret: client.clientSecret,
    grant_type: "refresh_token",
  });
  if (!json.access_token) throw new Error("Google sent no access token");
  return json.access_token;
}

/** Uploads an MP4 as an unlisted video (resumable upload), returning its YouTube id. */
export async function uploadVideo(token: string, video: Uint8Array, meta: { title: string; description: string }) {
  const start = await fetch("https://www.googleapis.com/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status,paidProductPlacementDetails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${token}`,
      "Content-Type": "application/json; charset=UTF-8",
      "X-Upload-Content-Type": "video/mp4",
      "X-Upload-Content-Length": String(video.byteLength),
    },
    body: JSON.stringify({
      snippet: { title: meta.title, description: meta.description, categoryId: "22" },
      // Unlisted at first: Super Admin checks it, then makes it public on YouTube (Q-85).
      // Said outright (YouTube stopped assuming "no" for product placement on 2026-11-16): a
      // whiteboard drawing with a text-to-speech voice is not realistic altered or synthetic media.
      status: { privacyStatus: "unlisted", selfDeclaredMadeForKids: false, containsSyntheticMedia: false },
      paidProductPlacementDetails: { hasPaidProductPlacement: false },
    }),
  });
  const location = start.headers.get("location");
  if (!start.ok || !location) throw new Error(`YouTube upload could not start: ${start.status}`);
  const done = await fetch(location, { method: "PUT", headers: { "Content-Type": "video/mp4" }, body: new Blob([video as BlobPart], { type: "video/mp4" }) });
  const json = (await done.json().catch(() => null)) as { id?: string } | null;
  if (!done.ok || !json?.id) throw new Error(`YouTube upload failed: ${done.status}`);
  return json.id;
}
