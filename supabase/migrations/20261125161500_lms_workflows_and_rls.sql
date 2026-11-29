-- Enable role-scoped access for the LMS workflows on an existing initial schema.
-- Run after 20261125134000_initial_techbridge_lms.sql.

create or replace function public.is_lms_staff(p_course_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.course c
        join public.users u on u.id = (select auth.uid())
        where c.id = p_course_id
          and (
              lower(u.role) = 'admin'
              or (lower(u.role) = 'tutor' and c.instructor_id = (select auth.uid()))
          )
    );
$$;

create or replace function public.can_access_lms_course(p_course_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.course c
        where c.id = p_course_id
          and (
              c.status = 'Published'
              or public.is_lms_staff(c.id)
              or exists (
                  select 1
                  from public.enrollment e
                  where e.course_id = c.id
                    and e.user_id = (select auth.uid())
              )
          )
    );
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
        select 1 from public.lesson l
        join public.module m on m.id = l.module_id
        where m.course_id = p_course_id
    )
    and not exists (
        select 1
        from public.lesson l
        join public.module m on m.id = l.module_id
        left join public.lesson_progress p
          on p.lesson_id = l.id
         and p.user_id = p_user_id
         and p.completed_at is not null
        where m.course_id = p_course_id and p.id is null
    );
end;
$$;

revoke all on function public.is_lms_staff(uuid) from public, anon, authenticated;
revoke all on function public.can_access_lms_course(uuid) from public, anon, authenticated;
revoke all on function public.is_lms_course_complete(uuid, uuid) from public, anon, authenticated;
grant execute on function public.is_lms_staff(uuid) to anon, authenticated;
grant execute on function public.can_access_lms_course(uuid) to anon, authenticated;
grant execute on function public.is_lms_course_complete(uuid, uuid) to authenticated;

drop policy if exists "Published courses are readable" on public.course;
create policy "Published courses are readable"
on public.course for select to anon, authenticated
using (
    status = 'Published'
    or instructor_id = (select auth.uid())
    or exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid()) and lower(profile.role) = 'admin'
    )
    or exists (
        select 1 from public.enrollment e
        where e.course_id = course.id and e.user_id = (select auth.uid())
    )
);

grant select on public.categories to anon, authenticated;
grant insert, update, delete on public.categories to authenticated;
grant select, insert, update, delete on
    public.module,
    public.lesson,
    public.quizzes,
    public.question,
    public.assignment,
    public.certificate,
    public.forums,
    public.discussions,
    public.posts,
    public.comments,
    public.assignment_upload
to authenticated;
grant select on public.lesson_progress, public.quiz_table, public.xp_events to authenticated;
revoke update on public.assignment_upload from anon, authenticated;
grant update (score, xp_value) on public.assignment_upload to authenticated;
grant select, insert, update, delete on
    public.module,
    public.lesson,
    public.quizzes,
    public.question,
    public.assignment,
    public.forums,
    public.discussions,
    public.posts,
    public.comments
to anon;
revoke all on public.answer_options from anon, authenticated;

drop policy if exists "Categories are readable" on public.categories;
create policy "Categories are readable"
on public.categories for select to anon, authenticated using (true);
drop policy if exists "Admins manage categories" on public.categories;
create policy "Admins manage categories"
on public.categories for all to authenticated
using (exists (
    select 1 from public.users u
    where u.id = (select auth.uid()) and lower(u.role) = 'admin'
))
with check (exists (
    select 1 from public.users u
    where u.id = (select auth.uid()) and lower(u.role) = 'admin'
));

drop policy if exists "Course participants read modules" on public.module;
create policy "Course participants read modules"
on public.module for select to anon, authenticated
using (public.can_access_lms_course(course_id));
drop policy if exists "Course staff manage modules" on public.module;
create policy "Course staff manage modules"
on public.module for all to authenticated
using (public.is_lms_staff(course_id))
with check (public.is_lms_staff(course_id));

drop policy if exists "Course participants read lessons" on public.lesson;
create policy "Course participants read lessons"
on public.lesson for select to anon, authenticated
using (exists (
    select 1 from public.module m
    where m.id = module_id and public.can_access_lms_course(m.course_id)
));
drop policy if exists "Course staff manage lessons" on public.lesson;
create policy "Course staff manage lessons"
on public.lesson for all to authenticated
using (exists (
    select 1 from public.module m
    where m.id = module_id and public.is_lms_staff(m.course_id)
))
with check (exists (
    select 1 from public.module m
    where m.id = module_id and public.is_lms_staff(m.course_id)
));

drop policy if exists "Course participants read quizzes" on public.quizzes;
create policy "Course participants read quizzes"
on public.quizzes for select to anon, authenticated
using (exists (
    select 1 from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = lesson_id and public.can_access_lms_course(m.course_id)
));
drop policy if exists "Course staff manage quizzes" on public.quizzes;
create policy "Course staff manage quizzes"
on public.quizzes for all to authenticated
using (exists (
    select 1 from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = lesson_id and public.is_lms_staff(m.course_id)
))
with check (exists (
    select 1 from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = lesson_id and public.is_lms_staff(m.course_id)
));

drop policy if exists "Course participants read questions" on public.question;
create policy "Course participants read questions"
on public.question for select to anon, authenticated
using (exists (
    select 1 from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = quizzes_id and public.can_access_lms_course(m.course_id)
));
drop policy if exists "Course staff manage questions" on public.question;
create policy "Course staff manage questions"
on public.question for all to authenticated
using (exists (
    select 1 from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = quizzes_id and public.is_lms_staff(m.course_id)
))
with check (exists (
    select 1 from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = quizzes_id and public.is_lms_staff(m.course_id)
));

drop policy if exists "Course staff manage answer options" on public.answer_options;
create policy "Course staff manage answer options"
on public.answer_options for all to authenticated
using (exists (
    select 1 from public.question question_row
    join public.quizzes q on q.id = question_row.quizzes_id
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where question_row.id = question_id and public.is_lms_staff(m.course_id)
))
with check (exists (
    select 1 from public.question question_row
    join public.quizzes q on q.id = question_row.quizzes_id
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where question_row.id = question_id and public.is_lms_staff(m.course_id)
));

drop policy if exists "Course staff manage assignments" on public.assignment;
create policy "Course staff manage assignments"
on public.assignment for all to authenticated
using (exists (
    select 1 from public.module m
    where m.id = module_id and public.is_lms_staff(m.course_id)
))
with check (exists (
    select 1 from public.module m
    where m.id = module_id and public.is_lms_staff(m.course_id)
));
drop policy if exists "Enrolled students read assignments" on public.assignment;
create policy "Enrolled students read assignments"
on public.assignment for select to authenticated
using (exists (
    select 1 from public.module m
    where m.id = module_id and public.can_access_lms_course(m.course_id)
));

drop policy if exists "Students and course staff read enrollments" on public.enrollment;
create policy "Students and course staff read enrollments"
on public.enrollment for select to authenticated
using (
    user_id = (select auth.uid())
    or public.is_lms_staff(course_id)
);

drop policy if exists "Students and course staff read lesson progress" on public.lesson_progress;
create policy "Students and course staff read lesson progress"
on public.lesson_progress for select to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.lesson l
        join public.module m on m.id = l.module_id
        where l.id = lesson_id and public.is_lms_staff(m.course_id)
    )
);
drop policy if exists "Students and course staff read quiz attempts" on public.quiz_table;
create policy "Students and course staff read quiz attempts"
on public.quiz_table for select to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.quizzes q
        join public.lesson l on l.id = q.lesson_id
        join public.module m on m.id = l.module_id
        where q.id = quiz_id and public.is_lms_staff(m.course_id)
    )
);
drop policy if exists "Students and course staff read certificates" on public.certificate;
create policy "Students and course staff read certificates"
on public.certificate for select to authenticated
using (user_id = (select auth.uid()) or public.is_lms_staff(course_id));
drop policy if exists "Staff issue certificates for completed courses" on public.certificate;
create policy "Staff issue certificates for completed courses"
on public.certificate for insert to authenticated
with check (
    public.is_lms_staff(course_id)
    and public.is_lms_course_complete(user_id, course_id)
);

drop policy if exists "Course participants read forums" on public.forums;
create policy "Course participants read forums"
on public.forums for select to anon, authenticated
using (public.can_access_lms_course(course_id));
drop policy if exists "Course staff manage forums" on public.forums;
create policy "Course staff manage forums"
on public.forums for all to authenticated
using (public.is_lms_staff(course_id))
with check (public.is_lms_staff(course_id));

drop policy if exists "Course participants read discussions" on public.discussions;
create policy "Course participants read discussions"
on public.discussions for select to anon, authenticated
using (exists (
    select 1 from public.forums f
    where f.id = forum_id and public.can_access_lms_course(f.course_id)
));
drop policy if exists "Participants create discussions" on public.discussions;
create policy "Participants create discussions"
on public.discussions for insert to authenticated
with check (
    created_by = (select auth.uid())
    and exists (
        select 1 from public.forums f
        where f.id = forum_id and public.can_access_lms_course(f.course_id)
    )
);
drop policy if exists "Authors and course staff update discussions" on public.discussions;
create policy "Authors and course staff update discussions"
on public.discussions for update to authenticated
using (
    created_by = (select auth.uid())
    or exists (
        select 1 from public.forums f
        where f.id = forum_id and public.is_lms_staff(f.course_id)
    )
)
with check (
    created_by = (select auth.uid())
    or exists (
        select 1 from public.forums f
        where f.id = forum_id and public.is_lms_staff(f.course_id)
    )
);
drop policy if exists "Authors and course staff delete discussions" on public.discussions;
create policy "Authors and course staff delete discussions"
on public.discussions for delete to authenticated
using (
    created_by = (select auth.uid())
    or exists (
        select 1 from public.forums f
        where f.id = forum_id and public.is_lms_staff(f.course_id)
    )
);

drop policy if exists "Course participants read posts" on public.posts;
create policy "Course participants read posts"
on public.posts for select to anon, authenticated
using (exists (
    select 1 from public.discussions d
    join public.forums f on f.id = d.forum_id
    where d.id = discussion_id and public.can_access_lms_course(f.course_id)
));
drop policy if exists "Participants create own posts" on public.posts;
create policy "Participants create own posts"
on public.posts for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1 from public.discussions d
        join public.forums f on f.id = d.forum_id
        where d.id = discussion_id and public.can_access_lms_course(f.course_id)
    )
);
drop policy if exists "Authors and course staff update posts" on public.posts;
create policy "Authors and course staff update posts"
on public.posts for update to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.discussions d
        join public.forums f on f.id = d.forum_id
        where d.id = discussion_id and public.is_lms_staff(f.course_id)
    )
)
with check (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.discussions d
        join public.forums f on f.id = d.forum_id
        where d.id = discussion_id and public.is_lms_staff(f.course_id)
    )
);
drop policy if exists "Authors and course staff delete posts" on public.posts;
create policy "Authors and course staff delete posts"
on public.posts for delete to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.discussions d
        join public.forums f on f.id = d.forum_id
        where d.id = discussion_id and public.is_lms_staff(f.course_id)
    )
);

drop policy if exists "Course participants read lesson comments" on public.comments;
create policy "Course participants read lesson comments"
on public.comments for select to anon, authenticated
using (exists (
    select 1 from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = lesson_id and public.can_access_lms_course(m.course_id)
));
drop policy if exists "Enrolled students create lesson comments" on public.comments;
create policy "Enrolled students create lesson comments"
on public.comments for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1 from public.lesson l
        join public.module m on m.id = l.module_id
        join public.enrollment e on e.course_id = m.course_id
        where l.id = lesson_id and e.user_id = (select auth.uid())
    )
);
drop policy if exists "Authors and course staff update comments" on public.comments;
create policy "Authors and course staff update comments"
on public.comments for update to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.lesson l
        join public.module m on m.id = l.module_id
        where l.id = lesson_id and public.is_lms_staff(m.course_id)
    )
)
with check (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.lesson l
        join public.module m on m.id = l.module_id
        where l.id = lesson_id and public.is_lms_staff(m.course_id)
    )
);
drop policy if exists "Authors and course staff delete comments" on public.comments;
create policy "Authors and course staff delete comments"
on public.comments for delete to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.lesson l
        join public.module m on m.id = l.module_id
        where l.id = lesson_id and public.is_lms_staff(m.course_id)
    )
);

drop policy if exists "Students and course staff read assignment uploads" on public.assignment_upload;
create policy "Students and course staff read assignment uploads"
on public.assignment_upload for select to authenticated
using (
    user_id = (select auth.uid())
    or exists (
        select 1 from public.module m
        where m.id = module_id and public.is_lms_staff(m.course_id)
    )
);
drop policy if exists "Enrolled students submit assignment uploads" on public.assignment_upload;
create policy "Enrolled students submit assignment uploads"
on public.assignment_upload for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1 from public.module m
        join public.enrollment e on e.course_id = m.course_id
        where m.id = module_id and e.user_id = (select auth.uid())
    )
);
drop policy if exists "Course staff grade assignment uploads" on public.assignment_upload;
create policy "Course staff grade assignment uploads"
on public.assignment_upload for update to authenticated
using (exists (
    select 1 from public.module m
    where m.id = module_id and public.is_lms_staff(m.course_id)
))
with check (exists (
    select 1 from public.module m
    where m.id = module_id and public.is_lms_staff(m.course_id)
));

drop policy if exists "Users read own or course XP events" on public.xp_events;
create policy "Users read own or course XP events"
on public.xp_events for select to authenticated
using (
    user_id = (select auth.uid())
    or (
        source_id is not null
        and (
            (source_type = 'lesson' and exists (
                select 1 from public.lesson l
                join public.module m on m.id = l.module_id
                where l.id = source_id and public.is_lms_staff(m.course_id)
            ))
            or (source_type = 'quiz' and exists (
                select 1 from public.quizzes q
                join public.lesson l on l.id = q.lesson_id
                join public.module m on m.id = l.module_id
                where q.id = source_id and public.is_lms_staff(m.course_id)
            ))
            or (source_type = 'assignment' and exists (
                select 1 from public.assignment_upload upload_row
                join public.module m on m.id = upload_row.module_id
                where upload_row.id = source_id and public.is_lms_staff(m.course_id)
            ))
        )
    )
);
create or replace function public.complete_lms_lesson(p_lesson_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course_id uuid;
    v_xp integer;
    v_progress public.lesson_progress%rowtype;
    v_was_complete boolean;
begin
    if v_user_id is null or not exists (
        select 1 from public.users u
        where u.id = v_user_id and lower(u.role) = 'student'
    ) then
        raise exception 'Student authentication is required' using errcode = '42501';
    end if;

    select m.course_id, l.xp_value into v_course_id, v_xp
    from public.lesson l
    join public.module m on m.id = l.module_id
    where l.id = p_lesson_id;
    if v_course_id is null then
        raise exception 'Lesson not found' using errcode = 'P0002';
    end if;
    if not exists (
        select 1 from public.enrollment e
        where e.user_id = v_user_id and e.course_id = v_course_id
    ) then
        raise exception 'Enrollment is required' using errcode = '42501';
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
        where user_id = v_user_id and course_id = v_course_id;
    end if;
    return pg_catalog.to_jsonb(v_progress);
end;
$$;

create or replace function public.save_lms_answer_options(
    p_question_id uuid,
    p_answers jsonb,
    p_correct_answer text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_course_id uuid;
    v_options public.answer_options%rowtype;
begin
    select m.course_id into v_course_id
    from public.question question_row
    join public.quizzes q on q.id = question_row.quizzes_id
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where question_row.id = p_question_id;
    if v_course_id is null or not public.is_lms_staff(v_course_id) then
        raise exception 'Question not found or inaccessible' using errcode = '42501';
    end if;
    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(p_question_id::text),
        pg_catalog.hashtext('lms-answer-options')
    );
    if p_answers is null
       or pg_catalog.jsonb_typeof(p_answers) is distinct from 'array'
       or pg_catalog.jsonb_array_length(p_answers) = 0
       or p_correct_answer is null
       or not (p_answers @> pg_catalog.jsonb_build_array(p_correct_answer)) then
        raise exception 'Correct answer must be one of the answer options' using errcode = '22023';
    end if;
    select * into v_options
    from public.answer_options answer_row
    where answer_row.question_id = p_question_id
    limit 1
    for update;
    if found then
        update public.answer_options
        set answers = p_answers,
            correct_answer = p_correct_answer
        where id = v_options.id
        returning * into v_options;
    else
        insert into public.answer_options (question_id, answers, correct_answer)
        values (p_question_id, p_answers, p_correct_answer)
        returning * into v_options;
    end if;
    return pg_catalog.jsonb_build_object(
        'id', v_options.id,
        'question_id', v_options.question_id,
        'answers', v_options.answers
    );
end;
$$;

create or replace function public.get_lms_quiz_questions(p_quiz_id uuid)
returns table (
    id uuid,
    question text,
    question_no integer,
    answers jsonb,
    correct_answer text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_course_id uuid;
    v_is_staff boolean;
begin
    select m.course_id into v_course_id
    from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = p_quiz_id;
    if v_course_id is null or not public.can_access_lms_course(v_course_id) then
        raise exception 'Quiz not found or inaccessible' using errcode = '42501';
    end if;
    v_is_staff := public.is_lms_staff(v_course_id);
    return query
    select question_row.id,
           question_row.question,
           question_row.question_no,
           options.answers,
           case when v_is_staff then options.correct_answer else null end
    from public.question question_row
    left join public.answer_options options on options.question_id = question_row.id
    where question_row.quizzes_id = p_quiz_id
    order by question_row.question_no;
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
    if v_user_id is null or not exists (
        select 1 from public.users u
        where u.id = v_user_id and lower(u.role) = 'student'
    ) then
        raise exception 'Student authentication is required' using errcode = '42501';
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
    if not exists (
        select 1 from public.enrollment e
        where e.user_id = v_user_id and e.course_id = v_course_id
    ) then
        raise exception 'Enrollment is required' using errcode = '42501';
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

create or replace function public.grade_lms_assignment_submission(
    p_submission_id uuid,
    p_score integer,
    p_xp_value integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_submission public.assignment_upload%rowtype;
    v_student_id uuid;
    v_total_score integer;
    v_course_id uuid;
begin
    select upload_row.user_id, m.course_id, a.total_score
    into v_student_id, v_course_id, v_total_score
    from public.assignment_upload upload_row
    join public.module m on m.id = upload_row.module_id
    left join public.assignment a on a.id = upload_row.assignment_id
    where upload_row.id = p_submission_id
    for update of upload_row;
    if not found then
        raise exception 'Assignment submission not found' using errcode = 'P0002';
    end if;
    if v_user_id is null or not public.is_lms_staff(v_course_id) then
        raise exception 'Course staff access is required' using errcode = '42501';
    end if;
    if p_score < 0
       or (v_total_score is not null and p_score > v_total_score)
       or p_xp_value is null
       or p_xp_value < 0 then
        raise exception 'Invalid assignment score or XP value' using errcode = '22023';
    end if;

    update public.assignment_upload
    set score = p_score, xp_value = p_xp_value
    where id = p_submission_id
    returning * into v_submission;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_student_id::text),
        pg_catalog.hashtext(p_submission_id::text)
    );
    if exists (
        select 1 from public.xp_events x
        where x.user_id = v_student_id
          and x.source_type = 'assignment'
          and x.source_id = p_submission_id
    ) then
        update public.xp_events
        set points = p_xp_value
        where user_id = v_student_id
          and source_type = 'assignment'
          and source_id = p_submission_id;
    elsif p_xp_value > 0 then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (v_student_id, 'assignment', p_submission_id, p_xp_value);
    end if;
    return pg_catalog.to_jsonb(v_submission);
end;
$$;

revoke all on function public.complete_lms_lesson(uuid) from public, anon;
revoke all on function public.save_lms_answer_options(uuid, jsonb, text) from public, anon;
revoke all on function public.get_lms_quiz_questions(uuid) from public;
revoke all on function public.submit_lms_quiz_attempt(uuid, jsonb) from public, anon;
revoke all on function public.grade_lms_assignment_submission(uuid, integer, integer) from public, anon;
grant execute on function public.complete_lms_lesson(uuid) to authenticated;
grant execute on function public.save_lms_answer_options(uuid, jsonb, text) to authenticated;
grant execute on function public.get_lms_quiz_questions(uuid) to anon, authenticated;
grant execute on function public.submit_lms_quiz_attempt(uuid, jsonb) to authenticated;
grant execute on function public.grade_lms_assignment_submission(uuid, integer, integer) to authenticated;
