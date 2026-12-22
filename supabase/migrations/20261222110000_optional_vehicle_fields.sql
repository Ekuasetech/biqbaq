-- Cargo car details all optional (owner's request and choices, 2026-12-22): visitors and buyers
-- can always message the dealer for more. Decided by the owner:
--   * a car with no departure date stays live until the dealer unpublishes or deletes it,
--     after the dated cars; a dated car still leaves the site once its date has passed;
--   * the name is whatever of year, make and model is filled in; with none, "Cargo car" and
--     the route if known (the web pages translate this);
--   * a photo is still needed before publishing, so an empty listing cannot go live.

alter table public.vehicle_listings
  alter column make drop not null,
  alter column model drop not null,
  alter column year drop not null,
  alter column origin_city drop not null,
  alter column destination_city drop not null,
  alter column departure_date drop not null,
  alter column available_kg drop not null,
  alter column available_kg drop default;

-- A car's name for emails, messages, moderation and search. Pure, so anyone may call it.
create function private.vehicle_title(p_year integer, p_make text, p_model text, p_origin text, p_destination text)
returns text
language sql
immutable
set search_path = ''
as $$
  select coalesce(
    nullif(concat_ws(' ', p_year::text, nullif(btrim(p_make), ''), nullif(btrim(p_model), '')), ''),
    'Cargo car' || coalesce(': ' || nullif(concat_ws(' → ', nullif(btrim(p_origin), ''), nullif(btrim(p_destination), '')), ''), '')
  );
$$;
revoke all on function private.vehicle_title(integer, text, text, text, text) from public;
grant execute on function private.vehicle_title(integer, text, text, text, text) to anon, authenticated, service_role;

-- As before; a car with no departure date stays until the dealer takes it down.
create or replace view public.public_vehicle_listings as
  select
    v.id, v.slug, v.make, v.model, v.year, v.origin_city, v.destination_city, v.departure_date,
    v.available_kg, v.restrictions, v.cargo_status, v.first_published_at,
    coalesce((select t.views from public.vehicle_view_totals t where t.vehicle_listing_id = v.id), 0)::bigint as view_count,
    coalesce((
      select jsonb_agg(jsonb_build_object('url', m.secure_url, 'alt', coalesce(nullif(m.alt_text, ''), private.vehicle_title(v.year, v.make, v.model, v.origin_city, v.destination_city))) order by m.is_primary desc, m.display_order)
      from public.media_assets m where m.entity_type = 'vehicle' and m.entity_id = v.id
    ), '[]'::jsonb) as images,
    s.slug as seller_slug, s.name as seller_name, s.city as seller_city,
    s.verification_status in ('provider_verified', 'manually_verified') as seller_verified
  from public.vehicle_listings v
  join public.sellers s on s.id = v.seller_id
  where v.status = 'published' and v.deleted_at is null and s.status = 'active'
    and s.verification_status in ('provider_verified', 'manually_verified')
    and (v.departure_date is null or v.departure_date >= (now() at time zone 'America/Toronto')::date);

-- Every field may be left empty; empty text is stored as nothing. A date, if given, cannot be
-- in the past.
create or replace function public.save_vehicle_listing(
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
  v_make text := nullif(btrim(p_make), '');
  v_model text := nullif(btrim(p_model), '');
  v_origin text := nullif(btrim(p_origin), '');
  v_destination text := nullif(btrim(p_destination), '');
  v_title text := private.vehicle_title(p_year, p_make, p_model, p_origin, p_destination);
  v_restrictions text[] := (select coalesce(array_agg(btrim(r)), '{}') from unnest(coalesce(p_restrictions, '{}')) r where btrim(r) <> '');
begin
  if v_id is null then
    v_shop := private.vehicle_shop(p_seller, 'products.create_on_behalf');
  else
    v_listing := private.require_vehicle_owner(v_id);
    v_shop := private.vehicle_shop(v_listing.seller_id, 'products.edit_on_behalf');
  end if;
  if p_departure < (now() at time zone 'America/Toronto')::date then
    raise exception 'DEPARTURE_IN_PAST' using errcode = '23514';
  end if;
  if exists (select 1 from unnest(v_restrictions) r where char_length(r) > 120) then
    raise exception 'DETAILS_INVALID' using errcode = '23514';
  end if;
  begin
    if v_id is null then
      insert into public.vehicle_listings (seller_id, slug, make, model, year, origin_city, destination_city, departure_date, available_kg, restrictions, cargo_status, created_by)
      values (v_shop.id, private.unique_slug(v_title, 'public.vehicle_listings', 'cargo-car'),
        v_make, v_model, p_year, v_origin, v_destination, p_departure, p_available_kg, v_restrictions,
        coalesce(p_cargo_status, 'accepting_cargo'), auth.uid())
      returning id into v_id;
      perform private.vehicle_audit('vehicle.create', v_id, v_shop.id, jsonb_build_object('name', v_title));
    else
      if v_listing.status not in ('draft', 'published', 'unpublished') then
        raise exception 'LISTING_NOT_EDITABLE' using errcode = '55000';
      end if;
      update public.vehicle_listings set make = v_make, model = v_model, year = p_year, origin_city = v_origin,
        destination_city = v_destination, departure_date = p_departure, available_kg = p_available_kg,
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

-- As before, naming a car with missing details by what it has.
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
      jsonb_build_object('product', private.vehicle_title(v_listing.year, v_listing.make, v_listing.model, v_listing.origin_city, v_listing.destination_city), 'shop', v_shop.name),
      'vehicle_published_for_you:' || p_id || ':' || gen_random_uuid()
    );
  end if;
end;
$$;

-- Conversations, the dashboard search, enquiries and moderation name cars the same way.
create or replace function public.my_conversations(p_archived boolean default false)
returns table (
  id uuid,
  side text,
  status text,
  other_name text,
  shop_name text,
  shop_slug text,
  listing_type text,
  listing_name text,
  listing_slug text,
  last_message_at timestamptz,
  last_body text,
  last_from_me boolean,
  unread integer,
  can_reply boolean,
  last_read boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  with mine as (
    select c.*, private.conversation_side(c.buyer_id, c.seller_id) as side
    from public.conversations c
    where c.buyer_id = auth.uid()
      or c.seller_id in (
        select s.id from public.sellers s where s.owner_user_id = auth.uid()
        union select m.seller_id from public.seller_staff_memberships m where m.user_id = auth.uid() and m.status = 'active'
      )
  )
  select
    c.id, c.side, c.status,
    case when c.side = 'buyer' then s.name else coalesce(nullif(bp.display_name, ''), '') end,
    s.name, s.slug,
    case when c.product_id is not null then 'product' when c.vehicle_listing_id is not null then 'vehicle' end,
    coalesce(p.name, private.vehicle_title(v.year, v.make, v.model, v.origin_city, v.destination_city)),
    coalesce(p.slug, v.slug),
    c.last_message_at,
    last.body,
    last.sender_id = auth.uid(),
    (select count(*)::integer from public.messages m
      where m.conversation_id = c.id and m.sender_side <> c.side and m.created_at > coalesce(r.last_read_at, '-infinity'::timestamptz)),
    c.side = 'buyer' or private.has_seller_permission(c.seller_id, 'messages.respond'),
    case when last.sender_side = c.side then
      coalesce(last.created_at <= case when c.side = 'buyer' then c.seller_read_at else c.buyer_read_at end, false)
    end
  from mine c
  join public.sellers s on s.id = c.seller_id
  join public.profiles bp on bp.id = c.buyer_id
  left join public.products p on p.id = c.product_id
  left join public.vehicle_listings v on v.id = c.vehicle_listing_id
  left join public.conversation_reads r on r.conversation_id = c.id and r.user_id = auth.uid()
  left join lateral (
    select m.body, m.sender_id, m.sender_side, m.created_at from public.messages m where m.conversation_id = c.id order by m.created_at desc limit 1
  ) last on true
  where c.side is not null and (r.archived_at is not null) = coalesce(p_archived, false)
  order by c.last_message_at desc
  limit 200;
$$;

create or replace function public.admin_find_conversations(p_search text default null, p_limit integer default 20, p_offset integer default 0)
returns table (
  id uuid,
  buyer_name text,
  buyer_email text,
  shop_name text,
  listing_name text,
  status text,
  message_count integer,
  last_message_at timestamptz,
  total bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_search text := nullif(btrim(coalesce(p_search, '')), '');
begin
  if not private.is_super_admin() then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  return query
  select c.id, coalesce(bp.display_name, ''), u.email::text, s.name,
    coalesce(p.name, private.vehicle_title(v.year, v.make, v.model, v.origin_city, v.destination_city)),
    c.status,
    (select count(*)::integer from public.messages m where m.conversation_id = c.id),
    c.last_message_at,
    count(*) over ()
  from public.conversations c
  join public.sellers s on s.id = c.seller_id
  join public.profiles bp on bp.id = c.buyer_id
  left join auth.users u on u.id = c.buyer_id
  left join public.products p on p.id = c.product_id
  left join public.vehicle_listings v on v.id = c.vehicle_listing_id
  where v_search is null
    or u.email ilike '%' || v_search || '%' or bp.display_name ilike '%' || v_search || '%' or s.name ilike '%' || v_search || '%'
  order by c.last_message_at desc
  limit greatest(least(coalesce(p_limit, 20), 100), 1) offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

create or replace function public.search_my_things(p_query text)
returns table (kind text, id text, title text, detail text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_term text := btrim(coalesce(p_query, ''));
  v_like text;
  v_shop uuid;
  v_list uuid;
  v_platform uuid;
  v_super boolean := private.is_super_admin();
begin
  if v_user is null then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  if char_length(v_term) < 2 then
    return;
  end if;
  -- Typed % and _ are searched for as themselves.
  v_like := '%' || replace(replace(replace(left(v_term, 100), '\', '\\'), '%', '\%'), '_', '\_') || '%';

  select s.id into v_shop from public.sellers s where s.owner_user_id = v_user and private.is_active_seller_owner(s.id);
  if v_shop is not null then
    select l.id into v_list from public.email_lists l where l.seller_id = v_shop and l.enabled;

    return query
    select 'product', p.id::text, p.name, p.status
    from public.products p
    where p.seller_id = v_shop and p.deleted_at is null and p.name ilike v_like
    order by p.updated_at desc limit 5;

    return query
    select 'vehicle', v.id::text, private.vehicle_title(v.year, v.make, v.model, v.origin_city, v.destination_city), nullif(concat_ws(' → ', v.origin_city, v.destination_city), '')
    from public.vehicle_listings v
    where v.seller_id = v_shop and v.deleted_at is null
      and (v.make ilike v_like or v.model ilike v_like or private.vehicle_title(v.year, v.make, v.model, v.origin_city, v.destination_city) ilike v_like or v.origin_city ilike v_like)
    order by v.departure_date desc nulls last limit 5;
  end if;

  if v_super then
    select l.id into v_platform from public.email_lists l where l.owner_type = 'platform';
  end if;

  -- Clients and invoices: the shop's, then Biqbaq's for Super Admin (each marked by "list").
  return query
  select case when s.list_id = v_platform then 'biqbaq_client' else 'client' end, s.email, coalesce(s.name, s.email),
    s.email || coalesce(' · ' || s.phone, '')
  from public.list_subscribers s
  where s.list_id in (v_list, v_platform)
    and (s.email ilike v_like or s.name ilike v_like or s.phone ilike v_like)
  order by s.created_at desc limit 5;

  return query
  select case when i.list_id = v_platform then 'biqbaq_invoice' else 'invoice' end, i.id::text,
    private.invoice_label(i.kind, i.number), i.client_name
  from public.invoices i
  where i.list_id in (v_list, v_platform)
    and (private.invoice_label(i.kind, i.number) ilike v_like or i.client_name ilike v_like or i.client_email ilike v_like)
  order by i.created_at desc limit 5;

  return query
  select 'conversation', c.id::text,
    case when c.side = 'buyer' then c.shop_name else coalesce(nullif(c.other_name, ''), c.shop_name) end,
    coalesce(c.listing_name, c.last_body)
  from public.my_conversations(false) c
  where c.shop_name ilike v_like or c.other_name ilike v_like or c.listing_name ilike v_like
  limit 5;

  if v_super then
    return query
    select 'person', u.email::text, coalesce(nullif(p.display_name, ''), u.email::text), u.email::text
    from public.profiles p join auth.users u on u.id = p.id
    where p.display_name ilike v_like or u.email ilike v_like
    order by p.created_at desc limit 5;

    return query
    select 'shop', s.slug, s.name, s.city
    from public.sellers s
    where s.name ilike v_like or s.slug ilike v_like
    order by s.created_at desc limit 5;
  end if;
end;
$$;

create or replace function public.prepare_vehicle_enquiry(p_listing_id uuid, p_visitor_email_hash text, p_ip_hash text)
returns table (
  enquiry_id uuid,
  seller_email text,
  seller_locale text,
  product_name text,
  product_slug text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_seller uuid;
  v_owner uuid;
  v_email text;
  v_name text;
  v_slug text;
begin
  -- The public view decides what counts as public, so a draft, unpublished, deleted or
  -- suspended listing answers exactly like one that never existed.
  select v.seller_id, s.owner_user_id, private.vehicle_title(v.year, v.make, v.model, v.origin_city, v.destination_city), v.slug into v_seller, v_owner, v_name, v_slug
  from public.public_vehicle_listings pv
  join public.vehicle_listings v on v.id = pv.id
  join public.sellers s on s.id = v.seller_id
  where pv.id = p_listing_id;
  if not found then
    raise exception 'LISTING_NOT_FOUND' using errcode = 'P0002';
  end if;

  select u.email::text into v_email from auth.users u
  where u.id = v_owner and u.email_confirmed_at is not null;
  if v_email is null then
    raise exception 'SELLER_CANNOT_RECEIVE' using errcode = '55000';
  end if;

  perform private.hit_rate_limit('contact:ip:' || p_ip_hash, 'contact.max_per_ip_hour');
  perform private.hit_rate_limit('contact:email:' || p_visitor_email_hash, 'contact.max_per_email_hour');
  perform private.hit_rate_limit('contact:seller:' || v_seller, 'contact.max_per_seller_hour');
  delete from public.rate_limit_counters where window_start < now() - interval '2 days';

  return query
  with created as (
    insert into public.contact_enquiries (vehicle_listing_id, seller_id, visitor_email_hash, ip_hash)
    values (p_listing_id, v_seller, p_visitor_email_hash, p_ip_hash)
    returning id
  )
  select c.id, v_email, coalesce((select pr.locale from public.profiles pr where pr.id = v_owner), 'en'), v_name, v_slug
  from created c;
end;
$$;

create or replace function public.admin_list_moderation_vehicles(p_status text default null, p_search text default null, p_limit integer default 10, p_offset integer default 0)
returns table (id uuid, slug text, name text, status text, origin_city text, destination_city text, departure_date date, seller_name text, is_public boolean, total bigint)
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
  if not private.has_permission('vehicle_listings.moderate') then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  return query
    select v.id, v.slug, private.vehicle_title(v.year, v.make, v.model, v.origin_city, v.destination_city), v.status, v.origin_city, v.destination_city, v.departure_date, s.name,
      exists (select 1 from public.public_vehicle_listings pv where pv.id = v.id), count(*) over ()
    from public.vehicle_listings v join public.sellers s on s.id = v.seller_id
    where v.deleted_at is null and v.status <> 'draft'
      and (p_status is null or v.status = p_status)
      and (v_pattern is null or private.vehicle_title(v.year, v.make, v.model, v.origin_city, v.destination_city) ilike v_pattern or s.name ilike v_pattern)
    order by v.updated_at desc, v.id
    limit greatest(least(coalesce(p_limit, 10), 50), 1)
    offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

create or replace function public.set_vehicle_listing_suspended(p_id uuid, p_suspended boolean, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_reason text;
  v_listing public.vehicle_listings;
  v_owner uuid;
begin
  if not private.has_permission('vehicle_listings.moderate') then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  v_reason := private.moderation_reason(p_reason);
  select * into v_listing from public.vehicle_listings where id = p_id and deleted_at is null for update;
  if not found then
    raise exception 'LISTING_NOT_FOUND' using errcode = 'P0002';
  end if;
  select owner_user_id into v_owner from public.sellers where id = v_listing.seller_id;
  perform private.refuse_own_moderation(v_owner);
  if p_suspended is null or (p_suspended and v_listing.status not in ('published', 'unpublished')) or (not p_suspended and v_listing.status <> 'suspended') then
    raise exception 'MODERATION_NOT_ALLOWED' using errcode = '55000';
  end if;
  -- Restored as not public, so the seller chooses when it goes live again.
  update public.vehicle_listings set status = case when p_suspended then 'suspended' else 'unpublished' end where id = p_id;
  perform private.write_audit(case when p_suspended then 'vehicle.suspend' else 'vehicle.restore' end, 'vehicle_listing', p_id::text, v_reason, '{}'::jsonb);
  perform private.enqueue_email(v_owner, case when p_suspended then 'product_suspended' else 'product_restored' end,
    jsonb_build_object('product', private.vehicle_title(v_listing.year, v_listing.make, v_listing.model, v_listing.origin_city, v_listing.destination_city), 'reason', v_reason), 'moderation:' || gen_random_uuid());
end;
$$;
