-- A first sign-in opens Apply for a role, once per account (Q-75).
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

create function pg_temp.act_as(p_user uuid)
returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

insert into auth.users (id, email) values ('00000000-0000-4000-8000-0000000f5001', 'fs-new@example.com');
select is((select first_signed_in_at from profiles where id = '00000000-0000-4000-8000-0000000f5001'), null, 'a new account has not signed in yet');

select pg_temp.act_as('00000000-0000-4000-8000-0000000f5001');
set local role authenticated;
select is(claim_first_sign_in(), true, 'the first sign-in is the first');
select is(claim_first_sign_in(), false, 'and only once');
select throws_ok($$ update profiles set first_signed_in_at = null where id = '00000000-0000-4000-8000-0000000f5001' $$, '42501', null, 'people cannot reset it themselves');
reset role;
select isnt((select first_signed_in_at from profiles where id = '00000000-0000-4000-8000-0000000f5001'), null, 'the time is recorded');

set local role anon;
select throws_ok($$ select claim_first_sign_in() $$, '42501', null, 'visitors cannot call it');
reset role;

select * from finish();
rollback;
