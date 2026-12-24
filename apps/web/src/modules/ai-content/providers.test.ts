import { afterEach, describe, expect, it, vi } from "vitest";
import {
  answerText,
  answerUsage,
  cloudflareConfig,
  cloudflareImageMaker,
  cloudflareTextWriter,
  IMAGE_NEURONS,
  ProviderError,
  QuotaError,
  textNeurons,
} from "./providers";

const config = { accountId: "a".repeat(32), token: "token" };
const reply = (status: number, body: unknown) => vi.fn(async () => new Response(JSON.stringify(body), { status })) as unknown as typeof fetch;

afterEach(() => vi.unstubAllEnvs());

describe("answer shapes", () => {
  it("finds the words in each shape Workers AI may use", () => {
    expect(answerText({ response: "a" })).toBe("a");
    expect(answerText({ choices: [{ message: { content: "b" } }] })).toBe("b");
    expect(answerText({ output: [{ type: "reasoning", content: [{ type: "reasoning_text", text: "x" }] }, { type: "message", content: [{ type: "output_text", text: "c" }] }] })).toBe("c");
    expect(answerText(null)).toBe("");
  });

  it("reads token counts under either name", () => {
    expect(answerUsage({ usage: { prompt_tokens: 10, completion_tokens: 20 } })).toEqual({ input: 10, output: 20 });
    expect(answerUsage({ usage: { input_tokens: 1, output_tokens: 2 } })).toEqual({ input: 1, output: 2 });
    expect(answerUsage({})).toEqual({ input: null, output: null });
  });
});

describe("neurons", () => {
  it("prices text with Cloudflare's rates", () => {
    expect(textNeurons("@cf/openai/gpt-oss-120b", 1_000_000, 0)).toBe(31818);
    expect(textNeurons("@cf/openai/gpt-oss-120b", 6000, 4000)).toBeCloseTo(463.64, 1);
    expect(() => textNeurons("@cf/unknown", 1, 1)).toThrow(ProviderError);
  });

  it("keeps an article and its cover well inside the free allowance", () => {
    const writer = cloudflareTextWriter("@cf/openai/gpt-oss-120b", config);
    expect(writer.estimate("x".repeat(6000), "y".repeat(2000)) + IMAGE_NEURONS).toBeLessThan(1000);
  });
});

describe("configuration", () => {
  it("is off without both values, or with a malformed account id", () => {
    vi.stubEnv("CLOUDFLARE_ACCOUNT_ID", "");
    vi.stubEnv("CLOUDFLARE_AI_TOKEN", "t");
    expect(cloudflareConfig()).toBeNull();
    vi.stubEnv("CLOUDFLARE_ACCOUNT_ID", "../evil");
    expect(cloudflareConfig()).toBeNull();
    vi.stubEnv("CLOUDFLARE_ACCOUNT_ID", "0123456789abcdef0123456789abcdef");
    expect(cloudflareConfig()).toEqual({ accountId: "0123456789abcdef0123456789abcdef", token: "t" });
  });
});

describe("Cloudflare text", () => {
  it("sends the messages with the token and counts what was used", async () => {
    const fetcher = reply(200, { success: true, result: { response: "{}", usage: { prompt_tokens: 100, completion_tokens: 200 } } });
    const result = await cloudflareTextWriter("@cf/openai/gpt-oss-120b", config, fetcher).write("system", "prompt");
    expect(result).toMatchObject({ text: "{}", inputTokens: 100, outputTokens: 200 });
    const [url, init] = (fetcher as unknown as { mock: { calls: [string, RequestInit][] } }).mock.calls[0];
    expect(url).toBe(`https://api.cloudflare.com/client/v4/accounts/${"a".repeat(32)}/ai/run/@cf/openai/gpt-oss-120b`);
    expect((init.headers as Record<string, string>).Authorization).toBe("Bearer token");
    expect(JSON.parse(init.body as string).messages).toEqual([{ role: "system", content: "system" }, { role: "user", content: "prompt" }]);
  });

  it("tells a used-up free allowance apart from other refusals", async () => {
    const quota = reply(429, { success: false, errors: [{ code: 4006, message: "you have used up your daily free allocation of 10,000 neurons" }] });
    await expect(cloudflareTextWriter("@cf/openai/gpt-oss-120b", config, quota).write("s", "p")).rejects.toBeInstanceOf(QuotaError);
    const denied = reply(401, { success: false, errors: [{ code: 10000, message: "Authentication error" }] });
    await expect(cloudflareTextWriter("@cf/openai/gpt-oss-120b", config, denied).write("s", "p")).rejects.toMatchObject({ code: "PROVIDER_NOT_AUTHORIZED", retry: false });
    const down = reply(503, {});
    await expect(cloudflareTextWriter("@cf/openai/gpt-oss-120b", config, down).write("s", "p")).rejects.toMatchObject({ code: "PROVIDER_ERROR", retry: true });
  });

  it("refuses an empty answer", async () => {
    await expect(cloudflareTextWriter("@cf/openai/gpt-oss-120b", config, reply(200, { success: true, result: { response: "" } })).write("s", "p")).rejects.toMatchObject({ code: "EMPTY_ANSWER" });
  });
});

describe("Cloudflare image", () => {
  it("accepts a JPEG and refuses anything else", async () => {
    const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8]), Buffer.alloc(2000)]).toString("base64");
    const image = await cloudflareImageMaker("@cf/black-forest-labs/flux-1-schnell", config, reply(200, { success: true, result: { image: jpeg } })).draw("a cover");
    expect(image.mimeType).toBe("image/jpeg");
    const html = Buffer.from("<html>".repeat(300)).toString("base64");
    await expect(cloudflareImageMaker("@cf/black-forest-labs/flux-1-schnell", config, reply(200, { success: true, result: { image: html } })).draw("a cover")).rejects.toMatchObject({ code: "IMAGE_INVALID" });
  });
});
