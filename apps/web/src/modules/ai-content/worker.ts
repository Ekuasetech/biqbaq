import "server-only";
import { getSupabaseAdminClient } from "@/lib/supabase/admin";
import { destroyAsset, isConfigured as cloudinaryConfigured, uploadServerImage } from "@/modules/media-management/cloudinary";
import { runBlogAiStages, type BlogAiDeps } from "./stages";
import { cloudflareConfig, cloudflareImageMaker, cloudflareTextWriter } from "./providers";

/**
 * The AI blog writer's turn in the jobs worker (Q-92): starts this week's run when due, then
 * works on one run, stage by stage. Runs after the worker's answer is sent, so a slow AI call
 * never holds up emails. Safe to run every minute: the database hands a run to one worker.
 */
export async function runBlogAiWriter(): Promise<string> {
  const supabase = getSupabaseAdminClient();
  const config = cloudflareConfig();
  const deps: BlogAiDeps = {
    rpc: async (name, args) => {
      const { data, error } = await supabase.rpc(name, args);
      if (error) throw new Error(`${name} failed: ${error.code ?? ""} ${error.message}`);
      return data;
    },
    textWriter: config ? (model) => cloudflareTextWriter(model, config) : null,
    imageMaker: config ? (model) => cloudflareImageMaker(model, config) : null,
    uploadCover: cloudinaryConfigured() ? uploadServerImage : null,
    deleteCover: (publicId) => destroyAsset(publicId),
    now: () => new Date(),
  };
  try {
    return await runBlogAiStages(deps);
  } catch (error) {
    console.error("AI blog writer failed", error instanceof Error ? error.message : "unknown");
    return "error";
  }
}
