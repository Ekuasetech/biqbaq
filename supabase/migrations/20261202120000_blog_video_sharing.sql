-- Each writer gets their post's Short by email (owner, 2026-12-02, Q-86). Besides uploading it to
-- Biqbaq's YouTube channel, the video worker keeps a copy in a private storage bucket for 2 days
-- and the post's writer is emailed with the video attached. For those 2 days their "Your videos"
-- page also shares it from their phone or downloads it. Only the post's writer, while they still
-- have blog access and the post is published, can open the file. Biqbaq posts nothing to anyone's
-- Instagram or YouTube.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('blog-videos', 'blog-videos', false, 52428800, array['video/mp4'])
on conflict (id) do nothing;

alter table public.blog_videos
  add column file_path text,
  add column file_expires_at timestamptz;

-- Whether the signed-in person may open this stored video: the post's writer, with blog access,
-- while the post is published and the copy has not expired.
create function private.can_download_blog_video(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.blog_videos v
    join public.blog_posts p on p.id = v.post_id
    where v.file_path = p_name
      and v.file_expires_at > now()
      and p.author_id = (select auth.uid())
      and p.status = 'published'
  ) and public.my_blog_access();
$$;
revoke all on function private.can_download_blog_video(text) from public;
grant execute on function private.can_download_blog_video(text) to authenticated;

create policy "Writers open their own post's video"
  on storage.objects for select to authenticated
  using (bucket_id = 'blog-videos' and private.can_download_blog_video(name));

-- The worker records the stored copy (kept 2 days) and the writer is emailed it, once per post.
create function public.record_blog_video_file(p_post uuid, p_path text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_author uuid;
  v_title text;
  v_slug text;
begin
  if p_path is null or p_path not like p_post::text || '/%.mp4' then
    raise exception 'INVALID_PATH' using errcode = '23514';
  end if;
  update public.blog_videos
  set file_path = p_path, file_expires_at = now() + interval '2 days'
  where post_id = p_post;
  if not found then
    raise exception 'VIDEO_NOT_FOUND' using errcode = 'P0002';
  end if;
  select author_id, title, slug into v_author, v_title, v_slug from public.blog_posts where id = p_post;
  if v_author is not null then
    -- The email attaches the file named here (the email sender reads it with the server's key).
    perform private.enqueue_email(v_author, 'blog_video_ready', jsonb_build_object('product', v_title, 'file', p_path, 'slug', v_slug), 'blog_video_ready:' || p_post);
  end if;
end;
$$;

-- Stored videos to delete: expired copies, and files whose post or video record is gone.
create function public.blog_video_files_to_delete()
returns setof text
language sql
stable
security definer
set search_path = ''
as $$
  select o.name
  from storage.objects o
  where o.bucket_id = 'blog-videos'
    and not exists (
      select 1 from public.blog_videos v where v.file_path = o.name and v.file_expires_at > now()
    );
$$;

-- After deleting them, the worker forgets the expired copies.
create function public.forget_expired_blog_video_files()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  update public.blog_videos set file_path = null, file_expires_at = null
  where file_path is not null and file_expires_at <= now();
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

-- The signed-in writer's videos that can still be shared.
create function public.my_blog_videos()
returns table (post_id uuid, title text, slug text, youtube_id text, file_path text, file_expires_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select v.post_id, p.title, p.slug, v.youtube_id, v.file_path, v.file_expires_at
  from public.blog_videos v
  join public.blog_posts p on p.id = v.post_id
  where p.author_id = (select auth.uid())
    and p.status = 'published'
    and v.file_path is not null
    and v.file_expires_at > now()
    and public.my_blog_access()
  order by v.file_expires_at desc;
$$;

revoke execute on function public.record_blog_video_file(uuid, text) from public, anon, authenticated;
grant execute on function public.record_blog_video_file(uuid, text) to service_role;
revoke execute on function public.blog_video_files_to_delete() from public, anon, authenticated;
grant execute on function public.blog_video_files_to_delete() to service_role;
revoke execute on function public.forget_expired_blog_video_files() from public, anon, authenticated;
grant execute on function public.forget_expired_blog_video_files() to service_role;
revoke execute on function public.my_blog_videos() from public, anon;
grant execute on function public.my_blog_videos() to authenticated;
