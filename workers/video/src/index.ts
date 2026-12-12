import { mkdtemp, readFile, rm, writeFile, mkdir } from "node:fs/promises";
import { randomUUID } from "node:crypto";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createClient } from "@supabase/supabase-js";
import { buildScript, youtubeText } from "../../../apps/web/src/modules/blog-video/script.ts";
import { decryptToken } from "../../../apps/web/src/modules/blog-video/token.ts";
import { accessToken, uploadVideo } from "../../../apps/web/src/modules/blog-video/youtube.ts";
import { renderShort } from "./render.ts";

// The video worker (PRD §11.5, Q-85): a Render Background Worker from the same code base. It
// takes one queued blog video at a time, makes the Short with free tools, uploads it to Biqbaq's
// YouTube channel as unlisted, records it, and deletes its temporary files. A copy is kept in a
// private bucket for 2 days; the post's writer is emailed it to post themselves (Q-86), then it is deleted.
//
// Test mode (local copy only): with VIDEO_TEST_OUTPUT set, the Short is saved to that folder
// instead of uploaded. It is refused on Render, so it can never skip YouTube on the live site.

const env = (name: string) => process.env[name] ?? "";
const supabase = createClient(env("SUPABASE_URL"), env("SUPABASE_SERVICE_ROLE_KEY"), { auth: { persistSession: false } });
const siteUrl = env("NEXT_PUBLIC_SITE_URL") || "https://www.biqbaq.com";
const testOutput = process.env.RENDER ? "" : env("VIDEO_TEST_OUTPUT");
const POLL_MS = 60_000;
const BUCKET = "blog-videos";
const CLEAN_EVERY_MS = 60 * 60_000;

/** Keeps a copy for the post's writer (Q-86), who is then emailed. A failure here never fails the video. */
async function keepForWriter(postId: string, video: Uint8Array) {
  const path = `${postId}/${randomUUID()}.mp4`;
  const { error } = await supabase.storage.from(BUCKET).upload(path, new Blob([video], { type: "video/mp4" }), { contentType: "video/mp4" });
  if (error) return console.error(`Could not keep the video for its writer: ${error.message}`);
  const recorded = await supabase.rpc("record_blog_video_file", { p_post: postId, p_path: path });
  if (recorded.error) {
    console.error(`Could not record the writer's copy: ${recorded.error.code}`);
    await supabase.storage.from(BUCKET).remove([path]);
  }
}

/** Deletes writers' copies after 2 days, and any file left without a video record. */
async function cleanUp() {
  const { data, error } = await supabase.rpc("blog_video_files_to_delete");
  if (error) return console.error(`Could not list old videos: ${error.code}`);
  const names = (data as string[] | null) ?? [];
  if (names.length > 0) {
    const removed = await supabase.storage.from(BUCKET).remove(names);
    if (removed.error) return console.error(`Could not delete old videos: ${removed.error.message}`);
  }
  await supabase.rpc("forget_expired_blog_video_files");
}

async function youtubeAccess() {
  const { data, error } = await supabase.rpc("read_youtube_connection");
  if (error) throw new Error(`Could not read the YouTube connection: ${error.code}`);
  if (!data) throw new Error("YOUTUBE_NOT_CONNECTED");
  const refresh = decryptToken(String(data), env("YOUTUBE_TOKEN_KEY"));
  return accessToken({ clientId: env("GOOGLE_YOUTUBE_CLIENT_ID"), clientSecret: env("GOOGLE_YOUTUBE_CLIENT_SECRET") }, refresh);
}

async function once(): Promise<boolean> {
  const { data, error } = await supabase.rpc("claim_video_job");
  if (error) throw new Error(`Could not claim a job: ${error.code}`);
  const job = (data as { job_id: string; post_id: string; slug: string; title: string; excerpt: string; body: string; cover_url: string | null; video_summary: string | null }[] | null)?.[0];
  if (!job) return false;

  const dir = await mkdtemp(join(tmpdir(), "short-"));
  try {
    await supabase.rpc("record_blog_video", { p_post: job.post_id, p_status: "making" });
    const post = { title: job.title, excerpt: job.excerpt, body: job.body, slug: job.slug, summary: job.video_summary };
    const { file, musicCredit } = await renderShort(buildScript(post), job.cover_url, job.slug, dir);
    const meta = youtubeText(post, siteUrl, musicCredit);

    if (testOutput) {
      await mkdir(testOutput, { recursive: true });
      const saved = join(testOutput, `${job.slug}.mp4`);
      const bytes = new Uint8Array(await readFile(file));
      await writeFile(saved, bytes);
      await writeFile(join(testOutput, `${job.slug}.txt`), `${meta.title}\n\n${meta.description}\n`);
      await supabase.rpc("record_blog_video", { p_post: job.post_id, p_status: "done", p_error: "Test mode: saved on this computer, not uploaded" });
      await supabase.rpc("complete_background_job", { p_job_id: job.job_id });
      await keepForWriter(job.post_id, bytes);
      console.log(`Test mode: saved ${saved}`);
      return true;
    }

    const bytes = new Uint8Array(await readFile(file));
    const id = await uploadVideo(await youtubeAccess(), bytes, meta);
    await supabase.rpc("record_blog_video", { p_post: job.post_id, p_status: "done", p_youtube_id: id });
    await supabase.rpc("complete_background_job", { p_job_id: job.job_id, p_provider_message_id: id });
    await keepForWriter(job.post_id, bytes);
    console.log(`Uploaded a Short for post ${job.post_id}`);
  } catch (failure) {
    const message = failure instanceof Error ? failure.message : "Unknown error";
    console.error(`A Short failed for post ${job.post_id}: ${message}`);
    await supabase.rpc("record_blog_video", { p_post: job.post_id, p_status: "failed", p_error: message });
    // Not connected to YouTube yet: no point retrying soon.
    await supabase.rpc("fail_background_job", { p_job_id: job.job_id, p_error: message, p_retry: message !== "YOUTUBE_NOT_CONNECTED" });
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
  return true;
}

async function main() {
  for (const name of ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"]) if (!env(name)) throw new Error(`${name} is not set`);
  if (!testOutput) for (const name of ["YOUTUBE_TOKEN_KEY", "GOOGLE_YOUTUBE_CLIENT_ID", "GOOGLE_YOUTUBE_CLIENT_SECRET"]) if (!env(name)) throw new Error(`${name} is not set`);
  console.log(testOutput ? `Video worker started in test mode, saving to ${testOutput}` : "Video worker started");
  let lastCleanUp = 0;
  for (;;) {
    let worked = false;
    try {
      if (Date.now() - lastCleanUp > CLEAN_EVERY_MS) {
        lastCleanUp = Date.now();
        await cleanUp();
      }
      worked = await once();
    } catch (failure) {
      console.error(failure instanceof Error ? failure.message : failure);
    }
    if (!worked) await new Promise((resolve) => setTimeout(resolve, POLL_MS));
  }
}

void main();
