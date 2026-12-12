-- Blog posts as YouTube Shorts (Q-85): a video job per newly published post while the switch is on,
-- once per post; only the server and the worker see the channel's token and the jobs.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

create function pg_temp.act_as(p_user uuid)
returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

update platform_settings set value = 'false' where key = 'blog.videos_enabled';
update platform_settings set value = 'true' where key = 'email.notifications_enabled';
delete from youtube_connection;
insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-4000-8000-0000000f5001', 'bv-super@example.com', now()),
  ('00000000-0000-4000-8000-0000000f5002', 'bv-buyer@example.com', now());
select private.bootstrap_super_admin('bv-super@example.com');

insert into blog_posts (id, slug, title, excerpt, body, author_id, author_name, status, cover_url, category_id) values
  ('00000000-0000-4000-8000-0000000f6001', 'bv-one', 'Pricing your groceries', 'How to price well.', 'Start with your costs. Then look at the market.', '00000000-0000-4000-8000-0000000f5001', 'Biqbaq', 'draft', 'https://res.cloudinary.com/x/c.jpg', (select id from blog_categories where slug = 'marketing')),
  ('00000000-0000-4000-8000-0000000f6002', 'bv-two', 'Second post', 'Summary.', 'Words.', '00000000-0000-4000-8000-0000000f5001', 'Biqbaq', 'draft', 'https://res.cloudinary.com/x/c.jpg', (select id from blog_categories where slug = 'marketing'));

select is((select value::text from platform_settings where key = 'blog.videos_enabled'), 'false', 'videos start off');

-- Off: publishing makes no video.
update blog_posts set status = 'published', publish_at = now(), first_published_at = now() where id = '00000000-0000-4000-8000-0000000f6002';
select is((select count(*)::int from blog_videos), 0, 'with the switch off, publishing makes no video');

-- On: publishing queues one video job, once.
update platform_settings set value = 'true' where key = 'blog.videos_enabled';
update blog_posts set status = 'published', publish_at = now(), first_published_at = now() where id = '00000000-0000-4000-8000-0000000f6001';
select is((select status from blog_videos where post_id = '00000000-0000-4000-8000-0000000f6001'), 'queued', 'publishing queues a video');
select is((select count(*)::int from background_jobs where type = 'video' and payload ->> 'post' = '00000000-0000-4000-8000-0000000f6001'), 1, 'as one job');
update blog_posts set status = 'draft' where id = '00000000-0000-4000-8000-0000000f6001';
update blog_posts set status = 'published', publish_at = now() where id = '00000000-0000-4000-8000-0000000f6001';
select is((select count(*)::int from background_jobs where type = 'video' and payload ->> 'post' = '00000000-0000-4000-8000-0000000f6001'), 1, 'republishing does not make a second video');

-- The worker claims it, and records the result.
set local role service_role;
select results_eq($$ select title, slug from claim_video_job() $$, $$ values ('Pricing your groceries'::text, 'bv-one'::text) $$, 'the worker claims the post''s video job');
select is((select count(*)::int from claim_video_job()), 0, 'one at a time');
select lives_ok($$ select record_blog_video('00000000-0000-4000-8000-0000000f6001', 'done', 'dQw4w9WgXcQ') $$, 'and records the YouTube video');
select lives_ok($$ select save_youtube_connection('00000000-0000-4000-8000-0000000f5001', 'encrypted-token') $$, 'the server stores the channel''s encrypted token');
select is(read_youtube_connection(), 'encrypted-token', 'which the worker can read');
reset role;
select is((select count(*)::int from audit_logs where action = 'blog.video'), 1, 'making a video is audited');

-- Visitors see finished videos of live posts only.
set local role anon;
select results_eq($$ select youtube_id from public_blog_videos where post_id = '00000000-0000-4000-8000-0000000f6001' $$, $$ values ('dQw4w9WgXcQ'::text) $$, 'visitors see the video on the post');
select throws_ok($$ select * from blog_videos $$, '42501', null, 'not the table itself');
select throws_ok($$ select * from youtube_connection $$, '42501', null, 'nor the channel''s token');
select throws_ok($$ select read_youtube_connection() $$, '42501', null, 'nor can they read it through the function');
reset role;
update blog_posts set status = 'draft' where id = '00000000-0000-4000-8000-0000000f6001';
set local role anon;
select is((select count(*)::int from public_blog_videos where post_id = '00000000-0000-4000-8000-0000000f6001'), 0, 'an unpublished post shows no video');
reset role;

-- Signed-in people: only Super Admin sees the status or disconnects.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f5002');
set local role authenticated;
select throws_ok($$ select admin_youtube_status() $$, '42501', null, 'a buyer cannot see the YouTube status');
select throws_ok($$ select claim_video_job() $$, '42501', null, 'or take video jobs');
select throws_ok($$ select read_youtube_connection() $$, '42501', null, 'or read the token');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000f5001');
set local role authenticated;
select is((admin_youtube_status() ->> 'connected')::boolean, true, 'Super Admin sees the channel is connected');
select is(admin_youtube_status() ->> 'made', '1', 'and how many videos were made');
select lives_ok($$ select admin_disconnect_youtube() $$, 'and can disconnect it');
select is((admin_youtube_status() ->> 'connected')::boolean, false, 'which removes the token');
reset role;

-- The post's own video summary (up to 4 points, one per line) reaches the worker.
select pg_temp.act_as('00000000-0000-4000-8000-0000000f5001');
set local role authenticated;
select throws_ok($$ select save_blog_post('00000000-0000-4000-8000-0000000f6002', 'Second post', 'Summary.', 'Words.', 'marketing', '{}', 'Biqbaq', '', '', null, E'one\ntwo\nthree\nfour\nfive') $$,
  '23514', 'TOO_LONG', 'more than 4 video points are refused');
select lives_ok($$ select save_blog_post('00000000-0000-4000-8000-0000000f6002', 'Second post', 'Summary.', 'Words.', 'marketing', '{}', 'Biqbaq', '', '', null, E'Know your costs\nCheck nearby prices') $$,
  'two video points are saved');
reset role;
select is((select video_summary from blog_posts where id = '00000000-0000-4000-8000-0000000f6002'), E'Know your costs\nCheck nearby prices', 'as written');
insert into blog_videos (post_id) values ('00000000-0000-4000-8000-0000000f6002');
insert into background_jobs (type, payload, idempotency_key) values ('video', jsonb_build_object('post', '00000000-0000-4000-8000-0000000f6002'), 'video:test-summary');
set local role service_role;
select is((select video_summary from claim_video_job()), E'Know your costs\nCheck nearby prices', 'and the worker receives them');
reset role;

-- Each writer is emailed their post's video (Q-86), and a private copy stays 2 days, for the
-- post's writer only.
set local role service_role;
select throws_ok($$ select record_blog_video_file('00000000-0000-4000-8000-0000000f6002', 'elsewhere/x.mp4') $$, '23514', 'INVALID_PATH', 'the file must sit in the post''s own folder');
select lives_ok($$ select record_blog_video_file('00000000-0000-4000-8000-0000000f6002', '00000000-0000-4000-8000-0000000f6002/v1.mp4') $$, 'the worker records the stored copy');
reset role;
select ok((select file_expires_at between now() + interval '1 day 23 hours' and now() + interval '2 days 1 minute' from blog_videos where post_id = '00000000-0000-4000-8000-0000000f6002'), 'kept for 2 days');
select is((select count(*)::int from notifications where user_id = '00000000-0000-4000-8000-0000000f5001' and type = 'blog_video_ready'), 1, 'the writer is told it is ready');
select is((select payload -> 'data' ->> 'file' from background_jobs where type = 'email' and payload ->> 'template' = 'blog_video_ready' and user_id = '00000000-0000-4000-8000-0000000f5001'), '00000000-0000-4000-8000-0000000f6002/v1.mp4', 'and emailed, with the video to attach');
insert into storage.objects (bucket_id, name) values ('blog-videos', '00000000-0000-4000-8000-0000000f6002/v1.mp4'), ('blog-videos', 'orphan/old.mp4');

select pg_temp.act_as('00000000-0000-4000-8000-0000000f5001');
set local role authenticated;
select results_eq($$ select title, file_path from my_blog_videos() $$, $$ values ('Second post'::text, '00000000-0000-4000-8000-0000000f6002/v1.mp4'::text) $$, 'the writer sees their video');
select is((select count(*)::int from storage.objects where bucket_id = 'blog-videos'), 1, 'and can open that file only');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-0000000f5002');
set local role authenticated;
select is((select count(*)::int from my_blog_videos()), 0, 'someone else sees no video');
select is((select count(*)::int from storage.objects where bucket_id = 'blog-videos'), 0, 'and cannot open the file');
select throws_ok($$ select record_blog_video_file('00000000-0000-4000-8000-0000000f6002', '00000000-0000-4000-8000-0000000f6002/v2.mp4') $$, '42501', null, 'or record one');
reset role;
set local role anon;
select throws_ok($$ select my_blog_videos() $$, '42501', null, 'visitors cannot list videos');
reset role;

-- An unpublished post's video is not offered.
update blog_posts set status = 'draft' where id = '00000000-0000-4000-8000-0000000f6002';
select pg_temp.act_as('00000000-0000-4000-8000-0000000f5001');
set local role authenticated;
select is((select count(*)::int from my_blog_videos()), 0, 'an unpublished post''s video is not offered');
select is((select count(*)::int from storage.objects where bucket_id = 'blog-videos'), 0, 'nor its file');
reset role;
update blog_posts set status = 'published' where id = '00000000-0000-4000-8000-0000000f6002';

-- Clean-up: files with no live record go, then expired copies, which are then forgotten.
set local role service_role;
select results_eq($$ select * from blog_video_files_to_delete() $$, $$ values ('orphan/old.mp4'::text) $$, 'a file with no live record is deleted');
reset role;
update blog_videos set file_expires_at = now() - interval '1 minute' where post_id = '00000000-0000-4000-8000-0000000f6002';
select pg_temp.act_as('00000000-0000-4000-8000-0000000f5001');
set local role authenticated;
select is((select count(*)::int from my_blog_videos()), 0, 'after 2 days the video is no longer offered');
select is((select count(*)::int from storage.objects where bucket_id = 'blog-videos'), 0, 'nor can its file be opened');
reset role;
set local role service_role;
select is((select count(*)::int from blog_video_files_to_delete()), 2, 'and its file is deleted too');
select is(forget_expired_blog_video_files(), 1, 'then forgotten');
reset role;

select * from finish();
rollback;
