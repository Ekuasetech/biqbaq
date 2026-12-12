-- Super Admin's list of developer links (owner's request, 2026-12-12, Q-88): every shop's product
-- API link and every Blog Writer's posts API link, with who they belong to and whether the link
-- works now. Members without a link are not listed. Portfolio links join this list once built.

create function public.admin_list_public_links(
  p_search text default null,
  p_kind text default null,
  p_limit integer default 20,
  p_offset integer default 0
)
returns table (
  kind text,
  slug text,
  name text,
  owner_name text,
  owner_email text,
  working boolean,
  total bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_pattern text := case when nullif(btrim(p_search), '') is null then null else
    '%' || replace(replace(replace(btrim(p_search), '\', '\\'), '%', '\%'), '_', '\_') || '%'
  end;
begin
  perform private.require_super_admin();
  if p_kind is not null and p_kind not in ('shop', 'writer') then
    raise exception 'INVALID_KIND' using errcode = '22023';
  end if;
  return query
    with links as (
      -- A shop's link works while the shop is active (the public API's own rule).
      select 'shop'::text as kind, s.slug, s.name, p.display_name as owner_name, u.email::text as owner_email,
        s.status = 'active' as working
      from public.sellers s
      join public.profiles p on p.id = s.owner_user_id
      join auth.users u on u.id = s.owner_user_id
      union all
      -- A writer's link works while their role and account are active.
      select 'writer', w.slug, coalesce(nullif(btrim(p.display_name), ''), w.slug), p.display_name, u.email::text,
        exists (select 1 from public.public_blog_writers pw where pw.slug = w.slug)
      from public.blog_writers w
      join public.profiles p on p.id = w.user_id
      join auth.users u on u.id = w.user_id
    )
    select l.kind, l.slug, l.name, l.owner_name, l.owner_email, l.working, count(*) over ()
    from links l
    where (p_kind is null or l.kind = p_kind)
      and (v_pattern is null or l.name ilike v_pattern or l.slug ilike v_pattern
        or l.owner_name ilike v_pattern or l.owner_email ilike v_pattern)
    order by lower(l.name), l.kind, l.slug
    limit greatest(least(coalesce(p_limit, 20), 50), 1)
    offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

revoke execute on function public.admin_list_public_links(text, text, integer, integer) from public, anon;
grant execute on function public.admin_list_public_links(text, text, integer, integer) to authenticated;
