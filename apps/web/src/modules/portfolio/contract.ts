import { z } from "zod";

// Portfolios (Q-87): any member can describe their studies and work, and publish it as a
// developer link and a simple Biqbaq page. The database enforces every limit here again; these
// only give the member a clear message before saving.

export const PORTFOLIO_CACHE_TAG = "portfolios";

export const PROVINCES = ["AB", "BC", "MB", "NB", "NL", "NS", "NT", "NU", "ON", "PE", "QC", "SK", "YT"] as const;
export type Province = (typeof PROVINCES)[number];

/** Each list, its fields (the first is required) and how many items it may hold. */
export const LISTS = {
  links: { max: 8, fields: ["url", "label"] },
  education: { max: 10, fields: ["school", "program", "start", "end", "details"] },
  experience: { max: 15, fields: ["title", "organisation", "start", "end", "details"] },
  projects: { max: 15, fields: ["name", "url", "details"] },
  certificates: { max: 15, fields: ["name", "issuer", "year", "url"] },
} as const;
export type ListName = keyof typeof LISTS;
export const LIST_NAMES = Object.keys(LISTS) as ListName[];
export type PortfolioItem = Record<string, string>;

export const MAX_SKILLS = 40;
export const MAX_DETAILS = 1000;
export const MAX_FIELD = 200;

export const portfolioSlugSchema = z.string().regex(/^[a-z0-9-]{1,120}$/);

/** Web addresses must be https, with no spaces or angle brackets. */
export const isHttpsUrl = (value: string) => value.length <= MAX_FIELD && /^https:\/\/[^\s<>"]+$/.test(value);

const itemSchema = (fields: readonly string[]) =>
  z
    .record(z.string(), z.string())
    .transform((item) => Object.fromEntries(fields.map((field) => [field, (item[field] ?? "").trim()]).filter(([, value]) => value !== "")))
    .refine((item) => Boolean(item[fields[0]]), { message: "required" })
    .refine((item) => Object.entries(item).every(([field, value]) => String(value).length <= (field === "details" ? MAX_DETAILS : MAX_FIELD)), {
      message: "tooLong",
    })
    .refine((item) => !item.url || isHttpsUrl(item.url), { message: "https" });

const listSchema = (name: ListName) => z.array(itemSchema(LISTS[name].fields)).max(LISTS[name].max, { message: "tooMany" });

export const portfolioSchema = z
  .object({
    headline: z.string().trim().max(120),
    about: z.string().trim().max(2000),
    school: z.string().trim().max(120),
    program: z.string().trim().max(120),
    city: z.string().trim().max(80),
    province: z.enum(PROVINCES).or(z.literal("")),
    phone: z
      .string()
      .trim()
      .refine((value) => value === "" || /^\+?[0-9 ()-]{7,20}$/.test(value), { message: "phone" }),
    show_email: z.boolean(),
    show_phone: z.boolean(),
    links: listSchema("links"),
    education: listSchema("education"),
    experience: listSchema("experience"),
    projects: listSchema("projects"),
    certificates: listSchema("certificates"),
    skills: z
      .array(z.string().trim())
      .transform((skills) => [...new Set(skills.filter(Boolean))])
      .refine((skills) => skills.length <= MAX_SKILLS, { message: "tooMany" })
      .refine((skills) => skills.every((skill) => skill.length <= 40), { message: "tooLong" }),
  })
  .refine((data) => !data.show_phone || data.phone !== "", { message: "phoneRequired", path: ["phone"] });

export type PortfolioInput = z.input<typeof portfolioSchema>;

/** What my_portfolio() returns for the editor. */
export interface MyPortfolio {
  enabled: boolean;
  name: string | null;
  email: string | null;
  portfolio:
    | (Omit<PortfolioInput, "province" | "phone"> & {
        slug: string;
        province: Province | null;
        phone: string | null;
        published: boolean;
        published_at: string | null;
        hidden_at: string | null;
        hidden_reason: string | null;
        updated_at: string;
        resume_path?: string | null;
        resume_public?: boolean;
        resume_updated_at?: string | null;
      })
    | null;
}

export const emptyPortfolio = (): PortfolioInput => ({
  headline: "",
  about: "",
  school: "",
  program: "",
  city: "",
  province: "",
  phone: "",
  show_email: false,
  show_phone: false,
  links: [],
  education: [],
  experience: [],
  projects: [],
  certificates: [],
  skills: [],
});

/** The saved portfolio in the editor's form. */
export function toInput(saved: MyPortfolio["portfolio"]): PortfolioInput {
  if (!saved) return emptyPortfolio();
  const input = emptyPortfolio();
  return {
    ...input,
    headline: saved.headline ?? "",
    about: saved.about ?? "",
    school: saved.school ?? "",
    program: saved.program ?? "",
    city: saved.city ?? "",
    province: saved.province ?? "",
    phone: saved.phone ?? "",
    show_email: Boolean(saved.show_email),
    show_phone: Boolean(saved.show_phone),
    ...Object.fromEntries(LIST_NAMES.map((name) => [name, cleanItems(saved[name], name)])),
    skills: Array.isArray(saved.skills) ? saved.skills.filter((skill): skill is string => typeof skill === "string") : [],
  };
}

/** Only the list's own fields, as text. Anything else stored there is dropped. */
export function cleanItems(value: unknown, name: ListName): PortfolioItem[] {
  if (!Array.isArray(value)) return [];
  const fields = LISTS[name].fields as readonly string[];
  return value
    .filter((item): item is Record<string, unknown> => typeof item === "object" && item !== null && !Array.isArray(item))
    .map((item) => Object.fromEntries(fields.map((field) => [field, typeof item[field] === "string" ? (item[field] as string) : ""])))
    .filter((item) => item[fields[0]] !== "");
}

/** The database's error, as a message key under portfolio.errors. */
export function portfolioErrorKey(error: { code?: string; message?: string } | null | undefined): string {
  const message = error?.message ?? "";
  for (const known of ["PORTFOLIO_OFF", "NAME_REQUIRED", "HEADLINE_REQUIRED", "PORTFOLIO_NOT_FOUND", "REASON_REQUIRED", "RESUME_FIRST", "RESUME_NOT_FOUND", "NOT_PDF", "RATE_LIMITED"]) {
    if (message.includes(known)) return known;
  }
  if (error?.code === "23514" || error?.code === "22023") return "INVALID_PORTFOLIO";
  return "GENERIC";
}

// --- The developer link ---------------------------------------------------------------------

export interface PublicPortfolioRow {
  slug: string;
  name: string;
  headline: string;
  about: string;
  school: string;
  program: string;
  city: string;
  province: string | null;
  email: string | null;
  phone: string | null;
  links: unknown;
  education: unknown;
  experience: unknown;
  projects: unknown;
  certificates: unknown;
  skills: unknown;
  published_at: string | null;
  updated_at: string;
  /** Whether a public resume exists. Where it is stored is never public. */
  resume?: boolean | null;
}

export interface ApiPortfolio {
  slug: string;
  name: string;
  headline: string;
  about: string;
  school: string;
  program: string;
  location: { city: string; province: string | null; country: "CA" };
  contact: { email: string | null; phone: string | null };
  links: { url: string; label: string }[];
  education: { school: string; program: string; start: string; end: string; details: string }[];
  experience: { title: string; organisation: string; start: string; end: string; details: string }[];
  projects: { name: string; url: string | null; details: string }[];
  certificates: { name: string; issuer: string; year: string; url: string | null }[];
  skills: string[];
  /** Only while the member has made their resume public. */
  resume: { url: string } | null;
  publishedAt: string | null;
  updatedAt: string;
  /** The member's page on Biqbaq. */
  url: string;
}

/** The page a portfolio has on Biqbaq. */
export const portfolioPageUrl = (siteUrl: string, slug: string) => `${siteUrl.replace(/\/$/, "")}/portfolio/${encodeURIComponent(slug)}`;

/** The developer link a member gives whoever builds their website. */
export const portfolioApiUrl = (siteUrl: string, slug: string) => `${siteUrl.replace(/\/$/, "")}/api/v1/portfolios/${encodeURIComponent(slug)}`;

const text = (item: PortfolioItem, field: string) => item[field] ?? "";
const url = (item: PortfolioItem) => (item.url && isHttpsUrl(item.url) ? item.url : null);

/** Built field by field, so nothing new in the database can leak out by accident. */
export function toApiPortfolio(row: PublicPortfolioRow, siteUrl: string): ApiPortfolio {
  return {
    slug: row.slug,
    name: row.name,
    headline: row.headline,
    about: row.about,
    school: row.school,
    program: row.program,
    location: { city: row.city, province: row.province, country: "CA" },
    contact: { email: row.email, phone: row.phone },
    links: cleanItems(row.links, "links")
      .filter((item) => isHttpsUrl(item.url))
      .map((item) => ({ url: item.url, label: text(item, "label") })),
    education: cleanItems(row.education, "education").map((item) => ({
      school: item.school,
      program: text(item, "program"),
      start: text(item, "start"),
      end: text(item, "end"),
      details: text(item, "details"),
    })),
    experience: cleanItems(row.experience, "experience").map((item) => ({
      title: item.title,
      organisation: text(item, "organisation"),
      start: text(item, "start"),
      end: text(item, "end"),
      details: text(item, "details"),
    })),
    projects: cleanItems(row.projects, "projects").map((item) => ({ name: item.name, url: url(item), details: text(item, "details") })),
    certificates: cleanItems(row.certificates, "certificates").map((item) => ({
      name: item.name,
      issuer: text(item, "issuer"),
      year: text(item, "year"),
      url: url(item),
    })),
    skills: Array.isArray(row.skills) ? row.skills.filter((skill): skill is string => typeof skill === "string") : [],
    resume: row.resume ? { url: `${portfolioApiUrl(siteUrl, row.slug)}/resume` } : null,
    publishedAt: row.published_at,
    updatedAt: row.updated_at,
    url: portfolioPageUrl(siteUrl, row.slug),
  };
}
