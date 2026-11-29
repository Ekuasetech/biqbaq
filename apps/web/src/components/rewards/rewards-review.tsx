"use client";

import { useFormatter, useTranslations } from "next-intl";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { cardClass, Notice, primaryButton } from "@/components/account/account-dashboard";
import { SuperAdminOnly } from "@/components/admin/role-applications";
import { Label } from "@/components/ui/label";
import { Skeleton } from "@/components/ui/skeleton";
import { Textarea } from "@/components/ui/textarea";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";
import { claimErrorKey, CLAIMS_PAGE_SIZE, listFlaggedClaims, reviewClaim, type FlaggedClaim } from "@/modules/rewards/claims";

const secondaryButton =
  "inline-flex h-10 items-center justify-center rounded-lg border border-border px-4 text-sm font-semibold hover:bg-muted disabled:opacity-60";

function FlaggedRow({ claim, onDone }: { claim: FlaggedClaim; onDone: (result: "approved" | "rejected") => void }) {
  const t = useTranslations("rewardsReview");
  const tErrors = useTranslations("rewards.errors");
  const format = useFormatter();
  const [rejecting, setRejecting] = useState(false);
  const [reason, setReason] = useState("");
  const [working, setWorking] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const when = (iso: string) => format.dateTime(new Date(iso), { dateStyle: "medium", timeStyle: "short" });

  async function decide(approve: boolean, event?: FormEvent) {
    event?.preventDefault();
    if (!approve && !reason.trim()) return setFailure("reasonRequired");
    setWorking(true);
    setFailure(null);
    const { error } = await reviewClaim(getSupabaseBrowserClient(), claim.id, approve, approve ? undefined : reason);
    setWorking(false);
    if (error) return setFailure(claimErrorKey(error));
    onDone(approve ? "approved" : "rejected");
  }

  return (
    <li>
      <article aria-label={t("claimBy", { buyer: claim.buyer_name ?? claim.buyer_email })} className={cn(cardClass, "grid gap-2 p-4 sm:p-5")}>
        <div className="flex flex-wrap items-center justify-between gap-2">
          <span className="font-semibold">{claim.buyer_name ?? claim.buyer_email}</span>
          <span className="text-sm font-semibold">{format.number(claim.amount_minor / 100, { style: "currency", currency: "CAD" })}</span>
        </div>
        <p className="text-sm text-muted-foreground">{claim.buyer_email}</p>
        <p className="text-sm">{t("details", { shop: claim.shop_name, bought: format.dateTime(new Date(`${claim.purchased_on}T12:00:00`), { dateStyle: "medium" }) })}</p>
        <p className="text-sm text-muted-foreground">
          {t("timing", { joined: when(claim.buyer_joined), confirmed: claim.confirmed_at ? when(claim.confirmed_at) : "—" })}
        </p>
        {rejecting ? (
          <form onSubmit={(event) => void decide(false, event)} noValidate className="grid gap-2">
            <Label htmlFor={`reject-${claim.id}`}>{t("reasonLabel")}</Label>
            <Textarea id={`reject-${claim.id}`} value={reason} rows={2} maxLength={500} onChange={(event) => setReason(event.target.value)} />
            <p className="text-xs text-muted-foreground">{t("reasonHint")}</p>
            <div className="flex flex-wrap gap-2">
              <button type="submit" disabled={working} className={primaryButton}>{t("confirmReject")}</button>
              <button type="button" onClick={() => setRejecting(false)} className={secondaryButton}>{t("cancel")}</button>
            </div>
          </form>
        ) : (
          <div className="flex flex-wrap gap-2">
            <button type="button" disabled={working} onClick={() => void decide(true)} className={primaryButton}>{t("approve")}</button>
            <button type="button" disabled={working} onClick={() => setRejecting(true)} className={secondaryButton}>{t("reject")}</button>
          </div>
        )}
        {failure && <Notice kind="error">{tErrors(failure, { minimum: "" })}</Notice>}
      </article>
    </li>
  );
}

function FlaggedClaims() {
  const t = useTranslations("rewardsReview");
  const [rows, setRows] = useState<FlaggedClaim[] | null>(null);
  const [page, setPage] = useState(1);
  const [failed, setFailed] = useState(false);
  const [notice, setNotice] = useState<"approved" | "rejected" | null>(null);

  const load = useCallback(async () => {
    const { data, error } = await listFlaggedClaims(getSupabaseBrowserClient(), page);
    setFailed(Boolean(error));
    if (!error) setRows(data as FlaggedClaim[]);
  }, [page]);

  useEffect(() => {
    const timer = setTimeout(() => void load(), 0);
    return () => clearTimeout(timer);
  }, [load]);

  const total = rows?.[0]?.total ?? 0;
  const pages = Math.max(1, Math.ceil(total / CLAIMS_PAGE_SIZE));
  return (
    <section aria-labelledby="flagged-title" className="grid gap-4">
      <div>
        <h2 id="flagged-title" className="font-heading text-xl font-extrabold tracking-tight">{t("flaggedTitle")}</h2>
        <p className="mt-1 text-sm text-muted-foreground">{t("flaggedIntro")}</p>
      </div>
      {notice && <Notice kind="info">{t(`done.${notice}`)}</Notice>}
      {failed && <Notice kind="error">{t("loadFailed")}</Notice>}
      {!rows && !failed && <Skeleton className="h-32 rounded-3xl" />}
      {rows?.length === 0 && <p className="text-sm text-muted-foreground">{t("empty")}</p>}
      {rows && rows.length > 0 && (
        <ul className="grid gap-3">
          {rows.map((claim) => <FlaggedRow key={claim.id} claim={claim} onDone={(result) => { setNotice(result); void load(); }} />)}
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

/** Super Admin's Reward points page (PRD §13A, Q-79): quick first purchases waiting for review. */
export function RewardsReviewScreen() {
  return (
    <SuperAdminOnly>
      <FlaggedClaims />
    </SuperAdminOnly>
  );
}
