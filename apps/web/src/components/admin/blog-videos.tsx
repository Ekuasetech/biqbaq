"use client";

import { useFormatter, useTranslations } from "next-intl";
import { useEffect, useState } from "react";
import { Notice } from "@/components/account/account-dashboard";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { shareCaption } from "@/modules/blog-video/script";

const BUCKET = "blog-videos";
const LINK_SECONDS = 60 * 60;

const primaryButton =
  "inline-flex h-11 items-center justify-center rounded-lg bg-brand-red px-5 text-sm font-semibold text-white hover:opacity-90 disabled:opacity-60";
const secondaryButton =
  "inline-flex h-11 items-center justify-center rounded-lg border border-border px-4 text-sm font-semibold hover:bg-muted disabled:opacity-60";

interface Video {
  post_id: string;
  title: string;
  slug: string;
  youtube_id: string | null;
  file_path: string;
  file_expires_at: string;
}

interface Links {
  watch: string;
  download: string;
}

/** The writer's post videos (Q-86): post to their Instagram or YouTube from a phone, or download. */
export function BlogVideosScreen() {
  const t = useTranslations("blogVideosPage");
  const [videos, setVideos] = useState<{ video: Video; links: Links | null }[] | null>(null);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    const supabase = getSupabaseBrowserClient();
    let live = true;
    void (async () => {
      const { data, error } = await supabase.rpc("my_blog_videos");
      if (error) {
        if (live) setFailed(true);
        return;
      }
      const list = await Promise.all(
        ((data as Video[] | null) ?? []).map(async (video) => {
          // Short-lived private links; storage lets only the post's writer make them.
          const files = supabase.storage.from(BUCKET);
          const [watch, download] = await Promise.all([
            files.createSignedUrl(video.file_path, LINK_SECONDS),
            files.createSignedUrl(video.file_path, LINK_SECONDS, { download: `${video.slug}.mp4` }),
          ]);
          const links = watch.data && download.data ? { watch: watch.data.signedUrl, download: download.data.signedUrl } : null;
          return { video, links };
        }),
      );
      if (live) setVideos(list);
    })();
    return () => {
      live = false;
    };
  }, []);

  if (failed) return <Notice kind="error">{t("loadError")}</Notice>;
  if (!videos) return null;
  if (videos.length === 0) return <p className="rounded-xl bg-muted/60 p-5 text-sm text-muted-foreground">{t("empty")}</p>;
  return (
    <div className="grid gap-6">
      {videos.map(({ video, links }) => (
        <VideoCard key={video.post_id} video={video} links={links} />
      ))}
    </div>
  );
}

type Phase = "idle" | "preparing" | "ready" | "shared" | "unsupported" | "failed";
type Target = "instagram" | "youtube";

// Where a writer uploads from a computer.
const UPLOAD_PAGES: Record<Target, string> = { instagram: "https://www.instagram.com/", youtube: "https://www.youtube.com/upload" };

function VideoCard({ video, links }: { video: Video; links: Links | null }) {
  const t = useTranslations("blogVideosPage");
  const format = useFormatter();
  const [file, setFile] = useState<File | null>(null);
  const [phase, setPhase] = useState<Phase>("idle");
  const [target, setTarget] = useState<Target>("instagram");
  const [copied, setCopied] = useState(false);
  const [caption, setCaption] = useState("");

  useEffect(() => {
    const timer = setTimeout(() => setCaption(shareCaption(video, window.location.origin)), 0);
    return () => clearTimeout(timer);
  }, [video]);

  function copyCaption() {
    void navigator.clipboard?.writeText(caption).then(
      () => setCopied(true),
      () => setCopied(false),
    );
  }

  async function share(to: Target) {
    if (!links) return setPhase("failed");
    setTarget(to);
    // Copied first, while the tap still counts: Instagram and YouTube ignore text sent with a video.
    copyCaption();
    // A computer has no share menu for videos: say where to upload instead, without downloading.
    const probe = new File([""], "probe.mp4", { type: "video/mp4" });
    if (typeof navigator.canShare !== "function" || !navigator.canShare({ files: [probe] })) return setPhase("unsupported");
    let clip = file;
    if (!clip) {
      setPhase("preparing");
      try {
        const response = await fetch(links.watch);
        if (!response.ok) throw new Error(String(response.status));
        clip = new File([await response.blob()], `${video.slug}.mp4`, { type: "video/mp4" });
        setFile(clip);
      } catch {
        return setPhase("failed");
      }
    }
    try {
      await navigator.share({ files: [clip] });
      setPhase("shared");
    } catch (failure) {
      const name = failure instanceof Error ? failure.name : "";
      // Fetching can use up the tap on some phones: the next tap shares at once.
      if (name === "NotAllowedError") setPhase("ready");
      else if (name === "AbortError") setPhase("idle");
      else setPhase("failed");
    }
  }

  const label = (to: Target) => (phase === "preparing" && target === to ? t("preparing") : phase === "ready" && target === to ? t("tapAgain") : t(to === "instagram" ? "instagram" : "youtubePost"));

  return (
    <article className="grid gap-5 rounded-2xl border border-border p-5 sm:grid-cols-[minmax(0,14rem)_1fr]">
      {links ? (
        <video src={links.watch} controls playsInline preload="metadata" className="aspect-[9/16] w-full max-w-56 rounded-xl bg-muted" />
      ) : (
        <div className="aspect-[9/16] w-full max-w-56 rounded-xl bg-muted" />
      )}
      <div className="grid content-start gap-3">
        <h2 className="font-heading text-xl font-bold">{video.title}</h2>
        <p className="text-sm text-muted-foreground">
          {t("until", { date: format.dateTime(new Date(video.file_expires_at), { dateStyle: "medium" }) })}
        </p>
        <div className="flex flex-wrap gap-2">
          <button type="button" onClick={() => void share("instagram")} disabled={phase === "preparing" || !links} className={primaryButton}>
            {label("instagram")}
          </button>
          <button type="button" onClick={() => void share("youtube")} disabled={phase === "preparing" || !links} className={primaryButton}>
            {label("youtube")}
          </button>
          {links && (
            <a href={links.download} className={secondaryButton}>
              {t("download")}
            </a>
          )}
          {video.youtube_id && (
            <a href={`https://www.youtube.com/shorts/${video.youtube_id}`} target="_blank" rel="noopener noreferrer" className={secondaryButton}>
              {t("youtube")}
            </a>
          )}
        </div>
        {phase === "shared" && <Notice kind="info">{t("shared")}</Notice>}
        {phase === "unsupported" && (
          <Notice kind="info">
            {t(target === "instagram" ? "computerInstagram" : "computerYoutube")}{" "}
            <a href={UPLOAD_PAGES[target]} target="_blank" rel="noopener noreferrer" className="font-semibold underline">
              {t(target === "instagram" ? "openInstagram" : "openYoutube")}
            </a>
          </Notice>
        )}
        {phase === "failed" && <Notice kind="error">{t("failed")}</Notice>}
        <p className="text-sm text-muted-foreground">{t("shareHelp")}</p>
        <label className="grid gap-1 text-sm font-semibold">
          {t("caption")}
          <textarea readOnly value={caption} rows={4} className="rounded-lg border border-border bg-background p-3 font-normal" />
        </label>
        <div>
          <button type="button" onClick={copyCaption} className={secondaryButton}>
            {copied ? t("copied") : t("copy")}
          </button>
        </div>
      </div>
    </article>
  );
}
