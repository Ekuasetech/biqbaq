import { describe, expect, it } from "vitest";
import en from "../../../messages/en.json";
import { blogAiErrorKey, bulkTopicsProblem, canRetry, parseKeywords, parseTopicLines, reasonKey, RUN_REASONS, topicFormProblem } from ".";

describe("topic form", () => {
  const form = { topic: "Winter tires", angle: "", keywords: "", category: null, priority: 0 };
  it("accepts a plain topic", () => expect(topicFormProblem(form)).toBeNull());
  it("checks length, keywords and priority", () => {
    expect(topicFormProblem({ ...form, topic: "Hi" })).toBe("topicLength");
    expect(topicFormProblem({ ...form, keywords: Array.from({ length: 11 }, (_, i) => `k${i}`).join(",") })).toBe("keywords");
    expect(topicFormProblem({ ...form, priority: 101 })).toBe("priority");
    expect(topicFormProblem({ ...form, priority: Number.NaN })).toBe("priority");
  });
  it("drops repeated keywords", () => expect(parseKeywords("Tires, tires , snow,,")).toEqual(["Tires", "snow"]));
});

describe("runs", () => {
  it("can retry a stopped run, or a draft that stopped before the end", () => {
    expect(canRetry({ status: "failed", stage: "text" })).toBe(true);
    expect(canRetry({ status: "draft", stage: "image" })).toBe(true);
    expect(canRetry({ status: "draft", stage: "done" })).toBe(false);
    expect(canRetry({ status: "published", stage: "done" })).toBe(false);
  });

  it("explains every known reason, and anything else as a general problem", () => {
    for (const reason of RUN_REASONS) expect(en.blogAiAdmin.reasons).toHaveProperty(reason);
    expect(reasonKey("PROVIDER_REFUSED_400")).toBe("OTHER");
  });

  it("maps database refusals to messages", () => {
    expect(blogAiErrorKey({ message: "RUN_IN_PROGRESS" })).toBe("RUN_IN_PROGRESS");
    expect(blogAiErrorKey({ code: "42501", message: "whatever" })).toBe("NOT_AUTHORIZED");
    expect(blogAiErrorKey({ message: "some detail" })).toBe("GENERIC");
    expect(en.blogAiAdmin.errors).toHaveProperty("GENERIC");
  });
});

describe("pasting many topics", () => {
  it("takes one topic per line, dropping blank lines and spaces", () => {
    expect(parseTopicLines("  Winter tires \r\n\n\nShipping a car to Lagos\n   \n")).toEqual(["Winter tires", "Shipping a car to Lagos"]);
  });

  it("refuses an empty paste or more than 100 topics", () => {
    expect(bulkTopicsProblem([])).toEqual({ key: "noTopics" });
    expect(bulkTopicsProblem(Array.from({ length: 101 }, (_, i) => `Topic ${i}`))).toEqual({ key: "tooManyTopics" });
    expect(bulkTopicsProblem(Array.from({ length: 100 }, (_, i) => `Topic ${i}`))).toBeNull();
  });

  it("names the lines that are too short or too long", () => {
    expect(bulkTopicsProblem(["Fine topic", "ab", "Another", "x".repeat(201)])).toEqual({ key: "badLines", lines: [2, 4] });
  });
});
