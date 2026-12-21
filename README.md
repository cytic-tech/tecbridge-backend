# Techbridge LMS API

This Django API uses Supabase Auth for identity and Supabase PostgREST for data. It deliberately uses the Supabase anon key plus each caller's bearer token; do not put a Supabase service-role key in the application.

## Setup

1. For a brand-new Supabase project, run `supabase/all_migrations_combined.sql` once in the Supabase SQL Editor. It creates the required Storage buckets and applies the schema, policies, and functions. Do not run it on an existing database or alongside individual migrations. For an existing database, use only migrations verified as not yet applied.
2. New Supabase Auth accounts receive the `Student` role by default; signups through the Tutor app receive the `Tutor` role. Admin access remains assigned through a trusted process. Supabase Auth owns passwords; this API never reads or stores `users.password_hash`. Workflow grants and policies are scoped by role, course assignment, or student enrollment.
3. Install development dependencies with `python -m pip install -r requirements-dev.txt`. This includes the Django Debug Toolbar; it is enabled only when `DJANGO_DEBUG=true`.
4. Run `run_api.bat`. It creates `.env` from `.env.example` if needed, checks dependencies, and starts the local server. Review `.env` for your Supabase URL and anon/publishable key. Never expose a service-role key.

By default, the API listens on `http://127.0.0.1:8002/` to avoid conflicts with other local services. Set `LMS_API_PORT` in `.env` to override the port. Open the API index at `http://127.0.0.1:8002/` or the styled reference at `http://127.0.0.1:8002/api/docs/`. See [API.md](API.md) for the text reference and smoke tests.

## Performance profiling

With `DJANGO_DEBUG=true`, Django Debug Toolbar is enabled for local HTML responses. Its SQL panel reports Django's SQLite queries; it does not see LMS queries sent to Supabase. For `/api/` requests, the backend logs one `API PERF` line and returns debug-only headers with Django SQL query count/time, total duration, PostgREST request count/time, remaining request time outside those calls, and slowest PostgREST operation. PostgREST validates bearer JWTs directly; the API does not make an extra Supabase Auth lookup per request. Frontend development builds also report API request and dashboard load timings in the browser console. Use an authenticated dashboard session to measure the actual student, tutor, and admin experiences.

Student and tutor analytics now aggregate in PostgreSQL through scoped RPCs, and the student Stats & Activities page reads assignment totals from the student analytics response instead of issuing one request per assignment. Apply `20261213000000_analytics_aggregation.sql` before deploying these backend/UI changes.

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

Set `CORS_ALLOWED_ORIGINS` and `CSRF_TRUSTED_ORIGINS` to the actual frontend domains. The API's bearer-token routes do not rely on cookie-based CSRF. Supabase owns LMS data and uploaded files; do not rely on Render's local filesystem or SQLite for persistent data.

After deployment, verify `/`, `/api/health/`, and `/api/docs/`, then test authenticated calls from each frontend origin. Run and verify all SQL migrations against the same Supabase project before directing production traffic.

### Upload size note

Render may be slower or return timeouts for large uploads. For large resources, upload directly from the authenticated frontend to Supabase Storage using narrowly scoped Storage policies or signed upload URLs.
