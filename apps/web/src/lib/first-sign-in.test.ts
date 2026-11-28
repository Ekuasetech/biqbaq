import type { SupabaseClient } from "@supabase/supabase-js";
import { describe, expect, it, vi } from "vitest";
import { firstSignInDestination, isHomePath } from "./first-sign-in";

const client = (result: { data: unknown; error: unknown }) => {
  const rpc = vi.fn().mockResolvedValue(result);
  return { supabase: { rpc } as unknown as SupabaseClient, rpc };
};

describe("firstSignInDestination", () => {
  it("sends a first sign-in that was going home to Apply for a role, in its language", async () => {
    expect(await firstSignInDestination(client({ data: true, error: null }).supabase, "/")).toBe("/account?welcome=1");
    expect(await firstSignInDestination(client({ data: true, error: null }).supabase, "/fr")).toBe("/fr/account?welcome=1");
  });
  it("keeps the usual destination after the first time, or on any failure", async () => {
    expect(await firstSignInDestination(client({ data: false, error: null }).supabase, "/")).toBe("/");
    expect(await firstSignInDestination(client({ data: null, error: { code: "x" } }).supabase, "/fr")).toBe("/fr");
  });
  it("never overrides somewhere the person was going, and does not use up the first time", async () => {
    const { supabase, rpc } = client({ data: true, error: null });
    expect(await firstSignInDestination(supabase, "/products/ankara-bag")).toBe("/products/ankara-bag");
    expect(await firstSignInDestination(supabase, "/reset-password")).toBe("/reset-password");
    expect(rpc).not.toHaveBeenCalled();
  });
  it("knows the home page in both languages", () => {
    expect(["/", "/fr", "/fr/"].every(isHomePath)).toBe(true);
    expect(isHomePath("/fr/products")).toBe(false);
  });
});
