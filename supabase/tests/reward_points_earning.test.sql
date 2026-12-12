-- Buyer reward points, stage 2 (PRD §13A, Q-79): buyers claim, verified shops confirm, and the
-- database decides what each sale earns.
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
update platform_settings set value = '50' where key = 'rewards.min_sale_cad';
update platform_settings set value = '100' where key = 'rewards.points_per_sale';
update platform_settings set value = 'true' where key = 'rewards.repeat_enabled';
delete from reward_ledger;
delete from reward_claims;
delete from reward_members;

insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-4000-8000-0000000ea001', 're-super@example.com', now()),
  ('00000000-0000-4000-8000-0000000ea002', 're-buyer@example.com', now()),
  ('00000000-0000-4000-8000-0000000ea003', 're-shop1@example.com', now()),
  ('00000000-0000-4000-8000-0000000ea004', 're-shop2@example.com', now()),
  ('00000000-0000-4000-8000-0000000ea005', 're-shop3@example.com', now()),
  ('00000000-0000-4000-8000-0000000ea006', 're-shop4@example.com', now()),
  ('00000000-0000-4000-8000-0000000ea007', 're-unverified@example.com', now()),
  ('00000000-0000-4000-8000-0000000ea008', 're-outsider@example.com', now());
select private.bootstrap_super_admin('re-super@example.com');
-- The buyer joined two days ago, so their sales are not flagged as a quick first purchase.
update profiles set created_at = now() - interval '2 days' where id = '00000000-0000-4000-8000-0000000ea002';
delete from reward_ledger where user_id <> '00000000-0000-4000-8000-0000000ea002';
delete from reward_members where user_id <> '00000000-0000-4000-8000-0000000ea002';
insert into user_roles (user_id, role_key)
  select id, 'seller' from auth.users where email like 're-shop%' or email = 're-unverified@example.com';
insert into sellers (id, owner_user_id, slug, name, city, verification_status, category) values
  ('00000000-0000-4000-8000-0000000eb001', '00000000-0000-4000-8000-0000000ea003', 're-shop-1', 'Shop One', 'Toronto', 'manually_verified', 'food'),
  ('00000000-0000-4000-8000-0000000eb002', '00000000-0000-4000-8000-0000000ea004', 're-shop-2', 'Shop Two', 'Toronto', 'manually_verified', 'food'),
  ('00000000-0000-4000-8000-0000000eb003', '00000000-0000-4000-8000-0000000ea005', 're-shop-3', 'Shop Three', 'Toronto', 'provider_verified', 'food'),
  ('00000000-0000-4000-8000-0000000eb004', '00000000-0000-4000-8000-0000000ea006', 're-shop-4', 'Shop Four', 'Toronto', 'manually_verified', 'food'),
  ('00000000-0000-4000-8000-0000000eb005', '00000000-0000-4000-8000-0000000ea007', 're-shop-5', 'Shop Unverified', 'Toronto', 'unverified', 'food'),
  ('00000000-0000-4000-8000-0000000eb006', '00000000-0000-4000-8000-0000000ea008', 're-shop-6', 'Fashion Shop', 'Toronto', 'manually_verified', 'fashion');
create temp table c (name text primary key, id uuid);
grant select, insert on c to authenticated;

select is((select welcome_points from reward_members where user_id = '00000000-0000-4000-8000-0000000ea002'), 3000, 'the buyer has their welcome points');

create function pg_temp.claim(p_name text, p_shop uuid, p_amount bigint) returns void language sql as $$
  insert into c select p_name, claim_reward_points(p_shop, p_amount, (now() at time zone 'America/Toronto')::date);
$$;
grant execute on function pg_temp.claim(text, uuid, bigint) to authenticated;
create function pg_temp.confirm(p_shop_owner uuid, p_name text) returns text language plpgsql as $$
declare v text;
begin
  perform pg_temp.act_as(p_shop_owner);
  execute 'set local role authenticated';
  v := decide_reward_claim((select id from c where name = p_name), true);
  execute 'reset role';
  return v;
end;
$$;

-- Claims: checked before they reach the shop.
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea002');
set local role authenticated;
select throws_ok($$ select claim_reward_points('00000000-0000-4000-8000-0000000eb005', 6000, current_date) $$, '23514', 'SHOP_NOT_VERIFIED', 'an unverified shop cannot be claimed from');
select throws_ok($$ select claim_reward_points('00000000-0000-4000-8000-0000000eb006', 6000, current_date) $$, '23514', 'SHOP_NOT_GROCERY', 'points apply to groceries only: a verified fashion shop cannot be claimed from');
select throws_ok($$ select claim_reward_points('00000000-0000-4000-8000-0000000eb001', 4999, current_date) $$, '23514', 'AMOUNT_INVALID', 'a sale under CA$50 does not count');
select throws_ok($$ select claim_reward_points('00000000-0000-4000-8000-0000000eb001', 6000, current_date + 2) $$, '23514', 'DATE_INVALID', 'or a purchase in the future');
select pg_temp.claim('q1', '00000000-0000-4000-8000-0000000eb001', 5000);
select pg_temp.claim('q1again', '00000000-0000-4000-8000-0000000eb001', 6000);
select pg_temp.claim('q2', '00000000-0000-4000-8000-0000000eb002', 7000);
select pg_temp.claim('q3', '00000000-0000-4000-8000-0000000eb003', 8000);
select pg_temp.claim('e1', '00000000-0000-4000-8000-0000000eb004', 9000);
select is((select count(*)::int from my_reward_claims() where status = 'pending'), 5, 'the buyer sees their 5 waiting claims');
select throws_ok($$ select * from reward_claims $$, '42501', null, 'the claims table itself stays closed');
reset role;
select is((select count(*)::int from notifications where user_id = '00000000-0000-4000-8000-0000000ea003' and type = 'reward_claim_received'), 2, 'the shop is told about each claim');

-- Only the shop decides.
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea004');
set local role authenticated;
select throws_ok($$ select decide_reward_claim((select id from c where name = 'q1'), true) $$, '42501', null, 'another shop cannot confirm it');
select throws_ok($$ select * from shop_reward_claims('00000000-0000-4000-8000-0000000eb001') $$, '42501', null, 'or read its claims');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea002');
set local role authenticated;
select throws_ok($$ select decide_reward_claim((select id from c where name = 'q1'), true) $$, '42501', null, 'the buyer cannot confirm their own claim');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea003');
set local role authenticated;
select is((select count(*)::int from shop_reward_claims('00000000-0000-4000-8000-0000000eb001')), 2, 'the shop sees its 2 waiting claims');
select throws_ok($$ select decide_reward_claim((select id from c where name = 'q1again'), false, '') $$, '23514', 'REASON_REQUIRED', 'declining needs a reason');
reset role;

-- The first 3 confirmed sales from 3 different shops qualify, and earn nothing.
select is(pg_temp.confirm('00000000-0000-4000-8000-0000000ea003', 'q1'), 'confirmed', 'shop one confirms');
select is(pg_temp.confirm('00000000-0000-4000-8000-0000000ea003', 'q1again'), 'confirmed', 'and a second sale');
select results_eq($$ select outcome, outcome_reason, points from reward_claims where id = (select id from c where name = 'q1') $$,
  $$ values ('qualifying'::text, null::text, 0) $$, 'the first sale qualifies, with no points');
select results_eq($$ select outcome, outcome_reason from reward_claims where id = (select id from c where name = 'q1again') $$,
  $$ values ('none'::text, 'same_shop'::text) $$, 'a second sale from the same shop does not qualify');
select is(pg_temp.confirm('00000000-0000-4000-8000-0000000ea004', 'q2'), 'confirmed', 'shop two confirms');
select is(pg_temp.confirm('00000000-0000-4000-8000-0000000ea005', 'q3'), 'confirmed', 'shop three confirms');
select is((select count(*)::int from reward_claims where buyer_id = '00000000-0000-4000-8000-0000000ea002' and outcome = 'qualifying'), 3, 'three qualifying sales');
select is((select count(*)::int from reward_ledger where kind = 'earn' and user_id = '00000000-0000-4000-8000-0000000ea002'), 0, 'none of them earned points');

-- The next sale earns 100 points, waiting 7 days.
select is(pg_temp.confirm('00000000-0000-4000-8000-0000000ea006', 'e1'), 'confirmed', 'shop four confirms the fourth sale');
select results_eq($$ select outcome, points from reward_claims where id = (select id from c where name = 'e1') $$,
  $$ values ('earning'::text, 100) $$, 'it earns 100 points');
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea002');
set local role authenticated;
select is(my_rewards() ->> 'balance', '3000', 'the new points are not in the balance yet');
select is(my_rewards() ->> 'waiting', '100', 'they wait 7 days');
select is(my_rewards() ->> 'qualifying_done', '3', 'the buyer has qualified');
reset role;
update reward_ledger set available_at = now() - interval '1 second' where kind = 'earn' and user_id = '00000000-0000-4000-8000-0000000ea002';
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea002');
set local role authenticated;
select is(my_rewards() ->> 'balance', '3100', 'after 7 days they count');
select is(my_rewards() ->> 'to_unlock', '2900', 'and bring the unlock closer');
reset role;
select is((select count(*)::int from notifications where user_id = '00000000-0000-4000-8000-0000000ea002' and type = 'reward_claim_confirmed'), 5, 'the buyer is told each time');
select is((select count(*)::int from audit_logs where action = 'rewards.confirm' and target_id = (select id::text from c where name = 'e1')), 1, 'confirming is audited');

-- One shop: at most 3 point-earning sales to the same buyer a month.
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea002');
set local role authenticated;
select pg_temp.claim('e2', '00000000-0000-4000-8000-0000000eb004', 5000);
select pg_temp.claim('e3', '00000000-0000-4000-8000-0000000eb004', 5000);
select pg_temp.claim('e4', '00000000-0000-4000-8000-0000000eb004', 5000);
reset role;
select pg_temp.confirm('00000000-0000-4000-8000-0000000ea006', 'e2');
select pg_temp.confirm('00000000-0000-4000-8000-0000000ea006', 'e3');
select pg_temp.confirm('00000000-0000-4000-8000-0000000ea006', 'e4');
select results_eq($$ select outcome, outcome_reason, points from reward_claims where id = (select id from c where name = 'e4') $$,
  $$ values ('none'::text, 'seller_limit'::text, 0) $$, 'a fourth earning sale from one shop in a month earns nothing');

-- The maximum balance: points stop at 6,000.
insert into reward_ledger (user_id, kind, points) values ('00000000-0000-4000-8000-0000000ea002', 'earn', 2650);
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea002');
set local role authenticated;
select pg_temp.claim('m1', '00000000-0000-4000-8000-0000000eb001', 5000);
select pg_temp.claim('m2', '00000000-0000-4000-8000-0000000eb002', 5000);
reset role;
select pg_temp.confirm('00000000-0000-4000-8000-0000000ea003', 'm1');
select is((select points from reward_claims where id = (select id from c where name = 'm1')), 50, 'only the room left under 6,000 is given');
select pg_temp.confirm('00000000-0000-4000-8000-0000000ea004', 'm2');
select results_eq($$ select outcome, outcome_reason from reward_claims where id = (select id from c where name = 'm2') $$,
  $$ values ('none'::text, 'max_balance'::text) $$, 'at 6,000, a sale earns nothing');

-- Repeat points off: a buyer whose balance has reached 0 by spending earns no more.
delete from reward_ledger where user_id = '00000000-0000-4000-8000-0000000ea002' and kind = 'earn' and claim_id is null;
update reward_members set used_up_at = now() where user_id = '00000000-0000-4000-8000-0000000ea002';
update platform_settings set value = 'false' where key = 'rewards.repeat_enabled';
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea002');
set local role authenticated;
select pg_temp.claim('r1', '00000000-0000-4000-8000-0000000eb003', 5000);
reset role;
select pg_temp.confirm('00000000-0000-4000-8000-0000000ea005', 'r1');
select results_eq($$ select outcome, outcome_reason from reward_claims where id = (select id from c where name = 'r1') $$,
  $$ values ('none'::text, 'used_up'::text) $$, 'with Repeat points off, a used-up buyer earns nothing');
update platform_settings set value = 'true' where key = 'rewards.repeat_enabled';

-- Declining.
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea002');
set local role authenticated;
select pg_temp.claim('d1', '00000000-0000-4000-8000-0000000eb003', 5000);
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea005');
set local role authenticated;
select is(decide_reward_claim((select id from c where name = 'd1'), false, 'No such sale'), 'declined', 'the shop declines with a reason');
select throws_ok($$ select decide_reward_claim((select id from c where name = 'd1'), true) $$, '55000', 'CLAIM_ALREADY_DECIDED', 'a decided claim cannot be decided again');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea002');
set local role authenticated;
select is((select reason from my_reward_claims() where id = (select id from c where name = 'd1')), 'No such sale', 'the buyer sees why');
reset role;

-- A brand-new buyer: confirmed within 24 hours of signing up, so Super Admin reviews it.
insert into auth.users (id, email, email_confirmed_at) values ('00000000-0000-4000-8000-0000000ea009', 're-new@example.com', now());
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea009');
set local role authenticated;
select pg_temp.claim('f1', '00000000-0000-4000-8000-0000000eb001', 5000);
select pg_temp.claim('f2', '00000000-0000-4000-8000-0000000eb002', 5000);
reset role;
select is(pg_temp.confirm('00000000-0000-4000-8000-0000000ea003', 'f1'), 'flagged', 'a quick first purchase is flagged');
select is(pg_temp.confirm('00000000-0000-4000-8000-0000000ea004', 'f2'), 'flagged', 'and another');
select is((select outcome from reward_claims where id = (select id from c where name = 'f1')), null, 'nothing is counted yet');
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea008');
set local role authenticated;
select throws_ok($$ select * from admin_reward_claims() $$, '42501', null, 'only Super Admin sees flagged claims');
select throws_ok($$ select admin_review_reward_claim((select id from c where name = 'f1'), true) $$, '42501', null, 'or reviews them');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea001');
set local role authenticated;
select is((select count(*)::int from admin_reward_claims()), 2, 'Super Admin sees the 2 flagged claims');
select is(admin_rewards_summary() ->> 'flagged_claims', '2', 'and the count');
select lives_ok($$ select admin_review_reward_claim((select id from c where name = 'f1'), true) $$, 'approves one');
select throws_ok($$ select admin_review_reward_claim((select id from c where name = 'f2'), false, '') $$, '23514', 'REASON_REQUIRED', 'rejecting needs a reason');
select lives_ok($$ select admin_review_reward_claim((select id from c where name = 'f2'), false, 'Looks staged') $$, 'rejects the other');
reset role;
select is((select outcome from reward_claims where id = (select id from c where name = 'f1')), 'qualifying', 'the approved sale counts');
select is((select status from reward_claims where id = (select id from c where name = 'f2')), 'rejected', 'the rejected one does not');
select is((select count(*)::int from notifications where user_id = '00000000-0000-4000-8000-0000000ea009' and type = 'reward_claim_rejected'), 1, 'the buyer is told');

-- Someone without welcome points cannot claim; nor can anyone while the programme is off.
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea008');
set local role authenticated;
select throws_ok($$ select claim_reward_points('00000000-0000-4000-8000-0000000eb001', 6000, current_date) $$, '42501', 'NOT_A_MEMBER', 'a buyer without welcome points cannot claim');
reset role;
update platform_settings set value = 'false' where key = 'rewards.enabled';
select pg_temp.act_as('00000000-0000-4000-8000-0000000ea002');
set local role authenticated;
select throws_ok($$ select claim_reward_points('00000000-0000-4000-8000-0000000eb001', 6000, current_date) $$, '55000', 'REWARDS_OFF', 'nobody claims while the programme is off');
reset role;

select * from finish();
rollback;
