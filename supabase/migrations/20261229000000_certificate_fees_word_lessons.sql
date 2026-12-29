alter table public.course
    add column if not exists certificate_price integer not null default 0
        check (certificate_price >= 0);

alter table public.lms_course_payments
    add column if not exists purpose text not null default 'course'
        check (purpose in ('course', 'certificate'));

alter table public.lesson
    drop constraint if exists lesson_type_check;
alter table public.lesson
    add constraint lesson_type_check
    check (type in ('Video', 'Audio', 'Text', 'Pdf', 'PPT', 'Word'));

update storage.buckets
set allowed_mime_types = array_append(
    array_append(allowed_mime_types, 'application/msword'),
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
)
where id = 'media'
  and not ('application/msword' = any(allowed_mime_types))
  and not (
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
      = any(allowed_mime_types)
  );

drop function if exists public.create_lms_payment_order(uuid, text);

create or replace function public.create_lms_payment_order(
    p_course_id uuid,
    p_method text,
    p_purpose text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course public.course%rowtype;
    v_commission integer;
    v_amount integer;
    v_platform_amount integer;
    v_payment public.lms_course_payments%rowtype;
    v_existing public.enrollment%rowtype;
begin
    if v_user_id is null or not public.can_learn_lms_course(p_course_id) then
        raise exception 'Course purchase is not available to this account'
            using errcode = '42501';
    end if;
    if p_method is null or p_method not in ('mobile_money', 'card') then
        raise exception 'Payment method must be mobile_money or card'
            using errcode = '22023';
    end if;
    if p_purpose is null or p_purpose not in ('course', 'certificate') then
        raise exception 'Payment purpose must be course or certificate'
            using errcode = '22023';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_course_id::text)
    );

    select * into v_course
    from public.course
    where id = p_course_id and status = 'Published'
    for share;
    if not found then
        raise exception 'Published course not found' using errcode = 'P0002';
    end if;
    if v_course.instructor_id is null then
        raise exception 'Course tutor is not available for payouts'
            using errcode = '22023';
    end if;

    if p_purpose = 'course' then
        v_amount := v_course.price;
        if v_amount < 500 or v_amount > 10000000
           or coalesce(v_course.currency, 'UGX') <> 'UGX' then
            raise exception 'Course price is not supported by MakyPay'
                using errcode = '22023';
        end if;
        select * into v_existing
        from public.enrollment
        where user_id = v_user_id and course_id = p_course_id
        order by attempt_number desc
        limit 1
        for update;
        if found and (
            v_existing.completed_at is not null
            or v_existing.expires_at > pg_catalog.now()
        ) then
            raise exception 'An active or completed enrollment already exists'
                using errcode = '23505';
        end if;
    else
        v_amount := v_course.certificate_price;
        if not v_course.certificate
           or v_course.price > 0
           or v_amount < 500
           or v_amount > 10000000
           or coalesce(v_course.currency, 'UGX') <> 'UGX' then
            raise exception 'This course does not have a payable certificate'
                using errcode = '22023';
        end if;
        if not exists (
            select 1 from public.enrollment
            where user_id = v_user_id
              and course_id = p_course_id
              and completed_at is not null
        ) or not exists (
            select 1 from public.certificate
            where user_id = v_user_id and course_id = p_course_id
        ) then
            raise exception 'Course completion and certificate issuance are required'
                using errcode = '42501';
        end if;
        if exists (
            select 1 from public.lms_course_payments
            where user_id = v_user_id
              and course_id = p_course_id
              and purpose = 'certificate'
              and status = 'completed'
        ) then
            raise exception 'Certificate payment is already complete'
                using errcode = '23505';
        end if;
    end if;

    if p_method = 'card' and v_amount > 100000 then
        raise exception 'Card payments are limited to UGX 100,000 per payment'
            using errcode = '22023';
    end if;

    select commission_percent into v_commission
    from public.lms_payment_settings
    where id = true;
    v_platform_amount := pg_catalog.round(
        v_amount::numeric * v_commission / 100
    )::integer;

    if v_commission < 100 and not exists (
        select 1 from public.lms_tutor_payment_destinations destination
        where destination.user_id = v_course.instructor_id
    ) then
        raise exception 'Course tutor has not configured a MakyPay payout destination'
            using errcode = '22023';
    end if;

    insert into public.lms_course_payments (
        user_id, course_id, instructor_id, course_title, course_slug, method,
        amount, currency, commission_percent, platform_amount, instructor_amount,
        purpose
    )
    values (
        v_user_id, v_course.id, v_course.instructor_id, v_course.title, v_course.slug,
        p_method, v_amount, 'UGX', v_commission, v_platform_amount,
        v_amount - v_platform_amount, p_purpose
    )
    returning * into v_payment;

    return pg_catalog.to_jsonb(v_payment);
end;
$$;

revoke all on function public.create_lms_payment_order(uuid, text, text)
    from public, anon;
grant execute on function public.create_lms_payment_order(uuid, text, text)
    to authenticated;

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

    if exists (
        select 1
        from public.quizzes quiz
        where quiz.lesson_id = p_lesson_id
          and not exists (
              select 1
              from public.quiz_table attempt
              where attempt.quiz_id = quiz.id
                and attempt.user_id = v_user_id
                and attempt.is_passed
          )
    ) then
        raise exception 'Pass each lesson quiz before continuing' using errcode = '42501';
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
    ) and not exists (
        select 1
        from public.quizzes quiz
        join public.lesson lesson on lesson.id = quiz.lesson_id
        join public.module module on module.id = lesson.module_id
        where module.course_id = v_course_id
          and not exists (
              select 1 from public.quiz_table attempt
              where attempt.quiz_id = quiz.id
                and attempt.user_id = v_user_id
                and attempt.is_passed
          )
    ) and not exists (
        select 1
        from public.assignment assignment
        join public.module module on module.id = assignment.module_id
        where module.course_id = v_course_id
          and not exists (
              select 1
              from public.assignment_upload submission
              where submission.assignment_id = assignment.id
                and submission.user_id = v_user_id
                and submission.score is not null
                and assignment.total_score > 0
                and submission.score * 100
                    >= assignment.total_score * assignment.pass_mark
          )
    ) then
        update public.enrollment
        set completed_at = coalesce(completed_at, pg_catalog.now()::text)
        where id = v_enrollment_id;
    end if;
    return pg_catalog.to_jsonb(v_progress);
end;
$$;

create or replace function public.is_lms_course_complete(
    p_user_id uuid,
    p_course_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
    if not public.is_lms_staff(p_course_id) then
        raise exception 'Course staff access is required' using errcode = '42501';
    end if;
    return exists (
        select 1
        from public.enrollment e
        where e.user_id = p_user_id and e.course_id = p_course_id
    )
    and exists (
        select 1 from public.lesson lesson
        join public.module module on module.id = lesson.module_id
        where module.course_id = p_course_id
    )
    and not exists (
        select 1
        from public.lesson lesson
        join public.module module on module.id = lesson.module_id
        left join public.lesson_progress progress
          on progress.lesson_id = lesson.id
         and progress.user_id = p_user_id
         and progress.completed_at is not null
        where module.course_id = p_course_id and progress.id is null
    )
    and not exists (
        select 1
        from public.quizzes quiz
        join public.lesson lesson on lesson.id = quiz.lesson_id
        join public.module module on module.id = lesson.module_id
        where module.course_id = p_course_id
          and not exists (
              select 1 from public.quiz_table attempt
              where attempt.quiz_id = quiz.id
                and attempt.user_id = p_user_id
                and attempt.is_passed
          )
    )
    and not exists (
        select 1
        from public.assignment assignment
        join public.module module on module.id = assignment.module_id
        where module.course_id = p_course_id
          and not exists (
              select 1
              from public.assignment_upload submission
              where submission.assignment_id = assignment.id
                and submission.user_id = p_user_id
                and submission.score is not null
                and assignment.total_score > 0
                and submission.score * 100
                    >= assignment.total_score * assignment.pass_mark
          )
    );
end;
$$;

revoke all on function public.complete_lms_lesson(uuid)
    from public, anon, authenticated;
grant execute on function public.complete_lms_lesson(uuid)
    to authenticated;
revoke all on function public.is_lms_course_complete(uuid, uuid)
    from public, anon, authenticated;
grant execute on function public.is_lms_course_complete(uuid, uuid)
    to authenticated;
