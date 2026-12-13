create or replace function public.get_current_lms_profile()
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
    select pg_catalog.jsonb_build_object(
        'id', u.id,
        'first_name', u.first_name,
        'second_name', u.second_name,
        'email', u.email,
        'phone', u.phone,
        'country', u.country,
        'socials', u.socials,
        'role', u.role,
        'avatar', u.avatar,
        'bio', u.bio
    )
    from public.users u
    where u.id = (select auth.uid());
$$;

revoke all on function public.get_current_lms_profile() from public, anon, authenticated;
grant execute on function public.get_current_lms_profile() to authenticated;

with duplicate_xp_events as (
    select
        id,
        user_id,
        source_type,
        source_id,
        max(points) over (
            partition by user_id, source_type, source_id
        ) as canonical_points,
        pg_catalog.row_number() over (
            partition by user_id, source_type, source_id
            order by id
        ) as event_rank
    from public.xp_events
    where source_type is not null and source_id is not null
)
update public.xp_events event
set points = duplicate_xp_events.canonical_points
from duplicate_xp_events
where event.id = duplicate_xp_events.id
  and duplicate_xp_events.event_rank = 1
  and exists (
      select 1
      from duplicate_xp_events duplicate
      where duplicate.event_rank > 1
        and duplicate.user_id = event.user_id
        and duplicate.source_id = event.source_id
        and duplicate.source_type = event.source_type
  );

with duplicate_xp_events as (
    select
        id,
        pg_catalog.row_number() over (
            partition by user_id, source_type, source_id
            order by id
        ) as event_rank
    from public.xp_events
    where source_type is not null and source_id is not null
)
delete from public.xp_events event
using duplicate_xp_events
where event.id = duplicate_xp_events.id
  and duplicate_xp_events.event_rank > 1;

create unique index xp_events_source_unique_idx
    on public.xp_events (user_id, source_type, source_id)
    where source_type is not null and source_id is not null;

insert into public.xp_events (user_id, source_type, source_id, points)
select enrollment.user_id,
       'course_completion',
       enrollment.course_id,
       settings.points
from public.enrollment enrollment
join public.lms_xp_settings settings
  on settings.action = 'course_completion'
where enrollment.completed_at is not null
  and settings.points > 0
group by enrollment.user_id, enrollment.course_id, settings.points
on conflict (user_id, source_type, source_id)
    where source_type is not null and source_id is not null
do nothing;

create index if not exists users_role_created_at_idx
    on public.users (lower(role), created_at desc);
create index if not exists enrollment_course_attempt_user_idx
    on public.enrollment (course_id, attempt_number desc, user_id);
create index if not exists quiz_table_quiz_taken_at_idx
    on public.quiz_table (quiz_id, taken_at desc);
create index if not exists assignment_upload_pending_module_idx
    on public.assignment_upload (module_id, created_at)
    where score is null;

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
    v_score integer;
    v_xp_value integer;
begin
    select upload_row.*
    into v_submission
    from public.assignment_upload upload_row
    where upload_row.id = p_submission_id
    for update;
    if not found then
        raise exception 'Assignment submission not found' using errcode = 'P0002';
    end if;
    v_student_id := v_submission.user_id;
    select m.course_id, assignment.total_score
    into v_course_id, v_total_score
    from public.module m
    left join public.assignment assignment on assignment.id = v_submission.assignment_id
    where m.id = v_submission.module_id;
    if v_user_id is null or not public.is_lms_staff(v_course_id) then
        raise exception 'Course staff access is required' using errcode = '42501';
    end if;

    v_score := coalesce(p_score, v_submission.score);
    v_xp_value := coalesce(p_xp_value, v_submission.xp_value, 0);
    if (p_score is not null and p_score < 0)
       or (v_score is not null and v_total_score is not null and v_score > v_total_score)
       or v_xp_value < 0 then
        raise exception 'Invalid assignment score or XP value' using errcode = '22023';
    end if;

    update public.assignment_upload
    set score = v_score, xp_value = v_xp_value
    where id = p_submission_id
    returning * into v_submission;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_student_id::text),
        pg_catalog.hashtext(p_submission_id::text)
    );
    if v_xp_value > 0 then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (v_student_id, 'assignment', p_submission_id, v_xp_value)
        on conflict (user_id, source_type, source_id)
            where source_type is not null and source_id is not null
        do update set points = excluded.points;
    else
        update public.xp_events
        set points = 0
        where user_id = v_student_id
          and source_type = 'assignment'
          and source_id = p_submission_id;
    end if;
    return pg_catalog.to_jsonb(v_submission);
end;
$$;

revoke all on function public.grade_lms_assignment_submission(uuid, integer, integer)
    from public, anon, authenticated;
grant execute on function public.grade_lms_assignment_submission(uuid, integer, integer)
    to authenticated;

create or replace function public.get_lms_xp_summary(
    p_limit integer default 1000,
    p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_role text;
    v_total_points bigint;
    v_total_events bigint;
    v_results jsonb;
begin
    select pg_catalog.lower(profile.role)
    into v_role
    from public.users profile
    where profile.id = v_user_id;

    if v_user_id is null or v_role not in ('student', 'tutor', 'admin') then
        raise exception 'Authenticated LMS user required' using errcode = '42501';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 1000
       or p_offset is null or p_offset < 0 or p_offset > 100000 then
        raise exception 'Invalid XP history pagination' using errcode = '22023';
    end if;

    select coalesce(sum(event.points), 0), count(*)
    into v_total_points, v_total_events
    from public.xp_events event
    where event.user_id = v_user_id;

    select coalesce(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'id', page.id,
                'user_id', page.user_id,
                'source_type', page.source_type,
                'source_id', page.source_id,
                'points', page.points
            )
            order by page.id desc
        ),
        '[]'::jsonb
    )
    into v_results
    from (
        select event.id, event.user_id, event.source_type, event.source_id, event.points
        from public.xp_events event
        where event.user_id = v_user_id
        order by event.id desc
        limit p_limit offset p_offset
    ) page;

    return pg_catalog.jsonb_build_object(
        'results', v_results,
        'total_points', v_total_points,
        'total_events', v_total_events,
        'limit', p_limit,
        'offset', p_offset
    );
end;
$$;

revoke all on function public.get_lms_xp_summary(integer, integer)
    from public, anon, authenticated;
grant execute on function public.get_lms_xp_summary(integer, integer)
    to authenticated;
