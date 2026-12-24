"use client";

import { useFormatter, useLocale, useTranslations } from "next-intl";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { cardClass, headingClass, Notice, primaryButton, StatusPill } from "@/components/account/account-dashboard";
import { SuperAdminOnly } from "@/components/admin/role-applications";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Skeleton } from "@/components/ui/skeleton";
import { Textarea } from "@/components/ui/textarea";
import { Link } from "@/i18n/navigation";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";
import { listCategories, type BlogCategory } from "@/modules/blog/admin";
import {
  addTopics,
  blogAiErrorKey,
  BULK_TOPIC_LIMIT,
  bulkTopicsProblem,
  canRetry,
  deleteTopic,
  FREE_NEURONS_PER_DAY,
  loadOverview,
  parseTopicLines,
  reasonKey,
  requestRun,
  retryRun,
  saveSettings,
  setEnabled,
  saveTopic,
  setTopicStatus,
  TEXT_MODELS,
  TIME_ZONES,
  topicFormProblem,
  TOPIC_LIMITS,
  type BlogAiOverview,
  type BlogAiRun,
  type BlogAiSettings,
  type BlogTopic,
  type TopicForm,
} from "@/modules/ai-content";

const secondaryButton =
  "inline-flex h-9 items-center justify-center gap-1 rounded-lg border border-border bg-card px-3 text-sm font-semibold hover:bg-muted disabled:opacity-50";
const selectClass = "h-10 rounded-lg border border-input bg-background px-3 text-base md:text-sm";
type Message = { kind: "info" | "error"; text: string } | null;

function CategorySelect({ id, value, categories, onChange, emptyLabel }: { id: string; value: string | null; categories: BlogCategory[]; onChange: (value: string | null) => void; emptyLabel: string }) {
  const locale = useLocale();
  return (
    <select id={id} value={value ?? ""} onChange={(event) => onChange(event.target.value || null)} className={selectClass}>
      <option value="">{emptyLabel}</option>
      {categories.map((category) => (
        <option key={category.slug} value={category.slug}>
          {locale === "fr" ? category.name_fr : category.name_en}
        </option>
      ))}
    </select>
  );
}

function SettingsForm({ settings, categories, onSaved }: { settings: BlogAiSettings; categories: BlogCategory[]; onSaved: (message: string) => Promise<void> }) {
  const t = useTranslations("blogAiAdmin");
  const [form, setForm] = useState(settings);
  const [saving, setSaving] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const set = <K extends keyof BlogAiSettings>(key: K, value: BlogAiSettings[K]) => setForm((current) => ({ ...current, [key]: value }));

  async function save(event: FormEvent) {
    event.preventDefault();
    if (saving) return;
    if (!form.author_name.trim() || !Number.isInteger(form.daily_neuron_limit) || form.daily_neuron_limit < 100 || form.daily_neuron_limit > FREE_NEURONS_PER_DAY) {
      setFailure("DETAILS_INVALID");
      return;
    }
    setSaving(true);
    setFailure(null);
    const { error } = await saveSettings(getSupabaseBrowserClient(), form);
    setSaving(false);
    if (error) {
      setFailure(blogAiErrorKey(error));
      return;
    }
    await onSaved(t("settingsSaved"));
  }

  return (
    <form onSubmit={save} noValidate aria-labelledby="blog-ai-settings" className={cn(cardClass, "grid gap-4")}>
      <div>
        <h2 id="blog-ai-settings" className={headingClass}>{t("settingsTitle")}</h2>
        <p className="mt-1 text-sm text-muted-foreground">{t("settingsIntro")}</p>
      </div>
      <fieldset className="grid gap-2">
        <legend className="mb-1 text-sm font-semibold">{t("mode")}</legend>
        {(["auto", "review"] as const).map((mode) => (
          <label key={mode} className="flex items-start gap-2 text-sm">
            <input type="radio" name="blog-ai-mode" checked={form.mode === mode} onChange={() => set("mode", mode)} className="mt-0.5 size-4" />
            <span>
              <span className="font-medium">{t(`modes.${mode}`)}</span>
              <span className="block text-muted-foreground">{t(`modes.${mode}Help`)}</span>
            </span>
          </label>
        ))}
      </fieldset>
      <div className="grid gap-3 sm:grid-cols-3">
        <div className="grid gap-1.5">
          <Label htmlFor="blog-ai-weekday">{t("weekday")}</Label>
          <select id="blog-ai-weekday" value={form.weekday} onChange={(event) => set("weekday", Number(event.target.value))} className={selectClass}>
            {[1, 2, 3, 4, 5, 6, 7].map((day) => (
              <option key={day} value={day}>{t(`days.${day}`)}</option>
            ))}
          </select>
        </div>
        <div className="grid gap-1.5">
          <Label htmlFor="blog-ai-hour">{t("hour")}</Label>
          <select id="blog-ai-hour" value={form.hour} onChange={(event) => set("hour", Number(event.target.value))} className={selectClass}>
            {Array.from({ length: 24 }, (_, hour) => (
              <option key={hour} value={hour}>{`${String(hour).padStart(2, "0")}:00`}</option>
            ))}
          </select>
        </div>
        <div className="grid gap-1.5">
          <Label htmlFor="blog-ai-zone">{t("timeZone")}</Label>
          <select id="blog-ai-zone" value={form.time_zone} onChange={(event) => set("time_zone", event.target.value)} className={selectClass}>
            {(TIME_ZONES as readonly string[]).includes(form.time_zone) ? null : <option value={form.time_zone}>{form.time_zone}</option>}
            {TIME_ZONES.map((zone) => (
              <option key={zone} value={zone}>{zone}</option>
            ))}
          </select>
        </div>
      </div>
      <div className="grid gap-3 sm:grid-cols-2">
        <div className="grid gap-1.5">
          <Label htmlFor="blog-ai-category">{t("defaultCategory")}</Label>
          <CategorySelect id="blog-ai-category" value={form.category} categories={categories} onChange={(value) => set("category", value)} emptyLabel={t("noCategory")} />
          <p className="text-xs text-muted-foreground">{t("defaultCategoryHelp")}</p>
        </div>
        <div className="grid gap-1.5">
          <Label htmlFor="blog-ai-author">{t("author")}</Label>
          <Input id="blog-ai-author" maxLength={100} value={form.author_name} onChange={(event) => set("author_name", event.target.value)} className="h-10 text-base md:text-sm" />
        </div>
        <div className="grid gap-1.5">
          <Label htmlFor="blog-ai-model">{t("textModel")}</Label>
          <select id="blog-ai-model" value={form.text_model} onChange={(event) => set("text_model", event.target.value)} className={selectClass}>
            {TEXT_MODELS.map((model) => (
              <option key={model} value={model}>{model.split("/").pop()}</option>
            ))}
          </select>
        </div>
        <div className="grid gap-1.5">
          <Label htmlFor="blog-ai-limit">{t("dailyLimit")}</Label>
          <Input
            id="blog-ai-limit"
            type="number"
            inputMode="numeric"
            min={100}
            max={FREE_NEURONS_PER_DAY}
            value={Number.isNaN(form.daily_neuron_limit) ? "" : form.daily_neuron_limit}
            onChange={(event) => set("daily_neuron_limit", Number.parseInt(event.target.value, 10))}
            className="h-10 text-base md:text-sm"
          />
          <p className="text-xs text-muted-foreground">{t("dailyLimitHelp", { free: FREE_NEURONS_PER_DAY })}</p>
        </div>
      </div>
      <label className="flex items-center gap-2 text-sm font-medium">
        <input type="checkbox" checked={form.email_list} onChange={(event) => set("email_list", event.target.checked)} className="size-4" />
        {t("emailList")}
      </label>
      {failure && <Notice kind="error">{t(`errors.${failure}`)}</Notice>}
      <div>
        <button type="submit" disabled={saving} className={primaryButton}>{saving ? t("saving") : t("saveSettings")}</button>
      </div>
    </form>
  );
}

const emptyTopic: TopicForm = { topic: "", angle: "", keywords: "", category: null, priority: 0 };

function TopicEditor({ topic, categories, onCancel, onSaved }: { topic: BlogTopic | null; categories: BlogCategory[]; onCancel: () => void; onSaved: () => Promise<void> }) {
  const t = useTranslations("blogAiAdmin");
  const [form, setForm] = useState<TopicForm>(
    topic ? { topic: topic.topic, angle: topic.angle, keywords: topic.keywords.join(", "), category: topic.category, priority: topic.priority } : emptyTopic,
  );
  const [saving, setSaving] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const id = topic?.id ?? "new";

  async function save(event: FormEvent) {
    event.preventDefault();
    if (saving) return;
    const problem = topicFormProblem(form);
    if (problem) {
      setFailure(problem);
      return;
    }
    setSaving(true);
    setFailure(null);
    const { error } = await saveTopic(getSupabaseBrowserClient(), topic?.id ?? null, form);
    setSaving(false);
    if (error) {
      setFailure(blogAiErrorKey(error));
      return;
    }
    await onSaved();
  }

  return (
    <form onSubmit={save} noValidate aria-label={topic ? t("editTopicLabel", { topic: topic.topic }) : t("newTopicLabel")} className="grid gap-3 rounded-2xl border border-border p-4">
      <div className="grid gap-1.5">
        <Label htmlFor={`topic-${id}`}>{t("topic")}</Label>
        <Input id={`topic-${id}`} maxLength={TOPIC_LIMITS.topic} value={form.topic} onChange={(event) => setForm({ ...form, topic: event.target.value })} className="h-10 text-base md:text-sm" />
      </div>
      <div className="grid gap-1.5">
        <Label htmlFor={`angle-${id}`}>{t("angle")}</Label>
        <Textarea id={`angle-${id}`} rows={2} maxLength={TOPIC_LIMITS.angle} value={form.angle} onChange={(event) => setForm({ ...form, angle: event.target.value })} />
        <p className="text-xs text-muted-foreground">{t("angleHelp")}</p>
      </div>
      <div className="grid gap-3 sm:grid-cols-3">
        <div className="grid gap-1.5 sm:col-span-3">
          <Label htmlFor={`keywords-${id}`}>{t("keywords")}</Label>
          <Input id={`keywords-${id}`} value={form.keywords} onChange={(event) => setForm({ ...form, keywords: event.target.value })} className="h-10 text-base md:text-sm" />
          <p className="text-xs text-muted-foreground">{t("keywordsHelp")}</p>
        </div>
        <div className="grid gap-1.5 sm:col-span-2">
          <Label htmlFor={`category-${id}`}>{t("category")}</Label>
          <CategorySelect id={`category-${id}`} value={form.category} categories={categories} onChange={(value) => setForm({ ...form, category: value })} emptyLabel={t("useDefault")} />
        </div>
        <div className="grid gap-1.5">
          <Label htmlFor={`priority-${id}`}>{t("priority")}</Label>
          <Input
            id={`priority-${id}`}
            type="number"
            inputMode="numeric"
            min={0}
            max={100}
            value={Number.isNaN(form.priority) ? "" : form.priority}
            onChange={(event) => setForm({ ...form, priority: Number.parseInt(event.target.value, 10) })}
            className="h-10 text-base md:text-sm"
          />
        </div>
      </div>
      {failure && <Notice kind="error">{t(`errors.${failure}`)}</Notice>}
      <div className="flex flex-wrap gap-2">
        <button type="submit" disabled={saving} className={primaryButton}>{saving ? t("saving") : t("saveTopic")}</button>
        <button type="button" onClick={onCancel} className={secondaryButton}>{t("cancel")}</button>
      </div>
    </form>
  );
}

/** Many topics at once: one per line, sharing a category and a priority. */
function BulkTopics({ categories, onCancel, onSaved }: { categories: BlogCategory[]; onCancel: () => void; onSaved: (added: number, skipped: number) => Promise<void> }) {
  const t = useTranslations("blogAiAdmin");
  const [text, setText] = useState("");
  const [category, setCategory] = useState<string | null>(null);
  const [priority, setPriority] = useState(0);
  const [saving, setSaving] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const lines = parseTopicLines(text);

  async function save(event: FormEvent) {
    event.preventDefault();
    if (saving) return;
    const problem = bulkTopicsProblem(lines);
    if (problem) {
      setFailure(problem.key === "badLines" ? t("bulk.badLines", { lines: problem.lines!.join(", "), count: problem.lines!.length }) : t(`bulk.${problem.key}`, { max: BULK_TOPIC_LIMIT }));
      return;
    }
    if (!Number.isInteger(priority) || priority < 0 || priority > 100) {
      setFailure(t("errors.priority"));
      return;
    }
    setSaving(true);
    setFailure(null);
    const { data, error } = await addTopics(getSupabaseBrowserClient(), lines, category, priority);
    setSaving(false);
    if (error) {
      setFailure(t(`errors.${blogAiErrorKey(error)}`));
      return;
    }
    const result = data as { added: number; skipped: number };
    await onSaved(result.added, result.skipped);
  }

  return (
    <form onSubmit={save} noValidate aria-label={t("bulk.label")} className="grid gap-3 rounded-2xl border border-border p-4">
      <div className="grid gap-1.5">
        <Label htmlFor="bulk-topics">{t("bulk.topics")}</Label>
        <Textarea id="bulk-topics" rows={10} value={text} onChange={(event) => setText(event.target.value)} placeholder={t("bulk.placeholder")} />
        <p className="text-xs text-muted-foreground">{t("bulk.help", { max: BULK_TOPIC_LIMIT })}</p>
        <p className="text-xs font-semibold" aria-live="polite">{t("bulk.count", { count: lines.length, max: BULK_TOPIC_LIMIT })}</p>
      </div>
      <div className="grid gap-3 sm:grid-cols-3">
        <div className="grid gap-1.5 sm:col-span-2">
          <Label htmlFor="bulk-category">{t("category")}</Label>
          <CategorySelect id="bulk-category" value={category} categories={categories} onChange={setCategory} emptyLabel={t("useDefault")} />
        </div>
        <div className="grid gap-1.5">
          <Label htmlFor="bulk-priority">{t("priority")}</Label>
          <Input
            id="bulk-priority"
            type="number"
            inputMode="numeric"
            min={0}
            max={100}
            value={Number.isNaN(priority) ? "" : priority}
            onChange={(event) => setPriority(Number.parseInt(event.target.value, 10))}
            className="h-10 text-base md:text-sm"
          />
        </div>
      </div>
      {failure && <Notice kind="error">{failure}</Notice>}
      <div className="flex flex-wrap gap-2">
        <button type="submit" disabled={saving} className={primaryButton}>{saving ? t("saving") : t("bulk.save")}</button>
        <button type="button" onClick={onCancel} className={secondaryButton}>{t("cancel")}</button>
      </div>
    </form>
  );
}

const runTone = (status: BlogAiRun["status"]) => (status === "published" ? "good" : status === "failed" ? "bad" : status === "draft" ? "waiting" : "neutral");

function RunItem({ run, busy, onRetry }: { run: BlogAiRun; busy: boolean; onRetry: (id: string) => void }) {
  const t = useTranslations("blogAiAdmin");
  const format = useFormatter();
  return (
    <li>
      <article aria-label={run.post?.title ?? run.topic ?? t("noTopicYet")} className="grid gap-2 rounded-2xl bg-muted/40 p-4">
        <div className="flex flex-wrap items-start justify-between gap-2">
          <div className="min-w-0 flex-1">
            <p className="break-words text-sm font-semibold">{run.post?.title ?? run.topic ?? t("noTopicYet")}</p>
            <p className="text-xs text-muted-foreground">
              {t(`kinds.${run.kind}`)} · {format.dateTime(new Date(run.created_at), { dateStyle: "medium", timeStyle: "short" })} · {t("neuronsUsed", { count: Math.round(run.neurons) })}
            </p>
          </div>
          <StatusPill tone={runTone(run.status)}>{t(`statuses.${run.status}`)}</StatusPill>
        </div>
        <ol aria-label={t("stagesLabel")} className="flex flex-wrap gap-2 text-xs">
          {(["text", "image", "publish"] as const).map((stage) => {
            const done = run.stages[stage];
            return (
              <li key={stage} className="rounded-full border border-border px-2 py-0.5">
                {t(`stages.${stage}`)}: {done ? t(`stageStates.${done.status}`) : t("stageStates.waiting")}
              </li>
            );
          })}
        </ol>
        {run.status === "queued" && run.error && (
          <p className="text-sm">{t("willRetry", { when: format.dateTime(new Date(run.run_at), { dateStyle: "medium", timeStyle: "short" }), reason: t(`reasons.${reasonKey(run.error)}`) })}</p>
        )}
        {run.status !== "queued" && run.error && <Notice kind="error">{t(`reasons.${reasonKey(run.error)}`)}</Notice>}
        {run.issues.length > 0 && (
          <div className="text-sm">
            <p className="font-medium">{t("heldBecause")}</p>
            <ul className="ml-5 list-disc">
              {run.issues.map((issue) => (
                <li key={issue}>{t(`reasons.${reasonKey(issue)}`)}</li>
              ))}
            </ul>
          </div>
        )}
        <div className="flex flex-wrap gap-2">
          {run.post?.status === "published" && (
            <Link href={`/blog/${run.post.slug}`} className={secondaryButton}>{t("viewPost")}</Link>
          )}
          {run.post && run.post.status !== "published" && (
            <Link href="/admin/blog" className={secondaryButton}>{t("openDrafts")}</Link>
          )}
          {canRetry(run) && (
            <button type="button" disabled={busy} onClick={() => onRetry(run.id)} className={secondaryButton}>{t("retry")}</button>
          )}
        </div>
      </article>
    </li>
  );
}

function Screen() {
  const t = useTranslations("blogAiAdmin");
  const [overview, setOverview] = useState<BlogAiOverview | null>(null);
  const [categories, setCategories] = useState<BlogCategory[]>([]);
  const [failed, setFailed] = useState(false);
  const [editing, setEditing] = useState<string | null>(null);
  const [message, setMessage] = useState<Message>(null);
  const [working, setWorking] = useState(false);

  const load = useCallback(async () => {
    const supabase = getSupabaseBrowserClient();
    const [{ data, error }, { data: cats }] = await Promise.all([loadOverview(supabase), listCategories(supabase)]);
    if (error || !data) {
      setFailed(true);
      return;
    }
    setFailed(false);
    setOverview(data as BlogAiOverview);
    setCategories((cats ?? []) as BlogCategory[]);
  }, []);
  useEffect(() => {
    const timer = setTimeout(() => void load(), 0);
    return () => clearTimeout(timer);
  }, [load]);

  async function act(action: () => PromiseLike<{ error: { code?: string; message?: string } | null }>, done: string) {
    if (working) return;
    setWorking(true);
    setMessage(null);
    const { error } = await action();
    setWorking(false);
    if (error) {
      setMessage({ kind: "error", text: t(`errors.${blogAiErrorKey(error)}`) });
      return;
    }
    setMessage({ kind: "info", text: t(done) });
    await load();
  }

  if (failed) return <Notice kind="error">{t("loadFailed")}</Notice>;
  if (!overview) return <Skeleton className="h-64 rounded-3xl" />;
  const supabase = getSupabaseBrowserClient();
  const queued = overview.topics.filter((topic) => topic.status === "queued").length;
  const limit = overview.settings.daily_neuron_limit;

  return (
    <div className="grid gap-4">
      <section aria-labelledby="blog-ai-now" className={cn(cardClass, "grid gap-3")}>
        <div className="flex flex-wrap items-start justify-between gap-2">
          <div>
            <h2 id="blog-ai-now" className={headingClass}>{t("nowTitle")}</h2>
            <p className="mt-1 text-sm text-muted-foreground">
              {overview.settings.enabled
                ? t("scheduleOn", { day: t(`days.${overview.settings.weekday}`), hour: `${String(overview.settings.hour).padStart(2, "0")}:00`, zone: overview.settings.time_zone })
                : t("scheduleOff")}
            </p>
          </div>
          <button
            type="button"
            role="switch"
            aria-checked={overview.settings.enabled}
            aria-label={t("switchLabel")}
            disabled={working}
            onClick={() => {
              const on = !overview.settings.enabled;
              void act(() => setEnabled(supabase, on), on ? "turnedOn" : "turnedOff");
            }}
            className="inline-flex items-center gap-2 rounded-full text-sm font-semibold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring disabled:opacity-50"
          >
            <span
              aria-hidden
              className={cn(
                "relative inline-flex h-6 w-11 shrink-0 rounded-full border-2 border-transparent transition-colors",
                overview.settings.enabled ? "bg-primary" : "bg-muted-foreground/40",
              )}
            >
              <span
                className={cn(
                  "inline-block size-5 rounded-full bg-background shadow transition-transform",
                  overview.settings.enabled ? "translate-x-5" : "translate-x-0",
                )}
              />
            </span>
            {overview.settings.enabled ? t("on") : t("off")}
          </button>
        </div>
        <p className="text-sm">{t("usageToday", { used: Math.round(overview.neurons_today), limit })}</p>
        <p className="text-sm">{t("topicsWaiting", { count: queued })}</p>
        {message && <Notice kind={message.kind}>{message.text}</Notice>}
        <div className="flex flex-wrap items-center gap-3">
          <button
            type="button"
            disabled={working || overview.busy || overview.manual_left_today === 0 || queued === 0}
            onClick={() => void act(() => requestRun(supabase), "runQueued")}
            className={primaryButton}
          >
            {t("runNow")}
          </button>
          <span className="text-xs text-muted-foreground">
            {overview.busy ? t("busy") : queued === 0 ? t("needTopic") : t("runsLeft", { count: overview.manual_left_today })}
          </span>
        </div>
      </section>

      <section aria-labelledby="blog-ai-topics" className={cn(cardClass, "grid gap-4")}>
        <div className="flex flex-wrap items-start justify-between gap-2">
          <div>
            <h2 id="blog-ai-topics" className={headingClass}>{t("topicsTitle")}</h2>
            <p className="mt-1 text-sm text-muted-foreground">{t("topicsIntro")}</p>
          </div>
          {editing !== "new" && editing !== "bulk" && (
            <div className="flex flex-wrap gap-2">
              <button type="button" onClick={() => setEditing("new")} className={primaryButton}>{t("addTopic")}</button>
              <button type="button" onClick={() => setEditing("bulk")} className={secondaryButton}>{t("bulk.open")}</button>
            </div>
          )}
        </div>
        {editing === "bulk" && (
          <BulkTopics
            categories={categories}
            onCancel={() => setEditing(null)}
            onSaved={async (added, skipped) => {
              setEditing(null);
              setMessage({ kind: "info", text: skipped ? t("bulk.addedSkipped", { added, skipped }) : t("bulk.added", { added }) });
              await load();
            }}
          />
        )}
        {editing === "new" && (
          <TopicEditor
            topic={null}
            categories={categories}
            onCancel={() => setEditing(null)}
            onSaved={async () => {
              setEditing(null);
              setMessage({ kind: "info", text: t("topicAdded") });
              await load();
            }}
          />
        )}
        {overview.topics.length === 0 && editing !== "new" && editing !== "bulk" && <p className="text-sm text-muted-foreground">{t("noTopics")}</p>}
        {overview.topics.length > 0 && (
          <ul aria-label={t("topicsTitle")} className="grid gap-3">
            {overview.topics.map((topic) =>
              editing === topic.id ? (
                <li key={topic.id}>
                  <TopicEditor
                    topic={topic}
                    categories={categories}
                    onCancel={() => setEditing(null)}
                    onSaved={async () => {
                      setEditing(null);
                      setMessage({ kind: "info", text: t("topicSaved") });
                      await load();
                    }}
                  />
                </li>
              ) : (
                <li key={topic.id}>
                  <article aria-label={topic.topic} className="grid gap-2 rounded-2xl bg-muted/40 p-4">
                    <div className="flex flex-wrap items-start justify-between gap-2">
                      <p className="min-w-0 flex-1 break-words text-sm font-semibold">{topic.topic}</p>
                      <StatusPill tone={topic.status === "queued" ? "good" : "neutral"}>{t(`topicStatuses.${topic.status}`)}</StatusPill>
                    </div>
                    {topic.angle && <p className="break-words text-sm text-muted-foreground">{topic.angle}</p>}
                    <p className="text-xs text-muted-foreground">
                      {t("priorityShown", { priority: topic.priority })}
                      {topic.keywords.length > 0 && ` · ${topic.keywords.join(", ")}`}
                    </p>
                    <div className="flex flex-wrap gap-2">
                      <button type="button" onClick={() => setEditing(topic.id)} className={secondaryButton}>{t("edit")}</button>
                      {topic.status === "queued" ? (
                        <button type="button" disabled={working} onClick={() => void act(() => setTopicStatus(supabase, topic.id, "skipped"), "topicSkipped")} className={secondaryButton}>
                          {t("skip")}
                        </button>
                      ) : (
                        <button type="button" disabled={working} onClick={() => void act(() => setTopicStatus(supabase, topic.id, "queued"), "topicQueued")} className={secondaryButton}>
                          {t("queueAgain")}
                        </button>
                      )}
                      <button
                        type="button"
                        disabled={working}
                        onClick={() => {
                          if (window.confirm(t("deleteConfirm", { topic: topic.topic }))) void act(() => deleteTopic(supabase, topic.id), "topicDeleted");
                        }}
                        className={secondaryButton}
                      >
                        {t("delete")}
                      </button>
                    </div>
                  </article>
                </li>
              ),
            )}
          </ul>
        )}
      </section>

      <section aria-labelledby="blog-ai-runs" className={cn(cardClass, "grid gap-4")}>
        <div>
          <h2 id="blog-ai-runs" className={headingClass}>{t("runsTitle")}</h2>
          <p className="mt-1 text-sm text-muted-foreground">{t("runsIntro")}</p>
        </div>
        {overview.runs.length === 0 ? (
          <p className="text-sm text-muted-foreground">{t("noRuns")}</p>
        ) : (
          <ul aria-label={t("runsTitle")} className="grid gap-3">
            {overview.runs.map((run) => (
              <RunItem key={run.id} run={run} busy={working || overview.busy} onRetry={(id) => void act(() => retryRun(supabase, id), "retryQueued")} />
            ))}
          </ul>
        )}
      </section>

      <SettingsForm
        key={overview.settings.updated_at}
        settings={overview.settings}
        categories={categories}
        onSaved={async (text) => {
          setMessage({ kind: "info", text });
          await load();
        }}
      />
    </div>
  );
}

/** Super Admin's AI blog writer (Q-92): topics, schedule, history and settings. */
export function BlogAiAdmin() {
  return (
    <SuperAdminOnly>
      <Screen />
    </SuperAdminOnly>
  );
}
