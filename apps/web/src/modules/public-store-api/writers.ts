import { z } from "zod";
import { MAX_PAGE, MAX_PAGE_SIZE } from "./contract";

// Each Blog Writer's public API link (owner's request, 2026-11-28, Q-73), for their own website:
// summaries of their published posts, each linking to the full post on Biqbaq, never the
// article itself. Same rules as the seller API: public data only, built field by field, and
// additions only within v1.

export const writerSlugSchema = z.string().regex(/^[a-z0-9-]{1,120}$/);

export const writerPostsQuerySchema = z.object({
  page: z.coerce.number().int().min(1).max(MAX_PAGE).default(1),
  pageSize: z.coerce.number().int().min(1).max(MAX_PAGE_SIZE).default(20),
  category: z.string().regex(/^[a-z0-9-]{1,60}$/).optional(),
  locale: z.enum(["en", "fr"]).default("en"),
});
export type WriterPostsQuery = z.infer<typeof writerPostsQuerySchema>;

/** Reads the query string, treating an empty value as absent. */
export function parseWriterPostsQuery(params: URLSearchParams) {
  const raw: Record<string, string> = {};
  for (const key of ["page", "pageSize", "category", "locale"]) {
    const value = params.get(key);
    if (value !== null && value !== "") raw[key] = value;
  }
  return writerPostsQuerySchema.safeParse(raw);
}

export interface PublicWriterPostRow {
  id: string;
  slug: string;
  title: string;
  excerpt: string;
  cover_url: string | null;
  author_name: string;
  published_at: string;
  updated_at: string;
  category_slug: string | null;
  category_name_en: string | null;
  category_name_fr: string | null;
  read_minutes: number;
  tags: unknown;
}

export interface ApiWriterPost {
  id: string;
  title: string;
  slug: string;
  summary: string;
  cover: { url: string } | null;
  byline: string;
  category: { slug: string; name: string } | null;
  tags: { slug: string; name: string }[];
  readMinutes: number;
  publishedAt: string;
  updatedAt: string;
  /** The full post on Biqbaq, where readers must go to read it. */
  url: string;
}

const origin = (siteUrl: string, locale: "en" | "fr") => `${siteUrl.replace(/\/$/, "")}${locale === "fr" ? "/fr" : ""}`;

export const canonicalBlogPostUrl = (siteUrl: string, slug: string, locale: "en" | "fr") =>
  `${origin(siteUrl, locale)}/blog/${encodeURIComponent(slug)}`;

/** The address a writer gives their website, as shown on their Blog page. */
export const writerApiUrl = (siteUrl: string, slug: string) =>
  `${siteUrl.replace(/\/$/, "")}/api/v1/writers/${encodeURIComponent(slug)}/posts`;

/** Built field by field, so nothing new in the database can leak out by accident. */
export function toApiWriterPost(row: PublicWriterPostRow, siteUrl: string, locale: "en" | "fr"): ApiWriterPost {
  const categoryName = locale === "fr" ? row.category_name_fr : row.category_name_en;
  const tags = Array.isArray(row.tags) ? row.tags : [];
  return {
    id: row.id,
    title: row.title,
    slug: row.slug,
    summary: row.excerpt,
    cover: row.cover_url ? { url: row.cover_url } : null,
    byline: row.author_name,
    category: row.category_slug ? { slug: row.category_slug, name: categoryName ?? row.category_slug } : null,
    tags: tags
      .filter((tag): tag is { slug: string; name: string } => typeof tag?.slug === "string" && typeof tag?.name === "string")
      .map((tag) => ({ slug: tag.slug, name: tag.name })),
    readMinutes: row.read_minutes,
    publishedAt: row.published_at,
    updatedAt: row.updated_at,
    url: canonicalBlogPostUrl(siteUrl, row.slug, locale),
  };
}
