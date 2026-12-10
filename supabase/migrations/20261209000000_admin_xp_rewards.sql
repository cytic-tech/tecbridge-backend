create table public.lms_xp_settings (
    action text primary key check (
        action in (
            'lesson_completion',
            'course_completion',
            'discussion_post',
            'lesson_comment'
        )
    ),
    points integer not null check (points between 0 and 10000),
    updated_at timestamptz not null default pg_catalog.now(),
    updated_by uuid references public.users (id) on delete set null
);

insert into public.lms_xp_settings (action, points)
values
    ('lesson_completion', 5),
    ('course_completion', 20),
    ('discussion_post', 2),
    ('lesson_comment', 2)
on conflict (action) do nothing;

alter table public.lms_xp_settings enable row level security;
revoke all on public.lms_xp_settings from public, anon, authenticated;

update public.lesson
set xp_value = (
    select settings.points
    from public.lms_xp_settings settings
    where settings.action = 'lesson_completion'
);

create or replace function public.get_admin_lms_xp_settings()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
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
        'lesson_comment'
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
        raise exception 'All four supported XP actions must be supplied'
            using errcode = '22023';
    end if;

    if (select count(*) from pg_catalog.jsonb_object_keys(p_settings)) <> 4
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
        raise exception 'All four supported XP actions must be supplied'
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

create or replace function public.apply_lms_lesson_xp_setting()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    select settings.points into new.xp_value
    from public.lms_xp_settings settings
    where settings.action = 'lesson_completion';
    return new;
end;
$$;

create trigger apply_lms_lesson_xp_setting
before insert or update of xp_value on public.lesson
for each row execute function public.apply_lms_lesson_xp_setting();

create or replace function public.award_lms_action_xp()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_action text;
    v_user_id uuid;
    v_source_id uuid;
    v_points integer;
begin
    if tg_table_name = 'posts' then
        v_action := 'discussion_post';
        v_user_id := new.user_id;
        v_source_id := new.id;
    elsif tg_table_name = 'comments' then
        v_action := 'lesson_comment';
        v_user_id := new.user_id;
        v_source_id := new.id;
    else
        return new;
    end if;

    select settings.points into v_points
    from public.lms_xp_settings settings
    where settings.action = v_action;

    if coalesce(v_points, 0) > 0 then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (v_user_id, v_action, v_source_id, v_points);
    end if;
    return new;
end;
$$;

create trigger award_lms_discussion_post_xp
after insert on public.posts
for each row execute function public.award_lms_action_xp();

create trigger award_lms_lesson_comment_xp
after insert on public.comments
for each row execute function public.award_lms_action_xp();

create or replace function public.award_lms_course_completion_xp()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_points integer;
begin
    if old.completed_at is not null or new.completed_at is null then
        return new;
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(new.user_id::text),
        pg_catalog.hashtext('course_completion:' || new.course_id::text)
    );

    select settings.points into v_points
    from public.lms_xp_settings settings
    where settings.action = 'course_completion';

    if coalesce(v_points, 0) > 0 and not exists (
        select 1
        from public.xp_events event
        where event.user_id = new.user_id
          and event.source_type = 'course_completion'
          and event.source_id = new.course_id
    ) then
        insert into public.xp_events (user_id, source_type, source_id, points)
        values (new.user_id, 'course_completion', new.course_id, v_points);
    end if;

    return new;
end;
$$;

create trigger award_lms_course_completion_xp
after update of completed_at on public.enrollment
for each row execute function public.award_lms_course_completion_xp();

revoke all on function public.get_admin_lms_xp_settings()
    from public, anon, authenticated;
revoke all on function public.update_admin_lms_xp_settings(jsonb)
    from public, anon, authenticated;
revoke all on function public.apply_lms_lesson_xp_setting()
    from public, anon, authenticated;
revoke all on function public.award_lms_action_xp()
    from public, anon, authenticated;
revoke all on function public.award_lms_course_completion_xp()
    from public, anon, authenticated;
grant execute on function public.get_admin_lms_xp_settings()
    to authenticated;
grant execute on function public.update_admin_lms_xp_settings(jsonb)
    to authenticated;
