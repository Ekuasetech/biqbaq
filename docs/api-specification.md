# API Specification

Status: **proposed, awaiting review**. Base path `/api/v1`. Later phases extend this document as they arrive. Request and response schemas live in `packages/validation`.

## Conventions

- **Authentication:** `Authorization: Bearer <supabase-jwt>`, or the session cookie on web.
- **Errors:** `{ "error": { "code": "PUBLISH_ALLOWANCE_EXHAUSTED", "message": "...", "details": {} } }`. Codes are stable and defined in `domain-contracts`. Clients translate by code.
- **Status codes:** 400 validation, 401 not signed in, 403 not permitted, 404 not found or not visible, 409 invalid state change, 429 rate limited.
- **Pagination:** `?page=1&pageSize=20` (maximum 100), returning `meta: { page, pageSize, total, totalPages }`.
- **Compatibility:** additive changes stay in v1; breaking changes get v2.

## Public seller API (§10): products and reviews

### `GET /api/v1/sellers/{sellerSlug}/products`

No API key. CORS open for this read endpoint so that independent sites can call it from the browser.

| Query | Values | Notes |
| --- | --- | --- |
| `page`, `pageSize` | integers | |
| `category` | category slug | |
| `availability` | availability value | |
| `sort` | `newest` (default), `price_asc`, `price_desc`, `name` | |
| `locale` | `en` (default), `fr` | Category names and the `url` follow it |

Response `200`:

```json
{
  "seller": { "name": "ABC Store", "slug": "abc-store", "verified": true },
  "data": [
    {
      "id": "6f1c7a2e-0000-4000-8000-000000000000",
      "name": "Ankara Tote Bag",
      "slug": "ankara-tote-bag",
      "description": "Handmade tote bag.",
      "price": { "amountMinor": 4500, "currency": "CAD" },
      "images": [{ "url": "https://res.cloudinary.com/...", "alt": "Ankara tote bag" }],
      "availability": "in_stock",
      "category": { "slug": "bags", "name": "Bags" },
      "url": "https://biqbaq.com/products/ankara-tote-bag"
    }
  ],
  "meta": { "page": 1, "pageSize": 20, "total": 1, "totalPages": 1 }
}
```

`404` if the seller does not exist or is suspended. A seller with no published products returns an empty `data`.

- **Excluded:** drafts, unpublished, archived, suspended and deleted products, and all private seller data.
- **Stable:** `id` never changes. `url` is the canonical page, where clicks must go (§10.5).
- **Headers:** `Cache-Control` with `s-maxage` and `stale-while-revalidate`, plus `ETag`. Product changes invalidate the seller's cache tag.
- **Rate limit:** per IP, 600 requests an hour by default (the `api.max_requests_per_hour` setting), returning `429` with `Retry-After`. Each visitor to a seller's website counts separately, as their browser makes the call.
- **Built (2026-11-07):** also returns `seller.city`, `seller.url` and each product's `publishedAt`. `400` for a bad query, `405` for anything but `GET` and `OPTIONS`, and `304` for a matching `If-None-Match`.
- **Output:** built from an explicit schema, not by passing database rows through.

### `GET /api/v1/sellers/{sellerSlug}/reviews`

A shop's reviews, for its own website (owner's request, 2026-11-08): reviews of its products, and reviews of the shop itself from buyers it sent a one-time review link to (Q-67, added 2026-11-13). Same rules as the products endpoint: no key, open CORS, the same cache headers and `ETag`, the same hourly limit per IP (one allowance shared by both endpoints), `400`, `404`, `405` and `304` as above. Sellers find both addresses in Shop settings.

| Query | Values | Notes |
| --- | --- | --- |
| `page`, `pageSize` | integers | `pageSize` up to 100 |
| `type` | `all` (default), `product`, `shop` | Only one kind of review, and its summary |
| `product` | product slug | Only that product's reviews, and its summary. Cannot be combined with `type=shop` (`400`) |
| `locale` | `en` (default), `fr` | The product `url` follows it |

Response `200`:

```json
{
  "seller": { "name": "ABC Store", "slug": "abc-store", "city": "Toronto", "verified": true, "url": "https://biqbaq.com/sellers/abc-store" },
  "summary": { "reviewCount": 2, "averageRating": 4 },
  "data": [
    {
      "id": "6f1c7a2e-0000-4000-8000-000000000001",
      "rating": 5,
      "body": "Great fit",
      "author": { "name": "Ada Obi" },
      "type": "product",
      "invited": false,
      "verifiedPurchase": false,
      "createdAt": "2026-11-08T12:00:00Z",
      "product": { "name": "Ankara Tote Bag", "slug": "ankara-tote-bag", "url": "https://biqbaq.com/products/ankara-tote-bag" }
    },
    {
      "id": "6f1c7a2e-0000-4000-8000-000000000002",
      "rating": 3,
      "body": "Quick delivery",
      "author": { "name": "Chidi O." },
      "type": "shop",
      "invited": true,
      "verifiedPurchase": false,
      "createdAt": "2026-11-07T12:00:00Z",
      "product": null
    }
  ],
  "meta": { "page": 1, "pageSize": 20, "total": 2, "totalPages": 1 }
}
```

- **Included:** published reviews on the shop's live products and published shop reviews from invited buyers, together newest first, read from the `public_api_reviews` and `public_api_review_stats` views (which combine `public_shop_reviews` and `public_seller_reviews`). A shop review has `type: "shop"`, `invited: true` and `product: null`; the name is the one the buyer typed. The reviewer's name is shown as Biqbaq shows it (owner's choice), or `null` when they have none. `averageRating` is to one decimal place, `null` with no reviews.
- **Excluded:** hidden reviews, reviews on drafts or removed products, suspended shops, and everything while Super Admin has reviews switched off (§7.3).

### `GET /api/v1/sellers/{sellerSlug}/vehicles`

A shop's live cargo cars, for its own website (owner's request, 2026-12-22, Q-90). Same rules as the products endpoint: no key, open CORS, the same cache headers and `ETag`, the same hourly limit per IP (one allowance shared by every public endpoint), `400`, `404`, `405` and `304` as above. Verified shops find the address in Shop settings; Super Admin sees every shop's on Public links.

| Query | Values | Notes |
| --- | --- | --- |
| `page` | 1–1000, default 1 | |
| `pageSize` | 1–100, default 20 | |
| `locale` | `en` (default), `fr` | Language of each car's `url` |

```json
{
  "seller": { "name": "Ada's Shop", "slug": "adas-shop", "city": "Toronto", "verified": true, "url": "https://www.biqbaq.com/sellers/adas-shop" },
  "data": [{
    "id": "uuid", "slug": "2019-honda-odyssey", "name": "2019 Honda Odyssey", "make": "Honda", "model": "Odyssey", "year": 2019,
    "origin": "Toronto", "destination": "Lagos", "departureDate": "2027-01-15", "availableKg": 250,
    "restrictions": ["No liquids"], "cargoStatus": "accepting_cargo",
    "images": [{ "url": "https://res.cloudinary.com/...", "alt": "2019 Honda Odyssey" }],
    "url": "https://www.biqbaq.com/cargo-cars/2019-honda-odyssey", "publishedAt": "2026-12-22T10:00:00Z"
  }],
  "meta": { "page": 1, "pageSize": 20, "total": 1, "totalPages": 1 }
}
```

- **Optional details (Q-91):** every field but `id`, `slug`, `name`, `restrictions` (possibly empty), `cargoStatus`, `images`, `url` and `publishedAt` may be `null` when the dealer left it out. `name` is then whatever of year, make and model is known, otherwise "Cargo car" ("Voiture cargo" with `locale=fr`) and the route. A car with no `departureDate` stays listed, after the dated ones, until the dealer takes it down.
- **Included:** the shop's published cars whose departure has not passed, soonest departure first, read from the `public_vehicle_listings` view, so it never shows more than the Cargo Cars page. `cargoStatus` is `accepting_cargo` or `full`.
- **Excluded:** drafts, unpublished, suspended and deleted cars, trips that have left, every car while the shop is unverified (the list is empty) or suspended (`404`), and the dealer's email or phone: people contact the dealer through the car's Biqbaq page (Q-33).

## Public writer API (Q-73): a Blog Writer's posts

### `GET /api/v1/writers/{writerSlug}/posts`

A Blog Writer's published posts, for their own website (owner's request, 2026-11-28). Same rules as the seller API: no key, open CORS, the same cache headers and `ETag`, the same hourly limit per IP (one allowance shared with the seller endpoints), `400`, `404`, `405` and `304` as above. Writers find the address on their Blog page.

| Query | Values | Notes |
| --- | --- | --- |
| `page`, `pageSize` | integers | `pageSize` up to 100 |
| `category` | blog category slug | |
| `locale` | `en` (default), `fr` | Category names and the `url` follow it |

Response `200`:

```json
{
  "writer": { "name": "Ada Obi", "slug": "ada-obi" },
  "data": [
    {
      "id": "6f1c7a2e-0000-4000-8000-000000000001",
      "title": "Pricing for small shops",
      "slug": "pricing-for-small-shops",
      "summary": "How to set prices.",
      "cover": { "url": "https://res.cloudinary.com/..." },
      "byline": "Ada Obi",
      "category": { "slug": "marketing", "name": "Marketing" },
      "tags": [{ "slug": "pricing", "name": "Pricing" }],
      "readMinutes": 4,
      "publishedAt": "2026-11-28T10:00:00Z",
      "updatedAt": "2026-11-28T11:00:00Z",
      "url": "https://www.biqbaq.com/blog/pricing-for-small-shops"
    }
  ],
  "meta": { "page": 1, "pageSize": 20, "total": 1, "totalPages": 1 }
}
```

- **Address:** `writerSlug` is made from the writer's name when their role first becomes active, and never changes, even if they rename their account or are suspended and restored.
- **Excluded:** drafts, scheduled and archived posts, posts by Super Admin or Co-admins, and the article itself: readers follow `url` to read it on Biqbaq.
- `404` (`WRITER_NOT_FOUND`) when no active Blog Writer has the address, including a suspended or removed one.
- **Output:** built from an explicit schema, from the `public_blog_writers` and `public_writer_posts` views.

## Trusted operations

Authenticated. Authorization is enforced on the server. Everything else goes via RLS reads and RPCs, listed in [workflows.md](workflows.md).

| Method and path | Purpose | Phase |
| --- | --- | --- |
| `GET /search/suggestions?q=` | **Public.** Live search box suggestions: public product and cargo car fields only, in `{ data: [...] }`. Rate limiting to be added with the backend | 3 |
| `GET /me` | Profile, active roles, permissions, seller memberships (display only) | 2 |
| `POST /admin/users/marketers` | Manually create a marketer | 8 |
| `POST /media/sign` | Authorize a Cloudinary upload for an entity the caller controls | 3 |
| `POST /media/complete` | Verify the upload and save metadata | 3 |
| `DELETE /media/{id}` | Remove from Cloudinary and the database | 3 |
| `POST /auth/email-hook` | **Supabase Auth only.** Sends account emails. Needs a valid signature made with `SEND_EMAIL_HOOK_SECRET` | 4 |
| `POST /internal/jobs/run` | **Scheduler only.** Sends one batch of waiting emails, with `Authorization: Bearer` and `JOBS_WORKER_SECRET`. Answers 503 until the secret is set | 4 |
| `POST /products/{id}/contact` | **Public.** Anonymous enquiry, sent via Resend with Reply-To | 4 |
| `POST /sellers/me/invitations` | Invite staff | 3 |
| `POST /payments/onboarding` | Start provider onboarding | 7 |
| `POST /checkout` | Server-side payment initialization | 7 |
| `POST /webhooks/payments/{provider}` | Signature-verified provider events | 7 |
| `POST /webhooks/verification/{provider}` | Signature-verified provider results | 10 |

### `POST /products/{id}/contact`

```json
{ "name": "Ada", "email": "ada@example.com", "subject": "Availability", "message": "Is this in stock?", "website": "" }
```

`website` is the hidden honeypot field. Responses: `202` when accepted for sending, `400`, `404` (product not public), `429`. Failures are reported to the visitor (§9.2), and never reveal the seller's address.
