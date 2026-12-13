-- Portfolios (owner, 2026-12-10, Q-87). Any member can describe their studies, work, projects and
-- skills, and publish it: Biqbaq then serves a developer link (GET /api/v1/portfolios/{slug}) for
-- someone to build the member's own website from, and one plain page on Biqbaq to share. Biqbaq
-- does not build or host the member's own website. Off until Super Admin switches it on.
--
-- Privacy, enforced here: nothing is public until the member publishes; email and phone are
-- public only through their own switches, off by default; there is no street address, only a
-- city and province. Super Admin can hide a portfolio, with a reason, audited.

insert into public.platform_settings (key, value, description, is_public) values
  ('portfolio.enabled', 'false', 'Whether members can make and publish portfolios', true)
on conflict (key) do nothing;

-- A list of entries: an array of at most p_max objects, each with only the given keys, all text
-- (details up to 1,000 characters, the rest up to 200), web addresses https only, and the first
-- key filled in.
create function private.portfolio_items_ok(p_items jsonb, p_max integer, p_keys text[])
returns boolean
language sql
immutable
set search_path = ''
as $$
  select jsonb_typeof(p_items) = 'array'
    and jsonb_array_length(p_items) <= p_max
    and not exists (
      select 1 from jsonb_array_elements(p_items) e
      where jsonb_typeof(e) <> 'object'
        or coalesce(btrim(e ->> p_keys[1]), '') = ''
        or exists (
          select 1 from jsonb_each(e) kv
          where not (kv.key = any (p_keys))
            or jsonb_typeof(kv.value) <> 'string'
            or char_length(kv.value #>> '{}') > case when kv.key = 'details' then 1000 else 200 end
            or (kv.key = 'url' and (kv.value #>> '{}') <> '' and (kv.value #>> '{}') !~ '^https://[^\s<>"]+$')
        )
    );
$$;

create function private.portfolio_skills_ok(p_skills text[])
returns boolean
language sql
immutable
set search_path = ''
as $$
  select cardinality(p_skills) <= 40
    and not exists (select 1 from unnest(p_skills) s where s is null or btrim(s) = '' or char_length(s) > 40);
$$;

create table public.portfolios (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  slug text not null unique check (slug ~ '^[a-z0-9-]{1,120}$'),
  published boolean not null default false,
  published_at timestamptz,
  hidden_at timestamptz,
  hidden_reason text check (hidden_reason is null or char_length(hidden_reason) <= 500),
  headline text not null default '' check (char_length(headline) <= 120),
  about text not null default '' check (char_length(about) <= 2000),
  school text not null default '' check (char_length(school) <= 120),
  program text not null default '' check (char_length(program) <= 120),
  city text not null default '' check (char_length(city) <= 80),
  province text check (province in ('AB', 'BC', 'MB', 'NB', 'NL', 'NS', 'NT', 'NU', 'ON', 'PE', 'QC', 'SK', 'YT')),
  phone text check (phone ~ '^\+?[0-9 ()-]{7,20}$'),
  show_email boolean not null default false,
  show_phone boolean not null default false,
  links jsonb not null default '[]' check (private.portfolio_items_ok(links, 8, array['url', 'label'])),
  education jsonb not null default '[]' check (private.portfolio_items_ok(education, 10, array['school', 'program', 'start', 'end', 'details'])),
  experience jsonb not null default '[]' check (private.portfolio_items_ok(experience, 15, array['title', 'organisation', 'start', 'end', 'details'])),
  projects jsonb not null default '[]' check (private.portfolio_items_ok(projects, 15, array['name', 'url', 'details'])),
  certificates jsonb not null default '[]' check (private.portfolio_items_ok(certificates, 15, array['name', 'issuer', 'year', 'url'])),
  skills text[] not null default '{}' check (private.portfolio_skills_ok(skills)),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (not show_phone or phone is not null)
);
create trigger set_updated_at before update on public.portfolios
  for each row execute function private.set_updated_at();
alter table public.portfolios enable row level security;
revoke all on public.portfolios from public, anon, authenticated;

-- What visitors and the developer link may see: published, not hidden, active account, switched
-- on. Runs with its owner's rights, reading tables directly, as visitors may run no function.
create view public.public_portfolios as
  select f.slug,
    coalesce(nullif(btrim(p.display_name), ''), f.slug) as name,
    f.headline, f.about, f.school, f.program, f.city, f.province,
    case when f.show_email then u.email::text end as email,
    case when f.show_phone then f.phone end as phone,
    f.links, f.education, f.experience, f.projects, f.certificates, f.skills,
    f.published_at, f.updated_at
  from public.portfolios f
  join public.profiles p on p.id = f.user_id and p.status = 'active'
  join auth.users u on u.id = f.user_id
  where f.published
    and f.hidden_at is null
    and exists (select 1 from public.platform_settings s where s.key = 'portfolio.enabled' and s.value = 'true'::jsonb);

grant select on public.public_portfolios to anon, authenticated;

-- The signed-in member's portfolio, for their editor.
create function public.my_portfolio()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
begin
  return jsonb_build_object(
    'enabled', private.setting_is_on('portfolio.enabled'),
    'name', (select display_name from public.profiles where id = v_user),
    'email', (select email::text from auth.users where id = v_user),
    'portfolio', (select to_jsonb(f) - 'user_id' from public.portfolios f where f.user_id = v_user)
  );
end;
$$;

-- Saves the member's own portfolio (made on the first save). Every limit is checked by the table.
create function public.save_portfolio(p_data jsonb)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
  v_slug text;
  v_skills text[];
begin
  if not private.setting_is_on('portfolio.enabled') then
    raise exception 'PORTFOLIO_OFF' using errcode = '55000';
  end if;
  if jsonb_typeof(p_data) <> 'object' or jsonb_typeof(coalesce(p_data -> 'skills', '[]')) <> 'array' then
    raise exception 'INVALID_PORTFOLIO' using errcode = '22023';
  end if;
  v_skills := array(
    select btrim(s) from jsonb_array_elements_text(coalesce(p_data -> 'skills', '[]')) s where btrim(s) <> ''
  );

  insert into public.portfolios as f (
    user_id, slug, headline, about, school, program, city, province, phone, show_email, show_phone,
    links, education, experience, projects, certificates, skills
  ) values (
    v_user,
    private.unique_slug((select display_name from public.profiles where id = v_user), 'public.portfolios', 'portfolio'),
    btrim(coalesce(p_data ->> 'headline', '')),
    btrim(coalesce(p_data ->> 'about', '')),
    btrim(coalesce(p_data ->> 'school', '')),
    btrim(coalesce(p_data ->> 'program', '')),
    btrim(coalesce(p_data ->> 'city', '')),
    nullif(btrim(coalesce(p_data ->> 'province', '')), ''),
    nullif(btrim(coalesce(p_data ->> 'phone', '')), ''),
    coalesce((p_data ->> 'show_email')::boolean, false),
    coalesce((p_data ->> 'show_phone')::boolean, false),
    coalesce(p_data -> 'links', '[]'),
    coalesce(p_data -> 'education', '[]'),
    coalesce(p_data -> 'experience', '[]'),
    coalesce(p_data -> 'projects', '[]'),
    coalesce(p_data -> 'certificates', '[]'),
    v_skills
  )
  on conflict (user_id) do update set
    headline = excluded.headline, about = excluded.about, school = excluded.school, program = excluded.program,
    city = excluded.city, province = excluded.province, phone = excluded.phone,
    show_email = excluded.show_email, show_phone = excluded.show_phone,
    links = excluded.links, education = excluded.education, experience = excluded.experience,
    projects = excluded.projects, certificates = excluded.certificates, skills = excluded.skills
  returning f.slug into v_slug;
  return v_slug;
end;
$$;

-- Publishes or unpublishes it. Publishing needs a name and a headline.
create function public.set_portfolio_published(p_published boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
begin
  if p_published and not private.setting_is_on('portfolio.enabled') then
    raise exception 'PORTFOLIO_OFF' using errcode = '55000';
  end if;
  if not exists (select 1 from public.portfolios where user_id = v_user) then
    raise exception 'PORTFOLIO_NOT_FOUND' using errcode = 'P0002';
  end if;
  if p_published and coalesce(btrim((select display_name from public.profiles where id = v_user)), '') = '' then
    raise exception 'NAME_REQUIRED' using errcode = '23514';
  end if;
  if p_published and (select btrim(headline) from public.portfolios where user_id = v_user) = '' then
    raise exception 'HEADLINE_REQUIRED' using errcode = '23514';
  end if;
  update public.portfolios
  set published = p_published, published_at = case when p_published then coalesce(published_at, now()) else published_at end
  where user_id = v_user;
end;
$$;

-- Deletes the member's own portfolio.
create function public.delete_my_portfolio()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
begin
  delete from public.portfolios where user_id = v_user;
end;
$$;

-- Super Admin: every portfolio, and hiding one (with a reason) or showing it again. Audited.
create function public.admin_list_portfolios(p_search text default null, p_limit integer default 20, p_offset integer default 0)
returns table (user_id uuid, slug text, name text, email text, published boolean, hidden_at timestamptz, hidden_reason text, updated_at timestamptz, total bigint)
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
  return query
    select f.user_id, f.slug, p.display_name, u.email::text, f.published, f.hidden_at, f.hidden_reason, f.updated_at, count(*) over ()
    from public.portfolios f
    join public.profiles p on p.id = f.user_id
    join auth.users u on u.id = f.user_id
    where v_pattern is null or p.display_name ilike v_pattern or u.email ilike v_pattern or f.slug ilike v_pattern
    order by f.updated_at desc, f.user_id
    limit greatest(least(coalesce(p_limit, 20), 50), 1)
    offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

create function public.admin_set_portfolio_hidden(p_user uuid, p_hidden boolean, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_super_admin();
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if p_hidden and v_reason is null then
    raise exception 'REASON_REQUIRED' using errcode = '23514';
  end if;
  update public.portfolios
  set hidden_at = case when p_hidden then now() end, hidden_reason = case when p_hidden then left(v_reason, 500) end
  where user_id = p_user;
  if not found then
    raise exception 'PORTFOLIO_NOT_FOUND' using errcode = 'P0002';
  end if;
  perform private.write_audit(case when p_hidden then 'portfolio.hide' else 'portfolio.restore' end, 'portfolio', p_user::text, v_reason);
end;
$$;

-- Super Admin's Public links page (Q-88) lists portfolio links too.
create or replace function public.admin_list_public_links(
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
  if p_kind is not null and p_kind not in ('shop', 'writer', 'portfolio') then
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
      union all
      -- A portfolio's link works while it is published, not hidden, on an active account, and
      -- portfolios are switched on (Q-87).
      select 'portfolio', f.slug, coalesce(nullif(btrim(p.display_name), ''), f.slug), p.display_name, u.email::text,
        exists (select 1 from public.public_portfolios pp where pp.slug = f.slug)
      from public.portfolios f
      join public.profiles p on p.id = f.user_id
      join auth.users u on u.id = f.user_id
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


-- The dashboard knows whether portfolios are on, for the menu.
CREATE OR REPLACE FUNCTION public.my_dashboard()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
      -- Reward points (PRD §13A, Q-79): whether the programme is on, and whether this person has points.
      'rewards_enabled', private.setting_is_on('rewards.enabled'),
      'portfolio_enabled', private.setting_is_on('portfolio.enabled'),
      'rewards_member', exists (select 1 from public.reward_members where user_id = v_user)
        or exists (select 1 from public.reward_ledger where user_id = v_user and wallet = 'bonus'),
      -- Marketers see their bonus on Referrals while the bonus is on (Q-82).
      'marketer_bonus', 'marketer' = any (v_roles) and private.setting_is_on('rewards.marketer_bonus_enabled'),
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
      'invoiced_month_minor', (select coalesce(sum(total_minor), 0) from public.invoices where list_id = v_list and kind = 'invoice' and created_at >= v_month),
      -- Waiting claims and waiting point uses together (stage 3).
      'points_claims', private.shop_points_waiting(v_shop.id),
      -- Only grocery shops take points claims (owner, 2026-11-28).
      'grocery', v_shop.category = 'food'
    ));
  end if;

  if v_super then
    v_result := v_result || jsonb_build_object('admin', jsonb_build_object(
      'pending_applications', (select count(*) from public.role_applications where status = 'pending'),
      'pending_verifications', (select count(*) from public.verification_requests where status = 'pending'),
      'accounts', (select count(*) from public.profiles where status = 'active'),
      'new_accounts_today', (select count(*) from public.profiles where created_at >= v_today),
      'active_shops', (select count(*) from public.sellers where status = 'active'),
      'flagged_reward_claims', (select count(*) from public.reward_claims where status = 'flagged')
    ));
  end if;
  return v_result;
end;
$function$;

revoke execute on function private.portfolio_items_ok(jsonb, integer, text[]) from public;
revoke execute on function private.portfolio_skills_ok(text[]) from public;
revoke execute on function public.my_portfolio() from public, anon;
grant execute on function public.my_portfolio() to authenticated;
revoke execute on function public.save_portfolio(jsonb) from public, anon;
grant execute on function public.save_portfolio(jsonb) to authenticated;
revoke execute on function public.set_portfolio_published(boolean) from public, anon;
grant execute on function public.set_portfolio_published(boolean) to authenticated;
revoke execute on function public.delete_my_portfolio() from public, anon;
grant execute on function public.delete_my_portfolio() to authenticated;
revoke execute on function public.admin_list_portfolios(text, integer, integer) from public, anon;
grant execute on function public.admin_list_portfolios(text, integer, integer) to authenticated;
revoke execute on function public.admin_set_portfolio_hidden(uuid, boolean, text) from public, anon;
grant execute on function public.admin_set_portfolio_hidden(uuid, boolean, text) to authenticated;
