-- Buyer reward points, stage 4 (PRD §13A, Q-76, Q-81): Super Admin pays shops for the points
-- buyers used there. The owner decided (2026-11-28): Super Admin pays by Interac e-Transfer
-- outside Biqbaq, then records it on the dashboard; the uses then show as settled on the shop's
-- and the buyer's dashboards, kept rather than deleted. Biqbaq never moves the money itself.

create table public.reward_settlements (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references public.sellers (id) on delete cascade,
  uses integer not null check (uses > 0),
  points integer not null check (points > 0),
  total_minor bigint not null check (total_minor >= 0),
  -- Super Admin's own note, such as the e-Transfer reference.
  reference text check (char_length(reference) <= 200),
  settled_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);
create index reward_settlements_seller on public.reward_settlements (seller_id, created_at desc);

alter table public.reward_spends add column settlement_id uuid references public.reward_settlements (id) on delete set null;

alter table public.reward_settlements enable row level security;
revoke all on public.reward_settlements from public, anon, authenticated;

-- What each shop is owed: confirmed point uses not yet paid for, largest total first.
create function public.admin_reward_payouts()
returns table (seller_id uuid, shop_name text, shop_slug text, uses bigint, points bigint, total_minor bigint, oldest timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_super_admin();
  return query
    select s.id, s.name, s.slug, count(*), sum(r.points)::bigint, sum(r.value_minor)::bigint, min(r.decided_at)
    from public.reward_spends r join public.sellers s on s.id = r.seller_id
    where r.status = 'confirmed' and r.settled_at is null
    group by s.id, s.name, s.slug
    order by sum(r.value_minor) desc, s.name;
end;
$$;

-- One shop's unpaid uses, for Super Admin to check before paying.
create function public.admin_shop_reward_uses(p_seller uuid)
returns table (id uuid, buyer_name text, buyer_email text, points integer, value_minor bigint, decided_at timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_super_admin();
  return query
    select r.id, p.display_name, u.email::text, r.points, r.value_minor, r.decided_at
    from public.reward_spends r
    join public.profiles p on p.id = r.buyer_id
    join auth.users u on u.id = r.buyer_id
    where r.seller_id = p_seller and r.status = 'confirmed' and r.settled_at is null
    order by r.decided_at, r.id;
end;
$$;

-- Records that Super Admin paid a shop for these uses. Only uses that are still confirmed,
-- unpaid and this shop's are settled; any that arrived since Super Admin looked stay unpaid.
create function public.admin_settle_reward_uses(p_seller uuid, p_spend_ids uuid[], p_reference text default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_super_admin();
  v_id uuid;
  v_uses integer;
  v_points integer;
  v_total bigint;
begin
  if p_spend_ids is null or cardinality(p_spend_ids) = 0 then
    raise exception 'NOTHING_TO_SETTLE' using errcode = '23514';
  end if;
  if char_length(coalesce(p_reference, '')) > 200 then
    raise exception 'TOO_LONG' using errcode = '23514';
  end if;

  perform 1 from public.reward_spends
  where id = any (p_spend_ids) and seller_id = p_seller and status = 'confirmed' and settled_at is null
  for update;
  select count(*), coalesce(sum(points), 0), coalesce(sum(value_minor), 0) into v_uses, v_points, v_total
  from public.reward_spends
  where id = any (p_spend_ids) and seller_id = p_seller and status = 'confirmed' and settled_at is null;
  if v_uses = 0 then
    raise exception 'NOTHING_TO_SETTLE' using errcode = '55000';
  end if;

  insert into public.reward_settlements (seller_id, uses, points, total_minor, reference, settled_by)
  values (p_seller, v_uses, v_points, v_total, nullif(btrim(p_reference), ''), v_actor)
  returning id into v_id;

  update public.reward_spends set settled_at = now(), settled_by = v_actor, settlement_id = v_id
  where id = any (p_spend_ids) and seller_id = p_seller and status = 'confirmed' and settled_at is null;

  perform private.write_audit('rewards.settle', 'reward_settlement', v_id::text, nullif(btrim(p_reference), ''),
    jsonb_build_object('seller', p_seller, 'uses', v_uses, 'points', v_points, 'total_minor', v_total));
  perform private.enqueue_email((select owner_user_id from public.sellers where id = p_seller), 'reward_uses_settled',
    jsonb_build_object('shop', (select name from public.sellers where id = p_seller)),
    'reward_uses_settled:' || v_id);
  return v_id;
end;
$$;

-- Past payments, newest first, for Super Admin's records.
create function public.admin_reward_settlements(p_limit integer default 20, p_offset integer default 0)
returns table (id uuid, shop_name text, uses integer, points integer, total_minor bigint, reference text,
  settled_by_name text, created_at timestamptz, total bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_super_admin();
  return query
    select t.id, s.name, t.uses, t.points, t.total_minor, t.reference, p.display_name, t.created_at, count(*) over ()
    from public.reward_settlements t
    join public.sellers s on s.id = t.seller_id
    left join public.profiles p on p.id = t.settled_by
    order by t.created_at desc, t.id
    limit greatest(least(coalesce(p_limit, 20), 100), 1) offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

revoke execute on function public.admin_reward_payouts() from public, anon;
grant execute on function public.admin_reward_payouts() to authenticated;
revoke execute on function public.admin_shop_reward_uses(uuid) from public, anon;
grant execute on function public.admin_shop_reward_uses(uuid) to authenticated;
revoke execute on function public.admin_settle_reward_uses(uuid, uuid[], text) from public, anon;
grant execute on function public.admin_settle_reward_uses(uuid, uuid[], text) to authenticated;
revoke execute on function public.admin_reward_settlements(integer, integer) from public, anon;
grant execute on function public.admin_reward_settlements(integer, integer) to authenticated;
