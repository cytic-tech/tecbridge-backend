# Techbridge LMS API

This Django API uses Supabase Auth for identity and Supabase PostgREST for data. It deliberately uses the Supabase anon key plus each caller's bearer token; do not put a Supabase service-role key in the application.

## Setup

1. For a new Supabase project, apply the migrations in `supabase/migrations/` in filename order using the SQL Editor, or run `supabase db push` after linking the CLI. If the initial schema is already installed, apply the remaining migrations only. Do not rerun the initial schema over existing tables.
2. New Supabase Auth accounts receive the `Student` role by default; signups through the Tutor app receive the `Tutor` role. Admin access remains assigned through a trusted process. Supabase Auth owns passwords; this API never reads or stores `users.password_hash`. Workflow grants and policies are scoped by role, course assignment, or student enrollment.
3. Install dependencies with `python -m pip install -r requirements.txt`.
4. Run `run_api.bat`. It creates `.env` from `.env.example` if needed, checks dependencies, and starts the local server. Review `.env` for your Supabase URL and anon/publishable key. Never expose a service-role key.

Open `http://127.0.0.1:8000/` for the API index or `http://127.0.0.1:8000/api/docs/` for the styled HTML/CSS API reference. See [API.md](API.md) for the text reference and smoke tests.
