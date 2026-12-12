"use client";

import { useFormatter, useTranslations } from "next-intl";
import { useEffect, useState, useSyncExternalStore } from "react";
import { Notice } from "@/components/account/account-dashboard";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

const secondaryButton =
  "inline-flex h-10 items-center justify-center rounded-lg border border-border px-4 text-sm font-semibold hover:bg-muted disabled:opacity-60";

interface Status {
  connected: boolean;
  connected_at: string | null;
  made: number;
  waiting: number;
  failed: number;
}

const noSubscribe = () => () => {};

/** Biqbaq's YouTube channel for blog Shorts (Q-85): connected once by Super Admin, through Google. */
export function YouTubeConnection() {
  const t = useTranslations("settings.youtube");
  const format = useFormatter();
  const [status, setStatus] = useState<Status | null>(null);
  const [working, setWorking] = useState(false);
  // What happened on the way back from Google, from the address.
  const result = useSyncExternalStore(noSubscribe, () => new URLSearchParams(window.location.search).get("youtube"), () => null);

  const load = () =>
    void getSupabaseBrowserClient()
      .rpc("admin_youtube_status")
      .then(({ data, error }) => !error && setStatus(data as Status));

  useEffect(() => {
    const timer = setTimeout(load, 0);
    return () => clearTimeout(timer);
  }, []);

  async function disconnect() {
    setWorking(true);
    await getSupabaseBrowserClient().rpc("admin_disconnect_youtube");
    setWorking(false);
    load();
  }

  if (!status) return null;
  return (
    <div className="mt-4 grid gap-3 rounded-xl bg-muted/60 p-4 text-sm">
      {result && ["connected", "failed", "not_configured", "not_allowed"].includes(result) && (
        <Notice kind={result === "connected" ? "info" : "error"}>{t(`results.${result}`)}</Notice>
      )}
      <p className="font-semibold">
        {status.connected && status.connected_at
          ? t("connected", { date: format.dateTime(new Date(status.connected_at), { dateStyle: "medium" }) })
          : t("notConnected")}
      </p>
      <p className="text-muted-foreground">{t("counts", { made: Number(status.made), waiting: Number(status.waiting), failed: Number(status.failed) })}</p>
      <div className="flex flex-wrap gap-2">
        {/* A full page load: the server sends Super Admin on to Google's consent page. */}
        <button type="button" onClick={() => window.location.assign("/api/v1/youtube/connect")} className={secondaryButton}>
          {t(status.connected ? "reconnect" : "connect")}
        </button>
        {status.connected && <button type="button" disabled={working} onClick={() => void disconnect()} className={secondaryButton}>{t("disconnect")}</button>}
      </div>
      <p className="text-xs text-muted-foreground">{t("hint")}</p>
    </div>
  );
}
