-- Super Admin's list of developer links (Q-88): shops and Blog Writers, with whether each works.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

create function pg_temp.act_as(p_user uuid)
returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-4000-8000-0000000f7001', 'pl-super@example.com', now()),
  ('00000000-0000-4000-8000-0000000f7002', 'pl-seller@example.com', now()),
  ('00000000-0000-4000-8000-0000000f7003', 'pl-writer@example.com', now()),
  ('00000000-0000-4000-8000-0000000f7004', 'pl-buyer@example.com', now());
select private.bootstrap_super_admin('pl-super@example.com');
update profiles set display_name = 'Zebra Writer' where id = '00000000-0000-4000-8000-0000000f7003';
insert into user_roles (user_id, role_key) values
  ('00000000-0000-4000-8000-0000000f7002', 'seller'),
  ('00000000-0000-4000-8000-0000000f7003', 'blog_writer');
insert into sellers (id, owner_user_id, slug, name, city, verification_status, category) values
  ('00000000-0000-4000-8000-0000000f8001', '00000000-0000-4000-8000-0000000f7002', 'pl-zebra-shop', 'Zebra Shop PL', 'Toronto', 'manually_verified', 'food');

select set_config('pl.writer_slug', (select slug from blog_writers where user_id = '00000000-0000-4000-8000-0000000f7003'), true);
select pg_temp.act_as('00000000-0000-4000-8000-0000000f7001');
set local role authenticated;
select results_eq($$ select kind, slug, owner_email, working from admin_list_public_links('zebra') $$,
  $$ values ('shop'::text, 'pl-zebra-shop'::text, 'pl-seller@example.com'::text, true),
            ('writer'::text, current_setting('pl.writer_slug'), 'pl-writer@example.com'::text, true) $$,
  'Super Admin sees the shop''s and the writer''s links, with their owners');
select is((select count(*)::int from admin_list_public_links('pl-buyer')), 0, 'members without a link are not listed');
select is((select count(*)::int from admin_list_public_links('zebra', 'writer')), 1, 'the list can show writers only');
select is((select total from admin_list_public_links('zebra', 'shop') limit 1), 1::bigint, 'or shops only, with the total');
select throws_ok($$ select * from admin_list_public_links(null, 'buyer') $$, '22023', 'INVALID_KIND', 'an unknown kind is refused');
-- Shops also have a cargo car link, working while the shop is active and verified (Q-90).
select results_eq($$ select kind, cars_working from admin_list_public_links('zebra') $$,
  $$ values ('shop'::text, true), ('writer'::text, null::boolean) $$, 'a verified shop''s car link works; writers have none');
reset role;
update sellers set verification_status = 'unverified' where id = '00000000-0000-4000-8000-0000000f8001';
select pg_temp.act_as('00000000-0000-4000-8000-0000000f7001');
set local role authenticated;
select results_eq($$ select working, cars_working from admin_list_public_links('zebra', 'shop') $$,
  $$ values (true, false) $$, 'an unverified shop''s car link does not work, though its products link does');
reset role;
update sellers set verification_status = 'manually_verified' where id = '00000000-0000-4000-8000-0000000f8001';

-- A suspended shop or writer is listed, marked as not working.
update sellers set status = 'suspended' where id = '00000000-0000-4000-8000-0000000f8001';
update user_roles set status = 'suspended' where user_id = '00000000-0000-4000-8000-0000000f7003' and role_key = 'blog_writer';
select pg_temp.act_as('00000000-0000-4000-8000-0000000f7001');
set local role authenticated;
select is((select count(*)::int from admin_list_public_links('zebra') where working), 0, 'suspended links show as not working');
select is((select count(*)::int from admin_list_public_links('zebra') where cars_working), 0, 'a suspended shop''s car link does not work either');
select is((select count(*)::int from admin_list_public_links('zebra')), 2, 'but are still listed');
reset role;

-- Nobody else.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f7004');
set local role authenticated;
select throws_ok($$ select * from admin_list_public_links() $$, '42501', null, 'a member cannot list the links');
reset role;
set local role anon;
select throws_ok($$ select * from admin_list_public_links() $$, '42501', null, 'nor can a visitor');
reset role;

select * from finish();
rollback;
