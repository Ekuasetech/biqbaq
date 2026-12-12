-- Buyer reward points, stage 4 (PRD §13A, Q-81): Super Admin pays shops for points used, then
-- marks the uses settled; both sides see them as settled.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

-- The phone check (Q-84) is tested on its own; here it is off.
update platform_settings set value = 'false' where key = 'rewards.phone_required';

create function pg_temp.act_as(p_user uuid)
returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

update platform_settings set value = 'false' where key = 'rewards.enabled';
delete from reward_ledger;
delete from reward_spends;
delete from reward_settlements;

insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-4000-8000-0000000ee001', 'st-super@example.com', now()),
  ('00000000-0000-4000-8000-0000000ee002', 'st-buyer@example.com', now()),
  ('00000000-0000-4000-8000-0000000ee003', 'st-grocer@example.com', now()),
  ('00000000-0000-4000-8000-0000000ee004', 'st-grocer2@example.com', now());
select private.bootstrap_super_admin('st-super@example.com');
insert into user_roles (user_id, role_key) values
  ('00000000-0000-4000-8000-0000000ee003', 'seller'), ('00000000-0000-4000-8000-0000000ee004', 'seller');
insert into sellers (id, owner_user_id, slug, name, city, verification_status, category) values
  ('00000000-0000-4000-8000-0000000ef001', '00000000-0000-4000-8000-0000000ee003', 'st-grocer', 'Grocer One', 'Toronto', 'manually_verified', 'food'),
  ('00000000-0000-4000-8000-0000000ef002', '00000000-0000-4000-8000-0000000ee004', 'st-grocer-2', 'Grocer Two', 'Toronto', 'manually_verified', 'food');
-- Three confirmed uses at shop one, one waiting, and one confirmed use at shop two.
insert into reward_spends (id, buyer_id, seller_id, points, value_minor, status, decided_at) values
  ('00000000-0000-4000-8000-0000000ef101', '00000000-0000-4000-8000-0000000ee002', '00000000-0000-4000-8000-0000000ef001', 2000, 2000, 'confirmed', now() - interval '3 days'),
  ('00000000-0000-4000-8000-0000000ef102', '00000000-0000-4000-8000-0000000ee002', '00000000-0000-4000-8000-0000000ef001', 1000, 1000, 'confirmed', now() - interval '2 days'),
  ('00000000-0000-4000-8000-0000000ef103', '00000000-0000-4000-8000-0000000ee002', '00000000-0000-4000-8000-0000000ef001', 500, 500, 'confirmed', now() - interval '1 day'),
  ('00000000-0000-4000-8000-0000000ef104', '00000000-0000-4000-8000-0000000ee002', '00000000-0000-4000-8000-0000000ef001', 300, 300, 'pending', null),
  ('00000000-0000-4000-8000-0000000ef105', '00000000-0000-4000-8000-0000000ee002', '00000000-0000-4000-8000-0000000ef002', 700, 700, 'confirmed', now() - interval '1 day');

-- Only Super Admin sees or settles.
select pg_temp.act_as('00000000-0000-4000-8000-0000000ee003');
set local role authenticated;
select throws_ok($$ select * from admin_reward_payouts() $$, '42501', null, 'a shop cannot see what Biqbaq owes everyone');
select throws_ok($$ select admin_settle_reward_uses('00000000-0000-4000-8000-0000000ef001', array['00000000-0000-4000-8000-0000000ef101'::uuid]) $$, '42501', null, 'or mark itself paid');
select throws_ok($$ select * from reward_settlements $$, '42501', null, 'the settlements table stays closed');
reset role;

select pg_temp.act_as('00000000-0000-4000-8000-0000000ee001');
set local role authenticated;
select results_eq($$ select shop_name, uses, points, total_minor from admin_reward_payouts() $$,
  $$ values ('Grocer One'::text, 3::bigint, 3500::bigint, 3500::bigint), ('Grocer Two'::text, 1::bigint, 700::bigint, 700::bigint) $$,
  'Super Admin sees each shop''s unpaid uses, largest total first, without waiting ones');
select is((select count(*)::int from admin_shop_reward_uses('00000000-0000-4000-8000-0000000ef001')), 3, 'and the uses behind a total');

-- Super Admin pays shop one for the two uses they looked at; a third arrived meanwhile.
select lives_ok($$ select admin_settle_reward_uses('00000000-0000-4000-8000-0000000ef001',
  array['00000000-0000-4000-8000-0000000ef101', '00000000-0000-4000-8000-0000000ef102',
        '00000000-0000-4000-8000-0000000ef104', '00000000-0000-4000-8000-0000000ef105']::uuid[], 'ETR-12345') $$,
  'Super Admin records the payment with its e-Transfer reference');
select results_eq($$ select uses, points, total_minor, reference from admin_reward_settlements() $$,
  $$ values (2, 3000, 3000::bigint, 'ETR-12345'::text) $$,
  'only the shop''s confirmed, unpaid uses were settled: not a waiting one, nor another shop''s');
select results_eq($$ select shop_name, uses, total_minor from admin_reward_payouts() $$,
  $$ values ('Grocer Two'::text, 1::bigint, 700::bigint), ('Grocer One'::text, 1::bigint, 500::bigint) $$,
  'what is still owed');
select throws_ok($$ select admin_settle_reward_uses('00000000-0000-4000-8000-0000000ef001', array['00000000-0000-4000-8000-0000000ef101'::uuid]) $$,
  '55000', 'NOTHING_TO_SETTLE', 'a use cannot be paid twice');
select throws_ok($$ select admin_settle_reward_uses('00000000-0000-4000-8000-0000000ef001', array[]::uuid[]) $$,
  '23514', 'NOTHING_TO_SETTLE', 'nor an empty payment');
reset role;
select is((select count(*)::int from audit_logs where action = 'rewards.settle'), 1, 'the payment is audited');
select is((select count(*)::int from notifications where user_id = '00000000-0000-4000-8000-0000000ee003' and type = 'reward_uses_settled'), 1, 'the shop is told');

-- Both sides see it as settled; nothing is deleted.
select pg_temp.act_as('00000000-0000-4000-8000-0000000ee003');
set local role authenticated;
select is((select count(*)::int from shop_reward_spends('00000000-0000-4000-8000-0000000ef001', 'confirmed') where settled_at is not null), 2, 'the shop sees the two uses as settled');
select is((select count(*)::int from shop_reward_spends('00000000-0000-4000-8000-0000000ef001', 'confirmed') where settled_at is null), 1, 'and one still owed');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000ee002');
set local role authenticated;
select is((select count(*)::int from my_reward_spends() where settled), 2, 'the buyer sees them as settled');
select is((select count(*)::int from my_reward_spends()), 5, 'and every use is kept');
reset role;

select * from finish();
rollback;
