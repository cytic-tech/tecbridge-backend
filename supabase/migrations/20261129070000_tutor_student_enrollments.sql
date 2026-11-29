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
