import { NextResponse } from "next/server";
import { z } from "zod";
import { getSupabaseAdminClient } from "@/lib/supabase/admin";
import { currentUser, fail, failFromDatabase } from "@/modules/media-management/server";
import { canadianPhone, PHONE_CHANNELS } from "@/modules/phone/rules";
import { phoneConfigured, phoneHash, phoneTestMode, sendCode } from "@/modules/phone/server";

const bodySchema = z.object({ phone: z.string().max(40), channel: z.enum(PHONE_CHANNELS) });

// Sends a phone code by WhatsApp or SMS (Q-84), once the database agrees: the person is signed
// in, has not asked too often, and the phone does not already verify another account.
export async function POST(request: Request) {
  const body = bodySchema.safeParse(await request.json().catch(() => null));
  if (!body.success) return fail(400, "INVALID_REQUEST");
  if (!phoneConfigured()) return fail(503, "PHONE_NOT_CONFIGURED");
  const phone = canadianPhone(body.data.phone);
  if (!phone) return fail(400, "PHONE_INVALID");
  const { user } = await currentUser();
  if (!user) return fail(401, "NOT_SIGNED_IN");

  const allowed = await getSupabaseAdminClient().rpc("prepare_phone_code", { p_user: user.id, p_phone_hash: phoneHash(phone) });
  if (allowed.error) {
    if (allowed.error.message === "RATE_LIMITED") return fail(429, "RATE_LIMITED");
    return failFromDatabase(allowed.error);
  }
  if (!(await sendCode(phone, body.data.channel))) return fail(502, "CODE_NOT_SENT");
  // On a local copy in test mode, the page says which code to use.
  return NextResponse.json({ data: { sent: true, testMode: phoneTestMode() } });
}
