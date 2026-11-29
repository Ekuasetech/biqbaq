-- Marketer referral bonus (owner's request, 2026-11-28, Q-82). The owner decided:
--   - A marketer earns reward points when a shop that signed up through their referral link
--     becomes verified (provider or manual verification), once per shop.
--   - 500 points per shop to start; a monthly cap per marketer that Super Admin sets (starts at
--     0, so none are given until chosen); and an on/off switch (starts off). All on Settings.
--   - Bonus points can be spent straight away at verified grocery shops, without the welcome
--     points unlock and without being one of the first buyers; shops confirm, as for buyers, and
--     at most half of the maximum balance a month.
-- Bonus points are kept in their own "bonus" wallet, apart from a buyer's points, so they never
-- change a buyer's maximum, unlocking, or Repeat points. Shops are paid for them as for any use.

insert into public.platform_settings (key, value, description, is_public) values
  ('rewards.marketer_bonus_enabled', 'false', 'Whether marketers earn reward points for referred shops that become verified', false),
  ('rewards.marketer_bonus_points', '500', 'Points a marketer earns for each referred shop that becomes verified', false),
  ('rewards.marketer_bonus_monthly_cap', '0', 'Most referred shops a marketer can earn a bonus for each month (0: none)', false)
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
    ('rewards.marketer_bonus_monthly_cap', 0, 1000)
  ) as r (k, lo, hi) where r.k = p_key;

  -- A number with no limits listed here is refused, so a new one has to be given some.
  return v_min is not null
    and (p_value #>> '{}')::numeric between v_min and v_max
    and (p_value #>> '{}')::numeric = trunc((p_value #>> '{}')::numeric);
end;
$$;
revoke all on function private.setting_value_is_valid(text, jsonb) from public;

-- Two wallets: a buyer's points ("buyer") and a marketer's bonus points ("bonus").
alter table public.reward_ledger add column wallet text not null default 'buyer' check (wallet in ('buyer', 'bonus'));
alter table public.reward_spends add column wallet text not null default 'buyer' check (wallet in ('buyer', 'bonus'));
alter table public.reward_ledger drop constraint reward_ledger_kind_check;
alter table public.reward_ledger add constraint reward_ledger_kind_check check (kind in ('welcome', 'earn', 'spend', 'bonus'));

-- One bonus per shop, ever: kept even if the shop's verification later lapses.
create table public.marketer_bonuses (
  seller_id uuid primary key references public.sellers (id) on delete cascade,
  marketer_id uuid not null references public.profiles (id) on delete cascade,
  points integer not null check (points > 0),
  created_at timestamptz not null default now()
);
create index marketer_bonuses_marketer on public.marketer_bonuses (marketer_id, created_at desc);
alter table public.marketer_bonuses enable row level security;
revoke all on public.marketer_bonuses from public, anon, authenticated;

-- The buyer wallet only, as before; bonus points are counted apart.
create or replace function private.reward_balance(p_user uuid, p_include_waiting boolean)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(points), 0)::integer from public.reward_ledger
  where user_id = p_user and wallet = 'buyer' and (p_include_waiting or available_at <= now());
$$;
create or replace function private.reward_reserved(p_user uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(points), 0)::integer from public.reward_spends where buyer_id = p_user and status = 'pending' and wallet = 'buyer';
$$;
create or replace function private.reward_spend_left(p_user uuid)
returns integer
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_month_start timestamptz := (date_trunc('month', now() at time zone 'America/Toronto') at time zone 'America/Toronto');
  v_spendable integer := private.reward_balance(p_user, false) - private.reward_reserved(p_user);
  v_this_month integer;
begin
  select coalesce(sum(points), 0) into v_this_month from public.reward_spends
  where buyer_id = p_user and wallet = 'buyer' and status in ('pending', 'confirmed') and created_at >= v_month_start;
  return greatest(least(coalesce(private.setting_integer('rewards.max_points'), 0) / 2 - v_this_month, v_spendable), 0);
end;
$$;
-- The bonus wallet: spendable at once, half of the maximum balance a month.
create function private.bonus_balance(p_user uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(points), 0)::integer from public.reward_ledger where user_id = p_user and wallet = 'bonus';
$$;
revoke all on function private.bonus_balance(uuid) from public;

create function private.bonus_spend_left(p_user uuid)
returns integer
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_month_start timestamptz := (date_trunc('month', now() at time zone 'America/Toronto') at time zone 'America/Toronto');
  v_reserved integer;
  v_this_month integer;
begin
  select coalesce(sum(points), 0) into v_reserved from public.reward_spends where buyer_id = p_user and wallet = 'bonus' and status = 'pending';
  select coalesce(sum(points), 0) into v_this_month from public.reward_spends
  where buyer_id = p_user and wallet = 'bonus' and status in ('pending', 'confirmed') and created_at >= v_month_start;
  return greatest(least(coalesce(private.setting_integer('rewards.max_points'), 0) / 2 - v_this_month,
    private.bonus_balance(p_user) - v_reserved), 0);
end;
$$;
revoke all on function private.bonus_spend_left(uuid) from public;

drop function public.spend_reward_points(uuid, integer);
create function public.spend_reward_points(p_seller uuid, p_points integer, p_wallet text default 'buyer')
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
create or replace function public.decide_reward_spend(p_spend uuid, p_confirm boolean, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
  v_spend public.reward_spends;
begin
  select * into v_spend from public.reward_spends where id = p_spend for update;
  if not found then
    raise exception 'SPEND_NOT_FOUND' using errcode = 'P0002';
  end if;
  perform private.require_claim_shop_access(v_spend.seller_id);
  if v_spend.status <> 'pending' then
    raise exception 'SPEND_NOT_PENDING' using errcode = '55000';
  end if;

  if not coalesce(p_confirm, false) then
    if nullif(btrim(p_reason), '') is null then
      raise exception 'REASON_REQUIRED' using errcode = '23514';
    end if;
    update public.reward_spends set status = 'declined', reason = left(btrim(p_reason), 500), decided_by = v_user, decided_at = now()
    where id = p_spend;
    perform private.write_audit('rewards.spend_decline', 'reward_spend', p_spend::text, left(btrim(p_reason), 500),
      jsonb_build_object('seller', v_spend.seller_id));
    perform private.enqueue_email(v_spend.buyer_id, 'reward_spend_declined',
      jsonb_build_object('shop', (select name from public.sellers where id = v_spend.seller_id), 'reason', left(btrim(p_reason), 500)),
      'reward_spend_declined:' || p_spend);
    return;
  end if;

  update public.reward_spends set status = 'confirmed', decided_by = v_user, decided_at = now() where id = p_spend;
  insert into public.reward_ledger (user_id, kind, points, spend_id, wallet) values (v_spend.buyer_id, 'spend', -v_spend.points, p_spend, v_spend.wallet);
  -- A buyer balance spent down to 0: with Repeat points off, this buyer earns no more.
  if v_spend.wallet = 'buyer' and private.reward_balance(v_spend.buyer_id, true) <= 0 then
    update public.reward_members set used_up_at = coalesce(used_up_at, now()) where user_id = v_spend.buyer_id;
  end if;
  perform private.write_audit('rewards.spend_confirm', 'reward_spend', p_spend::text, null,
    jsonb_build_object('seller', v_spend.seller_id, 'points', v_spend.points, 'value_minor', v_spend.value_minor));
  perform private.enqueue_email(v_spend.buyer_id, 'reward_spend_confirmed',
    jsonb_build_object('shop', (select name from public.sellers where id = v_spend.seller_id)),
    'reward_spend_confirmed:' || p_spend);
end;
$$;
drop function public.my_reward_spends(integer, integer);
create function public.my_reward_spends(p_limit integer default 20, p_offset integer default 0)
returns table (id uuid, shop_name text, points integer, value_minor bigint, status text, reason text,
  settled boolean, created_at timestamptz, total bigint, wallet text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
begin
  return query
    select r.id, s.name, r.points, r.value_minor, r.status, case when r.status = 'declined' then r.reason end,
      r.settled_at is not null, r.created_at, count(*) over (), r.wallet
    from public.reward_spends r join public.sellers s on s.id = r.seller_id
    where r.buyer_id = v_user
    order by r.created_at desc, r.id
    limit greatest(least(coalesce(p_limit, 20), 50), 1) offset greatest(coalesce(p_offset, 0), 0);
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
    'has_bonus', exists (select 1 from public.reward_ledger where user_id = v_user and wallet = 'bonus')
  );
end;
$$;
-- Gives the referring marketer their bonus when a shop becomes verified for the first time.
-- A failure here must never stop a shop being verified.
create function private.marketer_bonus_on_verified()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_marketer uuid;
  v_points integer := coalesce(private.setting_integer('rewards.marketer_bonus_points'), 0);
  v_cap integer := coalesce(private.setting_integer('rewards.marketer_bonus_monthly_cap'), 0);
  v_month_start timestamptz := (date_trunc('month', now() at time zone 'America/Toronto') at time zone 'America/Toronto');
begin
  if new.verification_status not in ('provider_verified', 'manually_verified')
    or old.verification_status in ('provider_verified', 'manually_verified') then
    return null;
  end if;
  begin
    if not private.setting_is_on('rewards.marketer_bonus_enabled') or v_points <= 0 or v_cap <= 0 then
      return null;
    end if;
    if exists (select 1 from public.marketer_bonuses where seller_id = new.id) then
      return null;
    end if;
    -- The shop's owner signed up through a marketer's link, and that marketer is still active.
    select a.referrer_user_id into v_marketer
    from public.referral_attributions a
    join public.user_roles r on r.user_id = a.referrer_user_id and r.role_key = 'marketer' and r.status = 'active'
    join public.profiles p on p.id = a.referrer_user_id and p.status = 'active'
    where a.referred_user_id = new.owner_user_id and a.owner_type = 'marketer';
    if v_marketer is null then
      return null;
    end if;
    perform pg_advisory_xact_lock(hashtext('rewards.marketer_bonus:' || v_marketer::text));
    if (select count(*) from public.marketer_bonuses where marketer_id = v_marketer and created_at >= v_month_start) >= v_cap then
      return null;
    end if;
    insert into public.marketer_bonuses (seller_id, marketer_id, points) values (new.id, v_marketer, v_points);
    insert into public.reward_ledger (user_id, kind, points, wallet) values (v_marketer, 'bonus', v_points, 'bonus');
    insert into public.audit_logs (actor_id, action, target_type, target_id, metadata)
    values (null, 'rewards.marketer_bonus', 'user', v_marketer::text, jsonb_build_object('seller', new.id, 'points', v_points));
    perform private.enqueue_email(v_marketer, 'marketer_bonus_given', jsonb_build_object('shop', new.name), 'marketer_bonus_given:' || new.id);
  exception when others then
    raise warning 'marketer bonus not given: %', sqlerrm;
  end;
  return null;
end;
$$;
revoke all on function private.marketer_bonus_on_verified() from public;

create trigger marketer_bonus_on_verified after update of verification_status on public.sellers
  for each row execute function private.marketer_bonus_on_verified();

-- The marketer's bonuses, for their Referrals page.
create function public.my_marketer_bonuses(p_limit integer default 20, p_offset integer default 0)
returns table (shop_name text, shop_slug text, points integer, created_at timestamptz, total bigint, total_points bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
begin
  return query
    select s.name, s.slug, b.points, b.created_at, count(*) over (), sum(b.points) over ()
    from public.marketer_bonuses b join public.sellers s on s.id = b.seller_id
    where b.marketer_id = v_user
    order by b.created_at desc, b.seller_id
    limit greatest(least(coalesce(p_limit, 20), 50), 1) offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

-- A marketer with bonus points gets the Reward points page too.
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
$$;
revoke execute on function public.spend_reward_points(uuid, integer, text) from public, anon;
grant execute on function public.spend_reward_points(uuid, integer, text) to authenticated;
revoke execute on function public.my_reward_spends(integer, integer) from public, anon;
grant execute on function public.my_reward_spends(integer, integer) to authenticated;
revoke execute on function public.my_marketer_bonuses(integer, integer) from public, anon;
grant execute on function public.my_marketer_bonuses(integer, integer) to authenticated;
