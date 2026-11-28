import type { NextRequest } from "next/server";
import { getWriterPosts } from "@/modules/public-store-api";
import { apiFail, apiJson, apiOptions, apiRateLimit } from "@/modules/public-store-api/http";
import { parseWriterPostsQuery, writerSlugSchema } from "@/modules/public-store-api/writers";

export const OPTIONS = apiOptions;

// A Blog Writer's published posts, for their own website (Q-73). No key, open to every
// website, and counted in the same hourly allowance per visitor as the seller API.
export async function GET(request: NextRequest, { params }: { params: Promise<{ writerSlug: string }> }) {
  const { writerSlug } = await params;
  if (!writerSlugSchema.safeParse(writerSlug).success) return apiFail(404, "WRITER_NOT_FOUND");
  const query = parseWriterPostsQuery(request.nextUrl.searchParams);
  if (!query.success) return apiFail(400, "INVALID_QUERY");
  const refused = await apiRateLimit(request);
  if (refused) return refused;

  const siteUrl = process.env.NEXT_PUBLIC_SITE_URL ?? "http://localhost:3000";
  let feed;
  try {
    feed = await getWriterPosts(writerSlug, query.data, siteUrl);
  } catch {
    console.error("Public writer API failed");
    return apiFail(500, "GENERIC");
  }
  if (!feed) return apiFail(404, "WRITER_NOT_FOUND");

  const { page, pageSize } = query.data;
  return apiJson(request, {
    writer: feed.writer,
    data: feed.posts,
    meta: { page, pageSize, total: feed.total, totalPages: Math.ceil(feed.total / pageSize) },
  });
}
