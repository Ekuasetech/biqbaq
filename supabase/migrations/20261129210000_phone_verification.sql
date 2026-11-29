-- Phone check before claiming or spending reward points (owner's request, 2026-11-29, Q-84).
-- The buyer verifies a Canadian phone number once, with a code sent by WhatsApp (or SMS) through
-- Twilio Verify; the server confirms the code with Twilio and records it here. One phone number
-- verifies one account only, which stops one person collecting welcome points on many accounts.
-- Biqbaq keeps a keyed hash of the number (to spot the same phone again) and its last 4 digits,
-- never the number itself. Super Admin switches the requirement on once Twilio is set up.

insert into public.platform_settings (key, value, description, is_public) values
  ('rewards.phone_required', 'false', 'Whether buyers verify a phone number before claiming or spending reward points', false),
  ('phone.max_codes_per_hour', '5', 'Most phone codes one person can ask for in an hour', false)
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
    ('rewards.points_per_sale', 1, 100000),
    ('rewards.marketer_bonus_points', 1, 100000),
    ('rewards.marketer_bonus_monthly_cap', 0, 1000),
    ('phone.max_codes_per_hour', 1, 20)
  ) as r (k, lo, hi) where r.k = p_key;

  -- A number with no limits listed here is refused, so a new one has to be given some.
  return v_min is not null
    and (p_value #>> '{}')::numeric between v_min and v_max
    and (p_value #>> '{}')::numeric = trunc((p_value #>> '{}')::numeric);
end;
$$;
revoke all on function private.setting_value_is_valid(text, jsonb) from public;

-- Not editable by their owner: their own profile updates stay limited to name, language and theme.
alter table public.profiles
  add column phone_hash text unique,
  add column phone_last4 text check (phone_last4 ~ '^[0-9]{4}$'),
  add column phone_verified_at timestamptz;

-- The server asks before sending a code: refused when this person has asked too often, or the
-- phone already verifies another account. Only the server, with its secret key, calls these.
create function public.prepare_phone_code(p_user uuid, p_phone_hash text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.profiles where id = p_user and status = 'active') then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  if exists (select 1 from public.profiles where phone_hash = p_phone_hash and id <> p_user) then
    raise exception 'PHONE_IN_USE' using errcode = '55000';
  end if;
  perform private.hit_rate_limit('phone_codes:' || p_user::text, 'phone.max_codes_per_hour');
end;
$$;

create function public.record_verified_phone(p_user uuid, p_phone_hash text, p_last4 text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.profiles where phone_hash = p_phone_hash and id <> p_user) then
    raise exception 'PHONE_IN_USE' using errcode = '55000';
  end if;
  update public.profiles set phone_hash = p_phone_hash, phone_last4 = p_last4, phone_verified_at = now()
  where id = p_user and status = 'active';
  if not found then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  insert into public.audit_logs (actor_id, action, target_type, target_id, metadata)
  values (p_user, 'phone.verify', 'user', p_user::text, jsonb_build_object('last4', p_last4));
exception
  when unique_violation then raise exception 'PHONE_IN_USE' using errcode = '55000';
end;
$$;

revoke execute on function public.prepare_phone_code(uuid, text) from public, anon, authenticated;
grant execute on function public.prepare_phone_code(uuid, text) to service_role;
revoke execute on function public.record_verified_phone(uuid, text, text) from public, anon, authenticated;
grant execute on function public.record_verified_phone(uuid, text, text) to service_role;

create or replace function public.claim_reward_points(p_seller uuid, p_amount_minor bigint, p_purchased_on date)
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
  -- A verified phone first, while Super Admin requires it (Q-84): one phone, one account.
  if private.setting_is_on('rewards.phone_required')
    and not exists (select 1 from public.profiles where id = v_user and phone_verified_at is not null) then
    raise exception 'PHONE_REQUIRED' using errcode = '55000';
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

create or replace function public.spend_reward_points(p_seller uuid, p_points integer, p_wallet text default 'buyer')
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
  v_id uuid;
  v_per_cad integer := greatest(coalesce(private.setting_integer('rewards.points_per_cad'), 100), 1);
  v_left integer;
begin
  if not private.setting_is_on('rewards.enabled') then
    raise exception 'REWARDS_OFF' using errcode = '55000';
  end if;
  if p_wallet is null or p_wallet not in ('buyer', 'bonus') then
    raise exception 'WALLET_INVALID' using errcode = '23514';
  end if;
  -- Bonus points need no welcome place; buyer points do.
  if p_wallet = 'buyer' and not exists (select 1 from public.reward_members where user_id = v_user) then
    raise exception 'NOT_A_MEMBER' using errcode = '42501';
  end if;
  -- A verified phone first, while Super Admin requires it (Q-84): one phone, one account.
  if private.setting_is_on('rewards.phone_required')
    and not exists (select 1 from public.profiles where id = v_user and phone_verified_at is not null) then
    raise exception 'PHONE_REQUIRED' using errcode = '55000';
  end if;
  if not private.shop_is_verified(p_seller) then
    raise exception 'SHOP_NOT_VERIFIED' using errcode = '23514';
  end if;
  if not private.shop_is_grocery(p_seller) then
    raise exception 'SHOP_NOT_GROCERY' using errcode = '23514';
  end if;
  -- One buyer's spends wait in line, so two at once cannot both pass the checks below.
  perform pg_advisory_xact_lock(hashtext('rewards.spend:' || v_user::text));
  if p_wallet = 'buyer' and not private.reward_unlocked(v_user) then
    raise exception 'POINTS_LOCKED' using errcode = '55000';
  end if;
  if p_points is null or p_points <= 0 then
    raise exception 'POINTS_INVALID' using errcode = '23514';
  end if;
  if p_wallet = 'bonus' then
    v_left := private.bonus_spend_left(v_user);
  else
    v_left := private.reward_spend_left(v_user);
  end if;
  if p_points > v_left then
    raise exception 'OVER_MONTHLY_LIMIT' using errcode = '55000';
  end if;

  insert into public.reward_spends (buyer_id, seller_id, points, value_minor, wallet)
  values (v_user, p_seller, p_points, (p_points::bigint * 100) / v_per_cad, p_wallet)
  returning id into v_id;

  perform private.write_audit('rewards.spend_request', 'reward_spend', v_id::text, null,
    jsonb_build_object('seller', p_seller, 'points', p_points, 'wallet', p_wallet));
  perform private.enqueue_email((select owner_user_id from public.sellers where id = p_seller), 'reward_spend_requested',
    jsonb_build_object('shop', (select name from public.sellers where id = p_seller)),
    'reward_spend_requested:' || v_id);
  return v_id;
end;
$$;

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
    'reserved', private.reward_reserved(v_user),
    'welcome_points', coalesce(v_member.welcome_points, 0),
    'earned', v_earned,
    'to_unlock', greatest(v_max - coalesce(v_member.welcome_points, 0) - v_earned, 0),
    'welcome_locked', v_member.user_id is not null and not private.reward_unlocked(v_user),
    'spend_left', case when v_member.user_id is not null and private.reward_unlocked(v_user) then private.reward_spend_left(v_user) else 0 end,
    'max_points', v_max,
    'points_per_cad', coalesce(private.setting_integer('rewards.points_per_cad'), 100),
    'qualifying_done', (select count(*) from public.reward_claims where buyer_id = v_user and outcome = 'qualifying'),
    'qualifying_needed', 3,
    'min_sale_cad', coalesce(private.setting_integer('rewards.min_sale_cad'), 50),
    'points_per_sale', coalesce(private.setting_integer('rewards.points_per_sale'), 100),
    -- A marketer's bonus points (Q-82): spendable at once.
    'bonus_balance', private.bonus_balance(v_user),
    'bonus_spend_left', private.bonus_spend_left(v_user),
    'has_bonus', exists (select 1 from public.reward_ledger where user_id = v_user and wallet = 'bonus'),
    -- Phone check (Q-84).
    'phone_required', private.setting_is_on('rewards.phone_required'),
    'phone_verified', (select phone_verified_at is not null from public.profiles where id = v_user),
    'phone_last4', (select phone_last4 from public.profiles where id = v_user)
  );
end;
$$;
