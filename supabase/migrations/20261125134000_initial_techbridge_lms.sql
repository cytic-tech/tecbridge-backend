-- Initial schema for the Techbridge LMS design.
-- Passwords are managed by Supabase Auth, not stored in public.users.
-- category_id is UUID to match categories.id; forums.created_at corrects
-- the design export's cerated_at typo.

create table public.users (
    id uuid primary key references auth.users (id) on delete cascade,
    first_name text not null default '',
    second_name text not null default '',
    email text unique,
    phone text,
    country text,
    socials jsonb not null default '{}'::jsonb,
    role varchar(20) not null default 'Student'
        check (role in ('Student', 'Tutor', 'Admin')),
    avatar varchar,
    date_of_birth date,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.categories (
    id uuid primary key default gen_random_uuid(),
    name text not null,
    slug varchar not null unique,
    description text not null default '',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.course (
    id uuid primary key default gen_random_uuid(),
    title text not null,
    slug varchar not null unique,
    summary text not null,
    description text not null,
    level varchar(30) not null
        check (level in ('General', 'Fundamental', 'Intermediate', 'Advanced')),
    instructor_id uuid references public.users (id) on delete set null,
    status text not null default 'Draft'
        check (status in ('Draft', 'Published', 'Cancelled')),
    category_id uuid references public.categories (id) on delete set null,
    price integer not null default 0 check (price >= 0),
    currency text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.module (
    id uuid primary key default gen_random_uuid(),
    title text not null,
    description text not null default '',
    position integer not null check (position >= 0),
    course_id uuid not null references public.course (id) on delete cascade,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (course_id, position)
);

create table public.lesson (
    id uuid primary key default gen_random_uuid(),
    title text not null,
    position integer not null check (position >= 0),
    type text not null check (type in ('Video', 'Audio', 'Text', 'Pdf', 'PPT')),
    notes jsonb not null default '{}'::jsonb,
    module_id uuid not null references public.module (id) on delete cascade,
    content_url varchar,
    xp_value integer not null default 0 check (xp_value >= 0),
    unique (module_id, position)
);

create table public.quizzes (
    id uuid primary key default gen_random_uuid(),
    objectives varchar not null,
    lesson_id uuid not null references public.lesson (id) on delete cascade,
    xp_value integer not null default 0 check (xp_value >= 0),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.question (
    id uuid primary key default gen_random_uuid(),
    question text,
    quizzes_id uuid references public.quizzes (id) on delete cascade,
    question_no integer check (question_no > 0),
    unique (quizzes_id, question_no)
);

create table public.answer_options (
    id uuid primary key default gen_random_uuid(),
    answers jsonb,
    question_id uuid references public.question (id) on delete cascade,
    correct_answer text
);

create table public.assignment (
    id uuid primary key default gen_random_uuid(),
    questions text not null,
    module_id uuid not null references public.module (id) on delete cascade,
    total_score integer check (total_score >= 0)
);

create table public.enrollment (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.users (id) on delete cascade,
    course_id uuid not null references public.course (id) on delete cascade,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    completed_at text,
    unique (user_id, course_id)
);

create table public.lesson_progress (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.users (id) on delete cascade,
    lesson_id uuid not null references public.lesson (id) on delete cascade,
    completed_at timestamptz,
    unique (user_id, lesson_id)
);

create table public.quiz_table (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.users (id) on delete cascade,
    score integer not null default 0 check (score >= 0),
    is_passed boolean not null default false,
    quiz_id uuid not null references public.quizzes (id) on delete cascade,
    taken_at timestamptz not null default now(),
    total_qns integer not null check (total_qns >= 0),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.certificate (
    id uuid primary key default gen_random_uuid(),
    course_id uuid not null references public.course (id) on delete cascade,
    user_id uuid not null references public.users (id) on delete cascade,
    issued_at timestamptz not null default now(),
    unique (course_id, user_id)
);

create table public.forums (
    id uuid primary key default gen_random_uuid(),
    course_id uuid not null references public.course (id) on delete cascade,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (course_id)
);

create table public.discussions (
    id uuid primary key default gen_random_uuid(),
    title text,
    forum_id uuid not null references public.forums (id) on delete cascade,
    profile_image varchar,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    created_by uuid references public.users (id) on delete set null
);

create table public.posts (
    id uuid primary key default gen_random_uuid(),
    discussion_id uuid not null references public.discussions (id) on delete cascade,
    user_id uuid not null references public.users (id) on delete cascade,
    body text not null,
    parent_id uuid references public.posts (id) on delete set null,
    created_at timestamptz not null default now()
);

create table public.comments (
    id uuid primary key default gen_random_uuid(),
    description text not null,
    user_id uuid not null references public.users (id) on delete cascade,
    lesson_id uuid not null references public.lesson (id) on delete cascade,
    upload_url varchar,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.assignment_upload (
    id uuid primary key default gen_random_uuid(),
    upload_url varchar not null,
    user_id uuid not null references public.users (id) on delete cascade,
    module_id uuid not null references public.module (id) on delete cascade,
    xp_value integer not null default 0 check (xp_value >= 0),
    score integer check (score >= 0),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    assignment_id uuid references public.assignment (id) on delete set null
);

create table public.xp_events (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.users (id) on delete cascade,
    source_type text,
    source_id uuid,
    points integer not null default 0
);

create index course_status_created_at_idx on public.course (status, created_at desc);
create index course_instructor_id_idx on public.course (instructor_id);
create index course_category_id_idx on public.course (category_id);
create index module_course_id_idx on public.module (course_id);
create index lesson_module_id_idx on public.lesson (module_id);
create index quizzes_lesson_id_idx on public.quizzes (lesson_id);
create index question_quizzes_id_idx on public.question (quizzes_id);
create index answer_options_question_id_idx on public.answer_options (question_id);
create index assignment_module_id_idx on public.assignment (module_id);
create index enrollment_course_id_idx on public.enrollment (course_id);
create index lesson_progress_lesson_id_idx on public.lesson_progress (lesson_id);
create index quiz_table_quiz_id_idx on public.quiz_table (quiz_id);
create index certificate_user_id_idx on public.certificate (user_id);
create index discussions_forum_id_idx on public.discussions (forum_id);
create index discussions_created_by_idx on public.discussions (created_by);
create index posts_discussion_id_created_at_idx on public.posts (discussion_id, created_at);
create index posts_user_id_idx on public.posts (user_id);
create index comments_lesson_id_created_at_idx on public.comments (lesson_id, created_at);
create index comments_user_id_idx on public.comments (user_id);
create index assignment_upload_assignment_id_idx on public.assignment_upload (assignment_id);
create index assignment_upload_user_id_idx on public.assignment_upload (user_id);
create index quiz_table_user_id_idx on public.quiz_table (user_id);
create index xp_events_user_id_idx on public.xp_events (user_id);

create function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    new.updated_at = pg_catalog.now();
    return new;
end;
$$;

create trigger users_set_updated_at before update on public.users
for each row execute function public.set_updated_at();
create trigger categories_set_updated_at before update on public.categories
for each row execute function public.set_updated_at();
create trigger course_set_updated_at before update on public.course
for each row execute function public.set_updated_at();
create trigger module_set_updated_at before update on public.module
for each row execute function public.set_updated_at();
create trigger quizzes_set_updated_at before update on public.quizzes
for each row execute function public.set_updated_at();
create trigger enrollment_set_updated_at before update on public.enrollment
for each row execute function public.set_updated_at();
create trigger quiz_table_set_updated_at before update on public.quiz_table
for each row execute function public.set_updated_at();
create trigger forums_set_updated_at before update on public.forums
for each row execute function public.set_updated_at();
create trigger discussions_set_updated_at before update on public.discussions
for each row execute function public.set_updated_at();
create trigger comments_set_updated_at before update on public.comments
for each row execute function public.set_updated_at();
create trigger assignment_upload_set_updated_at before update on public.assignment_upload
for each row execute function public.set_updated_at();

create function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    insert into public.users (id, first_name, second_name, email, role)
    values (
        new.id,
        coalesce(new.raw_user_meta_data ->> 'first_name', ''),
        coalesce(new.raw_user_meta_data ->> 'second_name', ''),
        new.email,
        'Student'
    )
    on conflict (id) do nothing;
    return new;
end;
$$;

revoke all on function public.handle_new_auth_user() from public, anon, authenticated;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_auth_user();

alter table public.users enable row level security;
alter table public.categories enable row level security;
alter table public.course enable row level security;
alter table public.module enable row level security;
alter table public.lesson enable row level security;
alter table public.quizzes enable row level security;
alter table public.question enable row level security;
alter table public.answer_options enable row level security;
alter table public.assignment enable row level security;
alter table public.enrollment enable row level security;
alter table public.lesson_progress enable row level security;
alter table public.quiz_table enable row level security;
alter table public.certificate enable row level security;
alter table public.forums enable row level security;
alter table public.discussions enable row level security;
alter table public.posts enable row level security;
alter table public.comments enable row level security;
alter table public.assignment_upload enable row level security;
alter table public.xp_events enable row level security;

revoke all on table
    public.users,
    public.categories,
    public.course,
    public.module,
    public.lesson,
    public.quizzes,
    public.question,
    public.answer_options,
    public.assignment,
    public.enrollment,
    public.lesson_progress,
    public.quiz_table,
    public.certificate,
    public.forums,
    public.discussions,
    public.posts,
    public.comments,
    public.assignment_upload,
    public.xp_events
from anon, authenticated;

grant usage on schema public to anon, authenticated;
grant select on table public.users to anon, authenticated;
grant select on table public.course to anon, authenticated;
grant insert, update on table public.course to authenticated;
grant select, insert on table public.enrollment to authenticated;

drop policy if exists "Users can read their own profile" on public.users;
create policy "Users can read their own profile"
on public.users for select to authenticated
using (id = (select auth.uid()));

drop policy if exists "Profiles cannot be inserted through client keys" on public.users;
create policy "Profiles cannot be inserted through client keys"
on public.users as restrictive for insert to anon, authenticated
with check (false);

drop policy if exists "Profiles cannot be updated through client keys" on public.users;
create policy "Profiles cannot be updated through client keys"
on public.users as restrictive for update to anon, authenticated
using (false) with check (false);

drop policy if exists "Profiles cannot be deleted through client keys" on public.users;
create policy "Profiles cannot be deleted through client keys"
on public.users as restrictive for delete to anon, authenticated
using (false);

drop policy if exists "Published courses are readable" on public.course;
create policy "Published courses are readable"
on public.course for select to anon, authenticated
using (
    status = 'Published'
    or instructor_id = (select auth.uid())
    or exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid()) and lower(profile.role) = 'admin'
    )
);

drop policy if exists "Tutors and admins can create courses" on public.course;
create policy "Tutors and admins can create courses"
on public.course for insert to authenticated
with check (
    exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid())
          and (
              (lower(profile.role) = 'tutor' and instructor_id = (select auth.uid()))
              or lower(profile.role) = 'admin'
          )
    )
);

drop policy if exists "Course owners and admins can update courses" on public.course;
create policy "Course owners and admins can update courses"
on public.course for update to authenticated
using (
    instructor_id = (select auth.uid())
    or exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid()) and lower(profile.role) = 'admin'
    )
)
with check (
    instructor_id = (select auth.uid())
    or exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid()) and lower(profile.role) = 'admin'
    )
);

drop policy if exists "Students can read their own enrollments" on public.enrollment;
create policy "Students can read their own enrollments"
on public.enrollment for select to authenticated
using (user_id = (select auth.uid()));

drop policy if exists "Students can enroll in published courses" on public.enrollment;
create policy "Students can enroll in published courses"
on public.enrollment for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid()) and lower(profile.role) = 'student'
    )
    and exists (
        select 1 from public.course
        where course.id = enrollment.course_id and course.status = 'Published'
    )
);
