import { describe, expect, it } from "vitest";
import { canonicalProductUrl, etagFor, matchesEtag, parseApiQuery, parseReviewsQuery, reviewSummary, sellerSlugSchema, toApiProduct, toApiReview, toApiVehicle, parseVehiclesQuery, canonicalVehicleUrl, type PublicProductRow, type PublicVehicleRow } from "./contract";

const row: PublicProductRow = {
  id: "6f1c7a2e-0000-4000-8000-000000000000",
  slug: "ankara-tote-bag",
  name: "Ankara Tote Bag",
  description: "Handmade.",
  price_minor: 4500,
  currency: "CAD",
  availability: "in_stock",
  images: [{ url: "https://res.cloudinary.com/x.jpg", alt: "A tote" }, { alt: "no url" }, "junk"],
  category_slug: "fashion",
  category_name_en: "Fashion",
  category_name_fr: "Mode",
  first_published_at: "2026-11-07T10:00:00Z",
};

describe("parseApiQuery", () => {
  const parse = (query: string) => parseApiQuery(new URLSearchParams(query));
  it("fills in defaults", () => {
    expect(parse("").data).toEqual({ page: 1, pageSize: 20, sort: "newest", locale: "en" });
    expect(parse("page=&sort=").data?.page).toBe(1);
  });
  it("reads every option", () => {
    expect(parse("page=2&pageSize=5&category=fashion&availability=limited&sort=price_asc&locale=fr").data).toEqual({
      page: 2, pageSize: 5, category: "fashion", availability: "limited", sort: "price_asc", locale: "fr",
    });
  });
  it("refuses what it should", () => {
    for (const bad of ["page=0", "page=1001", "page=1.5", "pageSize=101", "pageSize=0", "sort=random", "availability=gone", "locale=de", "category=Bad%20Cat", "category=a'or'1"]) {
      expect(parse(bad).success, bad).toBe(false);
    }
  });
});

describe("toApiProduct", () => {
  it("builds the documented shape, and nothing else", () => {
    const product = toApiProduct({ ...row, ...({ seller_id: "secret", owner_email: "x@y.ca" } as object) } as PublicProductRow, "https://biqbaq.com/", "en");
    expect(Object.keys(product).sort()).toEqual(["availability", "category", "description", "id", "images", "name", "price", "publishedAt", "slug", "url"]);
    expect(JSON.stringify(product)).not.toContain("secret");
    expect(product.url).toBe("https://biqbaq.com/products/ankara-tote-bag");
    expect(product.price).toEqual({ amountMinor: 4500, currency: "CAD" });
    expect(product.images).toEqual([{ url: "https://res.cloudinary.com/x.jpg", alt: "A tote" }]);
    expect(product.category).toEqual({ slug: "fashion", name: "Fashion" });
  });
  it("speaks French when asked", () => {
    const product = toApiProduct(row, "https://biqbaq.com", "fr");
    expect(product.url).toBe("https://biqbaq.com/fr/products/ankara-tote-bag");
    expect(product.category?.name).toBe("Mode");
  });
  it("copes with no category or images", () => {
    const product = toApiProduct({ ...row, category_slug: null, images: null }, "https://biqbaq.com", "en");
    expect(product.category).toBeNull();
    expect(product.images).toEqual([]);
  });
});

describe("canonicalProductUrl", () => {
  it("cannot be bent into another address by an odd slug", () => {
    expect(canonicalProductUrl("https://biqbaq.com", "../../evil?x=1", "en")).toBe("https://biqbaq.com/products/..%2F..%2Fevil%3Fx%3D1");
  });
});

describe("sellerSlugSchema", () => {
  it("only takes a plain slug", () => {
    expect(sellerSlugSchema.safeParse("abc-store").success).toBe(true);
    for (const bad of ["ABC", "a/b", "", "a b", "x".repeat(121)]) expect(sellerSlugSchema.safeParse(bad).success).toBe(false);
  });
});

describe("ETags", () => {
  it("change with the content, and match what the client sends back", () => {
    const tag = etagFor("one");
    expect(etagFor("one")).toBe(tag);
    expect(etagFor("two")).not.toBe(tag);
    expect(matchesEtag(tag, tag)).toBe(true);
    expect(matchesEtag(`W/${tag}`, tag)).toBe(true);
    expect(matchesEtag(`"other", ${tag}`, tag)).toBe(true);
    expect(matchesEtag('"other"', tag)).toBe(false);
    expect(matchesEtag(null, tag)).toBe(false);
  });
});

describe("the reviews endpoint", () => {
  it("reads its query, refusing what it does not know", () => {
    expect(parseReviewsQuery(new URLSearchParams("")).data).toEqual({ page: 1, pageSize: 20, type: "all", locale: "en" });
    expect(parseReviewsQuery(new URLSearchParams("product=sr-rice&page=2&pageSize=5&locale=fr")).data).toEqual({ product: "sr-rice", page: 2, pageSize: 5, type: "all", locale: "fr" });
    expect(parseReviewsQuery(new URLSearchParams("type=shop")).data?.type).toBe("shop");
    expect(parseReviewsQuery(new URLSearchParams("type=other")).success).toBe(false);
    // A product has no shop reviews.
    expect(parseReviewsQuery(new URLSearchParams("type=shop&product=sr-rice")).success).toBe(false);
    expect(parseReviewsQuery(new URLSearchParams("pageSize=101")).success).toBe(false);
    expect(parseReviewsQuery(new URLSearchParams("product=Not A Slug")).success).toBe(false);
  });

  it("builds each review field by field, with a link back to the product on Biqbaq", () => {
    const row = {
      id: "r1",
      kind: "product" as const,
      rating: 4,
      body: "Good",
      is_verified_purchase: true,
      created_at: "2026-11-08T12:00:00Z",
      author_name: "Ada Obi",
      product_slug: "rice",
      product_name: "Rice",
      author_id: "must-not-leak",
    };
    expect(toApiReview(row, "https://biqbaq.ca/", "fr")).toEqual({
      id: "r1",
      rating: 4,
      body: "Good",
      author: { name: "Ada Obi" },
      type: "product",
      invited: false,
      verifiedPurchase: true,
      createdAt: "2026-11-08T12:00:00Z",
      product: { name: "Rice", slug: "rice", url: "https://biqbaq.ca/fr/products/rice" },
    });
  });

  it("marks shop reviews from invited buyers, with no product (Q-67)", () => {
    const row = { id: "s1", kind: "shop" as const, rating: 5, body: "Lovely shop", is_verified_purchase: false, created_at: "2026-11-13T12:00:00Z", author_name: "Bola", product_slug: null, product_name: null };
    expect(toApiReview(row, "https://biqbaq.ca", "en")).toEqual({
      id: "s1",
      rating: 5,
      body: "Lovely shop",
      author: { name: "Bola" },
      type: "shop",
      invited: true,
      verifiedPurchase: false,
      createdAt: "2026-11-13T12:00:00Z",
      product: null,
    });
  });

  it("averages ratings to one decimal place, and has none without reviews", () => {
    expect(reviewSummary([{ review_count: 2, rating_total: 7 }, { review_count: 1, rating_total: 4 }])).toEqual({ reviewCount: 3, averageRating: 3.7 });
    expect(reviewSummary([])).toEqual({ reviewCount: 0, averageRating: null });
  });
});

describe("the cargo cars endpoint (Q-90)", () => {
  const car: PublicVehicleRow = {
    id: "7a1c7a2e-0000-4000-8000-000000000000",
    slug: "2019-honda-odyssey",
    make: "Honda",
    model: "Odyssey",
    year: 2019,
    origin_city: "Toronto",
    destination_city: "Lagos",
    departure_date: "2027-01-15",
    available_kg: 250,
    restrictions: ["No liquids", 5 as unknown as string],
    cargo_status: "accepting_cargo",
    images: [{ url: "https://res.cloudinary.com/car.jpg", alt: "2019 Honda Odyssey" }, { alt: "no url" }],
    first_published_at: "2026-12-22T10:00:00Z",
  };

  it("reads its options, with defaults, and refuses the rest", () => {
    const parse = (query: string) => parseVehiclesQuery(new URLSearchParams(query));
    expect(parse("").data).toEqual({ page: 1, pageSize: 20, locale: "en" });
    expect(parse("page=2&pageSize=5&locale=fr&sort=ignored").data).toEqual({ page: 2, pageSize: 5, locale: "fr" });
    for (const bad of ["page=0", "pageSize=101", "locale=de"]) expect(parse(bad).success, bad).toBe(false);
  });

  it("builds the documented shape, with no contact details, linking to Biqbaq", () => {
    const leaky = { ...car, ...({ seller_slug: "shop", seller_email: "x@y.ca", view_count: 9 } as object) } as PublicVehicleRow;
    expect(toApiVehicle(leaky, "https://biqbaq.com/", "fr")).toEqual({
      id: car.id,
      slug: "2019-honda-odyssey",
      name: "2019 Honda Odyssey",
      make: "Honda",
      model: "Odyssey",
      year: 2019,
      origin: "Toronto",
      destination: "Lagos",
      departureDate: "2027-01-15",
      availableKg: 250,
      restrictions: ["No liquids"],
      cargoStatus: "accepting_cargo",
      images: [{ url: "https://res.cloudinary.com/car.jpg", alt: "2019 Honda Odyssey" }],
      url: "https://biqbaq.com/fr/cargo-cars/2019-honda-odyssey",
      publishedAt: "2026-12-22T10:00:00Z",
    });
    expect(canonicalVehicleUrl("https://biqbaq.com", "a b", "en")).toBe("https://biqbaq.com/cargo-cars/a%20b");
  });

  it("gives empty details as null, and still a name (2026-12-22)", () => {
    const bare = { ...car, make: null, model: null, year: null, departure_date: null, available_kg: null, restrictions: null };
    const api = toApiVehicle(bare, "https://biqbaq.com", "fr");
    expect(api).toMatchObject({ name: "Voiture cargo: Toronto → Lagos", make: null, year: null, departureDate: null, availableKg: null, restrictions: [] });
  });
});
