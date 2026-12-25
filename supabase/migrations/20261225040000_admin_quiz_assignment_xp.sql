alter table public.lms_xp_settings
    drop constraint if exists lms_xp_settings_action_check;

alter table public.lms_xp_settings
    add constraint lms_xp_settings_action_check check (
        action in (
            'lesson_completion',
            'course_completion',
            'discussion_post',
            'lesson_comment',
            'assignment_review',
            'quiz_completion'
        )
    );

insert into public.lms_xp_settings (action, points)
values ('quiz_completion', 0)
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
        'assignment_review',
        'quiz_completion'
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
        raise exception 'All six supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    if (select count(*) from pg_catalog.jsonb_object_keys(p_settings)) <> 6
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
        raise exception 'All six supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    for v_action, v_value in
        select supplied.action, supplied.value
        from pg_catalog.jsonb_each(p_settings) as supplied(action, value)
    loop
        if pg_catalog.jsonb_typeof(v_value) is distinct from 'number'
           or (v_value #>> '{}') !~ '^(0|[1-9][0-9]*)$'
           or (v_value #>> '{}')::numeric > 10000 then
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
    set xp_value = (p_settings ->> 'lesson_completion')::integer
    where xp_value is distinct from (p_settings ->> 'lesson_completion')::integer;

    update public.quizzes
    set xp_value = (p_settings ->> 'quiz_completion')::integer
    where xp_value is distinct from (p_settings ->> 'quiz_completion')::integer;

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
