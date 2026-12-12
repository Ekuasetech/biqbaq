import { describe, expect, it } from "vitest";
import { buildScript, keyWord, spoken, MAX_WORDS, outroCaption, pickIcon, postWeights, sentences, speakable, shareCaption, summarise, wrap, written, youtubeText } from "./script";
import { decryptToken, encryptToken } from "./token";
import { consentUrl } from "./youtube";

const post = {
  title: "How to price groceries 🛒 for Canada",
  excerpt: "Pricing is the first thing buyers notice. Get it right and they come back.",
  body: "Start with your real costs, including delivery. Then look at what similar shops charge nearby. See https://example.com for help. Round prices so they are easy to remember. Review your prices every month as costs change. A final tip that will not fit because the script is already long enough by now.",
  slug: "how-to-price-groceries",
};

describe("buildScript", () => {
  it("starts with the title, narrates the summary and opening sentences, and ends with the link", () => {
    const scenes = buildScript(post);
    expect(scenes[0]).toEqual({ text: "How to price groceries for Canada", kind: "title" });
    expect(scenes[1].text).toBe("Pricing is the first thing buyers notice.");
    expect(scenes.at(-1)).toEqual({ text: "Read the full post on BIQBAQ.", kind: "outro" });
    expect(scenes.filter((scene) => scene.kind === "point").length).toBeLessThanOrEqual(4);
  });
  it("stays short enough for a Short, and never speaks links or emoji", () => {
    const scenes = buildScript({ ...post, body: post.body.repeat(10) });
    const total = scenes.filter((scene) => scene.kind !== "outro").reduce((sum, scene) => sum + scene.text.split(" ").length, 0);
    expect(total).toBeLessThanOrEqual(MAX_WORDS);
    expect(scenes.map((scene) => scene.text).join(" ")).not.toMatch(/https?:|🛒/);
  });
  it("uses the editor's own points when there are some, at most 4", () => {
    const scenes = buildScript({ ...post, summary: "Know your costs\n\nCheck nearby prices\nRound your prices\nReview monthly\nA fifth point" });
    expect(scenes.filter((scene) => scene.kind === "point").map((scene) => scene.text)).toEqual(["Know your costs", "Check nearby prices", "Round your prices", "Review monthly"]);
  });
  it("otherwise picks the article's most important sentences, from anywhere in it, in reading order", () => {
    const long = {
      ...post,
      title: "Pricing groceries in Canada",
      excerpt: "Pricing groceries well keeps buyers coming back.",
      body: "We opened our shop in a small town last spring. Pricing groceries starts with knowing what each item costs you. The weather was lovely that week and we painted the walls. Compare grocery prices with other shops in Canada before you decide. Our cat likes sleeping by the window in the afternoon. Review your grocery pricing every month as costs change in Canada.",
    };
    const points = summarise(long, 100);
    expect(points[0]).toBe("Pricing groceries well keeps buyers coming back.");
    expect(points).toContain("Compare grocery prices with other shops in Canada before you decide.");
    expect(points).not.toContain("Our cat likes sleeping by the window in the afternoon.");
    const all = [long.excerpt, ...long.body.split(/(?<=\.)\s/)];
    expect(points.map((p: string) => all.indexOf(p))).toEqual([...points.map((p: string) => all.indexOf(p))].sort((a, b) => a - b));
  });
  it("matches each point to a drawing, and finds its most important word", () => {
    expect(pickIcon("Compare grocery prices nearby")).toBe("shopping-basket");
    expect(pickIcon("Ask the dealer about shipping dates")).toBe("truck");
    expect(pickIcon("Round your prices so they are easy to remember")).toBe("tag");
    expect(pickIcon("Smile and be kind")).toBeNull();
    const weight = postWeights({ ...post, title: "Pricing groceries", body: "Prices matter. Prices change." });
    expect(keyWord("Check prices every month", weight)).toBe("prices");
    expect(keyWord("a an to", weight)).toBeNull();
    const scenes = buildScript({ ...post, summary: "Check prices every month" });
    expect(scenes[1]).toMatchObject({ icon: "tag", kind: "point" });
  });
  it("says Biqbaq as Big bag, without changing what is written", () => {
    expect(spoken("Read the full post on BIQBAQ.")).toBe("Read the full post on Big bag.");
    expect(spoken("Why BIQBAQ works for sellers")).toBe("Why Big bag works for sellers");
    expect(buildScript(post).at(-1)?.text).toBe("Read the full post on BIQBAQ.");
  });
  it("writes Biqbaq in capitals on the board, wherever it appears", () => {
    expect(written("Sell on Biqbaq or biqbaq today")).toBe("Sell on BIQBAQ or BIQBAQ today");
    expect(written("Neighbourhood bags")).toBe("Neighbourhood bags");
  });
  it("skips sentences too short or too long to read aloud well", () => {
    expect(sentences("Yes. This one is a fine sentence to read. Ok.")).toEqual(["This one is a fine sentence to read."]);
    expect(speakable("**Bold** and `code`  here")).toBe("Bold and code here");
  });
});

describe("board and YouTube text", () => {
  it("gives the writer a caption with the title and the post's link", () => {
    expect(shareCaption({ title: "How to **price** groceries", slug: "price-groceries" }, "https://www.biqbaq.com/")).toBe(
      "How to price groceries\n\nRead the full post on Biqbaq: https://www.biqbaq.com/blog/price-groceries",
    );
  });
  it("wraps lines for the board", () => {
    expect(wrap("Round prices so they are easy to remember", 16)).toEqual(["Round prices so", "they are easy to", "remember"]);
    expect(outroCaption()).toBe("www.biqbaq.com");
  });
  it("gives YouTube a title of at most 100 characters and a description with the link and credit", () => {
    const text = youtubeText({ ...post, title: "x".repeat(150) }, "https://www.biqbaq.com/", "Calm Track by Artist");
    expect(text.title.length).toBe(100);
    expect(text.description).toContain("Read the full post: https://www.biqbaq.com/blog/how-to-price-groceries");
    expect(text.description).toContain("Music: Calm Track by Artist");
  });
});

describe("the channel's token", () => {
  const key = Buffer.alloc(32, 7).toString("base64");
  it("round-trips, and is not readable without the key", () => {
    const stored = encryptToken("1//refresh-token", key);
    expect(stored).not.toContain("refresh-token");
    expect(decryptToken(stored, key)).toBe("1//refresh-token");
    expect(() => decryptToken(stored, Buffer.alloc(32, 8).toString("base64"))).toThrow();
    expect(() => encryptToken("x", Buffer.alloc(16).toString("base64"))).toThrow();
  });
  it("asks Google only for upload permission, offline", () => {
    const url = new URL(consentUrl({ clientId: "id", clientSecret: "s" }, "https://www.biqbaq.com/api/v1/youtube/callback", "st"));
    expect(url.searchParams.get("scope")).toBe("https://www.googleapis.com/auth/youtube.upload");
    expect(url.searchParams.get("access_type")).toBe("offline");
    expect(url.searchParams.get("state")).toBe("st");
  });
});
