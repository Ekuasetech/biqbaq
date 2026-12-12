import { NextResponse, type NextRequest } from "next/server";
import { getSupabaseAdminClient } from "@/lib/supabase/admin";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { siteOrigin } from "@/lib/site-origin";
import { callbackPath, STATE_COOKIE, tokenKey, youtubeClient } from "@/modules/blog-video/server";
import { encryptToken } from "@/modules/blog-video/token";
import { exchangeCode } from "@/modules/blog-video/youtube";

// Google sends Super Admin back here (Q-85). The refresh token is encrypted before it is stored,
// and never reaches the browser.
export async function GET(request: NextRequest) {
  const origin = siteOrigin(request);
  const back = (result: string) => {
    const response = NextResponse.redirect(new URL(`/admin/settings?youtube=${result}`, origin));
    response.cookies.set(STATE_COOKIE, "", { maxAge: 0, path: "/api/v1/youtube" });
    return response;
  };
  const { searchParams } = request.nextUrl;
  const state = searchParams.get("state");
  const code = searchParams.get("code");
  if (!state || state !== request.cookies.get(STATE_COOKIE)?.value || !code) return back("failed");

  const supabase = await getSupabaseServerClient();
  const { data: who } = await supabase.auth.getUser();
  const { error } = await supabase.rpc("admin_youtube_status");
  if (error || !who.user) return back("not_allowed");
  const client = youtubeClient();
  if (!client || !tokenKey()) return back("not_configured");

  try {
    const refresh = await exchangeCode(client, code, `${origin}${callbackPath}`);
    const saved = await getSupabaseAdminClient().rpc("save_youtube_connection", {
      p_actor: who.user.id,
      p_refresh_token_encrypted: encryptToken(refresh, tokenKey()),
    });
    if (saved.error) return back("failed");
  } catch {
    console.error("YouTube connection failed");
    return back("failed");
  }
  return back("connected");
}
