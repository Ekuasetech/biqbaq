import { describe, expect, it } from "vitest";
import { canadianPhone, isCode, lastFour } from "./rules";

describe("canadianPhone", () => {
  it("accepts the usual ways a Canadian number is typed", () => {
    for (const typed of ["(416) 555-0100", "416-555-0100", "4165550100", "+1 416 555 0100", "1-416-555-0100", "416.555.0100"]) {
      expect(canadianPhone(typed)).toBe("+14165550100");
    }
  });
  it("refuses numbers that are not Canadian or not real", () => {
    for (const typed of ["+234 803 123 4567", "555-0100", "016-555-0100", "416-155-0100", "41655501000", "call me", ""]) {
      expect(canadianPhone(typed)).toBeNull();
    }
  });
  it("keeps only the last 4 digits for display, and checks codes", () => {
    expect(lastFour("+14165550100")).toBe("0100");
    expect(isCode("123456")).toBe(true);
    expect(isCode("12a456")).toBe(false);
    expect(isCode("12")).toBe(false);
  });
});
