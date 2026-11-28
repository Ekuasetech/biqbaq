import { describe, expect, it } from "vitest";
import { parseWriterPostsQuery, toApiWriterPost, writerApiUrl, writerSlugSchema, type PublicWriterPostRow } from "./writers";

const row: PublicWriterPostRow = {
  id: "6f1c7a2e-0000-4000-8000-000000000001",
  slug: "pricing-for-small-shops",
  title: "Pricing for small shops",
  excerpt: "How to set prices.",
  cover_url: "https://res.cloudinary.com/x/cover.jpg",
  author_name: "Ada Obi",
  published_at: "2026-11-28T10:00:00Z",
  updated_at: "2026-11-28T11:00:00Z",
  category_slug: "marketing",
  category_name_en: "Marketing",
  category_name_fr: "Marketing FR",
  read_minutes: 4,
  tags: [{ slug: "pricing", name: "Pricing" }, { slug: 3 }, "junk"],
};

describe("parseWriterPostsQuery", () => {
  const parse = (query: string) => parseWriterPostsQuery(new URLSearchParams(query));
  it("fills in defaults and reads every option", () => {
    expect(parse("").data).toEqual({ page: 1, pageSize: 20, locale: "en" });
    expect(parse("page=2&pageSize=5&category=marketing&locale=fr").data).toEqual({ page: 2, pageSize: 5, category: "marketing", locale: "fr" });
  });
  it("refuses what it should", () => {
    expect(parse("pageSize=101").success).toBe(false);
    expect(parse("category=Bad Slug").success).toBe(false);
    expect(parse("locale=de").success).toBe(false);
  });
});

describe("toApiWriterPost", () => {
  it("returns the summary and a link to Biqbaq, never the article", () => {
    const post = toApiWriterPost({ ...row, body: "secret article", content: {}, author_id: "x" } as PublicWriterPostRow, "https://www.biqbaq.com/", "en");
    expect(post).toEqual({
      id: row.id,
      title: "Pricing for small shops",
      slug: "pricing-for-small-shops",
      summary: "How to set prices.",
      cover: { url: "https://res.cloudinary.com/x/cover.jpg" },
      byline: "Ada Obi",
      category: { slug: "marketing", name: "Marketing" },
      tags: [{ slug: "pricing", name: "Pricing" }],
      readMinutes: 4,
      publishedAt: "2026-11-28T10:00:00Z",
      updatedAt: "2026-11-28T11:00:00Z",
      url: "https://www.biqbaq.com/blog/pricing-for-small-shops",
    });
    expect(JSON.stringify(post)).not.toContain("secret");
  });
  it("follows the language, and handles a post without a cover or category", () => {
    const post = toApiWriterPost({ ...row, cover_url: null, category_slug: null }, "https://www.biqbaq.com", "fr");
    expect(post.url).toBe("https://www.biqbaq.com/fr/blog/pricing-for-small-shops");
    expect(post.cover).toBeNull();
    expect(post.category).toBeNull();
    expect(toApiWriterPost(row, "https://www.biqbaq.com", "fr").category?.name).toBe("Marketing FR");
  });
});

describe("the writer's address", () => {
  it("is built from their slug, and only safe slugs are accepted", () => {
    expect(writerApiUrl("https://www.biqbaq.com/", "ada-obi")).toBe("https://www.biqbaq.com/api/v1/writers/ada-obi/posts");
    expect(writerSlugSchema.safeParse("ada-obi-2").success).toBe(true);
    expect(writerSlugSchema.safeParse("../admin").success).toBe(false);
  });
});
