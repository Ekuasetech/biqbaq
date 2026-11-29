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

export type SpendStatus = "pending" | "confirmed" | "declined" | "cancelled";

/** A buyer's use of points at a grocery shop (stage 3, Q-80). */
export interface MySpend {
  id: string;
  shop_name: string;
  points: number;
  value_minor: number;
  status: SpendStatus;
  reason: string | null;
  settled: boolean;
  created_at: string;
  total: number;
  /** "bonus" for a marketer's referral bonus points (Q-82). */
  wallet?: "buyer" | "bonus";
}

export interface ShopSpend {
  id: string;
  buyer_name: string | null;
  points: number;
  value_minor: number;
  status: SpendStatus;
  reason: string | null;
  settled_at: string | null;
  created_at: string;
  total: number;
}

/** What one shop is owed for points buyers used there (stage 4, Q-81). */
export interface Payout {
  seller_id: string;
  shop_name: string;
  shop_slug: string;
  uses: number;
  points: number;
  total_minor: number;
  oldest: string;
}

export interface PayoutUse {
  id: string;
  buyer_name: string | null;
  buyer_email: string;
  points: number;
  value_minor: number;
  decided_at: string;
}

export interface Settlement {
  id: string;
  shop_name: string;
  uses: number;
  points: number;
  total_minor: number;
  reference: string | null;
  settled_by_name: string | null;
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

export const spendPoints = (supabase: SupabaseClient, sellerId: string, points: number, wallet: "buyer" | "bonus" = "buyer") =>
  supabase.rpc("spend_reward_points", { p_seller: sellerId, p_points: points, p_wallet: wallet });
export const cancelSpend = (supabase: SupabaseClient, spendId: string) => supabase.rpc("cancel_reward_spend", { p_spend: spendId });
export const listMySpends = (supabase: SupabaseClient, page: number) =>
  supabase.rpc("my_reward_spends", { p_limit: CLAIMS_PAGE_SIZE, p_offset: (page - 1) * CLAIMS_PAGE_SIZE });
export const listShopSpends = (supabase: SupabaseClient, sellerId: string, status: string | null, page: number) =>
  supabase.rpc("shop_reward_spends", { p_seller: sellerId, p_status: status, p_limit: CLAIMS_PAGE_SIZE, p_offset: (page - 1) * CLAIMS_PAGE_SIZE });
export const decideSpend = (supabase: SupabaseClient, spendId: string, confirm: boolean, reason?: string) =>
  supabase.rpc("decide_reward_spend", { p_spend: spendId, p_confirm: confirm, p_reason: reason ?? null });

export const listPayouts = (supabase: SupabaseClient) => supabase.rpc("admin_reward_payouts");
export const listPayoutUses = (supabase: SupabaseClient, sellerId: string) => supabase.rpc("admin_shop_reward_uses", { p_seller: sellerId });
export const settleUses = (supabase: SupabaseClient, sellerId: string, spendIds: string[], reference: string) =>
  supabase.rpc("admin_settle_reward_uses", { p_seller: sellerId, p_spend_ids: spendIds, p_reference: reference.trim() || null });
export const listSettlements = (supabase: SupabaseClient, page: number) =>
  supabase.rpc("admin_reward_settlements", { p_limit: CLAIMS_PAGE_SIZE, p_offset: (page - 1) * CLAIMS_PAGE_SIZE });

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
    SPEND_NOT_PENDING: "decided",
    POINTS_LOCKED: "locked",
    POINTS_INVALID: "points",
    OVER_MONTHLY_LIMIT: "monthly",
    NOTHING_TO_SETTLE: "nothingToSettle",
    PHONE_REQUIRED: "phoneRequired",
    TOO_LONG: "tooLong",
  };
  if (error.message && known[error.message]) return known[error.message];
  if (error.code === "42501") return "notAllowed";
  return "generic";
}
