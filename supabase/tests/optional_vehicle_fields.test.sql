-- Every cargo car detail is optional (owner, 2026-12-22): a car with no date stays until it is
-- taken down, its name is whatever is known, and a photo is still needed to publish.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

create function pg_temp.act_as(p_user uuid)
returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

insert into auth.users (id, email, email_confirmed_at) values ('00000000-0000-4000-8000-0000000d0a01', 'opt-dealer@example.com', now());
insert into user_roles (user_id, role_key) values ('00000000-0000-4000-8000-0000000d0a01', 'seller');
insert into sellers (id, owner_user_id, slug, name, city, verification_status) values
  ('00000000-0000-4000-8000-0000000d0b01', '00000000-0000-4000-8000-0000000d0a01', 'opt-shop', 'Opt Shop', 'Toronto', 'manually_verified');
create temp table car (id uuid, label text);
grant select, insert on car to anon, authenticated, service_role;

-- The name helper.
select is(private.vehicle_title(2019, 'Honda', 'Odyssey', 'Toronto', 'Lagos'), '2019 Honda Odyssey', 'a full name');
select is(private.vehicle_title(null, ' Toyota ', '', null, null), 'Toyota', 'only what is known');
select is(private.vehicle_title(null, null, null, 'Toronto', 'Lagos'), 'Cargo car: Toronto → Lagos', 'the route when there is no name');
select is(private.vehicle_title(null, null, null, null, ' '), 'Cargo car', 'and the plain label with nothing');

select pg_temp.act_as('00000000-0000-4000-8000-0000000d0a01');
set local role authenticated;
select lives_ok($$ insert into car select save_vehicle_listing(null, ' ', '', null, '', null, null, null, '{}', 'accepting_cargo'), 'empty' $$,
  'a car can be saved with every detail empty');
select results_eq($$ select make, model, year, origin_city, departure_date, available_kg from shop_vehicle_listings('00000000-0000-4000-8000-0000000d0b01') $$,
  $$ values (null::text, null::text, null::integer, null::text, null::date, null::integer) $$, 'empty text is stored as nothing');
select throws_ok($$ select publish_vehicle_listing((select id from car where label = 'empty')) $$, '23514', 'LISTING_INCOMPLETE', 'it still needs a photo to go live');
select throws_ok($$ select save_vehicle_listing((select id from car where label = 'empty'), null, null, null, null, null, (now() at time zone 'America/Toronto')::date - 1, null, '{}', 'accepting_cargo') $$,
  '23514', 'DEPARTURE_IN_PAST', 'a date that is given cannot be in the past');
reset role;
select alike((select slug from vehicle_listings where id = (select id from car where label = 'empty')), 'cargo-car%', 'its address is made from "cargo car"');
select is((select metadata ->> 'name' from audit_logs where action = 'vehicle.create' and target_id = (select id::text from car where label = 'empty')), 'Cargo car', 'and the audit names it');

set local role service_role;
select isnt(record_vehicle_image('00000000-0000-4000-8000-0000000d0a01', (select id from car where label = 'empty'), 'biqbaq/vehicles/opt', 'https://res.cloudinary.com/opt.jpg'), null, 'a photo is added');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000d0a01');
set local role authenticated;
select lives_ok($$ select publish_vehicle_listing((select id from car where label = 'empty')) $$, 'with a photo, it goes live');
reset role;

-- No date: it stays public, after dated cars, until taken down.
set local role anon;
select isnt_empty($$ select 1 from public_vehicle_listings where id = (select id from car where label = 'empty') $$, 'a car with no date is public');
select is((select images -> 0 ->> 'alt' from public_vehicle_listings where id = (select id from car where label = 'empty')), 'Cargo car', 'its photo is described by its name');
reset role;
update vehicle_listings set departure_date = (now() at time zone 'America/Toronto')::date - 1, origin_city = 'Toronto'
  where id = (select id from car where label = 'empty');
select is_empty($$ select 1 from public_vehicle_listings where id = (select id from car where label = 'empty') $$, 'a dated car still leaves once its date has passed');

-- Moderation and search name it by what it has.
update vehicle_listings set departure_date = null where id = (select id from car where label = 'empty');
insert into user_roles (user_id, role_key) values ('00000000-0000-4000-8000-0000000d0a01', 'super_admin');
select pg_temp.act_as('00000000-0000-4000-8000-0000000d0a01');
set local role authenticated;
select is((select name from admin_list_moderation_vehicles(null, 'Cargo car: Toronto') limit 1), 'Cargo car: Toronto', 'moderation finds and names it');
select is((select title from search_my_things('Cargo') where kind = 'vehicle' limit 1), 'Cargo car: Toronto', 'so does the dashboard search');
reset role;

select * from finish();
rollback;
