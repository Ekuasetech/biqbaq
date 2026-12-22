"use client";

import { useTranslations } from "next-intl";
import { useEffect, useState, type FormEvent } from "react";
import { Notice } from "@/components/account/account-dashboard";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

const PAGE_SIZE = 20;

const secondaryButton =
  "inline-flex h-10 items-center justify-center rounded-lg border border-border px-4 text-sm font-semibold hover:bg-muted disabled:opacity-60";

type Kind = "shop" | "writer" | "portfolio";

interface LinkRow {
  kind: Kind;
  slug: string;
  name: string;
  owner_name: string | null;
  owner_email: string;
  working: boolean;
  total: number;
  /** Shops only: whether the cargo car link lists anything (an active, verified shop; Q-90). */
  cars_working: boolean | null;
}

/** The developer link for each kind, as the public API serves it. */
export function publicLinkPath(kind: Kind, slug: string) {
  const id = encodeURIComponent(slug);
  if (kind === "shop") return `/api/v1/sellers/${id}/products`;
  if (kind === "writer") return `/api/v1/writers/${id}/posts`;
  return `/api/v1/portfolios/${id}`;
}

/** A shop's cargo car developer link (Q-90). */
export const shopCarsPath = (slug: string) => `/api/v1/sellers/${encodeURIComponent(slug)}/vehicles`;

/** Every shop's, Blog Writer's and portfolio's developer link, for Super Admin (Q-88, Q-87). */
export function PublicLinksScreen() {
  const t = useTranslations("publicLinks");
  const [typed, setTyped] = useState("");
  const [search, setSearch] = useState("");
  const [kind, setKind] = useState<"" | Kind>("");
  const [page, setPage] = useState(1);
  const [rows, setRows] = useState<LinkRow[] | null>(null);
  const [failed, setFailed] = useState(false);
  const [origin, setOrigin] = useState("");

  useEffect(() => {
    const timer = setTimeout(() => setOrigin(window.location.origin), 0);
    return () => clearTimeout(timer);
  }, []);

  useEffect(() => {
    let live = true;
    void getSupabaseBrowserClient()
      .rpc("admin_list_public_links", { p_search: search || null, p_kind: kind || null, p_limit: PAGE_SIZE, p_offset: (page - 1) * PAGE_SIZE })
      .then(({ data, error }) => {
        if (!live) return;
        setFailed(Boolean(error));
        setRows(error ? [] : ((data as LinkRow[] | null) ?? []));
      });
    return () => {
      live = false;
    };
  }, [search, kind, page]);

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
        <label className="grid gap-1 text-sm font-semibold">
          {t("kind")}
          <select
            value={kind}
            onChange={(event) => {
              setPage(1);
              setKind(event.target.value as "" | Kind);
            }}
            className="h-10 rounded-lg border border-border bg-background px-3 font-normal"
          >
            <option value="">{t("allKinds")}</option>
            <option value="shop">{t("kinds.shop")}</option>
            <option value="writer">{t("kinds.writer")}</option>
            <option value="portfolio">{t("kinds.portfolio")}</option>
          </select>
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
          <LinkCard key={`${row.kind}:${row.slug}`} row={row} origin={origin} />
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

function LinkCard({ row, origin }: { row: LinkRow; origin: string }) {
  const t = useTranslations("publicLinks");
  return (
    <article aria-label={row.name} className="grid gap-2 rounded-2xl border border-border p-4">
      <div className="flex flex-wrap items-center gap-2">
        <h2 className="font-heading text-lg font-bold">{row.name}</h2>
        <span className="rounded-full bg-muted px-2 py-0.5 text-xs font-semibold">{t(`kinds.${row.kind}`)}</span>
        <StatusPill working={row.working} />
      </div>
      <p className="text-sm text-muted-foreground">
        {t("owner", { name: row.owner_name?.trim() || t("noName"), email: row.owner_email })}
      </p>
      <LinkField label={t("link")} url={`${origin}${publicLinkPath(row.kind, row.slug)}`} />
      {!row.working && <p className="text-xs text-muted-foreground">{t(`${row.kind}Off`)}</p>}
      {/* A shop's cargo cars have a link of their own (Q-90). */}
      {row.kind === "shop" && (
        <div className="mt-2 grid gap-2 border-t border-border pt-3">
          <div className="flex flex-wrap items-center gap-2">
            <span className="text-sm font-semibold">{t("carsTitle")}</span>
            <StatusPill working={Boolean(row.cars_working)} />
          </div>
          <LinkField label={t("carsLink")} url={`${origin}${shopCarsPath(row.slug)}`} names={{ copy: t("carsCopy"), open: t("carsOpen") }} />
          {!row.cars_working && <p className="text-xs text-muted-foreground">{t("carsOff")}</p>}
        </div>
      )}
    </article>
  );
}

function StatusPill({ working }: { working: boolean }) {
  const t = useTranslations("publicLinks");
  return (
    <span className={`rounded-full px-2 py-0.5 text-xs font-semibold ${working ? "bg-green-100 text-green-800 dark:bg-green-900/40 dark:text-green-200" : "bg-red-100 text-red-800 dark:bg-red-900/40 dark:text-red-200"}`}>
      {t(working ? "working" : "notWorking")}
    </span>
  );
}

/** Names for the buttons, when a card has a second link and they need telling apart. */
function LinkField({ label, url, names }: { label: string; url: string; names?: { copy: string; open: string } }) {
  const t = useTranslations("publicLinks");
  const [copied, setCopied] = useState(false);
  return (
    <>
      <label className="grid gap-1 text-sm font-semibold">
        {label}
        <input readOnly value={url} className="h-10 rounded-lg border border-border bg-muted/40 px-3 font-mono text-xs font-normal" />
      </label>
      <div className="flex flex-wrap gap-2">
        <button
          type="button"
          aria-label={names?.copy}
          onClick={() =>
            void navigator.clipboard?.writeText(url).then(
              () => setCopied(true),
              () => setCopied(false),
            )
          }
          className={secondaryButton}
        >
          {copied ? t("copied") : t("copy")}
        </button>
        <a href={url} target="_blank" rel="noopener noreferrer" aria-label={names?.open} className={secondaryButton}>
          {t("open")}
        </a>
      </div>
    </>
  );
}
