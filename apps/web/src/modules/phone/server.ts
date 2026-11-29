import "server-only";
import { createHmac } from "node:crypto";
import type { PhoneChannel } from "./rules";

// Twilio Verify, called only from the server: the keys never reach the browser. Twilio sends the
// code by WhatsApp or SMS and checks it, so Biqbaq never sees or stores the code (Q-84).

const config = () => ({
  sid: process.env.TWILIO_ACCOUNT_SID ?? "",
  token: process.env.TWILIO_AUTH_TOKEN ?? "",
  service: process.env.TWILIO_VERIFY_SERVICE_SID ?? "",
  secret: process.env.CONTACT_HASH_SECRET ?? "",
});

/** The code test mode accepts. Only ever on a local copy: see phoneTestMode. */
export const TEST_CODE = "123456";

/**
 * Test mode for trying the phone check on a local copy without Twilio (owner's request,
 * 2026-11-29): no message is sent, and only TEST_CODE verifies. It needs PHONE_TEST_MODE=true
 * and refuses on Render or on Biqbaq's real address, so it can never work on the live site.
 */
export function phoneTestMode() {
  if (process.env.PHONE_TEST_MODE !== "true") return false;
  if (process.env.RENDER) return false;
  if ((process.env.NEXT_PUBLIC_SITE_URL ?? "").includes("biqbaq.com")) return false;
  return true;
}

export function phoneConfigured() {
  const c = config();
  return phoneTestMode() || Boolean(c.sid && c.token && c.service && c.secret);
}

/** A keyed hash of the number: it spots the same phone again, and cannot be turned back into it. */
export const phoneHash = (e164: string) =>
  createHmac("sha256", config().secret || (phoneTestMode() ? "local-test-mode" : "")).update(`phone:${e164}`).digest("hex");

async function twilio(path: string, body: Record<string, string>) {
  const c = config();
  const response = await fetch(`https://verify.twilio.com/v2/Services/${encodeURIComponent(c.service)}/${path}`, {
    method: "POST",
    headers: {
      Authorization: `Basic ${Buffer.from(`${c.sid}:${c.token}`).toString("base64")}`,
      "Content-Type": "application/x-www-form-urlencoded",
    },
    body: new URLSearchParams(body),
    cache: "no-store",
  });
  const json = (await response.json().catch(() => null)) as { status?: string; code?: number } | null;
  return { ok: response.ok, status: response.status, json };
}

/** Sends a code. False when Twilio refused, such as a number that cannot get WhatsApp. */
export async function sendCode(e164: string, channel: PhoneChannel) {
  if (phoneTestMode()) return true;
  const result = await twilio("Verifications", { To: e164, Channel: channel });
  if (!result.ok) console.error("Twilio refused to send a code", result.status, result.json?.code);
  return result.ok;
}

/** True only when Twilio approves the code for this number. */
export async function checkCode(e164: string, code: string) {
  if (phoneTestMode()) return code.trim() === TEST_CODE;
  const result = await twilio("VerificationCheck", { To: e164, Code: code.trim() });
  return result.ok && result.json?.status === "approved";
}
