"use client";

import { FileText, Plus, Trash2 } from "lucide-react";
import { useFormatter, useTranslations } from "next-intl";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { cardClass, headingClass, Notice, primaryButton, StatusPill } from "@/components/account/account-dashboard";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Skeleton } from "@/components/ui/skeleton";
import { Textarea } from "@/components/ui/textarea";
import { Link } from "@/i18n/navigation";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { refreshPortfolios } from "@/modules/portfolio/actions";
import { RESUME_BUCKET, resumeFileProblem } from "@/modules/portfolio/resume";
import {
  LIST_NAMES,
  LISTS,
  portfolioApiUrl,
  portfolioErrorKey,
  portfolioPageUrl,
  portfolioSchema,
  PROVINCES,
  toInput,
  type ListName,
  type MyPortfolio,
  type PortfolioInput,
} from "@/modules/portfolio/contract";

const secondaryButton =
  "inline-flex h-10 items-center justify-center gap-1.5 rounded-lg border border-border px-4 text-sm font-semibold hover:bg-muted disabled:opacity-60";

const selectClass = "h-10 w-full rounded-lg border border-input bg-transparent px-2.5 text-sm dark:bg-input/30";

const REASONS = new Set(["required", "tooLong", "tooMany", "https", "phone", "phoneRequired"]);

/** The first problem in the form, as a field and a reason for the member. */
function firstProblem(input: PortfolioInput) {
  const result = portfolioSchema.safeParse(input);
  if (result.success) return { data: result.data, problem: null };
  const issue = result.error.issues[0];
  const field = String(issue?.path[0] ?? "form");
  const position = typeof issue?.path[1] === "number" ? issue.path[1] + 1 : null;
  const reason = issue && REASONS.has(issue.message) ? issue.message : issue?.code === "too_big" ? "tooLong" : "invalid";
  return { data: null, problem: { field, position, reason } };
}

/** A member's portfolio editor (Q-87): their details, publishing, and their two links. */
export function PortfolioEditor() {
  const t = useTranslations("portfolio");
  const [loaded, setLoaded] = useState<MyPortfolio | null>(null);
  const [failed, setFailed] = useState(false);
  const [form, setForm] = useState<PortfolioInput | null>(null);
  const [skills, setSkills] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ kind: "error" | "info"; text: string } | null>(null);
  const [origin, setOrigin] = useState("");

  const load = useCallback(async () => {
    const { data, error } = await getSupabaseBrowserClient().rpc("my_portfolio");
    if (error || !data) {
      setFailed(true);
      return;
    }
    const mine = data as MyPortfolio;
    const input = toInput(mine.portfolio);
    setFailed(false);
    setLoaded(mine);
    setForm(input);
    setSkills(input.skills.join(", "));
  }, []);

  useEffect(() => {
    const timer = setTimeout(() => {
      setOrigin(window.location.origin);
      void load();
    }, 0);
    return () => clearTimeout(timer);
  }, [load]);

  if (failed) return <Notice kind="error">{t("loadError")}</Notice>;
  if (!loaded || !form) return <Skeleton className="h-96 rounded-3xl" />;

  const saved = loaded.portfolio;
  if (!loaded.enabled) {
    return (
      <section className={cardClass}>
        <Notice kind="info">{t("off")}</Notice>
        {saved ? <DeleteButton hasResume={Boolean(saved.resume_path)} onDone={load} /> : null}
      </section>
    );
  }

  const set = <K extends keyof PortfolioInput>(key: K, value: PortfolioInput[K]) => setForm({ ...form, [key]: value });
  const setItems = (name: ListName, items: Record<string, string>[]) => set(name, items);

  async function save(event: FormEvent) {
    event.preventDefault();
    if (!form) return;
    const { data, problem } = firstProblem({ ...form, skills: skills.split(",") });
    if (!data) {
      setMessage({
        kind: "error",
        text: t("problem", {
          field: t(`fields.${problem.field}`),
          position: problem.position ?? 0,
          reason: t(`reasons.${problem.reason}`),
        }),
      });
      return;
    }
    setBusy(true);
    const { error } = await getSupabaseBrowserClient().rpc("save_portfolio", { p_data: data });
    if (!error) await refreshPortfolios().catch(() => undefined);
    setBusy(false);
    setMessage(error ? { kind: "error", text: t(`errors.${portfolioErrorKey(error)}`) } : { kind: "info", text: t("saved") });
    if (!error) await load();
  }

  async function publish(published: boolean) {
    setBusy(true);
    const { error } = await getSupabaseBrowserClient().rpc("set_portfolio_published", { p_published: published });
    if (!error) await refreshPortfolios().catch(() => undefined);
    setBusy(false);
    setMessage(error ? { kind: "error", text: t(`errors.${portfolioErrorKey(error)}`) } : { kind: "info", text: t(published ? "publishedNow" : "unpublishedNow") });
    if (!error) await load();
  }

  const live = Boolean(saved?.published && !saved.hidden_at);

  return (
    <div className="grid gap-5">
      <section className={`${cardClass} grid gap-3`} aria-labelledby="portfolio-status">
        <div className="flex flex-wrap items-center gap-2">
          <h2 id="portfolio-status" className={headingClass}>
            {t("statusTitle")}
          </h2>
          <StatusPill tone={saved?.hidden_at ? "bad" : live ? "good" : "neutral"}>
            {t(saved?.hidden_at ? "hidden" : live ? "public" : saved ? "draft" : "notSaved")}
          </StatusPill>
        </div>
        {saved?.hidden_at ? <Notice kind="error">{t("hiddenBy", { reason: saved.hidden_reason ?? "" })}</Notice> : null}
        <p className="text-sm text-muted-foreground">{t("statusHelp")}</p>
        {saved && live ? (
          <div className="grid gap-3">
            <CopyLink label={t("pageLink")} url={portfolioPageUrl(origin, saved.slug)} />
            <CopyLink label={t("apiLink")} url={portfolioApiUrl(origin, saved.slug)} help={t("apiHelp")} />
          </div>
        ) : null}
        {saved ? (
          <div className="flex flex-wrap gap-2">
            {saved.published ? (
              <button type="button" disabled={busy} onClick={() => void publish(false)} className={secondaryButton}>
                {t("unpublish")}
              </button>
            ) : (
              <button type="button" disabled={busy} onClick={() => void publish(true)} className={primaryButton}>
                {t("publish")}
              </button>
            )}
            <DeleteButton hasResume={Boolean(saved.resume_path)} onDone={load} />
          </div>
        ) : (
          <p className="text-sm">{t("saveFirst")}</p>
        )}
      </section>

      {saved ? <ResumeSection saved={saved} onChanged={load} /> : null}

      <form onSubmit={(event) => void save(event)} className="grid gap-5" noValidate>
        <section className={`${cardClass} grid gap-4`} aria-labelledby="portfolio-about">
          <h2 id="portfolio-about" className={headingClass}>
            {t("aboutTitle")}
          </h2>
          <p className="rounded-xl bg-amber-50 p-3 text-sm text-amber-950 dark:bg-amber-900/30 dark:text-amber-100">{t("privacyWarning")}</p>
          <div className="grid gap-1">
            <span className="text-sm font-semibold">{t("fields.name")}</span>
            <p className="text-sm">
              {loaded.name?.trim() || t("noName")}{" "}
              <Link href="/account" className="font-semibold text-primary underline-offset-2 hover:underline">
                {t("changeName")}
              </Link>
            </p>
          </div>
          <Field id="portfolio-headline" label={t("fields.headline")} help={t("help.headline")}>
            <Input id="portfolio-headline" value={form.headline} maxLength={120} onChange={(event) => set("headline", event.target.value)} />
          </Field>
          <Field id="portfolio-about-text" label={t("fields.about")}>
            <Textarea id="portfolio-about-text" value={form.about} maxLength={2000} rows={5} onChange={(event) => set("about", event.target.value)} />
          </Field>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field id="portfolio-school" label={t("fields.school")}>
              <Input id="portfolio-school" value={form.school} maxLength={120} onChange={(event) => set("school", event.target.value)} />
            </Field>
            <Field id="portfolio-program" label={t("fields.program")}>
              <Input id="portfolio-program" value={form.program} maxLength={120} onChange={(event) => set("program", event.target.value)} />
            </Field>
            <Field id="portfolio-city" label={t("fields.city")}>
              <Input id="portfolio-city" value={form.city} maxLength={80} onChange={(event) => set("city", event.target.value)} />
            </Field>
            <Field id="portfolio-province" label={t("fields.province")}>
              <select id="portfolio-province" value={form.province} onChange={(event) => set("province", event.target.value as PortfolioInput["province"])} className={selectClass}>
                <option value="">{t("noProvince")}</option>
                {PROVINCES.map((code) => (
                  <option key={code} value={code}>
                    {t(`provinces.${code}`)}
                  </option>
                ))}
              </select>
            </Field>
          </div>
          <Field id="portfolio-skills" label={t("fields.skills")} help={t("help.skills")}>
            <Input id="portfolio-skills" value={skills} onChange={(event) => setSkills(event.target.value)} />
          </Field>
        </section>

        <section className={`${cardClass} grid gap-4`} aria-labelledby="portfolio-contact">
          <h2 id="portfolio-contact" className={headingClass}>
            {t("contactTitle")}
          </h2>
          <p className="text-sm text-muted-foreground">{t("contactHelp")}</p>
          <label className="flex items-start gap-2 text-sm">
            <input type="checkbox" checked={form.show_email} onChange={(event) => set("show_email", event.target.checked)} className="mt-0.5 size-4" />
            <span>{t("showEmail", { email: loaded.email ?? "" })}</span>
          </label>
          <Field id="portfolio-phone" label={t("fields.phone")}>
            <Input id="portfolio-phone" type="tel" value={form.phone} maxLength={20} onChange={(event) => set("phone", event.target.value)} />
          </Field>
          <label className="flex items-start gap-2 text-sm">
            <input type="checkbox" checked={form.show_phone} onChange={(event) => set("show_phone", event.target.checked)} className="mt-0.5 size-4" />
            <span>{t("showPhone")}</span>
          </label>
        </section>

        {LIST_NAMES.map((name) => (
          <ListEditor key={name} name={name} items={(form[name] as Record<string, string>[]) ?? []} onChange={(items) => setItems(name, items)} />
        ))}

        <div className="sticky bottom-3 z-10 grid gap-2 rounded-2xl bg-card/95 p-3 shadow-md backdrop-blur">
          {message ? <Notice kind={message.kind}>{message.text}</Notice> : null}
          <button type="submit" disabled={busy} className={primaryButton}>
            {busy ? t("saving") : t("save")}
          </button>
        </div>
      </form>
    </div>
  );
}

function Field({ id, label, help, children }: { id: string; label: string; help?: string; children: React.ReactNode }) {
  return (
    <div className="grid gap-1.5">
      <Label htmlFor={id}>{label}</Label>
      {children}
      {help ? <p className="text-xs text-muted-foreground">{help}</p> : null}
    </div>
  );
}

/** One list (links, education, and so on): its items and a button to add another. */
function ListEditor({ name, items, onChange }: { name: ListName; items: Record<string, string>[]; onChange: (items: Record<string, string>[]) => void }) {
  const t = useTranslations("portfolio");
  const { max, fields } = LISTS[name];
  const update = (index: number, field: string, value: string) => onChange(items.map((item, at) => (at === index ? { ...item, [field]: value } : item)));
  return (
    <section className={`${cardClass} grid gap-4`} aria-labelledby={`portfolio-${name}`}>
      <h2 id={`portfolio-${name}`} className={headingClass}>
        {t(`fields.${name}`)}
      </h2>
      {items.length === 0 ? <p className="text-sm text-muted-foreground">{t("emptyList")}</p> : null}
      {items.map((item, index) => (
        <fieldset key={index} className="grid gap-3 rounded-2xl border border-border p-4 sm:grid-cols-2">
          <legend className="px-1 text-sm font-semibold">{t("itemLegend", { list: t(`fields.${name}`), position: index + 1 })}</legend>
          {fields.map((field) => {
            const id = `portfolio-${name}-${index}-${field}`;
            const label = t(`itemFields.${field}`);
            return (
              <div key={field} className={field === "details" ? "grid gap-1.5 sm:col-span-2" : "grid gap-1.5"}>
                <Label htmlFor={id}>{field === fields[0] ? `${label} *` : label}</Label>
                {field === "details" ? (
                  <Textarea id={id} value={item[field] ?? ""} maxLength={1000} rows={3} onChange={(event) => update(index, field, event.target.value)} />
                ) : (
                  <Input
                    id={id}
                    type={field === "url" ? "url" : "text"}
                    placeholder={field === "url" ? "https://" : field === "start" || field === "end" ? t("datePlaceholder") : undefined}
                    value={item[field] ?? ""}
                    maxLength={200}
                    onChange={(event) => update(index, field, event.target.value)}
                  />
                )}
              </div>
            );
          })}
          <button type="button" onClick={() => onChange(items.filter((_, at) => at !== index))} className={`${secondaryButton} justify-self-start sm:col-span-2`}>
            <Trash2 className="size-4" aria-hidden />
            {t("removeItem")}
          </button>
        </fieldset>
      ))}
      {items.length < max ? (
        <button type="button" onClick={() => onChange([...items, {}])} className={`${secondaryButton} justify-self-start`}>
          <Plus className="size-4" aria-hidden />
          {t(`add.${name}`)}
        </button>
      ) : null}
    </section>
  );
}

function CopyLink({ label, url, help }: { label: string; url: string; help?: string }) {
  const t = useTranslations("portfolio");
  const [copied, setCopied] = useState(false);
  return (
    <div className="grid gap-1.5">
      <span className="text-sm font-semibold">{label}</span>
      <div className="flex flex-wrap gap-2">
        <input readOnly aria-label={label} value={url} className="h-10 min-w-0 flex-1 rounded-lg border border-border bg-muted/40 px-3 font-mono text-xs" />
        <button
          type="button"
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
        <a href={url} target="_blank" rel="noopener noreferrer" className={secondaryButton}>
          {t("open")}
        </a>
      </div>
      {help ? <p className="text-xs text-muted-foreground">{help}</p> : null}
    </div>
  );
}

function DeleteButton({ hasResume, onDone }: { hasResume: boolean; onDone: () => Promise<void> }) {
  const t = useTranslations("portfolio");
  const [failed, setFailed] = useState(false);
  async function remove() {
    if (!window.confirm(t("deleteConfirm"))) return;
    // The resume file goes first, through the server; the database refuses otherwise.
    if (hasResume) {
      const response = await fetch("/api/v1/portfolio/resume", { method: "DELETE" }).catch(() => null);
      if (!response?.ok) {
        setFailed(true);
        return;
      }
    }
    const { error } = await getSupabaseBrowserClient().rpc("delete_my_portfolio");
    setFailed(Boolean(error));
    if (!error) {
      await refreshPortfolios().catch(() => undefined);
      await onDone();
    }
  }
  return (
    <>
      <button type="button" onClick={() => void remove()} className={`${secondaryButton} text-destructive`}>
        {t("delete")}
      </button>
      {failed ? <Notice kind="error">{t("errors.GENERIC")}</Notice> : null}
    </>
  );
}

/** The member's resume: upload or replace it, look at it, make it public or private, remove it. */
function ResumeSection({ saved, onChanged }: { saved: NonNullable<MyPortfolio["portfolio"]>; onChanged: () => Promise<void> }) {
  const t = useTranslations("portfolio.resume");
  const tErrors = useTranslations("portfolio.errors");
  const format = useFormatter();
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ kind: "error" | "info"; text: string } | null>(null);
  const hasResume = Boolean(saved.resume_path);

  async function serverError(response: Response | null) {
    const body = response ? ((await response.json().catch(() => null)) as { error?: { code?: string } } | null) : null;
    const code = body?.error?.code ?? "";
    return tErrors(["NOT_PDF", "RATE_LIMITED", "PORTFOLIO_OFF", "PORTFOLIO_NOT_FOUND"].includes(code) ? code : "GENERIC");
  }

  async function upload(file: File) {
    const problem = resumeFileProblem(file);
    if (problem) {
      setMessage({ kind: "error", text: t(problem === "type" ? "notPdf" : "tooBig") });
      return;
    }
    setBusy(true);
    setMessage(null);
    const post = (step: "start" | "finish") =>
      fetch("/api/v1/portfolio/resume", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ step }) }).catch(() => null);
    const started = await post("start");
    if (!started?.ok) {
      setBusy(false);
      setMessage({ kind: "error", text: await serverError(started) });
      return;
    }
    const { data } = (await started.json()) as { data: { path: string; token: string } };
    const sent = await getSupabaseBrowserClient()
      .storage.from(RESUME_BUCKET)
      .uploadToSignedUrl(data.path, data.token, file, { contentType: "application/pdf", upsert: true });
    if (sent.error) {
      setBusy(false);
      setMessage({ kind: "error", text: t("uploadFailed") });
      return;
    }
    const finished = await post("finish");
    setBusy(false);
    if (!finished?.ok) {
      setMessage({ kind: "error", text: await serverError(finished) });
      return;
    }
    await refreshPortfolios().catch(() => undefined);
    setMessage({ kind: "info", text: t("uploaded") });
    await onChanged();
  }

  async function setPublic(value: boolean) {
    if (value && !window.confirm(t("publicWarning"))) return;
    setBusy(true);
    const { error } = await getSupabaseBrowserClient().rpc("set_portfolio_resume_public", { p_public: value });
    if (!error) await refreshPortfolios().catch(() => undefined);
    setBusy(false);
    setMessage(error ? { kind: "error", text: tErrors(portfolioErrorKey(error)) } : { kind: "info", text: t(value ? "nowPublic" : "nowPrivate") });
    if (!error) await onChanged();
  }

  async function remove() {
    if (!window.confirm(t("removeConfirm"))) return;
    setBusy(true);
    const response = await fetch("/api/v1/portfolio/resume", { method: "DELETE" }).catch(() => null);
    if (response?.ok) await refreshPortfolios().catch(() => undefined);
    setBusy(false);
    setMessage(response?.ok ? { kind: "info", text: t("removed") } : { kind: "error", text: await serverError(response) });
    if (response?.ok) await onChanged();
  }

  return (
    <section className={`${cardClass} grid gap-3`} aria-labelledby="portfolio-resume">
      <div className="flex flex-wrap items-center gap-2">
        <h2 id="portfolio-resume" className={headingClass}>
          {t("title")}
        </h2>
        {hasResume ? <StatusPill tone={saved.resume_public ? "good" : "neutral"}>{t(saved.resume_public ? "public" : "private")}</StatusPill> : null}
      </div>
      <p className="text-sm text-muted-foreground">{t("help")}</p>
      {hasResume ? (
        <p className="flex items-center gap-2 text-sm">
          <FileText className="size-4 text-muted-foreground" aria-hidden />
          {saved.resume_updated_at ? t("uploadedOn", { date: format.dateTime(new Date(saved.resume_updated_at), { dateStyle: "medium" }) }) : t("uploadedOn", { date: "" })}
          <a href="/api/v1/portfolio/resume" target="_blank" rel="noopener noreferrer" className="font-semibold text-primary underline-offset-2 hover:underline">
            {t("view")}
          </a>
        </p>
      ) : null}
      <div className="flex flex-wrap items-center gap-2">
        <label className={`${secondaryButton} cursor-pointer ${busy ? "pointer-events-none opacity-60" : ""}`}>
          {busy ? t("working") : t(hasResume ? "replace" : "upload")}
          <input
            type="file"
            accept="application/pdf,.pdf"
            className="sr-only"
            disabled={busy}
            aria-label={t(hasResume ? "replace" : "upload")}
            onChange={(event) => {
              const file = event.target.files?.[0];
              event.target.value = "";
              if (file) void upload(file);
            }}
          />
        </label>
        {hasResume ? (
          <>
            <button type="button" disabled={busy} onClick={() => void setPublic(!saved.resume_public)} className={secondaryButton}>
              {t(saved.resume_public ? "makePrivate" : "makePublic")}
            </button>
            <button type="button" disabled={busy} onClick={() => void remove()} className={`${secondaryButton} text-destructive`}>
              {t("remove")}
            </button>
          </>
        ) : null}
      </div>
      {message ? <Notice kind={message.kind}>{message.text}</Notice> : null}
    </section>
  );
}
