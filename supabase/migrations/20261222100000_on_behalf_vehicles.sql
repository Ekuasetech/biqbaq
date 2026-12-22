-- Cargo cars on behalf of a seller (owner's request and choices, 2026-12-22). Admins and
-- Co-admins already work on a seller's products from Admin › Shops (Q-69); this lets them post
-- the seller's cargo cars too, with the same permissions:
--   products.edit_on_behalf    opens the shop's cars, edits, unpublishes, deletes, photos;
--   products.create_on_behalf  adds a car;
--   products.publish_on_behalf publishes one (and the "Publishing on behalf of sellers"
--                              switch must be on, as for products).
-- Super Admin has every permission. Cars still need an active, verified shop (Q-04, Q-05),
-- whoever posts them. The car stays the seller's; the person acting is the actor, and the
-- audit record names the shop. The seller is told when Biqbaq publishes a car for them.

-- The shop a car action happens in. With no shop given, the caller's own. The owner may act
-- in their own shop; an Admin or Co-admin needs the on-behalf permissions and an open shop.
create function private.vehicle_shop(p_seller uuid, p_permission text)
returns public.sellers
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_shop public.sellers;
begin
  perform private.require_active_account();
  if p_seller is null then
    select * into v_shop from public.sellers where owner_user_id = auth.uid();
  else
    select * into v_shop from public.sellers where id = p_seller;
  end if;
  if not found then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  if not private.is_active_seller_owner(v_shop.id) and not (
    v_shop.status = 'active' and private.can_act_for_sellers() and private.has_permission(p_permission)
  ) then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  if v_shop.verification_status not in ('provider_verified', 'manually_verified') then
    raise exception 'VERIFICATION_REQUIRED' using errcode = '42501';
  end if;
  return v_shop;
end;
$$;
revoke all on function private.vehicle_shop(uuid, text) from public;

-- A car the caller may work on: their own, or, for an Admin or Co-admin acting for sellers,
-- any open shop's.
create or replace function private.require_vehicle_owner(p_listing uuid)
returns public.vehicle_listings
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_listing public.vehicle_listings;
begin
  perform private.require_active_account();
  select * into v_listing from public.vehicle_listings where id = p_listing and deleted_at is null;
  if not found or not (
    private.is_active_seller_owner(v_listing.seller_id)
    or (private.can_act_for_sellers() and exists (select 1 from public.sellers where id = v_listing.seller_id and status = 'active'))
  ) then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  return v_listing;
end;
$$;

-- Audits a car action, naming the shop when someone other than its owner did it.
create function private.vehicle_audit(p_action text, p_listing uuid, p_seller uuid, p_metadata jsonb default '{}'::jsonb)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.audit_logs (actor_id, action, target_type, target_id, on_behalf_of_seller_id, metadata)
  values (auth.uid(), p_action, 'vehicle_listing', p_listing::text,
    (select id from public.sellers where id = p_seller and owner_user_id is distinct from auth.uid()), p_metadata);
$$;
revoke all on function private.vehicle_audit(text, uuid, uuid, jsonb) from public;

-- One shop's cars, any state, for its owner or an Admin or Co-admin acting for sellers.
create function public.shop_vehicle_listings(p_seller uuid, p_limit integer default 20, p_offset integer default 0)
returns table (id uuid, slug text, make text, model text, year integer, origin_city text, destination_city text, departure_date date,
  available_kg integer, restrictions text[], cargo_status text, status text, views bigint, photos jsonb, is_public boolean, total bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select v.id, v.slug, v.make, v.model, v.year, v.origin_city, v.destination_city, v.departure_date, v.available_kg, v.restrictions,
    v.cargo_status, v.status,
    coalesce((select t.views from public.vehicle_view_totals t where t.vehicle_listing_id = v.id), 0)::bigint,
    coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'secure_url', m.secure_url, 'is_primary', m.is_primary, 'display_order', m.display_order, 'entity_id', m.entity_id) order by m.is_primary desc, m.display_order)
      from public.media_assets m where m.entity_type = 'vehicle' and m.entity_id = v.id), '[]'::jsonb),
    exists (select 1 from public.public_vehicle_listings pv where pv.id = v.id),
    count(*) over ()
  from public.vehicle_listings v
  join public.sellers s on s.id = v.seller_id
  where v.seller_id = p_seller and v.deleted_at is null
    and (s.owner_user_id = auth.uid() or (s.status = 'active' and private.can_act_for_sellers()))
  order by v.departure_date, v.id
  limit greatest(least(coalesce(p_limit, 20), 100), 1) offset greatest(coalesce(p_offset, 0), 0);
$$;
revoke execute on function public.shop_vehicle_listings(uuid, integer, integer) from public, anon;
grant execute on function public.shop_vehicle_listings(uuid, integer, integer) to authenticated;

-- Saving now names the shop. Without one it is the caller's own, as before.
drop function public.save_vehicle_listing(uuid, text, text, integer, text, text, date, integer, text[], text);
create function public.save_vehicle_listing(
  p_id uuid,
  p_make text,
  p_model text,
  p_year integer,
  p_origin text,
  p_destination text,
  p_departure date,
  p_available_kg integer,
  p_restrictions text[],
  p_cargo_status text,
  p_seller uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_shop public.sellers;
  v_id uuid := p_id;
  v_listing public.vehicle_listings;
  v_restrictions text[] := (select coalesce(array_agg(btrim(r)), '{}') from unnest(coalesce(p_restrictions, '{}')) r where btrim(r) <> '');
begin
  if v_id is null then
    v_shop := private.vehicle_shop(p_seller, 'products.create_on_behalf');
  else
    v_listing := private.require_vehicle_owner(v_id);
    v_shop := private.vehicle_shop(v_listing.seller_id, 'products.edit_on_behalf');
  end if;
  if p_departure is null or p_departure < (now() at time zone 'America/Toronto')::date then
    raise exception 'DEPARTURE_IN_PAST' using errcode = '23514';
  end if;
  if exists (select 1 from unnest(v_restrictions) r where char_length(r) > 120) then
    raise exception 'DETAILS_INVALID' using errcode = '23514';
  end if;
  begin
    if v_id is null then
      insert into public.vehicle_listings (seller_id, slug, make, model, year, origin_city, destination_city, departure_date, available_kg, restrictions, cargo_status, created_by)
      values (v_shop.id, private.unique_slug(p_year || ' ' || coalesce(p_make, '') || ' ' || coalesce(p_model, ''), 'public.vehicle_listings', 'car'),
        btrim(p_make), btrim(p_model), p_year, btrim(p_origin), btrim(p_destination), p_departure, coalesce(p_available_kg, 0), v_restrictions,
        coalesce(p_cargo_status, 'accepting_cargo'), auth.uid())
      returning id into v_id;
      perform private.vehicle_audit('vehicle.create', v_id, v_shop.id, jsonb_build_object('name', p_year || ' ' || p_make || ' ' || p_model));
    else
      if v_listing.status not in ('draft', 'published', 'unpublished') then
        raise exception 'LISTING_NOT_EDITABLE' using errcode = '55000';
      end if;
      update public.vehicle_listings set make = btrim(p_make), model = btrim(p_model), year = p_year, origin_city = btrim(p_origin),
        destination_city = btrim(p_destination), departure_date = p_departure, available_kg = coalesce(p_available_kg, 0),
        restrictions = v_restrictions, cargo_status = coalesce(p_cargo_status, 'accepting_cargo')
      where id = v_id;
      perform private.vehicle_audit('vehicle.edit', v_id, v_shop.id, jsonb_build_object('status', v_listing.status));
    end if;
  exception
    when check_violation then raise exception 'DETAILS_INVALID' using errcode = '23514';
    when not_null_violation then raise exception 'DETAILS_INVALID' using errcode = '23514';
  end;
  return v_id;
end;
$$;
revoke execute on function public.save_vehicle_listing(uuid, text, text, integer, text, text, date, integer, text[], text, uuid) from public, anon;
grant execute on function public.save_vehicle_listing(uuid, text, text, integer, text, text, date, integer, text[], text, uuid) to authenticated;

-- As before, plus: publishing for a seller needs products.publish_on_behalf and the
-- on-behalf switch, and the seller is told (bell, push and email), naming Biqbaq.
create or replace function public.publish_vehicle_listing(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_listing public.vehicle_listings := private.require_vehicle_owner(p_id);
  v_shop public.sellers := private.vehicle_shop(v_listing.seller_id, 'products.publish_on_behalf');
  v_on_behalf boolean := v_shop.owner_user_id is distinct from auth.uid();
begin
  if v_on_behalf and not private.setting_is_on('publishing.on_behalf_enabled') then
    raise exception 'ON_BEHALF_DISABLED' using errcode = '55000';
  end if;
  if v_listing.status not in ('draft', 'unpublished') then
    raise exception 'LISTING_NOT_PUBLISHABLE' using errcode = '55000';
  end if;
  if v_shop.publishing_suspended or not private.setting_is_on('publishing.global_enabled') then
    raise exception 'SELLER_PUBLISHING_SUSPENDED' using errcode = '55000';
  end if;
  if not exists (select 1 from public.media_assets where entity_type = 'vehicle' and entity_id = p_id) then
    raise exception 'LISTING_INCOMPLETE' using errcode = '23514';
  end if;
  if v_listing.departure_date < (now() at time zone 'America/Toronto')::date then
    raise exception 'DEPARTURE_IN_PAST' using errcode = '23514';
  end if;
  update public.vehicle_listings set status = 'published', first_published_at = coalesce(first_published_at, now()) where id = p_id;
  perform private.vehicle_audit('vehicle.publish', p_id, v_shop.id);
  if v_on_behalf then
    perform private.enqueue_email(
      v_shop.owner_user_id,
      'vehicle_published_for_you',
      jsonb_build_object('product', v_listing.year || ' ' || v_listing.make || ' ' || v_listing.model, 'shop', v_shop.name),
      'vehicle_published_for_you:' || p_id || ':' || gen_random_uuid()
    );
  end if;
end;
$$;

create or replace function public.unpublish_vehicle_listing(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_listing public.vehicle_listings := private.require_vehicle_owner(p_id);
begin
  if v_listing.status <> 'published' then
    raise exception 'LISTING_NOT_PUBLISHED' using errcode = '55000';
  end if;
  update public.vehicle_listings set status = 'unpublished' where id = p_id;
  perform private.vehicle_audit('vehicle.unpublish', p_id, v_listing.seller_id);
end;
$$;

create or replace function public.delete_vehicle_listing(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_listing public.vehicle_listings := private.require_vehicle_owner(p_id);
begin
  if v_listing.status = 'suspended' then
    raise exception 'LISTING_SUSPENDED' using errcode = '55000';
  end if;
  update public.vehicle_listings set deleted_at = now(), status = 'archived' where id = p_id;
  perform private.vehicle_audit('vehicle.delete', p_id, v_listing.seller_id);
end;
$$;

create or replace function public.remove_vehicle_image(p_asset_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_asset public.media_assets;
  v_listing public.vehicle_listings;
begin
  select * into v_asset from public.media_assets where id = p_asset_id and entity_type = 'vehicle';
  if not found then
    raise exception 'IMAGE_NOT_FOUND' using errcode = 'P0002';
  end if;
  v_listing := private.require_vehicle_owner(v_asset.entity_id);
  if v_listing.status not in ('draft', 'published', 'unpublished') then
    raise exception 'LISTING_NOT_EDITABLE' using errcode = '55000';
  end if;
  if v_listing.status = 'published' and (select count(*) from public.media_assets where entity_type = 'vehicle' and entity_id = v_listing.id) = 1 then
    raise exception 'LAST_PHOTO' using errcode = '55000';
  end if;
  delete from public.media_assets where id = p_asset_id;
  if v_asset.is_primary then
    update public.media_assets set is_primary = true where id = (
      select id from public.media_assets where entity_type = 'vehicle' and entity_id = v_asset.entity_id order by display_order limit 1
    );
  end if;
  perform private.vehicle_audit('vehicle.image_remove', v_listing.id, v_listing.seller_id);
  return v_asset.cloudinary_public_id;
end;
$$;

-- The server records a photo after authorize_vehicle_image let the person upload it; the
-- audit record now names the shop when it was added for the seller.
create or replace function public.record_vehicle_image(p_actor uuid, p_id uuid, p_public_id text, p_secure_url text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
  v_asset uuid;
  v_seller uuid;
  v_owner uuid;
begin
  select v.seller_id, s.owner_user_id into v_seller, v_owner
  from public.vehicle_listings v join public.sellers s on s.id = v.seller_id where v.id = p_id for update of v;
  select count(*) into v_count from public.media_assets where entity_type = 'vehicle' and entity_id = p_id;
  insert into public.media_assets (entity_type, entity_id, cloudinary_public_id, secure_url, display_order, is_primary, uploaded_by)
  values ('vehicle', p_id, p_public_id, p_secure_url, v_count, v_count = 0, p_actor)
  returning id into v_asset;
  insert into public.audit_logs (actor_id, action, target_type, target_id, on_behalf_of_seller_id, metadata)
  values (p_actor, 'vehicle.image_add', 'vehicle_listing', p_id::text, case when v_owner is distinct from p_actor then v_seller end, '{}'::jsonb);
  return v_asset;
end;
$$;

-- Public links (Q-88) now also give each shop's cargo car developer link,
-- /api/v1/sellers/{slug}/vehicles (owner's request, 2026-12-22). It works while the shop is
-- active and verified, as only verified shops' cars are public (Q-05). Other kinds have none.
drop function public.admin_list_public_links(text, text, integer, integer);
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
  total bigint,
  cars_working boolean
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
        s.status = 'active' as working,
        s.status = 'active' and s.verification_status in ('provider_verified', 'manually_verified') as cars_working
      from public.sellers s
      join public.profiles p on p.id = s.owner_user_id
      join auth.users u on u.id = s.owner_user_id
      union all
      -- A writer's link works while their role and account are active.
      select 'writer', w.slug, coalesce(nullif(btrim(p.display_name), ''), w.slug), p.display_name, u.email::text,
        exists (select 1 from public.public_blog_writers pw where pw.slug = w.slug), null::boolean
      from public.blog_writers w
      join public.profiles p on p.id = w.user_id
      join auth.users u on u.id = w.user_id
      union all
      -- A portfolio's link works while it is published, not hidden, on an active account, and
      -- portfolios are switched on (Q-87).
      select 'portfolio', f.slug, coalesce(nullif(btrim(p.display_name), ''), f.slug), p.display_name, u.email::text,
        exists (select 1 from public.public_portfolios pp where pp.slug = f.slug), null::boolean
      from public.portfolios f
      join public.profiles p on p.id = f.user_id
      join auth.users u on u.id = f.user_id
    )
    select l.kind, l.slug, l.name, l.owner_name, l.owner_email, l.working, count(*) over (), l.cars_working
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
