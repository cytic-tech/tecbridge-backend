-- Fresh Supabase project setup: run this entire file once in the SQL Editor.
-- Do not run on an existing database or alongside individual migrations.
-- This includes the schema, RLS policies, functions, storage setup, and later changes.

-- >>> BEGIN 20261125134000_initial_techbridge_lms.sql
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
        check (status in ('Draft', 'Pending Approval', 'Published', 'Cancelled')),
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
    title text not null default 'Assignment',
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
-- <<< END 20261125134000_initial_techbridge_lms.sql

-- >>> BEGIN 20261125161500_lms_workflows_and_rls.sql
-- Enable role-scoped access for the LMS workflows on an existing initial schema.
-- Run after 20261125134000_initial_techbridge_lms.sql.

create or replace function public.is_lms_staff(p_course_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.course c
        join public.users u on u.id = (select auth.uid())
        where c.id = p_course_id
          and (
              lower(u.role) = 'admin'
              or (lower(u.role) = 'tutor' and c.instructor_id = (select auth.uid()))
          )
    );
$$;

create or replace function public.can_access_lms_course(p_course_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.course c
        where c.id = p_course_id
          and (
              c.status = 'Published'
              or public.is_lms_staff(c.id)
              or exists (
                  select 1
                  from public.enrollment e
                  where e.course_id = c.id
                    and e.user_id = (select auth.uid())
              )
          )
    );
$$;

create or replace function public.is_lms_course_complete(
    p_user_id uuid,
    p_course_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
    if not public.is_lms_staff(p_course_id) then
        raise exception 'Course staff access is required' using errcode = '42501';
    end if;
    return exists (
        select 1
        from public.enrollment e
        where e.user_id = p_user_id and e.course_id = p_course_id
    )
    and exists (
        select 1 from public.lesson l
        join public.module m on m.id = l.module_id
        where m.course_id = p_course_id
    )
    and not exists (
        select 1
        from public.lesson l
        join public.module m on m.id = l.module_id
        left join public.lesson_progress p
          on p.lesson_id = l.id
         and p.user_id = p_user_id
         and p.completed_at is not null
        where m.course_id = p_course_id and p.id is null
    );
end;
$$;

revoke all on function public.is_lms_staff(uuid) from public, anon, authenticated;
revoke all on function public.can_access_lms_course(uuid) from public, anon, authenticated;
revoke all on function public.is_lms_course_complete(uuid, uuid) from public, anon, authenticated;
grant execute on function public.is_lms_staff(uuid) to anon, authenticated;
grant execute on function public.can_access_lms_course(uuid) to anon, authenticated;
grant execute on function public.is_lms_course_complete(uuid, uuid) to authenticated;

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
    or exists (
        select 1 from public.enrollment e
        where e.course_id = course.id and e.user_id = (select auth.uid())
    )
);

grant select on public.categories to anon, authenticated;
grant insert, update, delete on public.categories to authenticated;
grant select, insert, update, delete on
    public.module,
    public.lesson,
    public.quizzes,
    public.question,
    public.assignment,
    public.certificate,
    public.forums,
    public.discussions,
    public.posts,
    public.comments,
    public.assignment_upload
to authenticated;
grant select on public.lesson_progress, public.quiz_table, public.xp_events to authenticated;
revoke update on public.assignment_upload from anon, authenticated;
grant update (score, xp_value) on public.assignment_upload to authenticated;
grant select, insert, update, delete on
    public.module,
    public.lesson,
    public.quizzes,
    public.question,
    public.assignment,
    public.forums,
    public.discussions,
    public.posts,
    public.comments
to anon;
revoke all on public.answer_options from anon, authenticated;

drop policy if exists "Categories are readable" on public.categories;
create policy "Categories are readable"
on public.categories for select to anon, authenticated using (true);
drop policy if exists "Admins manage categories" on public.categories;
create policy "Admins manage categories"
on public.categories for all to authenticated
using (exists (
    select 1 from public.users u
    where u.id = (select auth.uid()) and lower(u.role) = 'admin'
))
with check (exists (
    select 1 from public.users u
    where u.id = (select auth.uid()) and lower(u.role) = 'admin'
));

drop policy if exists "Course participants read modules" on public.module;
create policy "Course participants read modules"
on public.module for select to anon, authenticated
using (public.can_access_lms_course(course_id));
drop policy if exists "Course staff manage modules" on public.module;
create policy "Course staff manage modules"
on public.module for all to authenticated
using (public.is_lms_staff(course_id))
with check (public.is_lms_staff(course_id));

drop policy if exists "Course participants read lessons" on public.lesson;
create policy "Course participants read lessons"
on public.lesson for select to anon, authenticated
using (exists (
    select 1 from public.module m
    where m.id = module_id and public.can_access_lms_course(m.course_id)
));
drop policy if exists "Course staff manage lessons" on public.lesson;
create policy "Course staff manage lessons"
on public.lesson for all to authenticated
using (exists (
    select 1 from public.module m
    where m.id = module_id and public.is_lms_staff(m.course_id)
))
with check (exists (
    select 1 from public.module m
    where m.id = module_id and public.is_lms_staff(m.course_id)
));

drop policy if exists "Course participants read quizzes" on public.quizzes;
create policy "Course participants read quizzes"
on public.quizzes for select to anon, authenticated
using (exists (
    select 1 from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = lesson_id and public.can_access_lms_course(m.course_id)
));
drop policy if exists "Course staff manage quizzes" on public.quizzes;
create policy "Course staff manage quizzes"
on public.quizzes for all to authenticated
using (exists (
    select 1 from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = lesson_id and public.is_lms_staff(m.course_id)
))
with check (exists (
    select 1 from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = lesson_id and public.is_lms_staff(m.course_id)
));

drop policy if exists "Course participants read questions" on public.question;
create policy "Course participants read questions"
on public.question for select to anon, authenticated
using (exists (
    select 1 from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = quizzes_id and public.can_access_lms_course(m.course_id)
));
drop policy if exists "Course staff manage questions" on public.question;
create policy "Course staff manage questions"
on public.question for all to authenticated
using (exists (
    select 1 from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = quizzes_id and public.is_lms_staff(m.course_id)
))
with check (exists (
    select 1 from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = quizzes_id and public.is_lms_staff(m.course_id)
));

drop policy if exists "Course staff manage answer options" on public.answer_options;
create policy "Course staff manage answer options"
on public.answer_options for all to authenticated
using (exists (
    select 1 from public.question question_row
    join public.quizzes q on q.id = question_row.quizzes_id
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where question_row.id = question_id and public.is_lms_staff(m.course_id)
))
with check (exists (
    select 1 from public.question question_row
    join public.quizzes q on q.id = question_row.quizzes_id
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where question_row.id = question_id and public.is_lms_staff(m.course_id)
));

drop policy if exists "Course staff manage assignments" on public.assignment;
create policy "Course staff manage assignments"
on public.assignment for all to authenticated
using (exists (
    select 1 from public.module m
    where m.id = module_id and public.is_lms_staff(m.course_id)
))
with check (exists (
    select 1 from public.module m
    where m.id = module_id and public.is_lms_staff(m.course_id)
));
drop policy if exists "Enrolled students read assignments" on public.assignment;
create policy "Enrolled students read assignments"
on public.assignment for select to authenticated
using (exists (
    select 1 from public.module m
    where m.id = module_id and public.can_access_lms_course(m.course_id)
));

drop policy if exists "Students and course staff read enrollments" on public.enrollment;
create policy "Students and course staff read enrollments"
on public.enrollment for select to authenticated
using (
    user_id = (select auth.uid())
    or public.is_lms_staff(course_id)
);

drop policy if exists "Students and course staff read lesson progress" on public.lesson_progress;
create policy "Students and course staff read lesson progress"
on public.lesson_progress for select to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.lesson l
        join public.module m on m.id = l.module_id
        where l.id = lesson_id and public.is_lms_staff(m.course_id)
    )
);
drop policy if exists "Students and course staff read quiz attempts" on public.quiz_table;
create policy "Students and course staff read quiz attempts"
on public.quiz_table for select to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.quizzes q
        join public.lesson l on l.id = q.lesson_id
        join public.module m on m.id = l.module_id
        where q.id = quiz_id and public.is_lms_staff(m.course_id)
    )
);
drop policy if exists "Students and course staff read certificates" on public.certificate;
create policy "Students and course staff read certificates"
on public.certificate for select to authenticated
using (user_id = (select auth.uid()) or public.is_lms_staff(course_id));
drop policy if exists "Staff issue certificates for completed courses" on public.certificate;
create policy "Staff issue certificates for completed courses"
on public.certificate for insert to authenticated
with check (
    public.is_lms_staff(course_id)
    and public.is_lms_course_complete(user_id, course_id)
);

drop policy if exists "Course participants read forums" on public.forums;
create policy "Course participants read forums"
on public.forums for select to anon, authenticated
using (public.can_access_lms_course(course_id));
drop policy if exists "Course staff manage forums" on public.forums;
create policy "Course staff manage forums"
on public.forums for all to authenticated
using (public.is_lms_staff(course_id))
with check (public.is_lms_staff(course_id));

drop policy if exists "Course participants read discussions" on public.discussions;
create policy "Course participants read discussions"
on public.discussions for select to anon, authenticated
using (exists (
    select 1 from public.forums f
    where f.id = forum_id and public.can_access_lms_course(f.course_id)
));
drop policy if exists "Participants create discussions" on public.discussions;
create policy "Participants create discussions"
on public.discussions for insert to authenticated
with check (
    created_by = (select auth.uid())
    and exists (
        select 1 from public.forums f
        where f.id = forum_id and public.can_access_lms_course(f.course_id)
    )
);
drop policy if exists "Authors and course staff update discussions" on public.discussions;
create policy "Authors and course staff update discussions"
on public.discussions for update to authenticated
using (
    created_by = (select auth.uid())
    or exists (
        select 1 from public.forums f
        where f.id = forum_id and public.is_lms_staff(f.course_id)
    )
)
with check (
    created_by = (select auth.uid())
    or exists (
        select 1 from public.forums f
        where f.id = forum_id and public.is_lms_staff(f.course_id)
    )
);
drop policy if exists "Authors and course staff delete discussions" on public.discussions;
create policy "Authors and course staff delete discussions"
on public.discussions for delete to authenticated
using (
    created_by = (select auth.uid())
    or exists (
        select 1 from public.forums f
        where f.id = forum_id and public.is_lms_staff(f.course_id)
    )
);

drop policy if exists "Course participants read posts" on public.posts;
create policy "Course participants read posts"
on public.posts for select to anon, authenticated
using (exists (
    select 1 from public.discussions d
    join public.forums f on f.id = d.forum_id
    where d.id = discussion_id and public.can_access_lms_course(f.course_id)
));
drop policy if exists "Participants create own posts" on public.posts;
create policy "Participants create own posts"
on public.posts for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1 from public.discussions d
        join public.forums f on f.id = d.forum_id
        where d.id = discussion_id and public.can_access_lms_course(f.course_id)
    )
);
drop policy if exists "Authors and course staff update posts" on public.posts;
create policy "Authors and course staff update posts"
on public.posts for update to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.discussions d
        join public.forums f on f.id = d.forum_id
        where d.id = discussion_id and public.is_lms_staff(f.course_id)
    )
)
with check (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.discussions d
        join public.forums f on f.id = d.forum_id
        where d.id = discussion_id and public.is_lms_staff(f.course_id)
    )
);
drop policy if exists "Authors and course staff delete posts" on public.posts;
create policy "Authors and course staff delete posts"
on public.posts for delete to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.discussions d
        join public.forums f on f.id = d.forum_id
        where d.id = discussion_id and public.is_lms_staff(f.course_id)
    )
);

drop policy if exists "Course participants read lesson comments" on public.comments;
create policy "Course participants read lesson comments"
on public.comments for select to anon, authenticated
using (exists (
    select 1 from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = lesson_id and public.can_access_lms_course(m.course_id)
));
drop policy if exists "Enrolled students create lesson comments" on public.comments;
create policy "Enrolled students create lesson comments"
on public.comments for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1 from public.lesson l
        join public.module m on m.id = l.module_id
        join public.enrollment e on e.course_id = m.course_id
        where l.id = lesson_id and e.user_id = (select auth.uid())
    )
);
drop policy if exists "Authors and course staff update comments" on public.comments;
create policy "Authors and course staff update comments"
on public.comments for update to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.lesson l
        join public.module m on m.id = l.module_id
        where l.id = lesson_id and public.is_lms_staff(m.course_id)
    )
)
with check (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.lesson l
        join public.module m on m.id = l.module_id
        where l.id = lesson_id and public.is_lms_staff(m.course_id)
    )
);
drop policy if exists "Authors and course staff delete comments" on public.comments;
create policy "Authors and course staff delete comments"
on public.comments for delete to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.lesson l
        join public.module m on m.id = l.module_id
        where l.id = lesson_id and public.is_lms_staff(m.course_id)
    )
);

drop policy if exists "Students and course staff read assignment uploads" on public.assignment_upload;
create policy "Students and course staff read assignment uploads"
on public.assignment_upload for select to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.module m
        where m.id = module_id and public.is_lms_staff(m.course_id)
    )
);
drop policy if exists "Enrolled students submit assignment uploads" on public.assignment_upload;
create policy "Enrolled students submit assignment uploads"
on public.assignment_upload for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1 from public.module m
        join public.enrollment e on e.course_id = m.course_id
        where m.id = module_id and e.user_id = (select auth.uid())
    )
);
drop policy if exists "Course staff grade assignment uploads" on public.assignment_upload;
create policy "Course staff grade assignment uploads"
on public.assignment_upload for update to authenticated
using (exists (
    select 1 from public.module m
    where m.id = module_id and public.is_lms_staff(m.course_id)
))
with check (exists (
    select 1 from public.module m
    where m.id = module_id and public.is_lms_staff(m.course_id)
));

drop policy if exists "Users read own or course XP events" on public.xp_events;
create policy "Users read own or course XP events"
on public.xp_events for select to authenticated
using (
    user_id = (select auth.uid())
    or (
        source_id is not null
        and (
            (source_type = 'lesson' and exists (
                select 1 from public.lesson l
                join public.module m on m.id = l.module_id
                where l.id = source_id and public.is_lms_staff(m.course_id)
            ))
            or (source_type = 'quiz' and exists (
                select 1 from public.quizzes q
                join public.lesson l on l.id = q.lesson_id
                join public.module m on m.id = l.module_id
                where q.id = source_id and public.is_lms_staff(m.course_id)
            ))
            or (source_type = 'assignment' and exists (
                select 1 from public.assignment_upload upload_row
                join public.module m on m.id = upload_row.module_id
                where upload_row.id = source_id and public.is_lms_staff(m.course_id)
            ))
        )
    )
);
create or replace function public.complete_lms_lesson(p_lesson_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course_id uuid;
    v_xp integer;
    v_progress public.lesson_progress%rowtype;
    v_was_complete boolean;
begin
    if v_user_id is null or not exists (
        select 1 from public.users u
        where u.id = v_user_id and lower(u.role) = 'student'
    ) then
        raise exception 'Student authentication is required' using errcode = '42501';
    end if;

    select m.course_id, l.xp_value into v_course_id, v_xp
    from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = p_lesson_id;
    if v_course_id is null then
        raise exception 'Lesson not found' using errcode = 'P0002';
    end if;
    if not exists (
        select 1 from public.enrollment e
        where e.user_id = v_user_id and e.course_id = v_course_id
    ) then
        raise exception 'Enrollment is required' using errcode = '42501';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_lesson_id::text)
    );
    select * into v_progress
    from public.lesson_progress p
    where p.user_id = v_user_id and p.lesson_id = p_lesson_id
    for update;
    v_was_complete := found and v_progress.completed_at is not null;

    if not found then
        insert into public.lesson_progress (user_id, lesson_id, completed_at)
        values (v_user_id, p_lesson_id, pg_catalog.now())
        returning * into v_progress;
    elsif not v_was_complete then
        update public.lesson_progress
        set completed_at = pg_catalog.now()
        where id = v_progress.id
        returning * into v_progress;
    end if;

    if not v_was_complete and v_xp > 0 then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (v_user_id, 'lesson', p_lesson_id, v_xp)
        on conflict do nothing;
    end if;
    if not exists (
        select 1
        from public.lesson l
        join public.module m on m.id = l.module_id
        left join public.lesson_progress p
          on p.lesson_id = l.id
         and p.user_id = v_user_id
         and p.completed_at is not null
        where m.course_id = v_course_id and p.id is null
    ) then
        update public.enrollment
        set completed_at = coalesce(completed_at, pg_catalog.now()::text)
        where user_id = v_user_id and course_id = v_course_id;
    end if;
    return pg_catalog.to_jsonb(v_progress);
end;
$$;

create or replace function public.save_lms_answer_options(
    p_question_id uuid,
    p_answers jsonb,
    p_correct_answer text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_course_id uuid;
    v_options public.answer_options%rowtype;
begin
    select m.course_id into v_course_id
    from public.question question_row
    join public.quizzes q on q.id = question_row.quizzes_id
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where question_row.id = p_question_id;
    if v_course_id is null or not public.is_lms_staff(v_course_id) then
        raise exception 'Question not found or inaccessible' using errcode = '42501';
    end if;
    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(p_question_id::text),
        pg_catalog.hashtext('lms-answer-options')
    );
    if p_answers is null
       or pg_catalog.jsonb_typeof(p_answers) is distinct from 'array'
       or pg_catalog.jsonb_array_length(p_answers) = 0
       or p_correct_answer is null
       or not (p_answers @> pg_catalog.jsonb_build_array(p_correct_answer)) then
        raise exception 'Correct answer must be one of the answer options' using errcode = '22023';
    end if;
    select * into v_options
    from public.answer_options answer_row
    where answer_row.question_id = p_question_id
    limit 1
    for update;
    if found then
        update public.answer_options
        set answers = p_answers,
            correct_answer = p_correct_answer
        where id = v_options.id
        returning * into v_options;
    else
        insert into public.answer_options (question_id, answers, correct_answer)
        values (p_question_id, p_answers, p_correct_answer)
        returning * into v_options;
    end if;
    return pg_catalog.jsonb_build_object(
        'id', v_options.id,
        'question_id', v_options.question_id,
        'answers', v_options.answers
    );
end;
$$;

create or replace function public.get_lms_quiz_questions(p_quiz_id uuid)
returns table (
    id uuid,
    question text,
    question_no integer,
    answers jsonb,
    correct_answer text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_course_id uuid;
    v_is_staff boolean;
begin
    select m.course_id into v_course_id
    from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = p_quiz_id;
    if v_course_id is null or not public.can_access_lms_course(v_course_id) then
        raise exception 'Quiz not found or inaccessible' using errcode = '42501';
    end if;
    v_is_staff := public.is_lms_staff(v_course_id);
    return query
    select question_row.id,
           question_row.question,
           question_row.question_no,
           options.answers,
           case when v_is_staff then options.correct_answer else null end
    from public.question question_row
    left join public.answer_options options on options.question_id = question_row.id
    where question_row.quizzes_id = p_quiz_id
    order by question_row.question_no;
end;
$$;

create or replace function public.submit_lms_quiz_attempt(
    p_quiz_id uuid,
    p_answers jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course_id uuid;
    v_total integer;
    v_score integer;
    v_xp integer;
    v_pass_percent integer := 50;
    v_attempt public.quiz_table%rowtype;
begin
    if v_user_id is null or not exists (
        select 1 from public.users u
        where u.id = v_user_id and lower(u.role) = 'student'
    ) then
        raise exception 'Student authentication is required' using errcode = '42501';
    end if;
    if p_answers is null
       or pg_catalog.jsonb_typeof(p_answers) is distinct from 'object' then
        raise exception 'Invalid quiz submission' using errcode = '22023';
    end if;
    select m.course_id into v_course_id
    from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = p_quiz_id;
    if v_course_id is null then
        raise exception 'Quiz not found' using errcode = 'P0002';
    end if;
    if not exists (
        select 1 from public.enrollment e
        where e.user_id = v_user_id and e.course_id = v_course_id
    ) then
        raise exception 'Enrollment is required' using errcode = '42501';
    end if;
    if exists (
        select 1
        from pg_catalog.jsonb_object_keys(p_answers) supplied(question_id)
        where not exists (
            select 1 from public.question q
            where q.id::text = supplied.question_id
              and q.quizzes_id = p_quiz_id
        )
    ) then
        raise exception 'Answer keys must belong to this quiz' using errcode = '22023';
    end if;
    select pg_catalog.count(*), pg_catalog.count(*) filter (
        where pg_catalog.lower(pg_catalog.btrim(options.correct_answer))
            = pg_catalog.lower(pg_catalog.btrim(p_answers ->> question_row.id::text))
    )
    into v_total, v_score
    from public.question question_row
    join public.answer_options options on options.question_id = question_row.id
    where question_row.quizzes_id = p_quiz_id;
    if v_total = 0 then
        raise exception 'Quiz has no answerable questions' using errcode = '22023';
    end if;
    select q.xp_value into v_xp from public.quizzes q where q.id = p_quiz_id;

    insert into public.quiz_table (user_id, score, is_passed, quiz_id, total_qns)
    values (
        v_user_id,
        v_score,
        (v_score * 100 >= v_total * v_pass_percent),
        p_quiz_id,
        v_total
    )
    returning * into v_attempt;

    if v_attempt.is_passed and v_xp > 0 then
        perform pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtext(v_user_id::text),
            pg_catalog.hashtext(p_quiz_id::text)
        );
        if not exists (
            select 1 from public.xp_events x
            where x.user_id = v_user_id
              and x.source_type = 'quiz'
              and x.source_id = p_quiz_id
        ) then
            insert into public.xp_events (user_id, source_type, source_id, points)
            values (v_user_id, 'quiz', p_quiz_id, v_xp);
        end if;
    end if;
    return pg_catalog.to_jsonb(v_attempt);
end;
$$;

create or replace function public.grade_lms_assignment_submission(
    p_submission_id uuid,
    p_score integer,
    p_xp_value integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_submission public.assignment_upload%rowtype;
    v_student_id uuid;
    v_total_score integer;
    v_course_id uuid;
begin
    select upload_row.user_id, m.course_id, a.total_score
    into v_student_id, v_course_id, v_total_score
    from public.assignment_upload upload_row
    join public.module m on m.id = upload_row.module_id
    left join public.assignment a on a.id = upload_row.assignment_id
    where upload_row.id = p_submission_id
    for update of upload_row;
    if not found then
        raise exception 'Assignment submission not found' using errcode = 'P0002';
    end if;
    if v_user_id is null or not public.is_lms_staff(v_course_id) then
        raise exception 'Course staff access is required' using errcode = '42501';
    end if;
    if p_score < 0
       or (v_total_score is not null and p_score > v_total_score)
       or p_xp_value is null
       or p_xp_value < 0 then
        raise exception 'Invalid assignment score or XP value' using errcode = '22023';
    end if;

    update public.assignment_upload
    set score = p_score, xp_value = p_xp_value
    where id = p_submission_id
    returning * into v_submission;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_student_id::text),
        pg_catalog.hashtext(p_submission_id::text)
    );
    if exists (
        select 1 from public.xp_events x
        where x.user_id = v_student_id
          and x.source_type = 'assignment'
          and x.source_id = p_submission_id
    ) then
        update public.xp_events
        set points = p_xp_value
        where user_id = v_student_id
          and source_type = 'assignment'
          and source_id = p_submission_id;
    elsif p_xp_value > 0 then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (v_student_id, 'assignment', p_submission_id, p_xp_value);
    end if;
    return pg_catalog.to_jsonb(v_submission);
end;
$$;

revoke all on function public.complete_lms_lesson(uuid) from public, anon;
revoke all on function public.save_lms_answer_options(uuid, jsonb, text) from public, anon;
revoke all on function public.get_lms_quiz_questions(uuid) from public;
revoke all on function public.submit_lms_quiz_attempt(uuid, jsonb) from public, anon;
revoke all on function public.grade_lms_assignment_submission(uuid, integer, integer) from public, anon;
grant execute on function public.complete_lms_lesson(uuid) to authenticated;
grant execute on function public.save_lms_answer_options(uuid, jsonb, text) to authenticated;
grant execute on function public.get_lms_quiz_questions(uuid) to anon, authenticated;
grant execute on function public.submit_lms_quiz_attempt(uuid, jsonb) to authenticated;
grant execute on function public.grade_lms_assignment_submission(uuid, integer, integer) to authenticated;
-- <<< END 20261125161500_lms_workflows_and_rls.sql

-- >>> BEGIN 20261126174800_tutor_signup_role.sql
create or replace function public.handle_new_auth_user()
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
        case lower(coalesce(new.raw_user_meta_data ->> 'role', ''))
            when 'tutor' then 'Tutor'
            else 'Student'
        end
    )
    on conflict (id) do nothing;
    return new;
end;
$$;

revoke all on function public.handle_new_auth_user() from public, anon, authenticated;

grant usage on schema public to anon, authenticated;
grant select on table public.users, public.course to anon, authenticated;
-- <<< END 20261126174800_tutor_signup_role.sql

-- >>> BEGIN 20261126182600_repair_public_course_read_access.sql
grant usage on schema public to anon, authenticated;
grant select on table public.users, public.course to anon, authenticated;

alter table public.users enable row level security;
alter table public.course enable row level security;

drop policy if exists "Users can read their own profile" on public.users;
create policy "Users can read their own profile"
on public.users for select to authenticated
using (id = (select auth.uid()));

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
-- <<< END 20261126182600_repair_public_course_read_access.sql

-- >>> BEGIN 20261126194500_course_outcomes_requirements.sql
alter table public.course
    add column outcomes jsonb not null default '[]'::jsonb,
    add column requirements jsonb not null default '[]'::jsonb,
    add constraint course_outcomes_text_array check (
        jsonb_typeof(outcomes) = 'array'
        and not jsonb_path_exists(outcomes, '$[*] ? (@.type() != "string")')
    ),
    add constraint course_requirements_text_array check (
        jsonb_typeof(requirements) = 'array'
        and not jsonb_path_exists(requirements, '$[*] ? (@.type() != "string")')
    );
-- <<< END 20261126194500_course_outcomes_requirements.sql

-- >>> BEGIN 20261126220000_repair_public_category_read_access.sql
grant usage on schema public to anon, authenticated;
grant select on table public.categories to anon, authenticated;

alter table public.categories enable row level security;

drop policy if exists "Categories are readable" on public.categories;
create policy "Categories are readable"
on public.categories for select to anon, authenticated
using (true);
-- <<< END 20261126220000_repair_public_category_read_access.sql

-- >>> BEGIN 20261127044500_admin_category_write_access.sql
grant usage on schema public to anon, authenticated;
grant select on table public.categories to anon, authenticated;
grant insert, update, delete on table public.categories to authenticated;

alter table public.categories enable row level security;

drop policy if exists "Categories are readable" on public.categories;
create policy "Categories are readable"
on public.categories for select to anon, authenticated
using (true);

drop policy if exists "Admins manage categories" on public.categories;
create policy "Admins manage categories"
on public.categories for all to authenticated
using (
    exists (
        select 1 from public.users u
        where u.id = (select auth.uid()) and lower(u.role) = 'admin'
    )
)
with check (
    exists (
        select 1 from public.users u
        where u.id = (select auth.uid()) and lower(u.role) = 'admin'
    )
);
-- <<< END 20261127044500_admin_category_write_access.sql

-- >>> BEGIN 20261127050000_enable_storage_uploads.sql
-- This migration expects both buckets to exist before applying storage policies.
insert into storage.buckets (id, name, public)
values
    ('Profile_Images', 'Profile_Images', true),
    ('Resources', 'Resources', false)
on conflict (id) do nothing;

do $$
begin
    if not exists (select 1 from storage.buckets where id = 'Profile_Images') then
        raise exception 'Supabase Storage bucket Profile_Images must exist.';
    end if;
    if not exists (select 1 from storage.buckets where id = 'Resources') then
        raise exception 'Supabase Storage bucket Resources must exist.';
    end if;
end;
$$;

update storage.buckets
set public = true,
    file_size_limit = 5242880,
    allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp']
where id = 'Profile_Images';

update storage.buckets
set public = false,
    file_size_limit = 104857600,
    allowed_mime_types = array[
        'image/jpeg',
        'image/png',
        'image/webp',
        'application/pdf',
        'application/vnd.ms-powerpoint',
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'audio/mpeg',
        'video/mp4'
    ]
where id = 'Resources';

drop policy if exists "Users upload own profile images" on storage.objects;
create policy "Users upload own profile images"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'Profile_Images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
);

drop policy if exists "Users delete own profile images" on storage.objects;
create policy "Users delete own profile images"
on storage.objects for delete to authenticated
using (
    bucket_id = 'Profile_Images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
);

drop policy if exists "Course staff upload resources" on storage.objects;
create policy "Course staff upload resources"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'Resources'
    and array_length(storage.foldername(name), 1) = 2
    and exists (
        select 1
        from public.module m
        where m.id::text = (storage.foldername(name))[2]
          and m.course_id::text = (storage.foldername(name))[1]
          and public.is_lms_staff(m.course_id)
    )
);

drop policy if exists "Course staff delete resources" on storage.objects;
create policy "Course staff delete resources"
on storage.objects for delete to authenticated
using (
    bucket_id = 'Resources'
    and array_length(storage.foldername(name), 1) = 2
    and exists (
        select 1
        from public.module m
        where m.id::text = (storage.foldername(name))[2]
          and m.course_id::text = (storage.foldername(name))[1]
          and public.is_lms_staff(m.course_id)
    )
);

drop policy if exists "Enrolled students and course staff read resources" on storage.objects;
create policy "Enrolled students and course staff read resources"
on storage.objects for select to authenticated
using (
    bucket_id = 'Resources'
    and array_length(storage.foldername(name), 1) = 2
    and exists (
        select 1
        from public.module m
        where m.id::text = (storage.foldername(name))[2]
          and m.course_id::text = (storage.foldername(name))[1]
          and (
              public.is_lms_staff(m.course_id)
              or exists (
                  select 1
                  from public.enrollment e
                  where e.course_id = m.course_id
                    and e.user_id = (select auth.uid())
              )
          )
    )
);

create or replace function public.set_own_profile_avatar(p_avatar_url text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
    if auth.uid() is null then
        raise exception 'Authentication is required.'
            using errcode = '42501';
    end if;
    if p_avatar_url is null or length(p_avatar_url) > 2048 then
        raise exception 'Avatar URL must be at most 2048 characters.'
            using errcode = '22023';
    end if;

    update public.users
    set avatar = p_avatar_url
    where id = (select auth.uid());

    if not found then
        raise exception 'Profile not found.'
            using errcode = 'P0002';
    end if;
end;
$$;

revoke all on function public.set_own_profile_avatar(text) from public, anon, authenticated;
grant execute on function public.set_own_profile_avatar(text) to authenticated;
-- <<< END 20261127050000_enable_storage_uploads.sql

-- >>> BEGIN 20261127053500_course_thumbnails.sql
alter table public.course
    add column if not exists thumbnail_url text;

insert into storage.buckets (
    id,
    name,
    public,
    file_size_limit,
    allowed_mime_types
)
values (
    'Course_Thumbnails',
    'Course_Thumbnails',
    true,
    5242880,
    array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Course staff upload course thumbnails" on storage.objects;
create policy "Course staff upload course thumbnails"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'Course_Thumbnails'
    and array_length(storage.foldername(name), 1) = 1
    and exists (
        select 1
        from public.course c
        where c.id::text = (storage.foldername(name))[1]
          and public.is_lms_staff(c.id)
    )
);

drop policy if exists "Course staff delete course thumbnails" on storage.objects;
create policy "Course staff delete course thumbnails"
on storage.objects for delete to authenticated
using (
    bucket_id = 'Course_Thumbnails'
    and array_length(storage.foldername(name), 1) = 1
    and exists (
        select 1
        from public.course c
        where c.id::text = (storage.foldername(name))[1]
          and public.is_lms_staff(c.id)
    )
);
-- <<< END 20261127053500_course_thumbnails.sql

-- >>> BEGIN 20261127061000_public_course_instructor.sql
create or replace function public.get_public_course_instructor(p_course_id uuid)
returns table (
    id uuid,
    first_name text,
    second_name text,
    avatar varchar,
    country text,
    socials jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
    select u.id, u.first_name, u.second_name, u.avatar, u.country, u.socials
    from public.course c
    join public.users u on u.id = c.instructor_id
    where c.id = p_course_id
      and c.status = 'Published';
$$;

revoke all on function public.get_public_course_instructor(uuid) from public, anon, authenticated;
grant execute on function public.get_public_course_instructor(uuid) to anon, authenticated;
-- <<< END 20261127061000_public_course_instructor.sql

-- >>> BEGIN 20261127065000_course_thumbnail_staging_uploads.sql
insert into storage.buckets (
    id,
    name,
    public,
    file_size_limit,
    allowed_mime_types
)
values (
    'Course_Thumbnails',
    'Course_Thumbnails',
    true,
    5242880,
    array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Tutor and Admin upload staged course thumbnails" on storage.objects;
create policy "Tutor and Admin upload staged course thumbnails"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'Course_Thumbnails'
    and storage.foldername(name) = array['courses', 'thumbnails']
    and exists (
        select 1
        from public.users u
        where u.id = (select auth.uid())
          and lower(u.role) in ('tutor', 'admin')
    )
);
-- <<< END 20261127065000_course_thumbnail_staging_uploads.sql

-- >>> BEGIN 20261127070000_any_authenticated_user_avatar_uploads.sql
insert into storage.buckets (
    id,
    name,
    public,
    file_size_limit,
    allowed_mime_types
)
values (
    'Profile_Images',
    'Profile_Images',
    true,
    5242880,
    array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Users upload own profile images" on storage.objects;
create policy "Users upload own profile images"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'Profile_Images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
);

drop policy if exists "Users delete own profile images" on storage.objects;
create policy "Users delete own profile images"
on storage.objects for delete to authenticated
using (
    bucket_id = 'Profile_Images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
);
-- <<< END 20261127070000_any_authenticated_user_avatar_uploads.sql

-- >>> BEGIN 20261127072000_course_instructor_bio.sql
alter table public.users
    add column if not exists bio text not null default '';

drop function if exists public.get_public_course_instructor(uuid);
create function public.get_public_course_instructor(p_course_id uuid)
returns table (
    id uuid,
    first_name text,
    second_name text,
    avatar varchar,
    country text,
    socials jsonb,
    bio text
)
language sql
stable
security definer
set search_path = ''
as $$
    select u.id, u.first_name, u.second_name, u.avatar, u.country, u.socials, u.bio
    from public.course c
    join public.users u on u.id = c.instructor_id
    where c.id = p_course_id
      and c.status = 'Published';
$$;

revoke all on function public.get_public_course_instructor(uuid) from public, anon, authenticated;
grant execute on function public.get_public_course_instructor(uuid) to anon, authenticated;
-- <<< END 20261127072000_course_instructor_bio.sql

-- >>> BEGIN 20261129070000_tutor_student_enrollments.sql
create or replace function public.get_tutor_student_enrollments()
returns table (
    id uuid,
    user_id uuid,
    course_id uuid,
    created_at timestamptz,
    avatar varchar,
    first_name text,
    second_name text,
    email text,
    course_title text,
    progress integer
)
language sql
stable
security definer
set search_path = ''
as $$
    select
        e.id,
        e.user_id,
        e.course_id,
        e.created_at,
        student.avatar,
        student.first_name,
        student.second_name,
        student.email,
        c.title as course_title,
        coalesce(progress.percent_complete, 0)::integer as progress
    from public.enrollment e
    join public.course c on c.id = e.course_id
    join public.users student on student.id = e.user_id
    cross join public.users caller
    left join lateral (
        select case
            when count(l.id) = 0 then 0
            else floor(
                count(*) filter (where lp.completed_at is not null) * 100.0
                / count(l.id)
            )
        end as percent_complete
        from public.module m
        join public.lesson l on l.module_id = m.id
        left join public.lesson_progress lp
            on lp.lesson_id = l.id
           and lp.user_id = e.user_id
        where m.course_id = e.course_id
    ) progress on true
    where caller.id = (select auth.uid())
      and (
          lower(caller.role) = 'admin'
          or (
              lower(caller.role) = 'tutor'
              and c.instructor_id = (select auth.uid())
          )
      )
    order by e.created_at desc;
$$;

revoke all on function public.get_tutor_student_enrollments() from public, anon, authenticated;
grant execute on function public.get_tutor_student_enrollments() to authenticated;
-- <<< END 20261129070000_tutor_student_enrollments.sql

-- >>> BEGIN 20261129073500_automatic_course_forums.sql
create or replace function public.create_forum_for_new_course()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    insert into public.forums (course_id)
    values (new.id)
    on conflict (course_id) do nothing;
    return new;
end;
$$;

revoke all on function public.create_forum_for_new_course() from public, anon, authenticated;

drop trigger if exists course_create_forum on public.course;
create trigger course_create_forum
after insert on public.course
for each row
execute function public.create_forum_for_new_course();

insert into public.forums (course_id)
select c.id
from public.course c
on conflict (course_id) do nothing;
-- <<< END 20261129073500_automatic_course_forums.sql

-- >>> BEGIN 20261129111700_course_certificates.sql
alter table public.course
    add column certificate boolean not null default false;
-- <<< END 20261129111700_course_certificates.sql

-- >>> BEGIN 20261130001500_course_timetable_attempts.sql
alter table public.course
    add column timeframe_days integer not null default 30,
    add column weekly_plan jsonb not null default '[]'::jsonb,
    add constraint course_timeframe_days_valid check (timeframe_days between 1 and 3650),
    add constraint course_weekly_plan_array check (jsonb_typeof(weekly_plan) = 'array');

alter table public.enrollment
    drop constraint enrollment_user_id_course_id_key,
    add column attempt_number integer not null default 1,
    add column starts_at timestamptz not null default now(),
    add column timeframe_days integer not null default 30,
    add column weekly_plan_snapshot jsonb not null default '[]'::jsonb,
    add column expires_at timestamptz,
    add column progress_snapshot jsonb not null default '[]'::jsonb;

update public.enrollment e
set starts_at = now(),
    timeframe_days = c.timeframe_days,
    weekly_plan_snapshot = c.weekly_plan,
    expires_at = now() + pg_catalog.make_interval(days => c.timeframe_days * 2)
from public.course c
where c.id = e.course_id;

alter table public.enrollment
    alter column expires_at set not null,
    add constraint enrollment_attempt_number_valid check (attempt_number > 0),
    add constraint enrollment_timeframe_days_valid check (timeframe_days between 1 and 3650),
    add constraint enrollment_weekly_plan_snapshot_array
        check (jsonb_typeof(weekly_plan_snapshot) = 'array'),
    add constraint enrollment_progress_snapshot_array
        check (jsonb_typeof(progress_snapshot) = 'array'),
    add constraint enrollment_user_course_attempt_key
        unique (user_id, course_id, attempt_number);

create table public.enrollment_weekly_task_progress (
    id uuid primary key default gen_random_uuid(),
    enrollment_id uuid not null references public.enrollment (id) on delete cascade,
    user_id uuid not null references public.users (id) on delete cascade,
    task_id uuid not null,
    completed_at timestamptz not null default now(),
    unique (enrollment_id, task_id)
);

alter table public.enrollment_weekly_task_progress enable row level security;
revoke all on public.enrollment_weekly_task_progress from public, anon, authenticated;
grant select on public.enrollment_weekly_task_progress to authenticated;

drop policy if exists "Students and course staff read weekly task progress"
    on public.enrollment_weekly_task_progress;
create policy "Students read own weekly task progress"
on public.enrollment_weekly_task_progress for select to authenticated
using (user_id = (select auth.uid()));

create or replace function public.has_lms_enrollment_access(
    p_course_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.enrollment e
        where e.user_id = (select auth.uid())
          and e.course_id = p_course_id
          and (e.completed_at is not null or e.expires_at > pg_catalog.now())
    );
$$;

create or replace function public.has_active_lms_enrollment(
    p_course_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.enrollment e
        where e.user_id = (select auth.uid())
          and e.course_id = p_course_id
          and e.completed_at is null
          and e.expires_at > pg_catalog.now()
    );
$$;

revoke all on function public.has_lms_enrollment_access(uuid)
    from public, anon, authenticated;
revoke all on function public.has_active_lms_enrollment(uuid)
    from public, anon, authenticated;
grant execute on function public.has_lms_enrollment_access(uuid)
    to authenticated;
grant execute on function public.has_active_lms_enrollment(uuid)
    to authenticated;

create or replace function public.can_access_lms_course(p_course_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.course c
        where c.id = p_course_id
          and (
              public.is_lms_staff(c.id)
              or public.has_lms_enrollment_access(c.id)
              or (
                  c.status = 'Published'
                  and (
                      (select auth.uid()) is null
                      or not exists (
                          select 1
                          from public.enrollment e
                          where e.user_id = (select auth.uid())
                            and e.course_id = c.id
                      )
                  )
              )
          )
    );
$$;

drop policy if exists "Enrolled students create lesson comments" on public.comments;
create policy "Enrolled students create lesson comments"
on public.comments for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1
        from public.lesson l
        join public.module m on m.id = l.module_id
        where l.id = lesson_id
          and public.has_active_lms_enrollment(m.course_id)
    )
);

drop policy if exists "Enrolled students submit assignment uploads" on public.assignment_upload;
create policy "Enrolled students submit assignment uploads"
on public.assignment_upload for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1
        from public.module m
        where m.id = module_id
          and public.has_active_lms_enrollment(m.course_id)
    )
);

drop policy if exists "Enrolled students and course staff read resources" on storage.objects;
create policy "Enrolled students and course staff read resources"
on storage.objects for select to authenticated
using (
    bucket_id = 'Resources'
    and array_length(storage.foldername(name), 1) = 2
    and exists (
        select 1
        from public.module m
        where m.id::text = (storage.foldername(name))[2]
          and m.course_id::text = (storage.foldername(name))[1]
          and (
              public.is_lms_staff(m.course_id)
              or public.has_lms_enrollment_access(m.course_id)
          )
    )
);

create or replace function public.complete_lms_lesson(p_lesson_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course_id uuid;
    v_enrollment_id uuid;
    v_xp integer;
    v_progress public.lesson_progress%rowtype;
    v_was_complete boolean;
begin
    if v_user_id is null or not exists (
        select 1 from public.users u
        where u.id = v_user_id and lower(u.role) = 'student'
    ) then
        raise exception 'Student authentication is required' using errcode = '42501';
    end if;

    select m.course_id, l.xp_value into v_course_id, v_xp
    from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = p_lesson_id;
    if v_course_id is null then
        raise exception 'Lesson not found' using errcode = 'P0002';
    end if;

    select e.id into v_enrollment_id
    from public.enrollment e
    where e.user_id = v_user_id
      and e.course_id = v_course_id
      and e.completed_at is null
      and e.expires_at > pg_catalog.now()
    order by e.attempt_number desc
    limit 1
    for update;
    if v_enrollment_id is null then
        raise exception 'An active enrollment is required' using errcode = '42501';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_lesson_id::text)
    );
    select * into v_progress
    from public.lesson_progress p
    where p.user_id = v_user_id and p.lesson_id = p_lesson_id
    for update;
    v_was_complete := found and v_progress.completed_at is not null;

    if not found then
        insert into public.lesson_progress (user_id, lesson_id, completed_at)
        values (v_user_id, p_lesson_id, pg_catalog.now())
        returning * into v_progress;
    elsif not v_was_complete then
        update public.lesson_progress
        set completed_at = pg_catalog.now()
        where id = v_progress.id
        returning * into v_progress;
    end if;

    if not v_was_complete and v_xp > 0 then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (v_user_id, 'lesson', p_lesson_id, v_xp)
        on conflict do nothing;
    end if;

    if not exists (
        select 1
        from public.lesson l
        join public.module m on m.id = l.module_id
        left join public.lesson_progress p
          on p.lesson_id = l.id
         and p.user_id = v_user_id
         and p.completed_at is not null
        where m.course_id = v_course_id and p.id is null
    ) then
        update public.enrollment
        set completed_at = coalesce(completed_at, pg_catalog.now()::text)
        where id = v_enrollment_id;
    end if;
    return pg_catalog.to_jsonb(v_progress);
end;
$$;

create or replace function public.create_lms_enrollment(p_course_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course public.course%rowtype;
    v_previous public.enrollment%rowtype;
    v_attempt_number integer := 1;
    v_start timestamptz := pg_catalog.now();
    v_progress jsonb;
    v_enrollment public.enrollment%rowtype;
begin
    if v_user_id is null or not exists (
        select 1 from public.users u
        where u.id = v_user_id and lower(u.role) = 'student'
    ) then
        raise exception 'Student authentication is required' using errcode = '42501';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_course_id::text)
    );

    select * into v_course
    from public.course c
    where c.id = p_course_id and c.status = 'Published'
    for share;
    if not found then
        raise exception 'Published course not found' using errcode = 'P0002';
    end if;

    select * into v_previous
    from public.enrollment e
    where e.user_id = v_user_id and e.course_id = p_course_id
    order by e.attempt_number desc
    limit 1
    for update;

    if found then
        if v_previous.completed_at is not null then
            raise exception 'This course has already been completed'
                using errcode = '23505';
        end if;
        if v_previous.expires_at > v_start then
            raise exception 'An active course enrollment already exists'
                using errcode = '23505';
        end if;

        v_attempt_number := v_previous.attempt_number + 1;
        select coalesce(
            pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'lesson_id', lp.lesson_id,
                    'completed_at', lp.completed_at
                )
                order by lp.lesson_id
            ),
            '[]'::jsonb
        )
        into v_progress
        from public.lesson_progress lp
        join public.lesson l on l.id = lp.lesson_id
        join public.module m on m.id = l.module_id
        where lp.user_id = v_user_id
          and m.course_id = p_course_id
          and lp.completed_at is not null;

        update public.enrollment
        set progress_snapshot = v_progress
        where id = v_previous.id;

        update public.lesson_progress lp
        set completed_at = null
        from public.lesson l
        join public.module m on m.id = l.module_id
        where lp.lesson_id = l.id
          and m.course_id = p_course_id
          and lp.user_id = v_user_id;
    end if;

    insert into public.enrollment (
        user_id,
        course_id,
        created_at,
        updated_at,
        starts_at,
        timeframe_days,
        weekly_plan_snapshot,
        expires_at,
        attempt_number
    )
    values (
        v_user_id,
        p_course_id,
        v_start,
        v_start,
        v_start,
        v_course.timeframe_days,
        v_course.weekly_plan,
        v_start + pg_catalog.make_interval(days => v_course.timeframe_days * 2),
        v_attempt_number
    )
    returning * into v_enrollment;

    return pg_catalog.to_jsonb(v_enrollment);
end;
$$;

revoke all on function public.create_lms_enrollment(uuid) from public, anon, authenticated;
grant execute on function public.create_lms_enrollment(uuid) to authenticated;
revoke insert on public.enrollment from authenticated;

create or replace function public.set_lms_weekly_task_progress(
    p_enrollment_id uuid,
    p_task_id uuid,
    p_completed boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_enrollment public.enrollment%rowtype;
    v_completed_at timestamptz;
begin
    if (select auth.uid()) is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;
    if p_completed is null then
        raise exception 'completed must be a boolean' using errcode = '22023';
    end if;

    select * into v_enrollment
    from public.enrollment e
    where e.id = p_enrollment_id
      and e.user_id = (select auth.uid())
    for update;
    if not found then
        raise exception 'Enrollment not found' using errcode = 'P0002';
    end if;
    if v_enrollment.completed_at is null
       and v_enrollment.expires_at <= pg_catalog.now() then
        raise exception 'This enrollment has expired' using errcode = '42501';
    end if;
    if not exists (
        select 1
        from pg_catalog.jsonb_array_elements(v_enrollment.weekly_plan_snapshot)
            as weeks(week)
        cross join lateral pg_catalog.jsonb_array_elements(
            coalesce(weeks.week -> 'tasks', '[]'::jsonb)
        ) as tasks(task)
        where tasks.task ->> 'id' = p_task_id::text
    ) then
        raise exception 'Task does not belong to this enrollment plan'
            using errcode = '22023';
    end if;

    if p_completed then
        insert into public.enrollment_weekly_task_progress (
            enrollment_id, user_id, task_id, completed_at
        )
        values (
            v_enrollment.id, v_enrollment.user_id, p_task_id, pg_catalog.now()
        )
        on conflict (enrollment_id, task_id)
        do update set completed_at = excluded.completed_at
        returning completed_at into v_completed_at;
    else
        delete from public.enrollment_weekly_task_progress
        where enrollment_id = v_enrollment.id and task_id = p_task_id;
    end if;

    return pg_catalog.jsonb_build_object(
        'enrollment_id', v_enrollment.id,
        'task_id', p_task_id,
        'completed', p_completed,
        'completed_at', v_completed_at
    );
end;
$$;

revoke all on function public.set_lms_weekly_task_progress(uuid, uuid, boolean)
    from public, anon, authenticated;
grant execute on function public.set_lms_weekly_task_progress(uuid, uuid, boolean)
    to authenticated;

create or replace function public.prevent_expired_lms_quiz_attempt()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_course_id uuid;
begin
    select m.course_id into v_course_id
    from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = new.quiz_id;
    if new.user_id is distinct from (select auth.uid())
       or not public.has_active_lms_enrollment(v_course_id) then
        raise exception 'An active course enrollment is required'
            using errcode = '42501';
    end if;
    return new;
end;
$$;

revoke all on function public.prevent_expired_lms_quiz_attempt()
    from public, anon, authenticated;

drop trigger if exists quiz_attempt_requires_active_enrollment on public.quiz_table;
create trigger quiz_attempt_requires_active_enrollment
before insert on public.quiz_table
for each row
execute function public.prevent_expired_lms_quiz_attempt();

create or replace function public.get_tutor_student_enrollments()
returns table (
    id uuid,
    user_id uuid,
    course_id uuid,
    created_at timestamptz,
    avatar varchar,
    first_name text,
    second_name text,
    email text,
    course_title text,
    progress integer
)
language sql
stable
security definer
set search_path = ''
as $$
    select
        e.id,
        e.user_id,
        e.course_id,
        e.created_at,
        student.avatar,
        student.first_name,
        student.second_name,
        student.email,
        c.title as course_title,
        coalesce(progress.percent_complete, 0)::integer as progress
    from (
        select distinct on (user_id, course_id) *
        from public.enrollment
        order by user_id, course_id, attempt_number desc, created_at desc
    ) e
    join public.course c on c.id = e.course_id
    join public.users student on student.id = e.user_id
    cross join public.users caller
    left join lateral (
        select case
            when count(l.id) = 0 then 0
            else floor(
                count(*) filter (where lp.completed_at is not null) * 100.0
                / count(l.id)
            )
        end as percent_complete
        from public.module m
        join public.lesson l on l.module_id = m.id
        left join public.lesson_progress lp
            on lp.lesson_id = l.id
           and lp.user_id = e.user_id
        where m.course_id = e.course_id
    ) progress on true
    where caller.id = (select auth.uid())
      and (
          lower(caller.role) = 'admin'
          or (
              lower(caller.role) = 'tutor'
              and c.instructor_id = (select auth.uid())
          )
      )
    order by e.created_at desc;
$$;

revoke all on function public.get_tutor_student_enrollments()
    from public, anon, authenticated;
grant execute on function public.get_tutor_student_enrollments()
    to authenticated;
-- <<< END 20261130001500_course_timetable_attempts.sql

-- >>> BEGIN 20261130002000_course_ratings_and_general_level.sql
alter table public.course
    drop constraint if exists course_level_check,
    add constraint course_level_check
        check (level in ('General', 'Fundamental', 'Intermediate', 'Advanced'));

create table public.course_rating (
    id uuid primary key default gen_random_uuid(),
    course_id uuid not null references public.course (id) on delete cascade,
    user_id uuid not null references public.users (id) on delete cascade,
    rating integer not null check (rating between 1 and 5),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (course_id, user_id)
);

create index course_rating_course_id_idx on public.course_rating (course_id);
alter table public.course_rating enable row level security;
revoke all on public.course_rating from public, anon, authenticated;
grant select, insert, update on public.course_rating to authenticated;

create policy "Students can read their own course ratings"
on public.course_rating for select to authenticated
using (user_id = (select auth.uid()));

create policy "Enrolled students can submit their own ratings"
on public.course_rating for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1
        from public.enrollment e
        where e.user_id = (select auth.uid())
          and e.course_id = course_rating.course_id
          and (
              e.completed_at is not null
              or e.expires_at > pg_catalog.now()
          )
    )
);

create policy "Students can update their own course rating"
on public.course_rating for update to authenticated
using (user_id = (select auth.uid()))
with check (
    user_id = (select auth.uid())
    and exists (
        select 1
        from public.enrollment e
        where e.user_id = (select auth.uid())
          and e.course_id = course_rating.course_id
          and (
              e.completed_at is not null
              or e.expires_at > pg_catalog.now()
          )
    )
);

create function public.get_course_rating_summaries(p_course_ids uuid[])
returns table (course_id uuid, avg_rating numeric, total_reviews bigint)
language sql
stable
security definer
set search_path = ''
as $$
    select
        rating.course_id,
        pg_catalog.round(pg_catalog.avg(rating.rating)::numeric, 1),
        pg_catalog.count(*)
    from public.course_rating rating
    where rating.course_id = any(p_course_ids)
    group by rating.course_id;
$$;

revoke all on function public.get_course_rating_summaries(uuid[])
    from public, anon, authenticated;
grant execute on function public.get_course_rating_summaries(uuid[])
    to anon, authenticated;

create trigger set_course_rating_updated_at
before update on public.course_rating
for each row execute function public.set_updated_at();
-- <<< END 20261130002000_course_ratings_and_general_level.sql

-- >>> BEGIN 20261130002500_course_rating_notes.sql
alter table public.course_rating
    add column note text,
    add constraint course_rating_note_valid check (
        note is null
        or (
            pg_catalog.char_length(note) <= 1000
            and note = pg_catalog.btrim(note)
            and note <> ''
        )
    );

create function public.get_course_rating_notes(p_course_id uuid)
returns table (rating integer, note text, created_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
    select rating.rating, rating.note, rating.created_at
    from public.course_rating rating
    where rating.course_id = p_course_id
      and rating.note is not null
      and exists (
          select 1
          from public.course course
          where course.id = p_course_id
            and course.status = 'Published'
      )
    order by rating.created_at desc;
$$;

revoke all on function public.get_course_rating_notes(uuid)
    from public, anon, authenticated;
grant execute on function public.get_course_rating_notes(uuid)
    to anon, authenticated;
-- <<< END 20261130002500_course_rating_notes.sql

-- >>> BEGIN 20261130003000_weekly_plan_weekly_release.sql
create or replace function public.set_lms_weekly_task_progress(
    p_enrollment_id uuid,
    p_task_id uuid,
    p_completed boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_enrollment public.enrollment%rowtype;
    v_completed_at timestamptz;
    v_available_week integer;
    v_task_week integer;
begin
    if (select auth.uid()) is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;
    if p_completed is null then
        raise exception 'completed must be a boolean' using errcode = '22023';
    end if;

    select * into v_enrollment
    from public.enrollment e
    where e.id = p_enrollment_id
      and e.user_id = (select auth.uid())
    for update;
    if not found then
        raise exception 'Enrollment not found' using errcode = 'P0002';
    end if;
    if v_enrollment.completed_at is null
       and v_enrollment.expires_at <= pg_catalog.now() then
        raise exception 'This enrollment has expired' using errcode = '42501';
    end if;

    v_available_week := greatest(
        1,
        floor(
            extract(epoch from (pg_catalog.now() - v_enrollment.starts_at)) / 604800
        )::integer + 1
    );
    select (weeks.week ->> 'week_number')::integer into v_task_week
    from pg_catalog.jsonb_array_elements(v_enrollment.weekly_plan_snapshot)
        as weeks(week)
    cross join lateral pg_catalog.jsonb_array_elements(
        coalesce(weeks.week -> 'tasks', '[]'::jsonb)
    ) as tasks(task)
    where tasks.task ->> 'id' = p_task_id::text
    limit 1;
    if not found then
        raise exception 'Task does not belong to this enrollment plan'
            using errcode = '22023';
    end if;
    if v_task_week is null then
        raise exception 'Task has an invalid weekly plan week'
            using errcode = '22023';
    end if;
    if v_task_week > v_available_week then
        raise exception 'This weekly task is not available yet'
            using errcode = '42501';
    end if;

    if p_completed then
        insert into public.enrollment_weekly_task_progress (
            enrollment_id, user_id, task_id, completed_at
        )
        values (
            v_enrollment.id, v_enrollment.user_id, p_task_id, pg_catalog.now()
        )
        on conflict (enrollment_id, task_id)
        do update set completed_at = excluded.completed_at
        returning completed_at into v_completed_at;
    else
        delete from public.enrollment_weekly_task_progress
        where enrollment_id = v_enrollment.id and task_id = p_task_id;
    end if;

    return pg_catalog.jsonb_build_object(
        'enrollment_id', v_enrollment.id,
        'task_id', p_task_id,
        'completed', p_completed,
        'completed_at', v_completed_at
    );
end;
$$;

revoke all on function public.set_lms_weekly_task_progress(uuid, uuid, boolean)
    from public, anon, authenticated;
grant execute on function public.set_lms_weekly_task_progress(uuid, uuid, boolean)
    to authenticated;
-- <<< END 20261130003000_weekly_plan_weekly_release.sql

-- >>> BEGIN 20261130004000_sync_active_enrollment_settings.sql
update public.enrollment e
set timeframe_days = c.timeframe_days,
    expires_at = e.starts_at
        + pg_catalog.make_interval(days => c.timeframe_days * 2)
from public.course c
where c.id = e.course_id
  and e.completed_at is null
  and e.expires_at > pg_catalog.now()
  and e.timeframe_days is distinct from c.timeframe_days;

update public.enrollment e
set weekly_plan_snapshot = c.weekly_plan
from public.course c
where c.id = e.course_id
  and e.completed_at is null
  and e.expires_at > pg_catalog.now()
  and e.weekly_plan_snapshot = '[]'::jsonb
  and c.weekly_plan <> '[]'::jsonb;

create or replace function public.sync_active_lms_enrollment_course_settings()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    if new.timeframe_days is distinct from old.timeframe_days then
        update public.enrollment e
        set timeframe_days = new.timeframe_days,
            expires_at = e.starts_at
                + pg_catalog.make_interval(days => new.timeframe_days * 2)
        where e.course_id = new.id
          and e.completed_at is null
          and e.expires_at > pg_catalog.now();
    end if;

    if new.weekly_plan is distinct from old.weekly_plan
       and new.weekly_plan <> '[]'::jsonb then
        update public.enrollment e
        set weekly_plan_snapshot = new.weekly_plan
        where e.course_id = new.id
          and e.completed_at is null
          and e.expires_at > pg_catalog.now()
          and e.weekly_plan_snapshot = '[]'::jsonb;
    end if;

    return new;
end;
$$;

revoke all on function public.sync_active_lms_enrollment_course_settings()
    from public, anon, authenticated;

create trigger sync_active_lms_enrollment_course_settings
after update of timeframe_days, weekly_plan on public.course
for each row
when (
    old.timeframe_days is distinct from new.timeframe_days
    or old.weekly_plan is distinct from new.weekly_plan
)
execute function public.sync_active_lms_enrollment_course_settings();
-- <<< END 20261130004000_sync_active_enrollment_settings.sql

-- >>> BEGIN 20261130005000_auto_complete_curriculum_tasks.sql
create or replace function public.set_lms_weekly_task_progress(
    p_enrollment_id uuid,
    p_task_id uuid,
    p_completed boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_enrollment public.enrollment%rowtype;
    v_completed_at timestamptz;
    v_available_week integer;
    v_task jsonb;
    v_task_week integer;
begin
    if (select auth.uid()) is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;
    if p_completed is null then
        raise exception 'completed must be a boolean' using errcode = '22023';
    end if;

    select * into v_enrollment
    from public.enrollment e
    where e.id = p_enrollment_id
      and e.user_id = (select auth.uid())
    for update;
    if not found then
        raise exception 'Enrollment not found' using errcode = 'P0002';
    end if;
    if v_enrollment.completed_at is null
       and v_enrollment.expires_at <= pg_catalog.now() then
        raise exception 'This enrollment has expired' using errcode = '42501';
    end if;

    v_available_week := greatest(
        1,
        floor(
            extract(epoch from (pg_catalog.now() - v_enrollment.starts_at)) / 604800
        )::integer + 1
    );
    select
        tasks.task,
        (weeks.week ->> 'week_number')::integer
    into v_task, v_task_week
    from pg_catalog.jsonb_array_elements(v_enrollment.weekly_plan_snapshot)
        as weeks(week)
    cross join lateral pg_catalog.jsonb_array_elements(
        coalesce(weeks.week -> 'tasks', '[]'::jsonb)
    ) as tasks(task)
    where tasks.task ->> 'id' = p_task_id::text
    limit 1;
    if not found then
        raise exception 'Task does not belong to this enrollment plan'
            using errcode = '22023';
    end if;
    if v_task_week is null then
        raise exception 'Task has an invalid weekly plan week'
            using errcode = '22023';
    end if;
    if v_task_week > v_available_week then
        raise exception 'This weekly task is not available yet'
            using errcode = '42501';
    end if;
    if v_task ? 'module_id' or v_task ? 'lesson_id' then
        raise exception 'Curriculum-linked weekly tasks are completed automatically'
            using errcode = '22023';
    end if;

    if p_completed then
        insert into public.enrollment_weekly_task_progress (
            enrollment_id, user_id, task_id, completed_at
        )
        values (
            v_enrollment.id, v_enrollment.user_id, p_task_id, pg_catalog.now()
        )
        on conflict (enrollment_id, task_id)
        do update set completed_at = excluded.completed_at
        returning completed_at into v_completed_at;
    else
        delete from public.enrollment_weekly_task_progress
        where enrollment_id = v_enrollment.id and task_id = p_task_id;
    end if;

    return pg_catalog.jsonb_build_object(
        'enrollment_id', v_enrollment.id,
        'task_id', p_task_id,
        'completed', p_completed,
        'completed_at', v_completed_at
    );
end;
$$;

revoke all on function public.set_lms_weekly_task_progress(uuid, uuid, boolean)
    from public, anon, authenticated;
grant execute on function public.set_lms_weekly_task_progress(uuid, uuid, boolean)
    to authenticated;
-- <<< END 20261130005000_auto_complete_curriculum_tasks.sql

-- >>> BEGIN 20261203190000_tutor_course_learning_access.sql
drop policy if exists "Enrolled students and course staff read resources"
    on storage.objects;
drop policy if exists "Course learners read resources" on storage.objects;
create policy "Course learners read resources"
on storage.objects for select to authenticated
using (
    bucket_id = 'Resources'
    and array_length(storage.foldername(name), 1) = 2
    and exists (
        select 1
        from public.module m
        where m.id::text = (storage.foldername(name))[2]
          and m.course_id::text = (storage.foldername(name))[1]
          and (
              public.is_lms_staff(m.course_id)
              or public.has_lms_enrollment_access(m.course_id)
              or exists (
                  select 1
                  from public.course c
                  join public.users profile
                    on profile.id = (select auth.uid())
                  where c.id = m.course_id
                    and c.status = 'Published'
                    and lower(profile.role) = 'tutor'
              )
          )
    )
);
-- <<< END 20261203190000_tutor_course_learning_access.sql

-- >>> BEGIN 20261203191000_tutor_course_learner_enrollments.sql
create or replace function public.can_learn_lms_course(p_course_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.users u
        join public.course c on c.id = p_course_id
        where u.id = (select auth.uid())
          and (
              lower(u.role) = 'student'
              or (
                  lower(u.role) = 'tutor'
                  and c.instructor_id <> u.id
                  and c.status = 'Published'
              )
          )
    );
$$;

revoke all on function public.can_learn_lms_course(uuid) from public, anon;
grant execute on function public.can_learn_lms_course(uuid) to authenticated;

create or replace function public.create_lms_enrollment(p_course_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course public.course%rowtype;
    v_previous public.enrollment%rowtype;
    v_attempt_number integer := 1;
    v_start timestamptz := pg_catalog.now();
    v_progress jsonb;
    v_enrollment public.enrollment%rowtype;
begin
    if v_user_id is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_course_id::text)
    );

    select * into v_course
    from public.course c
    where c.id = p_course_id and c.status = 'Published'
    for share;
    if not found then
        raise exception 'Published course not found' using errcode = 'P0002';
    end if;
    if not public.can_learn_lms_course(p_course_id) then
        raise exception 'Only students and tutors learning another tutor''s published course may enroll'
            using errcode = '42501';
    end if;

    select * into v_previous
    from public.enrollment e
    where e.user_id = v_user_id and e.course_id = p_course_id
    order by e.attempt_number desc
    limit 1
    for update;

    if found then
        if v_previous.completed_at is not null then
            raise exception 'This course has already been completed'
                using errcode = '23505';
        end if;
        if v_previous.expires_at > v_start then
            raise exception 'An active course enrollment already exists'
                using errcode = '23505';
        end if;

        v_attempt_number := v_previous.attempt_number + 1;
        select coalesce(
            pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'lesson_id', lp.lesson_id,
                    'completed_at', lp.completed_at
                )
                order by lp.lesson_id
            ),
            '[]'::jsonb
        )
        into v_progress
        from public.lesson_progress lp
        join public.lesson l on l.id = lp.lesson_id
        join public.module m on m.id = l.module_id
        where lp.user_id = v_user_id
          and m.course_id = p_course_id
          and lp.completed_at is not null;

        update public.enrollment
        set progress_snapshot = v_progress
        where id = v_previous.id;

        update public.lesson_progress lp
        set completed_at = null
        from public.lesson l
        join public.module m on m.id = l.module_id
        where lp.lesson_id = l.id
          and m.course_id = p_course_id
          and lp.user_id = v_user_id;
    end if;

    insert into public.enrollment (
        user_id,
        course_id,
        created_at,
        updated_at,
        starts_at,
        timeframe_days,
        weekly_plan_snapshot,
        expires_at,
        attempt_number
    )
    values (
        v_user_id,
        p_course_id,
        v_start,
        v_start,
        v_start,
        v_course.timeframe_days,
        v_course.weekly_plan,
        v_start + pg_catalog.make_interval(days => v_course.timeframe_days * 2),
        v_attempt_number
    )
    returning * into v_enrollment;

    return pg_catalog.to_jsonb(v_enrollment);
end;
$$;

create or replace function public.complete_lms_lesson(p_lesson_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course_id uuid;
    v_enrollment_id uuid;
    v_xp integer;
    v_progress public.lesson_progress%rowtype;
    v_was_complete boolean;
begin
    if v_user_id is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;

    select m.course_id, l.xp_value into v_course_id, v_xp
    from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = p_lesson_id;
    if v_course_id is null then
        raise exception 'Lesson not found' using errcode = 'P0002';
    end if;
    if not public.can_learn_lms_course(v_course_id) then
        raise exception 'Only students and tutors learning another tutor''s published course may complete lessons'
            using errcode = '42501';
    end if;

    select e.id into v_enrollment_id
    from public.enrollment e
    where e.user_id = v_user_id
      and e.course_id = v_course_id
      and e.completed_at is null
      and e.expires_at > pg_catalog.now()
    order by e.attempt_number desc
    limit 1
    for update;
    if v_enrollment_id is null then
        raise exception 'An active enrollment is required' using errcode = '42501';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_lesson_id::text)
    );
    select * into v_progress
    from public.lesson_progress p
    where p.user_id = v_user_id and p.lesson_id = p_lesson_id
    for update;
    v_was_complete := found and v_progress.completed_at is not null;

    if not found then
        insert into public.lesson_progress (user_id, lesson_id, completed_at)
        values (v_user_id, p_lesson_id, pg_catalog.now())
        returning * into v_progress;
    elsif not v_was_complete then
        update public.lesson_progress
        set completed_at = pg_catalog.now()
        where id = v_progress.id
        returning * into v_progress;
    end if;

    if not v_was_complete and v_xp > 0 then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (v_user_id, 'lesson', p_lesson_id, v_xp)
        on conflict do nothing;
    end if;

    if not exists (
        select 1
        from public.lesson l
        join public.module m on m.id = l.module_id
        left join public.lesson_progress p
          on p.lesson_id = l.id
         and p.user_id = v_user_id
         and p.completed_at is not null
        where m.course_id = v_course_id and p.id is null
    ) then
        update public.enrollment
        set completed_at = coalesce(completed_at, pg_catalog.now()::text)
        where id = v_enrollment_id;
    end if;
    return pg_catalog.to_jsonb(v_progress);
end;
$$;

create or replace function public.submit_lms_quiz_attempt(
    p_quiz_id uuid,
    p_answers jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course_id uuid;
    v_total integer;
    v_score integer;
    v_xp integer;
    v_pass_percent integer := 50;
    v_attempt public.quiz_table%rowtype;
begin
    if v_user_id is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;
    if p_answers is null
       or pg_catalog.jsonb_typeof(p_answers) is distinct from 'object' then
        raise exception 'Invalid quiz submission' using errcode = '22023';
    end if;
    select m.course_id into v_course_id
    from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = p_quiz_id;
    if v_course_id is null then
        raise exception 'Quiz not found' using errcode = 'P0002';
    end if;
    if not public.can_learn_lms_course(v_course_id) then
        raise exception 'Only students and tutors learning another tutor''s published course may submit quiz attempts'
            using errcode = '42501';
    end if;
    if not exists (
        select 1 from public.enrollment e
        where e.user_id = v_user_id
          and e.course_id = v_course_id
          and e.completed_at is null
          and e.expires_at > pg_catalog.now()
    ) then
        raise exception 'An active enrollment is required' using errcode = '42501';
    end if;
    if exists (
        select 1
        from pg_catalog.jsonb_object_keys(p_answers) supplied(question_id)
        where not exists (
            select 1 from public.question q
            where q.id::text = supplied.question_id
              and q.quizzes_id = p_quiz_id
        )
    ) then
        raise exception 'Answer keys must belong to this quiz' using errcode = '22023';
    end if;
    select pg_catalog.count(*), pg_catalog.count(*) filter (
        where pg_catalog.lower(pg_catalog.btrim(options.correct_answer))
            = pg_catalog.lower(pg_catalog.btrim(p_answers ->> question_row.id::text))
    )
    into v_total, v_score
    from public.question question_row
    join public.answer_options options on options.question_id = question_row.id
    where question_row.quizzes_id = p_quiz_id;
    if v_total = 0 then
        raise exception 'Quiz has no answerable questions' using errcode = '22023';
    end if;
    select q.xp_value into v_xp from public.quizzes q where q.id = p_quiz_id;

    insert into public.quiz_table (user_id, score, is_passed, quiz_id, total_qns)
    values (
        v_user_id,
        v_score,
        (v_score * 100 >= v_total * v_pass_percent),
        p_quiz_id,
        v_total
    )
    returning * into v_attempt;

    if v_attempt.is_passed and v_xp > 0 then
        perform pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtext(v_user_id::text),
            pg_catalog.hashtext(p_quiz_id::text)
        );
        if not exists (
            select 1 from public.xp_events x
            where x.user_id = v_user_id
              and x.source_type = 'quiz'
              and x.source_id = p_quiz_id
        ) then
            insert into public.xp_events (user_id, source_type, source_id, points)
            values (v_user_id, 'quiz', p_quiz_id, v_xp);
        end if;
    end if;
    return pg_catalog.to_jsonb(v_attempt);
end;
$$;
-- <<< END 20261203191000_tutor_course_learner_enrollments.sql

-- >>> BEGIN 20261206142600_admin_course_learning.sql
create or replace function public.can_learn_lms_course(p_course_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.users u
        join public.course c on c.id = p_course_id
        where u.id = (select auth.uid())
          and (
              lower(u.role) = 'student'
              or (
                  lower(u.role) = 'tutor'
                  and c.instructor_id <> u.id
                  and c.status = 'Published'
              )
              or (
                  lower(u.role) = 'admin'
                  and c.status = 'Published'
              )
          )
    );
$$;

revoke all on function public.can_learn_lms_course(uuid) from public, anon;
grant execute on function public.can_learn_lms_course(uuid) to authenticated;
-- <<< END 20261206142600_admin_course_learning.sql

-- >>> BEGIN 20261206150000_admin_lms_analytics.sql
create or replace function public.get_admin_lms_analytics()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_statistics jsonb;
    v_monthly_activity jsonb;
begin
    if v_caller_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_caller_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    select pg_catalog.jsonb_build_object(
        'users', (
            select pg_catalog.jsonb_build_object(
                'total', count(*),
                'students', count(*) filter (where lower(u.role) = 'student'),
                'tutors', count(*) filter (where lower(u.role) = 'tutor'),
                'admins', count(*) filter (where lower(u.role) = 'admin')
            )
            from public.users u
        ),
        'courses', (
            select pg_catalog.jsonb_build_object(
                'total', count(*),
                'published', count(*) filter (where c.status = 'Published'),
                'draft', count(*) filter (where c.status = 'Draft'),
                'cancelled', count(*) filter (where c.status = 'Cancelled')
            )
            from public.course c
        ),
        'enrollments', (
            select pg_catalog.jsonb_build_object(
                'total', count(*),
                'active', count(*) filter (
                    where e.completed_at is null and e.expires_at > pg_catalog.now()
                ),
                'completed', count(*) filter (where e.completed_at is not null)
            )
            from public.enrollment e
        ),
        'lessons_completed', (
            select count(*)
            from public.lesson_progress lp
            where lp.completed_at is not null
        ),
        'quiz_attempts', (
            select count(*) from public.quiz_table
        ),
        'quizzes_passed', (
            select count(*) from public.quiz_table qt where qt.is_passed
        ),
        'quiz_pass_rate_percent', (
            select coalesce(
                pg_catalog.round(
                    100.0 * count(*) filter (where qt.is_passed)
                    / nullif(count(*), 0),
                    2
                ),
                0
            )
            from public.quiz_table qt
        ),
        'xp_awarded', (
            select coalesce(sum(x.points), 0) from public.xp_events x
        ),
        'certificates_issued', (
            select count(*) from public.certificate
        ),
        'discussions', (
            select count(*) from public.discussions
        ),
        'forum_posts', (
            select count(*) from public.posts
        ),
        'course_ratings', (
            select pg_catalog.jsonb_build_object(
                'average', coalesce(pg_catalog.round(avg(r.rating)::numeric, 2), 0),
                'total', count(*)
            )
            from public.course_rating r
        )
    )
    into v_statistics;

    with months as (
        select generated.month_start
        from pg_catalog.generate_series(
            pg_catalog.date_trunc('month', pg_catalog.now()) - interval '11 months',
            pg_catalog.date_trunc('month', pg_catalog.now()),
            interval '1 month'
        ) as generated(month_start)
    ),
    users_by_month as (
        select pg_catalog.date_trunc('month', u.created_at) as month_start, count(*) as total
        from public.users u
        group by 1
    ),
    enrollments_by_month as (
        select pg_catalog.date_trunc('month', e.created_at) as month_start, count(*) as total
        from public.enrollment e
        group by 1
    ),
    attempts_by_month as (
        select pg_catalog.date_trunc('month', qt.taken_at) as month_start, count(*) as total
        from public.quiz_table qt
        group by 1
    ),
    certificates_by_month as (
        select pg_catalog.date_trunc('month', c.issued_at) as month_start, count(*) as total
        from public.certificate c
        group by 1
    )
    select coalesce(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'month', pg_catalog.to_char(months.month_start, 'YYYY-MM'),
                'new_users', coalesce(users_by_month.total, 0),
                'new_enrollments', coalesce(enrollments_by_month.total, 0),
                'quiz_attempts', coalesce(attempts_by_month.total, 0),
                'certificates_issued', coalesce(certificates_by_month.total, 0)
            )
            order by months.month_start
        ),
        '[]'::jsonb
    )
    into v_monthly_activity
    from months
    left join users_by_month using (month_start)
    left join enrollments_by_month using (month_start)
    left join attempts_by_month using (month_start)
    left join certificates_by_month using (month_start);

    return pg_catalog.jsonb_build_object(
        'statistics', v_statistics,
        'analytics', pg_catalog.jsonb_build_object(
            'monthly_activity', v_monthly_activity
        )
    );
end;
$$;

revoke all on function public.get_admin_lms_analytics() from public, anon, authenticated;
grant execute on function public.get_admin_lms_analytics() to authenticated;
-- <<< END 20261206150000_admin_lms_analytics.sql

-- >>> BEGIN 20261209000000_admin_xp_rewards.sql
create table public.lms_xp_settings (
    action text primary key check (
        action in (
            'lesson_completion',
            'course_completion',
            'discussion_post',
            'lesson_comment'
        )
    ),
    points integer not null check (points between 0 and 10000),
    updated_at timestamptz not null default pg_catalog.now(),
    updated_by uuid references public.users (id) on delete set null
);

insert into public.lms_xp_settings (action, points)
values
    ('lesson_completion', 5),
    ('course_completion', 20),
    ('discussion_post', 2),
    ('lesson_comment', 2)
on conflict (action) do nothing;

alter table public.lms_xp_settings enable row level security;
revoke all on public.lms_xp_settings from public, anon, authenticated;

update public.lesson
set xp_value = (
    select settings.points
    from public.lms_xp_settings settings
    where settings.action = 'lesson_completion'
);

create or replace function public.get_admin_lms_xp_settings()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_caller_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
            'action', settings.action,
            'points', settings.points
        )
        order by settings.action
    )
    into v_results
    from public.lms_xp_settings settings;

    return pg_catalog.jsonb_build_object(
        'results', coalesce(v_results, '[]'::jsonb)
    );
end;
$$;

create or replace function public.update_admin_lms_xp_settings(p_settings jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_expected_actions text[] := array[
        'lesson_completion',
        'course_completion',
        'discussion_post',
        'lesson_comment'
    ];
    v_action text;
    v_value jsonb;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_caller_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    if p_settings is null
       or pg_catalog.jsonb_typeof(p_settings) is distinct from 'object' then
        raise exception 'All four supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    if (select count(*) from pg_catalog.jsonb_object_keys(p_settings)) <> 4
       or exists (
           select 1
           from pg_catalog.jsonb_object_keys(p_settings) supplied(action)
           where not (supplied.action = any(v_expected_actions))
       )
       or exists (
           select 1
           from pg_catalog.unnest(v_expected_actions) expected(action)
           where not (p_settings ? expected.action)
       ) then
        raise exception 'All four supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    for v_action, v_value in
        select supplied.action, supplied.value
        from pg_catalog.jsonb_each(p_settings) as supplied(action, value)
    loop
        if pg_catalog.jsonb_typeof(v_value) is distinct from 'number' then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
        if (v_value #>> '{}') !~ '^(0|[1-9][0-9]*)$' then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
        if (v_value #>> '{}')::numeric > 10000 then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
    end loop;

    insert into public.lms_xp_settings (action, points, updated_at, updated_by)
    select supplied.action, (supplied.value #>> '{}')::integer, pg_catalog.now(), v_caller_id
    from pg_catalog.jsonb_each(p_settings) as supplied(action, value)
    on conflict (action) do update
    set points = excluded.points,
        updated_at = excluded.updated_at,
        updated_by = excluded.updated_by;

    update public.lesson
    set xp_value = (p_settings ->> 'lesson_completion')::integer;

    select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
            'action', settings.action,
            'points', settings.points
        )
        order by settings.action
    )
    into v_results
    from public.lms_xp_settings settings;

    return pg_catalog.jsonb_build_object(
        'results', coalesce(v_results, '[]'::jsonb)
    );
end;
$$;

create or replace function public.apply_lms_lesson_xp_setting()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    select settings.points into new.xp_value
    from public.lms_xp_settings settings
    where settings.action = 'lesson_completion';
    return new;
end;
$$;

create trigger apply_lms_lesson_xp_setting
before insert or update of xp_value on public.lesson
for each row execute function public.apply_lms_lesson_xp_setting();

create or replace function public.award_lms_action_xp()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_action text;
    v_user_id uuid;
    v_source_id uuid;
    v_points integer;
begin
    if tg_table_name = 'posts' then
        v_action := 'discussion_post';
        v_user_id := new.user_id;
        v_source_id := new.id;
    elsif tg_table_name = 'comments' then
        v_action := 'lesson_comment';
        v_user_id := new.user_id;
        v_source_id := new.id;
    else
        return new;
    end if;

    select settings.points into v_points
    from public.lms_xp_settings settings
    where settings.action = v_action;

    if coalesce(v_points, 0) > 0 then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (v_user_id, v_action, v_source_id, v_points);
    end if;
    return new;
end;
$$;

create trigger award_lms_discussion_post_xp
after insert on public.posts
for each row execute function public.award_lms_action_xp();

create trigger award_lms_lesson_comment_xp
after insert on public.comments
for each row execute function public.award_lms_action_xp();

create or replace function public.award_lms_course_completion_xp()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_points integer;
begin
    if old.completed_at is not null or new.completed_at is null then
        return new;
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(new.user_id::text),
        pg_catalog.hashtext('course_completion:' || new.course_id::text)
    );

    select settings.points into v_points
    from public.lms_xp_settings settings
    where settings.action = 'course_completion';

    if coalesce(v_points, 0) > 0 and not exists (
        select 1
        from public.xp_events event
        where event.user_id = new.user_id
          and event.source_type = 'course_completion'
          and event.source_id = new.course_id
    ) then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (new.user_id, 'course_completion', new.course_id, v_points);
    end if;

    return new;
end;
$$;

create trigger award_lms_course_completion_xp
after update of completed_at on public.enrollment
for each row execute function public.award_lms_course_completion_xp();

revoke all on function public.get_admin_lms_xp_settings()
    from public, anon, authenticated;
revoke all on function public.update_admin_lms_xp_settings(jsonb)
    from public, anon, authenticated;
revoke all on function public.apply_lms_lesson_xp_setting()
    from public, anon, authenticated;
revoke all on function public.award_lms_action_xp()
    from public, anon, authenticated;
revoke all on function public.award_lms_course_completion_xp()
    from public, anon, authenticated;
grant execute on function public.get_admin_lms_xp_settings()
    to authenticated;
grant execute on function public.update_admin_lms_xp_settings(jsonb)
    to authenticated;
-- <<< END 20261209000000_admin_xp_rewards.sql

-- >>> BEGIN 20261209010000_admin_analytics_followup.sql
create or replace function public.get_admin_lms_at_risk_learners(
    p_limit integer default 100,
    p_offset integer default 0,
    p_inactive_days integer default 14
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_total bigint;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_caller_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 500
       or p_offset is null or p_offset < 0 or p_offset > 100000
       or p_inactive_days is null or p_inactive_days < 1 or p_inactive_days > 90 then
        raise exception 'Invalid analytics filter' using errcode = '22023';
    end if;

    with latest_enrollments as (
        select ranked.*
        from (
            select e.id, e.user_id, e.course_id, e.created_at, e.completed_at,
                   e.expires_at, e.attempt_number,
                   pg_catalog.row_number() over (
                       partition by e.user_id, e.course_id
                       order by e.attempt_number desc
                   ) as attempt_rank
            from public.enrollment e
        ) ranked
        where ranked.attempt_rank = 1
    ),
    activity as (
        select activity_rows.user_id, activity_rows.course_id,
               max(activity_rows.activity_at) as last_activity_at
        from (
            select lp.user_id, m.course_id, lp.completed_at as activity_at
            from public.lesson_progress lp
            join public.lesson l on l.id = lp.lesson_id
            join public.module m on m.id = l.module_id
            where lp.completed_at is not null
            union all
            select qt.user_id, m.course_id, qt.taken_at
            from public.quiz_table qt
            join public.quizzes q on q.id = qt.quiz_id
            join public.lesson l on l.id = q.lesson_id
            join public.module m on m.id = l.module_id
            union all
            select upload_row.user_id, m.course_id, upload_row.created_at
            from public.assignment_upload upload_row
            join public.module m on m.id = upload_row.module_id
            union all
            select post_row.user_id, forum.course_id, post_row.created_at
            from public.posts post_row
            join public.discussions discussion on discussion.id = post_row.discussion_id
            join public.forums forum on forum.id = discussion.forum_id
            union all
            select comment_row.user_id, m.course_id, comment_row.created_at
            from public.comments comment_row
            join public.lesson l on l.id = comment_row.lesson_id
            join public.module m on m.id = l.module_id
        ) activity_rows
        group by activity_rows.user_id, activity_rows.course_id
    ),
    progress_by_enrollment as (
        select e.id as enrollment_id, e.user_id, e.course_id, e.created_at,
               e.completed_at, e.expires_at, e.attempt_number,
               pg_catalog.count(l.id)::integer as lessons_total,
               (pg_catalog.count(l.id) filter (
                   where lp.completed_at is not null
               ))::integer as lessons_completed
        from latest_enrollments e
        left join public.module m on m.course_id = e.course_id
        left join public.lesson l on l.module_id = m.id
        left join public.lesson_progress lp
          on lp.lesson_id = l.id
         and lp.user_id = e.user_id
        group by e.id, e.user_id, e.course_id, e.created_at,
                 e.completed_at, e.expires_at, e.attempt_number
    ),
    candidates as (
        select enrollment.enrollment_id, enrollment.user_id, enrollment.course_id,
               enrollment.created_at, enrollment.completed_at, enrollment.expires_at,
               enrollment.attempt_number, enrollment.lessons_total,
               enrollment.lessons_completed,
               case when enrollment.lessons_total > 0 then
                   pg_catalog.round(
                       100.0 * enrollment.lessons_completed / enrollment.lessons_total,
                       2
                   )
                   else 0
               end as progress_percent,
               case
                   when activity.last_activity_at >= enrollment.created_at
                       then activity.last_activity_at
                   else null
               end as last_activity_at,
               profile.first_name, profile.second_name, profile.email,
               profile.role as learner_role,
               course.title as course_title,
               course.instructor_id,
               instructor.first_name as instructor_first_name,
               instructor.second_name as instructor_second_name,
               instructor.email as instructor_email,
               case
                   when enrollment.expires_at <= pg_catalog.now() then 'expired'
                   when enrollment.expires_at <= pg_catalog.now() + interval '7 days'
                       then 'expiring_soon'
                   when enrollment.created_at <=
                            pg_catalog.now() - pg_catalog.make_interval(days => p_inactive_days)
                    and (
                        activity.last_activity_at is null
                        or activity.last_activity_at < enrollment.created_at
                        or activity.last_activity_at
                            < pg_catalog.now() - pg_catalog.make_interval(days => p_inactive_days)
                    )
                       then 'inactive'
                   when enrollment.lessons_total > 0
                     and enrollment.lessons_completed * 100.0 / enrollment.lessons_total < 25
                     and enrollment.created_at < pg_catalog.now() - interval '7 days'
                       then 'low_progress'
                   else null
               end as risk_reason
        from progress_by_enrollment enrollment
        join public.users profile on profile.id = enrollment.user_id
        join public.course course on course.id = enrollment.course_id
        left join public.users instructor on instructor.id = course.instructor_id
        left join activity on activity.user_id = enrollment.user_id
                          and activity.course_id = enrollment.course_id
        where enrollment.completed_at is null
    ),
    ranked_candidates as (
        select candidates.*,
               case candidates.risk_reason
                   when 'expired' then 1
                   when 'expiring_soon' then 2
                   when 'inactive' then 3
                   when 'low_progress' then 4
                   else 5
               end as priority
        from candidates
        where candidates.risk_reason is not null
    )
    select
        (select pg_catalog.count(*) from ranked_candidates),
        coalesce((
            select pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'enrollment_id', selected.enrollment_id,
                    'user_id', selected.user_id,
                    'learner_name', pg_catalog.btrim(
                        selected.first_name || ' ' || selected.second_name
                    ),
                    'email', selected.email,
                    'learner_role', selected.learner_role,
                    'course_id', selected.course_id,
                    'course_title', selected.course_title,
                    'instructor_id', selected.instructor_id,
                    'instructor_name', pg_catalog.btrim(
                        coalesce(selected.instructor_first_name, '') || ' ' ||
                        coalesce(selected.instructor_second_name, '')
                    ),
                    'instructor_email', selected.instructor_email,
                    'attempt_number', selected.attempt_number,
                    'risk_reason', selected.risk_reason,
                    'lessons_completed', selected.lessons_completed,
                    'lessons_total', selected.lessons_total,
                    'progress_percent', selected.progress_percent,
                    'last_activity_at', selected.last_activity_at,
                    'expires_at', selected.expires_at,
                    'days_until_expiry', pg_catalog.floor(
                        extract(epoch from (selected.expires_at - pg_catalog.now())) / 86400
                    )::integer
                )
                order by selected.priority, selected.last_activity_at asc nulls first,
                         selected.expires_at asc
            )
            from (
                select ranked_candidates.*
                from ranked_candidates
                order by ranked_candidates.priority,
                         ranked_candidates.last_activity_at asc nulls first,
                         ranked_candidates.expires_at asc
                limit p_limit
                offset p_offset
            ) selected
        ), '[]'::jsonb)
    into v_total, v_results;

    return pg_catalog.jsonb_build_object(
        'total', v_total,
        'limit', p_limit,
        'offset', p_offset,
        'inactive_days', p_inactive_days,
        'results', v_results
    );
end;
$$;

create or replace function public.get_admin_lms_course_health(
    p_limit integer default 100,
    p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_total bigint;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_caller_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 500
       or p_offset is null or p_offset < 0 or p_offset > 100000 then
        raise exception 'Invalid analytics limit' using errcode = '22023';
    end if;

    with latest_enrollments as (
        select ranked.*
        from (
            select e.id, e.user_id, e.course_id, e.created_at, e.completed_at,
                   e.expires_at,
                   pg_catalog.row_number() over (
                       partition by e.user_id, e.course_id
                       order by e.attempt_number desc
                   ) as attempt_rank
            from public.enrollment e
        ) ranked
        where ranked.attempt_rank = 1
    ),
    course_lesson_totals as (
        select m.course_id, pg_catalog.count(l.id)::integer as lessons_total
        from public.module m
        left join public.lesson l on l.module_id = m.id
        group by m.course_id
    ),
    progress_by_enrollment as (
        select e.id as enrollment_id, e.user_id, e.course_id, e.created_at,
               e.completed_at, e.expires_at,
               pg_catalog.count(l.id)::integer as lessons_total,
               (pg_catalog.count(l.id) filter (
                   where lp.completed_at is not null
               ))::integer as lessons_completed
        from latest_enrollments e
        left join public.module m on m.course_id = e.course_id
        left join public.lesson l on l.module_id = m.id
        left join public.lesson_progress lp
          on lp.lesson_id = l.id
         and lp.user_id = e.user_id
        group by e.id, e.user_id, e.course_id, e.created_at,
                 e.completed_at, e.expires_at
    ),
    enrollment_metrics as (
        select progress.course_id,
               pg_catalog.count(*)::integer as learners_enrolled,
               pg_catalog.count(*) filter (
                   where progress.completed_at is null
                     and progress.expires_at > pg_catalog.now()
               )::integer as active_enrollments,
               pg_catalog.count(*) filter (
                   where progress.completed_at is not null
               )::integer as completed_enrollments,
               pg_catalog.count(*) filter (
                   where progress.completed_at is null
                     and progress.expires_at <= pg_catalog.now()
               )::integer as expired_enrollments,
               pg_catalog.round(
                   100.0 * pg_catalog.count(*) filter (
                       where progress.completed_at is not null
                   ) / nullif(pg_catalog.count(*), 0),
                   2
               ) as completion_rate_percent,
               pg_catalog.round(pg_catalog.avg(
                   case when progress.lessons_total > 0 then
                       100.0 * progress.lessons_completed / progress.lessons_total
                       else 0
                   end
               ), 2) as average_progress_percent
        from progress_by_enrollment progress
        group by progress.course_id
    ),
    quiz_metrics as (
        select m.course_id,
               pg_catalog.count(attempt.id)::integer as quiz_attempts,
               pg_catalog.count(attempt.id) filter (
                   where attempt.is_passed
               )::integer as quizzes_passed,
               pg_catalog.round(
                   100.0 * pg_catalog.count(attempt.id) filter (
                       where attempt.is_passed
                   ) / nullif(pg_catalog.count(attempt.id), 0),
                   2
               ) as quiz_pass_rate_percent
        from public.module m
        join public.lesson l on l.module_id = m.id
        join public.quizzes quiz on quiz.lesson_id = l.id
        left join public.quiz_table attempt on attempt.quiz_id = quiz.id
        group by m.course_id
    ),
    pending_metrics as (
        select m.course_id, pg_catalog.count(upload_row.id)::integer as pending_submissions
        from public.module m
        join public.assignment_upload upload_row on upload_row.module_id = m.id
        where upload_row.score is null
        group by m.course_id
    ),
    community_metrics as (
        select forum.course_id,
               pg_catalog.count(distinct discussion.id)::integer as discussions,
               pg_catalog.count(post_row.id)::integer as forum_posts
        from public.forums forum
        left join public.discussions discussion on discussion.forum_id = forum.id
        left join public.posts post_row on post_row.discussion_id = discussion.id
        group by forum.course_id
    ),
    rating_metrics as (
        select rating.course_id,
               pg_catalog.round(pg_catalog.avg(rating.rating)::numeric, 2) as average_rating,
               pg_catalog.count(*)::integer as total_ratings
        from public.course_rating rating
        group by rating.course_id
    ),
    course_metrics as (
        select course.id as course_id, course.title, course.slug, course.status,
               course.instructor_id, course.created_at,
               pg_catalog.btrim(
                   coalesce(instructor.first_name, '') || ' ' ||
                   coalesce(instructor.second_name, '')
               ) as instructor_name,
               instructor.email as instructor_email,
               coalesce(lesson_totals.lessons_total, 0) as lessons_total,
               coalesce(enrollments.learners_enrolled, 0) as learners_enrolled,
               coalesce(enrollments.active_enrollments, 0) as active_enrollments,
               coalesce(enrollments.completed_enrollments, 0) as completed_enrollments,
               coalesce(enrollments.expired_enrollments, 0) as expired_enrollments,
               coalesce(enrollments.completion_rate_percent, 0) as completion_rate_percent,
               coalesce(enrollments.average_progress_percent, 0) as average_progress_percent,
               coalesce(quizzes.quiz_attempts, 0) as quiz_attempts,
               coalesce(quizzes.quizzes_passed, 0) as quizzes_passed,
               coalesce(quizzes.quiz_pass_rate_percent, 0) as quiz_pass_rate_percent,
               coalesce(pending.pending_submissions, 0) as pending_submissions,
               coalesce(community.discussions, 0) as discussions,
               coalesce(community.forum_posts, 0) as forum_posts,
               coalesce(ratings.average_rating, 0) as average_rating,
               coalesce(ratings.total_ratings, 0) as total_ratings
        from public.course course
        left join public.users instructor on instructor.id = course.instructor_id
        left join course_lesson_totals lesson_totals on lesson_totals.course_id = course.id
        left join enrollment_metrics enrollments on enrollments.course_id = course.id
        left join quiz_metrics quizzes on quizzes.course_id = course.id
        left join pending_metrics pending on pending.course_id = course.id
        left join community_metrics community on community.course_id = course.id
        left join rating_metrics ratings on ratings.course_id = course.id
    )
    select
        (select pg_catalog.count(*) from course_metrics),
        coalesce((
            select pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'course_id', selected.course_id,
                    'title', selected.title,
                    'slug', selected.slug,
                    'status', selected.status,
                    'instructor_id', selected.instructor_id,
                    'instructor_name', selected.instructor_name,
                    'instructor_email', selected.instructor_email,
                    'created_at', selected.created_at,
                    'lessons_total', selected.lessons_total,
                    'learners_enrolled', selected.learners_enrolled,
                    'active_enrollments', selected.active_enrollments,
                    'completed_enrollments', selected.completed_enrollments,
                    'expired_enrollments', selected.expired_enrollments,
                    'completion_rate_percent', selected.completion_rate_percent,
                    'average_progress_percent', selected.average_progress_percent,
                    'quiz_attempts', selected.quiz_attempts,
                    'quizzes_passed', selected.quizzes_passed,
                    'quiz_pass_rate_percent', selected.quiz_pass_rate_percent,
                    'pending_submissions', selected.pending_submissions,
                    'discussions', selected.discussions,
                    'forum_posts', selected.forum_posts,
                    'average_rating', selected.average_rating,
                    'total_ratings', selected.total_ratings
                )
                order by selected.active_enrollments desc,
                         selected.completion_rate_percent asc,
                         selected.created_at desc
            )
            from (
                select course_metrics.*
                from course_metrics
                order by course_metrics.active_enrollments desc,
                         course_metrics.completion_rate_percent asc,
                         course_metrics.created_at desc
                limit p_limit
                offset p_offset
            ) selected
        ), '[]'::jsonb)
    into v_total, v_results;

    return pg_catalog.jsonb_build_object(
        'total', v_total,
        'limit', p_limit,
        'offset', p_offset,
        'results', v_results
    );
end;
$$;

create or replace function public.get_admin_lms_pending_work(
    p_limit integer default 100,
    p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_total bigint;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_caller_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 500
       or p_offset is null or p_offset < 0 or p_offset > 100000 then
        raise exception 'Invalid analytics limit' using errcode = '22023';
    end if;

    with pending as (
        select upload_row.id as submission_id,
               upload_row.user_id, upload_row.assignment_id,
               upload_row.module_id, upload_row.created_at,
               module.course_id, course.title as course_title,
               module.title as module_title,
               learner.first_name as learner_first_name,
               learner.second_name as learner_second_name,
               learner.email as learner_email,
               course.instructor_id,
               instructor.first_name as instructor_first_name,
               instructor.second_name as instructor_second_name,
               instructor.email as instructor_email,
               pg_catalog.floor(
                   extract(epoch from (pg_catalog.now() - upload_row.created_at)) / 86400
               )::integer as days_waiting
        from public.assignment_upload upload_row
        join public.module module on module.id = upload_row.module_id
        join public.course course on course.id = module.course_id
        join public.users learner on learner.id = upload_row.user_id
        left join public.users instructor on instructor.id = course.instructor_id
        where upload_row.score is null
    )
    select
        (select pg_catalog.count(*) from pending),
        coalesce((
            select pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'submission_id', selected.submission_id,
                    'user_id', selected.user_id,
                    'learner_name', pg_catalog.btrim(
                        selected.learner_first_name || ' ' || selected.learner_second_name
                    ),
                    'learner_email', selected.learner_email,
                    'course_id', selected.course_id,
                    'course_title', selected.course_title,
                    'module_id', selected.module_id,
                    'module_title', selected.module_title,
                    'assignment_id', selected.assignment_id,
                    'submitted_at', selected.created_at,
                    'days_waiting', selected.days_waiting,
                    'priority', case
                        when selected.days_waiting >= 7 then 'urgent'
                        when selected.days_waiting >= 3 then 'due'
                        else 'normal'
                    end,
                    'instructor_id', selected.instructor_id,
                    'instructor_name', pg_catalog.btrim(
                        coalesce(selected.instructor_first_name, '') || ' ' ||
                        coalesce(selected.instructor_second_name, '')
                    ),
                    'instructor_email', selected.instructor_email
                )
                order by selected.created_at asc
            )
            from (
                select pending.*
                from pending
                order by pending.created_at asc
                limit p_limit
                offset p_offset
            ) selected
        ), '[]'::jsonb)
    into v_total, v_results;

    return pg_catalog.jsonb_build_object(
        'total', v_total,
        'limit', p_limit,
        'offset', p_offset,
        'results', v_results
    );
end;
$$;

revoke all on function public.get_admin_lms_at_risk_learners(integer, integer, integer)
    from public, anon, authenticated;
revoke all on function public.get_admin_lms_course_health(integer, integer)
    from public, anon, authenticated;
revoke all on function public.get_admin_lms_pending_work(integer, integer)
    from public, anon, authenticated;
grant execute on function public.get_admin_lms_at_risk_learners(integer, integer, integer)
    to authenticated;
grant execute on function public.get_admin_lms_course_health(integer, integer)
    to authenticated;
grant execute on function public.get_admin_lms_pending_work(integer, integer)
    to authenticated;
-- <<< END 20261209010000_admin_analytics_followup.sql

-- >>> BEGIN 20261210000000_admin_user_directory.sql
create or replace function public.is_lms_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.users as profile
        where profile.id = (select auth.uid())
          and lower(profile.role) = 'admin'
    );
$$;

revoke all on function public.is_lms_admin() from public, anon, authenticated;
grant execute on function public.is_lms_admin() to authenticated;

drop policy if exists "Admins can read user profiles" on public.users;
create policy "Admins can read user profiles"
on public.users for select to authenticated
using (public.is_lms_admin());
-- <<< END 20261210000000_admin_user_directory.sql

-- >>> BEGIN 20261212000000_student_classmates.sql
create or replace function public.get_student_classmates()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
    with caller as (
        select auth.uid() as user_id
        where exists (
            select 1
            from public.users as profile
            where profile.id = (select auth.uid())
              and lower(profile.role) = 'student'
        )
    ),
    ranked_enrollments as (
        select
            enrollment.user_id,
            enrollment.course_id,
            enrollment.completed_at,
            enrollment.expires_at,
            pg_catalog.row_number() over (
                partition by enrollment.user_id, enrollment.course_id
                order by enrollment.attempt_number desc
            ) as attempt_rank
        from public.enrollment as enrollment
        join public.users as profile on profile.id = enrollment.user_id
        where lower(profile.role) = 'student'
    ),
    class_enrollments as (
        select user_id, course_id
        from ranked_enrollments
        where attempt_rank = 1
          and (completed_at is not null or expires_at > pg_catalog.now())
    ),
    my_courses as (
        select course.id as course_id, course.title as course_title
        from class_enrollments as enrollment
        join caller on caller.user_id = enrollment.user_id
        join public.course as course on course.id = enrollment.course_id
    ),
    members as (
        select
            my_courses.course_id,
            my_courses.course_title,
            profile.id as user_id,
            profile.first_name,
            profile.second_name,
            profile.avatar,
            coalesce(xp.points, 0)::bigint as xp_total
        from my_courses
        join class_enrollments as enrollment
          on enrollment.course_id = my_courses.course_id
        join public.users as profile on profile.id = enrollment.user_id
        left join lateral (
            select pg_catalog.sum(event.points) as points
            from public.xp_events as event
            where event.user_id = profile.id
        ) as xp on true
    ),
    ranked_members as (
        select
            members.*,
            pg_catalog.rank() over (
                partition by members.course_id
                order by members.xp_total desc
            )::integer as leaderboard_rank
        from members
    ),
    course_members as (
        select
            course_id,
            course_title,
            pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'user_id', user_id,
                    'full_name', coalesce(
                        nullif(
                            pg_catalog.btrim(
                                pg_catalog.concat_ws(
                                    ' ',
                                    nullif(pg_catalog.btrim(first_name), ''),
                                    nullif(pg_catalog.btrim(second_name), '')
                                )
                            ),
                            ''
                        ),
                        'Student'
                    ),
                    'avatar', avatar,
                    'xp_total', xp_total,
                    'rank', leaderboard_rank,
                    'is_me', user_id = (select user_id from caller)
                )
                order by xp_total desc, pg_catalog.lower(first_name), pg_catalog.lower(second_name), user_id
            ) as members
        from ranked_members
        group by course_id, course_title
    )
    select pg_catalog.jsonb_build_object(
        'courses',
        coalesce(
            (
                select pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object(
                        'course_id', course_id,
                        'course_title', course_title,
                        'members', members
                    )
                    order by course_title, course_id
                )
                from course_members
            ),
            '[]'::jsonb
        )
    );
$$;

revoke all on function public.get_student_classmates() from public, anon, authenticated;
grant execute on function public.get_student_classmates() to authenticated;
-- <<< END 20261212000000_student_classmates.sql

-- >>> BEGIN 20261213000000_analytics_aggregation.sql
create index assignment_upload_assignment_user_idx
    on public.assignment_upload (assignment_id, user_id);

create or replace function public.get_student_lms_analytics()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_role text;
    v_result jsonb;
begin
    select pg_catalog.lower(profile.role)
    into v_role
    from public.users as profile
    where profile.id = v_user_id;

    if v_user_id is null or v_role not in ('student', 'tutor', 'admin') then
        raise exception 'Authenticated LMS user required' using errcode = '42501';
    end if;

    with ranked_enrollments as (
        select
            enrollment.course_id,
            enrollment.created_at,
            enrollment.completed_at,
            enrollment.expires_at,
            pg_catalog.row_number() over (
                partition by enrollment.course_id
                order by enrollment.attempt_number desc
            ) as attempt_rank
        from public.enrollment as enrollment
        where enrollment.user_id = v_user_id
    ),
    latest_enrollments as (
        select course_id, created_at, completed_at, expires_at
        from ranked_enrollments
        where attempt_rank = 1
    ),
    course_progress as (
        select
            enrollment.course_id,
            enrollment.created_at as enrolled_at,
            course.id as course_record_id,
            course.title,
            course.slug,
            pg_catalog.count(lesson.id)::integer as lessons_total,
            (pg_catalog.count(lesson.id) filter (
                where lesson_progress.completed_at is not null
            ))::integer as lessons_completed
        from latest_enrollments as enrollment
        left join public.course as course on course.id = enrollment.course_id
        left join public.module as module on module.course_id = enrollment.course_id
        left join public.lesson as lesson on lesson.module_id = module.id
        left join public.lesson_progress as lesson_progress
          on lesson_progress.lesson_id = lesson.id
         and lesson_progress.user_id = v_user_id
        group by
            enrollment.course_id,
            enrollment.created_at,
            course.id,
            course.title,
            course.slug
    ),
    active_course_assignments as (
        select distinct assignment.id
        from latest_enrollments as enrollment
        join public.module as module on module.course_id = enrollment.course_id
        join public.assignment as assignment on assignment.module_id = module.id
        where enrollment.completed_at is not null
           or enrollment.expires_at > pg_catalog.now()
    )
    select pg_catalog.jsonb_build_object(
        'courses_enrolled',
        (select pg_catalog.count(*) from latest_enrollments),
        'courses_completed',
        (
            select pg_catalog.count(*)
            from course_progress
            where lessons_total > 0 and lessons_completed = lessons_total
        ),
        'course_progress',
        coalesce(
            (
                select pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object(
                        'course',
                        case
                            when course_record_id is null then null
                            else pg_catalog.jsonb_build_object(
                                'id', course_record_id,
                                'title', title,
                                'slug', slug
                            )
                        end,
                        'enrolled_at', enrolled_at,
                        'lessons_total', lessons_total,
                        'lessons_completed', lessons_completed,
                        'completion_percent',
                        case
                            when lessons_total = 0 then 0
                            else pg_catalog.round(
                                lessons_completed * 100.0 / lessons_total,
                                2
                            )
                        end,
                        'completed',
                        lessons_total > 0 and lessons_completed = lessons_total
                    )
                    order by title nulls last, course_id
                )
                from course_progress
            ),
            '[]'::jsonb
        ),
        'lessons_completed',
        (
            select pg_catalog.count(distinct lesson.id)
            from latest_enrollments as enrollment
            join public.module as module on module.course_id = enrollment.course_id
            join public.lesson as lesson on lesson.module_id = module.id
            join public.lesson_progress as lesson_progress
              on lesson_progress.lesson_id = lesson.id
             and lesson_progress.user_id = v_user_id
            where lesson_progress.completed_at is not null
        ),
        'quiz_attempts',
        (select pg_catalog.count(*) from public.quiz_table where user_id = v_user_id),
        'quizzes_passed',
        (
            select pg_catalog.count(*)
            from public.quiz_table
            where user_id = v_user_id and is_passed
        ),
        'quiz_accuracy_percent',
        coalesce(
            (
                select pg_catalog.round(
                    100.0 * pg_catalog.sum(score)
                    / nullif(pg_catalog.sum(total_qns), 0),
                    2
                )
                from public.quiz_table
                where user_id = v_user_id
            ),
            0
        ),
        'xp_total',
        coalesce(
            (select pg_catalog.sum(points) from public.xp_events where user_id = v_user_id),
            0
        ),
        'certificates',
        coalesce(
            (
                select pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object(
                        'id', certificate.id,
                        'course_id', certificate.course_id,
                        'issued_at', certificate.issued_at
                    )
                    order by certificate.issued_at desc
                )
                from public.certificate as certificate
                where certificate.user_id = v_user_id
            ),
            '[]'::jsonb
        ),
        'assignments_total',
        (select pg_catalog.count(*) from active_course_assignments),
        'assignments_completed',
        (
            select pg_catalog.count(*)
            from active_course_assignments as assignment
            where exists (
                select 1
                from public.assignment_upload as upload
                where upload.assignment_id = assignment.id
                  and upload.user_id = v_user_id
            )
        )
    )
    into v_result;

    return v_result;
end;
$$;

revoke all on function public.get_student_lms_analytics()
    from public, anon, authenticated;
grant execute on function public.get_student_lms_analytics() to authenticated;

create or replace function public.get_tutor_lms_analytics()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_role text;
    v_result jsonb;
begin
    select pg_catalog.lower(profile.role)
    into v_role
    from public.users as profile
    where profile.id = v_user_id;

    if v_user_id is null or v_role not in ('tutor', 'admin') then
        raise exception 'Tutor or Admin role required' using errcode = '42501';
    end if;

    with managed_courses as (
        select course.id, course.title, course.slug, course.instructor_id, course.status,
               course.created_at
        from public.course as course
        where v_role = 'admin' or course.instructor_id = v_user_id
    ),
    ranked_enrollments as (
        select
            enrollment.user_id,
            enrollment.course_id,
            pg_catalog.row_number() over (
                partition by enrollment.user_id, enrollment.course_id
                order by enrollment.attempt_number desc
            ) as attempt_rank
        from public.enrollment as enrollment
        join managed_courses as course on course.id = enrollment.course_id
    ),
    latest_enrollments as (
        select user_id, course_id
        from ranked_enrollments
        where attempt_rank = 1
    ),
    course_lesson_counts as (
        select course.id as course_id, pg_catalog.count(lesson.id)::integer as lesson_count
        from managed_courses as course
        left join public.module as module on module.course_id = course.id
        left join public.lesson as lesson on lesson.module_id = module.id
        group by course.id
    ),
    learner_progress as (
        select
            enrollment.course_id,
            enrollment.user_id,
            course_lesson_counts.lesson_count,
            (pg_catalog.count(lesson.id) filter (
                where lesson_progress.completed_at is not null
            ))::integer as completed_lessons
        from latest_enrollments as enrollment
        join course_lesson_counts on course_lesson_counts.course_id = enrollment.course_id
        left join public.module as module on module.course_id = enrollment.course_id
        left join public.lesson as lesson on lesson.module_id = module.id
        left join public.lesson_progress as lesson_progress
          on lesson_progress.lesson_id = lesson.id
         and lesson_progress.user_id = enrollment.user_id
        group by
            enrollment.course_id,
            enrollment.user_id,
            course_lesson_counts.lesson_count
    ),
    metrics as (
        select
            course.id,
            course.title,
            course.slug,
            course.instructor_id,
            course.status,
            course.created_at,
            pg_catalog.count(learner_progress.user_id)::integer as students_enrolled,
            (pg_catalog.count(learner_progress.user_id) filter (
                where learner_progress.lesson_count > 0
                  and learner_progress.completed_lessons = learner_progress.lesson_count
            ))::integer as students_completed,
            coalesce(
                pg_catalog.avg(
                    case
                        when learner_progress.lesson_count = 0 then 0
                        else learner_progress.completed_lessons * 100.0
                            / learner_progress.lesson_count
                    end
                ),
                0
            ) as average_progress_percent
        from managed_courses as course
        left join learner_progress on learner_progress.course_id = course.id
        group by
            course.id,
            course.title,
            course.slug,
            course.instructor_id,
            course.status,
            course.created_at
    )
    select pg_catalog.jsonb_build_object(
        'courses_managed',
        (select pg_catalog.count(*) from managed_courses),
        'students_enrolled',
        (
            select pg_catalog.count(distinct user_id)
            from latest_enrollments
        ),
        'course_metrics',
        coalesce(
            pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'course', pg_catalog.jsonb_build_object(
                        'id', id,
                        'title', title,
                        'slug', slug,
                        'instructor_id', instructor_id,
                        'status', status
                    ),
                    'students_enrolled', students_enrolled,
                    'students_completed', students_completed,
                    'average_progress_percent',
                    pg_catalog.round(average_progress_percent::numeric, 2)
                )
                order by created_at desc
            ),
            '[]'::jsonb
        )
    )
    into v_result
    from metrics;

    return v_result;
end;
$$;

revoke all on function public.get_tutor_lms_analytics()
    from public, anon, authenticated;
grant execute on function public.get_tutor_lms_analytics() to authenticated;
-- <<< END 20261213000000_analytics_aggregation.sql

-- >>> BEGIN 20261214000000_tutor_assessments.sql
alter table public.quizzes
    add column if not exists title text not null default 'Course quiz',
    add column if not exists duration_minutes integer not null default 10
        check (duration_minutes between 1 and 240);

alter table public.assignment
    add column if not exists title text not null default 'Assignment';

create table public.quiz_attempt_sessions (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.users (id) on delete cascade,
    quiz_id uuid not null references public.quizzes (id) on delete cascade,
    duration_minutes integer not null check (duration_minutes between 1 and 240),
    started_at timestamptz not null default now(),
    submitted_at timestamptz
);

create index quiz_attempt_sessions_user_quiz_started_idx
    on public.quiz_attempt_sessions (user_id, quiz_id, started_at desc);

alter table public.quiz_attempt_sessions enable row level security;
revoke all on public.quiz_attempt_sessions from anon, authenticated;

insert into storage.buckets (
    id,
    name,
    public,
    file_size_limit,
    allowed_mime_types
)
values (
    'Assignment_Submissions',
    'Assignment_Submissions',
    false,
    104857600,
    array[
        'application/pdf',
        'application/msword',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'application/vnd.ms-powerpoint',
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'application/vnd.ms-excel',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'text/plain',
        'image/jpeg',
        'image/png',
        'application/zip'
    ]
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Enrolled students upload assignment files" on storage.objects;
create policy "Enrolled students upload assignment files"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'Assignment_Submissions'
    and array_length(storage.foldername(name), 1) = 2
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and exists (
        select 1
        from public.assignment a
        join public.module m on m.id = a.module_id
        join public.enrollment e on e.course_id = m.course_id
        where a.id::text = (storage.foldername(name))[2]
          and e.user_id = (select auth.uid())
          and (
              e.completed_at is not null
              or e.expires_at > pg_catalog.now()
          )
    )
);

drop policy if exists "Students and course staff read assignment files" on storage.objects;
create policy "Students and course staff read assignment files"
on storage.objects for select to authenticated
using (
    bucket_id = 'Assignment_Submissions'
    and exists (
        select 1
        from public.assignment_upload upload_row
        join public.module m on m.id = upload_row.module_id
        where upload_row.upload_url = name
          and (
              upload_row.user_id = (select auth.uid())
              or public.is_lms_staff(m.course_id)
          )
    )
);

create or replace function public.start_lms_quiz_attempt(p_quiz_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course_id uuid;
    v_duration integer;
    v_session public.quiz_attempt_sessions%rowtype;
begin
    if v_user_id is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;

    select m.course_id, q.duration_minutes
    into v_course_id, v_duration
    from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = p_quiz_id;
    if v_course_id is null then
        raise exception 'Quiz not found' using errcode = 'P0002';
    end if;
    if not public.can_learn_lms_course(v_course_id) then
        raise exception 'Course learner access is required' using errcode = '42501';
    end if;
    if not exists (
        select 1
        from public.enrollment e
        where e.user_id = v_user_id
          and e.course_id = v_course_id
          and (
              e.completed_at is not null
              or e.expires_at > pg_catalog.now()
          )
    ) then
        raise exception 'An active enrollment is required' using errcode = '42501';
    end if;
    if not exists (
        select 1
        from public.question q
        join public.answer_options options on options.question_id = q.id
        where q.quizzes_id = p_quiz_id
    ) then
        raise exception 'Quiz has no answerable questions' using errcode = '22023';
    end if;

    insert into public.quiz_attempt_sessions (user_id, quiz_id, duration_minutes)
    values (v_user_id, p_quiz_id, v_duration)
    returning * into v_session;
    return pg_catalog.to_jsonb(v_session);
end;
$$;

drop function if exists public.submit_lms_quiz_attempt(uuid, jsonb);

create or replace function public.submit_lms_quiz_attempt(
    p_quiz_id uuid,
    p_answers jsonb,
    p_attempt_session_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course_id uuid;
    v_total integer;
    v_score integer;
    v_xp integer;
    v_pass_percent integer := 50;
    v_attempt public.quiz_table%rowtype;
    v_session public.quiz_attempt_sessions%rowtype;
begin
    if v_user_id is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;
    if p_answers is null
       or pg_catalog.jsonb_typeof(p_answers) is distinct from 'object' then
        raise exception 'Invalid quiz submission' using errcode = '22023';
    end if;

    select *
    into v_session
    from public.quiz_attempt_sessions
    where id = p_attempt_session_id
      and quiz_id = p_quiz_id
      and user_id = v_user_id
    for update;
    if not found or v_session.submitted_at is not null then
        raise exception 'Quiz attempt session is invalid or already submitted'
            using errcode = '42501';
    end if;
    if pg_catalog.now() > v_session.started_at
        + pg_catalog.make_interval(mins => v_session.duration_minutes) then
        raise exception 'The quiz time limit has expired' using errcode = '22023';
    end if;

    select m.course_id into v_course_id
    from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = p_quiz_id;
    if v_course_id is null then
        raise exception 'Quiz not found' using errcode = 'P0002';
    end if;
    if not public.can_learn_lms_course(v_course_id) then
        raise exception 'Course learner access is required' using errcode = '42501';
    end if;
    if not exists (
        select 1 from public.enrollment e
        where e.user_id = v_user_id
          and e.course_id = v_course_id
          and (
              e.completed_at is not null
              or e.expires_at > pg_catalog.now()
          )
    ) then
        raise exception 'An active enrollment is required' using errcode = '42501';
    end if;
    if exists (
        select 1
        from pg_catalog.jsonb_object_keys(p_answers) supplied(question_id)
        where not exists (
            select 1 from public.question q
            where q.id::text = supplied.question_id
              and q.quizzes_id = p_quiz_id
        )
    ) then
        raise exception 'Answer keys must belong to this quiz' using errcode = '22023';
    end if;

    select pg_catalog.count(*), pg_catalog.count(*) filter (
        where pg_catalog.lower(pg_catalog.btrim(options.correct_answer))
            = pg_catalog.lower(pg_catalog.btrim(p_answers ->> question_row.id::text))
    )
    into v_total, v_score
    from public.question question_row
    join public.answer_options options on options.question_id = question_row.id
    where question_row.quizzes_id = p_quiz_id;
    if v_total = 0 then
        raise exception 'Quiz has no answerable questions' using errcode = '22023';
    end if;
    select q.xp_value into v_xp from public.quizzes q where q.id = p_quiz_id;

    insert into public.quiz_table (user_id, score, is_passed, quiz_id, total_qns)
    values (
        v_user_id,
        v_score,
        (v_score * 100 >= v_total * v_pass_percent),
        p_quiz_id,
        v_total
    )
    returning * into v_attempt;

    update public.quiz_attempt_sessions
    set submitted_at = pg_catalog.now()
    where id = p_attempt_session_id;

    if v_attempt.is_passed and v_xp > 0 then
        perform pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtext(v_user_id::text),
            pg_catalog.hashtext(p_quiz_id::text)
        );
        if not exists (
            select 1 from public.xp_events x
            where x.user_id = v_user_id
              and x.source_type = 'quiz'
              and x.source_id = p_quiz_id
        ) then
            insert into public.xp_events (user_id, source_type, source_id, points)
            values (v_user_id, 'quiz', p_quiz_id, v_xp);
        end if;
    end if;
    return pg_catalog.to_jsonb(v_attempt);
end;
$$;

revoke all on function public.start_lms_quiz_attempt(uuid) from public, anon;
revoke all on function public.submit_lms_quiz_attempt(uuid, jsonb, uuid) from public, anon;
grant execute on function public.start_lms_quiz_attempt(uuid) to authenticated;
grant execute on function public.submit_lms_quiz_attempt(uuid, jsonb, uuid) to authenticated;

create or replace function public.issue_lms_course_certificate_on_completion()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    if old.completed_at is not null or new.completed_at is null then
        return new;
    end if;

    insert into public.certificate (course_id, user_id)
    select new.course_id, new.user_id
    where exists (
        select 1
        from public.course c
        where c.id = new.course_id
          and c.certificate
    )
      and exists (
          select 1
          from public.lesson l
          join public.module m on m.id = l.module_id
          where m.course_id = new.course_id
      )
      and not exists (
          select 1
          from public.lesson l
          join public.module m on m.id = l.module_id
          left join public.lesson_progress p
            on p.lesson_id = l.id
           and p.user_id = new.user_id
           and p.completed_at is not null
          where m.course_id = new.course_id
            and p.id is null
      )
    on conflict (course_id, user_id) do nothing;

    return new;
end;
$$;

drop trigger if exists issue_lms_course_certificate_on_completion
    on public.enrollment;
create trigger issue_lms_course_certificate_on_completion
after update of completed_at on public.enrollment
for each row execute function public.issue_lms_course_certificate_on_completion();

revoke all on function public.issue_lms_course_certificate_on_completion()
    from public, anon, authenticated;

insert into public.certificate (course_id, user_id)
select distinct e.course_id, e.user_id
from public.enrollment e
join public.course c on c.id = e.course_id
where c.certificate
  and exists (
      select 1
      from public.lesson l
      join public.module m on m.id = l.module_id
      where m.course_id = e.course_id
  )
  and not exists (
      select 1
      from public.lesson l
      join public.module m on m.id = l.module_id
      left join public.lesson_progress p
        on p.lesson_id = l.id
       and p.user_id = e.user_id
       and p.completed_at is not null
      where m.course_id = e.course_id
        and p.id is null
  )
on conflict (course_id, user_id) do nothing;
-- <<< END 20261214000000_tutor_assessments.sql

-- >>> BEGIN 20261215000000_course_certificate_template.sql
alter table public.course
    add column if not exists certificate_template text not null default 'classic-completion';

alter table public.course
    drop constraint if exists course_certificate_template_valid,
    add constraint course_certificate_template_valid
        check (
            certificate_template in (
                'dark-gold-achievement',
                'classic-completion',
                'blue-achievement',
                'navy-excellence',
                'green-achievement'
            )
        );
-- <<< END 20261215000000_course_certificate_template.sql

-- >>> BEGIN 20261216000000_admin_roles_reports_audit.sql
create table public.admin_audit_logs (
    id uuid primary key default gen_random_uuid(),
    actor_id uuid references public.users (id) on delete set null,
    actor_name text not null,
    actor_email text,
    action text not null,
    entity_type text not null,
    entity_id uuid,
    old_data jsonb,
    new_data jsonb,
    created_at timestamptz not null default now()
);

create index admin_audit_logs_created_at_idx
    on public.admin_audit_logs (created_at desc, id desc);
create index admin_audit_logs_entity_idx
    on public.admin_audit_logs (entity_type, entity_id, created_at desc);
create index admin_audit_logs_actor_idx
    on public.admin_audit_logs (actor_id, created_at desc);

alter table public.admin_audit_logs enable row level security;
revoke all on public.admin_audit_logs from public, anon, authenticated;

create or replace function public.audit_admin_lms_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor_id uuid := (select auth.uid());
    v_actor_name text;
    v_actor_email text;
    v_old_row jsonb := '{}'::jsonb;
    v_new_row jsonb := '{}'::jsonb;
    v_old_data jsonb;
    v_new_data jsonb;
    v_entity_id uuid;
    v_action text;
begin
    if v_actor_id is null then
        return null;
    end if;

    select pg_catalog.concat_ws(' ', u.first_name, u.second_name), u.email
    into v_actor_name, v_actor_email
    from public.users u
    where u.id = v_actor_id
      and lower(u.role) = 'admin';
    if not found then
        return null;
    end if;

    if tg_op in ('UPDATE', 'DELETE') then
        v_old_row := pg_catalog.to_jsonb(old);
    end if;
    if tg_op in ('INSERT', 'UPDATE') then
        v_new_row := pg_catalog.to_jsonb(new);
    end if;

    if tg_table_name = 'users' then
        v_action := 'user.role_changed';
        v_old_data := pg_catalog.jsonb_build_object(
            'id', v_old_row -> 'id',
            'email', v_old_row -> 'email',
            'role', v_old_row -> 'role'
        );
        v_new_data := pg_catalog.jsonb_build_object(
            'id', v_new_row -> 'id',
            'email', v_new_row -> 'email',
            'role', v_new_row -> 'role'
        );
    elsif tg_table_name = 'course' then
        v_action := 'course.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'title', v_old_row -> 'title',
                'status', v_old_row -> 'status',
                'instructor_id', v_old_row -> 'instructor_id'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'title', v_new_row -> 'title',
                'status', v_new_row -> 'status',
                'instructor_id', v_new_row -> 'instructor_id'
            ) end;
    elsif tg_table_name = 'categories' then
        v_action := 'category.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'name', v_old_row -> 'name',
                'slug', v_old_row -> 'slug'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'name', v_new_row -> 'name',
                'slug', v_new_row -> 'slug'
            ) end;
    elsif tg_table_name = 'module' then
        v_action := 'module.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'title', v_old_row -> 'title',
                'course_id', v_old_row -> 'course_id',
                'position', v_old_row -> 'position'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'title', v_new_row -> 'title',
                'course_id', v_new_row -> 'course_id',
                'position', v_new_row -> 'position'
            ) end;
    elsif tg_table_name = 'lesson' then
        v_action := 'lesson.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'title', v_old_row -> 'title',
                'module_id', v_old_row -> 'module_id',
                'type', v_old_row -> 'type',
                'position', v_old_row -> 'position'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'title', v_new_row -> 'title',
                'module_id', v_new_row -> 'module_id',
                'type', v_new_row -> 'type',
                'position', v_new_row -> 'position'
            ) end;
    elsif tg_table_name = 'quizzes' then
        v_action := 'quiz.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'title', v_old_row -> 'title',
                'lesson_id', v_old_row -> 'lesson_id',
                'duration_minutes', v_old_row -> 'duration_minutes'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'title', v_new_row -> 'title',
                'lesson_id', v_new_row -> 'lesson_id',
                'duration_minutes', v_new_row -> 'duration_minutes'
            ) end;
    elsif tg_table_name = 'question' then
        v_action := 'question.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'quizzes_id', v_old_row -> 'quizzes_id',
                'question_no', v_old_row -> 'question_no'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'quizzes_id', v_new_row -> 'quizzes_id',
                'question_no', v_new_row -> 'question_no'
            ) end;
    elsif tg_table_name = 'answer_options' then
        v_action := 'answer_options.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'question_id', v_old_row -> 'question_id'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'question_id', v_new_row -> 'question_id'
            ) end;
    elsif tg_table_name = 'assignment' then
        v_action := 'assignment.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'title', v_old_row -> 'title',
                'module_id', v_old_row -> 'module_id',
                'total_score', v_old_row -> 'total_score'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'title', v_new_row -> 'title',
                'module_id', v_new_row -> 'module_id',
                'total_score', v_new_row -> 'total_score'
            ) end;
    elsif tg_table_name = 'assignment_upload' then
        v_action := 'submission.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'user_id', v_old_row -> 'user_id',
                'module_id', v_old_row -> 'module_id',
                'assignment_id', v_old_row -> 'assignment_id',
                'score', v_old_row -> 'score',
                'xp_value', v_old_row -> 'xp_value'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'user_id', v_new_row -> 'user_id',
                'module_id', v_new_row -> 'module_id',
                'assignment_id', v_new_row -> 'assignment_id',
                'score', v_new_row -> 'score',
                'xp_value', v_new_row -> 'xp_value'
            ) end;
    elsif tg_table_name = 'certificate' then
        v_action := 'certificate.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'user_id', v_old_row -> 'user_id',
                'course_id', v_old_row -> 'course_id'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'user_id', v_new_row -> 'user_id',
                'course_id', v_new_row -> 'course_id'
            ) end;
    elsif tg_table_name = 'forums' then
        v_action := 'forum.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'course_id', v_old_row -> 'course_id'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'course_id', v_new_row -> 'course_id'
            ) end;
    elsif tg_table_name = 'discussions' then
        v_action := 'discussion.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'title', v_old_row -> 'title',
                'forum_id', v_old_row -> 'forum_id',
                'created_by', v_old_row -> 'created_by'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'title', v_new_row -> 'title',
                'forum_id', v_new_row -> 'forum_id',
                'created_by', v_new_row -> 'created_by'
            ) end;
    elsif tg_table_name = 'posts' then
        v_action := 'post.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'discussion_id', v_old_row -> 'discussion_id',
                'user_id', v_old_row -> 'user_id',
                'parent_id', v_old_row -> 'parent_id'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'discussion_id', v_new_row -> 'discussion_id',
                'user_id', v_new_row -> 'user_id',
                'parent_id', v_new_row -> 'parent_id'
            ) end;
    elsif tg_table_name = 'comments' then
        v_action := 'comment.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'lesson_id', v_old_row -> 'lesson_id',
                'user_id', v_old_row -> 'user_id'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'lesson_id', v_new_row -> 'lesson_id',
                'user_id', v_new_row -> 'user_id'
            ) end;
    elsif tg_table_name = 'enrollment' then
        v_action := 'enrollment.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'user_id', v_old_row -> 'user_id',
                'course_id', v_old_row -> 'course_id',
                'attempt_number', v_old_row -> 'attempt_number',
                'completed_at', v_old_row -> 'completed_at',
                'expires_at', v_old_row -> 'expires_at'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'user_id', v_new_row -> 'user_id',
                'course_id', v_new_row -> 'course_id',
                'attempt_number', v_new_row -> 'attempt_number',
                'completed_at', v_new_row -> 'completed_at',
                'expires_at', v_new_row -> 'expires_at'
            ) end;
    elsif tg_table_name = 'lms_xp_settings' then
        v_action := 'xp_settings.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'action', v_old_row -> 'action',
                'points', v_old_row -> 'points'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'action', v_new_row -> 'action',
                'points', v_new_row -> 'points'
            ) end;
    else
        return null;
    end if;

    v_entity_id := coalesce(
        nullif(v_new_row ->> 'id', '')::uuid,
        nullif(v_old_row ->> 'id', '')::uuid
    );
    insert into public.admin_audit_logs (
        actor_id, actor_name, actor_email, action, entity_type, entity_id,
        old_data, new_data
    )
    values (
        v_actor_id,
        coalesce(nullif(pg_catalog.btrim(v_actor_name), ''), v_actor_email, 'Admin'),
        v_actor_email,
        v_action,
        tg_table_name,
        v_entity_id,
        v_old_data,
        v_new_data
    );
    return null;
end;
$$;

drop trigger if exists audit_admin_user_role_change on public.users;
create trigger audit_admin_user_role_change
after update of role on public.users
for each row
when (old.role is distinct from new.role)
execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_course_change on public.course;
create trigger audit_admin_course_change
after insert or update or delete on public.course
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_category_change on public.categories;
create trigger audit_admin_category_change
after insert or update or delete on public.categories
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_module_change on public.module;
create trigger audit_admin_module_change
after insert or update or delete on public.module
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_lesson_change on public.lesson;
create trigger audit_admin_lesson_change
after insert or update or delete on public.lesson
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_quiz_change on public.quizzes;
create trigger audit_admin_quiz_change
after insert or update or delete on public.quizzes
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_question_change on public.question;
create trigger audit_admin_question_change
after insert or update or delete on public.question
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_answer_options_change on public.answer_options;
create trigger audit_admin_answer_options_change
after insert or update or delete on public.answer_options
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_assignment_change on public.assignment;
create trigger audit_admin_assignment_change
after insert or update or delete on public.assignment
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_submission_change on public.assignment_upload;
create trigger audit_admin_submission_change
after insert or update or delete on public.assignment_upload
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_enrollment_change on public.enrollment;
create trigger audit_admin_enrollment_change
after insert or update or delete on public.enrollment
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_forum_change on public.forums;
create trigger audit_admin_forum_change
after insert or update or delete on public.forums
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_discussion_change on public.discussions;
create trigger audit_admin_discussion_change
after insert or update or delete on public.discussions
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_post_change on public.posts;
create trigger audit_admin_post_change
after insert or update or delete on public.posts
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_comment_change on public.comments;
create trigger audit_admin_comment_change
after insert or update or delete on public.comments
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_certificate_change on public.certificate;
create trigger audit_admin_certificate_change
after insert or update or delete on public.certificate
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_xp_settings_change on public.lms_xp_settings;
create trigger audit_admin_xp_settings_change
after insert or update or delete on public.lms_xp_settings
for each row execute function public.audit_admin_lms_change();

revoke all on function public.audit_admin_lms_change()
    from public, anon, authenticated;

create or replace function public.update_admin_user_role(
    p_user_id uuid,
    p_role text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor_id uuid := (select auth.uid());
    v_target public.users%rowtype;
begin
    if v_actor_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_actor_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_user_id is null or p_role is null
       or p_role not in ('Student', 'Tutor', 'Admin') then
        raise exception 'Invalid user role' using errcode = '22023';
    end if;
    if p_user_id = v_actor_id then
        raise exception 'Admins cannot change their own role' using errcode = '22023';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext('admin_user_role_change'),
        0
    );
    if not exists (
        select 1
        from public.users u
        where u.id = v_actor_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    select * into v_target
    from public.users u
    where u.id = p_user_id
    for update;
    if not found then
        raise exception 'User not found' using errcode = 'P0002';
    end if;

    if lower(v_target.role) = 'admin' and p_role <> 'Admin'
       and (
           select count(*)
           from public.users u
           where lower(u.role) = 'admin'
       ) <= 1 then
        raise exception 'The last Admin cannot be demoted' using errcode = '22023';
    end if;

    update public.users u
    set role = p_role,
        updated_at = pg_catalog.now()
    where u.id = p_user_id
    returning * into v_target;

    return pg_catalog.jsonb_build_object(
        'user', pg_catalog.jsonb_build_object(
            'id', v_target.id,
            'first_name', v_target.first_name,
            'second_name', v_target.second_name,
            'email', v_target.email,
            'role', v_target.role
        )
    );
end;
$$;

revoke all on function public.update_admin_user_role(uuid, text)
    from public, anon, authenticated;
grant execute on function public.update_admin_user_role(uuid, text)
    to authenticated;

create or replace function public.get_admin_audit_logs(
    p_limit integer default 50,
    p_offset integer default 0,
    p_action text default null,
    p_entity_type text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_total bigint;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1 from public.users u
        where u.id = v_caller_id and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 500
       or p_offset is null or p_offset < 0 or p_offset > 100000 then
        raise exception 'Invalid audit log pagination' using errcode = '22023';
    end if;

    select count(*) into v_total
    from public.admin_audit_logs log
    where (p_action is null or log.action = p_action)
      and (p_entity_type is null or log.entity_type = p_entity_type);

    select coalesce(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'id', page.id,
                'actor_id', page.actor_id,
                'actor_name', page.actor_name,
                'actor_email', page.actor_email,
                'action', page.action,
                'entity_type', page.entity_type,
                'entity_id', page.entity_id,
                'old_data', page.old_data,
                'new_data', page.new_data,
                'created_at', page.created_at
            )
            order by page.created_at desc, page.id desc
        ),
        '[]'::jsonb
    )
    into v_results
    from (
        select log.id, log.actor_id, log.actor_name, log.actor_email,
               log.action, log.entity_type, log.entity_id,
               log.old_data, log.new_data, log.created_at
        from public.admin_audit_logs log
        where (p_action is null or log.action = p_action)
          and (p_entity_type is null or log.entity_type = p_entity_type)
        order by log.created_at desc, log.id desc
        limit p_limit offset p_offset
    ) page;

    return pg_catalog.jsonb_build_object(
        'total', v_total,
        'limit', p_limit,
        'offset', p_offset,
        'results', v_results
    );
end;
$$;

revoke all on function public.get_admin_audit_logs(integer, integer, text, text)
    from public, anon, authenticated;
grant execute on function public.get_admin_audit_logs(integer, integer, text, text)
    to authenticated;

create or replace function public.get_admin_lms_student_report(
    p_limit integer default 100,
    p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_total bigint;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1 from public.users u
        where u.id = v_caller_id and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 500
       or p_offset is null or p_offset < 0 or p_offset > 100000 then
        raise exception 'Invalid report pagination' using errcode = '22023';
    end if;

    select count(*) into v_total
    from public.users u
    where lower(u.role) = 'student';

    with enrollment_stats as (
        select e.user_id,
               count(*)::integer as enrollments_total,
               count(*) filter (where e.completed_at is not null)::integer
                   as enrollments_completed,
               count(*) filter (
                   where e.completed_at is null and e.expires_at > pg_catalog.now()
               )::integer as active_enrollments
        from public.enrollment e
        group by e.user_id
    ),
    lesson_stats as (
        select lp.user_id, count(*)::integer as lessons_completed
        from public.lesson_progress lp
        where lp.completed_at is not null
        group by lp.user_id
    ),
    quiz_stats as (
        select qt.user_id,
               count(*)::integer as quiz_attempts,
               count(*) filter (where qt.is_passed)::integer as quizzes_passed
        from public.quiz_table qt
        group by qt.user_id
    ),
    certificate_stats as (
        select c.user_id, count(*)::integer as certificates_issued
        from public.certificate c
        group by c.user_id
    ),
    xp_stats as (
        select x.user_id, coalesce(sum(x.points), 0)::bigint as xp_total
        from public.xp_events x
        group by x.user_id
    ),
    activity as (
        select activity_rows.user_id, max(activity_rows.activity_at) as last_activity_at
        from (
            select lp.user_id, lp.completed_at as activity_at
            from public.lesson_progress lp
            where lp.completed_at is not null
            union all
            select qt.user_id, qt.taken_at
            from public.quiz_table qt
            union all
            select upload_row.user_id, upload_row.created_at
            from public.assignment_upload upload_row
            union all
            select post_row.user_id, post_row.created_at
            from public.posts post_row
            union all
            select comment_row.user_id, comment_row.created_at
            from public.comments comment_row
        ) activity_rows
        group by activity_rows.user_id
    ),
    page as (
        select u.id, u.first_name, u.second_name, u.email, u.created_at,
               coalesce(es.enrollments_total, 0) as enrollments_total,
               coalesce(es.enrollments_completed, 0) as enrollments_completed,
               coalesce(es.active_enrollments, 0) as active_enrollments,
               coalesce(ls.lessons_completed, 0) as lessons_completed,
               coalesce(qs.quiz_attempts, 0) as quiz_attempts,
               coalesce(qs.quizzes_passed, 0) as quizzes_passed,
               coalesce(cs.certificates_issued, 0) as certificates_issued,
               coalesce(xs.xp_total, 0) as xp_total,
               activity.last_activity_at
        from public.users u
        left join enrollment_stats es on es.user_id = u.id
        left join lesson_stats ls on ls.user_id = u.id
        left join quiz_stats qs on qs.user_id = u.id
        left join certificate_stats cs on cs.user_id = u.id
        left join xp_stats xs on xs.user_id = u.id
        left join activity on activity.user_id = u.id
        where lower(u.role) = 'student'
        order by u.created_at desc, u.id
        limit p_limit offset p_offset
    )
    select coalesce(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'user_id', page.id,
                'first_name', page.first_name,
                'second_name', page.second_name,
                'email', page.email,
                'created_at', page.created_at,
                'enrollments_total', page.enrollments_total,
                'enrollments_completed', page.enrollments_completed,
                'active_enrollments', page.active_enrollments,
                'lessons_completed', page.lessons_completed,
                'quiz_attempts', page.quiz_attempts,
                'quizzes_passed', page.quizzes_passed,
                'certificates_issued', page.certificates_issued,
                'xp_total', page.xp_total,
                'last_activity_at', page.last_activity_at
            )
            order by page.created_at desc, page.id
        ),
        '[]'::jsonb
    )
    into v_results
    from page;

    return pg_catalog.jsonb_build_object(
        'total', v_total,
        'limit', p_limit,
        'offset', p_offset,
        'results', v_results
    );
end;
$$;

create or replace function public.get_admin_lms_tutor_report(
    p_limit integer default 100,
    p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_total bigint;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1 from public.users u
        where u.id = v_caller_id and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 500
       or p_offset is null or p_offset < 0 or p_offset > 100000 then
        raise exception 'Invalid report pagination' using errcode = '22023';
    end if;

    select count(*) into v_total
    from public.users u
    where lower(u.role) = 'tutor';

    with tutor_courses as (
        select c.id, c.instructor_id, c.status
        from public.course c
        where c.instructor_id is not null
    ),
    course_stats as (
        select tc.instructor_id,
               count(*)::integer as courses_total,
               count(*) filter (where tc.status = 'Published')::integer
                   as published_courses
        from tutor_courses tc
        group by tc.instructor_id
    ),
    enrollment_progress as (
        select ranked.instructor_id, ranked.id as enrollment_id, ranked.user_id,
               ranked.completed_at,
               count(l.id)::integer as lessons_total,
               count(l.id) filter (
                   where lp.completed_at is not null
               )::integer as lessons_completed
        from (
            select tc.instructor_id, e.*,
                   pg_catalog.row_number() over (
                       partition by e.user_id, e.course_id
                       order by e.attempt_number desc, e.created_at desc
                   ) attempt_rank
            from tutor_courses tc
            join public.enrollment e on e.course_id = tc.id
        ) ranked
        left join public.module m on m.course_id = ranked.course_id
        left join public.lesson l on l.module_id = m.id
        left join public.lesson_progress lp
          on lp.lesson_id = l.id and lp.user_id = ranked.user_id
        where ranked.attempt_rank = 1
        group by ranked.instructor_id, ranked.id, ranked.user_id, ranked.completed_at
    ),
    enrollment_stats as (
        select ep.instructor_id,
               count(*)::integer as enrollments_total,
               count(distinct ep.user_id)::integer as students_enrolled,
               count(*) filter (where ep.completed_at is not null)::integer
                   as enrollments_completed,
               coalesce(
                   pg_catalog.round(
                       avg(
                           case when ep.lessons_total > 0 then
                               100.0 * ep.lessons_completed / ep.lessons_total
                           else 0 end
                       )::numeric,
                       2
                   ),
                   0
               ) as average_progress_percent
        from enrollment_progress ep
        group by ep.instructor_id
    ),
    pending_stats as (
        select tc.instructor_id, count(*)::integer as pending_submissions
        from tutor_courses tc
        join public.module m on m.course_id = tc.id
        join public.assignment_upload submission on submission.module_id = m.id
        where submission.score is null
        group by tc.instructor_id
    ),
    page as (
        select u.id, u.first_name, u.second_name, u.email, u.created_at,
               coalesce(cs.courses_total, 0) as courses_total,
               coalesce(cs.published_courses, 0) as published_courses,
               coalesce(es.enrollments_total, 0) as enrollments_total,
               coalesce(es.students_enrolled, 0) as students_enrolled,
               coalesce(es.enrollments_completed, 0) as enrollments_completed,
               coalesce(es.average_progress_percent, 0) as average_progress_percent,
               coalesce(ps.pending_submissions, 0) as pending_submissions
        from public.users u
        left join course_stats cs on cs.instructor_id = u.id
        left join enrollment_stats es on es.instructor_id = u.id
        left join pending_stats ps on ps.instructor_id = u.id
        where lower(u.role) = 'tutor'
        order by coalesce(cs.courses_total, 0) desc, u.created_at desc, u.id
        limit p_limit offset p_offset
    )
    select coalesce(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'user_id', page.id,
                'first_name', page.first_name,
                'second_name', page.second_name,
                'email', page.email,
                'created_at', page.created_at,
                'courses_total', page.courses_total,
                'published_courses', page.published_courses,
                'enrollments_total', page.enrollments_total,
                'students_enrolled', page.students_enrolled,
                'enrollments_completed', page.enrollments_completed,
                'average_progress_percent', page.average_progress_percent,
                'pending_submissions', page.pending_submissions
            )
            order by page.courses_total desc, page.created_at desc, page.id
        ),
        '[]'::jsonb
    )
    into v_results
    from page;

    return pg_catalog.jsonb_build_object(
        'total', v_total,
        'limit', p_limit,
        'offset', p_offset,
        'results', v_results
    );
end;
$$;

revoke all on function public.get_admin_audit_logs(integer, integer, text, text)
    from public, anon, authenticated;
revoke all on function public.get_admin_lms_student_report(integer, integer)
    from public, anon, authenticated;
revoke all on function public.get_admin_lms_tutor_report(integer, integer)
    from public, anon, authenticated;
grant execute on function public.get_admin_audit_logs(integer, integer, text, text)
    to authenticated;
grant execute on function public.get_admin_lms_student_report(integer, integer)
    to authenticated;
grant execute on function public.get_admin_lms_tutor_report(integer, integer)
    to authenticated;
-- <<< END 20261216000000_admin_roles_reports_audit.sql

-- >>> BEGIN 20261217000000_xp_idempotency_api_speed.sql
create or replace function public.get_current_lms_profile()
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
    select pg_catalog.jsonb_build_object(
        'id', u.id,
        'first_name', u.first_name,
        'second_name', u.second_name,
        'email', u.email,
        'phone', u.phone,
        'country', u.country,
        'socials', u.socials,
        'role', u.role,
        'avatar', u.avatar,
        'bio', u.bio
    )
    from public.users u
    where u.id = (select auth.uid());
$$;

revoke all on function public.get_current_lms_profile() from public, anon, authenticated;
grant execute on function public.get_current_lms_profile() to authenticated;

with duplicate_xp_events as (
    select
        id,
        user_id,
        source_type,
        source_id,
        max(points) over (
            partition by user_id, source_type, source_id
        ) as canonical_points,
        pg_catalog.row_number() over (
            partition by user_id, source_type, source_id
            order by id
        ) as event_rank
    from public.xp_events
    where source_type is not null and source_id is not null
)
update public.xp_events event
set points = duplicate_xp_events.canonical_points
from duplicate_xp_events
where event.id = duplicate_xp_events.id
  and duplicate_xp_events.event_rank = 1
  and exists (
      select 1
      from duplicate_xp_events duplicate
      where duplicate.event_rank > 1
        and duplicate.user_id = event.user_id
        and duplicate.source_id = event.source_id
        and duplicate.source_type = event.source_type
  );

with duplicate_xp_events as (
    select
        id,
        pg_catalog.row_number() over (
            partition by user_id, source_type, source_id
            order by id
        ) as event_rank
    from public.xp_events
    where source_type is not null and source_id is not null
)
delete from public.xp_events event
using duplicate_xp_events
where event.id = duplicate_xp_events.id
  and duplicate_xp_events.event_rank > 1;

create unique index xp_events_source_unique_idx
    on public.xp_events (user_id, source_type, source_id)
    where source_type is not null and source_id is not null;

insert into public.xp_events (user_id, source_type, source_id, points)
select enrollment.user_id,
       'course_completion',
       enrollment.course_id,
       settings.points
from public.enrollment enrollment
join public.lms_xp_settings settings
  on settings.action = 'course_completion'
where enrollment.completed_at is not null
  and settings.points > 0
group by enrollment.user_id, enrollment.course_id, settings.points
on conflict (user_id, source_type, source_id)
    where source_type is not null and source_id is not null
do nothing;

create index if not exists users_role_created_at_idx
    on public.users (lower(role), created_at desc);
create index if not exists enrollment_course_attempt_user_idx
    on public.enrollment (course_id, attempt_number desc, user_id);
create index if not exists quiz_table_quiz_taken_at_idx
    on public.quiz_table (quiz_id, taken_at desc);
create index if not exists assignment_upload_pending_module_idx
    on public.assignment_upload (module_id, created_at)
    where score is null;

create or replace function public.grade_lms_assignment_submission(
    p_submission_id uuid,
    p_score integer,
    p_xp_value integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_submission public.assignment_upload%rowtype;
    v_student_id uuid;
    v_total_score integer;
    v_course_id uuid;
    v_score integer;
    v_xp_value integer;
begin
    select upload_row.*
    into v_submission
    from public.assignment_upload upload_row
    where upload_row.id = p_submission_id
    for update;
    if not found then
        raise exception 'Assignment submission not found' using errcode = 'P0002';
    end if;
    v_student_id := v_submission.user_id;
    select m.course_id, assignment.total_score
    into v_course_id, v_total_score
    from public.module m
    left join public.assignment assignment on assignment.id = v_submission.assignment_id
    where m.id = v_submission.module_id;
    if v_user_id is null or not public.is_lms_staff(v_course_id) then
        raise exception 'Course staff access is required' using errcode = '42501';
    end if;

    v_score := coalesce(p_score, v_submission.score);
    v_xp_value := coalesce(p_xp_value, v_submission.xp_value, 0);
    if (p_score is not null and p_score < 0)
       or (v_score is not null and v_total_score is not null and v_score > v_total_score)
       or v_xp_value < 0 then
        raise exception 'Invalid assignment score or XP value' using errcode = '22023';
    end if;

    update public.assignment_upload
    set score = v_score, xp_value = v_xp_value
    where id = p_submission_id
    returning * into v_submission;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_student_id::text),
        pg_catalog.hashtext(p_submission_id::text)
    );
    if v_xp_value > 0 then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (v_student_id, 'assignment', p_submission_id, v_xp_value)
        on conflict (user_id, source_type, source_id)
            where source_type is not null and source_id is not null
        do update set points = excluded.points;
    else
        update public.xp_events
        set points = 0
        where user_id = v_student_id
          and source_type = 'assignment'
          and source_id = p_submission_id;
    end if;
    return pg_catalog.to_jsonb(v_submission);
end;
$$;

revoke all on function public.grade_lms_assignment_submission(uuid, integer, integer)
    from public, anon, authenticated;
grant execute on function public.grade_lms_assignment_submission(uuid, integer, integer)
    to authenticated;

create or replace function public.get_lms_xp_summary(
    p_limit integer default 1000,
    p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_role text;
    v_total_points bigint;
    v_total_events bigint;
    v_results jsonb;
begin
    select pg_catalog.lower(profile.role)
    into v_role
    from public.users profile
    where profile.id = v_user_id;

    if v_user_id is null or v_role not in ('student', 'tutor', 'admin') then
        raise exception 'Authenticated LMS user required' using errcode = '42501';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 1000
       or p_offset is null or p_offset < 0 or p_offset > 100000 then
        raise exception 'Invalid XP history pagination' using errcode = '22023';
    end if;

    select coalesce(sum(event.points), 0), count(*)
    into v_total_points, v_total_events
    from public.xp_events event
    where event.user_id = v_user_id;

    select coalesce(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'id', page.id,
                'user_id', page.user_id,
                'source_type', page.source_type,
                'source_id', page.source_id,
                'points', page.points
            )
            order by page.id desc
        ),
        '[]'::jsonb
    )
    into v_results
    from (
        select event.id, event.user_id, event.source_type, event.source_id, event.points
        from public.xp_events event
        where event.user_id = v_user_id
        order by event.id desc
        limit p_limit offset p_offset
    ) page;

    return pg_catalog.jsonb_build_object(
        'results', v_results,
        'total_points', v_total_points,
        'total_events', v_total_events,
        'limit', p_limit,
        'offset', p_offset
    );
end;
$$;

revoke all on function public.get_lms_xp_summary(integer, integer)
    from public, anon, authenticated;
grant execute on function public.get_lms_xp_summary(integer, integer)
    to authenticated;
-- <<< END 20261217000000_xp_idempotency_api_speed.sql

-- >>> BEGIN 20261218000000_admin_assignment_review_xp.sql
alter table public.assignment
    add column if not exists title text not null default 'Assignment';

alter table public.lms_xp_settings
    drop constraint lms_xp_settings_action_check;

alter table public.lms_xp_settings
    add constraint lms_xp_settings_action_check check (
        action in (
            'lesson_completion',
            'course_completion',
            'discussion_post',
            'lesson_comment',
            'assignment_review'
        )
    );

insert into public.lms_xp_settings (action, points)
values ('assignment_review', 0)
on conflict (action) do nothing;

create or replace function public.update_admin_lms_xp_settings(p_settings jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_expected_actions text[] := array[
        'lesson_completion',
        'course_completion',
        'discussion_post',
        'lesson_comment',
        'assignment_review'
    ];
    v_action text;
    v_value jsonb;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_caller_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    if p_settings is null
       or pg_catalog.jsonb_typeof(p_settings) is distinct from 'object' then
        raise exception 'All five supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    if (select count(*) from pg_catalog.jsonb_object_keys(p_settings)) <> 5
       or exists (
           select 1
           from pg_catalog.jsonb_object_keys(p_settings) supplied(action)
           where not (supplied.action = any(v_expected_actions))
       )
       or exists (
           select 1
           from pg_catalog.unnest(v_expected_actions) expected(action)
           where not (p_settings ? expected.action)
       ) then
        raise exception 'All five supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    for v_action, v_value in
        select supplied.action, supplied.value
        from pg_catalog.jsonb_each(p_settings) as supplied(action, value)
    loop
        if pg_catalog.jsonb_typeof(v_value) is distinct from 'number' then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
        if (v_value #>> '{}') !~ '^(0|[1-9][0-9]*)$' then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
        if (v_value #>> '{}')::numeric > 10000 then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
    end loop;

    insert into public.lms_xp_settings (action, points, updated_at, updated_by)
    select supplied.action, (supplied.value #>> '{}')::integer, pg_catalog.now(), v_caller_id
    from pg_catalog.jsonb_each(p_settings) as supplied(action, value)
    on conflict (action) do update
    set points = excluded.points,
        updated_at = excluded.updated_at,
        updated_by = excluded.updated_by;

    update public.lesson
    set xp_value = (p_settings ->> 'lesson_completion')::integer;

    select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
            'action', settings.action,
            'points', settings.points
        )
        order by settings.action
    )
    into v_results
    from public.lms_xp_settings settings;

    return pg_catalog.jsonb_build_object(
        'results', coalesce(v_results, '[]'::jsonb)
    );
end;
$$;

create or replace function public.grade_lms_assignment_submission(
    p_submission_id uuid,
    p_score integer,
    p_xp_value integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_submission public.assignment_upload%rowtype;
    v_student_id uuid;
    v_total_score integer;
    v_course_id uuid;
    v_score integer;
    v_xp_value integer;
begin
    select upload_row.*
    into v_submission
    from public.assignment_upload upload_row
    where upload_row.id = p_submission_id
    for update;
    if not found then
        raise exception 'Assignment submission not found' using errcode = 'P0002';
    end if;
    v_student_id := v_submission.user_id;
    select m.course_id, assignment.total_score, coalesce(settings.points, 0)
    into v_course_id, v_total_score, v_xp_value
    from public.module m
    left join public.assignment assignment on assignment.id = v_submission.assignment_id
    left join public.lms_xp_settings settings on settings.action = 'assignment_review'
    where m.id = v_submission.module_id;
    if v_user_id is null or not public.is_lms_staff(v_course_id) then
        raise exception 'Course staff access is required' using errcode = '42501';
    end if;

    if p_score is null
       or p_score < 0
       or (v_total_score is not null and p_score > v_total_score) then
        raise exception 'Invalid assignment score' using errcode = '22023';
    end if;
    v_score := p_score;

    update public.assignment_upload
    set score = v_score, xp_value = v_xp_value
    where id = p_submission_id
    returning * into v_submission;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_student_id::text),
        pg_catalog.hashtext(p_submission_id::text)
    );
    if v_xp_value > 0 then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (v_student_id, 'assignment', p_submission_id, v_xp_value)
        on conflict (user_id, source_type, source_id)
            where source_type is not null and source_id is not null
        do update set points = excluded.points;
    else
        update public.xp_events
        set points = 0
        where user_id = v_student_id
          and source_type = 'assignment'
          and source_id = p_submission_id;
    end if;
    return pg_catalog.to_jsonb(v_submission);
end;
$$;

revoke all on function public.grade_lms_assignment_submission(uuid, integer, integer)
    from public, anon, authenticated;
grant execute on function public.grade_lms_assignment_submission(uuid, integer, integer)
    to authenticated;
-- <<< END 20261218000000_admin_assignment_review_xp.sql

-- >>> BEGIN 20261218010000_xp_settings_update_where_guard.sql
create or replace function public.update_admin_lms_xp_settings(p_settings jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_expected_actions text[] := array[
        'lesson_completion',
        'course_completion',
        'discussion_post',
        'lesson_comment',
        'assignment_review'
    ];
    v_action text;
    v_value jsonb;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_caller_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    if p_settings is null
       or pg_catalog.jsonb_typeof(p_settings) is distinct from 'object' then
        raise exception 'All five supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    if (select count(*) from pg_catalog.jsonb_object_keys(p_settings)) <> 5
       or exists (
           select 1
           from pg_catalog.jsonb_object_keys(p_settings) supplied(action)
           where not (supplied.action = any(v_expected_actions))
       )
       or exists (
           select 1
           from pg_catalog.unnest(v_expected_actions) expected(action)
           where not (p_settings ? expected.action)
       ) then
        raise exception 'All five supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    for v_action, v_value in
        select supplied.action, supplied.value
        from pg_catalog.jsonb_each(p_settings) as supplied(action, value)
    loop
        if pg_catalog.jsonb_typeof(v_value) is distinct from 'number' then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
        if (v_value #>> '{}') !~ '^(0|[1-9][0-9]*)$' then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
        if (v_value #>> '{}')::numeric > 10000 then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
    end loop;

    insert into public.lms_xp_settings (action, points, updated_at, updated_by)
    select supplied.action, (supplied.value #>> '{}')::integer, pg_catalog.now(), v_caller_id
    from pg_catalog.jsonb_each(p_settings) as supplied(action, value)
    on conflict (action) do update
    set points = excluded.points,
        updated_at = excluded.updated_at,
        updated_by = excluded.updated_by;

    update public.lesson
    set xp_value = (p_settings ->> 'lesson_completion')::integer
    where xp_value is distinct from (p_settings ->> 'lesson_completion')::integer;

    select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
            'action', settings.action,
            'points', settings.points
        )
        order by settings.action
    )
    into v_results
    from public.lms_xp_settings settings;

    return pg_catalog.jsonb_build_object(
        'results', coalesce(v_results, '[]'::jsonb)
    );
end;
$$;
-- <<< END 20261218010000_xp_settings_update_where_guard.sql

-- >>> BEGIN 20261218020000_assignment_pass_mark.sql
alter table public.assignment
    add column if not exists pass_mark integer not null default 50;

alter table public.assignment
    drop constraint if exists assignment_pass_mark_check;

alter table public.assignment
    add constraint assignment_pass_mark_check
    check (pass_mark between 0 and 100);
-- <<< END 20261218020000_assignment_pass_mark.sql

-- >>> BEGIN 20261218030000_public_certificate_verification.sql
create or replace function public.get_public_certificate_verification(
    p_certificate_id uuid
)
returns table (
    certificate_id uuid,
    recipient_name text,
    course_title text,
    issued_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
    select
        certificate.id,
        coalesce(
            nullif(
                pg_catalog.btrim(
                    pg_catalog.concat_ws(
                        ' ',
                        nullif(pg_catalog.btrim(recipient.first_name), ''),
                        nullif(pg_catalog.btrim(recipient.second_name), '')
                    )
                ),
                ''
            ),
            'Learner'
        ),
        course.title,
        certificate.issued_at
    from public.certificate
    join public.users recipient on recipient.id = certificate.user_id
    join public.course on course.id = certificate.course_id
    where certificate.id = p_certificate_id;
$$;

revoke all on function public.get_public_certificate_verification(uuid)
    from public, anon, authenticated;
grant execute on function public.get_public_certificate_verification(uuid)
    to anon, authenticated;
-- <<< END 20261218030000_public_certificate_verification.sql

-- >>> BEGIN 20261218040000_learning_paths.sql
create table public.learning_paths (
    id uuid primary key default gen_random_uuid(),
    slug text not null unique
        check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
    title text not null,
    description text not null default '',
    summary text not null default '',
    category text not null default 'Learning Path',
    duration text not null default '',
    level text not null default 'All Levels',
    featured boolean not null default false,
    skills text[] not null default '{}',
    position integer not null default 0 check (position >= 0),
    is_published boolean not null default false,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.learning_path_courses (
    learning_path_id uuid not null
        references public.learning_paths (id) on delete cascade,
    course_id uuid not null
        references public.course (id) on delete cascade,
    position integer not null default 0 check (position >= 0),
    primary key (learning_path_id, course_id),
    unique (learning_path_id, position)
);

create index learning_path_courses_course_idx
    on public.learning_path_courses (course_id);

alter table public.learning_paths enable row level security;
alter table public.learning_path_courses enable row level security;

revoke all on table public.learning_paths, public.learning_path_courses
    from public, anon, authenticated;
grant select on table public.learning_paths, public.learning_path_courses
    to anon, authenticated;

create policy "Published learning paths are readable"
on public.learning_paths for select to anon, authenticated
using (is_published);

create policy "Courses in published learning paths are readable"
on public.learning_path_courses for select to anon, authenticated
using (
    exists (
        select 1
        from public.learning_paths
        where learning_paths.id = learning_path_courses.learning_path_id
          and learning_paths.is_published
    )
);
-- <<< END 20261218040000_learning_paths.sql

-- >>> BEGIN 20261223000000_course_payments.sql
create table public.lms_payment_settings (
    id boolean primary key default true check (id),
    commission_percent integer not null default 20
        check (commission_percent between 0 and 100),
    updated_at timestamptz not null default now(),
    updated_by uuid references public.users (id) on delete set null
);

insert into public.lms_payment_settings (id, commission_percent)
values (true, 20)
on conflict (id) do nothing;

alter table public.lms_payment_settings enable row level security;
revoke all on public.lms_payment_settings from public, anon, authenticated;

create table public.lms_tutor_payment_destinations (
    user_id uuid primary key references public.users (id) on delete cascade,
    destination_type text not null
        check (destination_type in ('merchant', 'subaccount')),
    settlement_method text not null
        check (settlement_method in ('merchant', 'mobile_money', 'bank')),
    destination_id text not null,
    masked_last_four text,
    updated_at timestamptz not null default now()
);

alter table public.lms_tutor_payment_destinations enable row level security;
revoke all on public.lms_tutor_payment_destinations from public, anon, authenticated;
grant select on public.lms_tutor_payment_destinations to authenticated;

create policy "Tutors can read their own payment destination"
on public.lms_tutor_payment_destinations for select to authenticated
using (
    user_id = (select auth.uid())
    and exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid())
          and lower(profile.role) = 'tutor'
    )
);

create table public.lms_course_payments (
    reference uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.users (id) on delete cascade,
    course_id uuid not null,
    instructor_id uuid not null,
    course_title text not null,
    course_slug text not null,
    method text not null check (method in ('mobile_money', 'card')),
    amount integer not null check (amount > 0),
    currency text not null check (currency = 'UGX'),
    commission_percent integer not null check (commission_percent between 0 and 100),
    platform_amount integer not null check (platform_amount >= 0),
    instructor_amount integer not null check (instructor_amount >= 0),
    status text not null default 'pending'
        check (status in ('pending', 'processing', 'completed', 'failed', 'cancelled')),
    provider text not null default 'makypay' check (provider = 'makypay'),
    provider_transaction_id text unique,
    provider_reference text,
    provider_split_rule_id text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    completed_at timestamptz,
    check (platform_amount + instructor_amount = amount)
);

create index lms_course_payments_user_history_idx
    on public.lms_course_payments (user_id, created_at desc, reference desc);

create unique index lms_course_payments_one_pending_per_course_idx
    on public.lms_course_payments (user_id, course_id)
    where status in ('pending', 'processing');

alter table public.lms_course_payments enable row level security;
revoke all on public.lms_course_payments from public, anon, authenticated;
grant select on public.lms_course_payments to authenticated;

create policy "Learners can read their own course payments"
on public.lms_course_payments for select to authenticated
using (user_id = (select auth.uid()));

create or replace function public.get_admin_lms_payment_settings()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_settings public.lms_payment_settings%rowtype;
begin
    if v_caller_id is null or not exists (
        select 1 from public.users profile
        where profile.id = v_caller_id
          and lower(profile.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    select * into v_settings
    from public.lms_payment_settings
    where id = true;

    return pg_catalog.jsonb_build_object(
        'commission_percent', v_settings.commission_percent,
        'updated_at', v_settings.updated_at
    );
end;
$$;

create or replace function public.update_admin_lms_payment_settings(
    p_commission_percent integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_old_percent integer;
begin
    if v_caller_id is null or not exists (
        select 1 from public.users profile
        where profile.id = v_caller_id
          and lower(profile.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    if p_commission_percent is null or p_commission_percent not between 0 and 100 then
        raise exception 'Commission must be an integer between 0 and 100'
            using errcode = '22023';
    end if;

    select commission_percent into v_old_percent
    from public.lms_payment_settings
    where id = true
    for update;

    update public.lms_payment_settings
    set commission_percent = p_commission_percent,
        updated_at = pg_catalog.now(),
        updated_by = v_caller_id
    where id = true;

    insert into public.admin_audit_logs (
        actor_id, actor_name, actor_email, action, entity_type, old_data, new_data
    )
    select
        v_caller_id,
        pg_catalog.concat_ws(' ', profile.first_name, profile.second_name),
        profile.email,
        'payment_settings.commission_updated',
        'lms_payment_settings',
        pg_catalog.jsonb_build_object('commission_percent', v_old_percent),
        pg_catalog.jsonb_build_object('commission_percent', p_commission_percent)
    from public.users profile
    where profile.id = v_caller_id;

    return pg_catalog.jsonb_build_object(
        'commission_percent', p_commission_percent,
        'updated_at', pg_catalog.now()
    );
end;
$$;

create or replace function public.get_lms_payment_checkout_config(p_course_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course public.course%rowtype;
    v_destination public.lms_tutor_payment_destinations%rowtype;
    v_commission integer;
begin
    if v_user_id is null or not public.can_learn_lms_course(p_course_id) then
        raise exception 'Course purchase is not available to this account'
            using errcode = '42501';
    end if;

    select * into v_course
    from public.course
    where id = p_course_id and status = 'Published';
    if not found then
        raise exception 'Published course not found' using errcode = 'P0002';
    end if;

    select commission_percent into v_commission
    from public.lms_payment_settings
    where id = true;

    select * into v_destination
    from public.lms_tutor_payment_destinations
    where user_id = v_course.instructor_id;

    return pg_catalog.jsonb_build_object(
        'commission_percent', v_commission,
        'destination_type', v_destination.destination_type,
        'destination_id', v_destination.destination_id
    );
end;
$$;

create or replace function public.create_lms_payment_order(
    p_course_id uuid,
    p_method text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course public.course%rowtype;
    v_commission integer;
    v_platform_amount integer;
    v_payment public.lms_course_payments%rowtype;
    v_existing public.enrollment%rowtype;
begin
    if v_user_id is null or not public.can_learn_lms_course(p_course_id) then
        raise exception 'Course purchase is not available to this account'
            using errcode = '42501';
    end if;
    if p_method is null or p_method not in ('mobile_money', 'card') then
        raise exception 'Payment method must be mobile_money or card'
            using errcode = '22023';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_course_id::text)
    );

    select * into v_course
    from public.course
    where id = p_course_id and status = 'Published'
    for share;
    if not found then
        raise exception 'Published course not found' using errcode = 'P0002';
    end if;
    if v_course.price < 500 or v_course.price > 10000000
       or coalesce(v_course.currency, 'UGX') <> 'UGX' then
        raise exception 'Course price is not supported by MakyPay'
            using errcode = '22023';
    end if;
    if p_method = 'card' and v_course.price > 100000 then
        raise exception 'Card payments are limited to UGX 100,000 per payment'
            using errcode = '22023';
    end if;
    if v_course.instructor_id is null then
        raise exception 'Course tutor is not available for payouts'
            using errcode = '22023';
    end if;

    select * into v_existing
    from public.enrollment
    where user_id = v_user_id and course_id = p_course_id
    order by attempt_number desc
    limit 1
    for update;
    if found and (
        v_existing.completed_at is not null
        or v_existing.expires_at > pg_catalog.now()
    ) then
        raise exception 'An active or completed enrollment already exists'
            using errcode = '23505';
    end if;

    select commission_percent into v_commission
    from public.lms_payment_settings
    where id = true;
    v_platform_amount := pg_catalog.round(
        v_course.price::numeric * v_commission / 100
    )::integer;

    if v_commission < 100 and not exists (
        select 1 from public.lms_tutor_payment_destinations destination
        where destination.user_id = v_course.instructor_id
    ) then
        raise exception 'Course tutor has not configured a MakyPay payout destination'
            using errcode = '22023';
    end if;

    insert into public.lms_course_payments (
        user_id, course_id, instructor_id, course_title, course_slug, method,
        amount, currency, commission_percent, platform_amount, instructor_amount
    )
    values (
        v_user_id, v_course.id, v_course.instructor_id, v_course.title, v_course.slug,
        p_method, v_course.price, 'UGX', v_commission, v_platform_amount,
        v_course.price - v_platform_amount
    )
    returning * into v_payment;

    return pg_catalog.to_jsonb(v_payment);
end;
$$;

create or replace function public.set_lms_tutor_payment_destination(
    p_destination_type text,
    p_settlement_method text,
    p_destination_id text,
    p_masked_last_four text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_destination public.lms_tutor_payment_destinations%rowtype;
begin
    if v_user_id is null or not exists (
        select 1 from public.users profile
        where profile.id = v_user_id and lower(profile.role) = 'tutor'
    ) then
        raise exception 'Tutor role required' using errcode = '42501';
    end if;
    if p_destination_type is null
       or p_settlement_method is null
       or p_destination_type not in ('merchant', 'subaccount')
       or p_settlement_method not in ('merchant', 'mobile_money', 'bank')
       or (p_settlement_method = 'merchant' and p_destination_type <> 'merchant')
       or (p_settlement_method <> 'merchant' and p_destination_type <> 'subaccount')
       or p_destination_id is null
       or pg_catalog.length(p_destination_id) > 100
       or (p_masked_last_four is not null
           and p_masked_last_four !~ '^[0-9]{4}$') then
        raise exception 'Invalid MakyPay payout destination'
            using errcode = '22023';
    end if;

    insert into public.lms_tutor_payment_destinations (
        user_id, destination_type, settlement_method, destination_id,
        masked_last_four, updated_at
    )
    values (
        v_user_id, p_destination_type, p_settlement_method, p_destination_id,
        p_masked_last_four, pg_catalog.now()
    )
    on conflict (user_id) do update
    set destination_type = excluded.destination_type,
        settlement_method = excluded.settlement_method,
        destination_id = excluded.destination_id,
        masked_last_four = excluded.masked_last_four,
        updated_at = excluded.updated_at
    returning * into v_destination;

    return pg_catalog.jsonb_build_object(
        'settlement_method', v_destination.settlement_method,
        'masked_last_four', v_destination.masked_last_four,
        'updated_at', v_destination.updated_at
    );
end;
$$;

create or replace function public.cancel_lms_payment_order(p_reference uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
    update public.lms_course_payments
    set status = 'failed',
        updated_at = pg_catalog.now()
    where reference = p_reference
      and status = 'pending'
      and provider_transaction_id is null;
    return found;
end;
$$;

create or replace function public.process_lms_makypay_payment(
    p_reference uuid,
    p_transaction_id text,
    p_provider_reference text,
    p_status text,
    p_net_amount integer,
    p_currency text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_payment public.lms_course_payments%rowtype;
    v_course public.course%rowtype;
    v_previous public.enrollment%rowtype;
    v_attempt_number integer := 1;
    v_start timestamptz := pg_catalog.now();
    v_progress jsonb;
    v_enrollment public.enrollment%rowtype;
begin
    if p_status is null or p_status not in ('completed', 'failed', 'cancelled') then
        raise exception 'Unsupported MakyPay transaction status'
            using errcode = '22023';
    end if;

    select * into v_payment
    from public.lms_course_payments
    where reference = p_reference
    for update;
    if not found then
        raise exception 'Payment reference not found' using errcode = 'P0002';
    end if;

    if v_payment.status = 'completed' then
        if v_payment.provider_transaction_id is distinct from p_transaction_id then
            raise exception 'Payment was already completed by another transaction'
                using errcode = '23505';
        end if;
        select * into v_enrollment
        from public.enrollment
        where user_id = v_payment.user_id
          and course_id = v_payment.course_id
        order by attempt_number desc
        limit 1;
        return pg_catalog.jsonb_build_object(
            'payment', pg_catalog.to_jsonb(v_payment),
            'enrollment', pg_catalog.to_jsonb(v_enrollment)
        );
    end if;
    if v_payment.status in ('failed', 'cancelled') then
        return pg_catalog.jsonb_build_object(
            'payment', pg_catalog.to_jsonb(v_payment),
            'enrollment', null
        );
    end if;

    if p_status = 'failed' or p_status = 'cancelled' then
        update public.lms_course_payments
        set status = p_status,
            provider_transaction_id = p_transaction_id,
            provider_reference = p_provider_reference,
            updated_at = pg_catalog.now()
        where reference = p_reference
        returning * into v_payment;
        return pg_catalog.jsonb_build_object(
            'payment', pg_catalog.to_jsonb(v_payment),
            'enrollment', null
        );
    end if;

    if p_net_amount is distinct from v_payment.amount
       or p_currency is distinct from v_payment.currency
       or p_transaction_id is null
       or p_transaction_id = '' then
        raise exception 'Verified MakyPay amount or currency does not match the order'
            using errcode = '22023';
    end if;

    select * into v_course
    from public.course
    where id = v_payment.course_id
    for share;
    if not found then
        raise exception 'Purchased course no longer exists' using errcode = 'P0002';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_payment.user_id::text),
        pg_catalog.hashtext(v_payment.course_id::text)
    );

    select * into v_previous
    from public.enrollment
    where user_id = v_payment.user_id and course_id = v_payment.course_id
    order by attempt_number desc
    limit 1
    for update;

    if found then
        if v_previous.completed_at is not null or v_previous.expires_at > v_start then
            v_enrollment := v_previous;
        else
            v_attempt_number := v_previous.attempt_number + 1;
            select coalesce(
                pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object(
                        'lesson_id', progress.lesson_id,
                        'completed_at', progress.completed_at
                    )
                    order by progress.lesson_id
                ),
                '[]'::jsonb
            )
            into v_progress
            from public.lesson_progress progress
            join public.lesson lesson on lesson.id = progress.lesson_id
            join public.module module on module.id = lesson.module_id
            where progress.user_id = v_payment.user_id
              and module.course_id = v_payment.course_id
              and progress.completed_at is not null;

            update public.enrollment
            set progress_snapshot = v_progress
            where id = v_previous.id;

            update public.lesson_progress progress
            set completed_at = null
            from public.lesson lesson
            join public.module module on module.id = lesson.module_id
            where progress.lesson_id = lesson.id
              and module.course_id = v_payment.course_id
              and progress.user_id = v_payment.user_id;
        end if;
    end if;

    if v_enrollment.id is null then
        insert into public.enrollment (
            user_id, course_id, created_at, updated_at, starts_at, timeframe_days,
            weekly_plan_snapshot, expires_at, attempt_number
        )
        values (
            v_payment.user_id, v_payment.course_id, v_start, v_start, v_start,
            v_course.timeframe_days, v_course.weekly_plan,
            v_start + pg_catalog.make_interval(days => v_course.timeframe_days * 2),
            v_attempt_number
        )
        returning * into v_enrollment;
    end if;

    update public.lms_course_payments
    set status = 'completed',
        provider_transaction_id = p_transaction_id,
        provider_reference = p_provider_reference,
        updated_at = pg_catalog.now(),
        completed_at = pg_catalog.now()
    where reference = p_reference
    returning * into v_payment;

    return pg_catalog.jsonb_build_object(
        'payment', pg_catalog.to_jsonb(v_payment),
        'enrollment', pg_catalog.to_jsonb(v_enrollment)
    );
end;
$$;

revoke all on function public.get_admin_lms_payment_settings()
    from public, anon, authenticated;
grant execute on function public.get_admin_lms_payment_settings()
    to authenticated;

revoke all on function public.update_admin_lms_payment_settings(integer)
    from public, anon, authenticated;
grant execute on function public.update_admin_lms_payment_settings(integer)
    to authenticated;

revoke all on function public.get_lms_payment_checkout_config(uuid)
    from public, anon;
grant execute on function public.get_lms_payment_checkout_config(uuid)
    to authenticated;

revoke all on function public.create_lms_payment_order(uuid, text)
    from public, anon;
grant execute on function public.create_lms_payment_order(uuid, text)
    to authenticated;

revoke all on function public.set_lms_tutor_payment_destination(text, text, text, text)
    from public, anon, authenticated;
grant execute on function public.set_lms_tutor_payment_destination(text, text, text, text)
    to authenticated;

revoke all on function public.cancel_lms_payment_order(uuid)
    from public, anon, authenticated;
grant execute on function public.cancel_lms_payment_order(uuid)
    to service_role;

revoke all on function public.process_lms_makypay_payment(
    uuid, text, text, text, integer, text
) from public, anon, authenticated;
grant execute on function public.process_lms_makypay_payment(
    uuid, text, text, text, integer, text
) to service_role;

create or replace function public.create_lms_enrollment(p_course_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course public.course%rowtype;
    v_previous public.enrollment%rowtype;
    v_attempt_number integer := 1;
    v_start timestamptz := pg_catalog.now();
    v_progress jsonb;
    v_enrollment public.enrollment%rowtype;
begin
    if v_user_id is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_course_id::text)
    );

    select * into v_course
    from public.course c
    where c.id = p_course_id and c.status = 'Published'
    for share;
    if not found then
        raise exception 'Published course not found' using errcode = 'P0002';
    end if;
    if v_course.price > 0 then
        raise exception 'Payment is required before enrolling in this course'
            using errcode = '42501';
    end if;
    if not public.can_learn_lms_course(p_course_id) then
        raise exception 'Only students and tutors learning another tutor''s published course may enroll'
            using errcode = '42501';
    end if;

    select * into v_previous
    from public.enrollment e
    where e.user_id = v_user_id and e.course_id = p_course_id
    order by e.attempt_number desc
    limit 1
    for update;

    if found then
        if v_previous.completed_at is not null then
            raise exception 'This course has already been completed'
                using errcode = '23505';
        end if;
        if v_previous.expires_at > v_start then
            raise exception 'An active course enrollment already exists'
                using errcode = '23505';
        end if;

        v_attempt_number := v_previous.attempt_number + 1;
        select coalesce(
            pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'lesson_id', lp.lesson_id,
                    'completed_at', lp.completed_at
                )
                order by lp.lesson_id
            ),
            '[]'::jsonb
        )
        into v_progress
        from public.lesson_progress lp
        join public.lesson l on l.id = lp.lesson_id
        join public.module m on m.id = l.module_id
        where lp.user_id = v_user_id
          and m.course_id = p_course_id
          and lp.completed_at is not null;

        update public.enrollment
        set progress_snapshot = v_progress
        where id = v_previous.id;

        update public.lesson_progress lp
        set completed_at = null
        from public.lesson l
        join public.module m on m.id = l.module_id
        where lp.lesson_id = l.id
          and m.course_id = p_course_id
          and lp.user_id = v_user_id;
    end if;

    insert into public.enrollment (
        user_id, course_id, created_at, updated_at, starts_at, timeframe_days,
        weekly_plan_snapshot, expires_at, attempt_number
    )
    values (
        v_user_id, p_course_id, v_start, v_start, v_start, v_course.timeframe_days,
        v_course.weekly_plan,
        v_start + pg_catalog.make_interval(days => v_course.timeframe_days * 2),
        v_attempt_number
    )
    returning * into v_enrollment;

    return pg_catalog.to_jsonb(v_enrollment);
end;
$$;

revoke all on function public.create_lms_enrollment(uuid) from public, anon, authenticated;
grant execute on function public.create_lms_enrollment(uuid) to authenticated;

-- <<< END 20261223000000_course_payments.sql

-- >>> BEGIN 20261225000000_admin_signup_approval.sql
alter table public.users
    add column admin_signup_status text not null default 'not_requested'
        check (admin_signup_status in ('not_requested', 'pending', 'approved'));

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_admin_signup boolean;
begin
    v_admin_signup := pg_catalog.lower(pg_catalog.btrim(
        coalesce(new.raw_user_meta_data ->> 'role', '')
    )) = 'admin';
    insert into public.users (
        id, first_name, second_name, email, role, admin_signup_status
    )
    values (
        new.id,
        coalesce(new.raw_user_meta_data ->> 'first_name', ''),
        coalesce(new.raw_user_meta_data ->> 'second_name', ''),
        new.email,
        case
            when v_admin_signup then 'Student'
            when pg_catalog.lower(coalesce(new.raw_user_meta_data ->> 'role', '')) = 'tutor'
                then 'Tutor'
            else 'Student'
        end,
        case when v_admin_signup then 'pending' else 'not_requested' end
    )
    on conflict (id) do nothing;
    return new;
end;
$$;

revoke all on function public.handle_new_auth_user()
    from public, anon, authenticated;

create or replace function public.get_current_lms_profile()
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
    select pg_catalog.jsonb_build_object(
        'id', u.id,
        'first_name', u.first_name,
        'second_name', u.second_name,
        'email', u.email,
        'phone', u.phone,
        'country', u.country,
        'socials', u.socials,
        'role', u.role,
        'avatar', u.avatar,
        'bio', u.bio,
        'admin_signup_status', u.admin_signup_status
    )
    from public.users u
    where u.id = (select auth.uid());
$$;

revoke all on function public.get_current_lms_profile()
    from public, anon, authenticated;
grant execute on function public.get_current_lms_profile() to authenticated;

create or replace function public.approve_admin_signup_request(p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor_id uuid := (select auth.uid());
    v_target public.users%rowtype;
begin
    if v_actor_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_actor_id
          and pg_catalog.lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_user_id is null then
        raise exception 'User ID is required' using errcode = '22023';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext('admin_user_role_change'),
        0
    );
    if not exists (
        select 1
        from public.users u
        where u.id = v_actor_id
          and pg_catalog.lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    select * into v_target
    from public.users u
    where u.id = p_user_id
    for update;
    if not found then
        raise exception 'User not found' using errcode = 'P0002';
    end if;
    if v_target.admin_signup_status <> 'pending' then
        raise exception 'Admin signup request is not pending' using errcode = '22023';
    end if;

    update public.users u
    set role = 'Admin',
        admin_signup_status = 'approved',
        updated_at = pg_catalog.now()
    where u.id = p_user_id
    returning * into v_target;

    return pg_catalog.jsonb_build_object(
        'user', pg_catalog.jsonb_build_object(
            'id', v_target.id,
            'first_name', v_target.first_name,
            'second_name', v_target.second_name,
            'email', v_target.email,
            'role', v_target.role,
            'admin_signup_status', v_target.admin_signup_status
        )
    );
end;
$$;

revoke all on function public.approve_admin_signup_request(uuid)
    from public, anon, authenticated;
grant execute on function public.approve_admin_signup_request(uuid)
    to authenticated;
-- <<< END 20261225000000_admin_signup_approval.sql


-- >>> BEGIN 20261225010000_course_category_hierarchy.sql
alter table public.categories
    add column parent_id uuid references public.categories (id) on delete restrict;

create index categories_parent_id_idx on public.categories (parent_id);

do $$
declare
    category_taxonomy jsonb := $taxonomy$
[
  {
    "name": "Information Technology",
    "slug": "information-technology",
    "subcategories": [
      "Computer Fundamentals",
      "Computer Hardware and Maintenance",
      "IT Support and Helpdesk",
      "Software Development",
      "Programming and Coding",
      "Web Development",
      "Mobile App Development",
      "Database Management",
      "Computer Networking",
      "Cybersecurity",
      "Ethical Hacking",
      "Cloud Computing",
      "Artificial Intelligence",
      "Machine Learning",
      "Data Science and Analytics",
      "Information Systems",
      "Game Development",
      "Blockchain and Emerging Technologies",
      "IT Project Management",
      "Digital Transformation"
    ]
  },
  {
    "name": "Digital Skills & Productivity",
    "slug": "digital-skills-productivity",
    "subcategories": [
      "Google Workspace",
      "Microsoft 365",
      "Excel Fundamentals",
      "Excel Advanced",
      "PowerPoint",
      "Word Processing",
      "Google Docs and Sheets",
      "Email and Calendar Management",
      "Digital Collaboration",
      "Online Research",
      "Digital Citizenship",
      "Internet and Browser Skills",
      "File Management and Cloud Storage",
      "Typing and Keyboard Skills",
      "PDF Tools and Document Management",
      "Digital Presentation Skills",
      "Cyber Hygiene and Online Safety",
      "AI Tools for Everyday Productivity",
      "Digital Communication",
      "Remote Team Productivity"
    ]
  },
  {
    "name": "Business & Entrepreneurship",
    "slug": "business-entrepreneurship",
    "subcategories": [
      "Entrepreneurship Fundamentals",
      "Business Plan Development",
      "Starting a Business",
      "Small Business Management",
      "Business Administration",
      "Business Strategy",
      "Business Development",
      "Business Communication",
      "Business Model Design",
      "Business Innovation",
      "Business Operations",
      "E-commerce",
      "Online Business",
      "Social Enterprise",
      "Franchising",
      "Business Research and Feasibility Studies",
      "Customer Service",
      "Customer Relationship Management",
      "Procurement and Purchasing",
      "Supply Chain Management",
      "Inventory Management",
      "Quality Management",
      "Risk Management"
    ]
  },
  {
    "name": "Management & Leadership",
    "slug": "management-leadership",
    "subcategories": [
      "Leadership Skills",
      "General Management",
      "Human Resource Management",
      "Project Management",
      "Operations Management",
      "Strategic Management",
      "Office Administration",
      "Supervisory Management",
      "Team Management",
      "Change Management",
      "Performance Management",
      "Conflict Management",
      "Time and Resource Management",
      "Logistics Management",
      "Warehouse Management",
      "Facilities Management",
      "Business Process Management",
      "Organisational Development",
      "Corporate Governance"
    ]
  },
  {
    "name": "Accounting, Finance & Banking",
    "slug": "accounting-finance-banking",
    "subcategories": [
      "Accounting Fundamentals",
      "Bookkeeping",
      "Financial Management",
      "Managerial Accounting",
      "Financial Reporting",
      "Taxation",
      "Auditing",
      "Payroll Management",
      "Banking",
      "Investment Fundamentals",
      "Insurance",
      "Microfinance",
      "Personal Finance",
      "Financial Analysis",
      "Budgeting and Forecasting",
      "Credit Management",
      "Financial Risk Management"
    ]
  },
  {
    "name": "Financial Literacy & Financial Technology",
    "slug": "financial-literacy-fintech",
    "subcategories": [
      "Financial Literacy",
      "Savings and Budgeting",
      "Debt Management",
      "Personal Money Management",
      "Mobile Money",
      "Digital Banking",
      "Financial Inclusion",
      "Digital Payments",
      "FinTech Innovation",
      "Microfinance",
      "Digital Financial Safety",
      "Responsible Borrowing",
      "Small Business Financial Records",
      "Mobile and Agent Banking"
    ]
  },
  {
    "name": "Sales & Marketing",
    "slug": "sales-marketing",
    "subcategories": [
      "Marketing Fundamentals",
      "Digital Marketing",
      "Social Media Marketing",
      "Content Marketing",
      "Search Engine Optimisation (SEO)",
      "Search Engine Marketing (SEM)",
      "Email Marketing",
      "Affiliate Marketing",
      "Marketing Management",
      "Marketing Strategy",
      "Brand Management",
      "Advertising",
      "Public Relations",
      "Market Research",
      "Consumer Behaviour",
      "Sales Management",
      "Sales Techniques",
      "Retail Sales",
      "Customer Acquisition",
      "Lead Generation",
      "E-commerce Marketing",
      "Marketing Analytics"
    ]
  },
  {
    "name": "Freelancing & Online Income",
    "slug": "freelancing-online-income",
    "subcategories": [
      "Freelancing Fundamentals",
      "Upwork",
      "Fiverr",
      "Virtual Assistance",
      "Remote Work",
      "Online Business",
      "Digital Products",
      "Online Selling",
      "Content Monetisation",
      "Personal Branding",
      "Portfolio Development",
      "Client Communication",
      "Proposal and Bid Writing",
      "Freelance Pricing and Invoicing",
      "Remote Customer Support",
      "Creator Economy",
      "Online Tutoring",
      "Digital Service Businesses"
    ]
  },
  {
    "name": "Personal Development & Employability",
    "slug": "personal-development-employability",
    "subcategories": [
      "Communication Skills",
      "Personal Effectiveness",
      "Time Management",
      "Self-Management",
      "Emotional Intelligence",
      "Critical Thinking",
      "Problem Solving",
      "Decision Making",
      "Creativity and Innovation",
      "Public Speaking",
      "Confidence Building",
      "Goal Setting",
      "Stress Management",
      "Motivation",
      "Negotiation Skills",
      "Interpersonal Skills",
      "Professional Development",
      "Workplace Readiness",
      "Career Development",
      "CV and Resume Writing",
      "Interview Skills",
      "Job Search Skills",
      "Workplace Ethics"
    ]
  },
  {
    "name": "Language & Communication",
    "slug": "language-communication",
    "subcategories": [
      "English Language",
      "English Grammar",
      "English Vocabulary",
      "English Writing",
      "English Speaking and Listening",
      "Business English",
      "Academic English",
      "Professional Communication",
      "French",
      "Spanish",
      "German",
      "Japanese",
      "Chinese",
      "Arabic",
      "Italian",
      "Other Foreign Languages",
      "Translation and Interpretation",
      "Language Teaching",
      "Sign Language"
    ]
  },
  {
    "name": "Teaching, Education & Academics",
    "slug": "teaching-education-academics",
    "subcategories": [
      "Teaching Methods",
      "Educational Psychology",
      "Classroom Management",
      "Curriculum Development",
      "Lesson Planning",
      "Educational Leadership",
      "Early Childhood Education",
      "Primary Education",
      "Secondary Education",
      "Special Needs Education",
      "Adult Education",
      "Online Teaching",
      "Instructional Design",
      "Assessment and Evaluation",
      "Teacher Training",
      "Educational Technology",
      "Academic Writing",
      "Research Methods",
      "Mathematics",
      "Science",
      "Humanities",
      "History",
      "Geography",
      "Sociology",
      "Philosophy"
    ]
  },
  {
    "name": "Health & Wellbeing",
    "slug": "health-wellbeing",
    "subcategories": [
      "Nursing",
      "Patient Care",
      "First Aid and Emergency Care",
      "Healthcare Administration",
      "Medical Science",
      "Human Anatomy and Physiology",
      "Mental Health Awareness",
      "Psychology",
      "Counselling Skills",
      "Nutrition and Dietetics",
      "Health and Fitness",
      "Public Health",
      "Community Health",
      "Caregiving and Elderly Care",
      "Disability Care",
      "Occupational Health and Safety",
      "Dental Health",
      "Health Education",
      "Disease Prevention and Control",
      "Workplace Wellbeing"
    ]
  },
  {
    "name": "Vocational & Technical Skills",
    "slug": "vocational-technical-skills",
    "subcategories": [
      "Tailoring and Garment Making",
      "Fashion Design",
      "Pattern Drafting and Cutting",
      "Hairdressing",
      "Barbering",
      "Beauty Therapy",
      "Nail Technology",
      "Makeup Artistry",
      "Electrical Installation",
      "Plumbing",
      "Welding and Fabrication",
      "Motor Vehicle Repair",
      "Motorcycle Repair",
      "Refrigeration and Air Conditioning",
      "Mobile Phone Repair",
      "Computer Repair",
      "Home Appliance Repair",
      "Carpentry and Joinery",
      "Masonry and Bricklaying",
      "Painting and Decoration",
      "Solar Installation and Maintenance",
      "Electronics Repair",
      "Bicycle Repair",
      "Practical Workshop Safety"
    ]
  },
  {
    "name": "Engineering & Construction",
    "slug": "engineering-construction",
    "subcategories": [
      "Civil Engineering",
      "Mechanical Engineering",
      "Electrical Engineering",
      "Electronics Engineering",
      "Chemical Engineering",
      "Structural Engineering",
      "Environmental Engineering",
      "Industrial Engineering",
      "Construction Management",
      "Building Technology",
      "Architecture and Design",
      "Surveying",
      "Computer-Aided Design (CAD)",
      "Maintenance Engineering",
      "Renewable Energy",
      "Occupational Safety",
      "Road and Infrastructure Construction",
      "Quantity Surveying"
    ]
  },
  {
    "name": "Agriculture & Agribusiness",
    "slug": "agriculture-agribusiness",
    "subcategories": [
      "Crop Production",
      "Soil Science and Soil Management",
      "Agribusiness Management",
      "Animal Husbandry",
      "Poultry Farming",
      "Dairy Farming",
      "Pig Farming",
      "Fish Farming and Aquaculture",
      "Horticulture",
      "Organic Farming",
      "Agroforestry",
      "Irrigation and Water Management",
      "Farm Mechanisation",
      "Post-Harvest Handling",
      "Food Processing and Preservation",
      "Agricultural Marketing",
      "Climate-Smart Agriculture",
      "Agricultural Finance",
      "Cooperative Management"
    ]
  },
  {
    "name": "Hospitality, Tourism & Food Services",
    "slug": "hospitality-tourism-food-services",
    "subcategories": [
      "Hotel Management",
      "Front Office Operations",
      "Housekeeping",
      "Food and Beverage Service",
      "Catering",
      "Food Preparation and Cooking",
      "Baking and Pastry",
      "Food Safety and Hygiene",
      "Restaurant Management",
      "Event Planning",
      "Tourism Management",
      "Travel Operations",
      "Customer Experience in Hospitality",
      "Barista Skills",
      "Hospitality Entrepreneurship"
    ]
  },
  {
    "name": "Community Development & Social Impact",
    "slug": "community-development-social-impact",
    "subcategories": [
      "Community Development",
      "Project Planning",
      "NGO Management",
      "Nonprofit Management",
      "Fundraising",
      "Grant Writing",
      "Monitoring and Evaluation",
      "Social Impact Assessment",
      "Youth Development",
      "Community Leadership",
      "Volunteer Management",
      "Community Mobilisation",
      "Advocacy and Campaigning",
      "Gender and Social Inclusion",
      "Disability Inclusion",
      "Child Protection and Safeguarding",
      "Humanitarian Project Management",
      "Participatory Development",
      "Community Needs Assessment",
      "Report Writing for NGOs"
    ]
  },
  {
    "name": "Law, Governance & Public Administration",
    "slug": "law-governance-public-administration",
    "subcategories": [
      "Introduction to Law",
      "Business Law",
      "Employment and Labour Law",
      "Human Rights",
      "Public Administration",
      "Public Policy",
      "Local Government",
      "Governance and Accountability",
      "Compliance",
      "Data Protection and Privacy",
      "Contract Management",
      "Legal Research",
      "Civic Education",
      "Records Management"
    ]
  },
  {
    "name": "Environment, Climate & Sustainability",
    "slug": "environment-climate-sustainability",
    "subcategories": [
      "Environmental Awareness",
      "Climate Change",
      "Climate Adaptation",
      "Environmental Management",
      "Waste Management and Recycling",
      "Water and Sanitation",
      "Renewable Energy",
      "Energy Efficiency",
      "Biodiversity Conservation",
      "Natural Resource Management",
      "Environmental Impact Assessment",
      "Sustainable Business",
      "Disaster Risk Reduction",
      "Green Entrepreneurship"
    ]
  },
  {
    "name": "Science & Mathematics",
    "slug": "science-mathematics",
    "subcategories": [
      "Biology",
      "Chemistry",
      "Physics",
      "Environmental Science",
      "General Science",
      "Mathematics Fundamentals",
      "Algebra",
      "Geometry",
      "Statistics",
      "Applied Mathematics",
      "Scientific Research",
      "Laboratory Skills"
    ]
  },
  {
    "name": "Arts, Media & Creative Design",
    "slug": "arts-media-creative-design",
    "subcategories": [
      "Graphic Design",
      "Digital Illustration",
      "Photography",
      "Video Production",
      "Video Editing",
      "Animation",
      "Journalism",
      "Creative Writing",
      "Content Creation",
      "Audio Production",
      "Music Fundamentals",
      "Publishing",
      "UI and UX Design",
      "Brand and Visual Identity",
      "Creative Entrepreneurship"
    ]
  },
  {
    "name": "Transportation, Logistics & Supply Chain",
    "slug": "transportation-logistics-supply-chain",
    "subcategories": [
      "Transport Management",
      "Fleet Management",
      "Driving and Road Safety",
      "Logistics Management",
      "Warehousing",
      "Inventory and Stock Control",
      "Distribution Management",
      "Supply Chain Fundamentals",
      "Import and Export",
      "Clearing and Forwarding",
      "Procurement",
      "Last-Mile Delivery"
    ]
  },
  {
    "name": "Lifestyle & Practical Life Skills",
    "slug": "lifestyle-practical-life-skills",
    "subcategories": [
      "Home Management",
      "Cooking Skills",
      "Personal Grooming",
      "Fashion and Style",
      "Parenting Skills",
      "Home Gardening",
      "Basic Home Maintenance",
      "Consumer Awareness",
      "Personal Safety",
      "Practical Everyday Skills"
    ]
  }
]
$taxonomy$::jsonb;
begin
    insert into public.categories (name, slug, description, parent_id)
    select item.value ->> 'name', item.value ->> 'slug', '', null
    from jsonb_array_elements(category_taxonomy) as item(value)
    on conflict (slug) do update
    set name = excluded.name,
        description = excluded.description,
        parent_id = null,
        updated_at = now();

    insert into public.categories (name, slug, description, parent_id)
    select child.name,
           parent.slug || '-' || trim(both '-' from regexp_replace(lower(child.name), '[^a-z0-9]+', '-', 'g')),
           '',
           parent.id
    from jsonb_array_elements(category_taxonomy) as item(value)
    cross join lateral jsonb_array_elements_text(item.value -> 'subcategories') as child(name)
    join public.categories parent on parent.slug = item.value ->> 'slug'
    on conflict (slug) do update
    set name = excluded.name,
        description = excluded.description,
        parent_id = excluded.parent_id,
        updated_at = now();

    with legacy_categories (legacy_name, legacy_slug, target_slug) as (
        values
            ('ai & machine learning', 'ai-machine-learning', 'information-technology-artificial-intelligence'),
            ('ai and machine learning', 'ai-and-machine-learning', 'information-technology-artificial-intelligence'),
            ('computer basics', 'computer-basics', 'information-technology-computer-fundamentals'),
            ('computer fundamentals', 'computer-fundamentals', 'information-technology-computer-fundamentals')
    )
    update public.course course
    set category_id = target.id
    from public.categories old_category
    join legacy_categories legacy
      on lower(old_category.name) = legacy.legacy_name
      or lower(old_category.slug) = legacy.legacy_slug
    join public.categories target on target.slug = legacy.target_slug
    where course.category_id = old_category.id;

    with legacy_categories (legacy_name, legacy_slug, target_slug) as (
        values
            ('ai & machine learning', 'ai-machine-learning', 'information-technology-artificial-intelligence'),
            ('ai and machine learning', 'ai-and-machine-learning', 'information-technology-artificial-intelligence'),
            ('computer basics', 'computer-basics', 'information-technology-computer-fundamentals'),
            ('computer fundamentals', 'computer-fundamentals', 'information-technology-computer-fundamentals')
    )
    delete from public.categories old_category
    using legacy_categories legacy, public.categories target
    where (lower(old_category.name) = legacy.legacy_name
       or lower(old_category.slug) = legacy.legacy_slug)
      and target.slug = legacy.target_slug
      and old_category.id <> target.id
      and not exists (
          select 1 from public.course course where course.category_id = old_category.id
      );
end
$$;
-- <<< END 20261225010000_course_category_hierarchy.sql
-- >>> BEGIN 20261225020000_single_techbridge_certificate.sql
alter table public.course
    drop constraint if exists course_certificate_template_valid;

alter table public.course
    alter column certificate_template set default 'techbridge-achievement';

update public.course
set certificate_template = 'techbridge-achievement';

alter table public.course
    add constraint course_certificate_template_valid
        check (certificate_template = 'techbridge-achievement');

create table if not exists public.lms_certificate_branding (
    id smallint primary key default 1 check (id = 1),
    company_slogan text not null default '',
    logo_url text,
    signature_url text,
    signatory_name text not null default '',
    signatory_title text not null default '',
    updated_at timestamptz not null default now()
);

insert into public.lms_certificate_branding (id)
values (1)
on conflict (id) do nothing;

alter table public.lms_certificate_branding enable row level security;
grant select on public.lms_certificate_branding to anon, authenticated;
grant insert, update on public.lms_certificate_branding to authenticated;

create policy "Certificate branding is publicly readable"
on public.lms_certificate_branding for select to anon, authenticated
using (true);

create policy "Admins can insert certificate branding"
on public.lms_certificate_branding for insert to authenticated
with check (
    exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid())
          and lower(profile.role) = 'admin'
    )
);

create policy "Admins can update certificate branding"
on public.lms_certificate_branding for update to authenticated
using (
    exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid())
          and lower(profile.role) = 'admin'
    )
)
with check (
    exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid())
          and lower(profile.role) = 'admin'
    )
);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
    'certificate-branding',
    'certificate-branding',
    true,
    5242880,
    array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update set
    public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create policy "Admins can upload certificate branding assets"
on storage.objects for insert to authenticated
with check (
    bucket_id in ('certificate-branding', 'Profile_Images')
    and exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid())
          and lower(profile.role) = 'admin'
    )
);
-- <<< END 20261225020000_single_techbridge_certificate.sql
-- >>> BEGIN 20261225030000_fix_techbridge_certificate_constraint.sql
alter table public.course
    drop constraint if exists course_certificate_template_valid;

alter table public.course
    alter column certificate_template set default 'techbridge-achievement';

update public.course
set certificate_template = 'techbridge-achievement';

alter table public.course
    add constraint course_certificate_template_valid
        check (certificate_template = 'techbridge-achievement');
-- <<< END 20261225030000_fix_techbridge_certificate_constraint.sql
-- >>> BEGIN 20261225040000_admin_quiz_assignment_xp.sql
alter table public.lms_xp_settings
    drop constraint if exists lms_xp_settings_action_check;

alter table public.lms_xp_settings
    add constraint lms_xp_settings_action_check check (
        action in (
            'lesson_completion',
            'course_completion',
            'discussion_post',
            'lesson_comment',
            'assignment_review',
            'quiz_completion'
        )
    );

insert into public.lms_xp_settings (action, points)
values ('quiz_completion', 0)
on conflict (action) do nothing;

create or replace function public.update_admin_lms_xp_settings(p_settings jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_expected_actions text[] := array[
        'lesson_completion',
        'course_completion',
        'discussion_post',
        'lesson_comment',
        'assignment_review',
        'quiz_completion'
    ];
    v_action text;
    v_value jsonb;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_caller_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    if p_settings is null
       or pg_catalog.jsonb_typeof(p_settings) is distinct from 'object' then
        raise exception 'All six supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    if (select count(*) from pg_catalog.jsonb_object_keys(p_settings)) <> 6
       or exists (
           select 1
           from pg_catalog.jsonb_object_keys(p_settings) supplied(action)
           where not (supplied.action = any(v_expected_actions))
       )
       or exists (
           select 1
           from pg_catalog.unnest(v_expected_actions) expected(action)
           where not (p_settings ? expected.action)
       ) then
        raise exception 'All six supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    for v_action, v_value in
        select supplied.action, supplied.value
        from pg_catalog.jsonb_each(p_settings) as supplied(action, value)
    loop
        if pg_catalog.jsonb_typeof(v_value) is distinct from 'number'
           or (v_value #>> '{}') !~ '^(0|[1-9][0-9]*)$'
           or (v_value #>> '{}')::numeric > 10000 then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
    end loop;

    insert into public.lms_xp_settings (action, points, updated_at, updated_by)
    select supplied.action, (supplied.value #>> '{}')::integer, pg_catalog.now(), v_caller_id
    from pg_catalog.jsonb_each(p_settings) as supplied(action, value)
    on conflict (action) do update
    set points = excluded.points,
        updated_at = excluded.updated_at,
        updated_by = excluded.updated_by;

    update public.lesson
    set xp_value = (p_settings ->> 'lesson_completion')::integer
    where xp_value is distinct from (p_settings ->> 'lesson_completion')::integer;

    update public.quizzes
    set xp_value = (p_settings ->> 'quiz_completion')::integer
    where xp_value is distinct from (p_settings ->> 'quiz_completion')::integer;

    select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
            'action', settings.action,
            'points', settings.points
        )
        order by settings.action
    )
    into v_results
    from public.lms_xp_settings settings;

    return pg_catalog.jsonb_build_object(
        'results', coalesce(v_results, '[]'::jsonb)
    );
end;
$$;
-- <<< END 20261225040000_admin_quiz_assignment_xp.sql
-- >>> BEGIN 20261227010000_course_approval_workflow.sql
create or replace function public.require_admin_course_approval()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    requesting_role text;
begin
    select lower(profile.role)
    into requesting_role
    from public.users as profile
    where profile.id = (select auth.uid());

    if new.status = 'Published'
       and (tg_op = 'INSERT' or old.status is distinct from 'Published')
       and coalesce((select auth.role()), '') <> 'service_role'
       and requesting_role is distinct from 'admin' then
        raise exception using
            errcode = '42501',
            message = 'Only an admin can publish a course. Tutors must submit it for approval.';
    end if;

    return new;
end;
$$;

drop trigger if exists require_admin_course_approval on public.course;
create trigger require_admin_course_approval
before insert or update of status on public.course
for each row
execute function public.require_admin_course_approval();
-- <<< END 20261227010000_course_approval_workflow.sql


-- >>> BEGIN 20261229000000_certificate_fees_word_lessons.sql
alter table public.course
    add column if not exists certificate_price integer not null default 0
        check (certificate_price >= 0);

alter table public.lms_course_payments
    add column if not exists purpose text not null default 'course'
        check (purpose in ('course', 'certificate'));

alter table public.lesson
    drop constraint if exists lesson_type_check;
alter table public.lesson
    add constraint lesson_type_check
    check (type in ('Video', 'Audio', 'Text', 'Pdf', 'PPT', 'Word'));

update storage.buckets
set allowed_mime_types = array_append(
    array_append(allowed_mime_types, 'application/msword'),
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
)
where id = 'media'
  and not ('application/msword' = any(allowed_mime_types))
  and not (
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
      = any(allowed_mime_types)
  );

drop function if exists public.create_lms_payment_order(uuid, text);

create or replace function public.create_lms_payment_order(
    p_course_id uuid,
    p_method text,
    p_purpose text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course public.course%rowtype;
    v_commission integer;
    v_amount integer;
    v_platform_amount integer;
    v_payment public.lms_course_payments%rowtype;
    v_existing public.enrollment%rowtype;
begin
    if v_user_id is null or not public.can_learn_lms_course(p_course_id) then
        raise exception 'Course purchase is not available to this account'
            using errcode = '42501';
    end if;
    if p_method is null or p_method not in ('mobile_money', 'card') then
        raise exception 'Payment method must be mobile_money or card'
            using errcode = '22023';
    end if;
    if p_purpose is null or p_purpose not in ('course', 'certificate') then
        raise exception 'Payment purpose must be course or certificate'
            using errcode = '22023';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_course_id::text)
    );

    select * into v_course
    from public.course
    where id = p_course_id and status = 'Published'
    for share;
    if not found then
        raise exception 'Published course not found' using errcode = 'P0002';
    end if;
    if v_course.instructor_id is null then
        raise exception 'Course tutor is not available for payouts'
            using errcode = '22023';
    end if;

    if p_purpose = 'course' then
        v_amount := v_course.price;
        if v_amount < 500 or v_amount > 10000000
           or coalesce(v_course.currency, 'UGX') <> 'UGX' then
            raise exception 'Course price is not supported by MakyPay'
                using errcode = '22023';
        end if;
        select * into v_existing
        from public.enrollment
        where user_id = v_user_id and course_id = p_course_id
        order by attempt_number desc
        limit 1
        for update;
        if found and (
            v_existing.completed_at is not null
            or v_existing.expires_at > pg_catalog.now()
        ) then
            raise exception 'An active or completed enrollment already exists'
                using errcode = '23505';
        end if;
    else
        v_amount := v_course.certificate_price;
        if not v_course.certificate
           or v_course.price > 0
           or v_amount < 500
           or v_amount > 10000000
           or coalesce(v_course.currency, 'UGX') <> 'UGX' then
            raise exception 'This course does not have a payable certificate'
                using errcode = '22023';
        end if;
        if not exists (
            select 1 from public.enrollment
            where user_id = v_user_id
              and course_id = p_course_id
              and completed_at is not null
        ) or not exists (
            select 1 from public.certificate
            where user_id = v_user_id and course_id = p_course_id
        ) then
            raise exception 'Course completion and certificate issuance are required'
                using errcode = '42501';
        end if;
        if exists (
            select 1 from public.lms_course_payments
            where user_id = v_user_id
              and course_id = p_course_id
              and purpose = 'certificate'
              and status = 'completed'
        ) then
            raise exception 'Certificate payment is already complete'
                using errcode = '23505';
        end if;
    end if;

    if p_method = 'card' and v_amount > 100000 then
        raise exception 'Card payments are limited to UGX 100,000 per payment'
            using errcode = '22023';
    end if;

    select commission_percent into v_commission
    from public.lms_payment_settings
    where id = true;
    v_platform_amount := pg_catalog.round(
        v_amount::numeric * v_commission / 100
    )::integer;

    if v_commission < 100 and not exists (
        select 1 from public.lms_tutor_payment_destinations destination
        where destination.user_id = v_course.instructor_id
    ) then
        raise exception 'Course tutor has not configured a MakyPay payout destination'
            using errcode = '22023';
    end if;

    insert into public.lms_course_payments (
        user_id, course_id, instructor_id, course_title, course_slug, method,
        amount, currency, commission_percent, platform_amount, instructor_amount,
        purpose
    )
    values (
        v_user_id, v_course.id, v_course.instructor_id, v_course.title, v_course.slug,
        p_method, v_amount, 'UGX', v_commission, v_platform_amount,
        v_amount - v_platform_amount, p_purpose
    )
    returning * into v_payment;

    return pg_catalog.to_jsonb(v_payment);
end;
$$;

revoke all on function public.create_lms_payment_order(uuid, text, text)
    from public, anon;
grant execute on function public.create_lms_payment_order(uuid, text, text)
    to authenticated;

create or replace function public.complete_lms_lesson(p_lesson_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course_id uuid;
    v_enrollment_id uuid;
    v_xp integer;
    v_progress public.lesson_progress%rowtype;
    v_was_complete boolean;
begin
    if v_user_id is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;

    select m.course_id, l.xp_value into v_course_id, v_xp
    from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = p_lesson_id;
    if v_course_id is null then
        raise exception 'Lesson not found' using errcode = 'P0002';
    end if;
    if not public.can_learn_lms_course(v_course_id) then
        raise exception 'Only students and tutors learning another tutor''s published course may complete lessons'
            using errcode = '42501';
    end if;

    select e.id into v_enrollment_id
    from public.enrollment e
    where e.user_id = v_user_id
      and e.course_id = v_course_id
      and e.completed_at is null
      and e.expires_at > pg_catalog.now()
    order by e.attempt_number desc
    limit 1
    for update;
    if v_enrollment_id is null then
        raise exception 'An active enrollment is required' using errcode = '42501';
    end if;

    if exists (
        select 1
        from public.quizzes quiz
        where quiz.lesson_id = p_lesson_id
          and not exists (
              select 1
              from public.quiz_table attempt
              where attempt.quiz_id = quiz.id
                and attempt.user_id = v_user_id
                and attempt.is_passed
          )
    ) then
        raise exception 'Pass each lesson quiz before continuing' using errcode = '42501';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_lesson_id::text)
    );
    select * into v_progress
    from public.lesson_progress p
    where p.user_id = v_user_id and p.lesson_id = p_lesson_id
    for update;
    v_was_complete := found and v_progress.completed_at is not null;

    if not found then
        insert into public.lesson_progress (user_id, lesson_id, completed_at)
        values (v_user_id, p_lesson_id, pg_catalog.now())
        returning * into v_progress;
    elsif not v_was_complete then
        update public.lesson_progress
        set completed_at = pg_catalog.now()
        where id = v_progress.id
        returning * into v_progress;
    end if;

    if not v_was_complete and v_xp > 0 then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (v_user_id, 'lesson', p_lesson_id, v_xp)
        on conflict do nothing;
    end if;

    if not exists (
        select 1
        from public.lesson l
        join public.module m on m.id = l.module_id
        left join public.lesson_progress p
          on p.lesson_id = l.id
         and p.user_id = v_user_id
         and p.completed_at is not null
        where m.course_id = v_course_id and p.id is null
    ) and not exists (
        select 1
        from public.quizzes quiz
        join public.lesson lesson on lesson.id = quiz.lesson_id
        join public.module module on module.id = lesson.module_id
        where module.course_id = v_course_id
          and not exists (
              select 1 from public.quiz_table attempt
              where attempt.quiz_id = quiz.id
                and attempt.user_id = v_user_id
                and attempt.is_passed
          )
    ) and not exists (
        select 1
        from public.assignment assignment
        join public.module module on module.id = assignment.module_id
        where module.course_id = v_course_id
          and not exists (
              select 1
              from public.assignment_upload submission
              where submission.assignment_id = assignment.id
                and submission.user_id = v_user_id
                and submission.score is not null
                and assignment.total_score > 0
                and submission.score * 100
                    >= assignment.total_score * assignment.pass_mark
          )
    ) then
        update public.enrollment
        set completed_at = coalesce(completed_at, pg_catalog.now()::text)
        where id = v_enrollment_id;
    end if;
    return pg_catalog.to_jsonb(v_progress);
end;
$$;

create or replace function public.is_lms_course_complete(
    p_user_id uuid,
    p_course_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
    if not public.is_lms_staff(p_course_id) then
        raise exception 'Course staff access is required' using errcode = '42501';
    end if;
    return exists (
        select 1
        from public.enrollment e
        where e.user_id = p_user_id and e.course_id = p_course_id
    )
    and exists (
        select 1 from public.lesson lesson
        join public.module module on module.id = lesson.module_id
        where module.course_id = p_course_id
    )
    and not exists (
        select 1
        from public.lesson lesson
        join public.module module on module.id = lesson.module_id
        left join public.lesson_progress progress
          on progress.lesson_id = lesson.id
         and progress.user_id = p_user_id
         and progress.completed_at is not null
        where module.course_id = p_course_id and progress.id is null
    )
    and not exists (
        select 1
        from public.quizzes quiz
        join public.lesson lesson on lesson.id = quiz.lesson_id
        join public.module module on module.id = lesson.module_id
        where module.course_id = p_course_id
          and not exists (
              select 1 from public.quiz_table attempt
              where attempt.quiz_id = quiz.id
                and attempt.user_id = p_user_id
                and attempt.is_passed
          )
    )
    and not exists (
        select 1
        from public.assignment assignment
        join public.module module on module.id = assignment.module_id
        where module.course_id = p_course_id
          and not exists (
              select 1
              from public.assignment_upload submission
              where submission.assignment_id = assignment.id
                and submission.user_id = p_user_id
                and submission.score is not null
                and assignment.total_score > 0
                and submission.score * 100
                    >= assignment.total_score * assignment.pass_mark
          )
    );
end;
$$;

revoke all on function public.complete_lms_lesson(uuid)
    from public, anon, authenticated;
grant execute on function public.complete_lms_lesson(uuid)
    to authenticated;
revoke all on function public.is_lms_course_complete(uuid, uuid)
    from public, anon, authenticated;
grant execute on function public.is_lms_course_complete(uuid, uuid)
    to authenticated;

-- <<< END 20261229000000_certificate_fees_word_lessons.sql

-- >>> BEGIN 20261229010000_course_language_tutor_profiles.sql
alter table public.course
    add column if not exists language text;

update public.course
set language = 'English'
where language is null or pg_catalog.btrim(language) = '';

alter table public.course
    alter column language set default 'English',
    alter column language set not null;

alter table public.users
    add column if not exists area_of_expertise text not null default '',
    add column if not exists academic_credentials text not null default '',
    add column if not exists cv_url text;

update public.users profile
set first_name = coalesce(
        nullif(pg_catalog.btrim(auth_user.raw_user_meta_data ->> 'first_name'), ''),
        profile.first_name
    ),
    second_name = coalesce(
        nullif(pg_catalog.btrim(auth_user.raw_user_meta_data ->> 'second_name'), ''),
        profile.second_name
    ),
    bio = coalesce(
        nullif(pg_catalog.btrim(auth_user.raw_user_meta_data ->> 'bio'), ''),
        profile.bio
    ),
    area_of_expertise = coalesce(
        nullif(pg_catalog.btrim(auth_user.raw_user_meta_data ->> 'area_of_expertise'), ''),
        profile.area_of_expertise
    ),
    academic_credentials = coalesce(
        nullif(pg_catalog.btrim(auth_user.raw_user_meta_data ->> 'academic_credentials'), ''),
        profile.academic_credentials
    )
from auth.users auth_user
where auth_user.id = profile.id
  and pg_catalog.lower(profile.role) = 'tutor';

create or replace function public.update_own_tutor_profile(p_profile jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_profile public.users%rowtype;
    v_key text;
    v_value text;
begin
    if v_user_id is null or not exists (
        select 1
        from public.users profile
        where profile.id = v_user_id
          and pg_catalog.lower(profile.role) = 'tutor'
    ) then
        raise exception 'Tutor role required' using errcode = '42501';
    end if;
    if p_profile is null
       or pg_catalog.jsonb_typeof(p_profile) is distinct from 'object' then
        raise exception 'Tutor profile must be a JSON object'
            using errcode = '22023';
    end if;
    if not (p_profile ?| array[
           'first_name', 'second_name', 'bio', 'area_of_expertise',
           'academic_credentials', 'cv_url'
       ])
       or exists (
           select 1
           from pg_catalog.jsonb_object_keys(p_profile) supplied(key)
           where supplied.key not in (
               'first_name', 'second_name', 'bio', 'area_of_expertise',
               'academic_credentials', 'cv_url'
           )
       ) then
        raise exception 'Unsupported tutor profile fields' using errcode = '22023';
    end if;

    for v_key, v_value in
        select supplied.key, supplied.value #>> '{}'
        from pg_catalog.jsonb_each(p_profile) supplied(key, value)
    loop
        if pg_catalog.jsonb_typeof(p_profile -> v_key) is distinct from 'string' then
            raise exception 'Tutor profile fields must be strings'
                using errcode = '22023';
        end if;
        if pg_catalog.length(v_value) > (case v_key
            when 'first_name' then 100
            when 'second_name' then 100
            when 'bio' then 5000
            when 'area_of_expertise' then 2000
            when 'academic_credentials' then 4000
            when 'cv_url' then 2048
        end) then
            raise exception 'Tutor profile field exceeds its maximum length'
                using errcode = '22023';
        end if;
        if v_key = 'cv_url' and v_value <> ''
           and v_value !~ '^https://[^[:space:]]+$' then
            raise exception 'CV URL must use HTTPS' using errcode = '22023';
        end if;
    end loop;

    update public.users profile
    set first_name = case when p_profile ? 'first_name'
            then pg_catalog.btrim(p_profile ->> 'first_name') else profile.first_name end,
        second_name = case when p_profile ? 'second_name'
            then pg_catalog.btrim(p_profile ->> 'second_name') else profile.second_name end,
        bio = case when p_profile ? 'bio'
            then pg_catalog.btrim(p_profile ->> 'bio') else profile.bio end,
        area_of_expertise = case when p_profile ? 'area_of_expertise'
            then pg_catalog.btrim(p_profile ->> 'area_of_expertise')
            else profile.area_of_expertise end,
        academic_credentials = case when p_profile ? 'academic_credentials'
            then pg_catalog.btrim(p_profile ->> 'academic_credentials')
            else profile.academic_credentials end,
        cv_url = case when p_profile ? 'cv_url'
            then nullif(pg_catalog.btrim(p_profile ->> 'cv_url'), '')
            else profile.cv_url end,
        updated_at = pg_catalog.now()
    where profile.id = v_user_id
    returning * into v_profile;

    return pg_catalog.jsonb_build_object(
        'id', v_profile.id,
        'first_name', v_profile.first_name,
        'second_name', v_profile.second_name,
        'bio', v_profile.bio,
        'area_of_expertise', v_profile.area_of_expertise,
        'academic_credentials', v_profile.academic_credentials,
        'cv_url', v_profile.cv_url
    );
end;
$$;

revoke all on function public.update_own_tutor_profile(jsonb)
    from public, anon, authenticated;
grant execute on function public.update_own_tutor_profile(jsonb)
    to authenticated;

create or replace function public.get_current_lms_profile()
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
    select pg_catalog.jsonb_build_object(
        'id', profile.id,
        'first_name', profile.first_name,
        'second_name', profile.second_name,
        'email', profile.email,
        'phone', profile.phone,
        'country', profile.country,
        'socials', profile.socials,
        'role', profile.role,
        'avatar', profile.avatar,
        'bio', profile.bio,
        'area_of_expertise', profile.area_of_expertise,
        'academic_credentials', profile.academic_credentials,
        'cv_url', profile.cv_url,
        'admin_signup_status', profile.admin_signup_status
    )
    from public.users profile
    where profile.id = (select auth.uid());
$$;

revoke all on function public.get_current_lms_profile()
    from public, anon, authenticated;
grant execute on function public.get_current_lms_profile()
    to authenticated;

drop function if exists public.get_public_course_instructor(uuid);
create function public.get_public_course_instructor(p_course_id uuid)
returns table (
    id uuid,
    first_name text,
    second_name text,
    full_name text,
    avatar varchar,
    country text,
    socials jsonb,
    bio text,
    area_of_expertise text,
    academic_credentials text
)
language sql
stable
security definer
set search_path = ''
as $$
    select
        profile.id,
        profile.first_name,
        profile.second_name,
        nullif(pg_catalog.btrim(
            pg_catalog.concat_ws(' ', profile.first_name, profile.second_name)
        ), ''),
        profile.avatar,
        profile.country,
        profile.socials,
        profile.bio,
        profile.area_of_expertise,
        profile.academic_credentials
    from public.course course
    join public.users profile on profile.id = course.instructor_id
    where course.id = p_course_id
      and course.status = 'Published';
$$;

revoke all on function public.get_public_course_instructor(uuid)
    from public, anon, authenticated;
grant execute on function public.get_public_course_instructor(uuid)
    to anon, authenticated;

create function public.get_public_course_instructor_profiles(p_course_ids uuid[])
returns table (
    course_id uuid,
    id uuid,
    first_name text,
    second_name text,
    full_name text
)
language sql
stable
security definer
set search_path = ''
as $$
    select
        course.id,
        profile.id,
        profile.first_name,
        profile.second_name,
        nullif(pg_catalog.btrim(
            pg_catalog.concat_ws(' ', profile.first_name, profile.second_name)
        ), '')
    from public.course course
    join public.users profile on profile.id = course.instructor_id
    where course.id = any(p_course_ids)
      and course.status = 'Published';
$$;

revoke all on function public.get_public_course_instructor_profiles(uuid[])
    from public, anon, authenticated;
grant execute on function public.get_public_course_instructor_profiles(uuid[])
    to anon, authenticated;

insert into storage.buckets (
    id, name, public, file_size_limit, allowed_mime_types
)
values (
    'Tutor_CVs',
    'Tutor_CVs',
    false,
    10485760,
    array['application/pdf']
)
on conflict (id) do nothing;

drop policy if exists "Tutors upload own CVs" on storage.objects;
create policy "Tutors upload own CVs"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'Tutor_CVs'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and exists (
        select 1
        from public.users profile
        where profile.id = (select auth.uid())
          and pg_catalog.lower(profile.role) = 'tutor'
    )
);

drop policy if exists "Tutors delete own CVs" on storage.objects;
create policy "Tutors delete own CVs"
on storage.objects for delete to authenticated
using (
    bucket_id = 'Tutor_CVs'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and exists (
        select 1
        from public.users profile
        where profile.id = (select auth.uid())
          and pg_catalog.lower(profile.role) = 'tutor'
    )
);
-- <<< END 20261229010000_course_language_tutor_profiles.sql

-- >>> BEGIN 20261229020000_tutor_cv_privacy_remediation.sql
insert into storage.buckets (
    id, name, public, file_size_limit, allowed_mime_types
)
values (
    'Tutor_CVs',
    'Tutor_CVs',
    false,
    10485760,
    array['application/pdf']
)
on conflict (id) do nothing;

drop policy if exists "Tutors read own CVs" on storage.objects;
create policy "Tutors read own CVs"
on storage.objects for select to authenticated
using (
    bucket_id = 'Tutor_CVs'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and exists (
        select 1
        from public.users profile
        where profile.id = (select auth.uid())
          and pg_catalog.lower(profile.role) = 'tutor'
    )
);

drop policy if exists "Admins read tutor CVs" on storage.objects;
create policy "Admins read tutor CVs"
on storage.objects for select to authenticated
using (
    bucket_id = 'Tutor_CVs'
    and exists (
        select 1
        from public.users profile
        where profile.id = (select auth.uid())
          and pg_catalog.lower(profile.role) = 'admin'
    )
);

create or replace function public.set_own_tutor_cv(p_cv_reference text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_reference text := pg_catalog.nullif(pg_catalog.btrim(coalesce(p_cv_reference, '')), '');
    v_profile public.users%rowtype;
begin
    if v_user_id is null or not exists (
        select 1
        from public.users profile
        where profile.id = v_user_id
          and pg_catalog.lower(profile.role) = 'tutor'
    ) then
        raise exception 'Tutor role required' using errcode = '42501';
    end if;
    if v_reference is not null then
        if pg_catalog.length(v_reference) > 2048 then
            raise exception 'CV reference exceeds its maximum length' using errcode = '22023';
        end if;
        if v_reference like 'https://%' then
            if v_reference !~ '^https://[^[:space:]?#]+[^[:space:]?#]*$' then
                raise exception 'Invalid external CV URL' using errcode = '22023';
            end if;
        elsif v_reference !~ ('^' || v_user_id::text || '/[0-9a-f]{32}\.pdf$') then
            raise exception 'Invalid tutor CV storage path' using errcode = '22023';
        end if;
    end if;
    update public.users profile
    set cv_url = v_reference,
        updated_at = pg_catalog.now()
    where profile.id = v_user_id
    returning * into v_profile;
    return pg_catalog.jsonb_build_object(
        'id', v_profile.id,
        'cv_url', v_profile.cv_url
    );
end;
$$;

revoke all on function public.set_own_tutor_cv(text)
    from public, anon, authenticated;
grant execute on function public.set_own_tutor_cv(text)
    to authenticated;
-- <<< END 20261229020000_tutor_cv_privacy_remediation.sql

-- >>> BEGIN 20261229030000_unique_course_student_counts.sql
-- Count each student once per course across repeated enrollment attempts.

create or replace function public.get_course_language_options()
returns table (language text)
language sql
immutable
security invoker
set search_path = ''
as $$
    select option.language
    from (values
        ('English', 1),
        ('French', 2),
        ('Kiswahili', 3),
        ('Luganda', 4),
        ('Arabic', 5),
        ('Spanish', 6),
        ('Portuguese', 7)
    ) as option(language, position)
    order by option.position;
$$;

revoke all on function public.get_course_language_options()
    from public, anon, authenticated;
grant execute on function public.get_course_language_options()
    to anon, authenticated;

create or replace function public.get_tutor_lms_analytics()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_role text;
    v_result jsonb;
begin
    select pg_catalog.lower(profile.role)
    into v_role
    from public.users profile
    where profile.id = v_user_id;

    if v_user_id is null or v_role not in ('tutor', 'admin') then
        raise exception 'Tutor or Admin role required' using errcode = '42501';
    end if;

    with managed_courses as (
        select course.id, course.title, course.slug, course.instructor_id,
               course.status, course.created_at
        from public.course course
        where v_role = 'admin' or course.instructor_id = v_user_id
    ),
    ranked_enrollments as (
        select enrollment.user_id, enrollment.course_id,
               pg_catalog.row_number() over (
                   partition by enrollment.user_id, enrollment.course_id
                   order by enrollment.attempt_number desc, enrollment.created_at desc
               ) attempt_rank
        from public.enrollment enrollment
        join managed_courses course on course.id = enrollment.course_id
    ),
    latest_enrollments as (
        select user_id, course_id
        from ranked_enrollments
        where attempt_rank = 1
    ),
    course_lesson_counts as (
        select course.id course_id,
               pg_catalog.count(lesson.id)::integer lesson_count
        from managed_courses course
        left join public.module module on module.course_id = course.id
        left join public.lesson lesson on lesson.module_id = module.id
        group by course.id
    ),
    learner_progress as (
        select enrollment.course_id, enrollment.user_id,
               lesson_counts.lesson_count,
               pg_catalog.count(lesson.id) filter (
                   where lesson_progress.completed_at is not null
               )::integer completed_lessons
        from latest_enrollments enrollment
        join course_lesson_counts lesson_counts
          on lesson_counts.course_id = enrollment.course_id
        left join public.module module on module.course_id = enrollment.course_id
        left join public.lesson lesson on lesson.module_id = module.id
        left join public.lesson_progress lesson_progress
          on lesson_progress.lesson_id = lesson.id
         and lesson_progress.user_id = enrollment.user_id
        group by enrollment.course_id, enrollment.user_id, lesson_counts.lesson_count
    ),
    metrics as (
        select course.id, course.title, course.slug, course.instructor_id,
               course.status, course.created_at,
               pg_catalog.count(learner_progress.user_id)::integer students_enrolled,
               pg_catalog.count(learner_progress.user_id) filter (
                   where learner_progress.lesson_count > 0
                     and learner_progress.completed_lessons = learner_progress.lesson_count
               )::integer students_completed,
               coalesce(pg_catalog.avg(
                   case
                       when learner_progress.lesson_count = 0 then 0
                       else learner_progress.completed_lessons * 100.0
                            / learner_progress.lesson_count
                   end
               ), 0) average_progress_percent
        from managed_courses course
        left join learner_progress on learner_progress.course_id = course.id
        group by course.id, course.title, course.slug, course.instructor_id,
                 course.status, course.created_at
    )
    select pg_catalog.jsonb_build_object(
        'courses_managed',
        (select pg_catalog.count(*) from managed_courses),
        'students_enrolled',
        (select pg_catalog.count(distinct user_id) from latest_enrollments),
        'course_metrics',
        coalesce(
            pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'course', pg_catalog.jsonb_build_object(
                        'id', id, 'title', title, 'slug', slug,
                        'instructor_id', instructor_id, 'status', status
                    ),
                    'students_enrolled', students_enrolled,
                    'students_completed', students_completed,
                    'average_progress_percent',
                    pg_catalog.round(average_progress_percent::numeric, 2)
                )
                order by created_at desc
            ),
            '[]'::jsonb
        )
    )
    into v_result
    from metrics;
    return v_result;
end;
$$;

revoke all on function public.get_tutor_lms_analytics()
    from public, anon, authenticated;
grant execute on function public.get_tutor_lms_analytics()
    to authenticated;

create or replace function public.get_tutor_student_enrollments()
returns table (
    id uuid,
    user_id uuid,
    course_id uuid,
    created_at timestamptz,
    avatar varchar,
    first_name text,
    second_name text,
    email text,
    course_title text,
    progress integer
)
language sql
stable
security definer
set search_path = ''
as $$
    select
        enrollment.id,
        enrollment.user_id,
        enrollment.course_id,
        enrollment.created_at,
        student.avatar,
        student.first_name,
        student.second_name,
        student.email,
        course.title,
        coalesce(progress.percent_complete, 0)::integer
    from (
        select distinct on (e.user_id, e.course_id) e.*
        from public.enrollment e
        order by e.user_id, e.course_id, e.attempt_number desc, e.created_at desc
    ) enrollment
    join public.course course on course.id = enrollment.course_id
    join public.users student on student.id = enrollment.user_id
    cross join public.users caller
    left join lateral (
        select case
            when pg_catalog.count(lesson.id) = 0 then 0
            else pg_catalog.floor(
                pg_catalog.count(lesson.id) filter (
                    where lesson_progress.completed_at is not null
                ) * 100.0 / pg_catalog.count(lesson.id)
            )
        end percent_complete
        from public.module module
        join public.lesson lesson on lesson.module_id = module.id
        left join public.lesson_progress lesson_progress
          on lesson_progress.lesson_id = lesson.id
         and lesson_progress.user_id = enrollment.user_id
        where module.course_id = enrollment.course_id
    ) progress on true
    where caller.id = (select auth.uid())
      and (
          pg_catalog.lower(caller.role) = 'admin'
          or (
              pg_catalog.lower(caller.role) = 'tutor'
              and course.instructor_id = (select auth.uid())
          )
      )
    order by enrollment.created_at desc;
$$;

revoke all on function public.get_tutor_student_enrollments()
    from public, anon, authenticated;
grant execute on function public.get_tutor_student_enrollments()
    to authenticated;

create or replace function public.get_admin_lms_tutor_report(
    p_limit integer default 100,
    p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_total bigint;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1 from public.users u
        where u.id = v_caller_id and pg_catalog.lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 500
       or p_offset is null or p_offset < 0 or p_offset > 100000 then
        raise exception 'Invalid report pagination' using errcode = '22023';
    end if;

    select pg_catalog.count(*) into v_total
    from public.users u
    where pg_catalog.lower(u.role) = 'tutor';

    with tutor_courses as (
        select c.id, c.instructor_id, c.status
        from public.course c
        where c.instructor_id is not null
    ),
    course_stats as (
        select tc.instructor_id,
               pg_catalog.count(*)::integer courses_total,
               pg_catalog.count(*) filter (
                   where tc.status = 'Published'
               )::integer published_courses
        from tutor_courses tc
        group by tc.instructor_id
    ),
    latest_enrollments as (
        select ranked.instructor_id, ranked.id, ranked.user_id,
               ranked.course_id, ranked.completed_at,
               pg_catalog.row_number() over (
                   partition by ranked.instructor_id, ranked.user_id, ranked.course_id
                   order by ranked.attempt_number desc, ranked.created_at desc
               ) attempt_rank
        from (
            select tc.instructor_id, e.*
            from tutor_courses tc
            join public.enrollment e on e.course_id = tc.id
        ) ranked
    ),
    enrollment_progress as (
        select e.instructor_id, e.id enrollment_id, e.user_id, e.completed_at,
               pg_catalog.count(l.id)::integer lessons_total,
               pg_catalog.count(l.id) filter (
                   where lp.completed_at is not null
               )::integer lessons_completed
        from latest_enrollments e
        left join public.module m on m.course_id = e.course_id
        left join public.lesson l on l.module_id = m.id
        left join public.lesson_progress lp
          on lp.lesson_id = l.id and lp.user_id = e.user_id
        where e.attempt_rank = 1
        group by e.instructor_id, e.id, e.user_id, e.completed_at
    ),
    enrollment_stats as (
        select ep.instructor_id,
               pg_catalog.count(*)::integer enrollments_total,
               pg_catalog.count(distinct ep.user_id)::integer students_enrolled,
               pg_catalog.count(*) filter (
                   where ep.completed_at is not null
               )::integer enrollments_completed,
               coalesce(pg_catalog.round(pg_catalog.avg(
                   case when ep.lessons_total > 0 then
                       100.0 * ep.lessons_completed / ep.lessons_total
                   else 0 end
               )::numeric, 2), 0) average_progress_percent
        from enrollment_progress ep
        group by ep.instructor_id
    ),
    pending_stats as (
        select tc.instructor_id, pg_catalog.count(*)::integer pending_submissions
        from tutor_courses tc
        join public.module m on m.course_id = tc.id
        join public.assignment_upload submission on submission.module_id = m.id
        where submission.score is null
        group by tc.instructor_id
    ),
    page as (
        select u.id, u.first_name, u.second_name, u.email, u.created_at,
               coalesce(cs.courses_total, 0) courses_total,
               coalesce(cs.published_courses, 0) published_courses,
               coalesce(es.enrollments_total, 0) enrollments_total,
               coalesce(es.students_enrolled, 0) students_enrolled,
               coalesce(es.enrollments_completed, 0) enrollments_completed,
               coalesce(es.average_progress_percent, 0) average_progress_percent,
               coalesce(ps.pending_submissions, 0) pending_submissions
        from public.users u
        left join course_stats cs on cs.instructor_id = u.id
        left join enrollment_stats es on es.instructor_id = u.id
        left join pending_stats ps on ps.instructor_id = u.id
        where pg_catalog.lower(u.role) = 'tutor'
        order by coalesce(cs.courses_total, 0) desc, u.created_at desc, u.id
        limit p_limit offset p_offset
    )
    select coalesce(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'user_id', page.id,
                'first_name', page.first_name,
                'second_name', page.second_name,
                'email', page.email,
                'created_at', page.created_at,
                'courses_total', page.courses_total,
                'published_courses', page.published_courses,
                'enrollments_total', page.enrollments_total,
                'students_enrolled', page.students_enrolled,
                'enrollments_completed', page.enrollments_completed,
                'average_progress_percent', page.average_progress_percent,
                'pending_submissions', page.pending_submissions
            )
            order by page.courses_total desc, page.created_at desc, page.id
        ),
        '[]'::jsonb
    )
    into v_results
    from page;

    return pg_catalog.jsonb_build_object(
        'total', v_total,
        'limit', p_limit,
        'offset', p_offset,
        'results', v_results
    );
end;
$$;

revoke all on function public.get_admin_lms_tutor_report(integer, integer)
    from public, anon, authenticated;
grant execute on function public.get_admin_lms_tutor_report(integer, integer)
    to authenticated;
-- <<< END 20261229030000_unique_course_student_counts.sql

-- >>> BEGIN 20261229040000_course_review_lifecycle.sql
create table if not exists public.course_reviews (
    id uuid primary key default gen_random_uuid(),
    course_id uuid not null references public.course (id) on delete cascade,
    reviewer_id uuid references public.users (id) on delete set null,
    action text not null check (action in ('submitted', 'approved', 'changes_requested')),
    rubric jsonb not null default '{}'::jsonb,
    feedback text,
    created_at timestamptz not null default now()
);

create index if not exists course_reviews_course_created_at_idx
    on public.course_reviews (course_id, created_at desc, id desc);

alter table public.course_reviews enable row level security;

drop policy if exists "Course owners and admins can read review history"
    on public.course_reviews;
create policy "Course owners and admins can read review history"
on public.course_reviews for select to authenticated
using (
    exists (
        select 1
        from public.course c
        where c.id = course_reviews.course_id
          and (
              c.instructor_id = (select auth.uid())
              or exists (
                  select 1
                  from public.users profile
                  where profile.id = (select auth.uid())
                    and lower(profile.role) = 'admin'
              )
          )
    )
);

revoke all on public.course_reviews from anon, authenticated;
grant select on public.course_reviews to authenticated;

create or replace function public.record_course_review(
    p_course_id uuid,
    p_action text,
    p_rubric jsonb default '{}'::jsonb,
    p_feedback text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_role text;
    v_course public.course%rowtype;
    v_review public.course_reviews%rowtype;
    v_feedback text := pg_catalog.btrim(coalesce(p_feedback, ''));
begin
    if v_user_id is null then
        raise exception using errcode = '42501', message = 'Authentication required.';
    end if;

    select pg_catalog.lower(profile.role)
    into v_role
    from public.users profile
    where profile.id = v_user_id;

    select *
    into v_course
    from public.course c
    where c.id = p_course_id
    for update;

    if not found then
        raise exception using errcode = 'P0002', message = 'Course not found.';
    end if;

    if p_action = 'submit' then
        if v_role is distinct from 'tutor'
           or v_course.instructor_id is distinct from v_user_id then
            raise exception using errcode = '42501', message = 'Only the course tutor can submit it for review.';
        end if;
        if v_course.status not in ('Draft', 'Cancelled', 'Published') then
            raise exception using errcode = '22023', message = 'This course cannot be submitted for review in its current state.';
        end if;

        update public.course
        set status = 'Pending Approval',
            updated_at = pg_catalog.now()
        where id = p_course_id
        returning * into v_course;

        insert into public.course_reviews (course_id, reviewer_id, action)
        values (p_course_id, v_user_id, 'submitted')
        returning * into v_review;
    elsif p_action in ('approve', 'request_changes') then
        if v_role is distinct from 'admin' then
            raise exception using errcode = '42501', message = 'Only an admin can review a course.';
        end if;
        if v_course.status <> 'Pending Approval' then
            raise exception using errcode = '22023', message = 'The course is not awaiting review.';
        end if;
        if pg_catalog.length(v_feedback) > 3000 then
            raise exception using errcode = '22023', message = 'Review feedback must be 3000 characters or fewer.';
        end if;

        if p_action = 'approve' then
            if pg_catalog.jsonb_typeof(p_rubric) is distinct from 'object'
               or p_rubric ->> 'learning_outcomes' is distinct from 'true'
               or p_rubric ->> 'curriculum_quality' is distinct from 'true'
               or p_rubric ->> 'assessment_alignment' is distinct from 'true'
               or p_rubric ->> 'accessibility' is distinct from 'true'
               or p_rubric ->> 'pricing_and_metadata' is distinct from 'true' then
                raise exception using errcode = '22023', message = 'Complete every rubric item before approving.';
            end if;
        elsif v_feedback = '' then
            raise exception using errcode = '22023', message = 'Feedback is required when requesting changes.';
        end if;

        insert into public.course_reviews (
            course_id, reviewer_id, action, rubric, feedback
        )
        values (
            p_course_id,
            v_user_id,
            case when p_action = 'approve' then 'approved' else 'changes_requested' end,
            case when p_action = 'approve' then p_rubric else '{}'::jsonb end,
            nullif(v_feedback, '')
        )
        returning * into v_review;

        update public.course
        set status = case when p_action = 'approve' then 'Published' else 'Draft' end,
            updated_at = pg_catalog.now()
        where id = p_course_id
        returning * into v_course;
    else
        raise exception using errcode = '22023', message = 'Unsupported course review action.';
    end if;

    return pg_catalog.jsonb_build_object(
        'course', pg_catalog.to_jsonb(v_course),
        'review', pg_catalog.to_jsonb(v_review)
    );
end;
$$;

revoke all on function public.record_course_review(uuid, text, jsonb, text)
    from public, anon, authenticated;
grant execute on function public.record_course_review(uuid, text, jsonb, text)
    to authenticated;

create or replace function public.require_admin_course_approval()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    requesting_role text;
begin
    select pg_catalog.lower(profile.role)
    into requesting_role
    from public.users as profile
    where profile.id = (select auth.uid());

    if new.status = 'Published'
       and (tg_op = 'INSERT' or old.status is distinct from 'Published')
       and coalesce((select auth.role()), '') <> 'service_role'
       and requesting_role is distinct from 'admin' then
        raise exception using
            errcode = '42501',
            message = 'Only an admin can publish a course. Tutors must submit it for approval.';
    end if;

    if tg_op = 'UPDATE'
       and old.status = 'Pending Approval'
       and new.status = 'Published'
       and requesting_role = 'admin'
       and not exists (
           select 1
           from public.course_reviews r
           where r.course_id = new.id
             and r.action = 'approved'
             and r.id = (
                 select latest.id
                 from public.course_reviews latest
                 where latest.course_id = new.id
                 order by latest.created_at desc, latest.id desc
                 limit 1
             )
       ) then
        raise exception using
            errcode = '42501',
            message = 'Record an approval decision before publishing this course.';
    end if;

    return new;
end;
$$;
-- <<< END 20261229040000_course_review_lifecycle.sql

-- >>> BEGIN 20261229050000_safe_course_deletion.sql
create or replace function public.delete_lms_course(p_course_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_role text;
    v_course public.course%rowtype;
begin
    if v_user_id is null then
        raise exception using
            errcode = '42501',
            message = 'Authentication required.';
    end if;

    select pg_catalog.lower(profile.role)
    into v_role
    from public.users profile
    where profile.id = v_user_id;

    if v_role is null or v_role not in ('tutor', 'admin') then
        raise exception using
            errcode = '42501',
            message = 'Tutor or Admin role required.';
    end if;

    select *
    into v_course
    from public.course course
    where course.id = p_course_id
    for update;

    if not found then
        raise exception using
            errcode = 'P0002',
            message = 'Course not found.';
    end if;

    if v_role = 'tutor'
       and v_course.instructor_id is distinct from v_user_id then
        raise exception using
            errcode = '42501',
            message = 'Only the assigned tutor can delete this course.';
    end if;

    if exists (
        select 1
        from public.enrollment enrollment
        where enrollment.course_id = p_course_id
    ) or exists (
        select 1
        from public.lms_course_payments payment
        where payment.course_id = p_course_id
    ) or exists (
        select 1
        from public.certificate certificate
        where certificate.course_id = p_course_id
    ) or exists (
        select 1
        from public.course_reviews review
        where review.course_id = p_course_id
    ) then
        raise exception using
            errcode = 'P0001',
            message = 'Courses with enrollment, payment, certificate, or review history cannot be deleted.';
    end if;

    delete from public.course
    where id = p_course_id;

    return pg_catalog.jsonb_build_object(
        'deleted', true,
        'course_id', p_course_id
    );
end;
$$;

revoke all on function public.delete_lms_course(uuid)
    from public, anon, authenticated;
grant execute on function public.delete_lms_course(uuid)
    to authenticated;
-- <<< END 20261229050000_safe_course_deletion.sql

-- >>> BEGIN 20261229060000_client_error_reports.sql
create table public.client_error_reports (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.users (id) on delete cascade,
    application text not null
        check (application in ('student', 'tutor', 'admin')),
    message text not null
        check (length(message) between 1 and 2000),
    stack text
        check (stack is null or length(stack) <= 6000),
    pathname text not null
        check (length(pathname) between 1 and 300 and left(pathname, 1) = '/'),
    status text not null default 'new'
        check (status in ('new', 'triaged', 'resolved')),
    created_at timestamptz not null default now()
);

create index client_error_reports_created_at_idx
    on public.client_error_reports (created_at desc);
create index client_error_reports_status_created_at_idx
    on public.client_error_reports (status, created_at desc);

alter table public.client_error_reports enable row level security;
revoke all on public.client_error_reports from public, anon, authenticated;
grant insert, select on public.client_error_reports to authenticated;

create policy client_error_reports_insert_own
    on public.client_error_reports
    for insert
    to authenticated
    with check (user_id = (select auth.uid()));

create policy client_error_reports_read_own_or_admin
    on public.client_error_reports
    for select
    to authenticated
    using (
        user_id = (select auth.uid())
        or exists (
            select 1
            from public.users u
            where u.id = (select auth.uid())
              and lower(u.role) = 'admin'
        )
    );
-- <<< END 20261229060000_client_error_reports.sql

-- >>> BEGIN 20261230000000_own_lms_profile_update.sql
create or replace function public.update_own_lms_profile(p_profile jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_profile public.users%rowtype;
    v_key text;
    v_value text;
    v_limit integer;
begin
    if v_user_id is null or not exists (
        select 1
        from public.users profile
        where profile.id = v_user_id
    ) then
        raise exception 'A Techbridge profile is required' using errcode = '42501';
    end if;
    if p_profile is null
       or pg_catalog.jsonb_typeof(p_profile) is distinct from 'object'
       or p_profile = '{}'::jsonb then
        raise exception 'Profile fields must be a non-empty JSON object'
            using errcode = '22023';
    end if;
    if exists (
        select 1
        from pg_catalog.jsonb_object_keys(p_profile) supplied(key)
        where supplied.key not in (
            'first_name', 'second_name', 'bio', 'phone', 'headline',
            'website', 'linkedin', 'twitter'
        )
    ) then
        raise exception 'Unsupported profile fields' using errcode = '22023';
    end if;

    for v_key, v_value in
        select supplied.key, supplied.value #>> '{}'
        from pg_catalog.jsonb_each(p_profile) supplied(key, value)
    loop
        if pg_catalog.jsonb_typeof(p_profile -> v_key) is distinct from 'string' then
            raise exception 'Profile fields must be strings' using errcode = '22023';
        end if;
        v_limit := case v_key
            when 'first_name' then 100
            when 'second_name' then 100
            when 'bio' then 5000
            when 'phone' then 50
            when 'headline' then 2000
            else 2048
        end;
        if pg_catalog.length(v_value) > v_limit then
            raise exception 'Profile field exceeds its maximum length'
                using errcode = '22023';
        end if;
        if v_key in ('website', 'linkedin', 'twitter')
           and v_value <> ''
           and v_value !~ '^https?://[^[:space:]]+$' then
            raise exception 'Profile links must use HTTP or HTTPS'
                using errcode = '22023';
        end if;
    end loop;

    update public.users profile
    set first_name = case when p_profile ? 'first_name'
            then pg_catalog.btrim(p_profile ->> 'first_name') else profile.first_name end,
        second_name = case when p_profile ? 'second_name'
            then pg_catalog.btrim(p_profile ->> 'second_name') else profile.second_name end,
        bio = case when p_profile ? 'bio'
            then pg_catalog.btrim(p_profile ->> 'bio') else profile.bio end,
        phone = case when p_profile ? 'phone'
            then pg_catalog.btrim(p_profile ->> 'phone') else profile.phone end,
        area_of_expertise = case when p_profile ? 'headline'
            then pg_catalog.btrim(p_profile ->> 'headline') else profile.area_of_expertise end,
        socials = coalesce(profile.socials, '{}'::jsonb)
            || case when p_profile ? 'website'
                then pg_catalog.jsonb_build_object('website', p_profile -> 'website')
                else '{}'::jsonb end
            || case when p_profile ? 'linkedin'
                then pg_catalog.jsonb_build_object('linkedin', p_profile -> 'linkedin')
                else '{}'::jsonb end
            || case when p_profile ? 'twitter'
                then pg_catalog.jsonb_build_object('twitter', p_profile -> 'twitter')
                else '{}'::jsonb end,
        updated_at = pg_catalog.now()
    where profile.id = v_user_id
    returning * into v_profile;

    return pg_catalog.jsonb_build_object(
        'id', v_profile.id,
        'first_name', v_profile.first_name,
        'second_name', v_profile.second_name,
        'last_name', v_profile.second_name,
        'full_name', nullif(
            pg_catalog.btrim(pg_catalog.concat_ws(' ', v_profile.first_name, v_profile.second_name)),
            ''
        ),
        'email', v_profile.email,
        'phone', v_profile.phone,
        'socials', v_profile.socials,
        'website', v_profile.socials -> 'website',
        'linkedin', v_profile.socials -> 'linkedin',
        'twitter', v_profile.socials -> 'twitter',
        'role', v_profile.role,
        'avatar', v_profile.avatar,
        'bio', v_profile.bio,
        'headline', v_profile.area_of_expertise,
        'area_of_expertise', v_profile.area_of_expertise
    );
end;
$$;

revoke all on function public.update_own_lms_profile(jsonb)
    from public, anon, authenticated;
grant execute on function public.update_own_lms_profile(jsonb)
    to authenticated;
-- <<< END 20261230000000_own_lms_profile_update.sql

-- >>> BEGIN 20261230130000_admin_error_report_resolution_audit.sql
create or replace function public.update_admin_client_error_report_status(
    p_report_id uuid,
    p_status text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor_id uuid := (select auth.uid());
    v_actor_name text;
    v_actor_email text;
    v_report public.client_error_reports%rowtype;
    v_old_status text;
begin
    if v_actor_id is null then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    select pg_catalog.concat_ws(' ', profile.first_name, profile.second_name),
           profile.email
    into v_actor_name, v_actor_email
    from public.users profile
    where profile.id = v_actor_id
      and pg_catalog.lower(profile.role) = 'admin';
    if not found then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_status is null or p_status not in ('new', 'triaged', 'resolved') then
        raise exception 'Invalid error report status' using errcode = '22023';
    end if;

    select report.*
    into v_report
    from public.client_error_reports report
    where report.id = p_report_id
    for update;
    if not found then
        return null;
    end if;

    v_old_status := v_report.status;
    if v_old_status is distinct from p_status then
        update public.client_error_reports report
        set status = p_status
        where report.id = p_report_id
        returning report.* into v_report;

        insert into public.admin_audit_logs (
            actor_id, actor_name, actor_email, action, entity_type, entity_id,
            old_data, new_data
        )
        values (
            v_actor_id,
            coalesce(nullif(pg_catalog.btrim(v_actor_name), ''), v_actor_email, 'Admin'),
            v_actor_email,
            'client_error_report.status_changed',
            'client_error_reports',
            v_report.id,
            pg_catalog.jsonb_build_object(
                'id', v_report.id,
                'application', v_report.application,
                'status', v_old_status
            ),
            pg_catalog.jsonb_build_object(
                'id', v_report.id,
                'application', v_report.application,
                'status', v_report.status
            )
        );
    end if;

    return pg_catalog.jsonb_build_object(
        'report', pg_catalog.to_jsonb(v_report)
    );
end;
$$;

revoke all on function public.update_admin_client_error_report_status(uuid, text)
    from public, anon, authenticated;
grant execute on function public.update_admin_client_error_report_status(uuid, text)
    to authenticated;

create or replace function public.audit_client_error_report_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor_name text;
    v_actor_email text;
begin
    select pg_catalog.concat_ws(' ', profile.first_name, profile.second_name),
           profile.email
    into v_actor_name, v_actor_email
    from public.users profile
    where profile.id = new.user_id;

    insert into public.admin_audit_logs (
        actor_id, actor_name, actor_email, action, entity_type, entity_id,
        new_data
    )
    values (
        new.user_id,
        coalesce(nullif(pg_catalog.btrim(v_actor_name), ''), v_actor_email, 'User'),
        v_actor_email,
        'client_error_report.created',
        'client_error_reports',
        new.id,
        pg_catalog.jsonb_build_object(
            'id', new.id,
            'application', new.application,
            'pathname', new.pathname,
            'status', new.status
        )
    );
    return new;
end;
$$;

revoke all on function public.audit_client_error_report_insert()
    from public, anon, authenticated;

drop trigger if exists audit_client_error_report_insert on public.client_error_reports;
create trigger audit_client_error_report_insert
after insert on public.client_error_reports
for each row execute function public.audit_client_error_report_insert();
-- <<< END 20261230130000_admin_error_report_resolution_audit.sql

-- >>> BEGIN 20261230150000_lesson_comments_enabled.sql
alter table public.lesson
    add column if not exists comments_enabled boolean not null default false;

notify pgrst, 'reload schema';
-- <<< END 20261230150000_lesson_comments_enabled.sql

-- >>> BEGIN 20261231000000_course_pending_approval_status.sql
alter table public.course
    drop constraint if exists course_status_check;

alter table public.course
    add constraint course_status_check
    check (status in ('Draft', 'Pending Approval', 'Published', 'Cancelled'));
-- <<< END 20261231000000_course_pending_approval_status.sql

-- >>> BEGIN 20261231010000_course_review_direct_approval.sql
create or replace function public.record_course_review(
    p_course_id uuid,
    p_action text,
    p_rubric jsonb default '{}'::jsonb,
    p_feedback text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_role text;
    v_course public.course%rowtype;
    v_review public.course_reviews%rowtype;
    v_feedback text := pg_catalog.btrim(coalesce(p_feedback, ''));
begin
    if v_user_id is null then
        raise exception using errcode = '42501', message = 'Authentication required.';
    end if;

    select pg_catalog.lower(profile.role)
    into v_role
    from public.users profile
    where profile.id = v_user_id;

    select *
    into v_course
    from public.course c
    where c.id = p_course_id
    for update;

    if not found then
        raise exception using errcode = 'P0002', message = 'Course not found.';
    end if;

    if p_action = 'submit' then
        if v_role is distinct from 'tutor'
           or v_course.instructor_id is distinct from v_user_id then
            raise exception using errcode = '42501', message = 'Only the course tutor can submit it for review.';
        end if;
        if v_course.status not in ('Draft', 'Cancelled', 'Published') then
            raise exception using errcode = '22023', message = 'This course cannot be submitted for review in its current state.';
        end if;

        update public.course
        set status = 'Pending Approval',
            updated_at = pg_catalog.now()
        where id = p_course_id
        returning * into v_course;

        insert into public.course_reviews (course_id, reviewer_id, action)
        values (p_course_id, v_user_id, 'submitted')
        returning * into v_review;
    elsif p_action in ('approve', 'request_changes') then
        if v_role is distinct from 'admin' then
            raise exception using errcode = '42501', message = 'Only an admin can review a course.';
        end if;
        if v_course.status <> 'Pending Approval' then
            raise exception using errcode = '22023', message = 'The course is not awaiting review.';
        end if;
        if pg_catalog.length(v_feedback) > 3000 then
            raise exception using errcode = '22023', message = 'Review feedback must be 3000 characters or fewer.';
        end if;

        if p_action = 'approve' then
            if pg_catalog.jsonb_typeof(p_rubric) is distinct from 'object' then
                raise exception using errcode = '22023', message = 'The review rubric must be a JSON object.';
            end if;
        elsif v_feedback = '' then
            raise exception using errcode = '22023', message = 'Feedback is required when requesting changes.';
        end if;

        insert into public.course_reviews (
            course_id, reviewer_id, action, rubric, feedback
        )
        values (
            p_course_id,
            v_user_id,
            case when p_action = 'approve' then 'approved' else 'changes_requested' end,
            case when p_action = 'approve' then p_rubric else '{}'::jsonb end,
            nullif(v_feedback, '')
        )
        returning * into v_review;

        update public.course
        set status = case when p_action = 'approve' then 'Published' else 'Draft' end,
            updated_at = pg_catalog.now()
        where id = p_course_id
        returning * into v_course;
    else
        raise exception using errcode = '22023', message = 'Unsupported course review action.';
    end if;

    return pg_catalog.jsonb_build_object(
        'course', pg_catalog.to_jsonb(v_course),
        'review', pg_catalog.to_jsonb(v_review)
    );
end;
$$;
-- <<< END 20261231010000_course_review_direct_approval.sql

-- >>> BEGIN 20261231020000_course_approval_once.sql
create or replace function public.record_course_review(
    p_course_id uuid,
    p_action text,
    p_rubric jsonb default '{}'::jsonb,
    p_feedback text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_role text;
    v_course public.course%rowtype;
    v_review public.course_reviews%rowtype;
    v_feedback text := pg_catalog.btrim(coalesce(p_feedback, ''));
begin
    if v_user_id is null then
        raise exception using errcode = '42501', message = 'Authentication required.';
    end if;

    select pg_catalog.lower(profile.role)
    into v_role
    from public.users profile
    where profile.id = v_user_id;

    select *
    into v_course
    from public.course c
    where c.id = p_course_id
    for update;

    if not found then
        raise exception using errcode = 'P0002', message = 'Course not found.';
    end if;

    if p_action = 'submit' then
        if v_role is distinct from 'tutor'
           or v_course.instructor_id is distinct from v_user_id then
            raise exception using errcode = '42501', message = 'Only the course tutor can submit it for review.';
        end if;
        if exists (
            select 1
            from public.course_reviews r
            where r.course_id = p_course_id
              and r.action = 'approved'
        ) then
            update public.course
            set status = 'Published',
                updated_at = pg_catalog.now()
            where id = p_course_id
            returning * into v_course;

            return pg_catalog.jsonb_build_object(
                'course', pg_catalog.to_jsonb(v_course),
                'review', null
            );
        end if;

        if v_course.status not in ('Draft', 'Cancelled', 'Published') then
            raise exception using errcode = '22023', message = 'This course cannot be submitted for review in its current state.';
        end if;

        update public.course
        set status = 'Pending Approval',
            updated_at = pg_catalog.now()
        where id = p_course_id
        returning * into v_course;

        insert into public.course_reviews (course_id, reviewer_id, action)
        values (p_course_id, v_user_id, 'submitted')
        returning * into v_review;
    elsif p_action in ('approve', 'request_changes') then
        if v_role is distinct from 'admin' then
            raise exception using errcode = '42501', message = 'Only an admin can review a course.';
        end if;
        if v_course.status <> 'Pending Approval' then
            raise exception using errcode = '22023', message = 'The course is not awaiting review.';
        end if;
        if pg_catalog.length(v_feedback) > 3000 then
            raise exception using errcode = '22023', message = 'Review feedback must be 3000 characters or fewer.';
        end if;

        if p_action = 'approve' then
            if pg_catalog.jsonb_typeof(p_rubric) is distinct from 'object' then
                raise exception using errcode = '22023', message = 'The review rubric must be a JSON object.';
            end if;
        elsif v_feedback = '' then
            raise exception using errcode = '22023', message = 'Feedback is required when requesting changes.';
        end if;

        insert into public.course_reviews (
            course_id, reviewer_id, action, rubric, feedback
        )
        values (
            p_course_id,
            v_user_id,
            case when p_action = 'approve' then 'approved' else 'changes_requested' end,
            case when p_action = 'approve' then p_rubric else '{}'::jsonb end,
            nullif(v_feedback, '')
        )
        returning * into v_review;

        update public.course
        set status = case when p_action = 'approve' then 'Published' else 'Draft' end,
            updated_at = pg_catalog.now()
        where id = p_course_id
        returning * into v_course;
    else
        raise exception using errcode = '22023', message = 'Unsupported course review action.';
    end if;

    return pg_catalog.jsonb_build_object(
        'course', pg_catalog.to_jsonb(v_course),
        'review', pg_catalog.to_jsonb(v_review)
    );
end;
$$;

create or replace function public.require_admin_course_approval()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    requesting_role text;
begin
    select pg_catalog.lower(profile.role)
    into requesting_role
    from public.users as profile
    where profile.id = (select auth.uid());

    if new.status = 'Published'
       and (tg_op = 'INSERT' or old.status is distinct from 'Published')
       and coalesce((select auth.role()), '') <> 'service_role'
       and requesting_role is distinct from 'admin'
       and not exists (
           select 1
           from public.course_reviews review
           where review.course_id = new.id
             and review.action = 'approved'
       ) then
        raise exception using
            errcode = '42501',
            message = 'Tutors must submit a course for approval before publishing it.';
    end if;

    if tg_op = 'UPDATE'
       and old.status = 'Pending Approval'
       and new.status = 'Published'
       and requesting_role = 'admin'
       and not exists (
           select 1
           from public.course_reviews r
           where r.course_id = new.id
             and r.action = 'approved'
             and r.id = (
                 select latest.id
                 from public.course_reviews latest
                 where latest.course_id = new.id
                 order by latest.created_at desc, latest.id desc
                 limit 1
             )
       ) then
        raise exception using
            errcode = '42501',
            message = 'Record an approval decision before publishing this course.';
    end if;

    return new;
end;
$$;
-- <<< END 20261231020000_course_approval_once.sql

-- >>> BEGIN 20261231030000_certificate_assessment_gate.sql
create or replace function public.issue_lms_course_certificate_on_completion()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    if old.completed_at is not null or new.completed_at is null then
        return new;
    end if;

    insert into public.certificate (course_id, user_id)
    select new.course_id, new.user_id
    where exists (
        select 1
        from public.course c
        where c.id = new.course_id
          and c.certificate
    )
      and exists (
          select 1
          from public.lesson l
          join public.module m on m.id = l.module_id
          where m.course_id = new.course_id
      )
      and not exists (
          select 1
          from public.lesson l
          join public.module m on m.id = l.module_id
          left join public.lesson_progress p
            on p.lesson_id = l.id
           and p.user_id = new.user_id
           and p.completed_at is not null
          where m.course_id = new.course_id
            and p.id is null
      )
      and not exists (
          select 1
          from public.quizzes quiz
          join public.lesson lesson on lesson.id = quiz.lesson_id
          join public.module module on module.id = lesson.module_id
          where module.course_id = new.course_id
            and not exists (
                select 1
                from public.quiz_table attempt
                where attempt.quiz_id = quiz.id
                  and attempt.user_id = new.user_id
                  and attempt.is_passed
            )
      )
      and not exists (
          select 1
          from public.assignment assignment
          join public.module module on module.id = assignment.module_id
          where module.course_id = new.course_id
            and not exists (
                select 1
                from public.assignment_upload submission
                where submission.assignment_id = assignment.id
                  and submission.user_id = new.user_id
                  and submission.score is not null
                  and assignment.total_score > 0
                  and submission.score * 100
                      >= assignment.total_score * assignment.pass_mark
            )
      )
    on conflict (course_id, user_id) do nothing;

    return new;
end;
$$;

create or replace function public.complete_lms_enrollment_after_assignment_grade()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_course_id uuid;
    v_enrollment_id uuid;
begin
    if new.score is null or new.score is not distinct from old.score then
        return new;
    end if;

    select module.course_id
    into v_course_id
    from public.module
    where module.id = new.module_id;

    if v_course_id is null then
        return new;
    end if;

    select enrollment.id
    into v_enrollment_id
    from public.enrollment enrollment
    where enrollment.user_id = new.user_id
      and enrollment.course_id = v_course_id
      and enrollment.completed_at is null
    order by enrollment.attempt_number desc
    limit 1
    for update;

    if v_enrollment_id is null
       or not exists (
           select 1
           from public.lesson lesson
           join public.module module on module.id = lesson.module_id
           where module.course_id = v_course_id
       )
       or exists (
           select 1
           from public.lesson lesson
           join public.module module on module.id = lesson.module_id
           left join public.lesson_progress progress
             on progress.lesson_id = lesson.id
            and progress.user_id = new.user_id
            and progress.completed_at is not null
           where module.course_id = v_course_id
             and progress.id is null
       )
       or exists (
           select 1
           from public.quizzes quiz
           join public.lesson lesson on lesson.id = quiz.lesson_id
           join public.module module on module.id = lesson.module_id
           where module.course_id = v_course_id
             and not exists (
                 select 1
                 from public.quiz_table attempt
                 where attempt.quiz_id = quiz.id
                   and attempt.user_id = new.user_id
                   and attempt.is_passed
             )
       )
       or exists (
           select 1
           from public.assignment assignment
           join public.module module on module.id = assignment.module_id
           where module.course_id = v_course_id
             and not exists (
                 select 1
                 from public.assignment_upload submission
                 where submission.assignment_id = assignment.id
                   and submission.user_id = new.user_id
                   and submission.score is not null
                   and assignment.total_score > 0
                   and submission.score * 100
                       >= assignment.total_score * assignment.pass_mark
             )
       ) then
        return new;
    end if;

    update public.enrollment
    set completed_at = pg_catalog.now()::text
    where id = v_enrollment_id;

    return new;
end;
$$;

drop trigger if exists complete_lms_enrollment_after_assignment_grade
    on public.assignment_upload;
create trigger complete_lms_enrollment_after_assignment_grade
after update of score on public.assignment_upload
for each row
when (new.score is not null and new.score is distinct from old.score)
execute function public.complete_lms_enrollment_after_assignment_grade();

revoke all on function public.complete_lms_enrollment_after_assignment_grade()
    from public, anon, authenticated;
-- <<< END 20261231030000_certificate_assessment_gate.sql

-- >>> BEGIN 20261231040000_assignment_lesson_link.sql
alter table public.assignment
    add column if not exists lesson_id uuid
        references public.lesson (id) on delete set null;

create index if not exists assignment_lesson_id_idx
    on public.assignment (lesson_id)
    where lesson_id is not null;

create or replace function public.validate_assignment_lesson_module()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    if new.lesson_id is not null
       and not exists (
           select 1
           from public.lesson
           where id = new.lesson_id
             and module_id = new.module_id
       ) then
        raise exception using
            errcode = '23514',
            message = 'Assignment lesson must belong to its module.';
    end if;

    return new;
end;
$$;

drop trigger if exists validate_assignment_lesson_module
    on public.assignment;
create trigger validate_assignment_lesson_module
before insert or update of lesson_id, module_id
on public.assignment
for each row
execute function public.validate_assignment_lesson_module();

revoke all on function public.validate_assignment_lesson_module()
    from public, anon, authenticated;
-- <<< END 20261231040000_assignment_lesson_link.sql

-- >>> BEGIN 20261231050000_course_withdrawal.sql
alter table public.enrollment
    add column if not exists withdrawn_at timestamptz;

create or replace function public.has_lms_enrollment_access(p_course_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.enrollment enrollment
        where enrollment.user_id = (select auth.uid())
          and enrollment.course_id = p_course_id
          and enrollment.withdrawn_at is null
          and (
              enrollment.completed_at is not null
              or enrollment.expires_at > pg_catalog.now()
          )
    );
$$;

create or replace function public.has_active_lms_enrollment(p_course_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.enrollment enrollment
        where enrollment.user_id = (select auth.uid())
          and enrollment.course_id = p_course_id
          and enrollment.withdrawn_at is null
          and enrollment.completed_at is null
          and enrollment.expires_at > pg_catalog.now()
    );
$$;

create or replace function public.can_access_lms_course(p_course_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.course course
        where course.id = p_course_id
          and (
              public.is_lms_staff(course.id)
              or public.has_lms_enrollment_access(course.id)
              or (
                  course.status = 'Published'
                  and (
                      (select auth.uid()) is null
                      or not exists (
                          select 1
                          from public.enrollment enrollment
                          where enrollment.user_id = (select auth.uid())
                            and enrollment.course_id = course.id
                            and enrollment.withdrawn_at is null
                      )
                  )
              )
          )
    );
$$;

create or replace function public.create_lms_enrollment(p_course_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course public.course%rowtype;
    v_previous public.enrollment%rowtype;
    v_attempt_number integer := 1;
    v_start timestamptz := pg_catalog.now();
    v_progress jsonb;
    v_enrollment public.enrollment%rowtype;
begin
    if v_user_id is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_course_id::text)
    );

    select * into v_course
    from public.course course
    where course.id = p_course_id and course.status = 'Published'
    for share;
    if not found then
        raise exception 'Published course not found' using errcode = 'P0002';
    end if;
    if v_course.price > 0 then
        raise exception 'Payment is required before enrolling in this course'
            using errcode = '42501';
    end if;
    if not public.can_learn_lms_course(p_course_id) then
        raise exception 'Only students and tutors learning another tutor''s published course may enroll'
            using errcode = '42501';
    end if;

    select * into v_previous
    from public.enrollment enrollment
    where enrollment.user_id = v_user_id
      and enrollment.course_id = p_course_id
    order by enrollment.attempt_number desc
    limit 1
    for update;

    if found then
        if v_previous.completed_at is not null then
            raise exception 'This course has already been completed'
                using errcode = '23505';
        end if;
        if v_previous.withdrawn_at is null and v_previous.expires_at > v_start then
            raise exception 'An active course enrollment already exists'
                using errcode = '23505';
        end if;

        v_attempt_number := v_previous.attempt_number + 1;
        select coalesce(
            pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'lesson_id', progress.lesson_id,
                    'completed_at', progress.completed_at
                )
                order by progress.lesson_id
            ),
            '[]'::jsonb
        )
        into v_progress
        from public.lesson_progress progress
        join public.lesson lesson on lesson.id = progress.lesson_id
        join public.module module on module.id = lesson.module_id
        where progress.user_id = v_user_id
          and module.course_id = p_course_id
          and progress.completed_at is not null;

        update public.enrollment
        set progress_snapshot = v_progress
        where id = v_previous.id;

        update public.lesson_progress progress
        set completed_at = null
        from public.lesson lesson
        join public.module module on module.id = lesson.module_id
        where progress.lesson_id = lesson.id
          and module.course_id = p_course_id
          and progress.user_id = v_user_id;
    end if;

    insert into public.enrollment (
        user_id, course_id, created_at, updated_at, starts_at, timeframe_days,
        weekly_plan_snapshot, expires_at, attempt_number
    )
    values (
        v_user_id, p_course_id, v_start, v_start, v_start, v_course.timeframe_days,
        v_course.weekly_plan,
        v_start + pg_catalog.make_interval(days => v_course.timeframe_days * 2),
        v_attempt_number
    )
    returning * into v_enrollment;

    return pg_catalog.to_jsonb(v_enrollment);
end;
$$;

create or replace function public.withdraw_lms_enrollment(p_enrollment_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_enrollment public.enrollment%rowtype;
begin
    if v_user_id is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;

    select * into v_enrollment
    from public.enrollment enrollment
    where enrollment.id = p_enrollment_id
      and enrollment.user_id = v_user_id;
    if not found then
        raise exception 'Enrollment not found' using errcode = 'P0002';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(v_enrollment.course_id::text)
    );

    select * into v_enrollment
    from public.enrollment enrollment
    where enrollment.id = p_enrollment_id
      and enrollment.user_id = v_user_id
    for update;
    if not found then
        raise exception 'Enrollment not found' using errcode = 'P0002';
    end if;
    if v_enrollment.withdrawn_at is not null then
        return pg_catalog.to_jsonb(v_enrollment);
    end if;
    if exists (
        select 1
        from public.enrollment newer
        where newer.user_id = v_user_id
          and newer.course_id = v_enrollment.course_id
          and newer.attempt_number > v_enrollment.attempt_number
    ) then
        raise exception 'Only the latest course enrollment can be withdrawn'
            using errcode = '23505';
    end if;

    delete from public.xp_events event
    where event.user_id = v_user_id
      and (
          (event.source_type = 'course_completion'
              and event.source_id = v_enrollment.course_id)
          or (
              event.source_type = 'lesson'
              and event.source_id in (
                  select lesson.id
                  from public.lesson lesson
                  join public.module module on module.id = lesson.module_id
                  where module.course_id = v_enrollment.course_id
              )
          )
          or (
              event.source_type in ('quiz', 'quiz_completion')
              and event.source_id in (
                  select quiz.id
                  from public.quizzes quiz
                  join public.lesson lesson on lesson.id = quiz.lesson_id
                  join public.module module on module.id = lesson.module_id
                  where module.course_id = v_enrollment.course_id
              )
          )
          or (
              event.source_type = 'assignment'
              and event.source_id in (
                  select submission.id
                  from public.assignment_upload submission
                  join public.module module on module.id = submission.module_id
                  where submission.user_id = v_user_id
                    and module.course_id = v_enrollment.course_id
              )
          )
          or (
              event.source_type = 'lesson_comment'
              and event.source_id in (
                  select comment.id
                  from public.comments comment
                  join public.lesson lesson on lesson.id = comment.lesson_id
                  join public.module module on module.id = lesson.module_id
                  where comment.user_id = v_user_id
                    and module.course_id = v_enrollment.course_id
              )
          )
      );

    delete from public.enrollment_weekly_task_progress task_progress
    using public.enrollment enrollment
    where task_progress.enrollment_id = enrollment.id
      and enrollment.user_id = v_user_id
      and enrollment.course_id = v_enrollment.course_id;

    delete from public.lesson_progress progress
    using public.lesson lesson, public.module module
    where progress.lesson_id = lesson.id
      and lesson.module_id = module.id
      and progress.user_id = v_user_id
      and module.course_id = v_enrollment.course_id;

    delete from public.course_rating rating
    where rating.user_id = v_user_id
      and rating.course_id = v_enrollment.course_id;

    delete from public.quiz_attempt_sessions attempt_session
    using public.quizzes quiz, public.lesson lesson, public.module module
    where attempt_session.quiz_id = quiz.id
      and quiz.lesson_id = lesson.id
      and lesson.module_id = module.id
      and attempt_session.user_id = v_user_id
      and module.course_id = v_enrollment.course_id;

    delete from public.quiz_table attempt
    using public.quizzes quiz, public.lesson lesson, public.module module
    where attempt.quiz_id = quiz.id
      and quiz.lesson_id = lesson.id
      and lesson.module_id = module.id
      and attempt.user_id = v_user_id
      and module.course_id = v_enrollment.course_id;

    delete from public.assignment_upload submission
    using public.module module
    where submission.module_id = module.id
      and submission.user_id = v_user_id
      and module.course_id = v_enrollment.course_id;

    delete from public.comments comment
    using public.lesson lesson, public.module module
    where comment.lesson_id = lesson.id
      and lesson.module_id = module.id
      and comment.user_id = v_user_id
      and module.course_id = v_enrollment.course_id;

    delete from public.certificate certificate
    where certificate.user_id = v_user_id
      and certificate.course_id = v_enrollment.course_id;

    update public.enrollment
    set progress_snapshot = '[]'::jsonb,
        completed_at = null
    where user_id = v_user_id
      and course_id = v_enrollment.course_id;

    update public.enrollment
    set withdrawn_at = pg_catalog.now()
    where id = v_enrollment.id
    returning * into v_enrollment;

    return pg_catalog.to_jsonb(v_enrollment);
end;
$$;

revoke all on function public.has_lms_enrollment_access(uuid)
    from public, anon, authenticated;
revoke all on function public.has_active_lms_enrollment(uuid)
    from public, anon, authenticated;
revoke all on function public.can_access_lms_course(uuid)
    from public, anon, authenticated;
revoke all on function public.create_lms_enrollment(uuid)
    from public, anon, authenticated;
revoke all on function public.withdraw_lms_enrollment(uuid)
    from public, anon, authenticated;

grant execute on function public.has_lms_enrollment_access(uuid)
    to authenticated;
grant execute on function public.has_active_lms_enrollment(uuid)
    to authenticated;
grant execute on function public.can_access_lms_course(uuid)
    to anon, authenticated;
grant execute on function public.create_lms_enrollment(uuid)
    to authenticated;
grant execute on function public.withdraw_lms_enrollment(uuid)
    to authenticated;
-- <<< END 20261231050000_course_withdrawal.sql
