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
