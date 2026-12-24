# Deploying Biqbaq (web app on Render, database on Supabase)

The owner chose Render for the web app (2026-11-13, Q-11). Keys and secrets never go in the
code or in this file: they are typed into Supabase's, Render's and each provider's own settings.

## 1. The real Supabase project

1. Create the project in the Supabase dashboard (region: Canada, if offered), and keep its
   database password somewhere safe.
2. On the development machine, in the repository folder:
   - `npx supabase login` (opens the browser to sign in).
   - `npx supabase link --project-ref <the project's reference>` (asks for the database password).
   - `npx supabase db push --dry-run` lists the migrations that would be applied. Nothing changes.
   - `npx supabase db push` applies them, only once the owner approves.
   `supabase/seed.sql` (the demo shops) is never sent by `db push`.
3. After linking, `supabase/.temp/project-ref` exists. Remove the link (`npx supabase unlink`)
   when done, so later local commands cannot reach the real project by mistake.
4. In the dashboard:
   - Authentication > Sign In / Providers: email confirmation on; Google on, with its client ID
     and secret, and the Google console's redirect address set to the one Supabase shows.
   - Authentication > URL Configuration: Site URL `https://<domain>`, and redirect URLs
     `https://<domain>/**`.
   - Authentication > Hooks: Send Email hook to `https://<domain>/api/v1/auth/email-hook`;
     its secret goes in Render as `SEND_EMAIL_HOOK_SECRET`.
5. Once the owner has signed up on the live site and confirmed their email, make them Super
   Admin in the SQL editor: `select private.bootstrap_super_admin('<owner's email>');`
6. Super Admin then sets Biqbaq's mailing address on the Email lists page (needed in every
   list email, CASL), and checks Platform settings.

## 2. The web app on Render

- A Web Service from the GitHub repository, branch `frontend-preview` (or the branch chosen
  for production), Node 22 or newer.
- Build command: `npm ci && npm run build --workspace apps/web`.
  Start command: `npm run start --workspace apps/web`.
- A paid instance avoids the free plan's sleep after idle time, which makes the first visit slow.
- Environment variables (names only; values from each provider):
  `NEXT_PUBLIC_SITE_URL`, `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY`,
  `SUPABASE_SERVICE_ROLE_KEY`, `CLOUDINARY_CLOUD_NAME`, `CLOUDINARY_API_KEY`,
  `CLOUDINARY_API_SECRET`, `CLOUDINARY_FOLDER`, `RESEND_API_KEY`, `RESEND_WEBHOOK_SECRET`,
  `EMAIL_FROM`, `EMAIL_LIVE_SENDING=true`, `EMAIL_TEST_RECIPIENT` (blank),
  `SEND_EMAIL_HOOK_SECRET`, `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, `JOBS_WORKER_SECRET`
  and `CONTACT_HASH_SECRET` (long random values), `NEXT_PUBLIC_VAPID_PUBLIC_KEY`,
  `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` (a new pair for production).
  `EMAIL_LOCAL_INBOX_URL` is for the local copy only and is not set.
- The domain is `biqbaq.com` (confirmed 2026-11-14): add `biqbaq.com` and `www.biqbaq.com` to the
  service in Render (Settings > Custom Domains) and create the DNS records Render shows at the
  registrar. Once it is verified, `<domain>` in this file means `biqbaq.com`, and
  `NEXT_PUBLIC_SITE_URL` becomes `https://biqbaq.com`.

### Phone check for reward points (Q-84), optional

Until these are set, the phone check cannot verify anyone, so leave Settings → Reward points →
"Phone check before claiming or spending" off.

1. Create a Twilio account, and in Verify create a **Verify Service** (for example "Biqbaq").
2. For WhatsApp codes: in Twilio, set up a **WhatsApp sender** for the Verify Service (Meta
   checks the business and approves the message template; this can take days). SMS works without it.
3. In Render, add `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN` (from the Twilio console) and
   `TWILIO_VERIFY_SERVICE_SID` (the Verify Service's SID, starting "VA"). They are server-only:
   never put them in browser code. `CONTACT_HASH_SECRET` must also be set (it already is).
4. Redeploy, then try it yourself on Reward points before switching the check on.

### Blog posts as YouTube Shorts (Q-85), optional

Leave Settings → Blog videos → "Make YouTube Shorts from new posts" off until all of this is done.

1. **Google Cloud** (a separate project, for example "Biqbaq Videos", so Google sign-in and its
   branding review are not affected): enable the **YouTube Data API v3**. Create an **OAuth client
   ID** of type *Web application* with the redirect URIs
   `https://www.biqbaq.com/api/v1/youtube/callback` and, for the local copy,
   `http://localhost:3000/api/v1/youtube/callback`. The YouTube channel may belong to a different
   Google account from Super Admin's: Google asks which account when connecting. On the OAuth consent screen, add the
   `https://www.googleapis.com/auth/youtube.upload` scope, set the app to **In production** and
   submit it for verification (until it is verified, the connection may expire every 7 days).
2. **A token key**: make 32 random bytes in base64 (for example `openssl rand -base64 32`). It
   encrypts the channel's token; the same value goes on both services below. Never commit it.
3. **The web service** (biqbaq): add `GOOGLE_YOUTUBE_CLIENT_ID`, `GOOGLE_YOUTUBE_CLIENT_SECRET`
   and `YOUTUBE_TOKEN_KEY`. Redeploy.
4. **The video worker**: in Render, *New → Background Worker*, from this repository, runtime
   **Docker**, Dockerfile path `workers/video/Dockerfile`, Docker context the repository root,
   plan **Starter** (approved by the owner, about US$7/month). Environment: `SUPABASE_URL` (the
   live project URL), `SUPABASE_SERVICE_ROLE_KEY` (a secret key of its own, made in Supabase →
   Project Settings → API Keys, so it can be deleted on its own), `NEXT_PUBLIC_SITE_URL`
   (`https://www.biqbaq.com`), and the same three Google/YouTube values as the web service.
   Never set `VIDEO_TEST_OUTPUT` there (it is refused on Render anyway).
5. **Music** (optional): put the chosen YouTube Audio Library tracks in `workers/video/music/`,
   each with a `.credit.txt` if it asks for credit; commit and redeploy the worker.
6. Sign in as Super Admin, go to Settings → Blog videos, **Connect YouTube channel**, then switch
   it on. The next post published gets a Short, uploaded unlisted.

Writers' copies (Q-86): the migration creates the private `blog-videos` storage bucket. Each Short
is about 3 MB, is emailed to the post's writer as an attachment, and is deleted after 2 days by
the worker, so storage stays small.

Local copy: `docker build -f workers/video/Dockerfile -t biqbaq-video-worker .` then run it with
the local `SUPABASE_URL`/key from `apps/web/.env.development.local` and `VIDEO_TEST_OUTPUT=/out`
(mounted folder): Shorts are saved there instead of uploaded.

### AI blog writer (Q-92), optional

Leave the On/Off switch at the top of Administration → Content → AI writer off until this is done.

1. **Cloudflare**: sign in (or sign up, free) at dash.cloudflare.com. **Do not add a payment
   method or upgrade to Workers Paid**: on the free plan, requests past the 10,000 free neurons a
   day simply fail, so nothing can be charged.
2. Copy the **Account ID** (Workers AI → Use REST API, or the account's overview page).
3. Create an **API token** from Workers AI → Use REST API → **Create a Workers AI API Token**
   (Cloudflare's "Workers AI" template: Workers AI permissions only, for this account). Copy it
   once; never paste it into a chat or commit it.
4. In Render (the web service), add `CLOUDFLARE_ACCOUNT_ID` and `CLOUDFLARE_AI_TOKEN`. Redeploy.
   Cloudinary must already be set (it is), as covers are stored there.
5. On the AI writer page: choose a default category, add a few topics, then **Run now** and check
   the article (it is published at once if its checks pass, and emailed). Then turn the switch at the top
   of the page on.

The jobs worker (section 3) runs it, so no new service is needed.

## 3. The email and notification sender

Emails, blog emails and phone notifications wait in a queue until the worker sends them. Call
`POST https://<domain>/api/v1/internal/jobs/run` with the header
`Authorization: Bearer <JOBS_WORKER_SECRET>` every minute. Without it, nothing is emailed
(sign-up and password emails are the exception: the auth hook sends them straight away).

The owner chose Supabase Cron over a paid Render Cron Job (2026-11-15). Set up in the
dashboard, not in migrations, because the job holds the secret:
- Integrations > Cron: enable (with `pg_net`).
- Job `biqbaq-email-sender`: schedule `* * * * *`, type HTTP Request, `POST` to the URL
  above, header `Authorization: Bearer <JOBS_WORKER_SECRET>`, empty body.
- Optional job `clean-cron-history`: `0 4 * * *`, SQL
  `delete from cron.job_run_details where end_time < now() - interval '7 days';`
- To check it, run `select created, status_code, content from net._http_response order by created desc limit 5;`
  in the SQL editor. Each row should show 200.
If `JOBS_WORKER_SECRET` changes in Render, change the job's header too.

## 4. Providers' webhooks

- Stripe: `https://<domain>/api/v1/payments/stripe/webhook` (live or test mode, matching the keys).
- Resend: bounces and complaints to `https://<domain>/api/v1/email/events`, and the sending
  domain verified in Resend.

## 5. After the first deploy

- Check that rate limits see each visitor's own internet address behind Render's proxy (Q-27).
- Sign up, confirm the email, publish a test product and a test blog post (box unticked), and
  run a Stripe test payment, before announcing the site.
