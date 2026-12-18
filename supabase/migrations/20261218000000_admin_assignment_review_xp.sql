alter table public.assignment
    add column if not exists title text not null default 'Assignment';

alter table public.lms_xp_settings
    drop constraint lms_xp_settings_action_check;

alter table public.lms_xp_settings
    add constraint lms_xp_settings_action_check check (
        action in (
            'lesson_completion',
            'course_completion',
            'discussion_post',
            'lesson_comment',
            'assignment_review'
        )
    );

insert into public.lms_xp_settings (action, points)
values ('assignment_review', 0)
on conflict (action) do nothing;

create or replace function public.update_admin_lms_xp_settings(p_settings jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_expected_actions text[] := array[
        'lesson_completion',
        'course_completion',
        'discussion_post',
        'lesson_comment',
        'assignment_review'
    ];
    v_action text;
    v_value jsonb;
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

    if p_settings is null
       or pg_catalog.jsonb_typeof(p_settings) is distinct from 'object' then
        raise exception 'All five supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    if (select count(*) from pg_catalog.jsonb_object_keys(p_settings)) <> 5
       or exists (
           select 1
           from pg_catalog.jsonb_object_keys(p_settings) supplied(action)
           where not (supplied.action = any(v_expected_actions))
       )
       or exists (
           select 1
           from pg_catalog.unnest(v_expected_actions) expected(action)
           where not (p_settings ? expected.action)
       ) then
        raise exception 'All five supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    for v_action, v_value in
        select supplied.action, supplied.value
        from pg_catalog.jsonb_each(p_settings) as supplied(action, value)
    loop
        if pg_catalog.jsonb_typeof(v_value) is distinct from 'number' then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
        if (v_value #>> '{}') !~ '^(0|[1-9][0-9]*)$' then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
        if (v_value #>> '{}')::numeric > 10000 then
            raise exception 'XP values must be integers between 0 and 10000'
                using errcode = '22023';
        end if;
    end loop;

    insert into public.lms_xp_settings (action, points, updated_at, updated_by)
    select supplied.action, (supplied.value #>> '{}')::integer, pg_catalog.now(), v_caller_id
    from pg_catalog.jsonb_each(p_settings) as supplied(action, value)
    on conflict (action) do update
    set points = excluded.points,
        updated_at = excluded.updated_at,
        updated_by = excluded.updated_by;

    update public.lesson
    set xp_value = (p_settings ->> 'lesson_completion')::integer;

    select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
            'action', settings.action,
            'points', settings.points
        )
        order by settings.action
    )
    into v_results
    from public.lms_xp_settings settings;

    return pg_catalog.jsonb_build_object(
        'results', coalesce(v_results, '[]'::jsonb)
    );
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
    select m.course_id, assignment.total_score, coalesce(settings.points, 0)
    into v_course_id, v_total_score, v_xp_value
    from public.module m
    left join public.assignment assignment on assignment.id = v_submission.assignment_id
    left join public.lms_xp_settings settings on settings.action = 'assignment_review'
    where m.id = v_submission.module_id;
    if v_user_id is null or not public.is_lms_staff(v_course_id) then
        raise exception 'Course staff access is required' using errcode = '42501';
    end if;

    if p_score is null
       or p_score < 0
       or (v_total_score is not null and p_score > v_total_score) then
        raise exception 'Invalid assignment score' using errcode = '22023';
    end if;
    v_score := p_score;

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
