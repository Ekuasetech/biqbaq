import type { SupabaseClient } from "@supabase/supabase-js";

// Reward points, stage 2 (PRD §13A, Q-79): a buyer claims points for a purchase, the shop
// confirms or declines it, and Super Admin reviews flagged ones. The database checks everything
// again and decides the points; these only help people fill in the forms.

export type ClaimStatus = "pending" | "flagged" | "confirmed" | "declined" | "rejected";
export type ClaimOutcome = "qualifying" | "earning" | "none";

export interface MyClaim {
  id: string;
  shop_name: string;
  shop_slug: string;
  amount_minor: number;
  purchased_on: string;
  status: ClaimStatus;
  outcome: ClaimOutcome | null;
  outcome_reason: string | null;
  points: number;
  reason: string | null;
  available_at: string | null;
  created_at: string;
  total: number;
}

export interface ShopClaim {
  id: string;
  buyer_name: string | null;
  amount_minor: number;
  purchased_on: string;
  status: ClaimStatus;
  outcome: ClaimOutcome | null;
  points: number;
  reason: string | null;
  created_at: string;
  total: number;
}

export interface FlaggedClaim {
  id: string;
  buyer_name: string | null;
  buyer_email: string;
  buyer_joined: string;
  shop_name: string;
  shop_slug: string;
  amount_minor: number;
  purchased_on: string;
  status: ClaimStatus;
  confirmed_at: string | null;
  created_at: string;
  total: number;
}

export const CLAIMS_PAGE_SIZE = 20;

/** "52.50" or "52,50" → 5250 cents; null when it is not an amount. */
export function parseCad(text: string): number | null {
  const clean = text.trim().replace(/^(CA)?\$\s*/i, "").replace(",", ".");
  if (!/^\d{1,6}(\.\d{1,2})?$/.test(clean)) return null;
  return Math.round(Number(clean) * 100);
}

/** Today's date in Toronto, as the database counts days, for the date field. */
export function todayInToronto(now = new Date()): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "America/Toronto", year: "numeric", month: "2-digit", day: "2-digit" }).format(now);
}

export const claimPoints = (supabase: SupabaseClient, sellerId: string, amountMinor: number, purchasedOn: string) =>
  supabase.rpc("claim_reward_points", { p_seller: sellerId, p_amount_minor: amountMinor, p_purchased_on: purchasedOn });
export const listMyClaims = (supabase: SupabaseClient, page: number) =>
  supabase.rpc("my_reward_claims", { p_limit: CLAIMS_PAGE_SIZE, p_offset: (page - 1) * CLAIMS_PAGE_SIZE });
export const listShopClaims = (supabase: SupabaseClient, sellerId: string, status: string | null, page: number) =>
  supabase.rpc("shop_reward_claims", { p_seller: sellerId, p_status: status, p_limit: CLAIMS_PAGE_SIZE, p_offset: (page - 1) * CLAIMS_PAGE_SIZE });
export const decideClaim = (supabase: SupabaseClient, claimId: string, confirm: boolean, reason?: string) =>
  supabase.rpc("decide_reward_claim", { p_claim: claimId, p_confirm: confirm, p_reason: reason ?? null });
export const listFlaggedClaims = (supabase: SupabaseClient, page: number) =>
  supabase.rpc("admin_reward_claims", { p_status: "flagged", p_limit: CLAIMS_PAGE_SIZE, p_offset: (page - 1) * CLAIMS_PAGE_SIZE });
export const reviewClaim = (supabase: SupabaseClient, claimId: string, approve: boolean, reason?: string) =>
  supabase.rpc("admin_review_reward_claim", { p_claim: claimId, p_approve: approve, p_reason: reason ?? null });

/** Turns a refusal into a key for the rewards.errors messages, without the database's wording. */
export function claimErrorKey(error: { code?: string; message?: string }): string {
  const known: Record<string, string> = {
    REWARDS_OFF: "off",
    NOT_A_MEMBER: "notMember",
    SHOP_NOT_VERIFIED: "notVerified",
    SHOP_NOT_GROCERY: "notGrocery",
    AMOUNT_INVALID: "amount",
    DATE_INVALID: "date",
    TOO_MANY_PENDING: "tooMany",
    REASON_REQUIRED: "reasonRequired",
    CLAIM_ALREADY_DECIDED: "decided",
    CLAIM_NOT_FLAGGED: "decided",
  };
  if (error.message && known[error.message]) return known[error.message];
  if (error.code === "42501") return "notAllowed";
  return "generic";
}
