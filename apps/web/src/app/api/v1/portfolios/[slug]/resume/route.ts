import { NextResponse, type NextRequest } from "next/server";
import { getSupabaseAdminClient } from "@/lib/supabase/admin";
import { portfolioSlugSchema } from "@/modules/portfolio/contract";
import { RESUME_BUCKET, RESUME_LINK_SECONDS } from "@/modules/portfolio/resume";
import { apiFail, apiOptions, apiRateLimit, CORS } from "@/modules/public-store-api/http";

export const OPTIONS = apiOptions;

// A published portfolio's resume, only while its member has made it public (Q-87). Checked on
// every download, then sent on to a private link that expires after a minute, so the file never
// passes through the web server and making it private stops new downloads at once.
export async function GET(request: NextRequest, { params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  if (!portfolioSlugSchema.safeParse(slug).success) return apiFail(404, "RESUME_NOT_FOUND");
  const refused = await apiRateLimit(request);
  if (refused) return refused;

  const admin = getSupabaseAdminClient();
  const { data: path, error } = await admin.rpc("public_portfolio_resume", { p_slug: slug });
  if (error) {
    console.error("Public resume lookup failed");
    return apiFail(500, "GENERIC");
  }
  if (typeof path !== "string") return apiFail(404, "RESUME_NOT_FOUND");
  const link = await admin.storage.from(RESUME_BUCKET).createSignedUrl(path, RESUME_LINK_SECONDS, { download: `${slug}-resume.pdf` });
  if (link.error || !link.data) return apiFail(404, "RESUME_NOT_FOUND");
  return NextResponse.redirect(link.data.signedUrl, { status: 302, headers: { ...CORS, "Cache-Control": "no-store" } });
}
