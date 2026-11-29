import { NextResponse } from "next/server";
import { z } from "zod";
import { getSupabaseAdminClient } from "@/lib/supabase/admin";
import { currentUser, fail, failFromDatabase } from "@/modules/media-management/server";
import { canadianPhone, isCode, lastFour } from "@/modules/phone/rules";
import { checkCode, phoneConfigured, phoneHash } from "@/modules/phone/server";

const bodySchema = z.object({ phone: z.string().max(40), code: z.string().max(20) });

// Checks the code with Twilio, then records the verified phone for this person (Q-84). Only the
// last 4 digits and a keyed hash are kept.
export async function POST(request: Request) {
  const body = bodySchema.safeParse(await request.json().catch(() => null));
  if (!body.success || !isCode(body.data.code)) return fail(400, "CODE_INVALID");
  if (!phoneConfigured()) return fail(503, "PHONE_NOT_CONFIGURED");
  const phone = canadianPhone(body.data.phone);
  if (!phone) return fail(400, "PHONE_INVALID");
  const { user } = await currentUser();
  if (!user) return fail(401, "NOT_SIGNED_IN");

  if (!(await checkCode(phone, body.data.code))) return fail(400, "CODE_WRONG");
  const saved = await getSupabaseAdminClient().rpc("record_verified_phone", {
    p_user: user.id,
    p_phone_hash: phoneHash(phone),
    p_last4: lastFour(phone),
  });
  if (saved.error) return failFromDatabase(saved.error);
  return NextResponse.json({ data: { verified: true, last4: lastFour(phone) } });
}
