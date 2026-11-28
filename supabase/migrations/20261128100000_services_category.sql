-- A Services category (owner's request, 2026-11-28): sellers list services the same way as
-- products, and Shop by category on the front page gets a sixth card with its own photo slot,
-- which Super Admin can change on Site images like the others.

insert into public.categories (slug, name_en, name_fr) values
  ('services', 'Services', 'Services')
on conflict (slug) do nothing;

alter table public.site_images drop constraint site_images_slot_check;
alter table public.site_images add constraint site_images_slot_check check (slot in ('hero_1', 'hero_2', 'hero_3', 'get_started',
  'category_fashion', 'category_food', 'category_beauty', 'category_home', 'category_services', 'category_cargo_cars', 'about',
  'email_welcome_hero', 'email_tile_products', 'email_tile_cargo'));

create or replace function public.authorize_site_image(p_slot text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_super_admin();
  if p_slot is null or p_slot not in ('hero_1', 'hero_2', 'hero_3', 'get_started',
    'category_fashion', 'category_food', 'category_beauty', 'category_home', 'category_services', 'category_cargo_cars', 'about',
    'email_welcome_hero', 'email_tile_products', 'email_tile_cargo') then
    raise exception 'SLOT_NOT_FOUND' using errcode = 'P0002';
  end if;
  return jsonb_build_object(
    'max_images', 1,
    'max_bytes', (select (value #>> '{}')::integer from public.platform_settings where key = 'media.max_image_bytes'),
    'max_dimension', (select (value #>> '{}')::integer from public.platform_settings where key = 'media.max_dimension'),
    'formats', (select value from public.platform_settings where key = 'media.allowed_formats')
  );
end;
$$;

create or replace function public.record_site_image(p_actor uuid, p_slot text, p_public_id text, p_secure_url text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old text;
begin
  if p_slot not in ('hero_1', 'hero_2', 'hero_3', 'get_started',
    'category_fashion', 'category_food', 'category_beauty', 'category_home', 'category_services', 'category_cargo_cars', 'about',
    'email_welcome_hero', 'email_tile_products', 'email_tile_cargo') then
    raise exception 'SLOT_NOT_FOUND' using errcode = 'P0002';
  end if;
  select image_public_id into v_old from public.site_images where slot = p_slot for update;
  insert into public.site_images (slot, image_url, image_public_id, updated_by)
  values (p_slot, p_secure_url, p_public_id, p_actor)
  on conflict (slot) do update set image_url = excluded.image_url, image_public_id = excluded.image_public_id,
    updated_by = excluded.updated_by, updated_at = now();
  insert into public.audit_logs (actor_id, action, target_type, target_id, metadata)
  values (p_actor, 'site_image.upload', 'site_image', p_slot, '{}'::jsonb);
  return v_old;
end;
$$;
