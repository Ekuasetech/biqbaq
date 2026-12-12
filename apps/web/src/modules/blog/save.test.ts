import { describe, expect, it } from "vitest";
import { saveBlogPost } from "./save";

function client(answers: { data: unknown; error: { code?: string; message: string } | null }[]) {
  const calls: Record<string, unknown>[] = [];
  return { calls, rpc: async (_name: string, args: Record<string, unknown>) => (calls.push(args), answers.shift()!) };
}

describe("saving a blog post before the video summary is live", () => {
  it("saves with the summary when the database knows it", async () => {
    const fake = client([{ data: "id-1", error: null }]);
    expect(await saveBlogPost(fake, { p_title: "T", p_video_summary: "One" })).toEqual({ data: "id-1", error: null });
    expect(fake.calls).toEqual([{ p_title: "T", p_video_summary: "One" }]);
  });
  it("saves without it when the live database does not have it yet", async () => {
    const fake = client([{ data: null, error: { code: "PGRST202", message: "x" } }, { data: "id-2", error: null }]);
    expect(await saveBlogPost(fake, { p_title: "T", p_video_summary: "One" })).toEqual({ data: "id-2", error: null });
    expect(fake.calls[1]).toEqual({ p_title: "T" });
  });
  it("does not retry any other refusal", async () => {
    const fake = client([{ data: null, error: { code: "42501", message: "x" } }]);
    expect((await saveBlogPost(fake, { p_title: "T", p_video_summary: null })).error).toEqual({ code: "42501", message: "x" });
    expect(fake.calls).toHaveLength(1);
  });
});
