-- Each Blog Writer's public API link (Q-73): a fixed address, published posts only, no article
-- text, and nothing once the writer is suspended.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

create function pg_temp.act_as(p_user uuid)
returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-4000-8000-0000000c7001', 'wa-super@example.com', '{"display_name": "Wa Super"}'),
  ('00000000-0000-4000-8000-0000000c7002', 'wa-writer@example.com', '{"display_name": "Ada Obi"}'),
  ('00000000-0000-4000-8000-0000000c7003', 'wa-twin@example.com', '{"display_name": "Ada Obi"}'),
  ('00000000-0000-4000-8000-0000000c7004', 'wa-buyer@example.com', '{"display_name": "Bo Buyer"}');
update profiles set display_name = 'Ada Obi' where id in ('00000000-0000-4000-8000-0000000c7002', '00000000-0000-4000-8000-0000000c7003');
select private.bootstrap_super_admin('wa-super@example.com');

-- Approval makes the address; a second writer with the same name gets another one.
insert into user_roles (user_id, role_key) values ('00000000-0000-4000-8000-0000000c7002', 'blog_writer');
insert into user_roles (user_id, role_key) values ('00000000-0000-4000-8000-0000000c7003', 'blog_writer');
select is((select slug from blog_writers where user_id = '00000000-0000-4000-8000-0000000c7002'), 'ada-obi', 'the address comes from the writer''s name');
select is((select slug from blog_writers where user_id = '00000000-0000-4000-8000-0000000c7003'), 'ada-obi-2', 'a second writer with the same name gets their own');
select is((select count(*)::int from blog_writers where user_id = '00000000-0000-4000-8000-0000000c7004'), 0, 'a buyer has none');

-- Renaming the account keeps the address.
update profiles set display_name = 'Ada Renamed' where id = '00000000-0000-4000-8000-0000000c7002';
update user_roles set status = 'suspended', status_reason = 'x' where user_id = '00000000-0000-4000-8000-0000000c7002' and role_key = 'blog_writer';
update user_roles set status = 'active', status_reason = null where user_id = '00000000-0000-4000-8000-0000000c7002' and role_key = 'blog_writer';
select is((select slug from blog_writers where user_id = '00000000-0000-4000-8000-0000000c7002'), 'ada-obi', 'renaming, suspending and restoring keep the same address');

-- Posts: one live, one draft, one scheduled, and one by Super Admin.
insert into blog_posts (id, slug, title, excerpt, body, author_id, author_name, status, publish_at, first_published_at, cover_url, category_id) values
  ('00000000-0000-4000-8000-0000000c7101', 'wa-live', 'Live post', 'The summary', 'The secret full article text', '00000000-0000-4000-8000-0000000c7002', 'Ada Obi', 'published', now() - interval '1 day', now() - interval '1 day', 'https://res.cloudinary.com/x/c.jpg', (select id from blog_categories where slug = 'marketing')),
  ('00000000-0000-4000-8000-0000000c7102', 'wa-draft', 'Draft post', 'x', 'x', '00000000-0000-4000-8000-0000000c7002', 'Ada Obi', 'draft', null, null, null, null),
  ('00000000-0000-4000-8000-0000000c7103', 'wa-later', 'Later post', 'x', 'x', '00000000-0000-4000-8000-0000000c7002', 'Ada Obi', 'published', now() + interval '1 day', now() + interval '1 day', 'https://res.cloudinary.com/x/c.jpg', null),
  ('00000000-0000-4000-8000-0000000c7104', 'wa-staff', 'Staff post', 'x', 'x', '00000000-0000-4000-8000-0000000c7001', 'Biqbaq', 'published', now() - interval '1 day', now() - interval '1 day', 'https://res.cloudinary.com/x/c.jpg', null);

set local role anon;
select results_eq($$ select slug, name from public_blog_writers where slug = 'ada-obi' $$, $$ values ('ada-obi', 'Ada Renamed') $$, 'a visitor finds the writer');
select results_eq($$ select slug from public_writer_posts where writer_slug = 'ada-obi' $$, $$ values ('wa-live') $$, 'and only their live post: no draft or scheduled post');
select is((select count(*)::int from public_writer_posts where slug = 'wa-staff'), 0, 'Super Admin''s posts are not in any writer''s feed');
select is((select category_slug from public_writer_posts where slug = 'wa-live'), 'marketing', 'with its category');
select ok(not exists (select 1 from information_schema.columns where table_name = 'public_writer_posts' and column_name in ('body', 'content', 'author_id')),
  'the view has no article text and no account id');
select throws_ok($$ select * from blog_writers $$, '42501', null, 'the table itself stays closed');
reset role;

-- The writer sees their own address; others see none.
select pg_temp.act_as('00000000-0000-4000-8000-0000000c7002');
set local role authenticated;
select is(my_blog_writer_slug(), 'ada-obi', 'the writer sees their address');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000c7004');
set local role authenticated;
select is(my_blog_writer_slug(), null, 'a buyer has none');
reset role;

-- Suspended: the address stops working.
update user_roles set status = 'suspended', status_reason = 'x' where user_id = '00000000-0000-4000-8000-0000000c7002' and role_key = 'blog_writer';
set local role anon;
select is((select count(*)::int from public_blog_writers where slug = 'ada-obi'), 0, 'a suspended writer is not found');
select is((select count(*)::int from public_writer_posts where writer_slug = 'ada-obi'), 0, 'and lists no posts');
reset role;

select * from finish();
rollback;
