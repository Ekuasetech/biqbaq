-- The AI blog writer (owner's request, 2026-12-23, Q-92). Once a week (Monday 9:00 Toronto time
-- by default) the jobs worker takes the next topic from Super Admin's list, has an AI write the
-- article and draw its cover, saves the post and, in automatic mode, publishes it, which emails
-- it to confirmed subscribers through the existing blog email (Q-68).
--
-- The owner chose free only: Cloudflare Workers AI's free daily allowance (10,000 "neurons"),
-- with no billing method on the Cloudflare account, so nothing can be charged. Each run records
-- the neurons it used; the worker stops before a call that would pass Super Admin's daily limit.
--
-- Everything here is Super Admin's, through the functions below. The worker uses the server's
-- service role, and its functions are granted to nobody else.

create table public.blog_ai_settings (
  id boolean primary key default true check (id),
  enabled boolean not null default false,
  -- auto: published when its checks pass. review: always kept as a draft for Super Admin.
  mode text not null default 'auto' check (mode in ('auto', 'review')),
  -- ISO day of the week, 1 = Monday.
  weekday integer not null default 1 check (weekday between 1 and 7),
  hour integer not null default 9 check (hour between 0 and 23),
  time_zone text not null default 'America/Toronto',
  text_model text not null default '@cf/openai/gpt-oss-120b'
    check (text_model in ('@cf/openai/gpt-oss-120b', '@cf/openai/gpt-oss-20b', '@cf/meta/llama-3.3-70b-instruct-fp8-fast')),
  image_model text not null default '@cf/black-forest-labs/flux-1-schnell'
    check (image_model in ('@cf/black-forest-labs/flux-1-schnell')),
  -- Half of Cloudflare's free 10,000 a day by default; never more than all of it.
  daily_neuron_limit integer not null default 5000 check (daily_neuron_limit between 100 and 10000),
  author_name text not null default 'Biqbaq' check (char_length(btrim(author_name)) between 1 and 100),
  -- Used when a topic has no category of its own. A post cannot be published without one.
  category_id uuid references public.blog_categories (id) on delete set null,
  email_list boolean not null default true,
  updated_by uuid references public.profiles (id) on delete set null,
  updated_at timestamptz not null default now()
);
insert into public.blog_ai_settings (id) values (true);
create trigger set_updated_at before update on public.blog_ai_settings
  for each row execute function private.set_updated_at();

create table public.blog_topics (
  id uuid primary key default gen_random_uuid(),
  topic text not null check (char_length(btrim(topic)) between 3 and 200),
  -- What the article should say or who it is for.
  angle text not null default '' check (char_length(angle) <= 500),
  keywords text[] not null default '{}' check (cardinality(keywords) <= 10),
  category_id uuid references public.blog_categories (id) on delete set null,
  -- Higher goes first; then the oldest.
  priority integer not null default 0 check (priority between 0 and 100),
  status text not null default 'queued' check (status in ('queued', 'used', 'skipped')),
  used_at timestamptz,
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index blog_topics_next on public.blog_topics (priority desc, created_at) where status = 'queued';
create trigger set_updated_at before update on public.blog_topics
  for each row execute function private.set_updated_at();

create table public.blog_ai_runs (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('weekly', 'manual')),
  -- One weekly run per week, such as 2026-W52, in Super Admin's time zone.
  week_key text unique,
  topic_id uuid references public.blog_topics (id) on delete set null,
  -- Kept, so the history still reads after a topic is deleted.
  topic text,
  status text not null default 'queued' check (status in ('queued', 'running', 'published', 'draft', 'failed')),
  -- The next stage to do: text (write and save), image, publish; done at the end.
  stage text not null default 'text' check (stage in ('text', 'image', 'publish', 'done')),
  -- Each stage's outcome, such as {"text": {"status": "done", "at": "..."}, "image": {"status": "failed", "error": "..."}}.
  stages jsonb not null default '{}'::jsonb,
  attempts integer not null default 0,
  max_attempts integer not null default 3,
  run_at timestamptz not null default now(),
  locked_until timestamptz,
  error text check (char_length(error) <= 500),
  -- Why the article was kept as a draft, such as TOO_SHORT or DUPLICATE_TITLE.
  issues text[] not null default '{}',
  post_id uuid references public.blog_posts (id) on delete set null,
  requested_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
create index blog_ai_runs_ready on public.blog_ai_runs (run_at) where status in ('queued', 'running');
create index blog_ai_runs_recent on public.blog_ai_runs (created_at desc);

-- Each paid-for-in-neurons call, counted against the day (UTC, as Cloudflare counts it).
create table public.blog_ai_usage (
  id uuid primary key default gen_random_uuid(),
  run_id uuid references public.blog_ai_runs (id) on delete set null,
  kind text not null check (kind in ('text', 'image')),
  model text not null,
  neurons numeric(10, 2) not null check (neurons >= 0),
  input_tokens integer,
  output_tokens integer,
  created_at timestamptz not null default now()
);
create index blog_ai_usage_day on public.blog_ai_usage (created_at);

-- Posts the AI wrote, so they can be told apart.
alter table public.blog_posts add column written_by_ai boolean not null default false;

-- Server and Super Admin's functions only: no policies, so no direct reading or writing.
alter table public.blog_ai_settings enable row level security;
alter table public.blog_topics enable row level security;
alter table public.blog_ai_runs enable row level security;
alter table public.blog_ai_usage enable row level security;
revoke all on public.blog_ai_settings, public.blog_topics, public.blog_ai_runs, public.blog_ai_usage from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create function private.blog_ai_neurons_today()
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(neurons), 0) from public.blog_ai_usage
  where created_at >= (date_trunc('day', now() at time zone 'UTC') at time zone 'UTC');
$$;
revoke all on function private.blog_ai_neurons_today() from public;

-- Tells Super Admins, on the bell and by email, that a run needs them. "product" is the title
-- or the topic.
create function private.blog_ai_tell_admins(p_run uuid, p_subject text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid;
begin
  for v_admin in
    select r.user_id from public.user_roles r join public.profiles p on p.id = r.user_id and p.status = 'active'
    where r.role_key = 'super_admin' and r.status = 'active'
  loop
    perform private.enqueue_email(v_admin, 'blog_ai_attention', jsonb_build_object('product', left(coalesce(p_subject, 'AI article'), 200)),
      'blog_ai:' || p_run || ':' || v_admin || ':' || gen_random_uuid());
  end loop;
end;
$$;
revoke all on function private.blog_ai_tell_admins(uuid, text) from public;

create function private.blog_ai_mark(p_run uuid, p_stage text, p_status text, p_error text default null)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.blog_ai_runs
  set stages = stages || jsonb_build_object(p_stage, jsonb_strip_nulls(jsonb_build_object('status', p_status, 'at', now(), 'error', left(p_error, 300))))
  where id = p_run;
$$;
revoke all on function private.blog_ai_mark(uuid, text, text, text) from public;

-- ---------------------------------------------------------------------------
-- Super Admin
-- ---------------------------------------------------------------------------

-- Everything the AI writer screen shows.
create function public.admin_blog_ai_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_settings public.blog_ai_settings;
begin
  perform private.require_super_admin();
  select * into v_settings from public.blog_ai_settings;
  return jsonb_build_object(
    'settings', to_jsonb(v_settings) - 'id' - 'updated_by' - 'category_id'
      || jsonb_build_object('category', (select slug from public.blog_categories where id = v_settings.category_id)),
    'topics', coalesce((
      select jsonb_agg(jsonb_build_object('id', t.id, 'topic', t.topic, 'angle', t.angle, 'keywords', to_jsonb(t.keywords),
        'category', c.slug, 'priority', t.priority, 'status', t.status, 'used_at', t.used_at, 'created_at', t.created_at)
        order by (t.status = 'queued') desc, t.priority desc, t.created_at)
      from public.blog_topics t left join public.blog_categories c on c.id = t.category_id), '[]'::jsonb),
    'runs', coalesce((
      select jsonb_agg(x.row order by x.created_at desc) from (
        select r.created_at, jsonb_build_object('id', r.id, 'kind', r.kind, 'topic', r.topic, 'status', r.status, 'stage', r.stage,
          'stages', r.stages, 'attempts', r.attempts, 'error', r.error, 'issues', to_jsonb(r.issues), 'run_at', r.run_at,
          'created_at', r.created_at, 'finished_at', r.finished_at,
          'neurons', (select coalesce(sum(u.neurons), 0) from public.blog_ai_usage u where u.run_id = r.id),
          'post', case when p.id is not null then jsonb_build_object('id', p.id, 'slug', p.slug, 'title', p.title, 'status', p.status) end) as row
        from public.blog_ai_runs r left join public.blog_posts p on p.id = r.post_id
        order by r.created_at desc limit 20) x), '[]'::jsonb),
    'neurons_today', private.blog_ai_neurons_today(),
    'manual_left_today', greatest(3 - (select count(*) from public.blog_ai_runs
      where kind = 'manual' and created_at >= (date_trunc('day', now() at time zone 'UTC') at time zone 'UTC')), 0),
    'busy', exists (select 1 from public.blog_ai_runs where status in ('queued', 'running'))
  );
end;
$$;

create function public.admin_save_blog_ai_settings(
  p_enabled boolean,
  p_mode text,
  p_weekday integer,
  p_hour integer,
  p_time_zone text,
  p_text_model text,
  p_daily_neuron_limit integer,
  p_author_name text,
  p_category text,
  p_email_list boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_super_admin();
  v_old public.blog_ai_settings;
  v_category uuid;
begin
  if p_enabled is null or p_email_list is null or p_mode is null or p_mode not in ('auto', 'review')
    or p_weekday is null or p_weekday not between 1 and 7 or p_hour is null or p_hour not between 0 and 23
    or p_daily_neuron_limit is null or p_daily_neuron_limit not between 100 and 10000
    or p_text_model is null or p_text_model not in ('@cf/openai/gpt-oss-120b', '@cf/openai/gpt-oss-20b', '@cf/meta/llama-3.3-70b-instruct-fp8-fast')
    or nullif(btrim(coalesce(p_author_name, '')), '') is null or char_length(btrim(p_author_name)) > 100 then
    raise exception 'DETAILS_INVALID' using errcode = '23514';
  end if;
  if p_time_zone is null or not exists (select 1 from pg_catalog.pg_timezone_names where name = p_time_zone) then
    raise exception 'TIME_ZONE_INVALID' using errcode = '23514';
  end if;
  if p_category is not null then
    select id into v_category from public.blog_categories where slug = p_category;
    if not found then
      raise exception 'CATEGORY_NOT_FOUND' using errcode = '23514';
    end if;
  end if;
  select * into v_old from public.blog_ai_settings for update;
  update public.blog_ai_settings set enabled = p_enabled, mode = p_mode, weekday = p_weekday, hour = p_hour, time_zone = p_time_zone,
    text_model = p_text_model, daily_neuron_limit = p_daily_neuron_limit, author_name = btrim(p_author_name),
    category_id = v_category, email_list = p_email_list, updated_by = v_actor
  -- The one row. A WHERE clause is required: requests from the site may not update without one.
  where id;
  perform private.write_audit('blog_ai.settings', 'blog_ai_settings', 'blog_ai', null,
    jsonb_build_object('old', to_jsonb(v_old) - 'id' - 'updated_by' - 'updated_at',
      'new', (select to_jsonb(s) - 'id' - 'updated_by' - 'updated_at' from public.blog_ai_settings s)));
end;
$$;

-- The on/off switch at the top of the screen. Saved on its own, so turning the writer on or off
-- never resends (or overwrites) the rest of the settings.
create function public.admin_set_blog_ai_enabled(p_enabled boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_super_admin();
  v_was boolean;
begin
  if p_enabled is null then
    raise exception 'DETAILS_INVALID' using errcode = '23514';
  end if;
  select enabled into v_was from public.blog_ai_settings for update;
  if v_was = p_enabled then
    return;
  end if;
  update public.blog_ai_settings set enabled = p_enabled, updated_by = v_actor
  -- The one row. A WHERE clause is required: requests from the site may not update without one.
  where id;
  perform private.write_audit(case when p_enabled then 'blog_ai.turned_on' else 'blog_ai.turned_off' end,
    'blog_ai_settings', 'blog_ai', null, jsonb_build_object('enabled', p_enabled));
end;
$$;

create function public.admin_save_blog_topic(p_id uuid, p_topic text, p_angle text, p_keywords text[], p_category text, p_priority integer)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_super_admin();
  v_category uuid;
  v_keywords text[] := array(select btrim(k) from unnest(coalesce(p_keywords, '{}')) k where btrim(k) <> '');
  v_id uuid := p_id;
begin
  if char_length(btrim(coalesce(p_topic, ''))) not between 3 and 200 or char_length(coalesce(p_angle, '')) > 500
    or cardinality(v_keywords) > 10 or exists (select 1 from unnest(v_keywords) k where char_length(k) > 40)
    or coalesce(p_priority, 0) not between 0 and 100 then
    raise exception 'DETAILS_INVALID' using errcode = '23514';
  end if;
  if p_category is not null then
    select id into v_category from public.blog_categories where slug = p_category;
    if not found then
      raise exception 'CATEGORY_NOT_FOUND' using errcode = '23514';
    end if;
  end if;
  if v_id is null then
    insert into public.blog_topics (topic, angle, keywords, category_id, priority, created_by)
    values (btrim(p_topic), btrim(coalesce(p_angle, '')), v_keywords, v_category, coalesce(p_priority, 0), v_actor)
    returning id into v_id;
  else
    update public.blog_topics set topic = btrim(p_topic), angle = btrim(coalesce(p_angle, '')), keywords = v_keywords,
      category_id = v_category, priority = coalesce(p_priority, 0)
    where id = v_id;
    if not found then
      raise exception 'TOPIC_NOT_FOUND' using errcode = 'P0002';
    end if;
  end if;
  perform private.write_audit('blog_ai.topic', 'blog_topic', v_id::text, null, jsonb_build_object('topic', btrim(p_topic)));
  return v_id;
end;
$$;

-- Many topics at once, one per line, sharing a category and a priority. Blank lines are ignored;
-- a topic already waiting (or repeated in the paste) is skipped rather than added twice. They keep
-- the order they were pasted in, so with equal priority the first line is written first.
create function public.admin_add_blog_topics(p_topics text[], p_category text, p_priority integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_super_admin();
  v_category uuid;
  v_lines text[] := array(select btrim(t) from unnest(coalesce(p_topics, '{}')) with ordinality u(t, n) where btrim(t) <> '' order by n);
  v_added integer;
begin
  if cardinality(v_lines) not between 1 and 100 or coalesce(p_priority, 0) not between 0 and 100
    or exists (select 1 from unnest(v_lines) t where char_length(t) not between 3 and 200) then
    raise exception 'DETAILS_INVALID' using errcode = '23514';
  end if;
  if p_category is not null then
    select id into v_category from public.blog_categories where slug = p_category;
    if not found then
      raise exception 'CATEGORY_NOT_FOUND' using errcode = '23514';
    end if;
  end if;
  with lines as (
    select t, n, row_number() over (partition by lower(t) order by n) as copy
    from unnest(v_lines) with ordinality u(t, n)
  ), added as (
    insert into public.blog_topics (topic, category_id, priority, created_by, created_at)
    select t, v_category, coalesce(p_priority, 0), v_actor, now() + n * interval '1 microsecond'
    from lines
    where copy = 1 and not exists (select 1 from public.blog_topics b where b.status = 'queued' and lower(b.topic) = lower(lines.t))
    order by n
    returning 1
  )
  select count(*) into v_added from added;
  perform private.write_audit('blog_ai.topics_added', 'blog_topic', 'bulk', null,
    jsonb_build_object('added', v_added, 'skipped', cardinality(v_lines) - v_added));
  return jsonb_build_object('added', v_added, 'skipped', cardinality(v_lines) - v_added);
end;
$$;

-- Skipped topics wait aside; queued ones are written in turn. A used topic can be queued again.
create function public.admin_set_blog_topic_status(p_id uuid, p_status text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_super_admin();
  if p_status is null or p_status not in ('queued', 'skipped') then
    raise exception 'DETAILS_INVALID' using errcode = '23514';
  end if;
  update public.blog_topics set status = p_status where id = p_id;
  if not found then
    raise exception 'TOPIC_NOT_FOUND' using errcode = 'P0002';
  end if;
  perform private.write_audit(case p_status when 'queued' then 'blog_ai.topic_queued' else 'blog_ai.topic_skipped' end,
    'blog_topic', p_id::text, null, '{}'::jsonb);
end;
$$;

create function public.admin_delete_blog_topic(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_topic text;
begin
  perform private.require_super_admin();
  delete from public.blog_topics where id = p_id returning topic into v_topic;
  if not found then
    raise exception 'TOPIC_NOT_FOUND' using errcode = 'P0002';
  end if;
  perform private.write_audit('blog_ai.topic_delete', 'blog_topic', p_id::text, null, jsonb_build_object('topic', v_topic));
end;
$$;

-- "Run now": a run the worker starts within a minute. One at a time, and up to 3 a day.
create function public.admin_request_blog_ai_run()
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_super_admin();
  v_id uuid;
begin
  perform 1 from public.blog_ai_settings for update;
  if exists (select 1 from public.blog_ai_runs where status in ('queued', 'running')) then
    raise exception 'RUN_IN_PROGRESS' using errcode = '55000';
  end if;
  if (select count(*) from public.blog_ai_runs where kind = 'manual'
      and created_at >= (date_trunc('day', now() at time zone 'UTC') at time zone 'UTC')) >= 3 then
    raise exception 'TOO_MANY_RUNS' using errcode = '55000';
  end if;
  if not exists (select 1 from public.blog_topics where status = 'queued') then
    raise exception 'NO_TOPIC' using errcode = '55000';
  end if;
  insert into public.blog_ai_runs (kind, requested_by) values ('manual', v_actor) returning id into v_id;
  perform private.write_audit('blog_ai.run', 'blog_ai_run', v_id::text, null, '{}'::jsonb);
  return v_id;
end;
$$;

-- Tries a failed run again from the stage it stopped at, with fresh attempts.
create function public.admin_retry_blog_ai_run(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_super_admin();
  perform 1 from public.blog_ai_settings for update;
  if exists (select 1 from public.blog_ai_runs where status in ('queued', 'running') and id <> p_id) then
    raise exception 'RUN_IN_PROGRESS' using errcode = '55000';
  end if;
  update public.blog_ai_runs set status = 'queued', attempts = 0, run_at = now(), locked_until = null, error = null, finished_at = null
  where id = p_id and (status = 'failed' or (status = 'draft' and stage <> 'done'));
  if not found then
    raise exception 'RUN_NOT_RETRYABLE' using errcode = '55000';
  end if;
  perform private.write_audit('blog_ai.retry', 'blog_ai_run', p_id::text, null, '{}'::jsonb);
end;
$$;

revoke execute on function public.admin_blog_ai_overview() from public, anon;
revoke execute on function public.admin_set_blog_ai_enabled(boolean) from public, anon;
revoke execute on function public.admin_save_blog_ai_settings(boolean, text, integer, integer, text, text, integer, text, text, boolean) from public, anon;
revoke execute on function public.admin_save_blog_topic(uuid, text, text, text[], text, integer) from public, anon;
revoke execute on function public.admin_add_blog_topics(text[], text, integer) from public, anon;
revoke execute on function public.admin_set_blog_topic_status(uuid, text) from public, anon;
revoke execute on function public.admin_delete_blog_topic(uuid) from public, anon;
revoke execute on function public.admin_request_blog_ai_run() from public, anon;
revoke execute on function public.admin_retry_blog_ai_run(uuid) from public, anon;
grant execute on function public.admin_blog_ai_overview() to authenticated;
grant execute on function public.admin_set_blog_ai_enabled(boolean) to authenticated;
grant execute on function public.admin_save_blog_ai_settings(boolean, text, integer, integer, text, text, integer, text, text, boolean) to authenticated;
grant execute on function public.admin_save_blog_topic(uuid, text, text, text[], text, integer) to authenticated;
grant execute on function public.admin_add_blog_topics(text[], text, integer) to authenticated;
grant execute on function public.admin_set_blog_topic_status(uuid, text) to authenticated;
grant execute on function public.admin_delete_blog_topic(uuid) to authenticated;
grant execute on function public.admin_request_blog_ai_run() to authenticated;
grant execute on function public.admin_retry_blog_ai_run(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- The worker (service role only)
-- ---------------------------------------------------------------------------

-- Starts this week's run when it is due, then hands the worker one run to work on, with what it
-- needs. Null when there is nothing to do. A run is held for 10 minutes; one that stops midway
-- is picked up again after that.
create function public.claim_blog_ai_run()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_settings public.blog_ai_settings;
  v_local timestamp;
  v_run public.blog_ai_runs;
  v_topic public.blog_topics;
  v_category uuid;
begin
  select * into v_settings from public.blog_ai_settings;
  v_local := now() at time zone v_settings.time_zone;
  -- Only on the day itself: switching it on midweek does not write one at once.
  if v_settings.enabled and extract(isodow from v_local)::integer = v_settings.weekday and extract(hour from v_local)::integer >= v_settings.hour then
    insert into public.blog_ai_runs (kind, week_key) values ('weekly', to_char(v_local, 'IYYY-"W"IW'))
    on conflict (week_key) do nothing;
  end if;

  -- Out of attempts while held means it stopped too often.
  update public.blog_ai_runs
  set status = case when post_id is null then 'failed' else 'draft' end, error = 'WORKER_STOPPED', locked_until = null, finished_at = now()
  where status = 'running' and locked_until < now() and attempts >= max_attempts;

  select * into v_run from public.blog_ai_runs
  where (status = 'queued' and run_at <= now()) or (status = 'running' and locked_until < now())
  order by run_at
  limit 1
  for update skip locked;
  if not found then
    return null;
  end if;

  -- The topic is chosen when the run starts, so the newest list is used.
  if v_run.topic_id is null and v_run.topic is null then
    select * into v_topic from public.blog_topics where status = 'queued' order by priority desc, created_at limit 1 for update skip locked;
    if not found then
      update public.blog_ai_runs set status = 'failed', error = 'NO_TOPIC', finished_at = now() where id = v_run.id;
      perform private.blog_ai_tell_admins(v_run.id, 'No topic left');
      return null;
    end if;
    update public.blog_topics set status = 'used', used_at = now() where id = v_topic.id;
    update public.blog_ai_runs set topic_id = v_topic.id, topic = v_topic.topic where id = v_run.id;
  else
    select * into v_topic from public.blog_topics where id = v_run.topic_id;
  end if;

  v_category := coalesce(v_topic.category_id, v_settings.category_id);
  update public.blog_ai_runs set status = 'running', attempts = attempts + 1, locked_until = now() + interval '10 minutes'
  where id = v_run.id returning * into v_run;

  return jsonb_build_object(
    'run', jsonb_build_object('id', v_run.id, 'stage', v_run.stage, 'attempts', v_run.attempts, 'max_attempts', v_run.max_attempts, 'post_id', v_run.post_id,
      'post_title', (select title from public.blog_posts where id = v_run.post_id)),
    'topic', jsonb_build_object('topic', coalesce(v_topic.topic, v_run.topic), 'angle', coalesce(v_topic.angle, ''), 'keywords', to_jsonb(coalesce(v_topic.keywords, '{}'))),
    'category', (select jsonb_build_object('slug', slug, 'name', name_en) from public.blog_categories where id = v_category),
    'settings', jsonb_build_object('text_model', v_settings.text_model, 'image_model', v_settings.image_model,
      'daily_neuron_limit', v_settings.daily_neuron_limit, 'mode', v_settings.mode),
    'neurons_today', private.blog_ai_neurons_today(),
    -- Recent titles, so the AI is told not to repeat them.
    'recent_titles', coalesce((select jsonb_agg(title) from (select title from public.blog_posts order by created_at desc limit 50) t), '[]'::jsonb)
  );
end;
$$;

create function public.record_blog_ai_usage(p_run uuid, p_kind text, p_model text, p_neurons numeric, p_input integer default null, p_output integer default null)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.blog_ai_usage (run_id, kind, model, neurons, input_tokens, output_tokens)
  values (p_run, p_kind, p_model, greatest(coalesce(p_neurons, 0), 0), p_input, p_output);
$$;

-- Saves the article as a draft written by the AI, or updates the run's own draft on a retry.
-- p_issues are the worker's checks of the article, kept until the run finishes.
create function public.save_blog_ai_article(
  p_run uuid,
  p_title text,
  p_excerpt text,
  p_body text,
  p_content jsonb,
  p_tags text[],
  p_seo_title text,
  p_seo_description text,
  p_issues text[] default '{}'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_run public.blog_ai_runs;
  v_settings public.blog_ai_settings;
  v_category uuid;
  v_id uuid;
  v_tag text;
  v_tag_id uuid;
begin
  select * into v_run from public.blog_ai_runs where id = p_run and status = 'running' for update;
  if not found then
    raise exception 'RUN_NOT_RUNNING' using errcode = '55000';
  end if;
  select * into v_settings from public.blog_ai_settings;
  v_category := coalesce((select category_id from public.blog_topics where id = v_run.topic_id), v_settings.category_id);
  if char_length(btrim(coalesce(p_title, ''))) not between 1 and 200 or char_length(coalesce(p_excerpt, '')) > 300
    or char_length(coalesce(p_body, '')) > 50000 or char_length(coalesce(p_seo_title, '')) > 70
    or char_length(coalesce(p_seo_description, '')) > 160 or cardinality(coalesce(p_tags, '{}')) > 10
    or p_content is null or jsonb_typeof(p_content) <> 'object' or p_content ->> 'type' <> 'doc' or octet_length(p_content::text) > 500000 then
    raise exception 'ARTICLE_INVALID' using errcode = '23514';
  end if;

  v_id := v_run.post_id;
  if v_id is not null and exists (select 1 from public.blog_posts where id = v_id and status = 'draft') then
    update public.blog_posts set title = btrim(p_title), excerpt = btrim(coalesce(p_excerpt, '')), body = btrim(coalesce(p_body, '')),
      content = p_content, category_id = v_category, seo_title = btrim(coalesce(p_seo_title, '')),
      seo_description = btrim(coalesce(p_seo_description, ''))
    where id = v_id;
  else
    insert into public.blog_posts (slug, title, excerpt, body, content, category_id, author_id, author_name, seo_title, seo_description, written_by_ai)
    values (private.unique_slug(p_title, 'public.blog_posts', 'post'), btrim(p_title), btrim(coalesce(p_excerpt, '')), btrim(coalesce(p_body, '')),
      p_content, v_category, null, v_settings.author_name, btrim(coalesce(p_seo_title, '')), btrim(coalesce(p_seo_description, '')), true)
    returning id into v_id;
  end if;

  delete from public.blog_post_tags where post_id = v_id;
  foreach v_tag in array coalesce(p_tags, '{}') loop
    v_tag := left(btrim(v_tag), 40);
    continue when v_tag = '' or left(btrim(regexp_replace(lower(v_tag), '[^a-z0-9]+', '-', 'g'), '-'), 60) = '';
    insert into public.blog_tags (slug, name)
    values (left(btrim(regexp_replace(lower(v_tag), '[^a-z0-9]+', '-', 'g'), '-'), 60), v_tag)
    on conflict (slug) do update set name = public.blog_tags.name
    returning id into v_tag_id;
    insert into public.blog_post_tags (post_id, tag_id) values (v_id, v_tag_id) on conflict do nothing;
  end loop;

  update public.blog_ai_runs set post_id = v_id, stage = 'image', issues = coalesce(p_issues, '{}') where id = p_run;
  perform private.blog_ai_mark(p_run, 'text', 'done');
  perform private.write_audit('blog.create', 'blog_post', v_id::text, null, jsonb_build_object('title', btrim(p_title), 'ai_run', p_run));
  return v_id;
end;
$$;

-- The cover, already in Cloudinary. Returns the cover it replaced, for the worker to delete.
create function public.set_blog_ai_cover(p_run uuid, p_public_id text, p_url text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_run public.blog_ai_runs;
  v_old text;
begin
  select * into v_run from public.blog_ai_runs where id = p_run and status = 'running' for update;
  if not found or v_run.post_id is null then
    raise exception 'RUN_NOT_RUNNING' using errcode = '55000';
  end if;
  if coalesce(p_url, '') !~ '^https://res\.cloudinary\.com/' or nullif(p_public_id, '') is null then
    raise exception 'COVER_INVALID' using errcode = '23514';
  end if;
  select cover_public_id into v_old from public.blog_posts where id = v_run.post_id for update;
  update public.blog_posts set cover_public_id = p_public_id, cover_url = p_url where id = v_run.post_id;
  update public.blog_ai_runs set stage = 'publish' where id = p_run;
  perform private.blog_ai_mark(p_run, 'image', 'done');
  return v_old;
end;
$$;

-- The last stage. Publishes when the mode is automatic and nothing is wrong, which emails it to
-- the list (Q-68); otherwise keeps the draft and tells Super Admins. p_issues are the
-- worker's own checks; the database adds its own.
create function public.finish_blog_ai_run(p_run uuid, p_issues text[] default '{}')
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_run public.blog_ai_runs;
  v_settings public.blog_ai_settings;
  v_post public.blog_posts;
  v_issues text[];
begin
  select * into v_run from public.blog_ai_runs where id = p_run and status = 'running' for update;
  if not found or v_run.post_id is null then
    raise exception 'RUN_NOT_RUNNING' using errcode = '55000';
  end if;
  v_issues := array(select distinct i from unnest(v_run.issues || coalesce(p_issues, '{}')) i);
  select * into v_settings from public.blog_ai_settings;
  select * into v_post from public.blog_posts where id = v_run.post_id for update;
  if v_post.status <> 'draft' then
    -- Someone already published or archived it by hand: leave it as it is.
    update public.blog_ai_runs set status = case when v_post.status = 'published' then 'published' else 'draft' end,
      stage = 'done', locked_until = null, finished_at = now() where id = p_run;
    return v_post.status;
  end if;
  if exists (select 1 from (select id, title from public.blog_posts where id <> v_post.id order by created_at desc limit 50) recent
      where lower(btrim(recent.title)) = lower(btrim(v_post.title))) then
    v_issues := array_append(v_issues, 'DUPLICATE_TITLE');
  end if;
  if v_post.cover_url is null then
    v_issues := array_append(v_issues, 'NO_COVER');
  end if;
  if v_post.category_id is null then
    v_issues := array_append(v_issues, 'NO_CATEGORY');
  end if;
  if btrim(v_post.excerpt) = '' or btrim(v_post.body) = '' then
    v_issues := array_append(v_issues, 'INCOMPLETE');
  end if;

  if v_settings.mode = 'auto' and cardinality(v_issues) = 0 then
    update public.blog_posts set status = 'published', publish_at = now(), first_published_at = coalesce(first_published_at, now()),
      email_list = v_settings.email_list
    where id = v_post.id;
    update public.blog_ai_runs set status = 'published', stage = 'done', issues = '{}', error = null, locked_until = null, finished_at = now()
    where id = p_run;
    perform private.blog_ai_mark(p_run, 'publish', 'done');
    perform private.write_audit('blog.publish', 'blog_post', v_post.id::text, null,
      jsonb_build_object('title', v_post.title, 'publish_at', now(), 'email_list', v_settings.email_list, 'ai_run', p_run));
    perform private.queue_due_blog_emails();
    return 'published';
  end if;

  update public.blog_ai_runs set status = 'draft', stage = 'done', issues = v_issues, locked_until = null, finished_at = now()
  where id = p_run;
  perform private.blog_ai_mark(p_run, 'publish', case when cardinality(v_issues) = 0 then 'review' else 'held' end, array_to_string(v_issues, ', '));
  perform private.blog_ai_tell_admins(p_run, v_post.title);
  return 'draft';
end;
$$;

-- A stage failed. Tried again at p_retry_at while attempts remain (or always, when p_counts is
-- false, as for Cloudflare's daily allowance running out); otherwise the run stops: as a draft
-- when the article was saved, failed when not, and Super Admins are told.
create function public.fail_blog_ai_run(p_run uuid, p_stage text, p_error text, p_retry_at timestamptz default null, p_counts boolean default true)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_run public.blog_ai_runs;
begin
  select * into v_run from public.blog_ai_runs where id = p_run and status = 'running' for update;
  if not found then
    return 'ignored';
  end if;
  perform private.blog_ai_mark(p_run, p_stage, 'failed', p_error);
  if p_retry_at is not null and (not coalesce(p_counts, true) or v_run.attempts < v_run.max_attempts) then
    update public.blog_ai_runs set status = 'queued', run_at = p_retry_at, locked_until = null, error = left(p_error, 500),
      attempts = case when coalesce(p_counts, true) then attempts else greatest(attempts - 1, 0) end
    where id = p_run;
    return 'retry';
  end if;
  update public.blog_ai_runs set status = case when post_id is null then 'failed' else 'draft' end, error = left(p_error, 500),
    locked_until = null, finished_at = now()
  where id = p_run;
  perform private.blog_ai_tell_admins(p_run, coalesce((select title from public.blog_posts where id = v_run.post_id), v_run.topic));
  return 'stopped';
end;
$$;

revoke execute on function public.claim_blog_ai_run() from public, anon, authenticated;
revoke execute on function public.record_blog_ai_usage(uuid, text, text, numeric, integer, integer) from public, anon, authenticated;
revoke execute on function public.save_blog_ai_article(uuid, text, text, text, jsonb, text[], text, text, text[]) from public, anon, authenticated;
revoke execute on function public.set_blog_ai_cover(uuid, text, text) from public, anon, authenticated;
revoke execute on function public.finish_blog_ai_run(uuid, text[]) from public, anon, authenticated;
revoke execute on function public.fail_blog_ai_run(uuid, text, text, timestamptz, boolean) from public, anon, authenticated;
grant execute on function public.claim_blog_ai_run() to service_role;
grant execute on function public.record_blog_ai_usage(uuid, text, text, numeric, integer, integer) to service_role;
grant execute on function public.save_blog_ai_article(uuid, text, text, text, jsonb, text[], text, text, text[]) to service_role;
grant execute on function public.set_blog_ai_cover(uuid, text, text) to service_role;
grant execute on function public.finish_blog_ai_run(uuid, text[]) to service_role;
grant execute on function public.fail_blog_ai_run(uuid, text, text, timestamptz, boolean) to service_role;
