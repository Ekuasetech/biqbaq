-- Phone check before claiming or spending reward points (Q-84): one phone, one account; only the
-- server records a verified phone; claims and spends wait for it while it is required.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

create function pg_temp.act_as(p_user uuid)
returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

update platform_settings set value = 'true' where key = 'rewards.enabled';
update platform_settings set value = '100' where key = 'rewards.max_buyers';
update platform_settings set value = 'false' where key = 'rewards.phone_required';
update platform_settings set value = '5' where key = 'phone.max_codes_per_hour';
delete from reward_ledger;
delete from reward_members;

insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-4000-8000-0000000f3001', 'ph-buyer@example.com', now()),
  ('00000000-0000-4000-8000-0000000f3002', 'ph-twin@example.com', now()),
  ('00000000-0000-4000-8000-0000000f3003', 'ph-grocer@example.com', now());
insert into user_roles (user_id, role_key) values ('00000000-0000-4000-8000-0000000f3003', 'seller');
insert into sellers (id, owner_user_id, slug, name, city, verification_status, category) values
  ('00000000-0000-4000-8000-0000000f4001', '00000000-0000-4000-8000-0000000f3003', 'ph-grocer', 'PH Grocer', 'Toronto', 'manually_verified', 'food');
update profiles set created_at = now() - interval '3 days' where id = '00000000-0000-4000-8000-0000000f3001';

select is((select value::text from platform_settings where key = 'rewards.phone_required'), 'false', 'the phone check starts off');

-- Off: a member claims without a phone.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f3001');
set local role authenticated;
select lives_ok($$ select claim_reward_points('00000000-0000-4000-8000-0000000f4001', 6000, (now() at time zone 'America/Toronto')::date) $$, 'with the check off, no phone is needed');
reset role;

-- On: claims and spends wait for a verified phone.
update platform_settings set value = 'true' where key = 'rewards.phone_required';
select pg_temp.act_as('00000000-0000-4000-8000-0000000f3001');
set local role authenticated;
select throws_ok($$ select claim_reward_points('00000000-0000-4000-8000-0000000f4001', 6000, (now() at time zone 'America/Toronto')::date) $$, '55000', 'PHONE_REQUIRED', 'with the check on, claiming needs a verified phone');
select throws_ok($$ select spend_reward_points('00000000-0000-4000-8000-0000000f4001', 100) $$, '55000', 'PHONE_REQUIRED', 'and so does spending');
select is((my_rewards() ->> 'phone_required')::boolean, true, 'the buyer is told a phone is needed');
select is((my_rewards() ->> 'phone_verified')::boolean, false, 'and that theirs is not verified');
-- Nobody signed in can record a phone themselves.
select throws_ok($$ select record_verified_phone('00000000-0000-4000-8000-0000000f3001', 'h1', '1234') $$, '42501', null, 'a buyer cannot mark their own phone verified');
select throws_ok($$ update profiles set phone_verified_at = now() where id = '00000000-0000-4000-8000-0000000f3001' $$, '42501', null, 'or set it on their profile');
reset role;

-- The server records it.
set local role service_role;
select lives_ok($$ select prepare_phone_code('00000000-0000-4000-8000-0000000f3001', 'hash-a') $$, 'the server may send a code');
select lives_ok($$ select record_verified_phone('00000000-0000-4000-8000-0000000f3001', 'hash-a', '1234') $$, 'and records the verified phone');
select throws_ok($$ select prepare_phone_code('00000000-0000-4000-8000-0000000f3002', 'hash-a') $$, '55000', 'PHONE_IN_USE', 'the same phone cannot be sent a code for another account');
select throws_ok($$ select record_verified_phone('00000000-0000-4000-8000-0000000f3002', 'hash-a', '1234') $$, '55000', 'PHONE_IN_USE', 'or verify another account');
reset role;
select is((select count(*)::int from audit_logs where action = 'phone.verify'), 1, 'verifying is audited');

select pg_temp.act_as('00000000-0000-4000-8000-0000000f3001');
set local role authenticated;
select is(my_rewards() ->> 'phone_last4', '1234', 'the buyer sees the last 4 digits');
select lives_ok($$ select claim_reward_points('00000000-0000-4000-8000-0000000f4001', 6000, (now() at time zone 'America/Toronto')::date) $$, 'and claims once verified');
reset role;

-- At most 5 code requests an hour per person.
set local role service_role;
select lives_ok($$ select prepare_phone_code('00000000-0000-4000-8000-0000000f3002', 'hash-b') $$, 'request 1');
select lives_ok($$ select prepare_phone_code('00000000-0000-4000-8000-0000000f3002', 'hash-b') $$, 'request 2');
select lives_ok($$ select prepare_phone_code('00000000-0000-4000-8000-0000000f3002', 'hash-b') $$, 'request 3');
select lives_ok($$ select prepare_phone_code('00000000-0000-4000-8000-0000000f3002', 'hash-b') $$, 'request 4');
select lives_ok($$ select prepare_phone_code('00000000-0000-4000-8000-0000000f3002', 'hash-b') $$, 'request 5');
select throws_ok($$ select prepare_phone_code('00000000-0000-4000-8000-0000000f3002', 'hash-b') $$, 'P0001', 'RATE_LIMITED', 'a sixth in the hour is refused');
reset role;

set local role anon;
select throws_ok($$ select prepare_phone_code('00000000-0000-4000-8000-0000000f3001', 'x') $$, '42501', null, 'visitors cannot ask for codes directly');
reset role;

select * from finish();
rollback;
