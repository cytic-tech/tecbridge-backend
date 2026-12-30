create or replace function public.issue_lms_course_certificate_on_completion()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    if old.completed_at is not null or new.completed_at is null then
        return new;
    end if;

    insert into public.certificate (course_id, user_id)
    select new.course_id, new.user_id
    where exists (
        select 1
        from public.course c
        where c.id = new.course_id
          and c.certificate
    )
      and exists (
          select 1
          from public.lesson l
          join public.module m on m.id = l.module_id
          where m.course_id = new.course_id
      )
      and not exists (
          select 1
          from public.lesson l
          join public.module m on m.id = l.module_id
          left join public.lesson_progress p
            on p.lesson_id = l.id
           and p.user_id = new.user_id
           and p.completed_at is not null
          where m.course_id = new.course_id
            and p.id is null
      )
      and not exists (
          select 1
          from public.quizzes quiz
          join public.lesson lesson on lesson.id = quiz.lesson_id
          join public.module module on module.id = lesson.module_id
          where module.course_id = new.course_id
            and not exists (
                select 1
                from public.quiz_table attempt
                where attempt.quiz_id = quiz.id
                  and attempt.user_id = new.user_id
                  and attempt.is_passed
            )
      )
      and not exists (
          select 1
          from public.assignment assignment
          join public.module module on module.id = assignment.module_id
          where module.course_id = new.course_id
            and not exists (
                select 1
                from public.assignment_upload submission
                where submission.assignment_id = assignment.id
                  and submission.user_id = new.user_id
                  and submission.score is not null
                  and assignment.total_score > 0
                  and submission.score * 100
                      >= assignment.total_score * assignment.pass_mark
            )
      )
    on conflict (course_id, user_id) do nothing;

    return new;
end;
$$;

create or replace function public.complete_lms_enrollment_after_assignment_grade()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_course_id uuid;
    v_enrollment_id uuid;
begin
    if new.score is null or new.score is not distinct from old.score then
        return new;
    end if;

    select module.course_id
    into v_course_id
    from public.module
    where module.id = new.module_id;

    if v_course_id is null then
        return new;
    end if;

    select enrollment.id
    into v_enrollment_id
    from public.enrollment enrollment
    where enrollment.user_id = new.user_id
      and enrollment.course_id = v_course_id
      and enrollment.completed_at is null
    order by enrollment.attempt_number desc
    limit 1
    for update;

    if v_enrollment_id is null
       or not exists (
           select 1
           from public.lesson lesson
           join public.module module on module.id = lesson.module_id
           where module.course_id = v_course_id
       )
       or exists (
           select 1
           from public.lesson lesson
           join public.module module on module.id = lesson.module_id
           left join public.lesson_progress progress
             on progress.lesson_id = lesson.id
            and progress.user_id = new.user_id
            and progress.completed_at is not null
           where module.course_id = v_course_id
             and progress.id is null
       )
       or exists (
           select 1
           from public.quizzes quiz
           join public.lesson lesson on lesson.id = quiz.lesson_id
           join public.module module on module.id = lesson.module_id
           where module.course_id = v_course_id
             and not exists (
                 select 1
                 from public.quiz_table attempt
                 where attempt.quiz_id = quiz.id
                   and attempt.user_id = new.user_id
                   and attempt.is_passed
             )
       )
       or exists (
           select 1
           from public.assignment assignment
           join public.module module on module.id = assignment.module_id
           where module.course_id = v_course_id
             and not exists (
                 select 1
                 from public.assignment_upload submission
                 where submission.assignment_id = assignment.id
                   and submission.user_id = new.user_id
                   and submission.score is not null
                   and assignment.total_score > 0
                   and submission.score * 100
                       >= assignment.total_score * assignment.pass_mark
             )
       ) then
        return new;
    end if;

    update public.enrollment
    set completed_at = pg_catalog.now()::text
    where id = v_enrollment_id;

    return new;
end;
$$;

drop trigger if exists complete_lms_enrollment_after_assignment_grade
    on public.assignment_upload;
create trigger complete_lms_enrollment_after_assignment_grade
after update of score on public.assignment_upload
for each row
when (new.score is not null and new.score is distinct from old.score)
execute function public.complete_lms_enrollment_after_assignment_grade();

revoke all on function public.complete_lms_enrollment_after_assignment_grade()
    from public, anon, authenticated;
