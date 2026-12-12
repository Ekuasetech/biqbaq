import { randomBytes } from "node:crypto";
import { NextResponse, type NextRequest } from "next/server";
import { callbackPath, STATE_COOKIE, tokenKey, youtubeClient } from "@/modules/blog-video/server";
import { consentUrl } from "@/modules/blog-video/youtube";
import { siteOrigin } from "@/lib/site-origin";
import { getSupabaseServerClient } from "@/lib/supabase/server";

// Super Admin connects Biqbaq's YouTube channel (Q-85): off to Google's consent page, asking only
// for permission to upload. A random state, kept in a short-lived cookie, protects the return.
export async function GET(request: NextRequest) {
  const origin = siteOrigin(request);
  const back = (result: string) => NextResponse.redirect(new URL(`/admin/settings?youtube=${result}`, origin));
  const supabase = await getSupabaseServerClient();
  const { error } = await supabase.rpc("admin_youtube_status");
  if (error) return back("not_allowed");
  const client = youtubeClient();
  if (!client || !tokenKey()) return back("not_configured");

  const state = randomBytes(24).toString("base64url");
  const response = NextResponse.redirect(consentUrl(client, `${origin}${callbackPath}`, state));
  response.cookies.set(STATE_COOKIE, state, { httpOnly: true, secure: origin.startsWith("https"), sameSite: "lax", path: "/api/v1/youtube", maxAge: 600 });
  return response;
}
