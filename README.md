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

This repository is a Django WSGI app. Import it into Vercel with the project root set to this directory (the directory containing `manage.py`). Vercel detects Django from `manage.py` and `WSGI_APPLICATION`, installs `requirements.txt`, runs `collectstatic`, and serves the collected files from the CDN. `.python-version` pins the deployment runtime to Python 3.12.

Before deploying, add these environment variables in the Vercel project settings for Production and Preview:

Vercel imports Django settings during the build to discover the WSGI app, so `DJANGO_SECRET_KEY` must be configured before the first deployment—not only after it succeeds. Generate a private value locally with `python -c "import secrets; print(secrets.token_urlsafe(50))"` and paste it into Vercel Project Settings → Environment Variables. Do not commit the generated value or share it in chat.

The deployed Django app runs as Vercel Functions, while LMS data is stored in Supabase PostgreSQL and static assets are served by Vercel's CDN. Django's SQLite database is for framework internals, not LMS records. Do not enable the development toolbar in deployment; do not add Gunicorn or persistent Django database connections for this serverless setup. Shared caching should only be introduced with a production cache backend and explicit invalidation for user/course data.

| Variable | Value |
| --- | --- |
| `DJANGO_SECRET_KEY` | A new, long, random secret; do not reuse the example value. |
| `DJANGO_DEBUG` | `false` |
| `DJANGO_ALLOWED_HOSTS` | Optional extra hostnames, comma-separated. Vercel's `VERCEL_URL` and `VERCEL_PROJECT_PRODUCTION_URL` are also allowed automatically. |
| `SUPABASE_URL` | The URL of the Supabase project used by the frontends. |
| `SUPABASE_ANON_KEY` | The Supabase anon/publishable key; never use the service-role key. |
| `CORS_ALLOWED_ORIGINS` | Exact frontend origins, comma-separated, including `https://` and excluding trailing slashes. Include Student, Tutor, and Admin origins as applicable. |
| `CSRF_TRUSTED_ORIGINS` | Exact trusted origins for Django cookie-based pages such as `/admin/`, comma-separated. |

Optional Supabase network controls:

| Variable | Default | Purpose |
| --- | --- | --- |
| `SUPABASE_POSTGREST_TIMEOUT` | `15` seconds | PostgREST request timeout |
| `SUPABASE_STORAGE_TIMEOUT` | `20` seconds | Storage request timeout |
| `SUPABASE_FUNCTION_TIMEOUT` | `5` seconds | RPC function request timeout |
| `DJANGO_DATA_UPLOAD_MAX_MEMORY_SIZE` | `20 MB` | Maximum in-memory request body |
| `DJANGO_FILE_UPLOAD_MAX_MEMORY_SIZE` | `20 MB` | Maximum in-memory uploaded file |

Set `CORS_ALLOWED_ORIGINS` and `CSRF_TRUSTED_ORIGINS` separately for each deployment environment if Preview frontends use different domains. The API's bearer-token routes do not rely on cookie-based CSRF. Supabase owns LMS data and uploaded files; do not rely on Vercel's local filesystem or SQLite for persistent data.

After deployment, verify `/`, `/api/health/`, and `/api/docs/`, then test authenticated calls from each frontend origin. Run and verify all SQL migrations against the same Supabase project before directing production traffic.

### Upload size note

Vercel Functions limit request bodies to 4.5 MB by default. This is smaller than the API's 5 MB image and 100 MB resource limits, so uploads routed through Django can be rejected by Vercel before the API receives them. For large resources, upload directly from the authenticated frontend to Supabase Storage using narrowly scoped Storage policies or signed upload URLs. Do not raise a server limit to claim support for requests Vercel rejects upstream.

## Deploy to Cloudflare Containers

The Cloudflare deployment runs this Django API in a Linux container behind a Cloudflare Worker. Cloudflare Containers require a Workers Paid plan. The initial Worker routes to one `basic` container instance; size and scaling should be reviewed against real traffic.

Install Node.js, npm, and Docker Desktop, start Docker, and set the public hostnames and frontend origins in `wrangler.jsonc` before deploying:

- Keep `container` in `DJANGO_ALLOWED_HOSTS` for the internal readiness check. `.workers.dev` is already allowed; add any custom API hostname.
- Set `CORS_ALLOWED_ORIGINS` and `CSRF_TRUSTED_ORIGINS` to the actual Student, Tutor, and Admin frontend origins.

From the repository root, install Wrangler and deploy the Worker and container image:

```sh
npm install
npx wrangler login
npm run deploy
```

After the first deploy, add the runtime secrets through Wrangler prompts; do not put their values in `wrangler.jsonc`, a committed file, or chat:

```sh
npx wrangler secret put DJANGO_SECRET_KEY
npx wrangler secret put SUPABASE_URL
npx wrangler secret put SUPABASE_ANON_KEY
```

The Worker passes those secrets to the container at startup. The container needs outbound Internet access to reach Supabase. For local `wrangler dev`, use an ignored `.dev.vars` file for those same secrets. The Docker build excludes `.env`, `.dev.vars`, and the local SQLite database. Django static files are collected into the image and served by WhiteNoise. The Django SQLite database is ephemeral container-local storage; it is not used for LMS records, which remain in Supabase.

After the first deployment, allow time for Cloudflare to provision the container, then verify `/api/health/`, `/api/ready/`, `/api/docs/`, and `/static/lms_api/api_docs.css`. Configure the Worker custom domain in Cloudflare after verifying its `workers.dev` URL.
