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

drop policy if exists "Learners delete own assignment submissions"
    on storage.objects;
create policy "Learners delete own assignment submissions"
on storage.objects for delete to authenticated
using (
    bucket_id = 'Assignment_Submissions'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and exists (
        select 1
        from public.assignment assignment
        join public.module module on module.id = assignment.module_id
        where assignment.id::text = (storage.foldername(name))[2]
          and exists (
              select 1
              from public.enrollment enrollment
              where enrollment.user_id = (select auth.uid())
                and enrollment.course_id = module.course_id
                and enrollment.withdrawn_at is null
          )
    )
);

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
                  select learner_comment.id
                  from public.comments learner_comment
                  join public.lesson lesson on lesson.id = learner_comment.lesson_id
                  join public.module module on module.id = lesson.module_id
                  where learner_comment.user_id = v_user_id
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

    delete from public.comments learner_comment
    using public.lesson lesson, public.module module
    where learner_comment.lesson_id = lesson.id
      and lesson.module_id = module.id
      and learner_comment.user_id = v_user_id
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
