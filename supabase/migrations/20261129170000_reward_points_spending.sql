-- Buyer reward points, stage 3 (PRD §13A, Q-76, Q-80): spending points on groceries. The owner
-- decided (2026-11-28):
--   - Points are spent only at verified shops whose main category is Food & groceries.
--   - Spending starts once the welcome points are unlocked; then all points can be spent.
--   - At most half of the maximum balance can be spent in a month (a calendar month, Toronto
--     time), so a full balance is used in two goes. Points never expire and are never refunded.
--   - The buyer asks to use points at a shop; the shop confirms it gave that much off, or
--     declines. The points are set aside while the shop decides, so they cannot be spent twice.
--   - The shop sees each use; Super Admin pays the shop by e-Transfer outside Biqbaq and then
--     marks it settled (stage 4), after which it shows as settled on both dashboards.
--   - When spending brings a balance to 0, that is recorded: with Repeat points off, such a
--     buyer earns no more.

alter table public.reward_ledger drop constraint reward_ledger_kind_check;
alter table public.reward_ledger add constraint reward_ledger_kind_check check (kind in ('welcome', 'earn', 'spend'));

create table public.reward_spends (
  id uuid primary key default gen_random_uuid(),
  buyer_id uuid not null references public.profiles (id) on delete cascade,
  seller_id uuid not null references public.sellers (id) on delete cascade,
  points integer not null check (points > 0),
  -- The points' value in cents when asked, at the points-per-dollar rate of that moment.
  value_minor bigint not null check (value_minor >= 0),
  -- pending: set aside, waiting for the shop. confirmed: the shop gave the discount.
  -- declined: by the shop. cancelled: by the buyer while pending.
  status text not null default 'pending' check (status in ('pending', 'confirmed', 'declined', 'cancelled')),
  reason text,
  decided_by uuid references public.profiles (id) on delete set null,
  decided_at timestamptz,
  -- Set by Super Admin after paying the shop (stage 4).
  settled_at timestamptz,
  settled_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  constraint decline_needs_reason check (status <> 'declined' or nullif(btrim(reason), '') is not null),
  constraint settled_only_confirmed check (settled_at is null or status = 'confirmed')
);
create index reward_spends_buyer on public.reward_spends (buyer_id, created_at desc);
create index reward_spends_seller on public.reward_spends (seller_id, status, created_at);

alter table public.reward_ledger add column spend_id uuid references public.reward_spends (id) on delete set null;

alter table public.reward_spends enable row level security;
revoke all on public.reward_spends from public, anon, authenticated;

-- Points set aside for spends the shops have not answered yet.
create function private.reward_reserved(p_user uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(points), 0)::integer from public.reward_spends where buyer_id = p_user and status = 'pending';
$$;
revoke all on function private.reward_reserved(uuid) from public;

-- How much a buyer may still spend this month: half of the maximum balance each calendar month
-- (Toronto), so a full balance is used in two goes (owner: "the total points to be used twice",
-- "spend half in a month"), and never more than they can spend now.
create function private.reward_spend_left(p_user uuid)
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
  where buyer_id = p_user and status in ('pending', 'confirmed') and created_at >= v_month_start;
  return greatest(least(coalesce(private.setting_integer('rewards.max_points'), 0) / 2 - v_this_month, v_spendable), 0);
end;
$$;
revoke all on function private.reward_spend_left(uuid) from public;

-- Welcome points unlock once the buyer has earned the rest of the maximum balance.
create function private.reward_unlocked(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.reward_members m
    where m.user_id = p_user
      and (select coalesce(sum(l.points), 0) from public.reward_ledger l
           where l.user_id = p_user and l.kind = 'earn' and l.points > 0 and l.available_at <= now())
          >= coalesce(private.setting_integer('rewards.max_points'), 0) - m.welcome_points
  );
$$;
revoke all on function private.reward_unlocked(uuid) from public;

-- The buyer asks to use points at a grocery shop. The points are set aside at once.
create function public.spend_reward_points(p_seller uuid, p_points integer)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
  v_id uuid;
  v_per_cad integer := greatest(coalesce(private.setting_integer('rewards.points_per_cad'), 100), 1);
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
  -- One buyer's spends wait in line, so two at once cannot both pass the checks below.
  perform pg_advisory_xact_lock(hashtext('rewards.spend:' || v_user::text));
  if not private.reward_unlocked(v_user) then
    raise exception 'POINTS_LOCKED' using errcode = '55000';
  end if;
  if p_points is null or p_points <= 0 then
    raise exception 'POINTS_INVALID' using errcode = '23514';
  end if;
  if p_points > private.reward_spend_left(v_user) then
    raise exception 'OVER_MONTHLY_LIMIT' using errcode = '55000';
  end if;

  insert into public.reward_spends (buyer_id, seller_id, points, value_minor)
  values (v_user, p_seller, p_points, (p_points::bigint * 100) / v_per_cad)
  returning id into v_id;

  perform private.write_audit('rewards.spend_request', 'reward_spend', v_id::text, null,
    jsonb_build_object('seller', p_seller, 'points', p_points));
  perform private.enqueue_email((select owner_user_id from public.sellers where id = p_seller), 'reward_spend_requested',
    jsonb_build_object('shop', (select name from public.sellers where id = p_seller)),
    'reward_spend_requested:' || v_id);
  return v_id;
end;
$$;

-- The buyer withdraws a request the shop has not answered: the points are free again.
create function public.cancel_reward_spend(p_spend uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := private.require_active_account();
begin
  update public.reward_spends set status = 'cancelled', decided_at = now()
  where id = p_spend and buyer_id = v_user and status = 'pending';
  if not found then
    raise exception 'SPEND_NOT_PENDING' using errcode = '55000';
  end if;
  perform private.write_audit('rewards.spend_cancel', 'reward_spend', p_spend::text);
end;
$$;

-- The shop confirms it gave the discount, or declines with a reason.
create function public.decide_reward_spend(p_spend uuid, p_confirm boolean, p_reason text default null)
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
  insert into public.reward_ledger (user_id, kind, points, spend_id) values (v_spend.buyer_id, 'spend', -v_spend.points, p_spend);
  -- A balance spent down to 0: with Repeat points off, this buyer earns no more.
  if private.reward_balance(v_spend.buyer_id, true) <= 0 then
    update public.reward_members set used_up_at = coalesce(used_up_at, now()) where user_id = v_spend.buyer_id;
  end if;
  perform private.write_audit('rewards.spend_confirm', 'reward_spend', p_spend::text, null,
    jsonb_build_object('seller', v_spend.seller_id, 'points', v_spend.points, 'value_minor', v_spend.value_minor));
  perform private.enqueue_email(v_spend.buyer_id, 'reward_spend_confirmed',
    jsonb_build_object('shop', (select name from public.sellers where id = v_spend.seller_id)),
    'reward_spend_confirmed:' || p_spend);
end;
$$;

-- The buyer's spends, newest first, with whether Biqbaq has settled them with the shop.
create function public.my_reward_spends(p_limit integer default 20, p_offset integer default 0)
returns table (id uuid, shop_name text, points integer, value_minor bigint, status text, reason text,
  settled boolean, created_at timestamptz, total bigint)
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
      r.settled_at is not null, r.created_at, count(*) over ()
    from public.reward_spends r join public.sellers s on s.id = r.seller_id
    where r.buyer_id = v_user
    order by r.created_at desc, r.id
    limit greatest(least(coalesce(p_limit, 20), 50), 1) offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

-- A shop's point uses: waiting ones to answer, and confirmed ones with whether Biqbaq has paid.
create function public.shop_reward_spends(p_seller uuid, p_status text default 'pending', p_limit integer default 20, p_offset integer default 0)
returns table (id uuid, buyer_name text, points integer, value_minor bigint, status text, reason text,
  settled_at timestamptz, created_at timestamptz, total bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_claim_shop_access(p_seller);
  return query
    select r.id, nullif(btrim(p.display_name), ''), r.points, r.value_minor, r.status, r.reason, r.settled_at,
      r.created_at, count(*) over ()
    from public.reward_spends r left join public.profiles p on p.id = r.buyer_id
    where r.seller_id = p_seller and (p_status is null or r.status = p_status)
    order by case when r.status = 'pending' then r.created_at end asc, r.created_at desc, r.id
    limit greatest(least(coalesce(p_limit, 20), 50), 1) offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

-- The buyer's points, now with what they can spend.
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
    'points_per_sale', coalesce(private.setting_integer('rewards.points_per_sale'), 100)
  );
end;
$$;

-- The sidebar counts a shop's waiting point uses together with its waiting claims.
create or replace function private.shop_points_waiting(p_seller uuid)
returns bigint
language sql
stable
security definer
set search_path = ''
as $$
  select (select count(*) from public.reward_claims where seller_id = p_seller and status = 'pending')
       + (select count(*) from public.reward_spends where seller_id = p_seller and status = 'pending');
$$;
revoke all on function private.shop_points_waiting(uuid) from public;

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

revoke execute on function public.spend_reward_points(uuid, integer) from public, anon;
grant execute on function public.spend_reward_points(uuid, integer) to authenticated;
revoke execute on function public.cancel_reward_spend(uuid) from public, anon;
grant execute on function public.cancel_reward_spend(uuid) to authenticated;
revoke execute on function public.decide_reward_spend(uuid, boolean, text) from public, anon;
grant execute on function public.decide_reward_spend(uuid, boolean, text) to authenticated;
revoke execute on function public.my_reward_spends(integer, integer) from public, anon;
grant execute on function public.my_reward_spends(integer, integer) to authenticated;
revoke execute on function public.shop_reward_spends(uuid, text, integer, integer) from public, anon;
grant execute on function public.shop_reward_spends(uuid, text, integer, integer) to authenticated;
