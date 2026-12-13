import type { NextRequest } from "next/server";
import { getPortfolio } from "@/modules/portfolio";
import { portfolioSlugSchema } from "@/modules/portfolio/contract";
import { apiFail, apiJson, apiOptions, apiRateLimit } from "@/modules/public-store-api/http";

export const OPTIONS = apiOptions;

// A member's published portfolio, for whoever builds their personal website (Q-87). No key, open
// to every website, and counted in the same hourly allowance per visitor as the other links.
export async function GET(request: NextRequest, { params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  if (!portfolioSlugSchema.safeParse(slug).success) return apiFail(404, "PORTFOLIO_NOT_FOUND");
  const refused = await apiRateLimit(request);
  if (refused) return refused;

  const siteUrl = process.env.NEXT_PUBLIC_SITE_URL ?? "http://localhost:3000";
  let portfolio;
  try {
    portfolio = await getPortfolio(slug, siteUrl);
  } catch {
    console.error("Public portfolio API failed");
    return apiFail(500, "GENERIC");
  }
  if (!portfolio) return apiFail(404, "PORTFOLIO_NOT_FOUND");
  return apiJson(request, { data: portfolio });
}
