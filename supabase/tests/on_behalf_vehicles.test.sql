-- Admins and Co-admins posting cargo cars for a shop (owner's request, 2026-12-22): the
-- products on-behalf permissions cover cars, only verified, open shops, and the seller is told.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

create function pg_temp.act_as(p_user uuid)
returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-4000-8000-0000000c0a01', 'obv-seller@example.com', now()),
  ('00000000-0000-4000-8000-0000000c0a02', 'obv-coadmin@example.com', now()),
  ('00000000-0000-4000-8000-0000000c0a03', 'obv-editor@example.com', now()),
  ('00000000-0000-4000-8000-0000000c0a04', 'obv-none@example.com', now()),
  ('00000000-0000-4000-8000-0000000c0a05', 'obv-super@example.com', now()),
  ('00000000-0000-4000-8000-0000000c0a06', 'obv-unverified@example.com', now()),
  ('00000000-0000-4000-8000-0000000c0a07', 'obv-staff@example.com', now());
insert into user_roles (user_id, role_key) values
  ('00000000-0000-4000-8000-0000000c0a01', 'seller'),
  ('00000000-0000-4000-8000-0000000c0a06', 'seller'),
  ('00000000-0000-4000-8000-0000000c0a02', 'co_admin'),
  ('00000000-0000-4000-8000-0000000c0a03', 'co_admin'),
  ('00000000-0000-4000-8000-0000000c0a04', 'co_admin'),
  ('00000000-0000-4000-8000-0000000c0a07', 'seller_staff');
insert into user_role_permissions (user_role_id, permission_key)
  select r.id, v.p from (values
    ('00000000-0000-4000-8000-0000000c0a02'::uuid, 'products.create_on_behalf'),
    ('00000000-0000-4000-8000-0000000c0a02'::uuid, 'products.edit_on_behalf'),
    ('00000000-0000-4000-8000-0000000c0a02'::uuid, 'products.publish_on_behalf'),
    ('00000000-0000-4000-8000-0000000c0a03'::uuid, 'products.edit_on_behalf'),
    ('00000000-0000-4000-8000-0000000c0a04'::uuid, 'vehicle_listings.moderate')
  ) v (u, p) join user_roles r on r.user_id = v.u and r.role_key = 'co_admin';
insert into sellers (id, owner_user_id, slug, name, city, verification_status) values
  ('00000000-0000-4000-8000-0000000c0b01', '00000000-0000-4000-8000-0000000c0a01', 'obv-shop', 'OBV Shop', 'Toronto', 'manually_verified'),
  ('00000000-0000-4000-8000-0000000c0b02', '00000000-0000-4000-8000-0000000c0a06', 'obv-unverified', 'OBV Unverified', 'Ottawa', 'unverified');
-- A staff member of the shop, with every shop permission: cars stay the owner's (and admins').
insert into seller_staff_memberships (id, seller_id, user_id, status) values
  ('00000000-0000-4000-8000-0000000c0d01', '00000000-0000-4000-8000-0000000c0b01', '00000000-0000-4000-8000-0000000c0a07', 'active');
insert into seller_staff_permissions (membership_id, permission_key)
  select '00000000-0000-4000-8000-0000000c0d01', key from permissions where scope = 'seller';
update platform_settings set value = 'true' where key = 'email.notifications_enabled';

create temp table car (id uuid, label text);
grant select, insert on car to authenticated, service_role;
create temp table today (d date);
insert into today select (now() at time zone 'America/Toronto')::date;
grant select on today to authenticated, service_role;

-- A Co-admin with all three on-behalf permissions adds a car to the shop.
select pg_temp.act_as('00000000-0000-4000-8000-0000000c0a02');
set local role authenticated;
select lives_ok($$ insert into car select save_vehicle_listing(null, 'Toyota', 'Sienna', 2020, 'Toronto', 'Lagos', (select d from today) + 20, 400, '{}', 'accepting_cargo',
  '00000000-0000-4000-8000-0000000c0b01'), 'first' $$, 'the Co-admin adds a car for the shop');
select results_eq($$ select make, status, total::int from shop_vehicle_listings('00000000-0000-4000-8000-0000000c0b01') $$,
  $$ values ('Toyota', 'draft', 1) $$, 'the Co-admin sees the shop''s cars');
select is_empty($$ select 1 from my_vehicle_listings() $$, 'the car is not the Co-admin''s own');
select lives_ok($$ select authorize_vehicle_image((select id from car where label = 'first')) $$, 'the Co-admin may add a photo');
reset role;

select results_eq($$ select seller_id, created_by from vehicle_listings where id = (select id from car where label = 'first') $$,
  $$ values ('00000000-0000-4000-8000-0000000c0b01'::uuid, '00000000-0000-4000-8000-0000000c0a02'::uuid) $$,
  'the car is the shop''s, created by the Co-admin');
select results_eq($$ select actor_id, on_behalf_of_seller_id from audit_logs where action = 'vehicle.create' and target_id = (select id::text from car where label = 'first') $$,
  $$ values ('00000000-0000-4000-8000-0000000c0a02'::uuid, '00000000-0000-4000-8000-0000000c0b01'::uuid) $$,
  'the audit keeps the actor and the shop apart');

set local role service_role;
select isnt(record_vehicle_image('00000000-0000-4000-8000-0000000c0a02', (select id from car where label = 'first'), 'biqbaq/vehicles/obv', 'https://res.cloudinary.com/obv.jpg'), null,
  'the server records the photo');
reset role;
select is((select on_behalf_of_seller_id from audit_logs where action = 'vehicle.image_add' and target_id = (select id::text from car where label = 'first')),
  '00000000-0000-4000-8000-0000000c0b01'::uuid, 'the photo is audited as added for the shop');

select pg_temp.act_as('00000000-0000-4000-8000-0000000c0a02');
set local role authenticated;
select lives_ok($$ select publish_vehicle_listing((select id from car where label = 'first')) $$, 'the Co-admin publishes it');
reset role;
select isnt_empty($$ select 1 from public_vehicle_listings where id = (select id from car where label = 'first') $$, 'it is on the site');
select is((select on_behalf_of_seller_id from audit_logs where action = 'vehicle.publish' and target_id = (select id::text from car where label = 'first')),
  '00000000-0000-4000-8000-0000000c0b01'::uuid, 'publishing is audited for the shop');
select is((select count(*)::int from notifications where user_id = '00000000-0000-4000-8000-0000000c0a01' and type = 'vehicle_published_for_you' and data ->> 'product' = '2020 Toyota Sienna'), 1,
  'the seller gets a notification');
select is((select count(*)::int from background_jobs where user_id = '00000000-0000-4000-8000-0000000c0a01' and payload ->> 'template' = 'vehicle_published_for_you'), 1,
  'and an email');
select is((select count(*)::int from background_jobs where payload::text like '%obv-coadmin%' or payload::text like '%0000000c0a02%'), 0,
  'the email does not name the Co-admin');
select is((select count(*)::int from product_publication_ledger where seller_id = '00000000-0000-4000-8000-0000000c0b01'), 0, 'no publishing place is used (Q-05)');

-- The seller still owns it: they edit it, and their own publishing sends no notice.
select pg_temp.act_as('00000000-0000-4000-8000-0000000c0a01');
set local role authenticated;
select results_eq($$ select make from my_vehicle_listings() $$, $$ values ('Toyota') $$, 'the seller sees the car among their own');
select lives_ok($$ select unpublish_vehicle_listing((select id from car where label = 'first')) $$, 'the seller unpublishes it');
select lives_ok($$ select publish_vehicle_listing((select id from car where label = 'first')) $$, 'and publishes it again');
reset role;
select is((select count(*)::int from notifications where user_id = '00000000-0000-4000-8000-0000000c0a01' and type = 'vehicle_published_for_you'), 1,
  'the seller is not notified about their own publishing');
select is((select on_behalf_of_seller_id from audit_logs where action = 'vehicle.unpublish' and target_id = (select id::text from car where label = 'first')),
  null, 'the seller''s own actions are not marked as on behalf');

-- Super Admin switches on-behalf publishing off: the Co-admin is refused.
update platform_settings set value = 'false' where key = 'publishing.on_behalf_enabled';
select pg_temp.act_as('00000000-0000-4000-8000-0000000c0a02');
set local role authenticated;
select lives_ok($$ select unpublish_vehicle_listing((select id from car where label = 'first')) $$, 'the Co-admin may still unpublish');
select throws_ok($$ select publish_vehicle_listing((select id from car where label = 'first')) $$, '55000', 'ON_BEHALF_DISABLED', 'the switch stops on-behalf publishing');
reset role;
update platform_settings set value = 'true' where key = 'publishing.on_behalf_enabled';

-- Edit only: changes, but no new cars and no publishing.
select pg_temp.act_as('00000000-0000-4000-8000-0000000c0a03');
set local role authenticated;
select lives_ok($$ select save_vehicle_listing((select id from car where label = 'first'), 'Toyota', 'Sienna', 2020, 'Toronto', 'Abuja', (select d from today) + 21, 350, '{}', 'accepting_cargo',
  '00000000-0000-4000-8000-0000000c0b01') $$, 'an editor changes the car');
select throws_ok($$ select save_vehicle_listing(null, 'Honda', 'Odyssey', 2019, 'Toronto', 'Lagos', (select d from today) + 20, 100, '{}', 'accepting_cargo',
  '00000000-0000-4000-8000-0000000c0b01') $$, '42501', 'NOT_AUTHORIZED', 'an editor cannot add a car');
select throws_ok($$ select publish_vehicle_listing((select id from car where label = 'first')) $$, '42501', 'NOT_AUTHORIZED', 'or publish one');
reset role;
select is((select destination_city from vehicle_listings where id = (select id from car where label = 'first')), 'Abuja', 'the edit is saved');

-- No on-behalf permission, or shop staff: nothing.
select pg_temp.act_as('00000000-0000-4000-8000-0000000c0a04');
set local role authenticated;
select is_empty($$ select 1 from shop_vehicle_listings('00000000-0000-4000-8000-0000000c0b01') $$, 'other Co-admins see no cars');
select throws_ok($$ select save_vehicle_listing(null, 'Honda', 'Odyssey', 2019, 'Toronto', 'Lagos', (select d from today) + 20, 100, '{}', 'accepting_cargo',
  '00000000-0000-4000-8000-0000000c0b01') $$, '42501', 'NOT_AUTHORIZED', 'or add one');
select throws_ok($$ select delete_vehicle_listing((select id from car where label = 'first')) $$, '42501', null, 'or delete one');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000c0a07');
set local role authenticated;
select is_empty($$ select 1 from shop_vehicle_listings('00000000-0000-4000-8000-0000000c0b01') $$, 'shop staff do not see the cars');
select throws_ok($$ select save_vehicle_listing(null, 'Honda', 'Odyssey', 2019, 'Toronto', 'Lagos', (select d from today) + 20, 100, '{}', 'accepting_cargo',
  '00000000-0000-4000-8000-0000000c0b01') $$, '42501', 'NOT_AUTHORIZED', 'or add one');
select throws_ok($$ select authorize_vehicle_image((select id from car where label = 'first')) $$, '42501', null, 'or add photos');
reset role;

-- Only verified, open shops (Q-04, Q-05).
select pg_temp.act_as('00000000-0000-4000-8000-0000000c0a02');
set local role authenticated;
select throws_ok($$ select save_vehicle_listing(null, 'Honda', 'Odyssey', 2019, 'Toronto', 'Lagos', (select d from today) + 20, 100, '{}', 'accepting_cargo',
  '00000000-0000-4000-8000-0000000c0b02') $$, '42501', 'VERIFICATION_REQUIRED', 'an unverified shop cannot have cars, even from an admin');
reset role;
update sellers set status = 'suspended' where id = '00000000-0000-4000-8000-0000000c0b01';
select pg_temp.act_as('00000000-0000-4000-8000-0000000c0a02');
set local role authenticated;
select throws_ok($$ select save_vehicle_listing(null, 'Honda', 'Odyssey', 2019, 'Toronto', 'Lagos', (select d from today) + 20, 100, '{}', 'accepting_cargo',
  '00000000-0000-4000-8000-0000000c0b01') $$, '42501', 'NOT_AUTHORIZED', 'a suspended shop is closed to admins');
select throws_ok($$ select unpublish_vehicle_listing((select id from car where label = 'first')) $$, '42501', null, 'including its cars');
select is_empty($$ select 1 from shop_vehicle_listings('00000000-0000-4000-8000-0000000c0b01') $$, 'and its list');
reset role;
update sellers set status = 'active' where id = '00000000-0000-4000-8000-0000000c0b01';

-- Super Admin has every permission.
insert into user_roles (user_id, role_key) values ('00000000-0000-4000-8000-0000000c0a05', 'super_admin');
select pg_temp.act_as('00000000-0000-4000-8000-0000000c0a05');
set local role authenticated;
select lives_ok($$ insert into car select save_vehicle_listing(null, 'Honda', 'Odyssey', 2019, 'Toronto', 'Lagos', (select d from today) + 20, 100, '{}', 'accepting_cargo',
  '00000000-0000-4000-8000-0000000c0b01'), 'super' $$, 'Super Admin adds a car for the shop');
select lives_ok($$ select delete_vehicle_listing((select id from car where label = 'super')) $$, 'and deletes it');
reset role;
select is((select on_behalf_of_seller_id from audit_logs where action = 'vehicle.delete' and target_id = (select id::text from car where label = 'super')),
  '00000000-0000-4000-8000-0000000c0b01'::uuid, 'Super Admin''s actions are audited for the shop');

select * from finish();
rollback;
