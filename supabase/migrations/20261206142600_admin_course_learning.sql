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
