import { describe, expect, it, vi } from "vitest";
import { ProviderError, QuotaError, type ImageMaker, type TextWriter } from "./providers";
import { nextAllowance, runBlogAiStages, type BlogAiClaim, type BlogAiDeps } from "./stages";

const words = Array.from({ length: 60 }, () => "Practical advice for families settling in Canada").join(". ");
const article = JSON.stringify({
  title: "Settling in Canada",
  excerpt: "A practical start.",
  tags: ["settling"],
  intro: [words],
  sections: ["One", "Two", "Three", "Four"].map((heading) => ({ heading, paragraphs: [words] })),
  conclusion: ["Welcome."],
});

function claim(overrides: Partial<BlogAiClaim["run"]> = {}, extra: Partial<BlogAiClaim> = {}): BlogAiClaim {
  return {
    run: { id: "run-1", stage: "text", attempts: 1, max_attempts: 3, post_id: null, post_title: null, ...overrides },
    topic: { topic: "Settling in", angle: "", keywords: [] },
    category: { slug: "guides", name: "Guides" },
    settings: { text_model: "@cf/openai/gpt-oss-120b", image_model: "@cf/black-forest-labs/flux-1-schnell", daily_neuron_limit: 5000, mode: "auto" },
    neurons_today: 0,
    recent_titles: [],
    ...extra,
  };
}

const NOW = new Date("2026-12-28T14:00:00Z");

function setup(c: BlogAiClaim | null, writer?: Partial<TextWriter>, maker?: Partial<ImageMaker>) {
  const calls: { name: string; args: Record<string, unknown> }[] = [];
  const answers: Record<string, unknown> = { claim_blog_ai_run: c, save_blog_ai_article: "post-1", set_blog_ai_cover: "old-cover", finish_blog_ai_run: "published", fail_blog_ai_run: "retry" };
  const deleteCover = vi.fn(async () => undefined);
  const uploadCover = vi.fn(async () => ({ publicId: "new-cover", secureUrl: "https://res.cloudinary.com/x/new.jpg" }));
  const deps: BlogAiDeps = {
    rpc: async (name, args) => {
      calls.push({ name, args });
      return answers[name] ?? null;
    },
    textWriter: () => ({
      estimate: () => 600,
      write: async () => ({ text: article, inputTokens: 1000, outputTokens: 3000, neurons: 236 }),
      ...writer,
    }),
    imageMaker: () => ({
      estimate: () => 58,
      draw: async () => ({ bytes: new Uint8Array([0xff, 0xd8]), mimeType: "image/jpeg", neurons: 57.6 }),
      ...maker,
    }),
    uploadCover,
    deleteCover,
    now: () => NOW,
  };
  return { deps, calls, answers, uploadCover, deleteCover, names: () => calls.map((call) => call.name) };
}

describe("runBlogAiStages", () => {
  it("does nothing when no run is due", async () => {
    const { deps, names } = setup(null);
    expect(await runBlogAiStages(deps)).toBe("idle");
    expect(names()).toEqual(["claim_blog_ai_run"]);
  });

  it("writes, saves, draws, stores the cover and publishes, recording what each call used", async () => {
    const { deps, calls, names, uploadCover, deleteCover } = setup(claim());
    expect(await runBlogAiStages(deps)).toBe("published");
    expect(names()).toEqual(["claim_blog_ai_run", "record_blog_ai_usage", "save_blog_ai_article", "record_blog_ai_usage", "set_blog_ai_cover", "finish_blog_ai_run"]);
    const save = calls.find((call) => call.name === "save_blog_ai_article")!.args;
    expect(save).toMatchObject({ p_run: "run-1", p_title: "Settling in Canada", p_issues: [] });
    expect((save.p_content as { type: string }).type).toBe("doc");
    expect(calls.filter((call) => call.name === "record_blog_ai_usage").map((call) => call.args.p_neurons)).toEqual([236, 57.6]);
    expect(uploadCover).toHaveBeenCalledWith("post-1", expect.any(Uint8Array), "image/jpeg");
    expect(deleteCover).toHaveBeenCalledWith("old-cover");
  });

  it("starts from the stage an earlier attempt reached", async () => {
    const { deps, names } = setup(claim({ stage: "image", post_id: "post-9", post_title: "Saved title" }));
    expect(await runBlogAiStages(deps)).toBe("published");
    expect(names()).toEqual(["claim_blog_ai_run", "record_blog_ai_usage", "set_blog_ai_cover", "finish_blog_ai_run"]);
  });

  it("reports a draft when the database keeps it", async () => {
    const { deps, answers } = setup(claim({ stage: "publish", post_id: "post-9" }));
    answers.finish_blog_ai_run = "draft";
    expect(await runBlogAiStages(deps)).toBe("draft");
  });

  it("stops at once without keys or a category", async () => {
    const noKeys = setup(claim());
    noKeys.deps.textWriter = null;
    noKeys.answers.fail_blog_ai_run = "stopped";
    expect(await runBlogAiStages(noKeys.deps)).toBe("stopped");
    expect(noKeys.calls.at(-1)!.args).toMatchObject({ p_stage: "text", p_error: "NOT_CONFIGURED", p_retry_at: null });

    const noCategory = setup(claim({}, { category: null }));
    noCategory.answers.fail_blog_ai_run = "stopped";
    await runBlogAiStages(noCategory.deps);
    expect(noCategory.calls.at(-1)!.args).toMatchObject({ p_error: "NO_CATEGORY", p_retry_at: null });
  });

  it("waits for tomorrow before passing the daily limit, without calling the AI or using an attempt", async () => {
    const write = vi.fn();
    const { deps, calls } = setup(claim({}, { neurons_today: 4800 }), { write });
    expect(await runBlogAiStages(deps)).toBe("waiting");
    expect(write).not.toHaveBeenCalled();
    expect(calls.at(-1)!.args).toMatchObject({ p_error: "DAILY_LIMIT_REACHED", p_retry_at: "2026-12-29T00:05:00.000Z", p_counts: false });
  });

  it("waits for tomorrow when Cloudflare's free allowance is used up", async () => {
    const { deps, calls } = setup(claim(), { write: async () => Promise.reject(new QuotaError("DAILY_ALLOWANCE_USED")) });
    expect(await runBlogAiStages(deps)).toBe("waiting");
    expect(calls.at(-1)!.args).toMatchObject({ p_error: "DAILY_ALLOWANCE_USED", p_counts: false });
  });

  it("tries again in 10 minutes after a passing failure or an unreadable answer", async () => {
    const busy = setup(claim(), { write: async () => Promise.reject(new ProviderError("PROVIDER_BUSY", true)) });
    expect(await runBlogAiStages(busy.deps)).toBe("retry");
    expect(busy.calls.at(-1)!.args).toMatchObject({ p_stage: "text", p_error: "PROVIDER_BUSY", p_retry_at: "2026-12-28T14:10:00.000Z" });

    const garbled = setup(claim(), { write: async () => ({ text: "not json", inputTokens: 1, outputTokens: 1, neurons: 1 }) });
    expect(await runBlogAiStages(garbled.deps)).toBe("retry");
    expect(garbled.names()).not.toContain("save_blog_ai_article");
    expect(garbled.calls.at(-1)!.args).toMatchObject({ p_error: "NO_JSON" });
  });

  it("records an image failure against the image stage, after the article is saved", async () => {
    const { deps, calls, names } = setup(claim(), undefined, { draw: async () => Promise.reject(new ProviderError("IMAGE_INVALID", true)) });
    await runBlogAiStages(deps);
    expect(names()).toContain("save_blog_ai_article");
    expect(calls.at(-1)!.args).toMatchObject({ p_stage: "image", p_error: "IMAGE_INVALID" });
  });

  it("does not retry a refused token", async () => {
    const { deps, calls } = setup(claim(), { write: async () => Promise.reject(new ProviderError("PROVIDER_NOT_AUTHORIZED", false)) });
    await runBlogAiStages(deps);
    expect(calls.at(-1)!.args).toMatchObject({ p_error: "PROVIDER_NOT_AUTHORIZED", p_retry_at: null });
  });
});

describe("nextAllowance", () => {
  it("is just after the next midnight UTC", () => {
    expect(nextAllowance(new Date("2026-12-31T23:59:00Z")).toISOString()).toBe("2027-01-01T00:05:00.000Z");
  });
});
