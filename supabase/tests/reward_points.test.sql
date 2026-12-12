-- Buyer reward points, stage 1 (PRD §13A, Q-78): welcome points for the first N new buyers,
-- once, on confirming their email; Super Admin's settings; and what each person can read.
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

-- Starts from the shipped settings, whatever the local copy has (all undone at the end).
update platform_settings set value = 'false' where key = 'rewards.enabled';
update platform_settings set value = '100' where key = 'rewards.max_buyers';
update platform_settings set value = '3000' where key = 'rewards.welcome_points';
update platform_settings set value = '6000' where key = 'rewards.max_points';
update platform_settings set value = '100' where key = 'rewards.points_per_cad';
delete from reward_ledger;
delete from reward_members;

insert into auth.users (id, email, email_confirmed_at) values ('00000000-0000-4000-8000-0000000e9001', 'rp-super@example.com', now());
select private.bootstrap_super_admin('rp-super@example.com');


update platform_settings set value = 'true' where key = 'rewards.enabled';
update platform_settings set value = '0' where key = 'rewards.max_buyers';
insert into auth.users (id, email, email_confirmed_at) values ('00000000-0000-4000-8000-0000000e9002', 'rp-zero@example.com', now());
select is((select count(*)::int from reward_members where user_id = '00000000-0000-4000-8000-0000000e9002'), 0, 'with no places, nobody gets welcome points');

-- Super Admin sets two places through the audited setting function.
select pg_temp.act_as('00000000-0000-4000-8000-0000000e9001');
set local role authenticated;
select lives_ok($$ select update_platform_setting('rewards.max_buyers', '2', 'Launch') $$, 'Super Admin sets the number of buyers');
select throws_ok($$ select update_platform_setting('rewards.points_per_cad', '0', 'x') $$, '23514', null, 'points per dollar cannot be zero');
select throws_ok($$ select update_platform_setting('rewards.welcome_points', '-5', 'x') $$, '23514', null, 'or welcome points negative');
reset role;

-- An unconfirmed sign-up takes no place; confirming does.
insert into auth.users (id, email) values ('00000000-0000-4000-8000-0000000e9003', 'rp-a@example.com');
select is((select count(*)::int from reward_members where user_id = '00000000-0000-4000-8000-0000000e9003'), 0, 'an unconfirmed account gets nothing yet');
update auth.users set email_confirmed_at = now() where id = '00000000-0000-4000-8000-0000000e9003';
select results_eq($$ select place, welcome_points from reward_members where user_id = '00000000-0000-4000-8000-0000000e9003' $$,
  $$ values (1, 3000) $$, 'confirming gives the first place and 3,000 welcome points');
select is((select sum(points)::int from reward_ledger where user_id = '00000000-0000-4000-8000-0000000e9003'), 3000, 'recorded in the ledger');
select is((select count(*)::int from audit_logs where action = 'rewards.welcome' and target_id = '00000000-0000-4000-8000-0000000e9003'), 1, 'and audited');

-- Confirming again changes nothing.
update auth.users set email_confirmed_at = null where id = '00000000-0000-4000-8000-0000000e9003';
update auth.users set email_confirmed_at = now() where id = '00000000-0000-4000-8000-0000000e9003';
select is((select sum(points)::int from reward_ledger where user_id = '00000000-0000-4000-8000-0000000e9003'), 3000, 'welcome points are given once');

-- A Google account arrives confirmed; then the places run out.
insert into auth.users (id, email, email_confirmed_at) values ('00000000-0000-4000-8000-0000000e9004', 'rp-b@example.com', now());
select is((select place from reward_members where user_id = '00000000-0000-4000-8000-0000000e9004'), 2, 'an account made confirmed takes the second place');
insert into auth.users (id, email, email_confirmed_at) values ('00000000-0000-4000-8000-0000000e9005', 'rp-c@example.com', now());
select is((select count(*)::int from reward_members where user_id = '00000000-0000-4000-8000-0000000e9005'), 0, 'the third buyer gets nothing: only the first 2');

-- Welcome points never exceed the maximum balance.
update platform_settings set value = '5' where key = 'rewards.max_buyers';
update platform_settings set value = '1000' where key = 'rewards.max_points';
insert into auth.users (id, email, email_confirmed_at) values ('00000000-0000-4000-8000-0000000e9006', 'rp-d@example.com', now());
select is((select welcome_points from reward_members where user_id = '00000000-0000-4000-8000-0000000e9006'), 1000, 'welcome points are capped at the maximum balance');
update platform_settings set value = '6000' where key = 'rewards.max_points';

-- A member's account is deleted: the next buyer still gets a place (numbered after the highest).
delete from auth.users where id = '00000000-0000-4000-8000-0000000e9004';
insert into auth.users (id, email, email_confirmed_at) values ('00000000-0000-4000-8000-0000000e9008', 'rp-f@example.com', now());
select isnt((select place from reward_members where user_id = '00000000-0000-4000-8000-0000000e9008'), null, 'after a member leaves, the next buyer still gets a place');

-- Switched off: no new welcome points, and the front page offer is withdrawn.
update platform_settings set value = 'false' where key = 'rewards.enabled';
insert into auth.users (id, email, email_confirmed_at) values ('00000000-0000-4000-8000-0000000e9007', 'rp-e@example.com', now());
select is((select count(*)::int from reward_members where user_id = '00000000-0000-4000-8000-0000000e9007'), 0, 'switched off, no welcome points are given');

-- What a buyer sees.
select pg_temp.act_as('00000000-0000-4000-8000-0000000e9003');
set local role authenticated;
select is(my_rewards() ->> 'balance', '3000', 'the buyer sees their balance');
select is((my_rewards() ->> 'welcome_locked')::boolean, true, 'with the welcome points locked');
select is(my_rewards() ->> 'to_unlock', '3000', 'until they earn 3,000 more');
select is((my_rewards() ->> 'enabled')::boolean, false, 'and that the programme is paused');
select throws_ok($$ select * from reward_ledger $$, '42501', null, 'the ledger itself stays closed');
select throws_ok($$ select * from reward_members $$, '42501', null, 'and so do the places');
select throws_ok($$ select admin_rewards_summary() $$, '42501', null, 'only Super Admin sees the summary');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000e9005');
set local role authenticated;
select is((my_rewards() ->> 'member')::boolean, false, 'a buyer without a place has no points');
reset role;

-- The front page offer: public, with no counts.
update platform_settings set value = 'true' where key = 'rewards.enabled';
set local role anon;
select is((select places_left from public_rewards_offer), true, 'visitors learn whether places are left');
select ok(not exists (select 1 from information_schema.columns where table_name = 'public_rewards_offer' and column_name in ('members', 'taken')), 'but not how many buyers have points');
reset role;
update platform_settings set value = '3' where key = 'rewards.max_buyers';
set local role anon;
select is((select places_left from public_rewards_offer), false, 'with every place taken, the offer is withdrawn');
reset role;

select pg_temp.act_as('00000000-0000-4000-8000-0000000e9001');
set local role authenticated;
select is(admin_rewards_summary() ->> 'members', '3', 'Super Admin sees how many places are taken');
reset role;

select * from finish();
rollback;
