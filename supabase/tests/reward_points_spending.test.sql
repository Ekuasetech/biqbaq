-- Buyer reward points, stage 3 (PRD §13A, Q-80): spending points on groceries, half the maximum
-- a month, confirmed by the shop, never twice.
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

-- The shipped settings, whatever the local copy has (all undone at the end).
update platform_settings set value = 'true' where key = 'rewards.enabled';
update platform_settings set value = '100' where key = 'rewards.max_buyers';
update platform_settings set value = '3000' where key = 'rewards.welcome_points';
update platform_settings set value = '6000' where key = 'rewards.max_points';
update platform_settings set value = '100' where key = 'rewards.points_per_cad';
update platform_settings set value = 'true' where key = 'rewards.repeat_enabled';
delete from reward_ledger;
delete from reward_spends;
delete from reward_claims;
delete from reward_members;

insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-4000-8000-0000000ec002', 'rs-buyer@example.com', now()),
  ('00000000-0000-4000-8000-0000000ec003', 'rs-grocer@example.com', now()),
  ('00000000-0000-4000-8000-0000000ec004', 'rs-fashion@example.com', now()),
  ('00000000-0000-4000-8000-0000000ec005', 'rs-other@example.com', now());
delete from reward_ledger where user_id <> '00000000-0000-4000-8000-0000000ec002';
delete from reward_members where user_id <> '00000000-0000-4000-8000-0000000ec002';
insert into user_roles (user_id, role_key) values
  ('00000000-0000-4000-8000-0000000ec003', 'seller'), ('00000000-0000-4000-8000-0000000ec004', 'seller');
insert into sellers (id, owner_user_id, slug, name, city, verification_status, category) values
  ('00000000-0000-4000-8000-0000000ed001', '00000000-0000-4000-8000-0000000ec003', 'rs-grocer', 'Grocer', 'Toronto', 'manually_verified', 'food'),
  ('00000000-0000-4000-8000-0000000ed002', '00000000-0000-4000-8000-0000000ec004', 'rs-fashion', 'Fashion', 'Toronto', 'manually_verified', 'fashion');
create temp table sp (name text primary key, id uuid);
grant select, insert on sp to authenticated;

-- Locked: welcome points cannot be spent before the buyer has earned the rest.
select pg_temp.act_as('00000000-0000-4000-8000-0000000ec002');
set local role authenticated;
select throws_ok($$ select spend_reward_points('00000000-0000-4000-8000-0000000ed001', 100) $$, '55000', 'POINTS_LOCKED', 'locked welcome points cannot be spent');
select is(my_rewards() ->> 'spend_left', '0', 'nothing can be spent yet');
reset role;

-- Earned 3,000 (counted): unlocked, balance 6,000.
insert into reward_ledger (user_id, kind, points, available_at) values ('00000000-0000-4000-8000-0000000ec002', 'earn', 3000, now() - interval '1 day');
select pg_temp.act_as('00000000-0000-4000-8000-0000000ec002');
set local role authenticated;
select is((my_rewards() ->> 'welcome_locked')::boolean, false, 'after earning 3,000 the welcome points unlock');
select is(my_rewards() ->> 'spend_left', '3000', 'half the maximum can be spent this month');
select throws_ok($$ select spend_reward_points('00000000-0000-4000-8000-0000000ed002', 100) $$, '23514', 'SHOP_NOT_GROCERY', 'points are spent on groceries only');
select throws_ok($$ select spend_reward_points('00000000-0000-4000-8000-0000000ed001', 3001) $$, '55000', 'OVER_MONTHLY_LIMIT', 'not more than half in a month');
select throws_ok($$ select spend_reward_points('00000000-0000-4000-8000-0000000ed001', 0) $$, '23514', 'POINTS_INVALID', 'not zero points');
insert into sp select 'a', spend_reward_points('00000000-0000-4000-8000-0000000ed001', 2000);
select is(my_rewards() ->> 'reserved', '2000', 'the points are set aside at once');
select is(my_rewards() ->> 'spend_left', '1000', 'so only 1,000 more can be asked for this month');
select throws_ok($$ select spend_reward_points('00000000-0000-4000-8000-0000000ed001', 1500) $$, '55000', 'OVER_MONTHLY_LIMIT', 'the set-aside points cannot be spent twice');
insert into sp select 'b', spend_reward_points('00000000-0000-4000-8000-0000000ed001', 1000);
select lives_ok($$ select cancel_reward_spend((select id from sp where name = 'b')) $$, 'the buyer cancels a waiting request');
select is(my_rewards() ->> 'spend_left', '1000', 'and those points are free again');
select throws_ok($$ select * from reward_spends $$, '42501', null, 'the spends table stays closed');
select throws_ok($$ select decide_reward_spend((select id from sp where name = 'a'), true) $$, '42501', null, 'the buyer cannot confirm their own spend');
reset role;
select is((select value_minor from reward_spends where id = (select id from sp where name = 'a')), 2000::bigint, '2,000 points are worth CA$20.00');
select is((select count(*)::int from notifications where user_id = '00000000-0000-4000-8000-0000000ec003' and type = 'reward_spend_requested'), 2, 'the shop is told about each request');

-- Another shop or person cannot answer it.
select pg_temp.act_as('00000000-0000-4000-8000-0000000ec004');
set local role authenticated;
select throws_ok($$ select decide_reward_spend((select id from sp where name = 'a'), true) $$, '42501', null, 'another shop cannot confirm it');
reset role;

-- The shop confirms: the points leave the balance, and the shop sees what Biqbaq owes it.
select pg_temp.act_as('00000000-0000-4000-8000-0000000ec003');
set local role authenticated;
select is((select count(*)::int from shop_reward_spends('00000000-0000-4000-8000-0000000ed001')), 1, 'the shop sees the waiting request');
select lives_ok($$ select decide_reward_spend((select id from sp where name = 'a'), true) $$, 'the shop confirms it gave CA$20 off');
select throws_ok($$ select decide_reward_spend((select id from sp where name = 'a'), true) $$, '55000', 'SPEND_NOT_PENDING', 'and cannot confirm it twice');
select results_eq($$ select status, value_minor, settled_at from shop_reward_spends('00000000-0000-4000-8000-0000000ed001', 'confirmed') $$,
  $$ values ('confirmed'::text, 2000::bigint, null::timestamptz) $$, 'it shows as used, CA$20, not yet settled');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000ec002');
set local role authenticated;
select is(my_rewards() ->> 'balance', '4000', 'the balance drops to 4,000');
select is(my_rewards() ->> 'spend_left', '1000', 'with 1,000 left to spend this month');
select results_eq($$ select status, points, settled from my_reward_spends() where id = (select id from sp where name = 'a') $$,
  $$ values ('confirmed'::text, 2000, false) $$, 'the buyer sees it, not yet settled');
insert into sp select 'c', spend_reward_points('00000000-0000-4000-8000-0000000ed001', 1000);
reset role;
select is((select count(*)::int from audit_logs where action = 'rewards.spend_confirm'), 1, 'confirming is audited');

-- Declining frees the points and tells the buyer why.
select pg_temp.act_as('00000000-0000-4000-8000-0000000ec003');
set local role authenticated;
select throws_ok($$ select decide_reward_spend((select id from sp where name = 'c'), false, ' ') $$, '23514', 'REASON_REQUIRED', 'declining needs a reason');
select lives_ok($$ select decide_reward_spend((select id from sp where name = 'c'), false, 'Not at our till') $$, 'the shop declines');
reset role;
select is((select count(*)::int from notifications where user_id = '00000000-0000-4000-8000-0000000ec002' and type = 'reward_spend_declined'), 1, 'the buyer is told');

-- Next month: the rest can be spent, and spending to 0 is recorded for Repeat points.
update reward_spends set created_at = created_at - interval '40 days' where buyer_id = '00000000-0000-4000-8000-0000000ec002';
select pg_temp.act_as('00000000-0000-4000-8000-0000000ec002');
set local role authenticated;
select is(my_rewards() ->> 'spend_left', '3000', 'a new month allows half the maximum again');
insert into sp select 'd', spend_reward_points('00000000-0000-4000-8000-0000000ed001', 3000);
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000ec003');
set local role authenticated;
select lives_ok($$ select decide_reward_spend((select id from sp where name = 'd'), true) $$, 'the shop confirms');
reset role;
update reward_spends set created_at = created_at - interval '40 days' where id = (select id from sp where name = 'd');
select pg_temp.act_as('00000000-0000-4000-8000-0000000ec002');
set local role authenticated;
insert into sp select 'e', spend_reward_points('00000000-0000-4000-8000-0000000ed001', 1000);
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000ec003');
set local role authenticated;
select lives_ok($$ select decide_reward_spend((select id from sp where name = 'e'), true) $$, 'the last 1,000 are used');
reset role;
select is((select sum(points)::int from reward_ledger where user_id = '00000000-0000-4000-8000-0000000ec002'), 0, 'the balance is 0');
select isnt((select used_up_at from reward_members where user_id = '00000000-0000-4000-8000-0000000ec002'), null, 'which is recorded, for Repeat points');

-- Someone without points, and the programme switched off.
select pg_temp.act_as('00000000-0000-4000-8000-0000000ec005');
set local role authenticated;
select throws_ok($$ select spend_reward_points('00000000-0000-4000-8000-0000000ed001', 100) $$, '42501', 'NOT_A_MEMBER', 'a buyer without welcome points cannot spend');
reset role;
update platform_settings set value = 'false' where key = 'rewards.enabled';
select pg_temp.act_as('00000000-0000-4000-8000-0000000ec002');
set local role authenticated;
select throws_ok($$ select spend_reward_points('00000000-0000-4000-8000-0000000ed001', 100) $$, '55000', 'REWARDS_OFF', 'nobody spends while the programme is off');
reset role;

select * from finish();
rollback;
