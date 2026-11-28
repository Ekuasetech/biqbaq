-- A public API link for each Blog Writer (owner's request, 2026-11-28, Q-73), so they can show
-- their posts on their own website: GET /api/v1/writers/{writerSlug}/posts. The owner decided:
--   - It returns each published post's summary, cover, date, category, tags and reading time,
--     with a link to the full post on Biqbaq, never the article itself, so Biqbaq stays the
--     original and readers click through.
--   - The address is made from the writer's name when they are first approved, and never changes.
--   - It works for every active Blog Writer, with no switch. A suspended or removed writer's
--     address answers as not found.

create table public.blog_writers (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  slug text not null unique check (slug ~ '^[a-z0-9-]{1,120}$'),
  created_at timestamptz not null default now()
);

alter table public.blog_writers enable row level security;
revoke all on public.blog_writers from public, anon, authenticated;

-- Made once, the first time the role becomes active. Kept afterwards, so a writer who is
-- suspended and restored keeps the same address.
create function private.create_blog_writer_address()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.role_key = 'blog_writer' and new.status = 'active' then
    insert into public.blog_writers (user_id, slug)
    values (new.user_id, private.unique_slug(
      (select display_name from public.profiles where id = new.user_id), 'public.blog_writers', 'writer'))
    on conflict (user_id) do nothing;
  end if;
  return null;
end;
$$;

revoke all on function private.create_blog_writer_address() from public;

create trigger create_blog_writer_address after insert or update of status, role_key on public.user_roles
  for each row execute function private.create_blog_writer_address();

-- Writers approved before this change.
insert into public.blog_writers (user_id, slug)
select r.user_id, private.unique_slug(p.display_name, 'public.blog_writers', 'writer')
from public.user_roles r join public.profiles p on p.id = r.user_id
where r.role_key = 'blog_writer' and r.status = 'active'
on conflict (user_id) do nothing;

-- Writers whose address works: an active role on an active account. Runs with its owner's
-- rights, so visitors read these columns and nothing else.
create view public.public_blog_writers as
  select w.slug, nullif(btrim(p.display_name), '') as name
  from public.blog_writers w
  join public.profiles p on p.id = w.user_id and p.status = 'active'
  where exists (
    select 1 from public.user_roles r
    where r.user_id = w.user_id and r.role_key = 'blog_writer' and r.status = 'active'
  );

-- A working writer's live posts, with only what the API returns: no article text.
create view public.public_writer_posts as
  select
    w.slug as writer_slug,
    b.id, b.slug, b.title, b.excerpt, b.cover_url, b.author_name,
    b.publish_at as published_at, b.updated_at,
    c.slug as category_slug, c.name_en as category_name_en, c.name_fr as category_name_fr,
    greatest(1, ceil(cardinality(regexp_split_to_array(btrim(b.body), '\s+')) / 200.0))::integer as read_minutes,
    coalesce((
      select jsonb_agg(jsonb_build_object('slug', tg.slug, 'name', tg.name) order by tg.name)
      from public.blog_post_tags pt join public.blog_tags tg on tg.id = pt.tag_id where pt.post_id = b.id
    ), '[]'::jsonb) as tags
  from public.blog_posts b
  join public.blog_writers w on w.user_id = b.author_id
  join public.public_blog_writers pw on pw.slug = w.slug
  left join public.blog_categories c on c.id = b.category_id
  where b.status = 'published' and b.publish_at <= now();

grant select on public.public_blog_writers, public.public_writer_posts to anon, authenticated;

-- The signed-in writer's own address, for their Blog page. Null for anyone else.
create function public.my_blog_writer_slug()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select w.slug from public.blog_writers w
  where w.user_id = auth.uid() and private.has_active_role('blog_writer');
$$;

revoke execute on function public.my_blog_writer_slug() from public, anon;
grant execute on function public.my_blog_writer_slug() to authenticated;
