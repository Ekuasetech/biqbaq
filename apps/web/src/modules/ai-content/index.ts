import type { SupabaseClient } from "@supabase/supabase-js";

// Super Admin's AI blog writer screen (Q-92). Every call is checked again by the database.

export const TEXT_MODELS = ["@cf/openai/gpt-oss-120b", "@cf/openai/gpt-oss-20b", "@cf/meta/llama-3.3-70b-instruct-fp8-fast"] as const;
export const TIME_ZONES = ["America/Toronto", "America/Vancouver", "America/Edmonton", "America/Winnipeg", "America/Halifax", "America/St_Johns", "Africa/Lagos", "UTC"] as const;
export const TOPIC_LIMITS = { topic: 200, angle: 500, keywords: 10, keyword: 40 } as const;
/** Cloudflare's free allowance a day; the limit can be set up to it. */
export const FREE_NEURONS_PER_DAY = 10000;

export interface BlogAiSettings {
  enabled: boolean;
  mode: "auto" | "review";
  weekday: number;
  hour: number;
  time_zone: string;
  text_model: string;
  image_model: string;
  daily_neuron_limit: number;
  author_name: string;
  category: string | null;
  email_list: boolean;
  updated_at: string;
}

export interface BlogTopic {
  id: string;
  topic: string;
  angle: string;
  keywords: string[];
  category: string | null;
  priority: number;
  status: "queued" | "used" | "skipped";
  used_at: string | null;
  created_at: string;
}

export type StageStatus = { status: "done" | "failed" | "review" | "held"; at: string; error?: string };

export interface BlogAiRun {
  id: string;
  kind: "weekly" | "manual";
  topic: string | null;
  status: "queued" | "running" | "published" | "draft" | "failed";
  stage: "text" | "image" | "publish" | "done";
  stages: Partial<Record<"text" | "image" | "publish", StageStatus>>;
  attempts: number;
  error: string | null;
  issues: string[];
  run_at: string;
  created_at: string;
  finished_at: string | null;
  neurons: number;
  post: { id: string; slug: string; title: string; status: string } | null;
}

export interface BlogAiOverview {
  settings: BlogAiSettings;
  topics: BlogTopic[];
  runs: BlogAiRun[];
  neurons_today: number;
  manual_left_today: number;
  busy: boolean;
}

export interface TopicForm {
  topic: string;
  angle: string;
  keywords: string;
  category: string | null;
  priority: number;
}

/** Keywords are typed as a comma-separated list; repeats are dropped, whatever their case. */
export function parseKeywords(text: string): string[] {
  const seen = new Set<string>();
  return text
    .split(",")
    .map((word) => word.trim())
    .filter((word) => word && !seen.has(word.toLowerCase()) && seen.add(word.toLowerCase()));
}

export function topicFormProblem(form: TopicForm): string | null {
  const topic = form.topic.trim();
  if (topic.length < 3 || topic.length > TOPIC_LIMITS.topic) return "topicLength";
  if (form.angle.length > TOPIC_LIMITS.angle) return "tooLong";
  const keywords = parseKeywords(form.keywords);
  if (keywords.length > TOPIC_LIMITS.keywords || keywords.some((word) => word.length > TOPIC_LIMITS.keyword)) return "keywords";
  if (!Number.isInteger(form.priority) || form.priority < 0 || form.priority > 100) return "priority";
  return null;
}

/** At most this many topics can be pasted at once. */
export const BULK_TOPIC_LIMIT = 100;

/** The pasted text as topics: one per line, blank lines and surrounding spaces dropped. */
export const parseTopicLines = (text: string) => text.split(/\r?\n/).map((line) => line.trim()).filter(Boolean);

/** What is wrong with a paste, if anything: none, too many, or the (1-based) lines that are too short or long. */
export function bulkTopicsProblem(lines: string[]): { key: "noTopics" | "tooManyTopics" | "badLines"; lines?: number[] } | null {
  if (lines.length === 0) return { key: "noTopics" };
  if (lines.length > BULK_TOPIC_LIMIT) return { key: "tooManyTopics" };
  const bad = lines.flatMap((line, index) => (line.length < 3 || line.length > TOPIC_LIMITS.topic ? [index + 1] : []));
  return bad.length ? { key: "badLines", lines: bad } : null;
}

/** Whether a run can be tried again from where it stopped. Matches the database's rule. */
export const canRetry = (run: Pick<BlogAiRun, "status" | "stage">) => run.status === "failed" || (run.status === "draft" && run.stage !== "done");

export const loadOverview = (supabase: SupabaseClient) => supabase.rpc("admin_blog_ai_overview");
/** Turns the weekly writer on or off on its own, without resending the other settings. */
export const setEnabled = (supabase: SupabaseClient, enabled: boolean) => supabase.rpc("admin_set_blog_ai_enabled", { p_enabled: enabled });
export const saveSettings = (supabase: SupabaseClient, s: Omit<BlogAiSettings, "image_model" | "updated_at">) =>
  supabase.rpc("admin_save_blog_ai_settings", {
    p_enabled: s.enabled,
    p_mode: s.mode,
    p_weekday: s.weekday,
    p_hour: s.hour,
    p_time_zone: s.time_zone,
    p_text_model: s.text_model,
    p_daily_neuron_limit: s.daily_neuron_limit,
    p_author_name: s.author_name,
    p_category: s.category,
    p_email_list: s.email_list,
  });
export const saveTopic = (supabase: SupabaseClient, id: string | null, form: TopicForm) =>
  supabase.rpc("admin_save_blog_topic", {
    p_id: id,
    p_topic: form.topic.trim(),
    p_angle: form.angle.trim(),
    p_keywords: parseKeywords(form.keywords),
    p_category: form.category,
    p_priority: form.priority,
  });
export const addTopics = (supabase: SupabaseClient, topics: string[], category: string | null, priority: number) =>
  supabase.rpc("admin_add_blog_topics", { p_topics: topics, p_category: category, p_priority: priority });
export const setTopicStatus = (supabase: SupabaseClient, id: string, status: "queued" | "skipped") =>
  supabase.rpc("admin_set_blog_topic_status", { p_id: id, p_status: status });
export const deleteTopic = (supabase: SupabaseClient, id: string) => supabase.rpc("admin_delete_blog_topic", { p_id: id });
export const requestRun = (supabase: SupabaseClient) => supabase.rpc("admin_request_blog_ai_run");
export const retryRun = (supabase: SupabaseClient, id: string) => supabase.rpc("admin_retry_blog_ai_run", { p_id: id });

/** Maps a refusal to a message key under blogAiAdmin.errors, without showing the database's wording. */
export function blogAiErrorKey(error: { code?: string; message?: string }): string {
  const known = ["DETAILS_INVALID", "TIME_ZONE_INVALID", "CATEGORY_NOT_FOUND", "TOPIC_NOT_FOUND", "RUN_IN_PROGRESS", "TOO_MANY_RUNS", "NO_TOPIC", "RUN_NOT_RETRYABLE"];
  if (error.message && known.includes(error.message)) return error.message;
  if (error.code === "42501") return "NOT_AUTHORIZED";
  return "GENERIC";
}

/** Run errors and draft reasons that have their own explanation; others show as "something went wrong". */
export const RUN_REASONS = [
  "NOT_CONFIGURED",
  "NO_CATEGORY",
  "NO_TOPIC",
  "DAILY_LIMIT_REACHED",
  "DAILY_ALLOWANCE_USED",
  "PROVIDER_NOT_AUTHORIZED",
  "PROVIDER_UNREACHABLE",
  "PROVIDER_BUSY",
  "PROVIDER_ERROR",
  "EMPTY_ANSWER",
  "NO_JSON",
  "INVALID_JSON",
  "INVALID_ARTICLE",
  "EMPTY_IMAGE",
  "IMAGE_INVALID",
  "WORKER_STOPPED",
  "TOO_SHORT",
  "FEW_SECTIONS",
  "NO_EXCERPT",
  "HAS_LINKS",
  "DUPLICATE_TITLE",
  "NO_COVER",
  "INCOMPLETE",
] as const;
export const reasonKey = (code: string) => ((RUN_REASONS as readonly string[]).includes(code) ? code : "OTHER");
