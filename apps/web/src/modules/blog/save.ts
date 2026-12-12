// Saving a blog post while the live database may not yet have the video summary (Q-85): the
// code can go live before its database change. If the database has no save_blog_post taking
// p_video_summary (PostgREST "PGRST202"), the post is saved without it. Who may save is still
// decided by the database either way.

interface RpcClient {
  rpc(name: string, args: Record<string, unknown>): PromiseLike<{ data: unknown; error: { code?: string; message: string } | null }>;
}

export async function saveBlogPost(client: RpcClient, args: Record<string, unknown>) {
  const first = await client.rpc("save_blog_post", args);
  if (first.error?.code !== "PGRST202" || !("p_video_summary" in args)) return first;
  return client.rpc("save_blog_post", Object.fromEntries(Object.entries(args).filter(([key]) => key !== "p_video_summary")));
}
