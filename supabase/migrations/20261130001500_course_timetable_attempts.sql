alter table public.course
    add column timeframe_days integer not null default 30,
    add column weekly_plan jsonb not null default '[]'::jsonb,
    add constraint course_timeframe_days_valid check (timeframe_days between 1 and 3650),
    add constraint course_weekly_plan_array check (jsonb_typeof(weekly_plan) = 'array');

alter table public.enrollment
    drop constraint enrollment_user_id_course_id_key,
    add column attempt_number integer not null default 1,
    add column starts_at timestamptz not null default now(),
    add column timeframe_days integer not null default 30,
    add column weekly_plan_snapshot jsonb not null default '[]'::jsonb,
    add column expires_at timestamptz,
    add column progress_snapshot jsonb not null default '[]'::jsonb;

update public.enrollment e
set starts_at = now(),
    timeframe_days = c.timeframe_days,
    weekly_plan_snapshot = c.weekly_plan,
    expires_at = now() + pg_catalog.make_interval(days => c.timeframe_days * 2)
from public.course c
where c.id = e.course_id;

alter table public.enrollment
    alter column expires_at set not null,
    add constraint enrollment_attempt_number_valid check (attempt_number > 0),
    add constraint enrollment_timeframe_days_valid check (timeframe_days between 1 and 3650),
    add constraint enrollment_weekly_plan_snapshot_array
        check (jsonb_typeof(weekly_plan_snapshot) = 'array'),
    add constraint enrollment_progress_snapshot_array
        check (jsonb_typeof(progress_snapshot) = 'array'),
    add constraint enrollment_user_course_attempt_key
        unique (user_id, course_id, attempt_number);

create table public.enrollment_weekly_task_progress (
    id uuid primary key default gen_random_uuid(),
    enrollment_id uuid not null references public.enrollment (id) on delete cascade,
    user_id uuid not null references public.users (id) on delete cascade,
    task_id uuid not null,
    completed_at timestamptz not null default now(),
    unique (enrollment_id, task_id)
);

alter table public.enrollment_weekly_task_progress enable row level security;
revoke all on public.enrollment_weekly_task_progress from public, anon, authenticated;
grant select on public.enrollment_weekly_task_progress to authenticated;

drop policy if exists "Students and course staff read weekly task progress"
    on public.enrollment_weekly_task_progress;
create policy "Students read own weekly task progress"
on public.enrollment_weekly_task_progress for select to authenticated
using (user_id = (select auth.uid()));

create or replace function public.has_lms_enrollment_access(
    p_course_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.enrollment e
        where e.user_id = (select auth.uid())
          and e.course_id = p_course_id
          and (e.completed_at is not null or e.expires_at > pg_catalog.now())
    );
$$;

create or replace function public.has_active_lms_enrollment(
    p_course_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.enrollment e
        where e.user_id = (select auth.uid())
          and e.course_id = p_course_id
          and e.completed_at is null
          and e.expires_at > pg_catalog.now()
    );
$$;

revoke all on function public.has_lms_enrollment_access(uuid)
    from public, anon, authenticated;
revoke all on function public.has_active_lms_enrollment(uuid)
    from public, anon, authenticated;
grant execute on function public.has_lms_enrollment_access(uuid)
    to authenticated;
grant execute on function public.has_active_lms_enrollment(uuid)
    to authenticated;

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
              public.is_lms_staff(c.id)
              or public.has_lms_enrollment_access(c.id)
              or (
                  c.status = 'Published'
                  and (
                      (select auth.uid()) is null
                      or not exists (
                          select 1
                          from public.enrollment e
                          where e.user_id = (select auth.uid())
                            and e.course_id = c.id
                      )
                  )
              )
          )
    );
$$;

drop policy if exists "Enrolled students create lesson comments" on public.comments;
create policy "Enrolled students create lesson comments"
on public.comments for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1
        from public.lesson l
        join public.module m on m.id = l.module_id
        where l.id = lesson_id
          and public.has_active_lms_enrollment(m.course_id)
    )
);

drop policy if exists "Enrolled students submit assignment uploads" on public.assignment_upload;
create policy "Enrolled students submit assignment uploads"
on public.assignment_upload for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1
        from public.module m
        where m.id = module_id
          and public.has_active_lms_enrollment(m.course_id)
    )
);

drop policy if exists "Enrolled students and course staff read resources" on storage.objects;
create policy "Enrolled students and course staff read resources"
on storage.objects for select to authenticated
using (
    bucket_id = 'Resources'
    and array_length(storage.foldername(name), 1) = 2
    and exists (
        select 1
        from public.module m
        where m.id::text = (storage.foldername(name))[2]
          and m.course_id::text = (storage.foldername(name))[1]
          and (
              public.is_lms_staff(m.course_id)
              or public.has_lms_enrollment_access(m.course_id)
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
    v_enrollment_id uuid;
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
    if v_user_id is null or not exists (
        select 1 from public.users u
        where u.id = v_user_id and lower(u.role) = 'student'
    ) then
        raise exception 'Student authentication is required' using errcode = '42501';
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

revoke all on function public.create_lms_enrollment(uuid) from public, anon, authenticated;
grant execute on function public.create_lms_enrollment(uuid) to authenticated;
revoke insert on public.enrollment from authenticated;

create or replace function public.set_lms_weekly_task_progress(
    p_enrollment_id uuid,
    p_task_id uuid,
    p_completed boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_enrollment public.enrollment%rowtype;
    v_completed_at timestamptz;
begin
    if (select auth.uid()) is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;
    if p_completed is null then
        raise exception 'completed must be a boolean' using errcode = '22023';
    end if;

    select * into v_enrollment
    from public.enrollment e
    where e.id = p_enrollment_id
      and e.user_id = (select auth.uid())
    for update;
    if not found then
        raise exception 'Enrollment not found' using errcode = 'P0002';
    end if;
    if v_enrollment.completed_at is null
       and v_enrollment.expires_at <= pg_catalog.now() then
        raise exception 'This enrollment has expired' using errcode = '42501';
    end if;
    if not exists (
        select 1
        from pg_catalog.jsonb_array_elements(v_enrollment.weekly_plan_snapshot)
            as weeks(week)
        cross join lateral pg_catalog.jsonb_array_elements(
            coalesce(weeks.week -> 'tasks', '[]'::jsonb)
        ) as tasks(task)
        where tasks.task ->> 'id' = p_task_id::text
    ) then
        raise exception 'Task does not belong to this enrollment plan'
            using errcode = '22023';
    end if;

    if p_completed then
        insert into public.enrollment_weekly_task_progress (
            enrollment_id, user_id, task_id, completed_at
        )
        values (
            v_enrollment.id, v_enrollment.user_id, p_task_id, pg_catalog.now()
        )
        on conflict (enrollment_id, task_id)
        do update set completed_at = excluded.completed_at
        returning completed_at into v_completed_at;
    else
        delete from public.enrollment_weekly_task_progress
        where enrollment_id = v_enrollment.id and task_id = p_task_id;
    end if;

    return pg_catalog.jsonb_build_object(
        'enrollment_id', v_enrollment.id,
        'task_id', p_task_id,
        'completed', p_completed,
        'completed_at', v_completed_at
    );
end;
$$;

revoke all on function public.set_lms_weekly_task_progress(uuid, uuid, boolean)
    from public, anon, authenticated;
grant execute on function public.set_lms_weekly_task_progress(uuid, uuid, boolean)
    to authenticated;

create or replace function public.prevent_expired_lms_quiz_attempt()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_course_id uuid;
begin
    select m.course_id into v_course_id
    from public.quizzes q
    join public.lesson l on l.id = q.lesson_id
    join public.module m on m.id = l.module_id
    where q.id = new.quiz_id;
    if new.user_id is distinct from (select auth.uid())
       or not public.has_active_lms_enrollment(v_course_id) then
        raise exception 'An active course enrollment is required'
            using errcode = '42501';
    end if;
    return new;
end;
$$;

revoke all on function public.prevent_expired_lms_quiz_attempt()
    from public, anon, authenticated;

drop trigger if exists quiz_attempt_requires_active_enrollment on public.quiz_table;
create trigger quiz_attempt_requires_active_enrollment
before insert on public.quiz_table
for each row
execute function public.prevent_expired_lms_quiz_attempt();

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
        e.id,
        e.user_id,
        e.course_id,
        e.created_at,
        student.avatar,
        student.first_name,
        student.second_name,
        student.email,
        c.title as course_title,
        coalesce(progress.percent_complete, 0)::integer as progress
    from (
        select distinct on (user_id, course_id) *
        from public.enrollment
        order by user_id, course_id, attempt_number desc
    ) e
    join public.course c on c.id = e.course_id
    join public.users student on student.id = e.user_id
    cross join public.users caller
    left join lateral (
        select case
            when count(l.id) = 0 then 0
            else floor(
                count(*) filter (where lp.completed_at is not null) * 100.0
                / count(l.id)
            )
        end as percent_complete
        from public.module m
        join public.lesson l on l.module_id = m.id
        left join public.lesson_progress lp
            on lp.lesson_id = l.id
           and lp.user_id = e.user_id
        where m.course_id = e.course_id
    ) progress on true
    where caller.id = (select auth.uid())
      and (
          lower(caller.role) = 'admin'
          or (
              lower(caller.role) = 'tutor'
              and c.instructor_id = (select auth.uid())
          )
      )
    order by e.created_at desc;
$$;

revoke all on function public.get_tutor_student_enrollments()
    from public, anon, authenticated;
grant execute on function public.get_tutor_student_enrollments()
    to authenticated;
