"use client";

import { useFormatter, useTranslations } from "next-intl";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { cardClass, Notice, primaryButton } from "@/components/account/account-dashboard";
import { Label } from "@/components/ui/label";
import { Skeleton } from "@/components/ui/skeleton";
import { Textarea } from "@/components/ui/textarea";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";
import { claimErrorKey, CLAIMS_PAGE_SIZE, decideClaim, listShopClaims, type ShopClaim } from "@/modules/rewards/claims";

const secondaryButton =
  "inline-flex h-10 items-center justify-center rounded-lg border border-border px-4 text-sm font-semibold hover:bg-muted disabled:opacity-60";
const FILTERS = ["pending", "all"] as const;

function ClaimRow({ claim, onDecided }: { claim: ShopClaim; onDecided: (result: string) => void }) {
  const t = useTranslations("shopPoints");
  const tErrors = useTranslations("rewards.errors");
  const format = useFormatter();
  const [declining, setDeclining] = useState(false);
  const [reason, setReason] = useState("");
  const [working, setWorking] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const money = format.number(claim.amount_minor / 100, { style: "currency", currency: "CAD" });
  const buyer = claim.buyer_name ?? t("aBuyer");

  async function decide(confirm: boolean, event?: FormEvent) {
    event?.preventDefault();
    if (!confirm && !reason.trim()) return setFailure("reasonRequired");
    setWorking(true);
    setFailure(null);
    const { data, error } = await decideClaim(getSupabaseBrowserClient(), claim.id, confirm, confirm ? undefined : reason);
    setWorking(false);
    if (error) return setFailure(claimErrorKey(error));
    onDecided(String(data));
  }

  return (
    <li>
      <article aria-label={t("claimFrom", { buyer })} className={cn(cardClass, "grid gap-2 p-4 sm:p-5")}>
        <div className="flex flex-wrap items-center justify-between gap-2">
          <span className="font-semibold">{buyer}</span>
          <span className="text-sm font-semibold">{money}</span>
        </div>
        <p className="text-sm text-muted-foreground">
          {t("bought", { date: format.dateTime(new Date(`${claim.purchased_on}T12:00:00`), { dateStyle: "medium" }) })}
          {" · "}
          {t(`status.${claim.status}`)}
        </p>
        {claim.status === "declined" && claim.reason && <p className="break-words text-sm">{t("why", { reason: claim.reason })}</p>}
        {claim.status === "pending" && (
          declining ? (
            <form onSubmit={(event) => void decide(false, event)} noValidate className="grid gap-2">
              <Label htmlFor={`decline-${claim.id}`}>{t("reasonLabel")}</Label>
              <Textarea id={`decline-${claim.id}`} value={reason} rows={2} maxLength={500} onChange={(event) => setReason(event.target.value)} />
              <p className="text-xs text-muted-foreground">{t("reasonHint")}</p>
              <div className="flex flex-wrap gap-2">
                <button type="submit" disabled={working} className={primaryButton}>{t("confirmDecline")}</button>
                <button type="button" onClick={() => setDeclining(false)} className={secondaryButton}>{t("cancel")}</button>
              </div>
            </form>
          ) : (
            <div className="flex flex-wrap gap-2">
              <button type="button" disabled={working} onClick={() => void decide(true)} className={primaryButton}>{t("confirm")}</button>
              <button type="button" disabled={working} onClick={() => setDeclining(true)} className={secondaryButton}>{t("decline")}</button>
            </div>
          )
        )}
        {failure && <Notice kind="error">{tErrors(failure, { minimum: "" })}</Notice>}
      </article>
    </li>
  );
}

/**
 * A shop's points claims (PRD §13A, Q-79): buyers say they bought from the shop, and the shop
 * confirms or declines. Confirming says the sale really happened; the database decides the points.
 */
export function ShopPointsClaims({ sellerId }: { sellerId: string }) {
  const t = useTranslations("shopPoints");
  const [filter, setFilter] = useState<(typeof FILTERS)[number]>("pending");
  const [page, setPage] = useState(1);
  const [rows, setRows] = useState<ShopClaim[] | null>(null);
  const [failed, setFailed] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);

  const load = useCallback(async () => {
    const { data, error } = await listShopClaims(getSupabaseBrowserClient(), sellerId, filter === "all" ? null : filter, page);
    setFailed(Boolean(error));
    if (!error) setRows(data as ShopClaim[]);
  }, [sellerId, filter, page]);

  useEffect(() => {
    const timer = setTimeout(() => void load(), 0);
    return () => clearTimeout(timer);
  }, [load]);

  const total = rows?.[0]?.total ?? 0;
  const pages = Math.max(1, Math.ceil(total / CLAIMS_PAGE_SIZE));

  return (
    <section aria-labelledby="shop-points" className="grid gap-4">
      <h2 id="shop-points" className="sr-only">{t("title")}</h2>
      <p className="text-sm text-muted-foreground">{t("intro")}</p>
      <div role="tablist" aria-label={t("filterLabel")} className="flex flex-wrap gap-1.5">
        {FILTERS.map((name) => (
          <button key={name} type="button" role="tab" aria-selected={filter === name} onClick={() => { setFilter(name); setPage(1); setNotice(null); }}
            className={cn("rounded-full px-3 py-1.5 text-sm font-semibold", filter === name ? "bg-brand-navy text-white" : "bg-muted")}>
            {t(`filters.${name}`)}
          </button>
        ))}
      </div>
      {notice && <Notice kind="info">{t(`decided.${notice}`)}</Notice>}
      {failed && <Notice kind="error">{t("loadFailed")}</Notice>}
      {!rows && !failed && <Skeleton className="h-32 rounded-3xl" />}
      {rows?.length === 0 && <p className="text-sm text-muted-foreground">{t(filter === "pending" ? "emptyPending" : "empty")}</p>}
      {rows && rows.length > 0 && (
        <ul className="grid gap-3">
          {rows.map((claim) => (
            <ClaimRow key={claim.id} claim={claim} onDecided={(result) => { setNotice(result); void load(); }} />
          ))}
        </ul>
      )}
      {pages > 1 && (
        <nav aria-label={t("pagination")} className="flex items-center justify-center gap-3">
          <button type="button" disabled={page <= 1} onClick={() => setPage(page - 1)} className={secondaryButton}>{t("previous")}</button>
          <span className="text-sm">{t("page", { page, pages })}</span>
          <button type="button" disabled={page >= pages} onClick={() => setPage(page + 1)} className={secondaryButton}>{t("next")}</button>
        </nav>
      )}
    </section>
  );
}
