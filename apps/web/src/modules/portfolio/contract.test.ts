import { describe, expect, it } from "vitest";
import { emptyPortfolio, portfolioErrorKey, portfolioSchema, toApiPortfolio, toInput, type PublicPortfolioRow } from "./contract";

const row = (extra: Partial<PublicPortfolioRow> = {}): PublicPortfolioRow => ({
  slug: "ada-student",
  name: "Ada Student",
  headline: "Computer science student",
  about: "",
  school: "York University",
  program: "BSc",
  city: "Toronto",
  province: "ON",
  email: null,
  phone: null,
  links: [{ url: "https://github.com/ada", label: "GitHub" }],
  education: [],
  experience: [],
  projects: [],
  certificates: [],
  skills: ["SQL"],
  published_at: "2026-12-12T00:00:00Z",
  updated_at: "2026-12-12T00:00:00Z",
  ...extra,
});

describe("portfolioSchema", () => {
  it("tidies lists and skills", () => {
    const result = portfolioSchema.parse({
      ...emptyPortfolio(),
      skills: [" SQL", "SQL", "", "Go "],
      projects: [{ name: " Site ", url: "", details: "" }],
    });
    expect(result.skills).toEqual(["SQL", "Go"]);
    expect(result.projects).toEqual([{ name: "Site" }]);
  });

  it("refuses addresses that are not https", () => {
    const result = portfolioSchema.safeParse({ ...emptyPortfolio(), links: [{ url: "http://example.com", label: "" }] });
    expect(result.success).toBe(false);
  });

  it("needs each item's first field", () => {
    expect(portfolioSchema.safeParse({ ...emptyPortfolio(), education: [{ school: "", program: "BSc" }] }).success).toBe(false);
  });

  it("needs a phone number to show one", () => {
    const result = portfolioSchema.safeParse({ ...emptyPortfolio(), show_phone: true });
    expect(result.success).toBe(false);
    expect(result.error?.issues[0]?.path).toEqual(["phone"]);
  });

  it("limits how many items a list holds", () => {
    const links = Array.from({ length: 9 }, (_, index) => ({ url: `https://example.com/${index}`, label: "" }));
    expect(portfolioSchema.safeParse({ ...emptyPortfolio(), links }).success).toBe(false);
  });
});

describe("toInput", () => {
  it("drops fields that do not belong to a list", () => {
    const input = toInput({
      ...emptyPortfolio(),
      slug: "ada",
      province: null,
      phone: null,
      published: false,
      published_at: null,
      hidden_at: null,
      hidden_reason: null,
      updated_at: "",
      links: [{ url: "https://a.ca", label: "A", secret: "x" } as Record<string, string>],
    });
    expect(input.links).toEqual([{ url: "https://a.ca", label: "A" }]);
    expect(input.province).toBe("");
  });
});

describe("toApiPortfolio", () => {
  it("builds only the public fields", () => {
    const api = toApiPortfolio(row({ education: [{ school: "York", extra: "x" }] } as Partial<PublicPortfolioRow>), "https://www.biqbaq.com/");
    expect(api.url).toBe("https://www.biqbaq.com/portfolio/ada-student");
    expect(api.education).toEqual([{ school: "York", program: "", start: "", end: "", details: "" }]);
    expect(api.contact).toEqual({ email: null, phone: null });
    expect(api.location).toEqual({ city: "Toronto", province: "ON", country: "CA" });
    expect(api.resume).toBeNull();
    expect(toApiPortfolio(row({ resume: true }), "https://x").resume).toEqual({ url: "https://x/api/v1/portfolios/ada-student/resume" });
  });

  it("leaves out links that are not https", () => {
    const api = toApiPortfolio(row({ links: [{ url: "javascript:alert(1)", label: "x" }], projects: [{ name: "P", url: "http://a" }] }), "https://x");
    expect(api.links).toEqual([]);
    expect(api.projects[0]?.url).toBeNull();
  });
});

describe("portfolioErrorKey", () => {
  it("names the database's reasons", () => {
    expect(portfolioErrorKey({ code: "23514", message: "HEADLINE_REQUIRED" })).toBe("HEADLINE_REQUIRED");
    expect(portfolioErrorKey({ code: "23514", message: "new row violates check constraint" })).toBe("INVALID_PORTFOLIO");
    expect(portfolioErrorKey({ code: "XX000", message: "" })).toBe("GENERIC");
  });
});
