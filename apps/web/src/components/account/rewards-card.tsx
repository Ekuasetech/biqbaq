"use client";

import { Gift, Lock, LockOpen } from "lucide-react";
import { useFormatter, useTranslations } from "next-intl";
import { useEffect, useState } from "react";
import { cardClass, headingClass } from "@/components/account/account-dashboard";
import { Link } from "@/i18n/navigation";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { QUALIFYING_MINIMUM_CAD, QUALIFYING_PURCHASES } from "@/modules/rewards/rules";

interface MyRewards {
  enabled: boolean;
  member: boolean;
  balance: number;
  welcome_points: number;
  earned: number;
  to_unlock: number;
  welcome_locked: boolean;
  max_points: number;
  points_per_cad: number;
  waiting?: number;
  qualifying_done?: number;
  qualifying_needed?: number;
}

/**
 * A buyer's reward points (PRD §13A, Q-78): their balance, its value, and whether their welcome
 * points are unlocked. Shown only to buyers who received welcome points. The database works
 * out every figure.
 */
export function RewardsCard({ link = false, refresh = 0 }: { link?: boolean; refresh?: number }) {
  const t = useTranslations("rewards");
  const tTerms = useTranslations("rewardsBanner");
  const format = useFormatter();
  const [rewards, setRewards] = useState<MyRewards | null>(null);

  useEffect(() => {
    let current = true;
    void getSupabaseBrowserClient()
      .rpc("my_rewards")
      .then(({ data, error }) => current && !error && setRewards(data as MyRewards));
    return () => {
      current = false;
    };
  }, [refresh]);

  if (!rewards?.member) return null;
  const cad = (points: number) =>
    format.number(points / Math.max(rewards.points_per_cad, 1), { style: "currency", currency: "CAD" });
  const progress = rewards.max_points > rewards.welcome_points
    ? Math.min(rewards.earned / (rewards.max_points - rewards.welcome_points), 1)
    : 1;

  return (
    <section className={cardClass} aria-labelledby="rewards-card-title">
      <h2 id="rewards-card-title" className={`${headingClass} flex items-center gap-2`}>
        <Gift className="size-5 text-brand-red" aria-hidden />
        {t("title")}
      </h2>
      {!rewards.enabled && <p className="mt-2 text-sm text-muted-foreground">{t("paused")}</p>}
      <p className="mt-3 text-3xl font-extrabold tabular-nums">
        {t("balance", { points: format.number(rewards.balance) })}
        <span className="ml-2 text-base font-semibold text-muted-foreground">{t("worth", { value: cad(rewards.balance) })}</span>
      </p>
      {(rewards.waiting ?? 0) > 0 && (
        <p className="mt-1 text-sm text-muted-foreground">{t("waiting", { points: format.number(rewards.waiting ?? 0) })}</p>
      )}
      {rewards.qualifying_needed !== undefined && (rewards.qualifying_done ?? 0) < rewards.qualifying_needed && (
        <p className="mt-3 text-sm font-medium">
          {t("qualifying", { done: rewards.qualifying_done ?? 0, needed: rewards.qualifying_needed })}
        </p>
      )}
      <div className="mt-4 flex items-start gap-2 rounded-2xl bg-muted/60 p-3 text-sm">
        {rewards.welcome_locked ? <Lock className="mt-0.5 size-4 shrink-0" aria-hidden /> : <LockOpen className="mt-0.5 size-4 shrink-0" aria-hidden />}
        <p>
          {rewards.welcome_locked
            ? t("locked", { welcome: format.number(rewards.welcome_points), toUnlock: format.number(rewards.to_unlock) })
            : t("unlocked", { welcome: format.number(rewards.welcome_points) })}
        </p>
      </div>
      {rewards.welcome_locked && (
        <div className="mt-3">
          <div
            role="progressbar"
            aria-label={t("progressLabel")}
            aria-valuemin={0}
            aria-valuemax={100}
            aria-valuenow={Math.round(progress * 100)}
            className="h-2 overflow-hidden rounded-full bg-muted"
          >
            <div className="h-full rounded-full bg-brand-red transition-[width]" style={{ width: `${progress * 100}%` }} />
          </div>
          <p className="mt-1 text-xs text-muted-foreground">
            {t("progress", { earned: format.number(rewards.earned), needed: format.number(rewards.max_points - rewards.welcome_points) })}
          </p>
        </div>
      )}
      {/* The same conditions as the front page's small print (owner's request, 2026-11-28). */}
      <p className="mt-3 text-xs text-muted-foreground">
        {tTerms("terms", {
          count: QUALIFYING_PURCHASES,
          minimum: format.number(QUALIFYING_MINIMUM_CAD, { style: "currency", currency: "CAD", maximumFractionDigits: 0 }),
          toUnlock: format.number(Math.max(rewards.max_points - rewards.welcome_points, 0)),
        })}
      </p>
      {link && (
        <Link href="/account/rewards" prefetch={false} className="mt-3 inline-block text-sm font-semibold underline underline-offset-4">
          {t("openPage")}
        </Link>
      )}
    </section>
  );
}
