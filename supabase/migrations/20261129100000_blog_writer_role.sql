-- Blog Writer (owner's request, 2026-11-28, Q-72): a role people apply for on their account
-- page, beside Seller, Marketer and Admin. The owner decided:
--   - A Blog Writer writes and edits only their own drafts. Super Admin, or a Co-admin given
--     blog.manage, reviews and publishes them. A writer's post that is published, scheduled or
--     archived is locked for its writer, so nothing changes on the live blog without review.
--   - A Blog Writer sees only their own posts in the blog editor.
--   - Super Admin, and Co-admins given blog.manage, approve or reject Blog Writer applications.
--     Those Co-admins decide no other kind of application, and never their own.
--   - The form asks why they are applying, plus an optional link to something they have written.
-- Approving gives the role and no platform permissions. Super Admin suspends or revokes it on
-- People, as for any role.

insert into public.roles (key, name, is_assignable_by_application) values
  ('blog_writer', 'Blog Writer', true)
on conflict (key) do nothing;

-- ---------------------------------------------------------------------------
-- The application form
-- ---------------------------------------------------------------------------

create or replace function private.validate_application_details(p_role text, p_details jsonb)
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_required text[] := case p_role
    when 'seller' then array['business_name', 'contact_information', 'city', 'country', 'description', 'category']
    when 'seller_staff' then array['seller_name']
    when 'admin' then array['reason']
    when 'marketer' then array['reason']
    when 'blog_writer' then array['reason']
    else array[]::text[]
  end;
  v_field text;
begin
  if p_details is null or jsonb_typeof(p_details) <> 'object' or pg_column_size(p_details) > 10000 then
    raise exception 'APPLICATION_DETAILS_INVALID' using errcode = '23514';
  end if;

  foreach v_field in array v_required loop
    if jsonb_typeof(p_details -> v_field) is distinct from 'string'
      or btrim(p_details ->> v_field) = ''
    then
      raise exception 'APPLICATION_DETAILS_INVALID' using errcode = '23514', detail = v_field;
    end if;
  end loop;

  -- Sellers must be based in Canada for now (ADR-0005).
  if p_role = 'seller' and p_details ->> 'country' <> 'CA' then
    raise exception 'SELLER_MUST_BE_IN_CANADA' using errcode = '23514', detail = 'country';
  end if;

  -- The optional writing sample is a web address, shown to reviewers as text.
  if p_details ? 'sample_link' and (
    jsonb_typeof(p_details -> 'sample_link') <> 'string'
    or char_length(p_details ->> 'sample_link') > 500
    or p_details ->> 'sample_link' !~* '^https?://[^\s]+$'
  ) then
    raise exception 'APPLICATION_DETAILS_INVALID' using errcode = '23514', detail = 'sample_link';
  end if;
end;
$$;

revoke all on function private.validate_application_details(text, jsonb) from public;

-- ---------------------------------------------------------------------------
-- Who may write on the blog
-- ---------------------------------------------------------------------------

-- Anyone who may open the blog editor: blog managers and Blog Writers.
create function private.require_blog_writer()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
begin
  if not (private.can_manage_blog() or private.has_active_role('blog_writer')) then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  return v_user;
end;
$$;

-- A blog manager may change any post. A Blog Writer only their own, and only while it is a draft.
-- Someone else's post answers as missing, so a writer learns nothing about it.
create function private.require_post_writable(p_post uuid)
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
  if v_post.status <> 'draft' then
    raise exception 'POST_LOCKED' using errcode = '55000';
  end if;
end;
$$;

revoke all on function private.require_blog_writer() from public;
revoke all on function private.require_post_writable(uuid) from public;

-- True for anyone who may open the blog editor. Comments, categories and publishing still
-- check private.can_manage_blog().
create or replace function public.my_blog_access()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.can_manage_blog() or private.has_active_role('blog_writer');
$$;

-- What the blog editor shows: 'manager' (everything), 'writer' (own drafts) or null.
create function public.my_blog_role()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when private.can_manage_blog() then 'manager'
    when private.has_active_role('blog_writer') then 'writer'
  end;
$$;

revoke execute on function public.my_blog_role() from public, anon;
grant execute on function public.my_blog_role() to authenticated;

create or replace function public.admin_list_blog_posts(p_status text default null, p_search text default null, p_limit integer default 20, p_offset integer default 0)
returns table (id uuid, slug text, title text, status text, publish_at timestamptz, updated_at timestamptz, author_name text, category_slug text, readers bigint, total bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_pattern text := case when nullif(btrim(p_search), '') is null then null else
    '%' || replace(replace(replace(btrim(p_search), '\', '\\'), '%', '\%'), '_', '\_') || '%'
  end;
  v_user uuid := private.require_blog_writer();
  v_manager boolean := private.can_manage_blog();
begin
  return query
    select b.id, b.slug, b.title, b.status, b.publish_at, b.updated_at, b.author_name, c.slug,
      coalesce((select t.readers from public.blog_read_totals t where t.post_id = b.id), 0)::bigint, count(*) over ()
    from public.blog_posts b left join public.blog_categories c on c.id = b.category_id
    where (v_manager or b.author_id = v_user)
      and (p_status is null
        or (p_status = 'scheduled' and b.status = 'published' and b.publish_at > now())
        or (p_status = 'published' and b.status = 'published' and b.publish_at <= now())
        or (p_status not in ('scheduled', 'published') and b.status = p_status))
      and (v_pattern is null or b.title ilike v_pattern or b.body ilike v_pattern)
    order by b.updated_at desc, b.id
    limit greatest(least(coalesce(p_limit, 20), 50), 1)
    offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

-- A writer may open their own posts in any state, to see them; only drafts can be changed.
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
    'list_email', case when private.is_super_admin() then jsonb_build_object(
      'subscribers', (select count(*) from public.list_subscribers s where s.list_id = v_list.id and s.status = 'confirmed'),
      'has_address', v_list.mailing_address is not null,
      'per_day', private.setting_integer('bulk_email.max_recipients_per_day')) end
  );
end;
$$;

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
begin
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
      v_category, v_actor, coalesce(nullif(btrim(p_author_name), ''), 'Biqbaq'), btrim(coalesce(p_seo_title, '')), btrim(coalesce(p_seo_description, ''))
    )
    returning id into v_id;
    perform private.write_audit('blog.create', 'blog_post', v_id::text, null, jsonb_build_object('title', btrim(p_title)));
  else
    update public.blog_posts set
      title = btrim(p_title), excerpt = btrim(coalesce(p_excerpt, '')), body = btrim(coalesce(p_body, '')), content = p_content, category_id = v_category,
      author_name = coalesce(nullif(btrim(p_author_name), ''), 'Biqbaq'),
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

create or replace function public.authorize_blog_cover(p_post uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_post_writable(p_post);
  if not exists (select 1 from public.blog_posts where id = p_post and status <> 'archived') then
    raise exception 'POST_NOT_EDITABLE' using errcode = '55000';
  end if;
  return jsonb_build_object(
    'max_images', 1,
    'max_bytes', (select (value #>> '{}')::integer from public.platform_settings where key = 'media.max_image_bytes'),
    'max_dimension', (select (value #>> '{}')::integer from public.platform_settings where key = 'media.max_dimension'),
    'formats', (select value from public.platform_settings where key = 'media.allowed_formats')
  );
end;
$$;

create or replace function public.authorize_blog_image(p_post uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_post_writable(p_post);
  if not exists (select 1 from public.blog_posts where id = p_post and status <> 'archived') then
    raise exception 'POST_NOT_EDITABLE' using errcode = '55000';
  end if;
  if (select count(*) from public.media_assets where entity_type = 'blog_post' and entity_id = p_post) >= 30 then
    raise exception 'IMAGE_LIMIT_REACHED' using errcode = '55000';
  end if;
  return jsonb_build_object(
    'max_images', 30,
    'max_bytes', (select (value #>> '{}')::integer from public.platform_settings where key = 'media.max_image_bytes'),
    'max_dimension', (select (value #>> '{}')::integer from public.platform_settings where key = 'media.max_dimension'),
    'formats', (select value from public.platform_settings where key = 'media.allowed_formats')
  );
end;
$$;

create or replace function public.clear_blog_cover(p_post uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_post public.blog_posts;
begin
  perform private.require_post_writable(p_post);
  select * into v_post from public.blog_posts where id = p_post for update;
  if not found then
    raise exception 'POST_NOT_FOUND' using errcode = 'P0002';
  end if;
  if v_post.status = 'published' then
    raise exception 'COVER_NEEDED' using errcode = '55000';
  end if;
  update public.blog_posts set cover_public_id = null, cover_url = null where id = p_post;
  perform private.write_audit('blog.cover', 'blog_post', p_post::text, null, jsonb_build_object('removed', true));
  return v_post.cover_public_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- Who decides Blog Writer applications
-- ---------------------------------------------------------------------------

create function private.can_review_application(p_role text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_super_admin() or (p_role = 'blog_writer' and private.can_manage_blog());
$$;

revoke all on function private.can_review_application(text) from public;

-- Super Admin sees every application. A blog Co-admin sees only Blog Writer applications, and
-- not the applicants' email addresses, which stay with Super Admin.
create or replace function public.admin_list_role_applications(
  p_status text default null,
  p_role text default null,
  p_search text default null,
  p_applicant uuid default null,
  p_limit integer default 20,
  p_offset integer default 0
)
returns table (
  id uuid,
  applicant_id uuid,
  applicant_name text,
  applicant_email text,
  role_key text,
  status text,
  details jsonb,
  rejection_reason text,
  reviewer_name text,
  decided_at timestamptz,
  created_at timestamptz,
  total bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  -- Treats % and _ in a search as ordinary characters, not wildcards.
  v_pattern text := case when nullif(btrim(p_search), '') is null then null else
    '%' || replace(replace(replace(btrim(p_search), '\', '\\'), '%', '\%'), '_', '\_') || '%'
  end;
  v_super boolean := private.is_super_admin();
begin
  perform private.require_active_account();
  if not v_super and not private.can_review_application('blog_writer') then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;

  return query
    select
      a.id,
      a.applicant_id,
      p.display_name,
      case when v_super then u.email::text end,
      a.role_key,
      a.status,
      a.details,
      a.rejection_reason,
      r.display_name,
      a.decided_at,
      a.created_at,
      count(*) over ()
    from public.role_applications a
    join public.profiles p on p.id = a.applicant_id
    join auth.users u on u.id = a.applicant_id
    left join public.profiles r on r.id = a.reviewed_by
    where (v_super or a.role_key = 'blog_writer')
      and (p_status is null or a.status = p_status)
      and (p_role is null or a.role_key = p_role)
      and (p_applicant is null or a.applicant_id = p_applicant)
      and (
        v_pattern is null
        or p.display_name ilike v_pattern
        or (v_super and u.email ilike v_pattern)
        or a.details ->> 'business_name' ilike v_pattern
        or a.details ->> 'seller_name' ilike v_pattern
      )
    -- The waiting queue shows the oldest first. Other views show the newest first.
    order by
      case when p_status = 'pending' then a.created_at end asc,
      a.created_at desc,
      a.id
    limit greatest(least(coalesce(p_limit, 20), 100), 1)
    offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

-- Nobody but Super Admin decides their own application.
create function private.require_application_reviewer(p_application public.role_applications)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_active_account();
begin
  if not private.can_review_application(p_application.role_key)
    or (p_application.applicant_id = v_actor and not private.is_super_admin())
  then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  return v_actor;
end;
$$;

revoke all on function private.require_application_reviewer(public.role_applications) from public;

create or replace function public.reject_role_application(p_application_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_active_account();
  v_application public.role_applications;
begin
  select * into v_application from public.role_applications where id = p_application_id for update;
  if not found then
    if not private.is_super_admin() then
      raise exception 'NOT_AUTHORIZED' using errcode = '42501';
    end if;
    raise exception 'APPLICATION_NOT_PENDING' using errcode = '55000';
  end if;
  v_actor := private.require_application_reviewer(v_application);

  if nullif(btrim(p_reason), '') is null then
    raise exception 'REASON_REQUIRED' using errcode = '23514';
  end if;
  if v_application.status <> 'pending' then
    raise exception 'APPLICATION_NOT_PENDING' using errcode = '55000';
  end if;

  update public.role_applications
  set status = 'rejected', reviewed_by = v_actor, decided_at = now(), rejection_reason = btrim(p_reason)
  where id = p_application_id;

  perform private.write_audit('role_application.reject', 'role_application', p_application_id::text, btrim(p_reason),
    jsonb_build_object('role', v_application.role_key));
end;
$$;

create or replace function public.approve_role_application(p_application_id uuid, p_permissions text[] default '{}')
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_active_account();
  v_application public.role_applications;
  v_user_role uuid;
  v_seller uuid;
begin
  select * into v_application from public.role_applications
  where id = p_application_id for update;

  if not found then
    if not private.is_super_admin() then
      raise exception 'NOT_AUTHORIZED' using errcode = '42501';
    end if;
    raise exception 'APPLICATION_NOT_PENDING' using errcode = '55000';
  end if;
  v_actor := private.require_application_reviewer(v_application);
  if v_application.status <> 'pending' then
    raise exception 'APPLICATION_NOT_PENDING' using errcode = '55000';
  end if;

  perform private.check_admin_permissions(v_application.role_key, p_permissions);

  update public.role_applications
  set status = 'approved', reviewed_by = v_actor, decided_at = now()
  where id = p_application_id;

  insert into public.user_roles (user_id, role_key, status, granted_by, application_id)
  values (v_application.applicant_id, v_application.role_key, 'active', v_actor, p_application_id)
  on conflict (user_id, role_key) do update
    set status = 'active', granted_by = v_actor, application_id = p_application_id, status_reason = null
  returning id into v_user_role;

  delete from public.user_role_permissions where user_role_id = v_user_role;
  insert into public.user_role_permissions (user_role_id, permission_key, granted_by)
  select distinct v_user_role, key, v_actor from unnest(p_permissions) as requested(key);

  -- Approval is separate from identity verification, so every new shop starts
  -- unverified (PRD §4.3). Someone re-approved keeps their existing shop.
  if v_application.role_key = 'seller' then
    insert into public.sellers (owner_user_id, slug, name, city, country, category, description)
    values (
      v_application.applicant_id,
      private.unique_slug(v_application.details ->> 'business_name', 'public.sellers', 'seller'),
      left(btrim(v_application.details ->> 'business_name'), 150),
      left(btrim(v_application.details ->> 'city'), 100),
      'CA',
      v_application.details ->> 'category',
      left(coalesce(v_application.details ->> 'description', ''), 1000)
    )
    on conflict (owner_user_id) do nothing
    returning id into v_seller;

    if v_seller is not null then
      insert into public.seller_private (seller_id, contact_information)
      values (v_seller, v_application.details ->> 'contact_information');
    end if;
  end if;

  perform private.write_audit('role_application.approve', 'role_application', p_application_id::text, null,
    jsonb_build_object('role', v_application.role_key, 'permissions', coalesce(p_permissions, '{}'), 'seller', v_seller));

  return v_user_role;
end;
$$;

-- A new Blog Writer application also tells the Co-admins who can decide it.
create or replace function private.email_on_application_submitted()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid;
begin
  -- An address that can never receive mail is a test, because a real person could not have
  -- confirmed it. Without this, every test run would email the real Super Admin.
  if exists (
    select 1 from auth.users where id = new.applicant_id
      and email ~* '@(example\.(com|org|net)|[^@]+\.(test|example|invalid|localhost))$'
  ) then
    return null;
  end if;

  for v_admin in
    select r.user_id from public.user_roles r where r.role_key = 'super_admin' and r.status = 'active'
    union
    select r.user_id from public.user_roles r
    join public.profiles p on p.id = r.user_id and p.status = 'active'
    where new.role_key = 'blog_writer' and r.role_key = 'co_admin' and r.status = 'active' and r.user_id <> new.applicant_id
      and (exists (select 1 from public.user_role_permissions urp where urp.user_role_id = r.id and urp.permission_key = 'blog.manage')
        or exists (select 1 from public.role_permissions rp where rp.role_key = 'co_admin' and rp.permission_key = 'blog.manage'))
  loop
    perform private.enqueue_email(
      v_admin, 'application_received', jsonb_build_object('role', new.role_key),
      'application:' || new.id || ':received:' || v_admin
    );
  end loop;
  return null;
end;
$$;

revoke all on function private.email_on_application_submitted() from public;

-- ---------------------------------------------------------------------------
-- The sidebar
-- ---------------------------------------------------------------------------

-- Adds what the blog editor shows (blog_role), and the Applications page for blog Co-admins
-- (applications: 'all' for Super Admin, 'blog_writer' for them, with their waiting count).
create or replace function public.my_dashboard()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_roles text[];
  v_shop public.sellers;
  v_super boolean;
  v_blog_reviewer boolean;
  v_moderation boolean;
  v_today timestamptz := ((now() at time zone 'America/Toronto')::date::timestamp at time zone 'America/Toronto');
  v_month timestamptz := (date_trunc('month', now() at time zone 'America/Toronto') at time zone 'America/Toronto');
  v_list uuid;
  v_result jsonb;
begin
  if v_user is null then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  select coalesce(array_agg(role_key order by role_key), '{}') into v_roles
  from public.user_roles where user_id = v_user and status = 'active';
  v_super := 'super_admin' = any (v_roles);
  v_blog_reviewer := not v_super and private.can_review_application('blog_writer');
  select coalesce(bool_or(a.products or a.shops or a.publishing or a.vehicles), false) into v_moderation from public.my_moderation_access() a;
  select * into v_shop from public.sellers where owner_user_id = v_user and status = 'active';

  v_result := jsonb_build_object(
    'name', (select display_name from public.profiles where id = v_user),
    'roles', to_jsonb(v_roles),
    'access', jsonb_build_object(
      'super_admin', v_super,
      'moderation', v_moderation,
      'blog', public.my_blog_access(),
      'blog_role', public.my_blog_role(),
      'applications', case when v_super then 'all' when v_blog_reviewer then 'blog_writer' end,
      'pending_blog_applications', case when v_blog_reviewer then
        (select count(*) from public.role_applications where status = 'pending' and role_key = 'blog_writer' and applicant_id <> v_user) end,
      'ads', public.my_ads_access(),
      'on_behalf', private.can_act_for_sellers(),
      'shop', v_shop.id is not null and private.is_active_seller_owner(v_shop.id),
      'staff_shops', (select count(*) from public.seller_staff_memberships m join public.sellers s on s.id = m.seller_id
        where m.user_id = v_user and m.status = 'active' and s.status = 'active'),
      -- The shops a Co-seller works for, by name, for the sidebar (owner's request, 2026-11-18).
      'staff_shop_list', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) order by s.name), '[]'::jsonb)
        from public.seller_staff_memberships m join public.sellers s on s.id = m.seller_id
        where m.user_id = v_user and m.status = 'active' and s.status = 'active'),
      'referrals', 'marketer' = any (v_roles) or ('seller' = any (v_roles) and v_shop.id is not null)
    ),
    'counts', jsonb_build_object(
      'unread_conversations', public.unread_conversation_count(),
      'unread_notifications', public.unread_notification_count(),
      'favourites', (select count(*) from public.favourites where user_id = v_user)
    )
  );

  if v_shop.id is not null and private.is_active_seller_owner(v_shop.id) then
    select id into v_list from public.email_lists where seller_id = v_shop.id and enabled;
    v_result := v_result || jsonb_build_object('shop', jsonb_build_object(
      'id', v_shop.id,
      'name', v_shop.name,
      'slug', v_shop.slug,
      'products_live', (select count(*) from public.products where seller_id = v_shop.id and status = 'published' and deleted_at is null),
      'product_views', (select coalesce(sum(view_count), 0) from public.products where seller_id = v_shop.id and deleted_at is null),
      'cargo_live', (select count(*) from public.vehicle_listings where seller_id = v_shop.id and status = 'published' and deleted_at is null),
      'customer_emails', v_list is not null,
      'clients', (select count(*) from public.list_subscribers where list_id = v_list),
      'invoices_month', (select count(*) from public.invoices where list_id = v_list and created_at >= v_month),
      'invoiced_month_minor', (select coalesce(sum(total_minor), 0) from public.invoices where list_id = v_list and kind = 'invoice' and created_at >= v_month)
    ));
  end if;

  if v_super then
    v_result := v_result || jsonb_build_object('admin', jsonb_build_object(
      'pending_applications', (select count(*) from public.role_applications where status = 'pending'),
      'pending_verifications', (select count(*) from public.verification_requests where status = 'pending'),
      'accounts', (select count(*) from public.profiles where status = 'active'),
      'new_accounts_today', (select count(*) from public.profiles where created_at >= v_today),
      'active_shops', (select count(*) from public.sellers where status = 'active')
    ));
  end if;
  return v_result;
end;
$$;
