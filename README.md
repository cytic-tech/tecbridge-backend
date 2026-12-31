# Techbridge LMS API

This Django API uses Supabase Auth for identity and Supabase PostgREST for data. It deliberately uses the Supabase anon key plus each caller's bearer token; do not put a Supabase service-role key in the application.

## Setup

1. For a brand-new Supabase project, run `supabase/all_migrations_combined.sql` once in the Supabase SQL Editor, then run `supabase/migrations/20261231050000_course_withdrawal.sql`, `supabase/migrations/20261231060000_public_tutor_avatar_from_auth_metadata.sql`, and `supabase/migrations/20261231070000_ignore_withdrawn_student_analytics.sql` to apply the latest withdrawal cleanup, public tutor-avatar behavior, and withdrawn-course analytics fix. Do not run the combined file on an existing database or alongside the full set of individual migrations. For an existing database, use only migrations verified as not yet applied.
2. New Supabase Auth accounts receive the `Student` role by default; signups through the Tutor app receive the `Tutor` role. Admin signups request approval and remain Students until an existing Admin approves them. Supabase Auth owns passwords; this API never reads or stores `users.password_hash`. Workflow grants and policies are scoped by role, course assignment, or student enrollment.
3. Install development dependencies with `python -m pip install -r requirements-dev.txt`. This includes the Django Debug Toolbar; it is enabled only when `DJANGO_DEBUG=true`.
4. Run `run_api.bat`. It creates `.env` from `.env.example` if needed, checks dependencies, and starts the local server. Review `.env` for your Supabase URL and anon/publishable key. Never expose a service-role key.

For existing Supabase databases, apply `20261231000000_course_pending_approval_status.sql`, `20261231010000_course_review_direct_approval.sql`, `20261231020000_course_approval_once.sql`, `20261231030000_certificate_assessment_gate.sql`, `20261231040000_assignment_lesson_link.sql`, `20261231050000_course_withdrawal.sql`, `20261231060000_public_tutor_avatar_from_auth_metadata.sql`, and `20261231070000_ignore_withdrawn_student_analytics.sql` after the course review lifecycle migration. These allow tutor submissions to use `Pending Approval`, direct Admin approval, republishing a previously approved course without a second review, ensure certificates are issued only after required assessments are passed, let assignments be linked to a lesson, let learners withdraw while deleting course progress and contributions, expose public tutor avatar URLs from profile/Auth metadata, and exclude withdrawn enrollments from student analytics. Forum discussions/posts and payment records are retained; withdrawal does not automatically refund a payment. Students can continue learning while an assignment is being graded; passing the final required assessment then completes the enrollment and allows automatic certificate issuance.

Before deploying tutor lesson creation or editing, also ensure `20261230150000_lesson_comments_enabled.sql` has been applied. The lesson API reads and writes `comments_enabled`; if the database migration is missing, lesson requests fail.

By default, the API listens on `http://127.0.0.1:8002/` to avoid conflicts with other local services. Set `LMS_API_PORT` in `.env` to override the port. Open the API index at `http://127.0.0.1:8002/` or the styled reference at `http://127.0.0.1:8002/api/docs/`. See [API.md](API.md) for the text reference and smoke tests.

## Performance profiling

With `DJANGO_DEBUG=true`, Django Debug Toolbar is enabled for local HTML responses. Its SQL panel reports Django's SQLite queries; it does not see LMS queries sent to Supabase. For `/api/` requests, the backend logs one `API PERF` line and returns debug-only headers with Django SQL query count/time, total duration, PostgREST request count/time, remaining request time outside those calls, and slowest PostgREST operation. PostgREST validates bearer JWTs directly; the API does not make an extra Supabase Auth lookup per request. Frontend development builds also report API request and dashboard load timings in the browser console. Use an authenticated dashboard session to measure the actual student, tutor, and admin experiences.

Student and tutor analytics now aggregate in PostgreSQL through scoped RPCs, and the student Stats & Activities page reads assignment totals from the student analytics response instead of issuing one request per assignment. Apply `20261213000000_analytics_aggregation.sql` before deploying these backend/UI changes.

## Course payments with MakyPay

Paid course checkout uses MakyPay in UGX for Mobile Money and card payments.
TechBridge's commission defaults to 20%; Admins can change it from Admin →
Payments. The percentage is applied to the course price before gateway fees,
and MakyPay adds its collection fee to the customer's charge. Tutors configure
a MakyPay merchant account, mobile-money number, or bank destination from
Tutor → Course payouts. Phone and bank details are sent to MakyPay for
sub-account setup; the LMS stores only the MakyPay destination ID and a masked
suffix. The student is enrolled only after MakyPay's transaction is fetched and
verified server-to-server. Sandbox transactions never grant course access.

For an existing Supabase project, apply
`supabase/migrations/20261223000000_course_payments.sql` after the earlier
migrations. For a new project, use the complete `supabase/all_migrations_combined.sql`.
Deploy the verifier function without Supabase JWT verification because MakyPay
does not send a Supabase access token:

```powershell
supabase functions deploy makypay-webhook --no-verify-jwt
supabase secrets set MAKYPAY_API_KEY=<server-key> MAKYPAY_API_SECRET=<server-secret> MAKYPAY_SERVER_CALLBACK_SECRET=<random-secret>
```

Supabase Edge Functions provide `SUPABASE_URL` and
`SUPABASE_SERVICE_ROLE_KEY` to the function at runtime. Keep that key in
Supabase only; it is not used by Django or either browser app. Generate a
high-entropy `MAKYPAY_SERVER_CALLBACK_SECRET` of at least 32 characters and
configure the same value in Supabase Edge Function secrets and the Django
backend. Set the MakyPay webhook URL to
`https://<project-ref>.supabase.co/functions/v1/makypay-webhook`.

Configure these server-only Django variables in local `.env`, Vercel, or Render:

| Variable | Purpose |
| --- | --- |
| `MAKYPAY_API_KEY` / `MAKYPAY_API_SECRET` | MakyPay server credentials; never expose to a frontend. |
| `MAKYPAY_BUSINESS_ID` | MakyPay business UUID used to create tutor mobile-money/bank sub-accounts. |
| `MAKYPAY_MERCHANT_ACCOUNT_NO` | TechBridge merchant account receiving the configured platform share. |
| `MAKYPAY_WEBHOOK_URL` | The deployed Supabase `makypay-webhook` function URL. |
| `MAKYPAY_SERVER_CALLBACK_SECRET` | Shared random secret for Django-to-function order cancellation requests. |
| `MAKYPAY_API_BASE_URL` | Optional; defaults to `https://wire-api.makylegacy.com/api/v1`. |

Use MakyPay sandbox credentials first. Live card collections and withdrawals
require MakyPay KYC approval. A sandbox payment is recorded as cancelled for
LMS access purposes because no real funds move.

## Deploy to Vercel

Vercel detects this Django project from `manage.py` and uses the existing `WSGI_APPLICATION` entrypoint. The `.python-version` file selects Python 3.12, and Vercel collects Django static files during the build. Import this repository as a Vercel project with the repository root as its Root Directory.

Configure these Vercel environment variables for Production and Preview:

| Variable | Value |
| --- | --- |
| `DJANGO_SECRET_KEY` | A new, long, random secret generated for this deployment. |
| `DJANGO_DEBUG` | `false` |
| `SUPABASE_URL` | The URL of the Supabase project used by the frontends. |
| `SUPABASE_ANON_KEY` | The Supabase anon/publishable key; never use the service-role key. |
| `CORS_ALLOWED_ORIGINS` | Exact deployed frontend origins, comma-separated, including `https://` and excluding trailing slashes. |
| `CSRF_TRUSTED_ORIGINS` | Exact trusted frontend origins for cookie-based Django pages, comma-separated. |

Add `backend.techbridge.namielusgroup.com` to the Vercel project's Domains and point its DNS records to Vercel. Django already allows this hostname; Vercel deployment hostnames are allowed from its environment variables. Once deployed, verify `/`, `/api/health/`, and `/api/docs/`, then test authenticated API calls from each frontend origin. Supabase owns LMS data and uploaded files; do not rely on Vercel's local filesystem or SQLite for persistent data.

## Deploy to Render

This repository includes [`render.yaml`](render.yaml), which creates a Python Web Service for the Django WSGI app. Render runs `pip install -r requirements.txt`, collects static files, and starts Gunicorn. LMS data remains in Supabase; Django SQLite is only framework-local storage and is not persistent on Render.

Import the repository in Render or create a Blueprint from `render.yaml`. Set these environment variables in the Render service before the first successful deployment:

| Variable | Value |
| --- | --- |
| `DJANGO_SECRET_KEY` | A new, long, random secret. Generate it locally and do not reuse or share an old secret. |
| `DJANGO_DEBUG` | `false` |
| `DJANGO_ALLOWED_HOSTS` | Optional extra hostnames, comma-separated. Render's `RENDER_EXTERNAL_HOSTNAME` is allowed automatically. |
| `SUPABASE_URL` | The URL of the Supabase project used by the frontends. |
| `SUPABASE_ANON_KEY` | The Supabase anon/publishable key; never use the service-role key. |
| `CORS_ALLOWED_ORIGINS` | Exact frontend origins, comma-separated, including `https://` and excluding trailing slashes. |
| `CSRF_TRUSTED_ORIGINS` | Exact trusted origins for Django cookie-based pages such as `/admin/`, comma-separated. |

The Blueprint generates `DJANGO_SECRET_KEY`. `SUPABASE_URL` and `SUPABASE_ANON_KEY` must be supplied manually in the Render dashboard as environment variables. Do not commit their values.

Optional Supabase network controls:

| Variable | Default | Purpose |
| --- | --- | --- |
| `SUPABASE_POSTGREST_TIMEOUT` | `15` seconds | PostgREST request timeout |
| `SUPABASE_STORAGE_TIMEOUT` | `20` seconds | Storage request timeout |
| `SUPABASE_FUNCTION_TIMEOUT` | `5` seconds | RPC function request timeout |
| `DJANGO_DATA_UPLOAD_MAX_MEMORY_SIZE` | `20 MB` | Maximum in-memory request body |
| `DJANGO_FILE_UPLOAD_MAX_MEMORY_SIZE` | `20 MB` | Maximum in-memory uploaded file |

Set `CORS_ALLOWED_ORIGINS` and `CSRF_TRUSTED_ORIGINS` to the exact frontend origins, including `https://techbridge.namielusgroup.com` for the landing site. The API's bearer-token routes do not rely on cookie-based CSRF. Supabase owns LMS data and uploaded files; do not rely on Render's local filesystem or SQLite for persistent data.

After deployment, verify `/`, `/api/health/`, and `/api/docs/`, then test authenticated calls from each frontend origin. Run and verify all SQL migrations against the same Supabase project before directing production traffic.

### Upload size note

Render may be slower or return timeouts for large uploads. For large resources, upload directly from the authenticated frontend to Supabase Storage using narrowly scoped Storage policies or signed upload URLs.
