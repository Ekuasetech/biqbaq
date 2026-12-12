import { describe, expect, it } from "vitest";
import { videoAttachment } from "./attachment";

const PATH = "20000000-0000-4000-8000-000000000001/3f2a.mp4";
const bucket = (blob: Blob | null, error: unknown = null) => ({ download: async () => ({ data: blob, error }) });

describe("the video attached to a writer's email (Q-86)", () => {
  it("attaches the stored video, named after the post", async () => {
    const result = await videoAttachment(bucket(new Blob([new Uint8Array([1, 2, 3])])), { file: PATH, slug: "pricing-groceries" });
    expect(result).toEqual([{ filename: "pricing-groceries.mp4", content: new Uint8Array([1, 2, 3]) }]);
  });
  it("tries again later when the file cannot be read now", async () => {
    expect(await videoAttachment(bucket(null, new Error("down")), { file: PATH })).toBe("missing");
  });
  it("attaches nothing for a missing or odd path, or a file too big to email", async () => {
    expect(await videoAttachment(bucket(new Blob(["x"])), { file: "../secrets.mp4" })).toBeNull();
    expect(await videoAttachment(bucket(new Blob(["x"])), null)).toBeNull();
    expect(await videoAttachment({ download: async () => ({ data: { size: 26 * 1024 * 1024 } as Blob, error: null }) }, { file: PATH })).toBeNull();
  });
  it("falls back to a plain name when the slug looks wrong", async () => {
    const result = await videoAttachment(bucket(new Blob(["x"])), { file: PATH, slug: "Bad Name/../x" });
    expect(result !== "missing" && result?.[0].filename).toBe("biqbaq-video.mp4");
  });
});
