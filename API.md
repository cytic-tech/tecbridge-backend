# Techbridge API
Detailed reference for the Django API backed by Supabase. The visually styled version is served at `/api/docs/` by `lms_api/templates/lms_api/api_docs.html` and `lms_api/static/lms_api/api_docs.css`. The API covers course content, progress, quizzes, assignments, community features, certificates, XP, and student, tutor, and admin analytics.

## 1. Start locally

1. For a brand-new Supabase project, run `supabase/all_migrations_combined.sql` once in the Supabase SQL Editor, then run `supabase/migrations/20261231050000_course_withdrawal.sql`, `supabase/migrations/20261231060000_public_tutor_avatar_from_auth_metadata.sql`, and `supabase/migrations/20261231070000_ignore_withdrawn_student_analytics.sql` to apply the latest withdrawal cleanup, public tutor-avatar behavior, and withdrawn-course analytics fix. Do not run the combined file on an existing database or alongside the full set of individual migrations. For an existing database, use only migrations verified as not yet applied. Apply this setup to the same Supabase project configured by the Tutor app's `VITE_SUPABASE_URL` and the backend's `SUPABASE_URL`. Existing unfinished enrollments receive a fresh timeframe and an equal-length extension when the timetable migration is applied.
2. Install local development dependencies with `.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt`. Double-click `run_api.bat`, or run it from Command Prompt. On first run it creates `.env` from `.env.example`. Check that `.env` has the correct `SUPABASE_URL` and `SUPABASE_ANON_KEY`.
3. The batch file checks the Django setup and starts the server at `http://127.0.0.1:8002` by default. Change `LMS_API_PORT` in `.env` if that port is in use. It sets `DJANGO_DEBUG=true` for local development and creates a temporary Django secret if the example placeholder is unchanged.
4. Open another terminal or an API client to send requests. Press Ctrl+C in the server window to stop it.

For existing Supabase databases, apply `supabase/migrations/20261231000000_course_pending_approval_status.sql`, `supabase/migrations/20261231010000_course_review_direct_approval.sql`, `supabase/migrations/20261231020000_course_approval_once.sql`, `supabase/migrations/20261231030000_certificate_assessment_gate.sql`, `supabase/migrations/20261231040000_assignment_lesson_link.sql`, `supabase/migrations/20261231050000_course_withdrawal.sql`, `supabase/migrations/20261231060000_public_tutor_avatar_from_auth_metadata.sql`, and `supabase/migrations/20261231070000_ignore_withdrawn_student_analytics.sql` after the course review lifecycle migration. These allow tutor submissions to use `Pending Approval`, direct Admin approval, republishing previously approved courses without a second review, ensure certificates are issued only after required assessments are passed, let assignments be linked to a lesson, let learners withdraw while removing course progress and contributions, expose tutor avatar URLs stored in profile/Auth metadata, and exclude withdrawn courses from student analytics. Discussion forum content and payment records are retained; withdrawal does not automatically refund a payment. Students can continue learning while an assignment is being graded; passing the final required assessment then completes the enrollment and allows automatic certificate issuance.

Before deploying tutor lesson creation or editing, also ensure `supabase/migrations/20261230150000_lesson_comments_enabled.sql` has been applied. The lesson API reads and writes `comments_enabled`; if the column is missing from the Supabase schema cache, lesson requests fail.

The batch file uses the existing `.venv\Scripts\python.exe`. If it is missing, open Command Prompt in the project directory and run:

```bat
py -3 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
```

Use Python 3.12 or newer. `.env` is ignored by Git; do not commit it. The API only needs Supabase's anon/publishable key, never the service-role key.

With `DJANGO_DEBUG=true`, the Django Debug Toolbar is enabled for local HTML responses. Its SQL panel shows Django's SQLite activity, not Supabase queries. API requests also log `API PERF` summaries and return debug-only timing headers with Django SQL query count/time, total request time, PostgREST call count/time, remaining request time outside those calls, and slowest operation. Never enable debug mode in deployment.

## 2. Base URL and formats

| Environment | Base URL |
| --- | --- |
| Local development | `http://127.0.0.1:8002/api` |

- Requests and responses use JSON unless noted; file upload routes use `multipart/form-data`.
- Include the trailing slash shown in each route.
- Authenticated requests use `Authorization: Bearer <Supabase access token>`.
- Django API routes authenticate state-changing requests with that bearer token and are exempt from cookie-based CSRF checks; Django admin remains CSRF-protected.
- UUID path and body values must be valid UUIDs.
- Timestamps are ISO-8601 strings from PostgreSQL.
- UUID and timestamp values returned by PostgREST are JSON strings.

## 3. Authentication and roles

The client signs in or signs up with Supabase Auth and sends its access token to this API. PostgREST validates the signed access token and database functions/RLS enforce identity and roles. The API avoids a separate Supabase Auth user lookup on every request.

The Auth trigger migration creates a `public.users` profile after Supabase Auth creates an account. New profiles receive the `Student` role by default. If signup user metadata sets `role` to `Tutor` (case-insensitive), the profile receives the `Tutor` role; the Tutor app sends this metadata. Other role values, including `Admin`, default to `Student`. The trigger only runs for new Auth users, so applying it does not change existing profiles. It also reads optional `first_name` and `second_name` from user metadata. Profiles do not contain a password hash; Supabase Auth owns passwords.

The Admin portal uses Supabase Auth for signup and login. A signup requesting `role: "Admin"` is recorded as a pending request, but the profile remains `Student` and cannot use Admin-only APIs until an existing Admin approves it. Approval atomically changes the profile role to `Admin`; user-supplied metadata can never grant Admin access by itself.

### Sign-up and email confirmation

Account creation, sign-in, and confirmation emails are handled by Supabase Auth, not this Django API. A student must sign up through Supabase Auth before password login can succeed; inserting a row into `public.users` alone does not create an Auth account. When email confirmation is enabled, the user must follow the confirmation link before signing in.

For reliable confirmation:

- In Supabase Auth URL settings, allow each production callback URL: `https://<student-portal>/verify-email`, `https://<tutor-portal>/verify-email`, and `https://<admin-portal>/verify-email`. Also allow their local development equivalents.
- The Student, Tutor, and Admin portals show a custom check-your-email state, support resending the confirmation email, and return users to a branded verification page.
- In Supabase Auth > Email Templates > Confirm signup, customize the email HTML as desired and keep the `{{ .ConfirmationURL }}` link so Supabase can verify the token and redirect to the portal callback.
- For production delivery, configure a verified sender and SMTP provider, and test the confirmation email delivery and spam handling.
- Keep email confirmation enabled in production. New signups receive the `Student` role by default; Tutor signups request `role: "Tutor"`; Admin signups request approval with `role: "Admin"` and remain Students until an existing Admin approves them.

The Admin portal can use the same Supabase Auth signup and password-login calls shown below. Request Admin approval by setting `role: "Admin"` in signup metadata:

```ts
const { data, error } = await supabase.auth.signUp({
  email,
  password,
  options: {
    data: { first_name, second_name, role: "Admin" },
    emailRedirectTo: `${window.location.origin}/verify-email`,
  },
});
if (error) throw error;
// Show the confirmation/pending-approval state; this is not an Admin session.
```

After email confirmation, the applicant can sign in normally. `/me/` reports `admin_signup_status: "pending"` and `role: "Student"` until an existing Admin approves the request. The Admin portal lists requests from `GET /admin/signup-requests/` and approves one with `POST /admin/signup-requests/{user_id}/approve/`. The applicant's existing session then reflects the new role on subsequent API requests.

#### Frontend Auth flow (Supabase JS)

The Supabase URL and anon/publishable key belong in the frontend's public configuration; never put the service-role key in the browser. The following uses the official Supabase JS client:

```ts
const redirectTo = `${window.location.origin}/verify-email`;

const { data, error } = await supabase.auth.signUp({
  email,
  password,
  options: {
    data: { first_name, second_name },
    emailRedirectTo: redirectTo,
  },
});
if (error) throw error;
if (!data.session) {
  // Email confirmation is enabled: show “check your email”.
}
```

The custom portal callback verifies the returned access token, establishes a session, and shows a branded success or expired-link page. With the Supabase JS client, allow the same `/verify-email` URL and let the client process the returned session before navigating into the portal.

For applications that prefer an explicit sign-in after confirmation, use:

```ts
const { data, error } = await supabase.auth.signInWithPassword({
  email,
  password,
});
if (error) throw error;
const accessToken = data.session.access_token;
```

Offer confirmation resend and password recovery through Supabase Auth, not Django:

```ts
await supabase.auth.resend({
  type: 'signup',
  email,
  options: { emailRedirectTo: redirectTo },
});

await supabase.auth.resetPasswordForEmail(email, {
  redirectTo: `${window.location.origin}/auth/reset-password`,
});
```

After the recovery link returns to the app, update the password and sign out with:

```ts
const { error } = await supabase.auth.updateUser({ password: newPassword });
if (error) throw error;

const { error: signOutError } = await supabase.auth.signOut();
if (signOutError) throw signOutError;
```

Use the SDK's returned `error` for UI feedback. With confirmation enabled, signup may return a user with `session: null`; don't treat that as a completed login. A password-login `400` such as “Invalid login credentials” is a Supabase Auth error, not an API response: first confirm the account exists in the same Supabase project, the confirmation link was completed, and the email/password are correct. Supabase owns refresh-token/session persistence; use its current session token for API calls.

```ts
const { data: { session } } = await supabase.auth.getSession();
if (!session) throw new Error('Sign-in is required');

const response = await fetch(`${API_BASE_URL}/me/`, {
  headers: { Authorization: `Bearer ${session.access_token}` },
});
const body = await response.json();
if (!response.ok) throw new Error(body.error ?? 'API request failed');
```

`API_BASE_URL` includes `/api`, for example `http://127.0.0.1:8002/api`. The bearer token is the Supabase **access token**, not the anon key or refresh token. Supabase Auth errors have Supabase's response shape; Django API errors use `{"error":"..."}`.

#### API scope and browser integration limits

- `GET /me/` reads the caller's profile. Tutors update their public name, biography, expertise, and credentials through `PATCH /me/tutor-profile/`; CV uploads remain private and are available only to the Tutor and Admins. `POST /uploads/profile-image/` updates only the caller's avatar. `GET /admin/users/` is an Admin-only directory with role filtering, bounded search, and pagination. Admin signup requests are listed at `GET /admin/signup-requests/` and approved through `POST /admin/signup-requests/{user_id}/approve/`. Admins can also change another user's role with `PATCH /admin/users/{user_id}/role/`; database checks prevent self-demotion and demotion of the last Admin. New Auth accounts become `Student` by default; Tutor app signups become `Tutor`; Admin signup requests stay `Student` until approved.
- There is no Django signup, login, logout, confirmation, or password-reset endpoint. Use Supabase Auth directly.
- `POST /uploads/profile-image/` stores the caller's image in `Profile_Images` and updates their own avatar. Course staff upload lesson/note files to `Resources`; private resource URLs are issued to enrolled students, course staff, and Tutors learning from published courses.
- Browser requests from other origins are restricted to `CORS_ALLOWED_ORIGINS`, a comma-separated list of exact frontend origins including the scheme and no trailing slash. Configure the deployed Landing, Student, Tutor, and Admin origins in the hosting environment. Django Admin cookie requests may also require `CSRF_TRUSTED_ORIGINS`. Supabase Auth requests go directly to Supabase and are separate from Django CORS.

| Caller | Available access |
| --- | --- |
| Anonymous | Health check; published course and learning-content browsing; course forums and discussions |
| Student | Own profile, enrollment, progress, quiz attempts, certificates, XP, payment history, and analytics; participates in enrolled courses |
| Tutor | Browse published courses and participate in their forums; enroll as a learner and track progress/quiz attempts only in another Tutor's published course; configure their MakyPay payout destination; manage their own course content, assessments, submissions, forums, and certificates; view analytics for their courses |
| Admin | Read the bounded user directory; create and manage courses; configure the platform course-sale commission; enroll as a learner in any published course and track learner progress; manage course content, assessments, submissions, forums, and certificates; view platform statistics and analytics |

Users can self-register for the Tutor role by submitting `role: "Tutor"` in Supabase Auth signup metadata; the Tutor app does this by default. Admin signup metadata only creates a pending request; only an existing authenticated Admin can approve that request and grant the Admin role. Role changes are recorded in the Admin audit log. All workflow requests use the caller's access token, and Supabase RLS remains active. Quiz answer keys are never selectable by client roles; quiz grading and completion XP run through restricted database functions.

## 4. Endpoints

### `GET /` and `GET /api/`

Returns an API index with the documentation URL and available routes. The root path is a convenience for opening the server in a browser.

**Authentication:** none.

**Success `200`:** includes `service`, `status`, `documentation`, and an `endpoints` array.

### `GET /api/docs/`

Returns the styled HTML API reference.

**Authentication:** none.

### `GET /health/`

Returns process health. This endpoint does not test the Supabase connection.

**Authentication:** none.

**Success `200`:**

```json
{
  "status": "ok"
}
```

### `GET /courses/`

Lists up to 50 courses, newest first. Row-level security exposes published courses to everyone, a Tutor's own unpublished courses to that Tutor, and all courses to Admins. Each course includes `avg_rating` (0 when unrated) and `total_reviews`. The optional `status` filter accepts one or more valid course statuses separated by `|`; row-level security still controls which matching rows the caller can see.

**Authentication:** optional. Authenticated requests use the caller's Supabase token, and course visibility is enforced by Supabase row-level security.

**Success `200`:**

```json
{
  "results": [
    {
      "id": "5b44c52f-8ca0-41bd-a13a-1198041d5099",
      "title": "Introduction to Python",
      "slug": "introduction-to-python",
      "summary": "Learn the fundamentals.",
      "description": "A beginner course.",
      "level": "Fundamental",
      "instructor_id": "bdc2048e-0890-4b79-9bf7-26d479f17450",
      "status": "Published",
      "category_id": null,
      "price": 0,
      "currency": null,
      "avg_rating": 0,
      "total_reviews": 0,
      "outcomes": ["Understand the fundamentals."],
      "requirements": ["Basic computer skills."],
      "thumbnail_url": null,
      "created_at": "2026-11-25T10:00:00+00:00",
      "updated_at": "2026-11-25T10:00:00+00:00"
    }
  ]
}
```

An empty catalog returns `"results": []`.

### `GET /features/learning-paths/`

Lists published learning paths, ordered with featured paths first and then by
position. Each path includes its ordered, currently published courses and a
`course_count`. Draft paths and draft courses are not returned.

**Authentication:** optional. Supabase row-level security limits the response
to published paths and courses.

**Success `200`:** `{"results": [{"id": "...", "slug": "...", "title": "...",
"description": "...", "summary": "...", "category": "...", "duration": "...",
"level": "...", "featured": true, "skills": [], "position": 0,
"courses": [{"id": "...", "title": "...", "slug": "...", "summary": "...",
"level": "..."}], "course_count": 1}]}`

An empty collection returns `"results": []`.

### `GET /features/learning-paths/{slug}/`

Returns one published path with the same course fields as the list endpoint.
An unpublished or unknown slug returns `404`.

Learning paths are authored directly in Supabase; the
`20261218040000_learning_paths.sql` migration creates the path and ordered
course-link tables. Only published paths are readable through the API.

### `POST /courses/`

Creates a course. The authenticated profile must have the `Tutor` or `Admin` role. A tutor is assigned as the instructor automatically. Admins may optionally set `instructor_id`.

**Authentication:** tutor or admin.

**Required request fields:** `title`, `slug`, `summary`, `description`, `level`.

| Field | Type | Details |
| --- | --- | --- |
| `title` | string | Required; non-empty |
| `slug` | string | Required; unique |
| `summary` | string | Required; non-empty |
| `description` | string | Required; non-empty |
| `level` | string | `General`, `Fundamental`, `Intermediate`, or `Advanced` |
| `status` | string | Optional; `Draft`, `Published`, or `Cancelled`; defaults to `Draft` |
| `category_id` | UUID or `null` | Optional; must reference an existing category |
| `price` | integer | Optional; non-negative; defaults to `0` |
| `currency` | string or `null` | Optional |
| `outcomes` | array of strings | Optional learning outcomes; defaults to `[]` |
| `requirements` | array of strings | Optional course requirements; defaults to `[]` |
| `thumbnail_url` | string or `null` | Optional public image URL; maximum 2048 characters. Tutors can upload one after creating the course. |
| `certificate` | boolean | Optional; enables automatic certificate issuance after every course lesson is completed; defaults to `false` |
| `certificate_template` | string | Optional; must be `techbridge-achievement`. TechBridge has one fixed certificate design. |
| `certificate_price` | integer | Optional; `0` or UGX 500–10,000,000. For free courses, a positive value is the certificate download fee; paid courses include the certificate in the course price. |
| `language` | string | Optional; language of instruction, defaults to `English`; up to 100 characters. |
| `timeframe_days` | integer | Optional; 1–3650 days, defaults to 30. Unfinished learners get one additional period of equal length. |
| `weekly_plan` | array | Optional weekly plan; each item contains sequential `week_number`, non-empty `title` and `focus`, and `tasks` (each task has a unique UUID `id` and non-empty `title`). A task may also include `module_id`, or both `module_id` and `lesson_id`; references must belong to this course and the lesson must belong to the selected module. Set curriculum links using `PATCH` after creating the course and curriculum. |
| `instructor_id` | UUID | Admin only; defaults to the admin's profile ID |

**Example request:**

```json
{
  "title": "Introduction to Python",
  "slug": "introduction-to-python",
  "summary": "Learn the fundamentals.",
  "description": "A beginner course covering core Python concepts.",
  "level": "General",
  "status": "Draft",
  "price": 0,
  "currency": "USD",
  "outcomes": ["Understand the fundamentals."],
  "requirements": ["Basic computer skills."],
  "timeframe_days": 90,
  "weekly_plan": [
    {
      "week_number": 1,
      "title": "Python foundations",
      "focus": "Set up tools and learn core syntax",
      "tasks": [
        {
          "id": "30f72f34-310d-4c73-b259-a3103676ca2c",
          "title": "Install Python and run a first program"
        }
      ]
    }
  ]
}
```

**Success `201`:** `{"course": { ...course fields... }}`.
Each item in `outcomes` and `requirements` must be a string. These fields are
also accepted by `PATCH /courses/{course_id}/`.

### `GET /courses/{course_id}/`

Returns one published course. Authenticated Tutors can read published courses and their own unpublished courses; admins can read unpublished courses. Other callers receive `404` for unpublished or inaccessible courses.

**Authentication:** optional.

**Success `200`:** `{"course": { ...course fields... }}`.

Course list and detail responses also include `avg_rating` (0 when unrated) and
`total_reviews` (the number of student ratings). Course detail responses include
`rating_notes`, containing anonymous notes on published courses.

### `GET /courses/{course_id}/rating/`

Returns the course's aggregate rating and the authenticated student's own rating
and eligibility to submit one.

**Authentication:** student.

**Success `200`:** returns the aggregate, the caller's own rating/note, eligibility, and anonymous notes on published courses:
`{"avg_rating": 4.5, "total_reviews": 2, "my_rating": 5, "my_note": "Helpful course.", "can_rate": true, "notes": [{"rating": 5, "note": "Helpful course.", "created_at": "..."}]}`.

### `POST /courses/{course_id}/rating/`

Creates or updates the authenticated student's single 1–5 star rating for the
course. Only students with an unexpired enrollment or a completed enrollment can
rate. An optional note of up to 1000 characters is displayed publicly without
the student's identity.

**Authentication:** enrolled student.

**Request:** `{"rating": 5, "note": "Helpful course."}`. The `note` field may
be omitted, empty, or `null`; omitting it during an update preserves the
existing note, while an empty or `null` value clears it.

**Success `200`:** returns the same rating summary as the GET endpoint.

### `GET /courses/{course_id}/instructor/`

Returns the instructor for a published course. The public response includes only `id`, `first_name`, `second_name`, `avatar`, `country`, `socials`, and `bio`; email and phone are never returned. Returns `404` when the course is not published or has no instructor.

**Authentication:** none.

**Success `200`:** `{"instructor": {"id": "...", "first_name": "...", "second_name": "...", "avatar": "...", "country": "...", "socials": {}, "bio": "..."}}`.

### `PATCH, DELETE /courses/{course_id}/`

PATCH updates an existing course. Tutors can update only courses assigned to them; admins can update any course. Only the course fields listed for creation are accepted; `id`, timestamps, and tutor `instructor_id` cannot be supplied by a tutor. Supplied `title`, `slug`, `summary`, and `description` values must be non-empty. `outcomes` and `requirements`, when supplied, must be arrays of strings. The server updates `updated_at`. Set `certificate` and `certificate_template` per course; when enabled, the database issues a certificate only after the learner completes every lesson and passes every quiz and required assignment.

**Authentication:** tutor or admin.

**Request:** a JSON object containing at least one editable field, for example:

```json
{
  "status": "Published",
  "summary": "Updated course summary."
}
```

**Success `200`:** `{"course": { ...updated course fields... }}`.

DELETE removes an empty course. The assigned Tutor or an Admin can delete it only
when it has no enrollments, payment records, certificates, or review history;
the database checks this atomically and rejects deletion with `409` if history
exists.

**Authentication:** assigned tutor or admin.

**Success `200`:** `{"deleted": true, "course_id": "..."}`.

### `GET, POST /courses/{course_id}/reviews/`

Returns course-review history or records a workflow action. The assigned Tutor can submit their course for its first approval with `{"action":"submit"}`. Admins can approve directly, optionally including a rubric, or request changes with non-empty feedback (up to 3000 characters). After the first approval, republishing does not require another review. Approval publishes the course; requesting changes returns it to Draft. Tutors can read their own course history; Admins can read and review any course.

**Authentication:** Tutor or Admin.

**Success `200`:** GET returns `{"results":[...]}`; POST returns `{"course":{...},"review":{...}}`.

### `POST /courses/{course_id}/thumbnail/`

Uploads a JPG/JPEG, PNG, or WebP thumbnail (maximum 5 MB) for an existing course. The course's assigned tutor or an Admin may upload it. The image is stored in the public `Course_Thumbnails` bucket, and the course's `thumbnail_url` is updated.

**Authentication:** tutor assigned to the course or Admin.

**Request:** `multipart/form-data` with a `file` field.

**Success `200`:** `{"course": { ...updated course fields... }}`.

### `GET /me/`

Returns the caller's own profile. The response includes `id`, `first_name`, `second_name`, `email`, `phone`, `country`, `socials`, `role`, `avatar`, `bio`, `area_of_expertise`, `academic_credentials`, and `cv_url`; `admin_signup_status` is also included and is `pending` while an Admin signup awaits approval. It does not expose a password hash or date of birth.

**Authentication:** any authenticated profile.

**Success `200`:**

```json
{
  "profile": {
    "id": "bdc2048e-0890-4b79-9bf7-26d479f17450",
    "first_name": "Amina",
    "second_name": "Example",
    "email": "amina@example.test",
    "phone": null,
    "country": null,
    "socials": {},
    "role": "Student",
    "admin_signup_status": "not_requested",
    "avatar": null,
    "bio": ""
  }
}
```

### `PATCH /me/tutor-profile/`

Updates the signed-in Tutor's own profile. Supported fields are `first_name`, `second_name`, `bio`, `area_of_expertise`, `academic_credentials`, and `cv_url`; send one or more strings. Tutor CV PDFs are stored in the private `Tutor_CVs` bucket (maximum 10 MB) and are not exposed through public course profiles. Student-visible public course profiles exclude email and phone.

**Authentication:** Tutor.

**Success `200`:** `{"profile": { ...updated public profile fields... }}`.

### `GET, POST, DELETE /me/tutor-cv/`

Tutors manage their own private CV. GET returns a short-lived `download_url` when a CV exists; POST accepts a PDF upload up to 10 MB; DELETE removes the CV reference and stored object. Admins may use GET with a `tutor_id` query parameter to receive temporary access to a tutor CV. Public course and instructor responses do not include CV references.

**Authentication:** Tutor; Admin for GET only.

### `GET /enrollments/`

Lists enrollments newest first. Students see their own enrollments; tutors see
enrollments for courses assigned to them and their own learner enrollments;
admins can see all enrollments. Students and Tutors receive only their latest
learner attempt for each course, including `status`
(`Active`, `Extension`, `Expired`, or `Completed`), `attempt_number`,
`starts_at`, `timeframe_days`, `original_deadline_at`, `expires_at`,
the released portion of the snapshotted `weekly_plan`, `weekly_plan_total_weeks`,
and `completed_task_ids`. Week 1 is available on enrollment; one additional
week unlocks every seven days from `starts_at`. Future weeks are omitted until
they unlock, and tasks from locked weeks cannot be updated. Active unfinished
enrollments follow changes to the course timeframe; completed and expired
attempts retain their saved deadlines. An active enrollment with an empty plan
snapshot is populated when the course plan is available.
Completed enrollments include `completion_timing` (`early`, `on_time`, or `late`)
and `completion_duration_days`, measured against `starts_at + timeframe_days`.
Timing is reported separately and does not change numeric assessment scores.

**Authentication:** student, tutor, or admin.

**Optional query:** `course_id` limits results to one course.

**Success `200`:** `{"results": [ ...enrollment records... ]}`.

### `POST /enrollments/`

Enrolls the authenticated Student, Tutor, or Admin in a published free course.
Tutors may enroll only in courses owned by another Tutor; Admins may enroll in
any published course. The user ID is taken from the verified profile, not from
the request body. An active or completed enrollment is rejected; an unfinished
expired attempt can be restarted as a new attempt. Paid courses must be purchased
through MakyPay first; both the API and database reject direct enrollment in a
paid course.

**Authentication:** student, tutor, or admin.

**Request:**

```json
{
  "course_id": "5b44c52f-8ca0-41bd-a13a-1198041d5099"
}
```

No other request fields are accepted.

**Success `201`:** `{"enrollment": { ...enrollment record... }}`.

### `POST /payments/makypay/`

creates a MakyPay collection for a published course payment and splits the
amount between TechBridge and the tutor using the commission rate captured when
the order is created. The MakyPay collection fee is charged on top to the
customer. An optional `purpose` is `course` (default) or `certificate`. Course
payments grant enrollment after server verification; certificate payments are
available only after completion of a free certificate course. A paid course
purchase includes its certificate. A successful card request returns a MakyPay
`redirect_url`; mobile money returns a payment reference for status checks.

**Authentication:** Student, Tutor, or Admin who may learn from the course.

**Request (mobile money):**

```json
{
  "course_id": "5b44c52f-8ca0-41bd-a13a-1198041d5099",
  "method": "mobile_money",
  "phone_number": "+256772123456"
}
```

Add `"purpose": "certificate"` for certificate checkout; omit it or send
`"purpose": "course"` to pay for enrollment. Certificate checkout is only valid
for an issued certificate on a completed free course with a tutor-set fee.
**Request (card):** `course_id`, `"method": "card"`, and the payer `email`;
the optional `purpose` applies to either payment type.
Card payments are limited by MakyPay to UGX 100,000 per payment unless the
provider has approved a higher limit. The current API enforces the documented
default limit. MakyPay currently accepts course prices in UGX 500–10,000,000.

**Success `201`:** `{"payment": {"reference": "...", "status": "processing",
"amount": 10000, "currency": "UGX", "method": "mobile_money"},
"redirect_url": null}`. The amount is the course price before the gateway fee.

### `GET /payments/history/`

Returns up to 100 of the caller's own course payment records, newest first.
Only the verified MakyPay callback can set a payment to completed.

**Authentication:** Student, Tutor, or Admin.

### `GET /payments/{reference}/status/`

Returns the caller's payment status. While a payment is pending, the API asks
MakyPay for its latest transaction state and requests server-side verification
before reporting the order as completed.

**Authentication:** Student, Tutor, or Admin who created the payment.

### `GET, PUT /admin/payments/settings/`

Admin-only commission settings. `GET` returns the current `commission_percent`;
`PUT` accepts `{"commission_percent": 20}` with an integer from 0 to 100. The
database default is 20%. Changes apply to new orders and are written to the
Admin audit log; existing orders retain their saved commission split.

### `GET, PUT /tutor/payment-destination/`

Tutor-only payout setup. `GET` returns whether a destination is configured, its
settlement method, and only the last four digits. `PUT` accepts one of:

- `{"settlement_method":"merchant","merchant_account_no":"100123456789"}`
- `{"settlement_method":"mobile_money","phone_number":"+256772123456"}`
- `{"settlement_method":"bank","bank_code":"...","account_number":"...","account_name":"..."}`

Mobile-money and bank details are sent to MakyPay to create a sub-account; the
LMS stores only its MakyPay destination ID and a masked suffix.

### `PATCH /enrollments/{enrollment_id}/tasks/{task_id}/`

Marks one task in the enrollment's snapshotted weekly plan complete or
incomplete. The task UUID must belong to that enrollment, and an expired
attempt cannot be changed. Tasks linked to a module or lesson are completed
automatically from lesson progress and cannot be manually changed.

**Authentication:** an enrolled Student, Tutor, or Admin learner.

**Request:** `{"completed": true}` (or `false` to uncheck).

**Success `200`:** `{"task_progress": {"enrollment_id": "...", "task_id": "...", "completed": true, "completed_at": "..."}}`.

## 5. Error responses

API errors use `{"error": "message"}`. Django's `Allow` response header identifies supported methods for `405`.

| Status | Meaning |
| --- | --- |
| `400` | Invalid JSON, unsupported fields, invalid UUID, or field validation failure |
| `401` | Missing, invalid, or expired bearer token |
| `403` | Profile missing or role is not permitted |
| `404` | Course does not exist, is unpublished for this caller, or is inaccessible |
| `405` | HTTP method is not supported on the route |
| `409` | Duplicate enrollment or another unique-value conflict |
| `402` | A paid course requires a completed MakyPay purchase before enrollment |
| `413` | Uploaded file exceeds the configured size limit |
| `415` | Uploaded file type is not supported |
| `502` | Supabase/PostgREST request failed |
| `503` | Supabase URL or anon key is not configured |

## 6. PowerShell smoke tests

With `run_api.bat` running, test the server and public Supabase query:

```powershell
Invoke-RestMethod http://127.0.0.1:8002/api/health/
Invoke-RestMethod http://127.0.0.1:8002/api/courses/
```

### Obtain an access token

Create a test account through your app or Supabase Auth. For direct sign-up from PowerShell, fill in your project URL and anon/publishable key (not the service-role key):

```powershell
$supabaseUrl = "https://your-project-ref.supabase.co"
$anonKey = "your-anon-or-publishable-key"
$signupBody = @{
  email = "student@example.test"
  password = "Use-a-strong-test-password"
  data = @{ first_name = "Test"; second_name = "Student" }
} | ConvertTo-Json -Depth 4

$signup = Invoke-RestMethod -Method Post `
  -Uri "$supabaseUrl/auth/v1/signup" `
  -Headers @{ apikey = $anonKey } `
  -ContentType "application/json" `
  -Body $signupBody
```

If Supabase requires email confirmation, confirm the account first. Then sign in to receive an access token:

```powershell
$loginBody = @{
  email = "student@example.test"
  password = "Use-a-strong-test-password"
} | ConvertTo-Json

$session = Invoke-RestMethod -Method Post `
  -Uri "$supabaseUrl/auth/v1/token?grant_type=password" `
  -Headers @{ apikey = $anonKey } `
  -ContentType "application/json" `
  -Body $loginBody
$token = $session.access_token
```

New accounts receive the `Student` role by default via the migration's Auth trigger. Sign up through the Tutor app to create an account with the `Tutor` role. Admin signups must be approved by an existing Admin before the profile becomes `Admin`.

### Call authenticated endpoints

Use the access token obtained above:

```powershell
$headers = @{ Authorization = "Bearer $token" }
Invoke-RestMethod http://127.0.0.1:8002/api/me/ -Headers $headers
Invoke-RestMethod http://127.0.0.1:8002/api/enrollments/ -Headers $headers
```

For enrollment, use the same headers and send a course ID:

```powershell
$body = @{ course_id = "PUBLISHED_COURSE_UUID" } | ConvertTo-Json
Invoke-RestMethod -Method Post `
  -Uri http://127.0.0.1:8002/api/enrollments/ `
  -Headers $headers `
  -ContentType "application/json" `
  -Body $body
```

For course authoring, sign in with a `Tutor` or `Admin` profile, then `POST /api/courses/` with the example JSON shown above. A course must be `Published` before learners can enroll in it. Tutor submissions enter `Pending Approval`; only an Admin review decision can publish them for the first time. After approval, tutors may edit and republish without another review. Course language defaults to English. Apply the relevant unapplied migrations, including `20261229000000_certificate_fees_word_lessons.sql`, `20261229010000_course_language_tutor_profiles.sql`, `20261229040000_course_review_lifecycle.sql`, `20261230150000_lesson_comments_enabled.sql`, `20261231000000_course_pending_approval_status.sql`, `20261231010000_course_review_direct_approval.sql`, `20261231020000_course_approval_once.sql`, and `20261231030000_certificate_assessment_gate.sql`.

### Certificate branding

| Endpoint | Method | Authentication | Description |
| --- | --- | --- | --- |
| `/api/certificate-branding/` | GET | Public | Read the logo URL, slogan, signature URL, and certification signatory details used on all certificates. |
| `/api/certificate-branding/` | PUT | Admin | Update `company_slogan`, `signatory_name`, and `signatory_title`. |
| `/api/admin/certificate-branding/assets/` | POST | Admin | Upload a `logo` or `signature` image using multipart fields `asset_type` and `file`. Logos use the profiles storage bucket and accept JPEG, PNG, or WebP; signatures must be PNG. Both are limited to 5 MB. |

## 7. Learning content and assessments

The routes below use bearer authentication unless marked public. Tutors can mutate content only for courses where their profile is the instructor; admins can create and manage all courses. Students must be enrolled to access course learning content. Tutors can enroll as learners in another Tutor's published course; Admins can enroll in any published course. Learner progress, lesson completion, and quiz attempts require that enrollment. Course owners retain staff access but cannot submit learner activities in their own courses.

| Route | Methods | Access and behavior |
| --- | --- | --- |
| `/categories/` | GET, POST | Public category list; Admin creates categories. |
| `/categories/{category_id}/` | PATCH, DELETE | Admin only. |
| `/courses/{course_id}/` | GET, PATCH, DELETE | Read/update a course; assigned Tutor or Admin deletes only courses without enrollment, payment, certificate, or review history. |
| `/courses/{course_id}/modules/` | GET, POST | Read modules and their lessons in one response for public published courses or enrolled students; course staff create modules. |
| `/courses/{course_id}/reviews/` | GET, POST | Course owner and Admin read history; Tutors submit for first approval; Admins approve directly or request changes. |
| `/courses/{course_id}/instructor/` | GET | Public instructor display information for a published course; excludes email and phone. |
| `/courses/{course_id}/rating/` | GET, POST | Get rating summary and submit/update a 1–5 star rating as an enrolled student. |
| `/courses/{course_id}/thumbnail/` | POST | Assigned tutor or Admin uploads a public course thumbnail. |
| `/modules/{module_id}/` | GET, PATCH, DELETE | Read by course participants; course staff manage. |
| `/modules/{module_id}/resources/` | POST | Course staff upload files to the private `Resources` bucket. |
| `/modules/{module_id}/resources/signed-url/` | POST | Enrolled students, course staff, and Tutors learning from published courses receive a temporary URL for a resource path in that module. |
| `/modules/{module_id}/lessons/` | GET, POST | Ordered lesson list; course staff create lessons. |
| `/lessons/{lesson_id}/` | GET, PATCH, DELETE | Course participants read; course staff manage. |
| `/lessons/{lesson_id}/complete/` | POST | Enrolled Student, Tutor, or Admin learner marks a lesson complete. Repeated calls are idempotent. |
| `/lesson-progress/` | GET | Student, Tutor, or Admin's own lesson progress; optional `course_id` limits results to one course. |
| `/lessons/{lesson_id}/quizzes/` | GET, POST | Course participants read; course staff create. |
| `/quizzes/{quiz_id}/` | GET, PATCH, DELETE | Course participants read; course staff manage. |
| `/quizzes/{quiz_id}/questions/` | GET, POST | Students receive choices without answer keys; course staff author questions. |
| `/questions/{question_id}/` | PATCH, DELETE | Course staff only. |
| `/questions/{question_id}/options/` | PUT | Course staff set answer choices and the correct answer. |
| `/quizzes/{quiz_id}/attempts/start/` | POST | Enrolled learners create a server-timed attempt session. |
| `/quizzes/{quiz_id}/attempts/` | GET, POST | Enrolled learners submit answers and view their own attempts; course staff view course attempts. |

Lesson creation accepts `title`, `position`, and `type` (`Video`, `Audio`, `Text`, `Pdf`, `PPT`, or `Word`), with optional `notes`, `content_url`, and non-negative `xp_value`. Tutors may upload existing PPT/PPTX and DOC/DOCX files in the course builder. Tutors place quizzes on a course lesson; each quiz has a title, objectives, a 1–240 minute limit, and XP value. Quiz questions require `question` and positive `question_no`; set options with `{"answers":["A","B"],"correct_answer":"A"}`. Enrolled learners start through `/quizzes/{quiz_id}/attempts/start/`, then submit `{"attempt_session_id":"SESSION_UUID","answers":{"QUESTION_UUID":"A"}}`. The server enforces the recorded duration, grades immediately, and marks a score of at least **50%** as passed; clients cannot choose the pass mark or access correct answers. Learners must pass lesson quizzes before the lesson can be completed; course completion and certificate issuance also require all assignments to meet their configured pass marks. A passed quiz awards its configured XP once per learner and quiz. Lesson XP is granted once on first completion.

## 8. Assignments, community, and certificates

| Route | Methods | Access and behavior |
| --- | --- | --- |
| `/modules/{module_id}/assignments/` | GET, POST | Course participants read; course staff create assignments. |
| `/assignments/{assignment_id}/` | GET, PATCH, DELETE | Course participants read; course staff manage. |
| `/enrollments/{enrollment_id}/withdraw/` | POST | The enrolled user withdraws their own enrollment. Course progress, ratings, assessments, submissions, lesson comments, certificates, and related XP are removed; forum discussions/posts and payment records are retained. |
| `/assignments/{assignment_id}/submissions/` | GET, POST | Enrolled learners upload/view their own files; staff view all submissions. |
| `/assignment-submissions/{submission_id}/download/` | GET | Submission owner or course staff receive a short-lived signed file URL. |
| `/assignment-submissions/{submission_id}/` | PATCH | Course staff submit a score; the admin-configured assignment-review XP reward is applied transactionally. Clients cannot choose the XP amount. |
| `/courses/{course_id}/forum/` | GET, POST | Participants read; course staff create the course forum. |
| `/forums/{forum_id}/discussions/` | GET, POST | Enrolled students, course staff, and Tutors learning from published courses participate. |
| `/discussions/{discussion_id}/` | GET, PATCH, DELETE | Discussion author or course staff can edit/delete. |
| `/discussions/{discussion_id}/posts/` | GET, POST | Enrolled students, course staff, and Tutors learning from published courses can read and post replies. |
| `/posts/{post_id}/` | PATCH, DELETE | Post author or course staff can edit/delete. |
| `/lessons/{lesson_id}/comments/` | GET, POST | Course participants read; enrolled learners comment when course staff enable comments for the lesson. |
| `/comments/{comment_id}/` | PATCH, DELETE | Comment author or course staff can edit/delete. |
| `/certificates/` | GET, POST | Students list their own; staff list and manually issue certificates. |
| `/certificates/{certificate_id}/download-access/` | GET | Student verifies own certificate access; free courses require completed certificate payment, paid courses include access. |
| `/xp/` | GET | Student, Tutor, or Admin's own paginated XP events and exact all-time total. |
| `/xp/settings/` | GET, PUT | Admin reads and updates XP rewards for lesson completion, course completion, forum posts, and lesson comments. |
| `/analytics/student/classmates/` | GET | Student sees class members and a course leaderboard for courses they share. |
| `/analytics/admin/` | GET | Admin-only platform totals and 12-month user, enrollment, quiz, and certificate activity. |
| `/analytics/admin/tutors/` | GET | Admin-only paginated tutor course, learner, completion, progress, and pending-grading report. |
| `/analytics/admin/students/` | GET | Admin-only paginated student enrollment, learning, quiz, certificate, XP, and latest activity report. |
| `/analytics/admin/at-risk-learners/` | GET | Admin-only current enrollment risks, inactivity, progress, expiry, learner and instructor contact data. |
| `/analytics/admin/courses/` | GET | Admin-only course health, learner progress, quiz outcomes, pending submissions, forum activity, and ratings. |
| `/analytics/admin/pending-work/` | GET | Admin-only ungraded assignment submissions with wait time, priority, learner, course, and instructor IDs. |
| `/admin/audit-logs/` | GET | Admin-only paginated audit history for role, course, grading, certificate, and XP-policy changes. |
| `/admin/users/{user_id}/role/` | PATCH | Admin-only role change for another user; self-demotion and removal of the last Admin are blocked. |
| `/uploads/profile-image/` | POST | Authenticated users upload their own public profile image. |
| `/me/tutor-profile/` | PATCH | Tutor updates own public name, biography, expertise, credentials, or private CV reference. |
| `/me/tutor-cv/` | GET, POST, DELETE | Tutor manages private CV; Admins can request a temporary download URL for a tutor CV. |

Tutors place assignments within a course module, giving each a title, instructions, and optional maximum score. Learners upload supported files directly; submissions are stored privately and only the owner or course staff can get a short-lived signed download URL. Staff grading accepts a `score`; XP is taken from the Admin-configured assignment-review policy and recorded with the grade in one database transaction. Learners may continue through course lessons while an assignment is awaiting grading, but the assignment must meet its pass mark before a certificate can be issued. Staff issuance also requires every lesson to be complete and every quiz to be passed.

Store the resource upload response's `path` in a lesson's `content_url` or notes JSON. Do not persist the temporary `signed_url`; request a fresh URL from `/modules/{module_id}/resources/signed-url/` when the file is displayed.

### Request fields and response contracts

JSON API request bodies are objects. Unknown fields are rejected with `400`; use the exact field names below. File upload routes use `multipart/form-data` with a `file` field. Resource creates return `201`; the lesson-completion action returns `200`. Reads, updates, and successful deletes return `200` (delete body: `{"deleted":true}`). List operations return `{"results":[...]}`; create/read/update operations return the named object shown below.

| Route and method | Request body | Successful response |
| --- | --- | --- |
| `GET /categories/` | None; public, sorted by name | `results[]`: `id`, `name`, `slug`, `description`, `parent_id` (`null` for a main category), `created_at`, `updated_at` |
| `POST /categories/` (Admin) | `name`, `slug` required; `description` optional; `parent_id` optional (must reference a top-level category) | `category` with the category fields above |
| `PATCH /categories/{id}/` (Admin) | One or more of `name`, `slug`, `description`, `parent_id` | `category`; `DELETE` returns `deleted` |
| `POST /uploads/profile-image/` | Multipart `file`: JPG/JPEG, PNG, or WebP; maximum 5 MB | `avatar` public URL and `path`; updates the caller's profile |
| `GET /courses/{id}/modules/` | None | `results[]`: `id`, `title`, `description`, `position`, `course_id`, `created_at`, `updated_at`, and `lessons[]` with lesson fields |
| `GET /courses/{id}/reviews/` | Tutor owner or Admin | `results[]`: `id`, `course_id`, `reviewer_id`, `action`, `rubric` (empty when omitted on approval), `feedback`, `created_at` |
| `GET /courses/{id}/instructor/` | None; published course only | `instructor`: `id`, `first_name`, `second_name`, `full_name`, `avatar`, `country`, `socials`, `bio`, `area_of_expertise`, `academic_credentials`; private CV references are excluded |
| `POST /courses/{id}/modules/` (course staff) | `title` non-empty, `position` integer >= 0; `description` optional (defaults to empty string) | `module` with the module fields above |
| `POST /courses/{id}/thumbnail/` (course staff) | Multipart `file`: JPG/JPEG, PNG, or WebP; maximum 5 MB | Updated `course`, including `thumbnail_url` |
| `GET /modules/{id}/lessons/` | None | `results[]`: `id`, `title`, `position`, `type`, `notes`, `module_id`, `content_url`, `xp_value` |
| `POST /modules/{id}/resources/` (course staff) | Multipart `file`: PDF, PPT/PPTX, MP3, MP4, JPG/JPEG, PNG, or WebP; maximum 100 MB | `path`, temporary `signed_url`, and `expires_in` seconds |
| `POST /modules/{id}/resources/signed-url/` (enrolled Student, course staff, or Tutor learning from a published course) | `path` returned by the upload route | Fresh `signed_url` and `expires_in` seconds |
| `POST /modules/{id}/lessons/` (course staff) | `title`, `position`, and `type` required; optional `notes` object, `content_url` string/null (max 2048 chars), `xp_value` integer >= 0 (default 0) | `lesson` with the lesson fields above |
| `POST /lessons/{id}/complete/` (Student) | Empty body only | `progress` object with `id`, `user_id`, `lesson_id`, `completed_at` |
| `GET /lesson-progress/` (Student) | None | `results[]`: `id`, `user_id`, `lesson_id`, `completed_at` |
| `GET /lessons/{id}/quizzes/` | None | `results[]`: `id`, `title`, `objectives`, `lesson_id`, `xp_value`, `duration_minutes`, `created_at`, `updated_at` |
| `POST /lessons/{id}/quizzes/` (course staff) | `title`, `objectives`; `duration_minutes` integer 1–240 (default 10); `xp_value` integer >= 0 (default 0) | `quiz` with the quiz fields above |
| `POST /quizzes/{id}/questions/` (course staff) | `question` non-empty; `question_no` integer >= 1 | `question`: `id`, `question`, `quizzes_id`, `question_no` |
| `GET /quizzes/{id}/questions/` | None; answer key is omitted for learners | `results[]`: `id`, `question`, `question_no`, `answers`, `correct_answer` (`null` for learners) |
| `PUT /questions/{id}/options/` (course staff) | `answers`: non-empty array of non-empty strings; `correct_answer`: one exact member of `answers` | `options`: `id`, `question_id`, `answers` (never returns `correct_answer`) |
| `POST /quizzes/{id}/attempts/start/` (enrolled learner) | Empty body | `attempt_session`: `id`, `started_at`, `duration_minutes` |
| `POST /quizzes/{id}/attempts/` (enrolled learner) | `attempt_session_id`; `answers`: object mapping question UUIDs to selected answer strings (may be empty when time expires) | `attempt`: `id`, `user_id`, `score`, `is_passed`, `quiz_id`, `taken_at`, `total_qns`, `created_at`, `updated_at` |
| `GET /quizzes/{id}/attempts/` | None; students see their own, staff see course attempts | `results[]` with the attempt fields above |
| `POST /modules/{id}/assignments/` (course staff) | `title`, `questions` (instructions); optional `lesson_id` from the same module, `total_score` integer >= 0 or `null`, `pass_mark` integer 0–100 (defaults to 50) | `assignment`: `id`, `title`, `questions`, `module_id`, `lesson_id`, `total_score`, `pass_mark` |
| `POST /enrollments/{id}/withdraw/` (enrolled learner) | Empty body; only the authenticated enrollment owner can withdraw | `enrollment` with `withdrawn_at`; enrollment/payment records and forum discussions/posts remain, while course progress and contributions are removed |
| `POST /assignments/{id}/submissions/` (enrolled learner) | `file` multipart upload (100 MB maximum; PDF, Office, text, JPEG, PNG, or ZIP) | `submission`: `id`, `upload_url`, `user_id`, `module_id`, `xp_value`, `score`, `created_at`, `updated_at`, `assignment_id` |
| `GET /assignments/{id}/submissions/` | None; learners see their own, staff see all for that assignment | `results[]` with the submission fields above |
| `GET /assignment-submissions/{id}/download/` | Submission owner or course staff | `download_url` (signed URL) and `expires_in` |
| `PATCH /assignment-submissions/{id}/` (course staff) | `score` (integer >= 0); score cannot exceed the assignment's `total_score`; client-supplied `xp_value` is rejected | `submission` with the submission fields above and the Admin-configured XP award |
| `POST /courses/{id}/forum/` (course staff) | Empty body only | `forum`: `id`, `course_id`, `created_at`, `updated_at` |
| `POST /forums/{id}/discussions/` (participant) | `title` required | `discussion`: `id`, `title`, `forum_id`, `profile_image`, `created_at`, `updated_at`, `created_by` |
| `POST /discussions/{id}/posts/` (participant) | `body` required; optional `parent_id` UUID/null (must be a post in this discussion) | `post`: `id`, `discussion_id`, `user_id`, `body`, `parent_id`, `created_at` |
| `POST /lessons/{id}/comments/` (enrolled learner) | Comments must be enabled for the lesson; `description` required; optional `upload_url` non-empty string/null (max 2048 chars) | `comment`: `id`, `description`, `user_id`, `lesson_id`, `upload_url`, `created_at`, `updated_at` |
| `POST /certificates/` (course staff) | `course_id`, `user_id` UUIDs required | `certificate`: `id`, `course_id`, `user_id`, `issued_at` |
| `GET /certificates/{certificate_id}/verify/` (public) | `certificate_id` UUID | `valid: true` and certificate ID, recipient name, course title, and issue time; unknown IDs return `404` |
| `GET /certificates/{certificate_id}/qr/` (public) | `certificate_id` UUID | SVG QR code linking to the public verification endpoint; unknown IDs return `404` |
| `GET /admin/users/` (Admin) | Optional `role` (`admin`, `tutor`/`instructor`, `student`), `search` (up to 100 safe characters), `limit` (1–100, default 50), and `offset` (0–100,000, default 0) | `total`, `limit`, `offset`, `results[]`: profile fields and `created_at` |
| `PATCH /admin/users/{user_id}/role/` (Admin) | JSON `{"role":"Student"}`, `{"role":"Tutor"}`, or `{"role":"Admin"}` | `user`: `id`, names, email, and updated role |
| `GET /admin/signup-requests/` (Admin) | Optional `limit` (1–100, default 50), `offset` (0–100,000, default 0) | `total`, `limit`, `offset`, `results[]`: pending applicant `id`, names, email, `created_at` |
| `POST /admin/signup-requests/{user_id}/approve/` (Admin) | No body | Approved `user`: `id`, names, email, `role: "Admin"`, and `admin_signup_status: "approved"` |
| `GET /admin/audit-logs/` (Admin) | Optional `limit` (1–500, default 50), `offset` (0–100,000, default 0), exact `action`, and `entity_type` (`users`, `course`, `categories`, `module`, `lesson`, `quizzes`, `question`, `answer_options`, `assignment`, `assignment_upload`, `enrollment`, `forums`, `discussions`, `posts`, `comments`, `certificate`, `lms_xp_settings`, `lms_payment_settings`) | `total`, `limit`, `offset`, `results[]`: actor, action, entity, safe before/after fields, timestamp |
| `GET /admin/certificates/` (Admin) | Optional `limit` (1–500, default 50), `offset` (0–100,000, default 0), or `certificate_id` UUID | `total`, `limit`, `offset`, `results[]`: certificate ID, learner name/email, course title, issue time |
| `GET /xp/` (Student, Tutor, or Admin) | Optional `limit` (1–1,000, default 1,000) and `offset` (0–100,000, default 0) | `results[]`: `id`, `user_id`, `source_type`, `source_id`, `points`; exact `total_points`, `total_events`, `limit`, `offset` |
| `GET /xp/settings/` (Admin) | None | `results[]`: `action`, `points` |
| `PUT /xp/settings/` (Admin) | `settings` object with exactly `lesson_completion`, `course_completion`, `discussion_post`, `lesson_comment`, `assignment_review`, and `quiz_completion` (integer points, 0–10,000) | Updated `results[]`: `action`, `points` |

For `PATCH`/`DELETE` resource routes, the detail route table above lists the supported methods. `PATCH` accepts only the resource's editable fields from its create contract and requires at least one field. `GET` detail responses are wrapped as the singular object name (for example `{"lesson":{...}}`). Resource list endpoints return the same fields as their corresponding detail objects unless the table above specifies a reduced field set.

#### Content update fields

`PATCH /modules/{id}/` accepts `title`, `description`, `position`. `PATCH /lessons/{id}/` accepts `title`, `position`, `type`, `notes`, `content_url`, `xp_value`. `PATCH /quizzes/{id}/` accepts `title`, `objectives`, `duration_minutes`, `xp_value`. `PATCH /questions/{id}/` accepts `question`, `question_no`. `PATCH /assignments/{id}/` accepts `title`, `questions`, `total_score`, `pass_mark` (integer percentage, 0–100; `null` resets to the default 50), `module_id`, and nullable `lesson_id`. A linked lesson must belong to the selected module; moving an assignment to another module clears the lesson link unless a replacement is supplied. The corresponding fields can be set independently; an empty object is rejected. Assignment responses default `pass_mark` to 50%.

#### Community update fields

`PATCH /discussions/{id}/` accepts `title`; `PATCH /posts/{id}/` accepts `body`; `PATCH /comments/{id}/` accepts `description` and/or `upload_url`. Authors may edit/delete their own discussion, post, or comment; course staff may also edit/delete items for their course. Students can create discussions and replies only in courses where they are enrolled. Tutors can read published courses and participate in their forums, but can manage course content and forum setup only for courses assigned to them. Lesson comments require a learner enrollment.

The endpoint limits are intentional: course list 50; modules 100; lessons 200; quizzes 100; quiz attempts 200; assignments 100; submissions 200; discussions 200; posts 500; comments 500; certificates 200 for students/500 for course staff; Admin user directory 100 per page; Admin certificate list 500 per page; XP history 1,000 per page. XP totals aggregate the complete ledger independently of the page size. Analytics use bounded internal data reads.

#### Read models and analytics response fields

| Read | Response fields |
| --- | --- |
| `GET /courses/`, `GET /courses/{id}/` | `id`, `title`, `slug`, `summary`, `description`, `level`, `instructor_id`, `status`, `category_id`, `price`, `certificate_price`, `currency`, `language`, `outcomes`, `requirements`, `thumbnail_url`, `created_at`, `updated_at`; list wrapper is `results`, detail wrapper is `course`; published list entries also include a safe tutor display name |
| `GET /courses/{id}/instructor/` | `instructor`: `id`, `first_name`, `second_name`, `full_name`, `avatar`, `country`, `socials`, `bio`, `area_of_expertise`, `academic_credentials`; private CV references are excluded |
| `GET /me/` | `profile`: `id`, `first_name`, `second_name`, `email`, `phone`, `country`, `socials`, `role`, `avatar`, `bio`, `area_of_expertise`, `academic_credentials`, `cv_url` |
| `PATCH /me/tutor-profile/` | Tutor-only; updates own name, biography, areas of expertise, academic credentials, or HTTPS CV URL. |
| `GET /enrollments/` | `results[]`: `id`, `user_id`, `course_id`, `status`, `starts_at`, `attempt_number`, `weekly_plan` (released weeks), `weekly_plan_total_weeks`, `completed_task_ids`, `original_deadline_at`, `expires_at`, `completion_timing`, `completion_duration_days` |
| `GET /modules/{id}/`, module list | `id`, `title`, `description`, `position`, `course_id`, `created_at`, `updated_at`; detail wrapper is `module` |
| `GET /lessons/{id}/`, lesson list | `id`, `title`, `position`, `type`, `notes`, `module_id`, `content_url`, `xp_value`, `comments_enabled`; detail wrapper is `lesson` |
| `GET /quizzes/{id}/`, quiz list | `id`, `title`, `objectives`, `lesson_id`, `xp_value`, `duration_minutes`, `created_at`, `updated_at`; detail wrapper is `quiz` |
| `GET /assignments/{id}/`, assignment list | `id`, `title`, `questions`, `module_id`, nullable `lesson_id`, `total_score`, `pass_mark`; detail wrapper is `assignment` |
| `GET /courses/{id}/forum/` | `forum`: `id`, `course_id`, `created_at`, `updated_at`; returns `null` if no forum exists |
| `GET /forums/{id}/discussions/`, discussion detail | `id`, `title`, `forum_id`, `profile_image`, `created_at`, `updated_at`, `created_by`; list wrapper is `results`, detail wrapper is `discussion` |
| `GET /discussions/{id}/posts/` | `results[]`: `id`, `discussion_id`, `user_id`, `body`, `parent_id`, `created_at` |
| `GET /lessons/{id}/comments/` | `results[]`: `id`, `description`, `user_id`, `lesson_id`, `upload_url`, `created_at`, `updated_at` |
| `GET /certificates/` | `results[]`: `id`, `course_id`, `user_id`, `issued_at`, `course_price`, `certificate_price`, `certificate_paid`; students receive their own, course staff receive certificates visible under their RLS access |
| `GET /admin/users/` | Admin-only paginated profiles: `id`, names, email, role, avatar, bio, `created_at` |
| `GET /admin/certificates/` | Admin-only paginated certificate records with learner/course display names; the certificate UUID is the verification ID |

`GET /analytics/student/` returns `analytics` with `courses_enrolled`, `courses_completed`, `course_progress[]` (`course`, `enrolled_at`, `lessons_total`, `lessons_completed`, `completion_percent`, `completed`), `lessons_completed`, `quiz_attempts`, `quizzes_passed`, `quiz_accuracy_percent`, `xp_total`, and `certificates[]`. A zero-lesson course reports `0` percent and is not marked completed.

`GET /analytics/tutor/` returns `analytics` with `courses_managed`, distinct `students_enrolled`, and `course_metrics[]`; each metric contains a `course` object (`id`, `title`, `slug`, `instructor_id`, `status`), `students_enrolled`, `students_completed`, and `average_progress_percent`. Tutors see assigned courses; Admins see all courses.

`GET /analytics/admin/` returns `statistics` with aggregate user-role counts, course-status counts, active/completed enrollment counts, completed lessons, quiz attempts/pass rate, awarded XP, issued certificates, forum discussions/posts, and course rating totals/average. Its `analytics.monthly_activity[]` contains the last 12 months (including the current month), with `month`, `new_users`, `new_enrollments`, `quiz_attempts`, and `certificates_issued`. It is Admin-only and returns aggregate counts rather than user records. Admins can use `/analytics/tutor/` for the existing per-course completion metrics.

`GET /analytics/admin/tutors/` and `/analytics/admin/students/` provide paginated, per-user reports. Tutor rows include managed and published courses, enrollment and completion totals, average lesson progress, and pending submissions. Student rows include active/completed enrollments, lesson and quiz activity, certificates, XP, and most recent learning/community activity. Both reports accept `limit` (1–500, default 100) and `offset` (0–100,000, default 0).

`GET /admin/audit-logs/` returns persisted Admin-attributed changes to user roles, courses, assignment grading, certificates, and XP settings. Audit snapshots intentionally omit private submission URLs and course/content bodies. Role changes are performed with `PATCH /admin/users/{user_id}/role/`; only `Student`, `Tutor`, and `Admin` are accepted. The database prevents Admins changing their own role or demoting the last Admin. Audit records are append-only for API callers and visible only through the Admin-only report.

The Admin certificate endpoint lists and verifies persisted certificate IDs and supports course-completion-checked issuance through `POST /certificates/`. The current certificate schema has no revoked state, so revoke/restore/delete and revocation statistics are not exposed.

`GET /analytics/admin/at-risk-learners/` returns current latest-attempt enrollments that are expired, expire within 7 days, have no activity within `inactive_days` (default 14), or have less than 25% lesson progress after 7 days. It returns learner and instructor contact details, enrollment/course IDs, progress, last activity, expiry, and a `risk_reason`. `limit` defaults to 100 and is capped at 500; `offset` defaults to 0 and is capped at 100,000; `inactive_days` accepts 1–90.

`GET /analytics/admin/courses/` returns per-course enrollment and completion counts/rates, average lesson progress, quiz attempts/pass rate, pending assignment count, forum discussions/posts, ratings, course status, and instructor contact. It prioritizes courses with active learners and lower completion rates. `limit` defaults to 100 and is capped at 500; `offset` defaults to 0 and is capped at 100,000.

`GET /analytics/admin/pending-work/` returns ungraded assignment submissions oldest-first, including the submission ID for the existing `PATCH /assignment-submissions/{id}/` grading action, learner/course/module IDs, submit time, wait days, and instructor contact. Items waiting at least 3 days are marked `due`; at least 7 days are `urgent`. `limit` defaults to 100 and is capped at 500; `offset` defaults to 0 and is capped at 100,000. These read endpoints return Admin-only data and `total` matching rows alongside the bounded `results` array.

| Admin follow-up response | Fields |
| --- | --- |
| `GET /analytics/admin/at-risk-learners/` | `total`, `limit`, `offset`, `inactive_days`, `results[]`: `enrollment_id`, `user_id`, `learner_name`, `email`, `learner_role`, `course_id`, `course_title`, instructor ID/name/email, `attempt_number`, `risk_reason`, lesson totals/completed/percent, `last_activity_at`, `expires_at`, `days_until_expiry` |
| `GET /analytics/admin/courses/` | `total`, `limit`, `offset`, `results[]`: `course_id`, `title`, `slug`, `status`, instructor ID/name/email, `lessons_total`, enrollment counts, completion/progress rates, quiz attempts/pass rate, pending submissions, discussions/posts, rating average/count |
| `GET /analytics/admin/pending-work/` | `total`, `limit`, `offset`, `results[]`: `submission_id`, learner ID/name/email, course/module IDs/titles, `assignment_id`, `submitted_at`, `days_waiting`, `priority`, instructor ID/name/email |

Admins configure the XP policy through `GET /xp/settings/` and `PUT /xp/settings/`. Defaults are 5 for lesson completion, 20 for course completion, 2 for a forum post/reply, 2 for a lesson comment, and 0 for assignment review. Setting a value to zero disables that award. Assignment-review XP is applied when course staff grade a submission; staff cannot override it per learner or submission. Changing settings affects future awards, not XP already earned.

## 9. Analytics

### `GET /analytics/student/`

Student, Tutor, or Admin. Returns the caller's enrollment and completed-course counts, per-course lesson completion totals and percentage, quiz attempts/passes/accuracy, XP total, and issued certificates. A course is completed when all its lessons are marked complete and every quiz and required assignment is passed. Quiz accuracy is total correct answers divided by total questions across attempts. No other user's information is returned.

### `GET /analytics/student/classmates/`

Student-only. Returns course groups for the caller's latest active or completed enrollments. Each group lists students whose latest enrollment in that same course is active or completed, including the caller. Members are ranked by their total earned XP; only each classmate's name, avatar, XP total, rank, and whether the row is the caller are returned. Expired, incomplete enrollments are excluded.

### `GET /analytics/tutor/`

Tutor-only for courses assigned to that tutor; Admins see all courses. Returns courses managed, distinct enrolled students, and per-course enrollment count, number of students completing all lessons, and average lesson completion percentage. Empty courses or courses without enrollments report 0% rather than a divide-by-zero result.

### `GET /analytics/admin/`

Admin-only platform dashboard data. Returns role and course-status totals, enrollment status counts, learning and community totals, quiz pass rate, XP, certificates, and rating aggregates. The monthly activity series covers the current and previous 11 calendar months. The database function verifies the Admin role and returns aggregates only; it does not expose profile data.

### `GET /analytics/admin/tutors/` and `GET /analytics/admin/students/`

Admin-only paginated reports. Both accept `limit` (1–500, default 100) and `offset` (0–100,000, default 0). Tutor rows include course totals, published courses, enrolled students, completed enrollments, average lesson progress, and pending submissions. Student rows include total, active, and completed enrollments, lessons completed, quiz attempts/passes, certificates, XP, and the most recent learning or community activity.

### `GET /admin/audit-logs/` and `PATCH /admin/users/{user_id}/role/`

Audit logs accept `limit` (1–500, default 50), `offset` (0–100,000, default 0), and optional exact `action` and `entity_type` filters. Events are recorded transactionally for Admin-attributed changes to roles, courses, categories, course content, enrollments, submissions/grading, community items, certificates, and XP policy; before/after snapshots omit private file URLs, answer keys, and content bodies. Role updates accept only `Student`, `Tutor`, or `Admin` and are recorded in the same transaction. An Admin cannot change their own role or demote the last remaining Admin.

### Admin follow-up analytics

- `GET /analytics/admin/at-risk-learners/` identifies expired or soon-to-expire enrollments, inactivity, and low lesson progress. Optional `limit` is 1–500 (default 100), `offset` is 0–100,000 (default 0), and `inactive_days` is 1–90 (default 14).
- `GET /analytics/admin/courses/` compares course health, completion, quiz pass rate, ungraded submissions, community activity, and ratings. Optional `limit` is 1–500 (default 100) and `offset` is 0–100,000 (default 0).
- `GET /analytics/admin/pending-work/` lists oldest ungraded submissions first and marks wait times of 3+ days `due` and 7+ days `urgent`. Use each `submission_id` with the existing Admin/course-staff grading endpoint. Optional `limit` is 1–500 (default 100) and `offset` is 0–100,000 (default 0).

These endpoints include actionable resource IDs, but do not modify learner records. Existing Admin course management, assignment grading, certificate issuance, and forum moderation endpoints remain the corresponding intervention actions. Each database function enforces the Admin role and returns only the bounded rows requested.

## 10. Error responses and local validation

API errors use `{"error": "message"}`. `400` means invalid input, `401` missing/invalid token, `403` forbidden, `404` inaccessible/missing resource, `409` duplicate or incomplete prerequisite (such as certificate eligibility), `502` Supabase request failure, and `503` missing Supabase configuration. The API maps database constraint conflicts to `409`.

The API uses the user's Supabase token and RLS, but no live Supabase project is configured by these local tests. Apply all migrations in `supabase/migrations/` to a test Supabase project and test with separate Student, Tutor, and Admin accounts before production deployment. The API does not expose a login endpoint; Supabase Auth is the login provider.

## 11. Health, readiness, caching, and operational safeguards

### Health endpoints

- `GET /api/health/` is a process liveness endpoint. It confirms that Django can build and return a response; it does not query Supabase.
- `GET /api/ready/` is a readiness endpoint. It performs a bounded Supabase query and returns `503` when the project is not configured or Supabase is unavailable.

Use liveness and readiness differently in deployment:

- Liveness: restart an unhealthy Django process.
- Readiness: stop routing new traffic while Supabase is unavailable.

### Request and upload safeguards

- Every API response includes `X-Request-ID`; clients may supply `X-Request-ID`, otherwise Django creates one.
- Supabase PostgREST, Storage, and RPC calls have bounded SDK timeouts.
- Django limits in-memory request and uploaded-file data through configurable size settings.
- The API does not log bearer tokens or Cache-Control user-specific responses.
- Public course catalog responses are cacheable for five seconds and vary by authorization and accepted encoding. Authenticated and filtered course responses are private and non-cacheable.
- Course mutations return `Cache-Control: private, no-store`.

### Pagination contracts

- `GET /enrollments/` accepts `limit` (1–200, default 50) and `offset` (0–100,000) and returns `total`, `limit`, `offset`, and `results`.
- `GET /certificates/` accepts `limit` (1–200, default 50) and `offset` (0–100,000) and returns `total`, `limit`, `offset`, and `results`.
- Students receive only their certificates.
- Tutors receive certificates only for courses assigned to them.
- Admins receive platform-wide certificates.

### Weekly-plan and curriculum integrity

Enrollment snapshots are sanitized when returned. Tasks linked to deleted or reassigned modules or lessons are omitted from the live response and excluded from automatic curriculum completion checks. Course plan references are validated at course creation/update time.

## 12. Supabase Auth verification matrix

Supabase Auth remains the login provider. Live verification requires separate accounts and a configured Supabase project, but no login implementation is added to Django.

| Scenario | Required result |
|---|---|
| Student signup with valid email and password | Confirmation behavior follows project Auth settings; profile receives `Student` |
| Tutor signup metadata | Public profile receives `Tutor` role |
| Admin signup metadata | Public profile receives `Student` with `admin_signup_status: "pending"` |
| Existing Admin approves pending signup | Profile role becomes `Admin`, status becomes `approved`, and role change is audited |
| Missing or expired bearer token | `401` |
| Valid token for an account without a profile | `403` |
| Password login after confirmation | Returns Supabase session; API accepts the access token |
| Password recovery | Supabase handles the recovery link and password update |
| Confirmation resend | Supabase handles delivery; UI reports request success or failure |
| Last Admin demotion | Rejected by database protection |

## 13. End-to-end smoke-test scenarios

Before production, run these against a staging Supabase project with separate Student, Tutor, and Admin accounts:

| Scenario | Required result |
|---|---|
| Student rates an uncompleted course | Rejected |
| Student reads or edits another student's submission | Rejected |
| Tutor manages another tutor's course | Rejected |
| Tutor lists certificates | Only assigned-course certificates are returned |
| Expired enrollment submits a quiz | Rejected |
| Quiz is submitted twice | One controlled attempt/session result |
| Assignment is graded twice | XP is idempotent and never duplicated |
| Last Admin is demoted | Rejected and audit state remains consistent |
| Published course is cancelled | Public catalog stops returning current published course data within cache TTL |
| Linked module or lesson is deleted | Weekly-plan response omits stale task references |
| Assignment URL is external or contains credentials | Rejected |
| Assignment file upload succeeds and database insert fails | Uploaded object is cleaned up |
| Supabase is unavailable | `/api/ready/` returns `503`; `/api/health/` remains process liveness |
| Signed resource URL expires | Learners are not granted unauthorized access |
| Confirmation or recovery link is incomplete | User receives clear Auth/UI failure feedback |

## 14. Recommended implementation priority

1. Apply and verify all Supabase migrations in a staging project.
2. Run role-isolation tests for Student, Tutor, and Admin accounts.
3. Run live health/readiness, Storage, quiz, assignment, certificate, and enrollment smoke tests.
4. Verify all migration triggers and RLS policies after the smoke tests.
5. Add deployment monitoring for `/api/ready/`, Supabase RPC latency, Storage failures, and request IDs.
6. Add real end-to-end browser automation around login, course discovery, enrollment, learning, quizzes, assignments, certificates, and reports.
7. Add rate limiting at the reverse proxy or deployment edge when traffic volume establishes a need.
8. Add centralized metrics and alerting after baseline RPC and HTTP latency is captured.
