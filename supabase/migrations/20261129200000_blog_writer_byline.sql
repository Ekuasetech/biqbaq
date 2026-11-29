-- A Blog Writer's posts always show their own account name as the byline (owner's choice,
-- 2026-11-28, Q-83), since writers publish without review (Q-74): they cannot post as Biqbaq or
-- as anyone else. Super Admin and blog Co-admins still set any byline. Without a name on the
-- account, the byline is "Blog Writer".

create or replace function public.save_blog_post(
  p_id uuid,
  p_title text,
  p_excerpt text,
  p_body text,
  p_category text,
  p_tags text[],
  p_author_name text,
  p_seo_title text,
  p_seo_description text,
  p_content jsonb default null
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
    insert into public.blog_posts (slug, title, excerpt, body, content, category_id, author_id, author_name, seo_title, seo_description)
    values (
      private.unique_slug(p_title, 'public.blog_posts', 'post'), btrim(p_title), btrim(coalesce(p_excerpt, '')), btrim(coalesce(p_body, '')), p_content,
      v_category, v_actor, left(v_author, 100), btrim(coalesce(p_seo_title, '')), btrim(coalesce(p_seo_description, ''))
    )
    returning id into v_id;
    perform private.write_audit('blog.create', 'blog_post', v_id::text, null, jsonb_build_object('title', btrim(p_title)));
  else
    update public.blog_posts set
      title = btrim(p_title), excerpt = btrim(coalesce(p_excerpt, '')), body = btrim(coalesce(p_body, '')), content = p_content, category_id = v_category,
      author_name = left(v_author, 100),
      seo_title = btrim(coalesce(p_seo_title, '')), seo_description = btrim(coalesce(p_seo_description, ''))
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
