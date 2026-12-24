-- The AI blog writer (Q-92): Super Admin only, the worker only through the service role, one
-- weekly run, the daily limit, drafts held back by checks, and the email sent once.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

create function pg_temp.act_as(p_user uuid)
returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

insert into auth.users (id, email) values
  ('00000000-0000-4000-8000-0000000a1001', 'ai-super@example.com'),
  ('00000000-0000-4000-8000-0000000a1002', 'ai-coadmin@example.com');
select private.bootstrap_super_admin('ai-super@example.com');
insert into user_roles (user_id, role_key) values ('00000000-0000-4000-8000-0000000a1002', 'co_admin');
insert into user_role_permissions (user_role_id, permission_key)
  select id, 'blog.manage' from user_roles where user_id = '00000000-0000-4000-8000-0000000a1002' and role_key = 'co_admin';

-- A known starting point: email on, an address and two confirmed subscribers, no runs or topics.
update platform_settings set value = 'true' where key = 'email.notifications_enabled';
update platform_settings set value = '100' where key = 'bulk_email.max_recipients_per_day';
insert into email_lists (owner_type, enabled) values ('platform', true) on conflict do nothing;
update email_lists set mailing_address = '12 King St W, Toronto ON M5H 1A1' where owner_type = 'platform';
delete from email_campaigns where list_id = (select id from email_lists where owner_type = 'platform');
delete from list_subscribers where list_id = (select id from email_lists where owner_type = 'platform');
insert into list_subscribers (list_id, email, status, source, consent_basis, confirmed_at)
  select l.id, v.email, 'confirmed', 'self', 'express', now() - interval '1 day'
  from email_lists l, (values ('ai-1@example.com'), ('ai-2@example.com')) v (email) where l.owner_type = 'platform';
delete from blog_ai_usage;
delete from blog_ai_runs;
delete from blog_topics;
insert into blog_categories (slug, name_en, name_fr) values ('ai-guides', 'AI Guides', 'Guides IA') on conflict (slug) do nothing;

create temp table result (name text, value jsonb);
grant select, insert, delete on result to authenticated, service_role;
create temp view ai_jobs as
  select payload -> 'data' ->> 'post' as post, payload ->> 'to' as email from background_jobs where payload ->> 'template' = 'blog_post';
grant select on ai_jobs to service_role, authenticated;
create temp view admin_notices as
  select type from notifications where user_id = '00000000-0000-4000-8000-0000000a1001' and type = 'blog_ai_attention';
grant select on admin_notices to service_role, authenticated;

-- ---------------------------------------------------------------------------
-- Super Admin only
-- ---------------------------------------------------------------------------
select pg_temp.act_as('00000000-0000-4000-8000-0000000a1002');
set local role authenticated;
select throws_ok($$ select admin_blog_ai_overview() $$, '42501', null, 'a blog Co-admin cannot see the AI writer');
select throws_ok($$ select admin_save_blog_topic(null, 'Winter tires', '', '{}', null, 0) $$, '42501', null, 'or add topics');
select throws_ok($$ select admin_request_blog_ai_run() $$, '42501', null, 'or start a run');
select throws_ok($$ select * from blog_topics $$, '42501', null, 'and cannot read the tables directly');
select throws_ok($$ select admin_set_blog_ai_enabled(true) $$, '42501', null, 'nor turn the writer on');
select throws_ok($$ select admin_add_blog_topics(array['Some topic'], null, 0) $$, '42501', null, 'nor add topics in bulk');
select throws_ok($$ select claim_blog_ai_run() $$, '42501', null, 'nor use the worker''s functions');
reset role;
set local role anon;
select throws_ok($$ select admin_blog_ai_overview() $$, '42501', null, 'nor can a visitor');
reset role;

select pg_temp.act_as('00000000-0000-4000-8000-0000000a1001');
set local role authenticated;
select throws_ok($$ select claim_blog_ai_run() $$, '42501', null, 'Super Admin does not run the worker''s functions either');
select is((admin_blog_ai_overview() -> 'settings' ->> 'enabled'), 'false', 'the weekly article starts off');
select is((admin_blog_ai_overview() -> 'settings' ->> 'mode'), 'auto', 'publishing by itself is the default');
select throws_ok($$ select admin_save_blog_ai_settings(false, 'auto', 1, 9, 'Mars/Olympus', '@cf/openai/gpt-oss-120b', 5000, 'Biqbaq', 'ai-guides', true) $$,
  '23514', 'TIME_ZONE_INVALID', 'an unknown time zone is refused');
select throws_ok($$ select admin_save_blog_ai_settings(false, 'auto', 1, 9, 'America/Toronto', '@cf/openai/gpt-oss-120b', 20000, 'Biqbaq', 'ai-guides', true) $$,
  '23514', 'DETAILS_INVALID', 'a limit above the free allowance is refused');
select throws_ok($$ select admin_save_blog_ai_settings(false, 'auto', 1, 9, 'America/Toronto', '@cf/paid/model', 5000, 'Biqbaq', 'ai-guides', true) $$,
  '23514', 'DETAILS_INVALID', 'only the listed free models');
select lives_ok($$ select admin_save_blog_ai_settings(false, 'auto', 1, 9, 'America/Toronto', '@cf/openai/gpt-oss-120b', 5000, 'Biqbaq Team', 'ai-guides', true) $$,
  'Super Admin saves the settings');
select throws_ok($$ select admin_set_blog_ai_enabled(null) $$, '23514', 'DETAILS_INVALID', 'the switch needs on or off');
select lives_ok($$ select admin_set_blog_ai_enabled(true) $$, 'Super Admin turns the writer on with the switch');
select is((admin_blog_ai_overview() -> 'settings' ->> 'enabled'), 'true', 'the writer is on');
select is((admin_blog_ai_overview() -> 'settings' ->> 'author_name'), 'Biqbaq Team', 'the switch leaves the other settings alone');
select lives_ok($$ select admin_set_blog_ai_enabled(true) $$, 'turning it on twice is harmless');
select lives_ok($$ select admin_set_blog_ai_enabled(false) $$, 'and turns it off again');
select is((admin_blog_ai_overview() -> 'settings' ->> 'enabled'), 'false', 'the writer is off');
select throws_ok($$ select admin_request_blog_ai_run() $$, '55000', 'NO_TOPIC', 'a run needs a topic');
select lives_ok($$ insert into result select 'low', to_jsonb(admin_save_blog_topic(null, 'Low priority topic', '', '{}', null, 1)) $$, 'adds a topic');
select lives_ok($$ insert into result select 'high', to_jsonb(admin_save_blog_topic(null, 'Shipping a car to Lagos', 'For first-time senders', array['cargo', ' Cargo ', ''], null, 50)) $$, 'adds a more urgent topic');
reset role;
select is((select keywords from blog_topics where topic = 'Shipping a car to Lagos'), array['cargo', 'Cargo'], 'blank keywords are dropped');
select ok(exists (select 1 from audit_logs where action = 'blog_ai.settings' and actor_id = '00000000-0000-4000-8000-0000000a1001'), 'the settings change is audited');
select is((select string_agg(action || '=' || n, ',' order by action) from (select action, count(*) n from audit_logs where action like 'blog_ai.turned%' group by action) a),
  'blog_ai.turned_off=1,blog_ai.turned_on=1', 'each switch is audited once, the repeated one not at all');

-- Many topics at once
select pg_temp.act_as('00000000-0000-4000-8000-0000000a1001');
set local role authenticated;
select throws_ok($$ select admin_add_blog_topics(array['', '  '], null, 0) $$, '23514', 'DETAILS_INVALID', 'a paste needs at least one topic');
select throws_ok($$ select admin_add_blog_topics(array['Fine topic', 'ab'], null, 0) $$, '23514', 'DETAILS_INVALID', 'every topic needs 3 to 200 characters');
select throws_ok($$ select admin_add_blog_topics(array(select 'Topic ' || g from generate_series(1, 101) g), null, 0) $$, '23514', 'DETAILS_INVALID', 'at most 100 at once');
select throws_ok($$ select admin_add_blog_topics(array['Fine topic'], 'no-such-category', 0) $$, '23514', 'CATEGORY_NOT_FOUND', 'the category must exist');
select throws_ok($$ select admin_add_blog_topics(array['Fine topic'], null, 101) $$, '23514', 'DETAILS_INVALID', 'priority stays 0 to 100');
select is(admin_add_blog_topics(array[' Bulk one ', '', 'Bulk two', 'bulk ONE', 'Shipping a car to Lagos', 'Bulk three'], 'ai-guides', 7),
  '{"added": 3, "skipped": 2}'::jsonb, 'adds each new topic once, skipping repeats and topics already waiting');
reset role;
select is((select string_agg(topic, ',' order by created_at) from blog_topics where topic like 'Bulk %'), 'Bulk one,Bulk two,Bulk three', 'kept in the order pasted, trimmed');
select ok((select bool_and(priority = 7 and category_id = (select id from blog_categories where slug = 'ai-guides') and status = 'queued'
  and created_by = '00000000-0000-4000-8000-0000000a1001') from blog_topics where topic like 'Bulk %'), 'with the chosen category and priority, waiting');
select is((select metadata from audit_logs where action = 'blog_ai.topics_added'), '{"added": 3, "skipped": 2}'::jsonb, 'one audit record for the paste');
delete from blog_topics where topic like 'Bulk %';

-- ---------------------------------------------------------------------------
-- Run now, start to finish, published and emailed once
-- ---------------------------------------------------------------------------
select pg_temp.act_as('00000000-0000-4000-8000-0000000a1001');
set local role authenticated;
select lives_ok($$ insert into result select 'run', to_jsonb(admin_request_blog_ai_run()) $$, 'Run now queues a run');
select throws_ok($$ select admin_request_blog_ai_run() $$, '55000', 'RUN_IN_PROGRESS', 'one at a time');
reset role;

set local role service_role;
insert into result select 'claim', claim_blog_ai_run();
select is((select value -> 'topic' ->> 'topic' from result where name = 'claim'), 'Shipping a car to Lagos', 'the worker gets the highest-priority topic');
select is((select value -> 'category' ->> 'slug' from result where name = 'claim'), 'ai-guides', 'with the default category');
select is((select value -> 'run' ->> 'stage' from result where name = 'claim'), 'text', 'starting with the article');
select is((select status from blog_topics where topic = 'Shipping a car to Lagos'), 'used', 'the topic is marked as used');
select is(claim_blog_ai_run(), null, 'a run being worked on is not handed out twice');
select lives_ok($$ select record_blog_ai_usage((select (value #>> '{}')::uuid from result where name = 'run'), 'text', '@cf/openai/gpt-oss-120b', 463.5, 6000, 4000) $$, 'records what the article used');
select lives_ok($$ insert into result select 'post', to_jsonb(save_blog_ai_article((select (value #>> '{}')::uuid from result where name = 'run'),
  'Shipping a car to Lagos: a first-timer''s guide', 'What to check first.', 'Words of the article.', '{"type": "doc", "content": []}'::jsonb,
  array['cargo', 'Lagos'], 'Shipping a car to Lagos', 'A guide.', '{}')) $$, 'saves the article');
reset role;
select results_eq($$ select status, written_by_ai, author_id is null, author_name from blog_posts where id = (select (value #>> '{}')::uuid from result where name = 'post') $$,
  $$ values ('draft', true, true, 'Biqbaq Team') $$, 'as a draft written by the AI, under Super Admin''s byline');
select is((select stage from blog_ai_runs where id = (select (value #>> '{}')::uuid from result where name = 'run')), 'image', 'next comes the cover');

set local role service_role;
select is(set_blog_ai_cover((select (value #>> '{}')::uuid from result where name = 'run'), 'biqbaq/blog/x/cover', 'https://res.cloudinary.com/demo/image/upload/cover.jpg'), null, 'stores the cover');
select throws_ok($$ select set_blog_ai_cover((select (value #>> '{}')::uuid from result where name = 'run'), 'x', 'https://evil.example.com/x.jpg') $$, '23514', 'COVER_INVALID', 'only Cloudinary covers');
select is(finish_blog_ai_run((select (value #>> '{}')::uuid from result where name = 'run'), '{}'), 'published', 'checks pass, so it is published');
select throws_ok($$ select finish_blog_ai_run((select (value #>> '{}')::uuid from result where name = 'run'), '{}') $$, '55000', 'RUN_NOT_RUNNING', 'a finished run cannot be finished again');
reset role;
select results_eq($$ select status, email_list, emailed_at is not null, email_recipients from blog_posts where id = (select (value #>> '{}')::uuid from result where name = 'post') $$,
  $$ values ('published', true, true, 2) $$, 'live, and emailed to both subscribers');
select is((select count(*)::int from ai_jobs where post = (select value #>> '{}' from result where name = 'post')), 2, 'one email each');
select lives_ok($$ select private.queue_due_blog_emails() $$, 'the worker''s next pass');
select is((select count(*)::int from ai_jobs where post = (select value #>> '{}' from result where name = 'post')), 2, 'sends nothing again');
select is((select count(*)::int from admin_notices), 0, 'Super Admin is not bothered when all went well');
select is((select sum(neurons) from blog_ai_usage), 463.5::numeric, 'today''s use is counted');

-- ---------------------------------------------------------------------------
-- A failed check keeps the draft and tells Super Admin
-- ---------------------------------------------------------------------------
delete from result where name in ('run', 'claim', 'post');
select pg_temp.act_as('00000000-0000-4000-8000-0000000a1001');
set local role authenticated;
insert into result select 'run', to_jsonb(admin_request_blog_ai_run());
reset role;
set local role service_role;
insert into result select 'claim', claim_blog_ai_run();
insert into result select 'post', to_jsonb(save_blog_ai_article((select (value #>> '{}')::uuid from result where name = 'run'),
  'Shipping a car to Lagos: a first-timer''s guide', 'Summary.', 'Short words.', '{"type": "doc", "content": []}'::jsonb, '{}', '', '', array['TOO_SHORT']));
select set_blog_ai_cover((select (value #>> '{}')::uuid from result where name = 'run'), 'biqbaq/blog/y/cover', 'https://res.cloudinary.com/demo/image/upload/y.jpg');
select is(finish_blog_ai_run((select (value #>> '{}')::uuid from result where name = 'run'), '{}'), 'draft', 'a short article is kept as a draft');
reset role;
select is((select issues from blog_ai_runs where id = (select (value #>> '{}')::uuid from result where name = 'run')), array['TOO_SHORT', 'DUPLICATE_TITLE'],
  'with the worker''s reason and the database''s own: the title was just used');
select is((select status from blog_posts where id = (select (value #>> '{}')::uuid from result where name = 'post')), 'draft', 'the post stays a draft');
select is((select count(*)::int from ai_jobs where post = (select value #>> '{}' from result where name = 'post')), 0, 'and nobody is emailed');
select is((select count(*)::int from admin_notices), 1, 'Super Admin is told');

-- ---------------------------------------------------------------------------
-- Failures: retries, the daily allowance, stopping
-- ---------------------------------------------------------------------------
delete from result where name in ('run', 'claim', 'post');
insert into result select 'topic', to_jsonb(id) from blog_topics where topic = 'Shipping a car to Lagos';
select is((select count(*)::int from blog_topics where status = 'queued'), 0, 'both topics have been written');
select pg_temp.act_as('00000000-0000-4000-8000-0000000a1001');
set local role authenticated;
select lives_ok($$ select admin_set_blog_topic_status((select (value #>> '{}')::uuid from result where name = 'topic'), 'queued') $$, 'a used topic can be queued again');
insert into result select 'run', to_jsonb(admin_request_blog_ai_run());
select throws_ok($$ select admin_request_blog_ai_run() $$, '55000', 'RUN_IN_PROGRESS', 'still one at a time');
reset role;
set local role service_role;
insert into result select 'claim', claim_blog_ai_run();
select is(fail_blog_ai_run((select (value #>> '{}')::uuid from result where name = 'run'), 'text', 'DAILY_ALLOWANCE_USED', now() + interval '10 hours', false), 'retry',
  'the free allowance running out waits for tomorrow');
reset role;
select results_eq($$ select status, attempts, error from blog_ai_runs where id = (select (value #>> '{}')::uuid from result where name = 'run') $$,
  $$ values ('queued', 0, 'DAILY_ALLOWANCE_USED') $$, 'without using an attempt');
set local role service_role;
select is(claim_blog_ai_run(), null, 'and is not started before then');
reset role;
update blog_ai_runs set run_at = now() where id = (select (value #>> '{}')::uuid from result where name = 'run');
set local role service_role;
select is(claim_blog_ai_run() -> 'run' ->> 'attempts', '1', 'attempt 1');
select is(fail_blog_ai_run((select (value #>> '{}')::uuid from result where name = 'run'), 'text', 'PROVIDER_BUSY', now()), 'retry', 'a busy provider is retried');
select is(claim_blog_ai_run() -> 'run' ->> 'attempts', '2', 'attempt 2');
select is(fail_blog_ai_run((select (value #>> '{}')::uuid from result where name = 'run'), 'text', 'PROVIDER_BUSY', now()), 'retry', 'and again');
select is(claim_blog_ai_run() -> 'run' ->> 'attempts', '3', 'attempt 3');
select is(fail_blog_ai_run((select (value #>> '{}')::uuid from result where name = 'run'), 'text', 'PROVIDER_BUSY', now()), 'stopped', 'then it stops');
reset role;
select results_eq($$ select status, (stages -> 'text' ->> 'status') from blog_ai_runs where id = (select (value #>> '{}')::uuid from result where name = 'run') $$,
  $$ values ('failed', 'failed') $$, 'as failed, with the stage recorded');
select is((select count(*)::int from admin_notices), 2, 'and Super Admin is told');

select pg_temp.act_as('00000000-0000-4000-8000-0000000a1001');
set local role authenticated;
select lives_ok($$ select admin_retry_blog_ai_run((select (value #>> '{}')::uuid from result where name = 'run')) $$, 'Super Admin tries it again');
reset role;
select results_eq($$ select status, attempts, error from blog_ai_runs where id = (select (value #>> '{}')::uuid from result where name = 'run') $$,
  $$ values ('queued', 0, null::text) $$, 'with fresh attempts');
set local role service_role;
select is(claim_blog_ai_run() -> 'topic' ->> 'topic', 'Shipping a car to Lagos', 'the same topic, not a new one');
select is(fail_blog_ai_run((select (value #>> '{}')::uuid from result where name = 'run'), 'text', 'NOT_CONFIGURED', null), 'stopped', 'missing keys stop at once');
reset role;

-- Three Run nows a day.
select pg_temp.act_as('00000000-0000-4000-8000-0000000a1001');
set local role authenticated;
select throws_ok($$ select admin_request_blog_ai_run() $$, '55000', 'TOO_MANY_RUNS', 'no fourth Run now today');
select is((admin_blog_ai_overview() ->> 'manual_left_today')::int, 0, 'the screen says none are left');
select is(jsonb_array_length(admin_blog_ai_overview() -> 'runs'), 3, 'and lists the runs');
reset role;

-- ---------------------------------------------------------------------------
-- The weekly run: once, on its day and after its hour; review mode keeps the draft
-- ---------------------------------------------------------------------------
delete from result where name in ('run', 'claim', 'post');
select pg_temp.act_as('00000000-0000-4000-8000-0000000a1001');
set local role authenticated;
select lives_ok($$ select admin_save_blog_topic(null, 'Winter tires for new arrivals', '', '{}', 'ai-guides', 0) $$, 'a fresh topic for the week');
select lives_ok($$ select admin_save_blog_ai_settings(true, 'review', (extract(isodow from now() at time zone 'America/Toronto'))::int,
  0, 'America/Toronto', '@cf/openai/gpt-oss-120b', 5000, 'Biqbaq', 'ai-guides', true) $$, 'switched on for today, in review mode');
reset role;
set local role service_role;
insert into result select 'claim', claim_blog_ai_run();
reset role;
select is((select kind from blog_ai_runs where id = (select (value -> 'run' ->> 'id')::uuid from result where name = 'claim')), 'weekly', 'the week''s run starts');
select is((select week_key from blog_ai_runs where kind = 'weekly'), to_char(now() at time zone 'America/Toronto', 'IYYY-"W"IW'), 'keyed to this week');
set local role service_role;
select save_blog_ai_article((select (value -> 'run' ->> 'id')::uuid from result where name = 'claim'),
  'A new weekly title', 'Summary.', 'Words.', '{"type": "doc", "content": []}'::jsonb, '{}', '', '', '{}');
select set_blog_ai_cover((select (value -> 'run' ->> 'id')::uuid from result where name = 'claim'), 'biqbaq/blog/z/cover', 'https://res.cloudinary.com/demo/image/upload/z.jpg');
select is(finish_blog_ai_run((select (value -> 'run' ->> 'id')::uuid from result where name = 'claim'), '{}'), 'draft', 'review mode always keeps the draft');
select is(claim_blog_ai_run(), null, 'and no second run starts this week');
reset role;
select is((select count(*)::int from blog_ai_runs where kind = 'weekly'), 1, 'one weekly run');
select is((select count(*)::int from blog_posts where title = 'A new weekly title' and status = 'draft'), 1, 'its post waits as a draft');

-- A day that is not the chosen one starts nothing.
delete from blog_ai_runs where kind = 'weekly';
update blog_ai_settings set weekday = (extract(isodow from now() at time zone 'America/Toronto'))::int % 7 + 1;
set local role service_role;
select is(claim_blog_ai_run(), null, 'nothing on another day');
reset role;
select is((select count(*)::int from blog_ai_runs where kind = 'weekly'), 0, 'and no run is made');

select * from finish();
rollback;
