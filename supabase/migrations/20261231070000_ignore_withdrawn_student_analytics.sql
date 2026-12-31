begin;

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
            enrollment.withdrawn_at,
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
          and withdrawn_at is null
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
grant execute on function public.get_student_lms_analytics()
    to authenticated;

commit;
