import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const env = { TWILIO_ACCOUNT_SID: "AC123", TWILIO_AUTH_TOKEN: "secret-token", TWILIO_VERIFY_SERVICE_SID: "VA456", CONTACT_HASH_SECRET: "hash-secret" };

describe("Twilio Verify", () => {
  beforeEach(() => {
    vi.resetModules();
    Object.assign(process.env, env);
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    for (const key of Object.keys(env)) delete process.env[key];
  });

  it("is off until every key is set", async () => {
    delete process.env.TWILIO_VERIFY_SERVICE_SID;
    const { phoneConfigured } = await import("./server");
    expect(phoneConfigured()).toBe(false);
  });

  it("sends a code by WhatsApp to Twilio's Verify service, with the keys only in the request", async () => {
    const fetchMock = vi.fn().mockResolvedValue(new Response(JSON.stringify({ status: "pending" }), { status: 201 }));
    vi.stubGlobal("fetch", fetchMock);
    const { sendCode } = await import("./server");
    expect(await sendCode("+14165550100", "whatsapp")).toBe(true);
    const [url, init] = fetchMock.mock.calls[0] as [string, RequestInit];
    expect(url).toBe("https://verify.twilio.com/v2/Services/VA456/Verifications");
    expect(String(init.body)).toBe("To=%2B14165550100&Channel=whatsapp");
    expect((init.headers as Record<string, string>).Authorization).toBe(`Basic ${Buffer.from("AC123:secret-token").toString("base64")}`);
  });

  it("approves only when Twilio says approved", async () => {
    vi.stubGlobal("fetch", vi.fn()
      .mockResolvedValueOnce(new Response(JSON.stringify({ status: "approved" }), { status: 200 }))
      .mockResolvedValueOnce(new Response(JSON.stringify({ status: "pending" }), { status: 200 }))
      .mockResolvedValueOnce(new Response(JSON.stringify({ code: 20404 }), { status: 404 })));
    const { checkCode } = await import("./server");
    expect(await checkCode("+14165550100", "123456")).toBe(true);
    expect(await checkCode("+14165550100", "000000")).toBe(false);
    expect(await checkCode("+14165550100", "123456")).toBe(false);
  });

  it("test mode sends nothing, accepts only 123456, and can never run on Render or the live address", async () => {
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    for (const key of Object.keys(env)) delete process.env[key];
    process.env.PHONE_TEST_MODE = "true";
    try {
      const phone = await import("./server");
      expect(phone.phoneTestMode()).toBe(true);
      expect(phone.phoneConfigured()).toBe(true);
      expect(await phone.sendCode("+14165550100", "whatsapp")).toBe(true);
      expect(await phone.checkCode("+14165550100", "123456")).toBe(true);
      expect(await phone.checkCode("+14165550100", "654321")).toBe(false);
      expect(fetchMock).not.toHaveBeenCalled();
      process.env.RENDER = "true";
      expect(phone.phoneTestMode()).toBe(false);
      delete process.env.RENDER;
      process.env.NEXT_PUBLIC_SITE_URL = "https://www.biqbaq.com";
      expect(phone.phoneTestMode()).toBe(false);
      expect(phone.phoneConfigured()).toBe(false);
    } finally {
      delete process.env.PHONE_TEST_MODE;
      delete process.env.RENDER;
      delete process.env.NEXT_PUBLIC_SITE_URL;
    }
  });

  it("hashes the same phone the same way, without containing it", async () => {
    const { phoneHash } = await import("./server");
    expect(phoneHash("+14165550100")).toBe(phoneHash("+14165550100"));
    expect(phoneHash("+14165550100")).not.toBe(phoneHash("+14165550101"));
    expect(phoneHash("+14165550100")).not.toContain("4165550100");
  });
});
