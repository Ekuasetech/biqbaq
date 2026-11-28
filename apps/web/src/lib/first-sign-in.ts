import type { SupabaseClient } from "@supabase/supabase-js";

/** Where someone's first sign-in goes: their account page, at Apply for a role (Q-75). */
export const WELCOME_PATH = "/account?welcome=1";

/** True for the home page in either language: the destination when nothing else was asked for. */
export const isHomePath = (path: string) => path === "/" || path === "/fr" || path === "/fr/";

/**
 * Sends a first sign-in to the account page, once per account. Anywhere else someone was
 * going, such as back to a product, wins. Any failure just keeps the usual destination.
 */
export async function firstSignInDestination(supabase: SupabaseClient, next: string): Promise<string> {
  if (!isHomePath(next)) return next;
  const { data, error } = await supabase.rpc("claim_first_sign_in");
  if (error || data !== true) return next;
  return next.startsWith("/fr") ? `/fr${WELCOME_PATH}` : WELCOME_PATH;
}
