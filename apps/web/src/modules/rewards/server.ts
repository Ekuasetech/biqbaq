import { cacheLife, cacheTag } from "next/cache";
import { getSupabasePublicClient } from "@/lib/supabase/public";
import { CATALOG_CACHE_TAG } from "@/modules/product-catalog/types";

export interface RewardsOffer {
  welcomePoints: number;
  pointsPerCad: number;
  /** Points a buyer must earn before the welcome points unlock: the maximum balance less them. */
  toUnlock: number;
  /** How many new buyers get welcome points: the first N sign-ups. */
  maxBuyers: number;
}

/**
 * The welcome offer the front page shows (Q-77, Q-78), from Super Admin's settings. Null hides
 * the section: when the programme is off, when every welcome place is taken, or on any error,
 * so visitors are never offered points they cannot get.
 */
export async function getRewardsOffer(): Promise<RewardsOffer | null> {
  "use cache";
  cacheLife("minutes");
  cacheTag(CATALOG_CACHE_TAG);
  const { data, error } = await getSupabasePublicClient().from("public_rewards_offer").select("*").maybeSingle();
  const offer = data as { enabled?: boolean; welcome_points?: number; points_per_cad?: number; max_points?: number; max_buyers?: number; places_left?: boolean } | null;
  if (error || !offer?.enabled || !offer.places_left || !offer.welcome_points || !offer.points_per_cad) return null;
  return {
    welcomePoints: offer.welcome_points,
    pointsPerCad: offer.points_per_cad,
    toUnlock: Math.max((offer.max_points ?? 0) - offer.welcome_points, 0),
    maxBuyers: offer.max_buyers ?? 0,
  };
}
