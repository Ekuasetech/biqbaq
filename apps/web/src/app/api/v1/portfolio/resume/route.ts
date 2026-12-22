import { randomUUID } from "node:crypto";
import { NextResponse, type NextRequest } from "next/server";
import { z } from "zod";
import { getSupabaseAdminClient } from "@/lib/supabase/admin";
import { currentUser, fail, failFromDatabase } from "@/modules/media-management/server";
import { isPdf, pendingResumePath, RESUME_BUCKET, RESUME_LINK_SECONDS } from "@/modules/portfolio/resume";
import { apiRateLimit } from "@/modules/public-store-api/http";

const stepSchema = z.object({ step: z.enum(["start", "finish"]) });

/**
 * A member's resume (Q-87). "start" gives a one-time link to upload the file straight to storage,
 * to a holding place; "finish" checks it really is a PDF, moves it to its own name and records it,
 * private. The database decides who may; the secret key only touches this member's own files.
 */
export async function POST(request: NextRequest) {
  const parsed = stepSchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) return fail(400, "INVALID_REQUEST");
  const { supabase, user } = await currentUser();
  if (!user) return fail(401, "NOT_SIGNED_IN");
  const allowed = await supabase.rpc("prepare_portfolio_resume");
  if (allowed.error) return failFromDatabase(allowed.error);

  const files = getSupabaseAdminClient().storage.from(RESUME_BUCKET);
  const pending = pendingResumePath(user.id);

  if (parsed.data.step === "start") {
    const refused = await apiRateLimit(request);
    if (refused) return refused;
    const { data, error } = await files.createSignedUploadUrl(pending, { upsert: true });
    if (error || !data) {
      console.error("Could not make a resume upload link");
      return fail(500, "GENERIC");
    }
    return NextResponse.json({ data: { path: data.path, token: data.token } });
  }

  // Reads only the first bytes of the upload.
  const link = await files.createSignedUrl(pending, RESUME_LINK_SECONDS);
  if (link.error || !link.data) return fail(404, "RESUME_NOT_FOUND");
  const head = await fetch(link.data.signedUrl, { headers: { Range: "bytes=0-7" } }).catch(() => null);
  const bytes = head?.ok ? new Uint8Array(await head.arrayBuffer()).slice(0, 8) : null;
  if (!bytes) return fail(500, "GENERIC");
  if (!isPdf(bytes)) {
    await files.remove([pending]);
    return fail(400, "NOT_PDF");
  }

  const path = `${user.id}/${randomUUID()}.pdf`;
  const moved = await files.move(pending, path);
  if (moved.error) {
    console.error("Could not move a resume");
    return fail(500, "GENERIC");
  }
  const recorded = await getSupabaseAdminClient().rpc("record_portfolio_resume", { p_user: user.id, p_path: path });
  if (recorded.error) {
    await files.remove([path]);
    return failFromDatabase(recorded.error);
  }
  if (typeof recorded.data === "string") await files.remove([recorded.data]);
  return NextResponse.json({ data: { ok: true } });
}

/** Removes the member's resume, file and all. */
export async function DELETE() {
  const { user } = await currentUser();
  if (!user) return fail(401, "NOT_SIGNED_IN");
  const admin = getSupabaseAdminClient();
  const { data, error } = await admin.rpc("forget_portfolio_resume", { p_user: user.id });
  if (error) return failFromDatabase(error);
  const stale = [pendingResumePath(user.id), ...(typeof data === "string" ? [data] : [])];
  const removed = await admin.storage.from(RESUME_BUCKET).remove(stale);
  if (removed.error) console.error("Could not delete a resume file");
  return NextResponse.json({ data: { ok: true } });
}

/** The member's own resume, public or not, through a link that expires after a minute. */
export async function GET() {
  const { user } = await currentUser();
  if (!user) return fail(401, "NOT_SIGNED_IN");
  const admin = getSupabaseAdminClient();
  const { data: path, error } = await admin.rpc("my_portfolio_resume_path", { p_user: user.id });
  if (error) return failFromDatabase(error);
  if (typeof path !== "string") return fail(404, "RESUME_NOT_FOUND");
  const link = await admin.storage.from(RESUME_BUCKET).createSignedUrl(path, RESUME_LINK_SECONDS);
  if (link.error || !link.data) return fail(404, "RESUME_NOT_FOUND");
  return NextResponse.redirect(link.data.signedUrl, { status: 302, headers: { "Cache-Control": "no-store" } });
}
