"use client";

import { useFormatter, useTranslations } from "next-intl";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { Notice, StatusPill } from "@/components/account/account-dashboard";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { refreshPortfolios } from "@/modules/portfolio/actions";
import { portfolioErrorKey } from "@/modules/portfolio/contract";

const PAGE_SIZE = 20;

const secondaryButton =
  "inline-flex h-10 items-center justify-center rounded-lg border border-border px-4 text-sm font-semibold hover:bg-muted disabled:opacity-60";

interface PortfolioRow {
  user_id: string;
  slug: string;
  name: string | null;
  email: string;
  published: boolean;
  hidden_at: string | null;
  hidden_reason: string | null;
  updated_at: string;
  total: number;
}

/** Every portfolio, for Super Admin to hide or restore (Q-87). Hiding is audited. */
export function PortfoliosAdmin() {
  const t = useTranslations("portfoliosAdmin");
  const [typed, setTyped] = useState("");
  const [search, setSearch] = useState("");
  const [page, setPage] = useState(1);
  const [rows, setRows] = useState<PortfolioRow[] | null>(null);
  const [failed, setFailed] = useState(false);

  const load = useCallback(async () => {
    const { data, error } = await getSupabaseBrowserClient().rpc("admin_list_portfolios", {
      p_search: search || null,
      p_limit: PAGE_SIZE,
      p_offset: (page - 1) * PAGE_SIZE,
    });
    setFailed(Boolean(error));
    setRows(error ? [] : ((data as PortfolioRow[] | null) ?? []));
  }, [search, page]);

  useEffect(() => {
    const timer = setTimeout(() => void load(), 0);
    return () => clearTimeout(timer);
  }, [load]);

  function submit(event: FormEvent) {
    event.preventDefault();
    setPage(1);
    setSearch(typed.trim().slice(0, 100));
  }

  const total = rows?.[0] ? Number(rows[0].total) : 0;
  const pages = Math.max(1, Math.ceil(total / PAGE_SIZE));

  return (
    <div className="grid gap-5">
      <form onSubmit={submit} className="flex flex-wrap items-end gap-2">
        <label className="grid flex-1 gap-1 text-sm font-semibold">
          {t("search")}
          <input value={typed} onChange={(event) => setTyped(event.target.value)} maxLength={100} className="h-10 rounded-lg border border-border bg-background px-3 font-normal" />
        </label>
        <button type="submit" className={secondaryButton}>
          {t("searchButton")}
        </button>
      </form>

      {failed && <Notice kind="error">{t("loadError")}</Notice>}
      {rows && !failed && <p className="text-sm text-muted-foreground">{t("count", { count: total })}</p>}
      {rows && !failed && rows.length === 0 && <p className="rounded-xl bg-muted/60 p-5 text-sm text-muted-foreground">{t("empty")}</p>}

      <div className="grid gap-3">
        {rows?.map((row) => (
          <PortfolioCard key={row.user_id} row={row} onChanged={load} />
        ))}
      </div>

      {pages > 1 && (
        <nav aria-label={t("pagination")} className="flex items-center justify-between gap-2">
          <button type="button" disabled={page <= 1} onClick={() => setPage(page - 1)} className={secondaryButton}>
            {t("previous")}
          </button>
          <span className="text-sm text-muted-foreground">{t("page", { page, pages })}</span>
          <button type="button" disabled={page >= pages} onClick={() => setPage(page + 1)} className={secondaryButton}>
            {t("next")}
          </button>
        </nav>
      )}
    </div>
  );
}

function PortfolioCard({ row, onChanged }: { row: PortfolioRow; onChanged: () => Promise<void> }) {
  const t = useTranslations("portfoliosAdmin");
  const tErrors = useTranslations("portfolio.errors");
  const format = useFormatter();
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const name = row.name?.trim() || t("noName");

  async function setHidden(hidden: boolean) {
    if (hidden && !reason.trim()) {
      setError(tErrors("REASON_REQUIRED"));
      return;
    }
    setBusy(true);
    const result = await getSupabaseBrowserClient().rpc("admin_set_portfolio_hidden", { p_user: row.user_id, p_hidden: hidden, p_reason: hidden ? reason.trim() : null });
    if (!result.error) await refreshPortfolios().catch(() => undefined);
    setBusy(false);
    setError(result.error ? tErrors(portfolioErrorKey(result.error)) : null);
    if (!result.error) {
      setReason("");
      await onChanged();
    }
  }

  return (
    <article aria-label={name} className="grid gap-2 rounded-2xl border border-border p-4">
      <div className="flex flex-wrap items-center gap-2">
        <h2 className="font-heading text-lg font-bold">{name}</h2>
        <StatusPill tone={row.hidden_at ? "bad" : row.published ? "good" : "neutral"}>{t(row.hidden_at ? "hidden" : row.published ? "published" : "draft")}</StatusPill>
      </div>
      <p className="text-sm text-muted-foreground">
        {row.email} · {t("updated", { date: format.dateTime(new Date(row.updated_at), { dateStyle: "medium" }) })}
      </p>
      {row.published && !row.hidden_at ? (
        <a href={`/portfolio/${encodeURIComponent(row.slug)}`} target="_blank" rel="noopener noreferrer" className="justify-self-start text-sm font-semibold text-primary underline-offset-2 hover:underline">
          {t("view")}
        </a>
      ) : null}
      {row.hidden_at ? (
        <>
          <p className="text-sm">{t("hiddenBecause", { reason: row.hidden_reason ?? "" })}</p>
          <button type="button" disabled={busy} onClick={() => void setHidden(false)} className={`${secondaryButton} justify-self-start`}>
            {t("restore")}
          </button>
        </>
      ) : (
        <div className="flex flex-wrap items-end gap-2">
          <label className="grid flex-1 gap-1 text-sm font-semibold">
            {t("reason")}
            <input value={reason} onChange={(event) => setReason(event.target.value)} maxLength={500} className="h-10 rounded-lg border border-border bg-background px-3 font-normal" />
          </label>
          <button type="button" disabled={busy} onClick={() => void setHidden(true)} className={secondaryButton}>
            {t("hide")}
          </button>
        </div>
      )}
      {error ? <Notice kind="error">{error}</Notice> : null}
    </article>
  );
}
