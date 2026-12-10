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
