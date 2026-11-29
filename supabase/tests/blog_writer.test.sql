-- Blog Writers (Q-72): they apply, a blog Co-admin or Super Admin decides, and they write only
-- their own drafts, which someone with blog.manage publishes.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

create function pg_temp.act_as(p_user uuid)
returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

insert into auth.users (id, email) values
  ('00000000-0000-4000-8000-0000000b7001', 'bw-super@example.com'),
  ('00000000-0000-4000-8000-0000000b7002', 'bw-blogco@example.com'),
  ('00000000-0000-4000-8000-0000000b7003', 'bw-otherco@example.com'),
  ('00000000-0000-4000-8000-0000000b7004', 'bw-writer@example.com'),
  ('00000000-0000-4000-8000-0000000b7005', 'bw-second@example.com'),
  ('00000000-0000-4000-8000-0000000b7006', 'bw-seller@example.com');
select private.bootstrap_super_admin('bw-super@example.com');
insert into user_roles (user_id, role_key) values
  ('00000000-0000-4000-8000-0000000b7002', 'co_admin'),
  ('00000000-0000-4000-8000-0000000b7003', 'co_admin');
insert into user_role_permissions (user_role_id, permission_key)
  select id, 'blog.manage' from user_roles where user_id = '00000000-0000-4000-8000-0000000b7002' and role_key = 'co_admin';
-- The checks below are the review mode: Super Admin's switch for writers publishing (Q-74) off.
update platform_settings set value = 'false' where key = 'blog.writers_publish_enabled';
create temp table t (name text primary key, id uuid);
grant select, insert, update on t to authenticated;

select is((select is_assignable_by_application from roles where key = 'blog_writer'), true, 'Blog Writer can be applied for');

-- Applying.
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7004');
set local role authenticated;
select throws_ok($$ select submit_role_application('blog_writer', '{}') $$, '23514', 'APPLICATION_DETAILS_INVALID', 'a reason is required');
select throws_ok($$ select submit_role_application('blog_writer', '{"reason": "I write", "sample_link": "javascript:alert(1)"}') $$,
  '23514', 'APPLICATION_DETAILS_INVALID', 'a writing sample must be a web address');
insert into t select 'app', submit_role_application('blog_writer', '{"reason": "I write about business", "sample_link": "https://example.com/my-post"}');
select ok(not my_blog_access(), 'an application gives no blog access');
select throws_ok($$ select save_blog_post(null, 'T', '', '', null, '{}', '', '', '') $$, '42501', null, 'and cannot write');
select throws_ok($$ select approve_role_application((select id from t where name = 'app')) $$, '42501', null, 'an applicant cannot approve themselves');
reset role;

select pg_temp.act_as('00000000-0000-4000-8000-0000000b7005');
set local role authenticated;
insert into t select 'second', submit_role_application('blog_writer', '{"reason": "Me too"}');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7006');
set local role authenticated;
insert into t select 'seller', submit_role_application('marketer', '{"reason": "Not a writer"}');
reset role;

-- A Co-admin without blog.manage decides nothing.
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7003');
set local role authenticated;
select throws_ok($$ select * from admin_list_role_applications() $$, '42501', null, 'a Co-admin without the blog permission cannot list applications');
select throws_ok($$ select approve_role_application((select id from t where name = 'app')) $$, '42501', null, 'or approve a Blog Writer');
select is(my_dashboard() -> 'access' ->> 'applications', null, 'and has no Applications page');
reset role;

-- A blog Co-admin sees and decides Blog Writer applications only, without email addresses.
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7002');
set local role authenticated;
select is((select count(*)::int from admin_list_role_applications('pending')), 2, 'the blog Co-admin sees the two Blog Writer applications');
select is((select count(*)::int from admin_list_role_applications('pending') where role_key <> 'blog_writer'), 0, 'and no other kind');
select is((select count(*)::int from admin_list_role_applications() where applicant_email is not null), 0, 'without applicants'' email addresses');
select is((select count(*)::int from admin_list_role_applications(null, null, 'bw-writer@')), 0, 'and cannot search by email');
select is(my_dashboard() -> 'access' ->> 'applications', 'blog_writer', 'the sidebar offers Blog Writer applications');
select is((my_dashboard() -> 'access' ->> 'pending_blog_applications')::int, 2, 'with the waiting count');
select throws_ok($$ select approve_role_application((select id from t where name = 'seller')) $$, '42501', null, 'cannot approve a Marketer');
select throws_ok($$ select reject_role_application((select id from t where name = 'seller'), 'No') $$, '42501', null, 'or reject one');
select throws_ok($$ select approve_role_application((select id from t where name = 'app'), array['blog.manage']) $$,
  '23514', 'PERMISSIONS_NOT_ALLOWED_FOR_ROLE', 'approving gives no permissions');
select lives_ok($$ select approve_role_application((select id from t where name = 'app')) $$, 'approves the Blog Writer');
select lives_ok($$ select reject_role_application((select id from t where name = 'second'), 'Not this time') $$, 'rejects the other');
reset role;
select is((select status from user_roles where user_id = '00000000-0000-4000-8000-0000000b7004' and role_key = 'blog_writer'), 'active', 'the writer has the role');
select is((select granted_by from user_roles where user_id = '00000000-0000-4000-8000-0000000b7004' and role_key = 'blog_writer'),
  '00000000-0000-4000-8000-0000000b7002'::uuid, 'granted by the Co-admin');
select is((select count(*)::int from audit_logs where action = 'role_application.approve' and actor_id = '00000000-0000-4000-8000-0000000b7002'), 1, 'and audited');
select is((select count(*)::int from audit_logs where action = 'role_application.reject' and actor_id = '00000000-0000-4000-8000-0000000b7002'), 1, 'the rejection too');

-- A blog Co-admin who applies cannot approve themselves.
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7002');
set local role authenticated;
insert into t select 'own', submit_role_application('blog_writer', '{"reason": "Myself"}');
select throws_ok($$ select approve_role_application((select id from t where name = 'own')) $$, '42501', null, 'nobody but Super Admin decides their own application');
select is((my_dashboard() -> 'access' ->> 'pending_blog_applications')::int, 0, 'and it is not counted as waiting for them');
reset role;

-- The writer writes their own drafts.
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7004');
set local role authenticated;
select ok(my_blog_access(), 'the writer can open the blog editor');
select is(my_blog_role(), 'writer', 'as a writer');
select is(my_dashboard() -> 'access' ->> 'blog_role', 'writer', 'and the sidebar knows');
insert into t select 'mine', save_blog_post(null, 'My first post', 'Short', 'Words', 'marketing', '{}', 'Biqbaq', '', '');
reset role;
update profiles set display_name = 'Ada Writer' where id = '00000000-0000-4000-8000-0000000b7004';
select is((select author_name from blog_posts where id = (select id from t where name = 'mine')), 'Blog Writer', 'without a name, a writer''s byline is "Blog Writer", not the Biqbaq they typed');
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7004');
set local role authenticated;
select lives_ok($$ select save_blog_post((select id from t where name = 'mine'), 'My first post', 'Short', 'Words', 'marketing', '{}', 'Someone Famous', '', '') $$, 'the writer saves again with another byline');
reset role;
select is((select author_name from blog_posts where id = (select id from t where name = 'mine')), 'Ada Writer', 'but the byline is their own account name');
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7004');
set local role authenticated;
select lives_ok($$ select save_blog_post((select id from t where name = 'mine'), 'My first post, edited', 'Short', 'Words', 'marketing', '{}', 'Writer', '', '') $$, 'and edits it');
select lives_ok($$ select authorize_blog_cover((select id from t where name = 'mine')) $$, 'may upload its cover');
select lives_ok($$ select authorize_blog_image((select id from t where name = 'mine')) $$, 'and its photos');
select throws_ok($$ select set_blog_post_status((select id from t where name = 'mine'), 'published') $$, '42501', null, 'but cannot publish it');
select throws_ok($$ select set_blog_post_status((select id from t where name = 'mine'), 'archived') $$, '42501', null, 'or archive it');
select throws_ok($$ select create_blog_category('writer-cat', 'Writer', 'Writer') $$, '42501', null, 'or add categories');
select throws_ok($$ select * from admin_list_blog_comments() $$, '42501', null, 'or moderate comments');
reset role;

select is((select author_id from blog_posts where id = (select id from t where name = 'mine')), '00000000-0000-4000-8000-0000000b7004'::uuid, 'as its author');

-- Someone else's post stays out of reach.
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7001');
set local role authenticated;
insert into t select 'staff', save_blog_post(null, 'Staff post', 'Short', 'Words', 'marketing', '{}', 'Guest Author', '', '');
reset role;
select is((select author_name from blog_posts where id = (select id from t where name = 'staff')), 'Guest Author', 'Super Admin still sets any byline');
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7004');
set local role authenticated;
select is((select count(*)::int from admin_list_blog_posts()), 1, 'the writer lists only their own post');
select throws_ok($$ select get_blog_post_for_editing((select id from t where name = 'staff')) $$, 'P0002', 'POST_NOT_FOUND', 'cannot open someone else''s');
select throws_ok($$ select save_blog_post((select id from t where name = 'staff'), 'Mine now', '', '', null, '{}', '', '', '') $$, 'P0002', 'POST_NOT_FOUND', 'or change it');
select throws_ok($$ select authorize_blog_cover((select id from t where name = 'staff')) $$, 'P0002', 'POST_NOT_FOUND', 'or its cover');
select throws_ok($$ select authorize_blog_image((select id from t where name = 'staff')) $$, 'P0002', 'POST_NOT_FOUND', 'or its photos');
select throws_ok($$ select clear_blog_cover((select id from t where name = 'staff')) $$, 'P0002', 'POST_NOT_FOUND', 'or remove its cover');
reset role;

-- The blog Co-admin sees the writer's draft and publishes it; then it is locked for the writer.
update blog_posts set cover_url = 'https://res.cloudinary.com/x/cover.jpg' where id = (select id from t where name = 'mine');
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7002');
set local role authenticated;
select is((select count(*)::int from admin_list_blog_posts() where id = (select id from t where name = 'mine')), 1, 'the blog Co-admin sees the writer''s draft');
select lives_ok($$ select set_blog_post_status((select id from t where name = 'mine'), 'published') $$, 'and publishes it');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7004');
set local role authenticated;
select lives_ok($$ select get_blog_post_for_editing((select id from t where name = 'mine')) $$, 'the writer can still open their published post');
select throws_ok($$ select save_blog_post((select id from t where name = 'mine'), 'Sneaky change', 'Short', 'Words', 'marketing', '{}', 'Writer', '', '') $$,
  '55000', 'POST_LOCKED', 'but cannot change it once published');
select throws_ok($$ select authorize_blog_cover((select id from t where name = 'mine')) $$, '55000', 'POST_LOCKED', 'or its cover');
reset role;

-- Super Admin suspends the role: access ends straight away.
update user_roles set status = 'suspended', status_reason = 'Test' where user_id = '00000000-0000-4000-8000-0000000b7004' and role_key = 'blog_writer';
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7004');
set local role authenticated;
select ok(not my_blog_access(), 'a suspended writer has no blog access');
select throws_ok($$ select save_blog_post(null, 'T', '', '', null, '{}', '', '', '') $$, '42501', null, 'and cannot write');
reset role;

-- Super Admin still decides everything.
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7001');
set local role authenticated;
select ok((select count(*)::int from admin_list_role_applications() where applicant_email is not null) >= 4, 'Super Admin sees every application, with email addresses');
select lives_ok($$ select approve_role_application((select id from t where name = 'seller')) $$, 'and approves a Marketer');
select lives_ok($$ select approve_role_application((select id from t where name = 'own')) $$, 'and the Co-admin''s own Blog Writer application');
reset role;

-- Q-74: with Super Admin's switch on (its default), writers publish their own posts at once.
update platform_settings set value = 'true' where key = 'blog.writers_publish_enabled';
update user_roles set status = 'active', status_reason = null where user_id = '00000000-0000-4000-8000-0000000b7004' and role_key = 'blog_writer';
update blog_posts set status = 'draft' where id = (select id from t where name = 'mine');
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7004');
set local role authenticated;
select ok(my_blog_can_publish(), 'the writer may publish');
select is((get_blog_post_for_editing((select id from t where name = 'mine')) ->> 'can_publish')::boolean, true, 'and the editor knows');
select lives_ok($$ select set_blog_post_status((select id from t where name = 'mine'), 'published') $$, 'the writer publishes their own post at once');
select lives_ok($$ select save_blog_post((select id from t where name = 'mine'), 'Live and edited', 'Short', 'Words', 'marketing', '{}', 'Writer', '', '') $$, 'edits it while live');
select lives_ok($$ select authorize_blog_cover((select id from t where name = 'mine')) $$, 'and changes its cover');
select throws_ok($$ select set_blog_post_status((select id from t where name = 'mine'), 'published', null, true) $$, '42501', null, 'but cannot email Biqbaq''s list');
select lives_ok($$ select set_blog_post_status((select id from t where name = 'mine'), 'draft') $$, 'unpublishes it');
select lives_ok($$ select set_blog_post_status((select id from t where name = 'mine'), 'published', now() + interval '2 days') $$, 'schedules it');
select lives_ok($$ select set_blog_post_status((select id from t where name = 'mine'), 'archived') $$, 'archives it');
select lives_ok($$ select set_blog_post_status((select id from t where name = 'mine'), 'draft') $$, 'and restores it');
select throws_ok($$ select set_blog_post_status((select id from t where name = 'staff'), 'archived') $$, 'P0002', 'POST_NOT_FOUND', 'cannot touch someone else''s post');
select throws_ok($$ select create_blog_category('writer-cat', 'Writer', 'Writer') $$, '42501', null, 'still cannot add categories');
select throws_ok($$ select * from admin_list_blog_comments() $$, '42501', null, 'or moderate comments');
select lives_ok($$ select set_blog_post_status((select id from t where name = 'mine'), 'published') $$, 'publishes it again');
reset role;
select ok(exists (select 1 from audit_logs where action = 'blog.publish' and target_id = (select id::text from t where name = 'mine')
  and actor_id = '00000000-0000-4000-8000-0000000b7004'), 'publishing is audited as the writer');

-- Switched off: back to review. The live post stays live, locked for its writer.
update platform_settings set value = 'false' where key = 'blog.writers_publish_enabled';
select pg_temp.act_as('00000000-0000-4000-8000-0000000b7004');
set local role authenticated;
select ok(not my_blog_can_publish(), 'with the switch off, the writer may not publish');
select is((select status from admin_list_blog_posts() where id = (select id from t where name = 'mine')), 'published', 'the live post stays live');
select throws_ok($$ select set_blog_post_status((select id from t where name = 'mine'), 'draft') $$, '42501', null, 'and the writer cannot take it down');
select throws_ok($$ select save_blog_post((select id from t where name = 'mine'), 'Change', 'Short', 'Words', 'marketing', '{}', 'Writer', '', '') $$, '55000', 'POST_LOCKED', 'or change it');
reset role;

select * from finish();
rollback;
