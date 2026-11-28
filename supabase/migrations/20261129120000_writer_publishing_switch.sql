-- Blog Writers publish their own posts at once (owner's change to Q-72, 2026-11-28, Q-74), with a
-- switch for Super Admin on the Settings page, on by default. The owner decided:
--   - While it is on, a writer has full control of their own posts: publish now, schedule,
--     unpublish, archive, restore, and edit them while live. Emailing a post to Biqbaq's list
--     stays with Super Admin; categories and comments stay with blog managers.
--   - Switched off, writers go back to drafts only, reviewed and published by Super Admin or a
--     blog Co-admin. Posts already live stay live, locked for their writer.

insert into public.platform_settings (key, value, description, is_public) values
  ('blog.writers_publish_enabled', 'true', 'Whether Blog Writers publish their own posts without review', false)
on conflict (key) do nothing;

-- True when this person may publish the post: a blog manager, or its writer while the switch is on.
create function private.can_publish_post(p_post uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.can_manage_blog() or (
    private.has_active_role('blog_writer')
    and private.setting_is_on('blog.writers_publish_enabled')
    and exists (select 1 from public.blog_posts where id = p_post and author_id = auth.uid())
  );
$$;

revoke all on function private.can_publish_post(uuid) from public;

-- For the blog editor: whether this person publishes their own posts.
create function public.my_blog_can_publish()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.can_manage_blog()
    or (private.has_active_role('blog_writer') and private.setting_is_on('blog.writers_publish_enabled'));
$$;

revoke execute on function public.my_blog_can_publish() from public, anon;
grant execute on function public.my_blog_can_publish() to authenticated;

-- A writer's live post is theirs to change while the switch is on; otherwise only drafts.
create or replace function private.require_post_writable(p_post uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_post public.blog_posts;
begin
  perform private.require_blog_writer();
  if private.can_manage_blog() then
    return;
  end if;
  select * into v_post from public.blog_posts where id = p_post;
  if not found or v_post.author_id is distinct from auth.uid() then
    raise exception 'POST_NOT_FOUND' using errcode = 'P0002';
  end if;
  if v_post.status <> 'draft' and not private.setting_is_on('blog.writers_publish_enabled') then
    raise exception 'POST_LOCKED' using errcode = '55000';
  end if;
end;
$$;

-- The editor also learns whether this person may publish the post.
create or replace function public.get_blog_post_for_editing(p_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_blog_writer();
  v_post public.blog_posts;
  v_list public.email_lists;
begin
  select * into v_post from public.blog_posts where id = p_id;
  if not found or (not private.can_manage_blog() and v_post.author_id is distinct from v_user) then
    raise exception 'POST_NOT_FOUND' using errcode = 'P0002';
  end if;
  select * into v_list from public.email_lists where owner_type = 'platform';
  return to_jsonb(v_post) - 'cover_public_id' || jsonb_build_object(
    'category_slug', (select slug from public.blog_categories where id = v_post.category_id),
    'tags', coalesce((select jsonb_agg(tg.name order by tg.name) from public.blog_post_tags pt join public.blog_tags tg on tg.id = pt.tag_id where pt.post_id = p_id), '[]'::jsonb),
    'can_publish', private.can_publish_post(p_id),
    'list_email', case when private.is_super_admin() then jsonb_build_object(
      'subscribers', (select count(*) from public.list_subscribers s where s.list_id = v_list.id and s.status = 'confirmed'),
      'has_address', v_list.mailing_address is not null,
      'per_day', private.setting_integer('bulk_email.max_recipients_per_day')) end
  );
end;
$$;

-- Publishing, scheduling, unpublishing and archiving: blog managers, and a writer for their own
-- posts while the switch is on. Only Super Admin, who owns Biqbaq's list, may email it.
create or replace function public.set_blog_post_status(p_id uuid, p_status text, p_publish_at timestamptz default null, p_email_list boolean default false)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_post public.blog_posts;
  v_when timestamptz := coalesce(p_publish_at, now());
begin
  perform private.require_blog_writer();
  if not private.can_manage_blog() then
    if not private.setting_is_on('blog.writers_publish_enabled') then
      raise exception 'NOT_AUTHORIZED' using errcode = '42501';
    end if;
    if not exists (select 1 from public.blog_posts where id = p_id and author_id = auth.uid()) then
      raise exception 'POST_NOT_FOUND' using errcode = 'P0002';
    end if;
  end if;
  if p_status is null or p_status not in ('draft', 'published', 'archived') then
    raise exception 'INVALID_STATUS' using errcode = '23514';
  end if;
  if coalesce(p_email_list, false) and not private.is_super_admin() then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  select * into v_post from public.blog_posts where id = p_id for update;
  if not found then
    raise exception 'POST_NOT_FOUND' using errcode = 'P0002';
  end if;
  if p_status = 'published' then
    if btrim(v_post.excerpt) = '' or btrim(v_post.body) = '' or v_post.category_id is null or v_post.cover_url is null then
      raise exception 'POST_INCOMPLETE' using errcode = '23514';
    end if;
    if v_when < now() - interval '1 minute' and v_post.first_published_at is null then
      raise exception 'PUBLISH_DATE_IN_PAST' using errcode = '23514';
    end if;
    update public.blog_posts set status = 'published', publish_at = v_when,
      first_published_at = coalesce(first_published_at, v_when),
      -- Once emailed, the choice no longer matters.
      email_list = case when emailed_at is null then coalesce(p_email_list, false) else email_list end
    where id = p_id;
  else
    if v_post.status = p_status then
      raise exception 'INVALID_STATUS_CHANGE' using errcode = '55000';
    end if;
    update public.blog_posts set status = p_status where id = p_id;
    -- A post taken down is not sent on later days: its link would lead nowhere.
    update public.background_jobs
    set status = 'dead', last_error = 'POST_WITHDRAWN', locked_until = null
    where type = 'email' and status in ('queued', 'failed') and payload ->> 'template' = 'blog_post'
      and payload -> 'data' ->> 'post' = p_id::text;
  end if;
  perform private.write_audit(
    case when p_status = 'published' and v_when > now() then 'blog.schedule' else 'blog.' || case p_status when 'published' then 'publish' when 'draft' then 'unpublish' else 'archive' end end,
    'blog_post', p_id::text, null, jsonb_build_object('title', v_post.title, 'publish_at', v_when, 'email_list', coalesce(p_email_list, false)));
  if p_status = 'published' then
    perform private.queue_due_blog_emails();
  end if;
end;
$$;
