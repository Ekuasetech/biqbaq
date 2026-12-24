// AI providers for the blog writer (Q-92), behind two small interfaces so a different provider
// can be added later without touching the rest. Today: Cloudflare Workers AI, free daily
// allowance only (owner's choice, 2026-12-23). Server only: the token never reaches a browser.

export interface TextResult {
  text: string;
  inputTokens: number;
  outputTokens: number;
  neurons: number;
}

export interface ImageResult {
  bytes: Uint8Array;
  mimeType: string;
  neurons: number;
}

export interface TextWriter {
  write(system: string, prompt: string): Promise<TextResult>;
  /** The most a call could use, checked against the daily limit before calling. */
  estimate(system: string, prompt: string): number;
}

export interface ImageMaker {
  draw(prompt: string): Promise<ImageResult>;
  estimate(): number;
}

/** The daily free allowance ran out: try again after midnight UTC, without counting an attempt. */
export class QuotaError extends Error {}
export class ProviderError extends Error {
  constructor(
    public code: string,
    public retry: boolean,
  ) {
    super(code);
  }
}

// Neurons per million tokens, from Cloudflare's pricing page (checked 2026-12-23).
export const TEXT_RATES: Record<string, { input: number; output: number }> = {
  "@cf/openai/gpt-oss-120b": { input: 31818, output: 68182 },
  "@cf/openai/gpt-oss-20b": { input: 18182, output: 27273 },
  "@cf/meta/llama-3.3-70b-instruct-fp8-fast": { input: 26668, output: 204805 },
};
// FLUX.1 schnell: 4.8 neurons per 512x512 tile and 9.6 per step. A 1024x1024 picture is 4 tiles.
const IMAGE_STEPS = 4;
export const IMAGE_NEURONS = 4 * 4.8 + IMAGE_STEPS * 9.6;
export const MAX_OUTPUT_TOKENS = 8000;

/** A rough token count, for estimates and when the answer does not say. */
export const roughTokens = (words: string) => Math.ceil(words.length / 4);

export function textNeurons(model: string, input: number, output: number): number {
  const rate = TEXT_RATES[model];
  if (!rate) throw new ProviderError("MODEL_UNKNOWN", false);
  return Math.round(((input * rate.input + output * rate.output) / 1_000_000) * 100) / 100;
}

interface CloudflareConfig {
  accountId: string;
  token: string;
}

export function cloudflareConfig(): CloudflareConfig | null {
  const accountId = process.env.CLOUDFLARE_ACCOUNT_ID?.trim();
  const token = process.env.CLOUDFLARE_AI_TOKEN?.trim();
  if (!accountId || !token || !/^[a-f0-9]{32}$/i.test(accountId)) return null;
  return { accountId, token };
}

type Fetch = typeof fetch;

async function run(config: CloudflareConfig, model: string, body: unknown, fetcher: Fetch, timeoutMs: number): Promise<unknown> {
  let response: Response;
  try {
    response = await fetcher(`https://api.cloudflare.com/client/v4/accounts/${config.accountId}/ai/run/${model}`, {
      method: "POST",
      headers: { Authorization: `Bearer ${config.token}`, "Content-Type": "application/json" },
      body: JSON.stringify(body),
      cache: "no-store",
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch {
    throw new ProviderError("PROVIDER_UNREACHABLE", true);
  }
  const json = (await response.json().catch(() => null)) as { success?: boolean; result?: unknown; errors?: { code?: number; message?: string }[] } | null;
  const errors = json?.errors ?? [];
  // Cloudflare's daily free allocation used up: error 4006, or a 429 that says so.
  if (errors.some((e) => e.code === 4006 || /daily free allocation/i.test(e.message ?? "")) || (response.status === 429 && /allocation/i.test(JSON.stringify(json)))) {
    throw new QuotaError("DAILY_ALLOWANCE_USED");
  }
  if (response.status === 401 || response.status === 403) throw new ProviderError("PROVIDER_NOT_AUTHORIZED", false);
  if (response.status === 429) throw new ProviderError("PROVIDER_BUSY", true);
  if (!response.ok || json?.success === false || json?.result === undefined) {
    throw new ProviderError(response.status >= 500 ? "PROVIDER_ERROR" : `PROVIDER_REFUSED_${response.status}`, response.status >= 500);
  }
  return json.result;
}

/**
 * The answer's words, wherever the model puts them: Workers AI's own "response", the OpenAI
 * chat shape ("choices"), or the OpenAI Responses shape ("output"), which gpt-oss may use.
 */
export function answerText(result: unknown): string {
  const r = result as {
    response?: unknown;
    output_text?: unknown;
    choices?: { message?: { content?: unknown } }[];
    output?: { type?: string; content?: { type?: string; text?: unknown }[] }[];
  } | null;
  if (!r || typeof r !== "object") return "";
  if (typeof r.response === "string") return r.response;
  if (r.response && typeof r.response === "object") return JSON.stringify(r.response);
  if (typeof r.output_text === "string") return r.output_text;
  const choice = r.choices?.[0]?.message?.content;
  if (typeof choice === "string") return choice;
  const parts = (r.output ?? [])
    .filter((item) => item.type === "message")
    .flatMap((item) => item.content ?? [])
    .filter((part) => part.type === "output_text" && typeof part.text === "string")
    .map((part) => part.text as string);
  return parts.join("");
}

export function answerUsage(result: unknown): { input: number | null; output: number | null } {
  const usage = (result as { usage?: Record<string, unknown> } | null)?.usage;
  const number = (value: unknown) => (typeof value === "number" && Number.isFinite(value) && value >= 0 ? value : null);
  return {
    input: number(usage?.prompt_tokens) ?? number(usage?.input_tokens),
    output: number(usage?.completion_tokens) ?? number(usage?.output_tokens),
  };
}

export function cloudflareTextWriter(model: string, config: CloudflareConfig, fetcher: Fetch = fetch): TextWriter {
  return {
    estimate: (system, prompt) => textNeurons(model, roughTokens(system + prompt), MAX_OUTPUT_TOKENS),
    async write(system, prompt) {
      const result = await run(
        config,
        model,
        { messages: [{ role: "system", content: system }, { role: "user", content: prompt }], max_tokens: MAX_OUTPUT_TOKENS, temperature: 0.7 },
        fetcher,
        240_000,
      );
      const text = answerText(result);
      if (!text.trim()) throw new ProviderError("EMPTY_ANSWER", true);
      const usage = answerUsage(result);
      const inputTokens = usage.input ?? roughTokens(system + prompt);
      const outputTokens = usage.output ?? roughTokens(text);
      return { text, inputTokens, outputTokens, neurons: textNeurons(model, inputTokens, outputTokens) };
    },
  };
}

export function cloudflareImageMaker(model: string, config: CloudflareConfig, fetcher: Fetch = fetch): ImageMaker {
  return {
    estimate: () => IMAGE_NEURONS,
    async draw(prompt) {
      const result = (await run(config, model, { prompt, steps: IMAGE_STEPS }, fetcher, 120_000)) as { image?: unknown };
      if (typeof result?.image !== "string" || !result.image) throw new ProviderError("EMPTY_IMAGE", true);
      const bytes = Uint8Array.from(Buffer.from(result.image, "base64"));
      // JPEG starts FF D8, PNG 89 50; anything else is refused rather than uploaded.
      const mimeType = bytes[0] === 0xff && bytes[1] === 0xd8 ? "image/jpeg" : bytes[0] === 0x89 && bytes[1] === 0x50 ? "image/png" : null;
      if (!mimeType || bytes.length < 1000) throw new ProviderError("IMAGE_INVALID", true);
      return { bytes, mimeType, neurons: IMAGE_NEURONS };
    },
  };
}
