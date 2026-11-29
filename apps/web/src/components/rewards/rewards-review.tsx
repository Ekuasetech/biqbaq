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
import { Input } from "@/components/ui/input";
import {
  claimErrorKey,
  CLAIMS_PAGE_SIZE,
  listFlaggedClaims,
  listPayouts,
  listPayoutUses,
  listSettlements,
  reviewClaim,
  settleUses,
  type FlaggedClaim,
  type Payout,
  type PayoutUse,
  type Settlement,
} from "@/modules/rewards/claims";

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

/** One shop's unpaid uses: checked, then marked paid after Super Admin's e-Transfer. */
function PayoutRow({ payout, onSettled }: { payout: Payout; onSettled: () => void }) {
  const t = useTranslations("rewardsReview.payouts");
  const tErrors = useTranslations("rewards.errors");
  const format = useFormatter();
  const [uses, setUses] = useState<PayoutUse[] | null>(null);
  const [open, setOpen] = useState(false);
  const [reference, setReference] = useState("");
  const [working, setWorking] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const money = (minor: number) => format.number(minor / 100, { style: "currency", currency: "CAD" });

  async function show() {
    setOpen(true);
    const { data, error } = await listPayoutUses(getSupabaseBrowserClient(), payout.seller_id);
    if (error) setFailure(claimErrorKey(error));
    else setUses(data as PayoutUse[]);
  }

  async function settle(event: FormEvent) {
    event.preventDefault();
    if (!uses?.length) return;
    setWorking(true);
    setFailure(null);
    // Only the uses shown here: any that arrive meanwhile stay unpaid for next time.
    const { error } = await settleUses(getSupabaseBrowserClient(), payout.seller_id, uses.map((use) => use.id), reference);
    setWorking(false);
    if (error) return setFailure(claimErrorKey(error));
    onSettled();
  }

  const shownTotal = (uses ?? []).reduce((sum, use) => sum + Number(use.value_minor), 0);
  return (
    <li>
      <article aria-label={t("owedTo", { shop: payout.shop_name })} className={cn(cardClass, "grid gap-2 p-4 sm:p-5")}>
        <div className="flex flex-wrap items-center justify-between gap-2">
          <span className="font-semibold">{payout.shop_name}</span>
          <span className="text-lg font-extrabold">{money(Number(payout.total_minor))}</span>
        </div>
        <p className="text-sm text-muted-foreground">
          {t("summary", { uses: Number(payout.uses), points: format.number(Number(payout.points)), since: format.dateTime(new Date(payout.oldest), { dateStyle: "medium" }) })}
        </p>
        {!open ? (
          <button type="button" onClick={() => void show()} className={cn(secondaryButton, "w-fit")}>{t("check")}</button>
        ) : (
          <div className="grid gap-3">
            {!uses && !failure && <Skeleton className="h-16 rounded-2xl" />}
            {uses && (
              <ul aria-label={t("usesLabel", { shop: payout.shop_name })} className="grid gap-1 text-sm">
                {uses.map((use) => (
                  <li key={use.id} className="flex flex-wrap justify-between gap-2 rounded-lg bg-muted/50 px-3 py-2">
                    <span>{use.buyer_name ?? use.buyer_email} · {format.dateTime(new Date(use.decided_at), { dateStyle: "medium" })}</span>
                    <span className="font-semibold">{t("use", { points: format.number(use.points), value: money(Number(use.value_minor)) })}</span>
                  </li>
                ))}
              </ul>
            )}
            {uses && uses.length > 0 && (
              <form onSubmit={settle} noValidate className="grid gap-2">
                <Label htmlFor={`reference-${payout.seller_id}`}>{t("reference")}</Label>
                <Input id={`reference-${payout.seller_id}`} value={reference} maxLength={200} onChange={(event) => setReference(event.target.value)} className="h-11 max-w-sm text-base md:text-sm" />
                <p className="text-xs text-muted-foreground">{t("referenceHint")}</p>
                <button type="submit" disabled={working} className={cn(primaryButton, "w-fit")}>{t("markPaid", { total: money(shownTotal) })}</button>
              </form>
            )}
          </div>
        )}
        {failure && <Notice kind="error">{tErrors(failure, { minimum: "", left: "" })}</Notice>}
      </article>
    </li>
  );
}

/** What each shop is owed, and the payments already recorded (PRD §13A, Q-81). */
function Payouts() {
  const t = useTranslations("rewardsReview.payouts");
  const format = useFormatter();
  const [rows, setRows] = useState<Payout[] | null>(null);
  const [history, setHistory] = useState<Settlement[] | null>(null);
  const [failed, setFailed] = useState(false);
  const [notice, setNotice] = useState(false);

  const load = useCallback(async () => {
    const supabase = getSupabaseBrowserClient();
    const [owed, paid] = await Promise.all([listPayouts(supabase), listSettlements(supabase, 1)]);
    setFailed(Boolean(owed.error || paid.error));
    if (!owed.error) setRows(owed.data as Payout[]);
    if (!paid.error) setHistory(paid.data as Settlement[]);
  }, []);

  useEffect(() => {
    const timer = setTimeout(() => void load(), 0);
    return () => clearTimeout(timer);
  }, [load]);

  const money = (minor: number) => format.number(minor / 100, { style: "currency", currency: "CAD" });
  const owedTotal = (rows ?? []).reduce((sum, row) => sum + Number(row.total_minor), 0);
  return (
    <div className="grid gap-6">
      <section aria-labelledby="payouts-title" className="grid gap-4">
        <div>
          <h2 id="payouts-title" className="font-heading text-xl font-extrabold tracking-tight">{t("title")}</h2>
          <p className="mt-1 text-sm text-muted-foreground">{t("intro")}</p>
        </div>
        {notice && <Notice kind="info">{t("paid")}</Notice>}
        {failed && <Notice kind="error">{t("loadFailed")}</Notice>}
        {!rows && !failed && <Skeleton className="h-32 rounded-3xl" />}
        {rows?.length === 0 && <p className="text-sm text-muted-foreground">{t("empty")}</p>}
        {rows && rows.length > 0 && (
          <>
            <p className="text-sm font-semibold">{t("owedTotal", { total: money(owedTotal), shops: rows.length })}</p>
            <ul className="grid gap-3">
              {rows.map((payout) => <PayoutRow key={payout.seller_id} payout={payout} onSettled={() => { setNotice(true); void load(); }} />)}
            </ul>
          </>
        )}
      </section>
      <section aria-labelledby="payments-title" className="grid gap-3">
        <h2 id="payments-title" className="font-heading text-xl font-extrabold tracking-tight">{t("historyTitle")}</h2>
        {history?.length === 0 && <p className="text-sm text-muted-foreground">{t("historyEmpty")}</p>}
        {history && history.length > 0 && (
          <ul className="grid gap-2">
            {history.map((payment) => (
              <li key={payment.id} className="grid gap-0.5 rounded-2xl border border-border p-3 text-sm">
                <div className="flex flex-wrap justify-between gap-2">
                  <span className="font-semibold">{payment.shop_name}</span>
                  <span className="font-semibold">{money(Number(payment.total_minor))}</span>
                </div>
                <span className="text-muted-foreground">
                  {t("payment", { uses: payment.uses, date: format.dateTime(new Date(payment.created_at), { dateStyle: "medium" }), by: payment.settled_by_name ?? "—" })}
                  {payment.reference ? ` · ${t("ref", { reference: payment.reference })}` : ""}
                </span>
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}

/**
 * Super Admin's Reward points page (PRD §13A, Q-79, Q-81): quick first purchases waiting for
 * review, and paying shops for the points buyers used there.
 */
export function RewardsReviewScreen() {
  const t = useTranslations("rewardsReview");
  const [panel, setPanel] = useState<"payouts" | "flagged">("payouts");
  return (
    <SuperAdminOnly>
      <div className="grid gap-4">
        <div role="tablist" aria-label={t("panelsLabel")} className="flex gap-1 border-b border-border">
          {(["payouts", "flagged"] as const).map((name) => (
            <button key={name} type="button" role="tab" aria-selected={panel === name} onClick={() => setPanel(name)}
              className={cn("-mb-px border-b-2 px-4 py-2 text-sm font-semibold", panel === name ? "border-brand-red" : "border-transparent text-muted-foreground")}>
              {t(`panels.${name}`)}
            </button>
          ))}
        </div>
        {panel === "payouts" ? <Payouts /> : <FlaggedClaims />}
      </div>
    </SuperAdminOnly>
  );
}
