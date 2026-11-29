"use client";

import { Search } from "lucide-react";
import { useFormatter, useTranslations } from "next-intl";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { cardClass, headingClass, Notice, primaryButton } from "@/components/account/account-dashboard";
import { RewardsCard } from "@/components/account/rewards-card";
import { PhoneCheck } from "@/components/rewards/phone-check";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Skeleton } from "@/components/ui/skeleton";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { useSessionUser } from "@/lib/supabase/use-session-user";
import { useLiveSearch } from "@/lib/use-live-search";
import { cn } from "@/lib/utils";
import {
  cancelSpend,
  claimErrorKey,
  claimPoints,
  CLAIMS_PAGE_SIZE,
  listMyClaims,
  listMySpends,
  parseCad,
  spendPoints,
  todayInToronto,
  type MyClaim,
  type MySpend,
} from "@/modules/rewards/claims";

const secondaryButton =
  "inline-flex h-10 items-center justify-center rounded-lg border border-border px-4 text-sm font-semibold hover:bg-muted disabled:opacity-60";

const STATUS_TONE: Record<MyClaim["status"], string> = {
  pending: "bg-amber-100 text-amber-950",
  flagged: "bg-amber-100 text-amber-950",
  confirmed: "bg-emerald-100 text-emerald-900",
  declined: "bg-red-100 text-red-900",
  rejected: "bg-red-100 text-red-900",
};

interface RewardsInfo {
  member: boolean;
  has_bonus: boolean;
  bonus_balance: number;
  bonus_spend_left: number;
  phone_required: boolean;
  phone_verified: boolean;
  phone_last4: string | null;
  enabled: boolean;
  min_sale_cad: number;
  welcome_locked: boolean;
  spend_left: number;
  points_per_cad: number;
}

interface ShopChoice {
  id: string;
  name: string;
  city: string;
}

/** Picks a verified shop by name, filtering as the buyer types. */
function ShopPicker({ id = "claim-shop", value, onChange }: { id?: string; value: ShopChoice | null; onChange: (shop: ShopChoice | null) => void }) {
  const t = useTranslations("rewards.claim");
  const [typed, setTyped] = useState("");
  const [search, setSearch] = useState("");
  const [shops, setShops] = useState<ShopChoice[]>([]);
  useLiveSearch(typed, setSearch);

  useEffect(() => {
    const term = search.trim().replace(/[%_,()]/g, " ");
    if (!term) return;
    let current = true;
    void getSupabaseBrowserClient()
      .from("public_sellers")
      .select("id, name, city")
      .eq("verified", true)
      // Points apply to groceries only (owner, 2026-11-28); the database checks it too.
      .eq("category", "food")
      .ilike("name", `%${term}%`)
      .order("name")
      .limit(8)
      .then(({ data }) => current && setShops((data ?? []) as ShopChoice[]));
    return () => {
      current = false;
    };
  }, [search]);

  if (value) {
    return (
      <div className="flex flex-wrap items-center gap-3 rounded-xl border border-border p-3 text-sm">
        <span className="font-semibold">{value.name}</span>
        <span className="text-muted-foreground">{value.city}</span>
        <button type="button" onClick={() => onChange(null)} className="ml-auto text-sm font-semibold underline underline-offset-4">{t("changeShop")}</button>
      </div>
    );
  }
  return (
    <div className="grid gap-2">
      <div className="relative">
        <Search className="pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2 text-muted-foreground" aria-hidden />
        <Input id={id} type="search" value={typed} onChange={(event) => setTyped(event.target.value)} placeholder={t("shopPlaceholder")} className="h-11 pl-9 text-base md:text-sm" />
      </div>
      {search.trim() && (
        shops.length === 0 ? (
          <p className="text-sm text-muted-foreground">{t("noShops")}</p>
        ) : (
          <ul aria-label={t("shopResults")} className="grid gap-1">
            {shops.map((shop) => (
              <li key={shop.id}>
                <button type="button" onClick={() => onChange(shop)} className="flex w-full items-center justify-between gap-3 rounded-lg px-3 py-2 text-left text-sm hover:bg-muted">
                  <span className="font-semibold">{shop.name}</span>
                  <span className="text-muted-foreground">{shop.city}</span>
                </button>
              </li>
            ))}
          </ul>
        )
      )}
    </div>
  );
}

function ClaimForm({ minimum, onClaimed }: { minimum: number; onClaimed: () => void }) {
  const t = useTranslations("rewards.claim");
  const tErrors = useTranslations("rewards.errors");
  const format = useFormatter();
  const [shop, setShop] = useState<ShopChoice | null>(null);
  const [amount, setAmount] = useState("");
  const [date, setDate] = useState(todayInToronto);
  const [working, setWorking] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const [sent, setSent] = useState(false);
  const minimumText = format.number(minimum, { style: "currency", currency: "CAD", maximumFractionDigits: 0 });

  async function submit(event: FormEvent) {
    event.preventDefault();
    setSent(false);
    if (!shop) return setFailure("shopRequired");
    const cents = parseCad(amount);
    if (cents === null || cents < minimum * 100) return setFailure("amount");
    if (!date || date > todayInToronto()) return setFailure("date");
    setWorking(true);
    setFailure(null);
    const { error } = await claimPoints(getSupabaseBrowserClient(), shop.id, cents, date);
    setWorking(false);
    if (error) return setFailure(claimErrorKey(error));
    setSent(true);
    setShop(null);
    setAmount("");
    onClaimed();
  }

  return (
    <section className={cardClass} aria-labelledby="claim-title">
      <h2 id="claim-title" className={headingClass}>{t("title")}</h2>
      <p className="mt-1 text-sm text-muted-foreground">{t("intro", { minimum: minimumText })}</p>
      <form onSubmit={submit} noValidate className="mt-4 grid gap-4">
        <div className="grid gap-1.5">
          <Label htmlFor="claim-shop">{t("shop")}</Label>
          <ShopPicker value={shop} onChange={setShop} />
        </div>
        <div className="grid gap-4 sm:grid-cols-2">
          <div className="grid gap-1.5">
            <Label htmlFor="claim-amount">{t("amount")}</Label>
            <Input id="claim-amount" inputMode="decimal" value={amount} onChange={(event) => setAmount(event.target.value)} placeholder="50.00" className="h-11 text-base md:text-sm" />
            <p className="text-xs text-muted-foreground">{t("amountHint", { minimum: minimumText })}</p>
          </div>
          <div className="grid gap-1.5">
            <Label htmlFor="claim-date">{t("date")}</Label>
            <Input id="claim-date" type="date" max={todayInToronto()} value={date} onChange={(event) => setDate(event.target.value)} className="h-11 text-base md:text-sm" />
          </div>
        </div>
        {failure && <Notice kind="error">{tErrors(failure, { minimum: minimumText })}</Notice>}
        {sent && <Notice kind="info">{t("sent")}</Notice>}
        <button type="submit" disabled={working} className={cn(primaryButton, "w-fit")}>{working ? t("sending") : t("submit")}</button>
      </form>
    </section>
  );
}

function ClaimList({ refresh }: { refresh: number }) {
  const t = useTranslations("rewards.history");
  const format = useFormatter();
  const [rows, setRows] = useState<MyClaim[] | null>(null);
  const [page, setPage] = useState(1);
  const [failed, setFailed] = useState(false);
  // When the list was loaded, to tell whether points are still waiting.
  const [loadedAt, setLoadedAt] = useState<number | null>(null);

  const load = useCallback(async () => {
    const { data, error } = await listMyClaims(getSupabaseBrowserClient(), page);
    setFailed(Boolean(error));
    if (!error) {
      setRows(data as MyClaim[]);
      setLoadedAt(Date.now());
    }
  }, [page]);

  useEffect(() => {
    const timer = setTimeout(() => void load(), 0);
    return () => clearTimeout(timer);
  }, [load, refresh]);

  const total = rows?.[0]?.total ?? 0;
  const pages = Math.max(1, Math.ceil(total / CLAIMS_PAGE_SIZE));
  const money = (minor: number) => format.number(minor / 100, { style: "currency", currency: "CAD" });

  function result(claim: MyClaim) {
    if (claim.status !== "confirmed") return claim.reason ? t("why", { reason: claim.reason }) : t(`statusHelp.${claim.status}`);
    if (claim.outcome === "qualifying") return t("qualified");
    if (claim.outcome === "earning") {
      const waiting = claim.available_at && loadedAt !== null && new Date(claim.available_at).getTime() > loadedAt;
      return waiting
        ? t("earnedWaiting", { points: format.number(claim.points), date: format.dateTime(new Date(claim.available_at!), { dateStyle: "medium" }) })
        : t("earned", { points: format.number(claim.points) });
    }
    return t(`noPoints.${claim.outcome_reason ?? "other"}`);
  }

  return (
    <section className={cardClass} aria-labelledby="claims-title">
      <h2 id="claims-title" className={headingClass}>{t("title")}</h2>
      {failed && <div className="mt-3"><Notice kind="error">{t("loadFailed")}</Notice></div>}
      {!rows && !failed && <Skeleton className="mt-3 h-24 rounded-2xl" />}
      {rows?.length === 0 && <p className="mt-3 text-sm text-muted-foreground">{t("empty")}</p>}
      {rows && rows.length > 0 && (
        <ul className="mt-3 grid gap-2">
          {rows.map((claim) => (
            <li key={claim.id}>
              <article aria-label={t("claimFor", { shop: claim.shop_name })} className="grid gap-1 rounded-2xl border border-border p-3 text-sm">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <span className="font-semibold">{claim.shop_name}</span>
                  <span className={cn("rounded-full px-2.5 py-0.5 text-xs font-semibold", STATUS_TONE[claim.status])}>{t(`status.${claim.status}`)}</span>
                </div>
                <p className="text-muted-foreground">
                  {money(claim.amount_minor)} · {format.dateTime(new Date(`${claim.purchased_on}T12:00:00`), { dateStyle: "medium" })}
                </p>
                <p className="break-words">{result(claim)}</p>
              </article>
            </li>
          ))}
        </ul>
      )}
      {pages > 1 && (
        <nav aria-label={t("pagination")} className="mt-3 flex items-center justify-center gap-3">
          <button type="button" disabled={page <= 1} onClick={() => setPage(page - 1)} className={secondaryButton}>{t("previous")}</button>
          <span className="text-sm">{t("page", { page, pages })}</span>
          <button type="button" disabled={page >= pages} onClick={() => setPage(page + 1)} className={secondaryButton}>{t("next")}</button>
        </nav>
      )}
    </section>
  );
}

/** A marketer's referral bonus points (Q-82), spendable at once on groceries. */
function BonusCard({ balance, pointsPerCad }: { balance: number; pointsPerCad: number }) {
  const t = useTranslations("rewards.bonus");
  const format = useFormatter();
  return (
    <section className={cardClass} aria-labelledby="bonus-title">
      <h2 id="bonus-title" className={headingClass}>{t("title")}</h2>
      <p className="mt-3 text-3xl font-extrabold tabular-nums">
        {t("balance", { points: format.number(balance) })}
        <span className="ml-2 text-base font-semibold text-muted-foreground">
          {t("worth", { value: format.number(balance / Math.max(pointsPerCad, 1), { style: "currency", currency: "CAD" }) })}
        </span>
      </p>
      <p className="mt-2 text-sm text-muted-foreground">{t("intro")}</p>
    </section>
  );
}

/**
 * Using points at a verified grocery shop (stage 3, Q-80): the points are set aside at once, and
 * the shop confirms it took that much off the purchase.
 */
function SpendForm({ left, pointsPerCad, onSent, wallet = "buyer" }: { left: number; pointsPerCad: number; onSent: () => void; wallet?: "buyer" | "bonus" }) {
  const t = useTranslations(wallet === "bonus" ? "rewards.bonusSpend" : "rewards.spend");
  const tErrors = useTranslations("rewards.errors");
  const format = useFormatter();
  const [shop, setShop] = useState<ShopChoice | null>(null);
  const [points, setPoints] = useState("");
  const [working, setWorking] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const [sent, setSent] = useState(false);
  const cad = (value: number) => format.number(value / Math.max(pointsPerCad, 1), { style: "currency", currency: "CAD" });
  const asked = /^\d+$/.test(points.trim()) ? Number(points.trim()) : null;

  async function submit(event: FormEvent) {
    event.preventDefault();
    setSent(false);
    if (!shop) return setFailure("shopRequired");
    if (asked === null || asked <= 0) return setFailure("points");
    if (asked > left) return setFailure("monthly");
    setWorking(true);
    setFailure(null);
    const { error } = await spendPoints(getSupabaseBrowserClient(), shop.id, asked, wallet);
    setWorking(false);
    if (error) return setFailure(claimErrorKey(error));
    setSent(true);
    setShop(null);
    setPoints("");
    onSent();
  }

  return (
    <section className={cardClass} aria-labelledby={`spend-title-${wallet}`}>
      <h2 id={`spend-title-${wallet}`} className={headingClass}>{t("title")}</h2>
      <p className="mt-1 text-sm text-muted-foreground">{t("intro", { left: format.number(left), value: cad(left) })}</p>
      <form onSubmit={submit} noValidate className="mt-4 grid gap-4">
        <div className="grid gap-1.5">
          <Label htmlFor={`spend-shop-${wallet}`}>{t("shop")}</Label>
          <ShopPicker id={`spend-shop-${wallet}`} value={shop} onChange={setShop} />
        </div>
        <div className="grid max-w-xs gap-1.5">
          <Label htmlFor={`spend-points-${wallet}`}>{t("points")}</Label>
          <Input id={`spend-points-${wallet}`} inputMode="numeric" value={points} onChange={(event) => setPoints(event.target.value)} className="h-11 text-base md:text-sm" />
          <p className="text-xs text-muted-foreground">{asked ? t("worth", { value: cad(asked) }) : t("pointsHint", { left: format.number(left) })}</p>
        </div>
        {failure && <Notice kind="error">{tErrors(failure, { minimum: "", left: format.number(left) })}</Notice>}
        {sent && <Notice kind="info">{t("sent")}</Notice>}
        <button type="submit" disabled={working} className={cn(primaryButton, "w-fit")}>{working ? t("sending") : t("submit")}</button>
      </form>
    </section>
  );
}

const SPEND_TONE: Record<MySpend["status"], string> = {
  pending: "bg-amber-100 text-amber-950",
  confirmed: "bg-emerald-100 text-emerald-900",
  declined: "bg-red-100 text-red-900",
  cancelled: "bg-muted text-foreground",
};

function SpendList({ refresh, onChanged }: { refresh: number; onChanged: () => void }) {
  const t = useTranslations("rewards.uses");
  const format = useFormatter();
  const [rows, setRows] = useState<MySpend[] | null>(null);
  const [page, setPage] = useState(1);
  const [failed, setFailed] = useState(false);

  const load = useCallback(async () => {
    const { data, error } = await listMySpends(getSupabaseBrowserClient(), page);
    setFailed(Boolean(error));
    if (!error) setRows(data as MySpend[]);
  }, [page]);

  useEffect(() => {
    const timer = setTimeout(() => void load(), 0);
    return () => clearTimeout(timer);
  }, [load, refresh]);

  async function cancel(id: string) {
    const { error } = await cancelSpend(getSupabaseBrowserClient(), id);
    if (!error) onChanged();
    void load();
  }

  const total = rows?.[0]?.total ?? 0;
  const pages = Math.max(1, Math.ceil(total / CLAIMS_PAGE_SIZE));
  if (rows?.length === 0) return null;
  return (
    <section className={cardClass} aria-labelledby="uses-title">
      <h2 id="uses-title" className={headingClass}>{t("title")}</h2>
      {failed && <div className="mt-3"><Notice kind="error">{t("loadFailed")}</Notice></div>}
      {!rows && !failed && <Skeleton className="mt-3 h-20 rounded-2xl" />}
      {rows && rows.length > 0 && (
        <ul className="mt-3 grid gap-2">
          {rows.map((use) => (
            <li key={use.id}>
              <article aria-label={t("useAt", { shop: use.shop_name })} className="grid gap-1 rounded-2xl border border-border p-3 text-sm">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <span className="font-semibold">
                    {use.shop_name}
                    {use.wallet === "bonus" && <span className="ml-2 text-xs font-medium text-muted-foreground">{t("bonusPoints")}</span>}
                  </span>
                  <span className={cn("rounded-full px-2.5 py-0.5 text-xs font-semibold", SPEND_TONE[use.status])}>
                    {use.status === "confirmed" && use.settled ? t("settled") : t(`status.${use.status}`)}
                  </span>
                </div>
                <p className="text-muted-foreground">
                  {t("amount", { points: format.number(use.points), value: format.number(use.value_minor / 100, { style: "currency", currency: "CAD" }) })}
                  {" · "}
                  {format.dateTime(new Date(use.created_at), { dateStyle: "medium" })}
                </p>
                {use.reason && <p className="break-words">{t("why", { reason: use.reason })}</p>}
                {use.status === "pending" && (
                  <button type="button" onClick={() => void cancel(use.id)} className="w-fit text-sm font-semibold underline underline-offset-4">{t("cancel")}</button>
                )}
              </article>
            </li>
          ))}
        </ul>
      )}
      {pages > 1 && (
        <nav aria-label={t("pagination")} className="mt-3 flex items-center justify-center gap-3">
          <button type="button" disabled={page <= 1} onClick={() => setPage(page - 1)} className={secondaryButton}>{t("previous")}</button>
          <span className="text-sm">{t("page", { page, pages })}</span>
          <button type="button" disabled={page >= pages} onClick={() => setPage(page + 1)} className={secondaryButton}>{t("next")}</button>
        </nav>
      )}
    </section>
  );
}

/**
 * The buyer's Reward points page (PRD §13A, Q-79, Q-80): their points, using them at a grocery
 * shop once unlocked, claiming points for purchases, and what became of each.
 */
export function BuyerRewards() {
  const t = useTranslations("rewards");
  const user = useSessionUser();
  const [info, setInfo] = useState<RewardsInfo | null | undefined>(undefined);
  const [refresh, setRefresh] = useState(0);
  const bump = () => setRefresh((value) => value + 1);

  useEffect(() => {
    if (!user) return;
    let current = true;
    void getSupabaseBrowserClient()
      .rpc("my_rewards")
      .then(({ data, error }) => current && setInfo(error ? null : (data as RewardsInfo)));
    return () => {
      current = false;
    };
  }, [user, refresh]);

  if (user === undefined || (user && info === undefined)) return <Skeleton className="h-64 rounded-3xl" />;
  // While Super Admin requires a phone check (Q-84), claiming and spending wait for it.
  const needsPhone = Boolean(info?.enabled && info.phone_required && !info.phone_verified);
  const canAct = Boolean(info?.enabled) && !needsPhone;
  if (!user || !(info?.member || info?.has_bonus)) {
    return (
      <div className={cn(cardClass, "mx-auto max-w-lg text-center")}>
        <p className="text-sm text-muted-foreground">{t("notMember")}</p>
      </div>
    );
  }
  return (
    <div className="grid items-start gap-4 lg:grid-cols-2">
      <div className="grid gap-4">
        {needsPhone && <PhoneCheck onVerified={bump} />}
        {info.phone_verified && info.phone_last4 && <p className="text-sm text-muted-foreground">{t("phone.verified", { last4: info.phone_last4 })}</p>}
        {info.has_bonus && <BonusCard balance={info.bonus_balance} pointsPerCad={info.points_per_cad} />}
        {canAct && info.has_bonus && info.bonus_spend_left > 0 && (
          <SpendForm wallet="bonus" left={info.bonus_spend_left} pointsPerCad={info.points_per_cad} onSent={bump} />
        )}
        <RewardsCard refresh={refresh} />
        {canAct && info.member && !info.welcome_locked && info.spend_left > 0 && (
          <SpendForm left={info.spend_left} pointsPerCad={info.points_per_cad} onSent={bump} />
        )}
        {info.enabled && info.member && !info.welcome_locked && info.spend_left === 0 && <Notice kind="info">{t("spend.noneLeft")}</Notice>}
        {canAct && info.member ? <ClaimForm minimum={info.min_sale_cad} onClaimed={bump} /> : null}
      </div>
      <div className="grid gap-4">
        <SpendList refresh={refresh} onChanged={bump} />
        {info.member && <ClaimList refresh={refresh} />}
      </div>
    </div>
  );
}
