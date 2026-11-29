-- Buyer reward points, stage 2 (PRD §13A, Q-76, Q-79): buyers earn points from purchases that
-- verified sellers confirm. The owner decided (2026-11-28):
--   - The buyer claims points for a purchase (shop, amount, date); the shop confirms or
--     declines it. Only a verified, active shop can confirm.
--   - A sale must be at least the minimum (CAD 50) and earns a flat amount (100 points). Both
--     are settings Super Admin can change.
--   - The first 3 confirmed sales, from 3 different verified sellers, qualify the buyer and earn
--     nothing. After them, each confirmed sale earns points.
--   - Fake-sale checks: points wait 7 days before they count; a sale confirmed within 24 hours
--     of the buyer signing up waits for Super Admin's review; one shop can give one buyer at
--     most 3 point-earning sales a month.
--   - A balance never goes above the maximum; with Repeat points off, a buyer whose balance has
--     reached 0 by spending earns no more (spending arrives in stage 3, which sets used_up_at).
--   - Only buyers who received welcome points (the first N sign-ups) can claim points.
--   - Points apply to groceries only: claims are only from verified shops whose main category is
--     Food & groceries (category 'food').

insert into public.platform_settings (key, value, description, is_public) values
  ('rewards.min_sale_cad', '50', 'The smallest sale, in CAD, that counts for reward points', false),
  ('rewards.points_per_sale', '100', 'Points a confirmed sale earns, after the qualifying ones', false)
on conflict (key) do nothing;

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
    ('rewards.points_per_cad', 1, 10000),
    ('rewards.min_sale_cad', 1, 100000),
    ('rewards.points_per_sale', 1, 100000)
  ) as r (k, lo, hi) where r.k = p_key;

  -- A number with no limits listed here is refused, so a new one has to be given some.
  return v_min is not null
    and (p_value #>> '{}')::numeric between v_min and v_max
    and (p_value #>> '{}')::numeric = trunc((p_value #>> '{}')::numeric);
end;
$$;
revoke all on function private.setting_value_is_valid(text, jsonb) from public;

-- Fix (stage 1, already live): places were numbered by counting members, so after a member's
-- account was deleted the next number was already taken, and that buyer silently got nothing.
-- Numbers now follow the highest one; the limit still counts current members.
create or replace function private.give_welcome_points(p_user uuid)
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
  v_place integer;
begin
  if not private.setting_is_on('rewards.enabled') or v_limit <= 0 or v_points <= 0 then
    return;
  end if;
  perform pg_advisory_xact_lock(hashtext('rewards.welcome_places'));
  if exists (select 1 from public.reward_members where user_id = p_user) then
    return;
  end if;
  select count(*), coalesce(max(place), 0) + 1 into v_taken, v_place from public.reward_members;
  if v_taken >= v_limit then
    return;
  end if;
  insert into public.reward_members (user_id, place, welcome_points) values (p_user, v_place, v_points);
  insert into public.reward_ledger (user_id, kind, points) values (p_user, 'welcome', v_points);
  insert into public.audit_logs (actor_id, action, target_type, target_id, metadata)
  values (null, 'rewards.welcome', 'user', p_user::text, jsonb_build_object('points', v_points, 'place', v_place));
end;
$$;
revoke all on function private.give_welcome_points(uuid) from public;

-- Set by stage 3 when spending brings a balance to 0: with Repeat points off, no more earning.
alter table public.reward_members add column used_up_at timestamptz;

-- Earned points wait before they count: available_at is when they join the balance.
alter table public.reward_ledger add column available_at timestamptz not null default now();
alter table public.reward_ledger add column claim_id uuid;
alter table public.reward_ledger drop constraint reward_ledger_kind_check;
alter table public.reward_ledger add constraint reward_ledger_kind_check check (kind in ('welcome', 'earn'));

-- A buyer's claim for one purchase, and what came of it.
create table public.reward_claims (
  id uuid primary key default gen_random_uuid(),
  buyer_id uuid not null references public.profiles (id) on delete cascade,
  seller_id uuid not null references public.sellers (id) on delete cascade,
  amount_minor bigint not null check (amount_minor > 0 and amount_minor <= 10000000),
  purchased_on date not null,
  -- pending: waiting for the shop. flagged: confirmed, waiting for Super Admin (quick first
  -- purchase). confirmed: done. declined: by the shop. rejected: by Super Admin.
  status text not null default 'pending' check (status in ('pending', 'flagged', 'confirmed', 'declined', 'rejected')),
  -- What the confirmed sale counted as: one of the 3 qualifying sales, an earning sale, or
  -- neither (with the reason in outcome_reason).
  outcome text check (outcome in ('qualifying', 'earning', 'none')),
  outcome_reason text check (outcome_reason in ('same_shop', 'seller_limit', 'max_balance', 'used_up', 'programme_off', 'shop_not_verified', 'not_grocery')),
  points integer not null default 0 check (points >= 0),
  reason text,
  confirmed_by uuid references public.profiles (id) on delete set null,
  confirmed_at timestamptz,
  reviewed_by uuid references public.profiles (id) on delete set null,
  decided_at timestamptz,
  created_at timestamptz not null default now(),
  constraint decline_needs_reason check (status not in ('declined', 'rejected') or nullif(btrim(reason), '') is not null)
);
create index reward_claims_buyer on public.reward_claims (buyer_id, created_at desc);
create index reward_claims_seller on public.reward_claims (seller_id, status, created_at);
create index reward_claims_flagged on public.reward_claims (created_at) where status = 'flagged';

alter table public.reward_ledger add constraint reward_ledger_claim foreign key (claim_id) references public.reward_claims (id) on delete set null;

alter table public.reward_claims enable row level security;
revoke all on public.reward_claims from public, anon, authenticated;

-- The buyer's points: what counts now, and what is still waiting.
create function private.reward_balance(p_user uuid, p_include_waiting boolean)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(points), 0)::integer from public.reward_ledger
  where user_id = p_user and (p_include_waiting or available_at <= now());
$$;
revoke all on function private.reward_balance(uuid, boolean) from public;

create function private.shop_is_verified(p_seller uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.sellers
    where id = p_seller and status = 'active' and verification_status in ('provider_verified', 'manually_verified')
  );
$$;
revoke all on function private.shop_is_verified(uuid) from public;

-- Points apply to groceries only (owner, 2026-11-28): a verified shop selling Food & groceries.
create function private.shop_is_grocery(p_seller uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.sellers where id = p_seller and category = 'food');
$$;
revoke all on function private.shop_is_grocery(uuid) from public;

-- Works out and records what a confirmed sale earns. Called when the shop confirms, or when
-- Super Admin approves a flagged one. The claim row is locked by the caller.
create function private.settle_reward_claim(p_claim uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_claim public.reward_claims;
  v_member public.reward_members;
  v_month_start timestamptz := (date_trunc('month', now() at time zone 'America/Toronto') at time zone 'America/Toronto');
  v_outcome text;
  v_reason text;
  v_points integer := 0;
  v_room integer;
begin
  select * into v_claim from public.reward_claims where id = p_claim;
  select * into v_member from public.reward_members where user_id = v_claim.buyer_id;

  if not private.setting_is_on('rewards.enabled') then
    v_outcome := 'none'; v_reason := 'programme_off';
  elsif not private.shop_is_verified(v_claim.seller_id) then
    v_outcome := 'none'; v_reason := 'shop_not_verified';
  elsif not private.shop_is_grocery(v_claim.seller_id) then
    v_outcome := 'none'; v_reason := 'not_grocery';
  elsif (select count(*) from public.reward_claims where buyer_id = v_claim.buyer_id and outcome = 'qualifying') < 3 then
    -- The 3 qualifying sales must come from 3 different shops.
    if exists (select 1 from public.reward_claims where buyer_id = v_claim.buyer_id and outcome = 'qualifying' and seller_id = v_claim.seller_id) then
      v_outcome := 'none'; v_reason := 'same_shop';
    else
      v_outcome := 'qualifying';
    end if;
  elsif not private.setting_is_on('rewards.repeat_enabled') and v_member.used_up_at is not null then
    v_outcome := 'none'; v_reason := 'used_up';
  elsif (select count(*) from public.reward_claims
         where buyer_id = v_claim.buyer_id and seller_id = v_claim.seller_id and outcome = 'earning'
           and confirmed_at >= v_month_start) >= 3 then
    v_outcome := 'none'; v_reason := 'seller_limit';
  else
    v_room := coalesce(private.setting_integer('rewards.max_points'), 0) - private.reward_balance(v_claim.buyer_id, true);
    v_points := least(coalesce(private.setting_integer('rewards.points_per_sale'), 0), greatest(v_room, 0));
    if v_points <= 0 then
      v_outcome := 'none'; v_reason := 'max_balance'; v_points := 0;
    else
      v_outcome := 'earning';
    end if;
  end if;

  update public.reward_claims
  set status = 'confirmed', outcome = v_outcome, outcome_reason = v_reason, points = v_points, decided_at = now()
  where id = p_claim;

  if v_points > 0 then
    -- Counted from the shop's confirmation, 7 days on.
    insert into public.reward_ledger (user_id, kind, points, available_at, claim_id)
    values (v_claim.buyer_id, 'earn', v_points, coalesce(v_claim.confirmed_at, now()) + interval '7 days', p_claim);
  end if;

  perform private.enqueue_email(v_claim.buyer_id, 'reward_claim_confirmed',
    jsonb_build_object('shop', (select name from public.sellers where id = v_claim.seller_id)),
    'reward_claim_confirmed:' || p_claim);
end;
$$;
revoke all on function private.settle_reward_claim(uuid) from public;

-- The buyer claims points for a purchase from a verified shop.
create function public.claim_reward_points(p_seller uuid, p_amount_minor bigint, p_purchased_on date)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
  v_id uuid;
  v_min bigint := coalesce(private.setting_integer('rewards.min_sale_cad'), 50)::bigint * 100;
begin
  if not private.setting_is_on('rewards.enabled') then
    raise exception 'REWARDS_OFF' using errcode = '55000';
  end if;
  if not exists (select 1 from public.reward_members where user_id = v_user) then
    raise exception 'NOT_A_MEMBER' using errcode = '42501';
  end if;
  if not private.shop_is_verified(p_seller) then
    raise exception 'SHOP_NOT_VERIFIED' using errcode = '23514';
  end if;
  if not private.shop_is_grocery(p_seller) then
    raise exception 'SHOP_NOT_GROCERY' using errcode = '23514';
  end if;
  if p_amount_minor is null or p_amount_minor < v_min or p_amount_minor > 10000000 then
    raise exception 'AMOUNT_INVALID' using errcode = '23514';
  end if;
  if p_purchased_on is null or p_purchased_on > (now() at time zone 'America/Toronto')::date
    or p_purchased_on < (now() at time zone 'America/Toronto')::date - 90 then
    raise exception 'DATE_INVALID' using errcode = '23514';
  end if;
  -- Keeps a buyer from flooding shops with claims.
  if (select count(*) from public.reward_claims where buyer_id = v_user and status = 'pending') >= 10 then
    raise exception 'TOO_MANY_PENDING' using errcode = '55000';
  end if;

  insert into public.reward_claims (buyer_id, seller_id, amount_minor, purchased_on)
  values (v_user, p_seller, p_amount_minor, p_purchased_on)
  returning id into v_id;

  perform private.write_audit('rewards.claim', 'reward_claim', v_id::text, null,
    jsonb_build_object('seller', p_seller, 'amount_minor', p_amount_minor));
  perform private.enqueue_email((select owner_user_id from public.sellers where id = p_seller), 'reward_claim_received',
    jsonb_build_object('shop', (select name from public.sellers where id = p_seller)),
    'reward_claim_received:' || v_id);
  return v_id;
end;
$$;

-- The buyer's own claims, newest first.
create function public.my_reward_claims(p_limit integer default 20, p_offset integer default 0)
returns table (id uuid, shop_name text, shop_slug text, amount_minor bigint, purchased_on date, status text,
  outcome text, outcome_reason text, points integer, reason text, available_at timestamptz, created_at timestamptz, total bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
begin
  return query
    select c.id, s.name, s.slug, c.amount_minor, c.purchased_on, c.status, c.outcome, c.outcome_reason, c.points,
      case when c.status in ('declined', 'rejected') then c.reason end,
      (select l.available_at from public.reward_ledger l where l.claim_id = c.id limit 1),
      c.created_at, count(*) over ()
    from public.reward_claims c join public.sellers s on s.id = c.seller_id
    where c.buyer_id = v_user
    order by c.created_at desc, c.id
    limit greatest(least(coalesce(p_limit, 20), 50), 1) offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

-- Who may answer a shop's claims: the owner, or staff allowed to manage its orders.
create function private.require_claim_shop_access(p_seller uuid)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
begin
  if not private.has_seller_permission(p_seller, 'orders.manage') then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  return v_user;
end;
$$;
revoke all on function private.require_claim_shop_access(uuid) from public;

-- A shop's claims, waiting ones first. The buyer is shown by name only.
create function public.shop_reward_claims(p_seller uuid, p_status text default 'pending', p_limit integer default 20, p_offset integer default 0)
returns table (id uuid, buyer_name text, amount_minor bigint, purchased_on date, status text, outcome text,
  points integer, reason text, created_at timestamptz, total bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_claim_shop_access(p_seller);
  return query
    select c.id, nullif(btrim(p.display_name), ''), c.amount_minor, c.purchased_on, c.status, c.outcome, c.points, c.reason,
      c.created_at, count(*) over ()
    from public.reward_claims c left join public.profiles p on p.id = c.buyer_id
    where c.seller_id = p_seller and (p_status is null or c.status = p_status)
    order by case when c.status = 'pending' then c.created_at end asc, c.created_at desc, c.id
    limit greatest(least(coalesce(p_limit, 20), 50), 1) offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

-- The shop confirms or declines a claim. A sale confirmed within 24 hours of the buyer signing
-- up waits for Super Admin; anything else is settled at once.
create function public.decide_reward_claim(p_claim uuid, p_confirm boolean, p_reason text default null)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
  v_claim public.reward_claims;
  v_joined timestamptz;
begin
  select * into v_claim from public.reward_claims where id = p_claim for update;
  if not found then
    raise exception 'CLAIM_NOT_FOUND' using errcode = 'P0002';
  end if;
  perform private.require_claim_shop_access(v_claim.seller_id);
  if v_claim.status <> 'pending' then
    raise exception 'CLAIM_ALREADY_DECIDED' using errcode = '55000';
  end if;

  if not coalesce(p_confirm, false) then
    if nullif(btrim(p_reason), '') is null then
      raise exception 'REASON_REQUIRED' using errcode = '23514';
    end if;
    update public.reward_claims set status = 'declined', reason = left(btrim(p_reason), 500), confirmed_by = v_user, decided_at = now()
    where id = p_claim;
    perform private.write_audit('rewards.decline', 'reward_claim', p_claim::text, left(btrim(p_reason), 500),
      jsonb_build_object('seller', v_claim.seller_id));
    perform private.enqueue_email(v_claim.buyer_id, 'reward_claim_declined',
      jsonb_build_object('shop', (select name from public.sellers where id = v_claim.seller_id), 'reason', left(btrim(p_reason), 500)),
      'reward_claim_declined:' || p_claim);
    return 'declined';
  end if;

  if not private.shop_is_verified(v_claim.seller_id) then
    raise exception 'SHOP_NOT_VERIFIED' using errcode = '55000';
  end if;
  update public.reward_claims set confirmed_by = v_user, confirmed_at = now() where id = p_claim;

  select created_at into v_joined from public.profiles where id = v_claim.buyer_id;
  if v_joined > now() - interval '24 hours' then
    update public.reward_claims set status = 'flagged' where id = p_claim;
    perform private.write_audit('rewards.flag', 'reward_claim', p_claim::text, null,
      jsonb_build_object('seller', v_claim.seller_id, 'buyer_joined', v_joined));
    return 'flagged';
  end if;

  perform private.settle_reward_claim(p_claim);
  perform private.write_audit('rewards.confirm', 'reward_claim', p_claim::text, null,
    jsonb_build_object('seller', v_claim.seller_id, 'points', (select points from public.reward_claims where id = p_claim)));
  return 'confirmed';
end;
$$;

-- Super Admin's list of claims, flagged ones by default.
create function public.admin_reward_claims(p_status text default 'flagged', p_limit integer default 20, p_offset integer default 0)
returns table (id uuid, buyer_name text, buyer_email text, buyer_joined timestamptz, shop_name text, shop_slug text,
  amount_minor bigint, purchased_on date, status text, outcome text, points integer, reason text,
  confirmed_at timestamptz, created_at timestamptz, total bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_super_admin();
  return query
    select c.id, p.display_name, u.email::text, p.created_at, s.name, s.slug, c.amount_minor, c.purchased_on, c.status,
      c.outcome, c.points, c.reason, c.confirmed_at, c.created_at, count(*) over ()
    from public.reward_claims c
    join public.profiles p on p.id = c.buyer_id
    join auth.users u on u.id = c.buyer_id
    join public.sellers s on s.id = c.seller_id
    where p_status is null or c.status = p_status
    order by c.created_at asc, c.id
    limit greatest(least(coalesce(p_limit, 20), 100), 1) offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

-- Super Admin approves a flagged claim (settled now) or rejects it, with a reason.
create function public.admin_review_reward_claim(p_claim uuid, p_approve boolean, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_super_admin();
  v_claim public.reward_claims;
begin
  select * into v_claim from public.reward_claims where id = p_claim for update;
  if not found or v_claim.status <> 'flagged' then
    raise exception 'CLAIM_NOT_FLAGGED' using errcode = '55000';
  end if;
  if coalesce(p_approve, false) then
    update public.reward_claims set reviewed_by = v_actor where id = p_claim;
    perform private.settle_reward_claim(p_claim);
    perform private.write_audit('rewards.approve', 'reward_claim', p_claim::text, nullif(btrim(p_reason), ''),
      jsonb_build_object('points', (select points from public.reward_claims where id = p_claim)));
  else
    if nullif(btrim(p_reason), '') is null then
      raise exception 'REASON_REQUIRED' using errcode = '23514';
    end if;
    update public.reward_claims set status = 'rejected', reason = left(btrim(p_reason), 500), reviewed_by = v_actor, decided_at = now()
    where id = p_claim;
    perform private.write_audit('rewards.reject', 'reward_claim', p_claim::text, left(btrim(p_reason), 500), '{}'::jsonb);
    perform private.enqueue_email(v_claim.buyer_id, 'reward_claim_rejected',
      jsonb_build_object('shop', (select name from public.sellers where id = v_claim.seller_id), 'reason', left(btrim(p_reason), 500)),
      'reward_claim_rejected:' || p_claim);
  end if;
end;
$$;

-- The buyer's points, now with waiting points and their qualifying progress.
create or replace function public.my_rewards()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
  v_member public.reward_members;
  v_earned integer;
  v_max integer := coalesce(private.setting_integer('rewards.max_points'), 0);
begin
  select * into v_member from public.reward_members where user_id = v_user;
  select coalesce(sum(points), 0) into v_earned from public.reward_ledger
  where user_id = v_user and kind = 'earn' and points > 0 and available_at <= now();
  return jsonb_build_object(
    'enabled', private.setting_is_on('rewards.enabled'),
    'member', v_member.user_id is not null,
    'balance', private.reward_balance(v_user, false),
    'waiting', private.reward_balance(v_user, true) - private.reward_balance(v_user, false),
    'welcome_points', coalesce(v_member.welcome_points, 0),
    'earned', v_earned,
    'to_unlock', greatest(v_max - coalesce(v_member.welcome_points, 0) - v_earned, 0),
    'welcome_locked', v_member.user_id is not null and v_earned < v_max - v_member.welcome_points,
    'max_points', v_max,
    'points_per_cad', coalesce(private.setting_integer('rewards.points_per_cad'), 100),
    'qualifying_done', (select count(*) from public.reward_claims where buyer_id = v_user and outcome = 'qualifying'),
    'qualifying_needed', 3,
    'min_sale_cad', coalesce(private.setting_integer('rewards.min_sale_cad'), 50),
    'points_per_sale', coalesce(private.setting_integer('rewards.points_per_sale'), 100)
  );
end;
$$;

create or replace function public.admin_rewards_summary()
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
    'welcome_points_given', (select coalesce(sum(welcome_points), 0) from public.reward_members),
    'flagged_claims', (select count(*) from public.reward_claims where status = 'flagged')
  );
end;
$$;

-- The sidebar learns about reward points: the buyer's page, the shop's waiting claims, and
-- Super Admin's flagged ones.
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
      -- Reward points (PRD §13A, Q-79): whether the programme is on, and whether this person has points.
      'rewards_enabled', private.setting_is_on('rewards.enabled'),
      'rewards_member', exists (select 1 from public.reward_members where user_id = v_user),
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
      'points_claims', (select count(*) from public.reward_claims where seller_id = v_shop.id and status = 'pending'),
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
$$;

revoke execute on function public.claim_reward_points(uuid, bigint, date) from public, anon;
grant execute on function public.claim_reward_points(uuid, bigint, date) to authenticated;
revoke execute on function public.my_reward_claims(integer, integer) from public, anon;
grant execute on function public.my_reward_claims(integer, integer) to authenticated;
revoke execute on function public.shop_reward_claims(uuid, text, integer, integer) from public, anon;
grant execute on function public.shop_reward_claims(uuid, text, integer, integer) to authenticated;
revoke execute on function public.decide_reward_claim(uuid, boolean, text) from public, anon;
grant execute on function public.decide_reward_claim(uuid, boolean, text) to authenticated;
revoke execute on function public.admin_reward_claims(text, integer, integer) from public, anon;
grant execute on function public.admin_reward_claims(text, integer, integer) to authenticated;
revoke execute on function public.admin_review_reward_claim(uuid, boolean, text) from public, anon;
grant execute on function public.admin_review_reward_claim(uuid, boolean, text) to authenticated;
