-- Portfolios (Q-87): private until published; contact details only when the member turns them
-- on; limits checked; Super Admin can hide one; the switch, a suspension or unpublishing takes
-- it off the public view at once.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

create function pg_temp.act_as(p_user uuid)
returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

update platform_settings set value = 'false' where key = 'portfolio.enabled';
insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-4000-8000-0000000f9001', 'pf-super@example.com', now()),
  ('00000000-0000-4000-8000-0000000f9002', 'pf-student@example.com', now()),
  ('00000000-0000-4000-8000-0000000f9003', 'pf-other@example.com', now());
select private.bootstrap_super_admin('pf-super@example.com');
update profiles set display_name = 'Ada Student' where id = '00000000-0000-4000-8000-0000000f9002';

select is((select value::text from platform_settings where key = 'portfolio.enabled'), 'false', 'portfolios start off');

-- Off: nothing can be saved.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9002');
set local role authenticated;
select throws_ok($$ select save_portfolio('{"headline": "Student"}') $$, '55000', 'PORTFOLIO_OFF', 'with the switch off, a portfolio cannot be saved');
select is(my_portfolio() ->> 'enabled', 'false', 'and the editor is told so');
reset role;

-- On: the member saves a portfolio, which stays private.
update platform_settings set value = 'true' where key = 'portfolio.enabled';
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9002');
set local role authenticated;
select is(save_portfolio(jsonb_build_object(
  'headline', 'Computer science student', 'about', 'I build web apps.', 'school', 'University of Toronto',
  'program', 'BSc Computer Science', 'city', 'Toronto', 'province', 'ON', 'phone', '+1 416 555 0100',
  'links', jsonb_build_array(jsonb_build_object('url', 'https://github.com/ada', 'label', 'GitHub')),
  'education', jsonb_build_array(jsonb_build_object('school', 'University of Toronto', 'program', 'BSc', 'start', '2024', 'end', '2028')),
  'experience', jsonb_build_array(jsonb_build_object('title', 'Intern', 'organisation', 'Shop', 'details', 'Helped.')),
  'projects', jsonb_build_array(jsonb_build_object('name', 'Biqbaq clone', 'url', 'https://example.com')),
  'certificates', jsonb_build_array(jsonb_build_object('name', 'AWS Cloud Practitioner', 'issuer', 'AWS', 'year', '2025')),
  'skills', jsonb_build_array('TypeScript', ' SQL ', ''))), 'ada-student', 'the first save makes the portfolio, with an address from the name');
select is(my_portfolio() -> 'portfolio' -> 'skills', '["TypeScript", "SQL"]'::jsonb, 'skills are tidied');
select is((my_portfolio() -> 'portfolio' ->> 'published')::boolean, false, 'it starts unpublished');
reset role;
set local role anon;
select is((select count(*)::int from public_portfolios where slug = 'ada-student'), 0, 'nobody sees it before it is published');
reset role;

-- Limits.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9002');
set local role authenticated;
select throws_ok($$ select save_portfolio('{"headline": "x", "links": [{"url": "http://example.com", "label": "Old"}]}') $$, '23514', null, 'links must be https');
select throws_ok($$ select save_portfolio('{"headline": "x", "projects": [{"name": "A", "secret": "b"}]}') $$, '23514', null, 'entries take only their own fields');
select throws_ok($$ select save_portfolio('{"headline": "x", "education": [{"program": "No school"}]}') $$, '23514', null, 'an entry needs its first field');
select throws_ok($$ select save_portfolio(jsonb_build_object('headline', 'x', 'skills', (select jsonb_agg('s' || g) from generate_series(1, 41) g))) $$, '23514', null, 'at most 40 skills');
select throws_ok($$ select save_portfolio('{"headline": "x", "show_phone": true}') $$, '23514', null, 'a phone cannot be shown without one');
select throws_ok($$ select save_portfolio('{"headline": "x", "province": "XX"}') $$, '23514', null, 'only Canadian provinces and territories');
select throws_ok($$ select * from portfolios $$, '42501', null, 'the table itself stays closed');
reset role;

-- Publishing needs a headline; then visitors see it, without contact details.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9002');
set local role authenticated;
select lives_ok($$ select save_portfolio('{"headline": "  "}') $$, 'saving an empty headline is allowed');
select throws_ok($$ select set_portfolio_published(true) $$, '23514', 'HEADLINE_REQUIRED', 'but publishing needs one');
select lives_ok($$ select save_portfolio('{"headline": "Computer science student", "phone": "+1 416 555 0100", "skills": ["SQL"]}') $$, 'the headline is added');
select lives_ok($$ select set_portfolio_published(true) $$, 'and the portfolio is published');
reset role;
set local role anon;
select results_eq($$ select name, headline, email, phone from public_portfolios where slug = 'ada-student' $$,
  $$ values ('Ada Student'::text, 'Computer science student'::text, null::text, null::text) $$, 'visitors see it, with no email or phone');
reset role;

-- Contact details only when turned on.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9002');
set local role authenticated;
select lives_ok($$ select save_portfolio('{"headline": "Computer science student", "phone": "+1 416 555 0100", "show_email": true, "show_phone": true}') $$, 'the member shows their email and phone');
reset role;
set local role anon;
select results_eq($$ select email, phone from public_portfolios where slug = 'ada-student' $$,
  $$ values ('pf-student@example.com'::text, '+1 416 555 0100'::text) $$, 'which visitors then see');
reset role;

-- Someone else cannot change it.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9003');
set local role authenticated;
select is(my_portfolio() -> 'portfolio', 'null'::jsonb, 'another member sees only their own (none)');
select throws_ok($$ select set_portfolio_published(false) $$, 'P0002', 'PORTFOLIO_NOT_FOUND', 'and cannot unpublish someone else''s');
select throws_ok($$ select admin_set_portfolio_hidden('00000000-0000-4000-8000-0000000f9002', true, 'x') $$, '42501', null, 'or hide it');
select throws_ok($$ select * from admin_list_portfolios() $$, '42501', null, 'or list portfolios');
reset role;
set local role anon;
select throws_ok($$ select save_portfolio('{}') $$, '42501', null, 'visitors cannot save one');
reset role;

-- Super Admin lists and hides it, with a reason; it leaves the public view at once.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9001');
set local role authenticated;
select is((select count(*)::int from admin_list_portfolios('Ada')), 1, 'Super Admin finds the portfolio');
select is((select count(*)::int from admin_list_public_links('Ada', 'portfolio') where working), 1, 'and its link on Public links, working');
select throws_ok($$ select admin_set_portfolio_hidden('00000000-0000-4000-8000-0000000f9002', true, ' ') $$, '23514', 'REASON_REQUIRED', 'hiding needs a reason');
select lives_ok($$ select admin_set_portfolio_hidden('00000000-0000-4000-8000-0000000f9002', true, 'Fake details') $$, 'Super Admin hides it');
reset role;
select is((select count(*)::int from audit_logs where action = 'portfolio.hide'), 1, 'hiding is audited');
set local role anon;
select is((select count(*)::int from public_portfolios where slug = 'ada-student'), 0, 'a hidden portfolio is not public');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9002');
set local role authenticated;
select is(my_portfolio() -> 'portfolio' ->> 'hidden_reason', 'Fake details', 'the member sees why it was hidden');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9001');
set local role authenticated;
select lives_ok($$ select admin_set_portfolio_hidden('00000000-0000-4000-8000-0000000f9002', false) $$, 'and shows it again');
reset role;
set local role anon;
select is((select count(*)::int from public_portfolios where slug = 'ada-student'), 1, 'so it is public again');
reset role;

-- A suspended account, the switch off, or unpublishing: gone at once.
update profiles set status = 'suspended' where id = '00000000-0000-4000-8000-0000000f9002';
set local role anon;
select is((select count(*)::int from public_portfolios where slug = 'ada-student'), 0, 'a suspended account''s portfolio is not public');
reset role;
update profiles set status = 'active' where id = '00000000-0000-4000-8000-0000000f9002';
update platform_settings set value = 'false' where key = 'portfolio.enabled';
set local role anon;
select is((select count(*)::int from public_portfolios where slug = 'ada-student'), 0, 'nor while portfolios are switched off');
reset role;
update platform_settings set value = 'true' where key = 'portfolio.enabled';
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9002');
set local role authenticated;
select lives_ok($$ select set_portfolio_published(false) $$, 'the member unpublishes');
reset role;
set local role anon;
select is((select count(*)::int from public_portfolios where slug = 'ada-student'), 0, 'and it is gone');
reset role;

-- Resumes (step 3): private until the member makes it public; only the server records files.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9002');
set local role authenticated;
select lives_ok($$ select prepare_portfolio_resume() $$, 'a member with a portfolio may upload a resume');
select throws_ok($$ select set_portfolio_resume_public(true) $$, 'P0002', 'RESUME_NOT_FOUND', 'there is no resume to make public yet');
select throws_ok($$ select record_portfolio_resume('00000000-0000-4000-8000-0000000f9002', 'x') $$, '42501', null, 'members cannot record a file themselves');
select throws_ok($$ select public_portfolio_resume('ada-student') $$, '42501', null, 'nor look up where resumes are stored');
select set_portfolio_published(true);
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9003');
set local role authenticated;
select throws_ok($$ select prepare_portfolio_resume() $$, 'P0002', 'PORTFOLIO_NOT_FOUND', 'a member without a portfolio cannot upload one');
reset role;
set local role anon;
select throws_ok($$ select forget_portfolio_resume('00000000-0000-4000-8000-0000000f9002') $$, '42501', null, 'visitors cannot run the server''s functions');
reset role;

insert into storage.objects (bucket_id, name) values
  ('portfolio-resumes', '00000000-0000-4000-8000-0000000f9002/11111111-1111-4111-8111-111111111111.pdf'),
  ('portfolio-resumes', '00000000-0000-4000-8000-0000000f9002/22222222-2222-4222-8222-222222222222.pdf'),
  ('portfolio-resumes', '00000000-0000-4000-8000-0000000f9003/33333333-3333-4333-8333-333333333333.pdf');
select throws_ok($$ select record_portfolio_resume('00000000-0000-4000-8000-0000000f9002', '00000000-0000-4000-8000-0000000f9003/33333333-3333-4333-8333-333333333333.pdf') $$,
  'P0002', 'RESUME_NOT_FOUND', 'the server cannot record someone else''s file as a member''s resume');
select throws_ok($$ select record_portfolio_resume('00000000-0000-4000-8000-0000000f9002', '00000000-0000-4000-8000-0000000f9002/missing.pdf') $$,
  'P0002', 'RESUME_NOT_FOUND', 'nor a file that was never uploaded');
select is(record_portfolio_resume('00000000-0000-4000-8000-0000000f9002', '00000000-0000-4000-8000-0000000f9002/11111111-1111-4111-8111-111111111111.pdf'), null, 'the server records the first resume');
set local role anon;
select is((select resume from public_portfolios where slug = 'ada-student'), false, 'a new resume is private');
reset role;
select is(public_portfolio_resume('ada-student'), null, 'and cannot be downloaded');

select pg_temp.act_as('00000000-0000-4000-8000-0000000f9002');
set local role authenticated;
select lives_ok($$ select set_portfolio_resume_public(true) $$, 'the member makes it public');
select is((select count(*)::int from storage.objects where bucket_id = 'portfolio-resumes'), 0, 'members never read the stored files directly');
reset role;
set local role anon;
select is((select resume from public_portfolios where slug = 'ada-student'), true, 'visitors see that a resume exists');
select is((select count(*)::int from information_schema.columns where table_name = 'public_portfolios' and column_name like 'resume_path'), 0, 'but never where it is stored');
reset role;
select is(public_portfolio_resume('ada-student'), '00000000-0000-4000-8000-0000000f9002/11111111-1111-4111-8111-111111111111.pdf', 'so the server can give out a download link');

update portfolios set hidden_at = now(), hidden_reason = 'Test' where user_id = '00000000-0000-4000-8000-0000000f9002';
select is(public_portfolio_resume('ada-student'), null, 'hiding the portfolio stops downloads at once');
update portfolios set hidden_at = null, hidden_reason = null where user_id = '00000000-0000-4000-8000-0000000f9002';

select is(record_portfolio_resume('00000000-0000-4000-8000-0000000f9002', '00000000-0000-4000-8000-0000000f9002/22222222-2222-4222-8222-222222222222.pdf'),
  '00000000-0000-4000-8000-0000000f9002/11111111-1111-4111-8111-111111111111.pdf', 'a new file replaces the old, whose name goes back to the server to delete');
select is(public_portfolio_resume('ada-student'), null, 'and starts private again');

select pg_temp.act_as('00000000-0000-4000-8000-0000000f9002');
set local role authenticated;
select throws_ok($$ select delete_my_portfolio() $$, '55000', 'RESUME_FIRST', 'a portfolio with a resume is deleted through the server, file first');
select lives_ok($$ select set_portfolio_resume_public(false) $$, 'making it private always works');
reset role;
select is(forget_portfolio_resume('00000000-0000-4000-8000-0000000f9002'), '00000000-0000-4000-8000-0000000f9002/22222222-2222-4222-8222-222222222222.pdf', 'removing the resume returns its file to delete');
select is((select resume_path from portfolios where user_id = '00000000-0000-4000-8000-0000000f9002'), null, 'and forgets it');

-- The member deletes it.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f9002');
set local role authenticated;
select lives_ok($$ select delete_my_portfolio() $$, 'the member deletes their portfolio');
select is(my_portfolio() -> 'portfolio', 'null'::jsonb, 'and it is gone');
select is((my_dashboard() -> 'access' ->> 'portfolio_enabled')::boolean, true, 'the dashboard knows portfolios are on');
reset role;

select * from finish();
rollback;
