import { cacheLife, cacheTag } from "next/cache";
import { getSupabasePublicClient } from "@/lib/supabase/public";
import { CATALOG_CACHE_TAG } from "@/modules/product-catalog/types";
import {
  reviewSummary,
  toApiProduct,
  toApiReview,
  toApiVehicle,
  type ApiProduct,
  type ApiQuery,
  type ApiReview,
  type PublicProductRow,
  type PublicReviewRow,
  type ReviewsQuery,
  type ApiVehicle,
  type PublicVehicleRow,
  type VehiclesQuery,
} from "./contract";
import { toApiWriterPost, type ApiWriterPost, type PublicWriterPostRow, type WriterPostsQuery } from "./writers";

export interface Storefront {
  seller: { name: string; slug: string; city: string; verified: boolean };
  products: ApiProduct[];
  total: number;
}

const COLUMNS =
  "id, slug, name, description, price_minor, currency, availability, images, category_slug, category_name_en, category_name_fr, first_published_at";

/**
 * Reads only the public views, as a signed-out visitor, so it can never return more than the
 * site already shows. Cached with the catalogue, so a seller's change clears it.
 * Null means no public seller has this address, including a suspended one.
 */
export async function getStorefront(sellerSlug: string, query: ApiQuery, siteUrl: string): Promise<Storefront | null> {
  "use cache";
  cacheLife("minutes");
  cacheTag(CATALOG_CACHE_TAG);

  const supabase = getSupabasePublicClient();
  const { data: seller, error: sellerError } = await supabase
    .from("public_sellers")
    .select("name, slug, city, verified")
    .eq("slug", sellerSlug)
    .maybeSingle();
  if (sellerError) throw new Error(`Seller lookup failed: ${sellerError.code}`);
  if (!seller) return null;

  let products = supabase.from("public_products").select(COLUMNS, { count: "exact" }).eq("seller_slug", sellerSlug);
  if (query.category) products = products.eq("category_slug", query.category);
  if (query.availability) products = products.eq("availability", query.availability);
  products =
    query.sort === "price_asc"
      ? products.order("currency").order("price_minor", { ascending: true })
      : query.sort === "price_desc"
        ? products.order("currency").order("price_minor", { ascending: false })
        : query.sort === "name"
          ? products.order("name")
          : products.order("first_published_at", { ascending: false, nullsFirst: false });
  // A last, unique key, so pages never repeat or skip a product.
  products = products.order("id");

  const from = (query.page - 1) * query.pageSize;
  const { data, count, error } = await products.range(from, from + query.pageSize - 1);
  // Asking for a page past the end is not an error; it is just empty.
  if (error && error.code !== "PGRST103") throw new Error(`Product lookup failed: ${error.code}`);

  return {
    seller: { name: seller.name, slug: seller.slug, city: seller.city, verified: seller.verified },
    products: ((data ?? []) as PublicProductRow[]).map((row) => toApiProduct(row, siteUrl, query.locale)),
    total: count ?? 0,
  };
}

export interface ShopReviews {
  seller: { name: string; slug: string; city: string; verified: boolean };
  summary: { reviewCount: number; averageRating: number | null };
  reviews: ApiReview[];
}

/**
 * A shop's published reviews, newest first, from the public views only, so it can never show
 * more than product pages do. Empty while Super Admin has reviews switched off. Null means no
 * public seller has this address.
 */
export async function getShopReviews(sellerSlug: string, query: ReviewsQuery, siteUrl: string): Promise<ShopReviews | null> {
  "use cache";
  cacheLife("minutes");
  cacheTag(CATALOG_CACHE_TAG);

  const supabase = getSupabasePublicClient();
  const { data: seller, error: sellerError } = await supabase
    .from("public_sellers")
    .select("name, slug, city, verified")
    .eq("slug", sellerSlug)
    .maybeSingle();
  if (sellerError) throw new Error(`Seller lookup failed: ${sellerError.code}`);
  if (!seller) return null;

  // Product reviews and shop reviews from invited buyers (Q-67), from one public view.
  let stats = supabase.from("public_api_review_stats").select("review_count, rating_total").eq("seller_slug", sellerSlug);
  let reviews = supabase
    .from("public_api_reviews")
    .select("id, kind, rating, body, is_verified_purchase, created_at, author_name, product_slug, product_name")
    .eq("seller_slug", sellerSlug);
  const kind = query.product ? "product" : query.type;
  if (kind !== "all") {
    stats = stats.eq("kind", kind);
    reviews = reviews.eq("kind", kind);
  }
  if (query.product) {
    stats = stats.eq("product_slug", query.product);
    reviews = reviews.eq("product_slug", query.product);
  }
  const from = (query.page - 1) * query.pageSize;
  const [summary, page] = await Promise.all([
    stats,
    reviews.order("created_at", { ascending: false }).order("id").range(from, from + query.pageSize - 1),
  ]);
  if (summary.error) throw new Error(`Review summary failed: ${summary.error.code}`);
  // Asking for a page past the end is not an error; it is just empty.
  if (page.error && page.error.code !== "PGRST103") throw new Error(`Review lookup failed: ${page.error.code}`);

  return {
    seller: { name: seller.name, slug: seller.slug, city: seller.city, verified: seller.verified },
    summary: reviewSummary((summary.data ?? []) as { review_count: number; rating_total: number }[]),
    reviews: ((page.data ?? []) as PublicReviewRow[]).map((row) => toApiReview(row, siteUrl, query.locale)),
  };
}

export interface WriterFeed {
  writer: { name: string | null; slug: string };
  posts: ApiWriterPost[];
  total: number;
}

const WRITER_POST_COLUMNS =
  "id, slug, title, excerpt, cover_url, author_name, published_at, updated_at, category_slug, category_name_en, category_name_fr, read_minutes, tags";

/**
 * A Blog Writer's live posts, newest first (Q-73), from the public views only, so it never
 * shows more than the blog does and never the article itself. Cached with the blog, so
 * publishing clears it. Null means no active writer has this address.
 */
export async function getWriterPosts(writerSlug: string, query: WriterPostsQuery, siteUrl: string): Promise<WriterFeed | null> {
  "use cache";
  cacheLife("minutes");
  cacheTag(CATALOG_CACHE_TAG);

  const supabase = getSupabasePublicClient();
  const { data: writer, error: writerError } = await supabase.from("public_blog_writers").select("slug, name").eq("slug", writerSlug).maybeSingle();
  if (writerError) throw new Error(`Writer lookup failed: ${writerError.code}`);
  if (!writer) return null;

  let posts = supabase.from("public_writer_posts").select(WRITER_POST_COLUMNS, { count: "exact" }).eq("writer_slug", writerSlug);
  if (query.category) posts = posts.eq("category_slug", query.category);
  const from = (query.page - 1) * query.pageSize;
  const { data, count, error } = await posts
    .order("published_at", { ascending: false })
    .order("id")
    .range(from, from + query.pageSize - 1);
  if (error && error.code !== "PGRST103") throw new Error(`Writer posts lookup failed: ${error.code}`);

  return {
    writer: { name: writer.name, slug: writer.slug },
    posts: ((data ?? []) as PublicWriterPostRow[]).map((row) => toApiWriterPost(row, siteUrl, query.locale)),
    total: count ?? 0,
  };
}

export interface ShopVehicles {
  seller: { name: string; slug: string; city: string; verified: boolean };
  vehicles: ApiVehicle[];
  total: number;
}

const VEHICLE_COLUMNS =
  "id, slug, make, model, year, origin_city, destination_city, departure_date, available_kg, restrictions, cargo_status, images, first_published_at";

/**
 * A shop's live cargo cars, soonest departure first (Q-90), from the public views only, so it
 * never shows more than the Cargo Cars page does: no drafts, no trips that have left, none
 * while the shop is unverified, and never the dealer's email or phone. Cached with the
 * catalogue, so a seller's change clears it. Null means no public seller has this address.
 */
export async function getShopVehicles(sellerSlug: string, query: VehiclesQuery, siteUrl: string): Promise<ShopVehicles | null> {
  "use cache";
  cacheLife("minutes");
  cacheTag(CATALOG_CACHE_TAG);

  const supabase = getSupabasePublicClient();
  const { data: seller, error: sellerError } = await supabase
    .from("public_sellers")
    .select("name, slug, city, verified")
    .eq("slug", sellerSlug)
    .maybeSingle();
  if (sellerError) throw new Error(`Seller lookup failed: ${sellerError.code}`);
  if (!seller) return null;

  const from = (query.page - 1) * query.pageSize;
  const { data, count, error } = await supabase
    .from("public_vehicle_listings")
    .select(VEHICLE_COLUMNS, { count: "exact" })
    .eq("seller_slug", sellerSlug)
    .order("departure_date")
    .order("id")
    .range(from, from + query.pageSize - 1);
  // Asking for a page past the end is not an error; it is just empty.
  if (error && error.code !== "PGRST103") throw new Error(`Vehicle lookup failed: ${error.code}`);

  return {
    seller: { name: seller.name, slug: seller.slug, city: seller.city, verified: seller.verified },
    vehicles: ((data ?? []) as PublicVehicleRow[]).map((row) => toApiVehicle(row, siteUrl, query.locale)),
    total: count ?? 0,
  };
}
