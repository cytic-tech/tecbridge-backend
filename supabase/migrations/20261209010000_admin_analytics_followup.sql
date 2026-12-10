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
