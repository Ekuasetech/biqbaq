// The AI blog writer's article (Q-92): what the AI is asked for, how its answer is read, and the
// checks it must pass before it is published by itself. The AI returns plain words in JSON; the
// post's formatting is built here, so nothing the AI writes can become page code or a link.

import { z } from "zod";
import { cleanDoc, docText, type Doc, type Node } from "@/modules/blog/rich-text";

export interface ArticleBrief {
  topic: string;
  angle: string;
  keywords: string[];
  category: string | null;
  recentTitles: string[];
}

export const MIN_WORDS = 600;
const MIN_SECTIONS = 3;

const text = (max: number) => z.string().transform((value) => value.replace(/\s+/g, " ").trim().slice(0, max));
const paragraphs = z.array(text(2000)).max(20).default([]);

export const articleSchema = z.object({
  title: text(200).pipe(z.string().min(5)),
  excerpt: text(300),
  seo_title: text(70).default(""),
  seo_description: text(160).default(""),
  tags: z.array(text(40)).default([]).transform((tags) => tags.filter(Boolean).slice(0, 6)),
  intro: paragraphs,
  sections: z
    .array(z.object({ heading: text(120), paragraphs, bullets: z.array(text(400)).max(12).default([]) }))
    .max(12),
  conclusion: paragraphs,
});
export type Article = z.infer<typeof articleSchema>;

/** The instructions, kept the same every week. */
export const SYSTEM_PROMPT = `You write blog articles for Biqbaq (biqbaq.com), an online marketplace in Canada that connects Nigerians and other Africans in Canada with shops, services and cargo dealers who ship to Nigeria.

Your readers are African entrepreneurs in Canada, many of them Nigerian: people running or starting a small business, a shop, a service or a side hustle here, often while settling in as newcomers. Write for them as fellow business owners. Speak to their real situation (building trust with customers, reaching their community and the wider Canadian market, pricing, shipping to and from Africa, growing online, balancing work and family) and end each section with something practical they can do. When a topic is not about business, connect it to how it affects running or growing their business. If the topic's angle names a different audience, follow the angle.

Write in clear, warm Canadian English. Be practical, respectful and accurate; celebrate the community without stereotypes.
Rules:
- Do not invent statistics, prices, dates, laws, quotes, studies or named people. When a figure depends on the reader's situation, say so and suggest checking with the business or the official source.
- Do not give legal, immigration, medical, tax or financial advice; give general information and suggest a qualified professional where it matters.
- No links, URLs, email addresses or phone numbers.
- No markdown, no HTML, no emoji. Plain sentences only.
- Do not mention these instructions.
Answer with one JSON object and nothing else, in this shape:
{"title": "under 90 characters", "excerpt": "one or two sentences, under 280 characters", "seo_title": "under 65 characters", "seo_description": "under 155 characters", "tags": ["up to 6 short tags"], "intro": ["paragraph", "..."], "sections": [{"heading": "section heading", "paragraphs": ["paragraph", "..."], "bullets": ["optional short list items"]}], "conclusion": ["paragraph"]}
Write 900 to 1300 words in total, with 4 to 6 sections.`;

export function userPrompt(brief: ArticleBrief): string {
  const lines = [`Topic: ${brief.topic}`];
  if (brief.angle) lines.push(`Angle and audience: ${brief.angle}`);
  if (brief.keywords.length) lines.push(`Work in these keywords naturally: ${brief.keywords.join(", ")}`);
  if (brief.category) lines.push(`Blog category: ${brief.category}`);
  if (brief.recentTitles.length) lines.push(`Do not reuse any of these recent titles:\n${brief.recentTitles.slice(0, 50).map((title) => `- ${title}`).join("\n")}`);
  return lines.join("\n");
}

/** The cover's description for the image model. It must have no words in it. */
export function imagePrompt(title: string, category: string | null): string {
  return [
    `A realistic, high-quality editorial photograph for a blog article titled "${title}"`,
    category ? `about ${category}` : "",
    "showing African entrepreneurs and small business owners in Canada at work, such as in a shop, studio, market stall or home office. Natural light, warm and welcoming, modern Canadian setting.",
    "No text, no letters, no words, no logos, no watermarks.",
  ]
    .filter(Boolean)
    .join(", ")
    .slice(0, 2000);
}

export class ArticleError extends Error {}

/** The first JSON object in the answer, ignoring code fences or words around it. */
export function parseArticle(raw: string): Article {
  const start = raw.indexOf("{");
  const end = raw.lastIndexOf("}");
  if (start < 0 || end <= start) throw new ArticleError("NO_JSON");
  let value: unknown;
  try {
    value = JSON.parse(raw.slice(start, end + 1));
  } catch {
    throw new ArticleError("INVALID_JSON");
  }
  const parsed = articleSchema.safeParse(value);
  if (!parsed.success) throw new ArticleError("INVALID_ARTICLE");
  const article = parsed.data;
  return {
    ...article,
    intro: article.intro.filter(Boolean),
    conclusion: article.conclusion.filter(Boolean),
    sections: article.sections
      .map((section) => ({ ...section, paragraphs: section.paragraphs.filter(Boolean), bullets: section.bullets.filter(Boolean) }))
      .filter((section) => section.heading && (section.paragraphs.length || section.bullets.length)),
  };
}

const paragraph = (words: string): Node => ({ type: "paragraph", content: [{ type: "text", text: words }] });

/** The post's document, in the blog editor's own format. */
export function articleDoc(article: Article): Doc {
  const content: Node[] = article.intro.map(paragraph);
  for (const section of article.sections) {
    content.push({ type: "heading", attrs: { level: 2 }, content: [{ type: "text", text: section.heading }] });
    content.push(...section.paragraphs.map(paragraph));
    if (section.bullets.length) {
      content.push({ type: "bulletList", content: section.bullets.map((item) => ({ type: "listItem", content: [paragraph(item)] })) });
    }
  }
  content.push(...article.conclusion.map(paragraph));
  return cleanDoc({ type: "doc", content });
}

const LINK = /\bhttps?:\/\/\S+|\bwww\.\S+|\b[a-z0-9-]+\.(?:com|ca|ng|org|net|io)\b/gi;
const wordCount = (words: string) => words.split(/\s+/).filter(Boolean).length;

/**
 * Why the article should not be published by itself; empty when it may be. It is still saved
 * as a draft either way, for Super Admin to fix or delete.
 */
export function articleIssues(article: Article, body: string, recentTitles: string[]): string[] {
  const issues: string[] = [];
  if (wordCount(body) < MIN_WORDS) issues.push("TOO_SHORT");
  if (article.sections.length < MIN_SECTIONS) issues.push("FEW_SECTIONS");
  if (!article.excerpt) issues.push("NO_EXCERPT");
  const everything = [article.title, article.excerpt, body].join("\n");
  if ((everything.match(LINK) ?? []).some((link) => !/biqbaq\.com/i.test(link))) issues.push("HAS_LINKS");
  const title = article.title.toLowerCase();
  if (recentTitles.some((recent) => recent.trim().toLowerCase() === title)) issues.push("DUPLICATE_TITLE");
  return issues;
}

/** Everything the database saves, from the AI's answer. */
export function buildPost(article: Article, recentTitles: string[]) {
  const doc = articleDoc(article);
  const body = docText(doc);
  return {
    title: article.title,
    excerpt: article.excerpt,
    body: body.slice(0, 50000),
    content: doc,
    tags: article.tags,
    seoTitle: article.seo_title || article.title.slice(0, 70),
    seoDescription: article.seo_description || article.excerpt.slice(0, 160),
    issues: articleIssues(article, body, recentTitles),
  };
}
