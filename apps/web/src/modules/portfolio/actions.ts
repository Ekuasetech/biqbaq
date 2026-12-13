"use server";

import { updateTag } from "next/cache";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { PORTFOLIO_CACHE_TAG } from "./contract";

/**
 * Shows a portfolio change on its page and developer link straight away, rather than within a
 * few minutes. It changes no data, so it only needs a signed-in user.
 */
export async function refreshPortfolios() {
  const supabase = await getSupabaseServerClient();
  const { data } = await supabase.auth.getUser();
  if (data.user) updateTag(PORTFOLIO_CACHE_TAG);
}
