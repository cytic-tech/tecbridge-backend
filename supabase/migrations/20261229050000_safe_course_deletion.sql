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
