import { describe, expect, it } from "vitest";
import { isPdf, MAX_RESUME_BYTES, resumeFileProblem } from "./resume";

describe("isPdf", () => {
  it("recognises a PDF by its first bytes", () => {
    expect(isPdf(new TextEncoder().encode("%PDF-1.7\n"))).toBe(true);
  });
  it("refuses anything else, even when renamed", () => {
    expect(isPdf(new TextEncoder().encode("<html>"))).toBe(false);
    expect(isPdf(new Uint8Array([0x25, 0x50]))).toBe(false);
  });
});

describe("resumeFileProblem", () => {
  it("accepts a PDF up to 2 MB", () => {
    expect(resumeFileProblem({ size: MAX_RESUME_BYTES, type: "application/pdf", name: "cv.pdf" })).toBeNull();
  });
  it("refuses other types and sizes", () => {
    expect(resumeFileProblem({ size: 10, type: "image/png", name: "cv.png" })).toBe("type");
    expect(resumeFileProblem({ size: MAX_RESUME_BYTES + 1, type: "application/pdf", name: "cv.pdf" })).toBe("size");
    expect(resumeFileProblem({ size: 0, type: "application/pdf", name: "cv.pdf" })).toBe("size");
  });
});
