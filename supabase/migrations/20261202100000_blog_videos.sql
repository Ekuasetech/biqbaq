-- Blog posts as YouTube Shorts (owner's request, 2026-12-02, PRD §11.5, Q-85). While Super Admin's
-- switch is on (it starts off), each newly published post gets a video job. The video worker (a
-- separate Render Background Worker from the same code base) makes a vertical Short with free
-- tools, uploads it to Biqbaq's YouTube channel as unlisted, and records it here. Biqbaq never
-- stores the video file. Every published post gets one, Blog Writers' included; English only.

insert into public.platform_settings (key, value, description, is_public) values
  ('blog.videos_enabled', 'false', 'Whether newly published blog posts are made into YouTube Shorts', false)
on conflict (key) do nothing;

alter table public.background_jobs drop constraint background_jobs_type_check;
alter table public.background_jobs add constraint background_jobs_type_check check (type in ('email', 'push', 'video'));

-- One video per post. Kept when the post is unpublished; the video stays on YouTube for Super
-- Admin to remove there.
create table public.blog_videos (
  post_id uuid primary key references public.blog_posts (id) on delete cascade,
  status text not null default 'queued' check (status in ('queued', 'making', 'done', 'failed')),
  youtube_id text check (youtube_id ~ '^[A-Za-z0-9_-]{6,20}$'),
  error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create trigger set_updated_at before update on public.blog_videos
  for each row execute function private.set_updated_at();
alter table public.blog_videos enable row level security;
revoke all on public.blog_videos from public, anon, authenticated;

-- Biqbaq's YouTube channel, connected once by Super Admin. The refresh token is encrypted by the
-- server before it arrives here, and only the server and the worker can read it.
create table public.youtube_connection (
  id boolean primary key default true check (id),
  refresh_token_encrypted text not null,
  connected_by uuid references public.profiles (id) on delete set null,
  connected_at timestamptz not null default now()
);
alter table public.youtube_connection enable row level security;
revoke all on public.youtube_connection from public, anon, authenticated;

-- Queues a video when a post goes live, once per post, at its publish time (so scheduled posts
-- wait). Nothing happens while the switch is off.
create function private.queue_blog_video()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status <> 'published' or (tg_op = 'UPDATE' and old.status = 'published') then
    return null;
  end if;
  if not private.setting_is_on('blog.videos_enabled') then
    return null;
  end if;
  insert into public.blog_videos (post_id) values (new.id) on conflict (post_id) do nothing;
  if not found then
    return null;
  end if;
  insert into public.background_jobs (type, payload, idempotency_key, run_at, max_attempts)
  values ('video', jsonb_build_object('post', new.id), 'video:' || new.id, greatest(coalesce(new.publish_at, now()), now()), 3)
  on conflict (idempotency_key) do nothing;
  return null;
end;
$$;
revoke all on function private.queue_blog_video() from public;

create trigger queue_blog_video after insert or update of status on public.blog_posts
  for each row execute function private.queue_blog_video();

-- The worker takes one video at a time: making one can take a few minutes.
create function public.claim_video_job()
returns table (job_id uuid, post_id uuid, slug text, title text, excerpt text, body text, cover_url text, category_name text)
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.background_jobs b
  set status = 'dead', last_error = 'WORKER_STOPPED', locked_until = null
  where b.type = 'video' and b.status = 'running' and b.locked_until < now() and b.attempts >= b.max_attempts;

  return query
  with ready as (
    select b.id from public.background_jobs b
    where b.type = 'video'
      and ((b.status in ('queued', 'failed') and b.run_at <= now()) or (b.status = 'running' and b.locked_until < now()))
    order by b.run_at
    limit 1
    for update skip locked
  ), claimed as (
    update public.background_jobs b
    set status = 'running', attempts = b.attempts + 1, locked_until = now() + interval '20 minutes'
    from ready
    where b.id = ready.id
    returning b.id, (b.payload ->> 'post')::uuid as post
  )
  select c.id, p.id, p.slug, p.title, p.excerpt, p.body, p.cover_url, cat.name_en
  from claimed c
  join public.blog_posts p on p.id = c.post
  left join public.blog_categories cat on cat.id = p.category_id;
end;
$$;

-- The worker reports progress and the result.
create function public.record_blog_video(p_post uuid, p_status text, p_youtube_id text default null, p_error text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_status not in ('making', 'done', 'failed') then
    raise exception 'INVALID_STATUS' using errcode = '23514';
  end if;
  update public.blog_videos
  set status = p_status, youtube_id = coalesce(p_youtube_id, youtube_id), error = left(p_error, 300)
  where post_id = p_post;
  if p_status = 'done' then
    insert into public.audit_logs (actor_id, action, target_type, target_id, metadata)
    values (null, 'blog.video', 'blog_post', p_post::text, jsonb_build_object('youtube_id', p_youtube_id));
  end if;
end;
$$;

-- The server stores and the worker reads the channel's token (encrypted by the server).
create function public.save_youtube_connection(p_actor uuid, p_refresh_token_encrypted text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.youtube_connection (id, refresh_token_encrypted, connected_by, connected_at)
  values (true, p_refresh_token_encrypted, p_actor, now())
  on conflict (id) do update set refresh_token_encrypted = excluded.refresh_token_encrypted,
    connected_by = excluded.connected_by, connected_at = now();
  insert into public.audit_logs (actor_id, action, target_type, target_id, metadata)
  values (p_actor, 'youtube.connect', 'youtube', 'channel', '{}'::jsonb);
end;
$$;

create function public.read_youtube_connection()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select refresh_token_encrypted from public.youtube_connection where id;
$$;

-- For Super Admin: whether the channel is connected, and the videos made.
create function public.admin_youtube_status()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_super_admin();
  return jsonb_build_object(
    'connected', exists (select 1 from public.youtube_connection),
    'connected_at', (select connected_at from public.youtube_connection),
    'made', (select count(*) from public.blog_videos where status = 'done'),
    'waiting', (select count(*) from public.blog_videos where status in ('queued', 'making')),
    'failed', (select count(*) from public.blog_videos where status = 'failed')
  );
end;
$$;

create function public.admin_disconnect_youtube()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_super_admin();
begin
  delete from public.youtube_connection;
  perform private.write_audit('youtube.disconnect', 'youtube', 'channel');
end;
$$;

-- A published post's video, for its page: a view with its owner's rights, as visitors may run no
-- function. Only finished videos of live posts.
create view public.public_blog_videos as
  select v.post_id, v.youtube_id
  from public.blog_videos v
  join public.blog_posts p on p.id = v.post_id
  where v.status = 'done' and v.youtube_id is not null and p.status = 'published' and p.publish_at <= now();

grant select on public.public_blog_videos to anon, authenticated;

revoke execute on function public.claim_video_job() from public, anon, authenticated;
grant execute on function public.claim_video_job() to service_role;
revoke execute on function public.record_blog_video(uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.record_blog_video(uuid, text, text, text) to service_role;
revoke execute on function public.save_youtube_connection(uuid, text) from public, anon, authenticated;
grant execute on function public.save_youtube_connection(uuid, text) to service_role;
revoke execute on function public.read_youtube_connection() from public, anon, authenticated;
grant execute on function public.read_youtube_connection() to service_role;
revoke execute on function public.admin_youtube_status() from public, anon;
grant execute on function public.admin_youtube_status() to authenticated;
revoke execute on function public.admin_disconnect_youtube() from public, anon;
grant execute on function public.admin_disconnect_youtube() to authenticated;
