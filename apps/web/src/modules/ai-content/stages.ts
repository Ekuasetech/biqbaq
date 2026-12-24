// The AI blog writer's stages (Q-92), apart from the server's connections so they can be tested
// with stand-ins: write and save the article, draw and store its cover, then publish or keep the
// draft. The database records each stage, so a retry starts where the last attempt stopped.

import { ArticleError, buildPost, imagePrompt, parseArticle, SYSTEM_PROMPT, userPrompt } from "./article";
import { ProviderError, QuotaError, type ImageMaker, type TextWriter } from "./providers";

export interface BlogAiClaim {
  run: { id: string; stage: "text" | "image" | "publish" | "done"; attempts: number; max_attempts: number; post_id: string | null; post_title: string | null };
  topic: { topic: string; angle: string; keywords: string[] };
  category: { slug: string; name: string } | null;
  settings: { text_model: string; image_model: string; daily_neuron_limit: number; mode: "auto" | "review" };
  neurons_today: number;
  recent_titles: string[];
}

export interface BlogAiDeps {
  rpc(name: string, args: Record<string, unknown>): Promise<unknown>;
  /** Null when the provider's keys are not set on the server. */
  textWriter: ((model: string) => TextWriter) | null;
  imageMaker: ((model: string) => ImageMaker) | null;
  uploadCover: ((postId: string, bytes: Uint8Array, mimeType: string) => Promise<{ publicId: string; secureUrl: string }>) | null;
  deleteCover(publicId: string): Promise<void>;
  now(): Date;
}

export type StageOutcome = "idle" | "published" | "draft" | "retry" | "waiting" | "stopped";

const RETRY_MS = 10 * 60 * 1000;

/** Just after the next midnight UTC, when Cloudflare's daily allowance starts again. */
export function nextAllowance(now: Date): Date {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() + 1, 0, 5));
}

export async function runBlogAiStages(deps: BlogAiDeps): Promise<StageOutcome> {
  const claim = (await deps.rpc("claim_blog_ai_run", {})) as BlogAiClaim | null;
  if (!claim) return "idle";
  const runId = claim.run.id;
  let stage = claim.run.stage;
  let postId = claim.run.post_id;
  let title = claim.run.post_title;
  let used = Number(claim.neurons_today) || 0;
  const limit = claim.settings.daily_neuron_limit;
  const now = deps.now();

  // Retried later while attempts remain; null stops the run now.
  const fail = async (code: string, retryAt: Date | null, counts = true): Promise<StageOutcome> => {
    const result = await deps.rpc("fail_blog_ai_run", { p_run: runId, p_stage: stage, p_error: code, p_retry_at: retryAt?.toISOString() ?? null, p_counts: counts });
    if (!counts && retryAt) return "waiting";
    return result === "retry" ? "retry" : "stopped";
  };

  try {
    if (stage === "text") {
      if (!deps.textWriter) return await fail("NOT_CONFIGURED", null);
      // A post cannot be published without a category: the topic's, or Super Admin's default.
      if (!claim.category) return await fail("NO_CATEGORY", null);
      const writer = deps.textWriter(claim.settings.text_model);
      const prompt = userPrompt({
        topic: claim.topic.topic,
        angle: claim.topic.angle,
        keywords: claim.topic.keywords,
        category: claim.category.name,
        recentTitles: claim.recent_titles,
      });
      if (used + writer.estimate(SYSTEM_PROMPT, prompt) > limit) return await fail("DAILY_LIMIT_REACHED", nextAllowance(now), false);
      const answer = await writer.write(SYSTEM_PROMPT, prompt);
      used += answer.neurons;
      await deps.rpc("record_blog_ai_usage", {
        p_run: runId,
        p_kind: "text",
        p_model: claim.settings.text_model,
        p_neurons: answer.neurons,
        p_input: answer.inputTokens,
        p_output: answer.outputTokens,
      });
      const post = buildPost(parseArticle(answer.text), claim.recent_titles);
      postId = (await deps.rpc("save_blog_ai_article", {
        p_run: runId,
        p_title: post.title,
        p_excerpt: post.excerpt,
        p_body: post.body,
        p_content: post.content,
        p_tags: post.tags,
        p_seo_title: post.seoTitle,
        p_seo_description: post.seoDescription,
        p_issues: post.issues,
      })) as string;
      title = post.title;
      stage = "image";
    }

    if (stage === "image") {
      if (!deps.imageMaker || !deps.uploadCover || !postId) return await fail("NOT_CONFIGURED", null);
      const maker = deps.imageMaker(claim.settings.image_model);
      if (used + maker.estimate() > limit) return await fail("DAILY_LIMIT_REACHED", nextAllowance(now), false);
      const image = await maker.draw(imagePrompt(title ?? claim.topic.topic, claim.category?.name ?? null));
      await deps.rpc("record_blog_ai_usage", { p_run: runId, p_kind: "image", p_model: claim.settings.image_model, p_neurons: image.neurons });
      const cover = await deps.uploadCover(postId, image.bytes, image.mimeType);
      const replaced = (await deps.rpc("set_blog_ai_cover", { p_run: runId, p_public_id: cover.publicId, p_url: cover.secureUrl })) as string | null;
      // An earlier attempt's cover, no longer used. Not deleting it costs only storage.
      if (replaced && replaced !== cover.publicId) await deps.deleteCover(replaced).catch(() => undefined);
      stage = "publish";
    }

    if (stage === "publish") {
      const outcome = await deps.rpc("finish_blog_ai_run", { p_run: runId, p_issues: [] });
      return outcome === "published" ? "published" : "draft";
    }
    return "idle";
  } catch (error) {
    if (error instanceof QuotaError) return await fail("DAILY_ALLOWANCE_USED", nextAllowance(now), false);
    if (error instanceof ProviderError) return await fail(error.code, error.retry ? new Date(now.getTime() + RETRY_MS) : null);
    if (error instanceof ArticleError) return await fail(error.message, new Date(now.getTime() + RETRY_MS));
    await fail("UNEXPECTED", new Date(now.getTime() + RETRY_MS)).catch(() => undefined);
    throw error;
  }
}
