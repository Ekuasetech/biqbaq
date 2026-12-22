-- Portfolios, step 3 (Q-87): one resume per member, a PDF of up to 2 MB, in a private bucket.
-- The server gives the member a one-time link to upload it to a holding place ({user}/pending.pdf),
-- checks it really is a PDF, then moves it to its own name and records it here. It is private until
-- the member makes it public, after a warning; a new file starts private again. Public downloads go
-- through a link that expires after 60 seconds, checked again on every download.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('portfolio-resumes', 'portfolio-resumes', false, 2097152, array['application/pdf'])
on conflict (id) do nothing;

alter table public.portfolios
  add column resume_path text check (resume_path ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.pdf$'),
  add column resume_public boolean not null default false,
  add column resume_updated_at timestamptz,
  add check (not resume_public or resume_path is not null);

-- Visitors learn only whether a public resume exists, never where it is stored.
create or replace view public.public_portfolios as
  select f.slug,
    coalesce(nullif(btrim(p.display_name), ''), f.slug) as name,
    f.headline, f.about, f.school, f.program, f.city, f.province,
    case when f.show_email then u.email::text end as email,
    case when f.show_phone then f.phone end as phone,
    f.links, f.education, f.experience, f.projects, f.certificates, f.skills,
    f.published_at, f.updated_at,
    (f.resume_public and f.resume_path is not null) as resume
  from public.portfolios f
  join public.profiles p on p.id = f.user_id and p.status = 'active'
  join auth.users u on u.id = f.user_id
  where f.published
    and f.hidden_at is null
    and exists (select 1 from public.platform_settings s where s.key = 'portfolio.enabled' and s.value = 'true'::jsonb);

-- Whether the signed-in member may upload a resume now: switched on, active account, a saved
-- portfolio. The server asks this as the member before giving out an upload link.
create function public.prepare_portfolio_resume()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
begin
  if not private.setting_is_on('portfolio.enabled') then
    raise exception 'PORTFOLIO_OFF' using errcode = '55000';
  end if;
  if not exists (select 1 from public.portfolios where user_id = v_user) then
    raise exception 'PORTFOLIO_NOT_FOUND' using errcode = 'P0002';
  end if;
end;
$$;

-- Makes the member's resume public or private. Making it public needs a resume and the switch on.
create function public.set_portfolio_resume_public(p_public boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
begin
  if p_public and not private.setting_is_on('portfolio.enabled') then
    raise exception 'PORTFOLIO_OFF' using errcode = '55000';
  end if;
  if not exists (select 1 from public.portfolios where user_id = v_user and (resume_path is not null or not p_public)) then
    raise exception 'RESUME_NOT_FOUND' using errcode = 'P0002';
  end if;
  update public.portfolios set resume_public = p_public where user_id = v_user;
end;
$$;

-- Server only: records the checked file as the member's resume, private, and returns the old
-- file's name for the server to delete.
create function public.record_portfolio_resume(p_user uuid, p_path text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old text;
begin
  if p_path is null or split_part(p_path, '/', 1) <> p_user::text
    or not exists (select 1 from storage.objects where bucket_id = 'portfolio-resumes' and name = p_path) then
    raise exception 'RESUME_NOT_FOUND' using errcode = 'P0002';
  end if;
  select resume_path into v_old from public.portfolios where user_id = p_user for update;
  if not found then
    raise exception 'PORTFOLIO_NOT_FOUND' using errcode = 'P0002';
  end if;
  update public.portfolios
  set resume_path = p_path, resume_public = false, resume_updated_at = now()
  where user_id = p_user;
  return nullif(v_old, p_path);
end;
$$;

-- Server only: forgets the member's resume and returns its file name for the server to delete.
create function public.forget_portfolio_resume(p_user uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old text;
begin
  select resume_path into v_old from public.portfolios where user_id = p_user for update;
  update public.portfolios set resume_path = null, resume_public = false, resume_updated_at = null where user_id = p_user;
  return v_old;
end;
$$;

-- Server only: where a published portfolio's public resume is stored, or null. Checked again on
-- every download, so unpublishing, hiding or making it private stops new downloads at once.
create function public.public_portfolio_resume(p_slug text)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select f.resume_path
  from public.portfolios f
  join public.public_portfolios v on v.slug = f.slug
  where f.slug = p_slug and v.resume;
$$;

-- Server only: where the member's own resume is stored, for them to look at it.
create function public.my_portfolio_resume_path(p_user uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select resume_path from public.portfolios where user_id = p_user;
$$;

-- Deleting a portfolio with a resume goes through the server, which deletes the file first.
create or replace function public.delete_my_portfolio()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
begin
  if exists (select 1 from public.portfolios where user_id = v_user and resume_path is not null) then
    raise exception 'RESUME_FIRST' using errcode = '55000';
  end if;
  delete from public.portfolios where user_id = v_user;
end;
$$;

revoke execute on function public.prepare_portfolio_resume() from public, anon;
grant execute on function public.prepare_portfolio_resume() to authenticated;
revoke execute on function public.set_portfolio_resume_public(boolean) from public, anon;
grant execute on function public.set_portfolio_resume_public(boolean) to authenticated;
revoke execute on function public.record_portfolio_resume(uuid, text) from public, anon, authenticated;
revoke execute on function public.forget_portfolio_resume(uuid) from public, anon, authenticated;
revoke execute on function public.public_portfolio_resume(text) from public, anon, authenticated;
revoke execute on function public.my_portfolio_resume_path(uuid) from public, anon, authenticated;
grant execute on function public.record_portfolio_resume(uuid, text) to service_role;
grant execute on function public.forget_portfolio_resume(uuid) to service_role;
grant execute on function public.public_portfolio_resume(text) to service_role;
grant execute on function public.my_portfolio_resume_path(uuid) to service_role;
