-- Buyer reward points, stage 1 (PRD §13A, Q-76, Q-78): Super Admin's settings, and welcome
-- points for new buyers. The owner decided (2026-11-28):
--   - Super Admin sets, on Settings, the welcome points, the maximum balance, how many buyers
--     get welcome points, and how many points make CAD 1. They show while the programme is on.
--   - Only the first N buyers get welcome points ("N" is that setting). People who already had an
--     account when the programme started get none: only new sign-ups.
-- Welcome points are given when a new account's email is confirmed (or a Google account is
-- made), by the database itself, so no path through the website can skip or repeat it. They
-- stay locked until the buyer has earned the rest of the maximum balance (stage 2 adds earning).
-- Earning, spending, the seller's section and settlement come in later stages.

insert into public.platform_settings (key, value, description, is_public) values
  ('rewards.welcome_points', '3000', 'Welcome points each new buyer receives', false),
  ('rewards.max_points', '6000', 'The most points a buyer can hold', false),
  -- The first 100 sign-ups, as the owner chose (2026-11-28); Super Admin can change it.
  ('rewards.max_buyers', '100', 'How many new buyers receive welcome points, first come first served', false),
  ('rewards.points_per_cad', '100', 'How many points are worth CAD 1', false),
  -- On: a buyer who has used up their points can earn again. Off: once they have used them up
  -- (their balance has reached 0 by spending), further purchases earn nothing (owner, 2026-11-28). Earning arrives in stage 2, which obeys it.
  ('rewards.repeat_enabled', 'true', 'Whether buyers earn points again after using up their points', false)
on conflict (key) do nothing;

-- The limits Super Admin can set: the validator refuses any number setting it has no limits for.
create or replace function private.setting_value_is_valid(p_key text, p_value jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_min numeric;
  v_max numeric;
begin
  if p_key = 'media.allowed_formats' then
    return jsonb_array_length(p_value) > 0
      and (select count(*) = count(distinct f) and bool_and(f in ('jpg', 'png', 'webp'))
           from jsonb_array_elements_text(p_value) f);
  end if;

  if jsonb_typeof(p_value) <> 'number' then
    return true;
  end if;

  select r.lo, r.hi into v_min, v_max from (values
    ('publishing.unverified_allowance', 0, 1000),
    ('contact.max_per_ip_hour', 1, 1000),
    ('contact.max_per_email_hour', 1, 1000),
    ('contact.max_per_seller_hour', 1, 100000),
    ('media.max_image_bytes', 102400, 10485760),
    ('media.max_dimension', 500, 10000),
    ('media.max_images', 1, 20),
    ('staff.max_invitations_per_hour', 1, 100),
    ('api.max_requests_per_hour', 10, 100000),
    ('reviews.max_per_hour', 1, 100),
    ('views.max_per_hour', 10, 100000),
    ('comments.max_per_hour', 1, 100),
    ('ads.max_per_section', 1, 6),
    ('messages.max_per_hour', 5, 1000),
    ('messages.max_new_conversations_per_hour', 1, 100),
    ('bulk_email.max_recipients_per_day', 1, 100000),
    ('bulk_email.max_campaigns_per_day', 1, 20),
    ('bulk_email.max_new_addresses_per_day', 1, 10000),
    ('invoices.max_per_day', 1, 1000),
    ('bulk_email.max_complaints_30d', 1, 100),
    ('bulk_email.max_unsubscribe_percent', 1, 50),
    ('bulk_email.max_bounce_percent', 1, 20),
    ('bulk_email.max_single_per_day', 1, 1000),
    ('payments.application_fee_minor', 0, 10000),
    ('payments.max_quantity', 1, 1000),
    ('payments.max_checkouts_per_hour', 1, 1000),
    ('rewards.welcome_points', 0, 100000),
    ('rewards.max_points', 0, 1000000),
    ('rewards.max_buyers', 0, 1000000),
    ('rewards.points_per_cad', 1, 10000)
  ) as r (k, lo, hi) where r.k = p_key;

  -- A number with no limits listed here is refused, so a new one has to be given some.
  return v_min is not null
    and (p_value #>> '{}')::numeric between v_min and v_max
    and (p_value #>> '{}')::numeric = trunc((p_value #>> '{}')::numeric);
end;
$$;
revoke all on function private.setting_value_is_valid(text, jsonb) from public;

-- Buyers who received welcome points, in order. "place" is their number among the first N.
create table public.reward_members (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  place integer not null unique check (place > 0),
  welcome_points integer not null check (welcome_points >= 0),
  joined_at timestamptz not null default now()
);

-- Every change to a buyer's points. The balance is their sum. Later stages add earning,
-- spending and settlement entries.
create table public.reward_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null check (kind in ('welcome')),
  points integer not null,
  created_at timestamptz not null default now()
);
create index reward_ledger_user on public.reward_ledger (user_id, created_at);

alter table public.reward_members enable row level security;
alter table public.reward_ledger enable row level security;
revoke all on public.reward_members, public.reward_ledger from public, anon, authenticated;

-- Gives a new buyer their welcome points, once, while the programme is on and places are left.
-- A lock makes simultaneous sign-ups take places one at a time, so the limit always holds.
create function private.give_welcome_points(p_user uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_limit integer := coalesce(private.setting_integer('rewards.max_buyers'), 0);
  v_points integer := least(
    coalesce(private.setting_integer('rewards.welcome_points'), 0),
    coalesce(private.setting_integer('rewards.max_points'), 0));
  v_taken integer;
begin
  if not private.setting_is_on('rewards.enabled') or v_limit <= 0 or v_points <= 0 then
    return;
  end if;
  perform pg_advisory_xact_lock(hashtext('rewards.welcome_places'));
  if exists (select 1 from public.reward_members where user_id = p_user) then
    return;
  end if;
  select count(*) into v_taken from public.reward_members;
  if v_taken >= v_limit then
    return;
  end if;
  insert into public.reward_members (user_id, place, welcome_points) values (p_user, v_taken + 1, v_points);
  insert into public.reward_ledger (user_id, kind, points) values (p_user, 'welcome', v_points);
  insert into public.audit_logs (actor_id, action, target_type, target_id, metadata)
  values (null, 'rewards.welcome', 'user', p_user::text, jsonb_build_object('points', v_points, 'place', v_taken + 1));
end;
$$;

revoke all on function private.give_welcome_points(uuid) from public;

-- New accounts only: the moment an email is confirmed, or a Google account arrives confirmed.
create function private.welcome_points_on_confirm()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.email_confirmed_at is not null and (tg_op = 'INSERT' or old.email_confirmed_at is null) then
    -- Points must never stop someone signing up.
    begin
      perform private.give_welcome_points(new.id);
    exception when others then
      raise warning 'welcome points not given: %', sqlerrm;
    end;
  end if;
  return null;
end;
$$;

revoke all on function private.welcome_points_on_confirm() from public;

-- After handle_new_user, which makes the profile the points belong to.
create trigger welcome_points_on_confirm after insert or update of email_confirmed_at on auth.users
  for each row execute function private.welcome_points_on_confirm();

-- The signed-in buyer's points, for their account page. The welcome points unlock once they
-- have earned the rest of the maximum balance.
create function public.my_rewards()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
  v_member public.reward_members;
  v_balance integer;
  v_earned integer;
  v_max integer := coalesce(private.setting_integer('rewards.max_points'), 0);
begin
  select * into v_member from public.reward_members where user_id = v_user;
  select coalesce(sum(points), 0) into v_balance from public.reward_ledger where user_id = v_user;
  select coalesce(sum(points), 0) into v_earned from public.reward_ledger where user_id = v_user and kind <> 'welcome' and points > 0;
  return jsonb_build_object(
    'enabled', private.setting_is_on('rewards.enabled'),
    'member', v_member.user_id is not null,
    'balance', v_balance,
    'welcome_points', coalesce(v_member.welcome_points, 0),
    'earned', v_earned,
    'to_unlock', greatest(v_max - coalesce(v_member.welcome_points, 0) - v_earned, 0),
    'welcome_locked', v_member.user_id is not null and v_earned < v_max - v_member.welcome_points,
    'max_points', v_max,
    'points_per_cad', coalesce(private.setting_integer('rewards.points_per_cad'), 100)
  );
end;
$$;

-- What the front page may say: the offer, and whether any places are left. No counts. A view
-- with its owner's rights, as signed-out visitors may run no function.
create view public.public_rewards_offer as
  with s as (
    select
      coalesce((select value = 'true'::jsonb from public.platform_settings where key = 'rewards.enabled'), false) as enabled,
      coalesce((select (value #>> '{}')::integer from public.platform_settings where key = 'rewards.welcome_points'), 0) as welcome,
      coalesce((select (value #>> '{}')::integer from public.platform_settings where key = 'rewards.max_points'), 0) as max_points,
      coalesce((select (value #>> '{}')::integer from public.platform_settings where key = 'rewards.max_buyers'), 0) as max_buyers,
      coalesce((select (value #>> '{}')::integer from public.platform_settings where key = 'rewards.points_per_cad'), 100) as per_cad
  )
  select
    s.enabled,
    least(s.welcome, s.max_points) as welcome_points,
    s.per_cad as points_per_cad,
    s.max_points,
    s.max_buyers,
    (select count(*) from public.reward_members) < s.max_buyers as places_left
  from s;

grant select on public.public_rewards_offer to anon, authenticated;

-- For Super Admin's Settings: how many places are taken.
create function public.admin_rewards_summary()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_super_admin();
  return jsonb_build_object(
    'members', (select count(*) from public.reward_members),
    'welcome_points_given', (select coalesce(sum(welcome_points), 0) from public.reward_members)
  );
end;
$$;

revoke execute on function public.my_rewards() from public, anon;
grant execute on function public.my_rewards() to authenticated;
revoke execute on function public.admin_rewards_summary() from public, anon;
grant execute on function public.admin_rewards_summary() to authenticated;
