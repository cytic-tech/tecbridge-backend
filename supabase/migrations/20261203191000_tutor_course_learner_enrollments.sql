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
