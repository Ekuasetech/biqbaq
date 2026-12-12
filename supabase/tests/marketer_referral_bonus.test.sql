-- Marketer referral bonus (Q-82): points when a referred shop becomes verified, once per shop,
-- within Super Admin's monthly cap, spendable at once on groceries from a separate wallet.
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

update platform_settings set value = 'true' where key = 'rewards.enabled';
update platform_settings set value = '6000' where key = 'rewards.max_points';
update platform_settings set value = '100' where key = 'rewards.points_per_cad';
update platform_settings set value = '0' where key = 'rewards.max_buyers';
update platform_settings set value = 'false' where key = 'rewards.marketer_bonus_enabled';
update platform_settings set value = '500' where key = 'rewards.marketer_bonus_points';
update platform_settings set value = '0' where key = 'rewards.marketer_bonus_monthly_cap';
delete from marketer_bonuses;

insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-4000-8000-0000000f1001', 'mb-marketer@example.com', now()),
  ('00000000-0000-4000-8000-0000000f1002', 'mb-owner1@example.com', now()),
  ('00000000-0000-4000-8000-0000000f1003', 'mb-owner2@example.com', now()),
  ('00000000-0000-4000-8000-0000000f1004', 'mb-owner3@example.com', now()),
  ('00000000-0000-4000-8000-0000000f1005', 'mb-grocer@example.com', now()),
  ('00000000-0000-4000-8000-0000000f1006', 'mb-unreferred@example.com', now());
insert into user_roles (user_id, role_key) values ('00000000-0000-4000-8000-0000000f1001', 'marketer');
insert into user_roles (user_id, role_key) select id, 'seller' from auth.users where email like 'mb-owner%' or email in ('mb-grocer@example.com', 'mb-unreferred@example.com');
insert into referral_attributions (referred_user_id, referrer_user_id, owner_type, code)
  select id, '00000000-0000-4000-8000-0000000f1001', 'marketer', 'MBCODE' from auth.users where email like 'mb-owner%';
insert into sellers (id, owner_user_id, slug, name, city, verification_status, category) values
  ('00000000-0000-4000-8000-0000000f2001', '00000000-0000-4000-8000-0000000f1002', 'mb-shop-1', 'MB One', 'Toronto', 'pending', 'fashion'),
  ('00000000-0000-4000-8000-0000000f2002', '00000000-0000-4000-8000-0000000f1003', 'mb-shop-2', 'MB Two', 'Toronto', 'pending', 'home'),
  ('00000000-0000-4000-8000-0000000f2003', '00000000-0000-4000-8000-0000000f1004', 'mb-shop-3', 'MB Three', 'Toronto', 'pending', 'beauty'),
  ('00000000-0000-4000-8000-0000000f2004', '00000000-0000-4000-8000-0000000f1005', 'mb-grocer', 'MB Grocer', 'Toronto', 'manually_verified', 'food'),
  ('00000000-0000-4000-8000-0000000f2005', '00000000-0000-4000-8000-0000000f1006', 'mb-unref', 'MB Unreferred', 'Toronto', 'pending', 'food');

-- Off by default: verifying a referred shop gives nothing.
update sellers set verification_status = 'manually_verified' where id = '00000000-0000-4000-8000-0000000f2001';
select is((select count(*)::int from marketer_bonuses), 0, 'with the bonus off, nothing is given');

-- On, with a cap of 1 a month.
update platform_settings set value = 'true' where key = 'rewards.marketer_bonus_enabled';
update sellers set verification_status = 'pending' where id = '00000000-0000-4000-8000-0000000f2002';
update sellers set verification_status = 'provider_verified' where id = '00000000-0000-4000-8000-0000000f2002';
select is((select count(*)::int from marketer_bonuses), 0, 'with no monthly cap set, nothing is given');
update platform_settings set value = '1' where key = 'rewards.marketer_bonus_monthly_cap';
update sellers set verification_status = 'manually_verified' where id = '00000000-0000-4000-8000-0000000f2003';
select results_eq($$ select marketer_id, points from marketer_bonuses where seller_id = '00000000-0000-4000-8000-0000000f2003' $$,
  $$ values ('00000000-0000-4000-8000-0000000f1001'::uuid, 500) $$, 'a referred shop becoming verified gives the marketer 500 points');
select is((select sum(points)::int from reward_ledger where user_id = '00000000-0000-4000-8000-0000000f1001' and wallet = 'bonus'), 500, 'in their bonus wallet');
select is((select count(*)::int from notifications where user_id = '00000000-0000-4000-8000-0000000f1001' and type = 'marketer_bonus_given'), 1, 'and they are told');
select is((select count(*)::int from audit_logs where action = 'rewards.marketer_bonus'), 1, 'it is audited');

-- Once per shop: losing and regaining verification gives nothing more.
update sellers set verification_status = 'suspended' where id = '00000000-0000-4000-8000-0000000f2003';
update sellers set verification_status = 'manually_verified' where id = '00000000-0000-4000-8000-0000000f2003';
select is((select count(*)::int from marketer_bonuses where seller_id = '00000000-0000-4000-8000-0000000f2003'), 1, 'a shop gives its marketer one bonus, ever');

-- The cap: a second shop this month gives nothing.
update platform_settings set value = '1' where key = 'rewards.marketer_bonus_monthly_cap';
update sellers set verification_status = 'pending' where id = '00000000-0000-4000-8000-0000000f2001';
update sellers set verification_status = 'manually_verified' where id = '00000000-0000-4000-8000-0000000f2001';
select is((select count(*)::int from marketer_bonuses where marketer_id = '00000000-0000-4000-8000-0000000f1001'), 1, 'the monthly cap holds');

-- A shop nobody referred gives nothing.
update sellers set verification_status = 'manually_verified' where id = '00000000-0000-4000-8000-0000000f2005';
select is((select count(*)::int from marketer_bonuses where seller_id = '00000000-0000-4000-8000-0000000f2005'), 0, 'an unreferred shop gives no bonus');

-- The marketer spends bonus points at once, though they are not one of the first buyers.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f1001');
set local role authenticated;
select is(my_rewards() ->> 'bonus_balance', '500', 'the marketer sees 500 bonus points');
select is((my_rewards() ->> 'member')::boolean, false, 'though they have no welcome place');
select throws_ok($$ select spend_reward_points('00000000-0000-4000-8000-0000000f2004', 100) $$, '42501', 'NOT_A_MEMBER', 'their buyer wallet is closed to them');
select throws_ok($$ select spend_reward_points('00000000-0000-4000-8000-0000000f2004', 600, 'bonus') $$, '55000', 'OVER_MONTHLY_LIMIT', 'not more than they have');
select throws_ok($$ select spend_reward_points('00000000-0000-4000-8000-0000000f2001', 100, 'bonus') $$, '23514', 'SHOP_NOT_GROCERY', 'bonus points are for groceries too');
select lives_ok($$ select spend_reward_points('00000000-0000-4000-8000-0000000f2004', 300, 'bonus') $$, 'they spend 300 bonus points at a grocer');
select is(my_rewards() ->> 'bonus_spend_left', '200', 'with 200 left');
select is((select wallet from my_reward_spends() limit 1), 'bonus', 'shown as bonus points');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000f1005');
set local role authenticated;
select lives_ok($$ select decide_reward_spend((select id from shop_reward_spends('00000000-0000-4000-8000-0000000f2004') limit 1), true) $$, 'the grocer confirms');
reset role;
select is((select sum(points)::int from reward_ledger where user_id = '00000000-0000-4000-8000-0000000f1001' and wallet = 'bonus'), 200, 'the bonus wallet drops to 200');
select is((select used_up_at from reward_members where user_id = '00000000-0000-4000-8000-0000000f1001'), null, 'bonus spending never marks a buyer used up');

-- What the marketer sees on Referrals.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f1001');
set local role authenticated;
select results_eq($$ select shop_name, points, total_points from my_marketer_bonuses() $$, $$ values ('MB Three'::text, 500, 500::bigint) $$, 'the marketer sees the shop that earned it');
select throws_ok($$ select * from marketer_bonuses $$, '42501', null, 'the bonuses table stays closed');
reset role;

-- Super Admin's limits on the settings.
select ok(not private.setting_value_is_valid('rewards.marketer_bonus_points', '0'), 'a bonus of 0 points is refused');
select ok(private.setting_value_is_valid('rewards.marketer_bonus_monthly_cap', '0'), 'a cap of 0 (none given) is allowed');

select * from finish();
rollback;
