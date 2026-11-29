"use client";

import { Gift } from "lucide-react";
import { useFormatter, useTranslations } from "next-intl";
import { useEffect, useState } from "react";
import { cardClass, headingClass } from "@/components/account/account-dashboard";
import { useDashboard } from "@/components/dashboard/dashboard-shell";
import { Link } from "@/i18n/navigation";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

interface Bonus {
  shop_name: string;
  shop_slug: string;
  points: number;
  created_at: string;
  total: number;
  total_points: number;
}

/**
 * A marketer's referral bonus (Q-82): reward points for each referred shop that became verified,
 * spendable on groceries from their Reward points page. Shown while the bonus is on, or once
 * they have any.
 */
export function MarketerBonus() {
  const t = useTranslations("marketerBonus");
  const format = useFormatter();
  const { data } = useDashboard();
  const [rows, setRows] = useState<Bonus[] | null>(null);

  useEffect(() => {
    let current = true;
    void getSupabaseBrowserClient()
      .rpc("my_marketer_bonuses", { p_limit: 10, p_offset: 0 })
      .then(({ data: found, error }) => current && !error && setRows(found as Bonus[]));
    return () => {
      current = false;
    };
  }, []);

  if (!rows || (rows.length === 0 && !data?.access.marketer_bonus)) return null;
  const total = rows[0]?.total_points ?? 0;
  return (
    <section className={cardClass} aria-labelledby="marketer-bonus">
      <h2 id="marketer-bonus" className={`${headingClass} flex items-center gap-2`}>
        <Gift className="size-5 text-brand-red" aria-hidden />
        {t("title")}
      </h2>
      <p className="mt-1 text-sm text-muted-foreground">{t("intro")}</p>
      {rows.length === 0 ? (
        <p className="mt-3 text-sm">{t("none")}</p>
      ) : (
        <>
          <p className="mt-3 text-2xl font-extrabold">{t("earned", { points: format.number(Number(total)), shops: Number(rows[0]?.total ?? 0) })}</p>
          <ul aria-label={t("listLabel")} className="mt-3 grid gap-1 text-sm">
            {rows.map((row) => (
              <li key={row.shop_slug} className="flex flex-wrap justify-between gap-2 rounded-lg bg-muted/50 px-3 py-2">
                <span>{row.shop_name} · {format.dateTime(new Date(row.created_at), { dateStyle: "medium" })}</span>
                <span className="font-semibold">{t("points", { points: format.number(row.points) })}</span>
              </li>
            ))}
          </ul>
          <Link href="/account/rewards" prefetch={false} className="mt-3 inline-block text-sm font-semibold underline underline-offset-4">{t("spend")}</Link>
        </>
      )}
    </section>
  );
}
