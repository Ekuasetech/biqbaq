import { describe, expect, it } from "vitest";
import { ArticleError, articleDoc, buildPost, imagePrompt, parseArticle, SYSTEM_PROMPT, userPrompt } from "./article";

const sentence = "Moving to Canada brings many practical questions about shipping, money and settling in well";
const paragraph = (n: number) => Array.from({ length: n }, () => sentence).join(". ") + ".";

function sampleArticle(overrides: Record<string, unknown> = {}) {
  return {
    title: "Shipping a car from Canada to Nigeria",
    excerpt: "What to check before you book a cargo dealer.",
    seo_title: "Shipping a car to Nigeria from Canada",
    seo_description: "A practical guide for Nigerians in Canada.",
    tags: ["cargo", "cars", "Nigeria"],
    intro: [paragraph(6)],
    sections: [
      { heading: "Choose a dealer", paragraphs: [paragraph(10)], bullets: ["Ask for references", "Compare dates"] },
      { heading: "Paperwork", paragraphs: [paragraph(10)] },
      { heading: "Costs", paragraphs: [paragraph(10)] },
      { heading: "On arrival", paragraphs: [paragraph(10)] },
    ],
    conclusion: [paragraph(2)],
    ...overrides,
  };
}

describe("parseArticle", () => {
  it("reads the JSON even with words or code fences around it", () => {
    const raw = "Here it is:\n```json\n" + JSON.stringify(sampleArticle()) + "\n```";
    expect(parseArticle(raw).title).toBe("Shipping a car from Canada to Nigeria");
  });

  it("refuses answers that are not an article", () => {
    expect(() => parseArticle("Sorry, I cannot help.")).toThrow(ArticleError);
    expect(() => parseArticle("{not json}")).toThrow("INVALID_JSON");
    expect(() => parseArticle(JSON.stringify({ title: "Hi" }))).toThrow("INVALID_ARTICLE");
  });

  it("trims long fields to the blog's limits and drops empty sections", () => {
    const article = parseArticle(
      JSON.stringify(sampleArticle({ title: "T".repeat(300), seo_description: "d".repeat(400), sections: [{ heading: "Empty", paragraphs: [""] }, { heading: "Kept", paragraphs: ["Words"] }] })),
    );
    expect(article.title).toHaveLength(200);
    expect(article.seo_description).toHaveLength(160);
    expect(article.sections.map((s) => s.heading)).toEqual(["Kept"]);
  });
});

describe("articleDoc", () => {
  it("builds the editor's format, with headings and lists, and no links", () => {
    const doc = articleDoc(parseArticle(JSON.stringify(sampleArticle())));
    expect(doc.content.filter((node) => node.type === "heading")).toHaveLength(4);
    expect(doc.content.some((node) => node.type === "bulletList")).toBe(true);
    expect(JSON.stringify(doc)).not.toContain('"link"');
  });

  it("keeps markup the AI writes as plain words", () => {
    const doc = articleDoc(parseArticle(JSON.stringify(sampleArticle({ intro: ["<script>alert(1)</script> **bold**"] }))));
    expect(doc.content[0]).toEqual({ type: "paragraph", content: [{ type: "text", text: "<script>alert(1)</script> **bold**" }] });
  });
});

describe("buildPost checks", () => {
  it("passes a full article", () => {
    const post = buildPost(parseArticle(JSON.stringify(sampleArticle())), ["Another title"]);
    expect(post.issues).toEqual([]);
    expect(post.body.split(/\s+/).length).toBeGreaterThan(600);
    expect(post.seoTitle).toBe("Shipping a car to Nigeria from Canada");
  });

  it("holds a short article with few sections", () => {
    const post = buildPost(parseArticle(JSON.stringify(sampleArticle({ sections: [{ heading: "Only", paragraphs: ["Short."] }] }))), []);
    expect(post.issues).toEqual(expect.arrayContaining(["TOO_SHORT", "FEW_SECTIONS"]));
  });

  it("holds an article naming another website, but not biqbaq.com", () => {
    const withLink = sampleArticle({ conclusion: ["Read more at https://example.com/guide today."] });
    expect(buildPost(parseArticle(JSON.stringify(withLink)), []).issues).toContain("HAS_LINKS");
    const ours = sampleArticle({ conclusion: ["Find cargo dealers on biqbaq.com today."] });
    expect(buildPost(parseArticle(JSON.stringify(ours)), []).issues).not.toContain("HAS_LINKS");
  });

  it("holds a title used recently, whatever its case", () => {
    expect(buildPost(parseArticle(JSON.stringify(sampleArticle())), ["shipping a car from canada to nigeria"]).issues).toContain("DUPLICATE_TITLE");
  });
});

describe("prompts", () => {
  it("gives the topic, angle, keywords and titles to avoid", () => {
    const prompt = userPrompt({ topic: "Winter tires", angle: "New arrivals", keywords: ["tires", "Ontario"], category: "Cars", recentTitles: ["Old post"] });
    expect(prompt).toContain("Topic: Winter tires");
    expect(prompt).toContain("tires, Ontario");
    expect(prompt).toContain("- Old post");
  });

  it("asks for a cover without words in it", () => {
    expect(imagePrompt("Winter tires", "Cars")).toContain("No text");
  });
});

describe("audience", () => {
  it("writes for African entrepreneurs in Canada, unless a topic's angle says otherwise", () => {
    expect(SYSTEM_PROMPT).toContain("Your readers are African entrepreneurs in Canada");
    expect(SYSTEM_PROMPT).toContain("If the topic's angle names a different audience, follow the angle.");
  });

  it("draws covers of African entrepreneurs at work in Canada, with no words", () => {
    const prompt = imagePrompt("Pricing your catering business", "Business");
    expect(prompt).toContain("African entrepreneurs and small business owners in Canada");
    expect(prompt).toContain("No text");
  });
});
