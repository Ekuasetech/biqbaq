import { cacheLife, cacheTag } from "next/cache";
import { getSupabasePublicClient } from "@/lib/supabase/public";
import { PORTFOLIO_CACHE_TAG, toApiPortfolio, type ApiPortfolio, type PublicPortfolioRow } from "./contract";

const COLUMNS =
  "slug, name, headline, about, school, program, city, province, email, phone, links, education, experience, projects, certificates, skills, published_at, updated_at, resume";

/**
 * A published portfolio, read from the public view as a signed-out visitor, so it can never show
 * more than the member chose to publish. Cached, and cleared whenever a member saves, publishes or
 * is hidden. Null means no public portfolio has this address, including while switched off.
 */
export async function getPortfolio(slug: string, siteUrl: string): Promise<ApiPortfolio | null> {
  "use cache";
  cacheLife("minutes");
  cacheTag(PORTFOLIO_CACHE_TAG);
  const { data, error } = await getSupabasePublicClient().from("public_portfolios").select(COLUMNS).eq("slug", slug).maybeSingle();
  if (error) throw new Error(`Portfolio lookup failed: ${error.code}`);
  return data ? toApiPortfolio(data as PublicPortfolioRow, siteUrl) : null;
}

/** The newest published portfolios' addresses, for building their pages ahead. */
export async function listPortfolioSlugs(): Promise<string[]> {
  "use cache";
  cacheLife("minutes");
  cacheTag(PORTFOLIO_CACHE_TAG);
  const { data, error } = await getSupabasePublicClient()
    .from("public_portfolios")
    .select("slug")
    .order("updated_at", { ascending: false })
    .limit(200);
  // Before the database has portfolios (as on the live site until it is updated), build none.
  if (error) return [];
  return (data ?? []).map((row) => row.slug as string);
}
