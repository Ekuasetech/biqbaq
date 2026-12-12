// Turns a blog post into a short narrated script for a YouTube Short (PRD §11.5, Q-85). Free
// tools only (owner's choice): the narration is the post's own title, summary and opening
// sentences; nothing is written by AI. Shared by the website and the video worker.

export interface VideoPost {
  title: string;
  excerpt: string;
  body: string;
  slug: string;
  /** The editor's own points for the video, one per line (Q-85). Empty: summarised automatically. */
  summary?: string | null;
}

export interface Scene {
  /** What the voice says, and what is written on the board. */
  text: string;
  kind: "title" | "point" | "outro";
  /** A Lucide icon the hand draws for this point, matched by its words (owner, 2026-12-02). */
  icon?: string | null;
  /** The point's most important word, underlined in red. */
  keyword?: string | null;
}

/**
 * Words that call for a drawing, and the Lucide icon (ISC licence) the hand draws for them. The
 * first match in a point wins; a point with none keeps the post's photo instead.
 */
export const ICONS: [RegExp, string][] = [
  [/\b(grocer(y|ies)|food|basket)\b/i, "shopping-basket"],
  [/\b(cargo|ship(ping)?|deliver(y|ies)?|truck|send(ing)?)\b/i, "truck"],
  [/\b(prices?|pricing|costs?|cheap|discount)\b/i, "tag"],
  [/\b(money|pay(ment|s)?|cash|earn(ing|s)?|profit|fees?)\b/i, "banknote"],
  [/\b(shops?|stores?|sellers?|business(es)?)\b/i, "store"],
  [/\b(photos?|pictures?|images?|camera)\b/i, "camera"],
  [/\b(messages?|answer|reply|chat|questions?|ask)\b/i, "message-circle"],
  [/\b(phones?|mobile|call)\b/i, "smartphone"],
  [/\b(products?|goods|items?|packag(e|es|ing)|pack)\b/i, "package"],
  [/\b(customers?|buyers?|people|clients?|community)\b/i, "users"],
  [/\b(reviews?|ratings?|stars?)\b/i, "star"],
  [/\b(trust|safe(ty)?|verified|secure|protect)\b/i, "shield-check"],
  [/\b(rules?|customs|law|legal)\b/i, "scale"],
  [/\b(dates?|months?|weeks?|calendar|schedule)\b/i, "calendar"],
  [/\b(time|hours?|days?|quick(ly)?|fast)\b/i, "clock"],
  [/\b(buy(ing)?|orders?|cart|purchases?)\b/i, "shopping-cart"],
  [/\b(online|website|internet|web)\b/i, "globe"],
  [/\b(email|newsletter)\b/i, "mail"],
  [/\b(grow(th|ing)?|sales|more)\b/i, "trending-up"],
  [/\b(agree(ment)?|deal|partner(s|ship)?)\b/i, "handshake"],
  [/\b(travel|flights?|abroad|home)\b/i, "plane"],
  [/\b(learn(ing)?|tips?|ideas?|first steps?)\b/i, "lightbulb"],
  [/\b(nigeria|canada|cit(y|ies)|towns?|locations?|places?)\b/i, "map-pin"],
];

export function pickIcon(text: string): string | null {
  return ICONS.find(([pattern]) => pattern.test(text))?.[1] ?? null;
}

/** About 150 spoken words a minute: this keeps a Short under about 50 seconds. */
export const MAX_WORDS = 115;
const MAX_POINTS = 4;
const MAX_SENTENCE_WORDS = 30;

/** Plain speakable text: no links, markup, emoji or extra spaces. */
export function speakable(text: string): string {
  return text
    .replace(/https?:\/\/\S+/g, "")
    .replace(/[#*_`>~|[\]]/g, "")
    .replace(/[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]/gu, "")
    .replace(/\s+/g, " ")
    .trim();
}

const words = (text: string) => (text ? text.split(" ").length : 0);

/**
 * What the voice says for a line: the same words, with Biqbaq said the way the owner says it,
 * "Big bag" (2026-12-02). The board writes "BIQBAQ" (see `written`).
 */
export function spoken(text: string): string {
  return text.replace(/\bbiqbaq\b/gi, "Big bag");
}

/**
 * What the board writes for a line: Biqbaq always in capitals, BIQBAQ, so its Q's cannot be read
 * as g's (owner's request, 2026-12-02). The web address at the end stays www.biqbaq.com.
 */
export function written(text: string): string {
  return text.replace(/\bbiqbaq\b/gi, "BIQBAQ");
}

/** Sentences of a reasonable length, in order. */
export function sentences(text: string): string[] {
  return speakable(text)
    .split(/(?<=[.!?])\s+(?=[A-Z0-9"“])/)
    .map((sentence) => sentence.trim())
    .filter((sentence) => words(sentence) >= 4 && words(sentence) <= MAX_SENTENCE_WORDS);
}

// Common English words that say little about what a post is about.
const STOP_WORDS = new Set(
  ("a an and are as at be been but by can could do does for from had has have how i if in into is it its just more most " +
    "my not of on or our so some such than that the their them then there these they this to too up us was we were what " +
    "when where which who will with would you your about also any each many may much one other over very").split(" "),
);
const contentWords = (text: string) =>
  speakable(text).toLowerCase().replace(/[^a-z0-9' ]/g, " ").split(" ").filter((word) => word.length > 2 && !STOP_WORDS.has(word));

/**
 * The article's most important sentences, free and without AI (owner's choice, Q-85): each
 * sentence is scored by how often its words appear across the post (title words count double),
 * the summary's first sentence is always kept, and the chosen ones stay in reading order.
 */
export function summarise(post: VideoPost, budgetWords: number): string[] {
  const frequency = postWeights(post);
  const seen = new Set<string>();
  const candidates = [...sentences(post.excerpt), ...sentences(post.body)]
    .filter((sentence) => {
      const key = sentence.toLowerCase();
      if (seen.has(key)) return false;
      seen.add(key);
      return true;
    })
    .map((sentence, order) => {
      const own = contentWords(sentence);
      const score = own.reduce((sum, word) => sum + (frequency.get(word) ?? 0), 0) / Math.sqrt(Math.max(words(sentence), 1));
      return { sentence, order, score };
    });
  const chosen: typeof candidates = [];
  let total = 0;
  const first = sentences(post.excerpt)[0];
  for (const candidate of [...candidates].sort((a, b) => Number(b.sentence === first) - Number(a.sentence === first) || b.score - a.score)) {
    if (chosen.length >= MAX_POINTS) break;
    if (total + words(candidate.sentence) > budgetWords) continue;
    chosen.push(candidate);
    total += words(candidate.sentence);
  }
  return chosen.sort((a, b) => a.order - b.order).map((candidate) => candidate.sentence);
}

/** The editor's own points: up to 4 lines, as written, within the length a Short allows. */
export function ownPoints(summary: string | null | undefined, budgetWords: number): string[] {
  const points: string[] = [];
  let total = 0;
  for (const line of (summary ?? "").split("\n").map(speakable).filter(Boolean)) {
    if (points.length >= MAX_POINTS || total + words(line) > budgetWords) break;
    points.push(line);
    total += words(line);
  }
  return points;
}

/**
 * Title, then the post's video summary (the editor's points, or the article's most important
 * sentences), then a pointer to the full post.
 */
export function buildScript(post: VideoPost): Scene[] {
  const title = speakable(post.title);
  const budget = MAX_WORDS - words(title);
  const own = ownPoints(post.summary, budget);
  const points = own.length > 0 ? own : summarise(post, budget);
  const weight = postWeights(post);
  return [
    { text: title, kind: "title" },
    ...points.map((text) => ({ text, kind: "point" as const, icon: pickIcon(text), keyword: keyWord(text, weight) })),
    { text: "Read the full post on BIQBAQ.", kind: "outro" },
  ];
}

/** How often each meaningful word appears across the post, title words counting double. */
export function postWeights(post: VideoPost): Map<string, number> {
  const weight = new Map<string, number>();
  for (const word of [...contentWords(post.title), ...contentWords(post.title), ...contentWords(post.excerpt), ...contentWords(post.body)]) {
    weight.set(word, (weight.get(word) ?? 0) + 1);
  }
  return weight;
}

/** The point's most important word, as written in it: the one the post uses most (then the longest). */
export function keyWord(text: string, weight: Map<string, number>): string | null {
  const candidates = speakable(text).split(" ").map((word) => word.replace(/^[^A-Za-z0-9]+|[^A-Za-z0-9]+$/g, ""));
  let best: string | null = null;
  let bestScore = 0;
  for (const word of candidates) {
    const key = word.toLowerCase();
    if (key.length < 4 || STOP_WORDS.has(key)) continue;
    const score = (weight.get(key) ?? 0) * 100 + key.length;
    if (score > bestScore) {
      best = word;
      bestScore = score;
    }
  }
  return best;
}

/**
 * The web address the outro writes under "Read the full post on BIQBAQ." (owner's request,
 * 2026-12-02); the post's full link is in the video's description.
 */
export const outroCaption = () => "www.biqbaq.com";

/** Breaks text into lines of at most `width` characters, for the board. */
export function wrap(text: string, width: number): string[] {
  const lines: string[] = [];
  let line = "";
  for (const word of text.split(" ")) {
    if (line && (line + " " + word).length > width) {
      lines.push(line);
      line = word;
    } else {
      line = line ? `${line} ${word}` : word;
    }
  }
  if (line) lines.push(line);
  return lines;
}

/** YouTube's title (at most 100 characters) and description, with the post's link and any music credit. */
/**
 * The caption a writer pastes when sharing their post's video (Q-86): the title and the post's
 * link. Copied for them when they tap Share.
 */
export function shareCaption(post: { title: string; slug: string }, siteUrl: string): string {
  const link = `${siteUrl.replace(/\/$/, "")}/blog/${encodeURIComponent(post.slug)}`;
  return `${speakable(post.title)}\n\nRead the full post on Biqbaq: ${link}`;
}

export function youtubeText(post: VideoPost, siteUrl: string, musicCredit?: string | null) {
  const title = speakable(post.title).slice(0, 100);
  const link = `${siteUrl.replace(/\/$/, "")}/blog/${encodeURIComponent(post.slug)}`;
  const description = [speakable(post.excerpt), `Read the full post: ${link}`, musicCredit ? `Music: ${musicCredit}` : null]
    .filter(Boolean)
    .join("\n\n")
    .slice(0, 4900);
  return { title, description };
}
