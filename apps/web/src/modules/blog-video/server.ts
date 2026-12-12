import "server-only";
import type { GoogleClient } from "./youtube";

// The website's side of the YouTube connection (Q-85). Its settings live only on the server.
export function youtubeClient(): GoogleClient | null {
  const clientId = process.env.GOOGLE_YOUTUBE_CLIENT_ID ?? "";
  const clientSecret = process.env.GOOGLE_YOUTUBE_CLIENT_SECRET ?? "";
  return clientId && clientSecret ? { clientId, clientSecret } : null;
}

export const tokenKey = () => process.env.YOUTUBE_TOKEN_KEY ?? "";

export const STATE_COOKIE = "biqbaq_youtube_state";
export const callbackPath = "/api/v1/youtube/callback";
