"use client";

import { useTranslations } from "next-intl";
import { useEffect, useState } from "react";
import { cardClass, headingClass, primaryButton } from "@/components/account/account-dashboard";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { writerApiUrl } from "@/modules/public-store-api/writers";

const secondaryButton =
  "inline-flex h-10 items-center justify-center rounded-lg border border-border px-4 text-sm font-semibold hover:bg-muted";

/**
 * A Blog Writer's public API link (Q-73), for their own website. Shows nothing until the
 * address is known, or for anyone who is not an active writer.
 */
export function WriterApi() {
  const t = useTranslations("writerApi");
  const [slug, setSlug] = useState<string | null>(null);
  const [copied, setCopied] = useState<"yes" | "no" | null>(null);

  useEffect(() => {
    let current = true;
    getSupabaseBrowserClient()
      .rpc("my_blog_writer_slug")
      .then(({ data }) => {
        if (current && typeof data === "string") setSlug(data);
      });
    return () => {
      current = false;
    };
  }, []);

  if (!slug) return null;
  const site = process.env.NEXT_PUBLIC_SITE_URL ?? window.location.origin;
  const url = writerApiUrl(site, slug);

  async function copy() {
    try {
      await navigator.clipboard.writeText(url);
      setCopied("yes");
    } catch {
      // Some browsers refuse without permission. The address is shown, so it can be selected by hand.
      setCopied("no");
    }
  }

  return (
    <section aria-labelledby="writer-api" className={cardClass}>
      <h2 id="writer-api" className={headingClass}>{t("title")}</h2>
      <p className="mt-1 text-sm text-muted-foreground">{t("intro")}</p>
      <div className="mt-4 grid gap-2">
        <label htmlFor="writer-api-url" className="text-sm font-medium">{t("address")}</label>
        <input
          id="writer-api-url"
          readOnly
          value={url}
          onFocus={(event) => event.currentTarget.select()}
          className="h-11 w-full min-w-0 rounded-lg border border-input bg-muted/40 px-3 font-mono text-xs sm:text-sm"
        />
        <div className="flex flex-wrap gap-2">
          <button type="button" onClick={() => void copy()} aria-label={t("copyLabel")} className={primaryButton}>{t("copy")}</button>
          <a href={url} target="_blank" rel="noopener noreferrer" aria-label={t("openLabel")} className={secondaryButton}>{t("open")}</a>
        </div>
        <p role="status" className="min-h-5 text-sm">{copied === "yes" ? t("copied") : copied === "no" ? t("copyFailed") : null}</p>
        <details className="text-sm">
          <summary className="cursor-pointer font-semibold">{t("forDeveloper")}</summary>
          <ul className="mt-2 grid list-disc gap-1 pl-5 text-muted-foreground">
            {(["what", "options", "links", "limits"] as const).map((note) => (
              <li key={note}>{t(`developer.${note}`)}</li>
            ))}
          </ul>
        </details>
      </div>
    </section>
  );
}
