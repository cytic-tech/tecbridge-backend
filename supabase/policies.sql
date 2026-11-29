-- Apply after creating the tables from the Techbridge system design.
-- Passwords belong in Supabase Auth; the API never reads users.password_hash.
-- This file contains the original core policies only. Apply
-- migrations/20261125161500_lms_workflows_and_rls.sql for full API workflows,
-- role-scoped access, progress, quiz grading, and analytics support.

alter table public.users enable row level security;
alter table public.categories enable row level security;
alter table public.course enable row level security;
alter table public.module enable row level security;
alter table public.lesson enable row level security;
alter table public.quizzes enable row level security;
alter table public.question enable row level security;
alter table public.answer_options enable row level security;
alter table public.assignment enable row level security;
alter table public.assignment_upload enable row level security;
alter table public.enrollment enable row level security;
alter table public.lesson_progress enable row level security;
alter table public.quiz_table enable row level security;
alter table public.certificate enable row level security;
alter table public.forums enable row level security;
alter table public.discussions enable row level security;
alter table public.posts enable row level security;
alter table public.comments enable row level security;
alter table public.xp_events enable row level security;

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

create unique index if not exists enrollment_user_course_unique
on public.enrollment (user_id, course_id);
