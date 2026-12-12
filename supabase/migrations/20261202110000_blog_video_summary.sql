-- A post's own video summary (owner's choice, 2026-12-02, Q-85): up to 4 short points, one per
-- line, written in the blog editor by Super Admin, a blog Co-admin or the post's Blog Writer. The
-- video says and writes those points; when it is empty, the worker summarises the article itself
-- (the most important sentences, free, no AI).

alter table public.blog_posts add column video_summary text check (char_length(video_summary) <= 700);

drop function public.save_blog_post(uuid, text, text, text, text, text[], text, text, text, jsonb);
create function public.save_blog_post(
  p_id uuid,
  p_title text,
  p_excerpt text,
  p_body text,
  p_category text,
  p_tags text[],
  p_author_name text,
  p_seo_title text,
  p_seo_description text,
  p_content jsonb default null,
  p_video_summary text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_blog_writer();
  v_id uuid := p_id;
  v_category uuid;
  v_tag text;
  v_tag_id uuid;
  -- A Blog Writer's byline is their own account name (owner, 2026-11-28, Q-83).
  v_author text := coalesce(nullif(btrim(p_author_name), ''), 'Biqbaq');
begin
  if not private.can_manage_blog() then
    select coalesce(nullif(btrim(display_name), ''), 'Blog Writer') into v_author from public.profiles where id = v_actor;
  end if;
  if v_id is not null then
    perform private.require_post_writable(v_id);
  end if;
  if nullif(btrim(coalesce(p_title, '')), '') is null then
    raise exception 'TITLE_REQUIRED' using errcode = '23514';
  end if;
  if char_length(btrim(p_title)) > 200 or char_length(coalesce(p_excerpt, '')) > 300 or char_length(coalesce(p_body, '')) > 50000
    or char_length(coalesce(p_seo_title, '')) > 70 or char_length(coalesce(p_seo_description, '')) > 160
    or char_length(btrim(coalesce(p_author_name, ''))) > 100 or cardinality(coalesce(p_tags, '{}')) > 10 then
    raise exception 'TOO_LONG' using errcode = '23514';
  end if;
  -- The editor's structured content. The website checks it before saving, and draws only the
  -- formatting it knows, so nothing in it can become page code.
  -- Up to 4 short points for the post's video (Q-85), one per line.
  if char_length(coalesce(p_video_summary, '')) > 700
    or cardinality(array_remove(regexp_split_to_array(btrim(coalesce(p_video_summary, '')), '\s*\n\s*'), '')) > 4 then
    raise exception 'TOO_LONG' using errcode = '23514';
  end if;
  if p_content is not null and (jsonb_typeof(p_content) <> 'object' or p_content ->> 'type' <> 'doc' or octet_length(p_content::text) > 500000) then
    raise exception 'CONTENT_INVALID' using errcode = '23514';
  end if;
  if p_category is not null then
    select id into v_category from public.blog_categories where slug = p_category;
    if not found then
      raise exception 'CATEGORY_NOT_FOUND' using errcode = '23514';
    end if;
  end if;

  if v_id is null then
    insert into public.blog_posts (slug, title, excerpt, body, content, category_id, author_id, author_name, seo_title, seo_description, video_summary)
    values (
      private.unique_slug(p_title, 'public.blog_posts', 'post'), btrim(p_title), btrim(coalesce(p_excerpt, '')), btrim(coalesce(p_body, '')), p_content,
      v_category, v_actor, left(v_author, 100), btrim(coalesce(p_seo_title, '')), btrim(coalesce(p_seo_description, '')),
      nullif(btrim(coalesce(p_video_summary, '')), '')
    )
    returning id into v_id;
    perform private.write_audit('blog.create', 'blog_post', v_id::text, null, jsonb_build_object('title', btrim(p_title)));
  else
    update public.blog_posts set
      title = btrim(p_title), excerpt = btrim(coalesce(p_excerpt, '')), body = btrim(coalesce(p_body, '')), content = p_content, category_id = v_category,
      author_name = left(v_author, 100),
      seo_title = btrim(coalesce(p_seo_title, '')), seo_description = btrim(coalesce(p_seo_description, '')),
      video_summary = nullif(btrim(coalesce(p_video_summary, '')), '')
    where id = v_id and status <> 'archived';
    if not found then
      raise exception 'POST_NOT_EDITABLE' using errcode = '55000';
    end if;
    perform private.write_audit('blog.edit', 'blog_post', v_id::text, null, jsonb_build_object('title', btrim(p_title)));
  end if;

  delete from public.blog_post_tags where post_id = v_id;
  foreach v_tag in array coalesce(p_tags, '{}') loop
    v_tag := btrim(v_tag);
    continue when v_tag = '';
    if char_length(v_tag) > 40 then
      raise exception 'TOO_LONG' using errcode = '23514';
    end if;
    insert into public.blog_tags (slug, name)
    values (left(btrim(regexp_replace(lower(v_tag), '[^a-z0-9]+', '-', 'g'), '-'), 60), v_tag)
    on conflict (slug) do update set name = public.blog_tags.name
    returning id into v_tag_id;
    insert into public.blog_post_tags (post_id, tag_id) values (v_id, v_tag_id) on conflict do nothing;
  end loop;
  return v_id;
end;
$$;

revoke execute on function public.save_blog_post(uuid, text, text, text, text, text[], text, text, text, jsonb, text) from public, anon;
grant execute on function public.save_blog_post(uuid, text, text, text, text, text[], text, text, text, jsonb, text) to authenticated;

-- The editor shows the summary: get_blog_post_for_editing returns the whole row, so it is there.

drop function public.claim_video_job();
create function public.claim_video_job()
returns table (job_id uuid, post_id uuid, slug text, title text, excerpt text, body text, cover_url text, category_name text, video_summary text)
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
  select c.id, p.id, p.slug, p.title, p.excerpt, p.body, p.cover_url, cat.name_en, p.video_summary
  from claimed c
  join public.blog_posts p on p.id = c.post
  left join public.blog_categories cat on cat.id = p.category_id;
end;
$$;
revoke execute on function public.claim_video_job() from public, anon, authenticated;
grant execute on function public.claim_video_job() to service_role;
