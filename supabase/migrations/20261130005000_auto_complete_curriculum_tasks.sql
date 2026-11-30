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
    v_available_week integer;
    v_task jsonb;
    v_task_week integer;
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

    v_available_week := greatest(
        1,
        floor(
            extract(epoch from (pg_catalog.now() - v_enrollment.starts_at)) / 604800
        )::integer + 1
    );
    select
        tasks.task,
        (weeks.week ->> 'week_number')::integer
    into v_task, v_task_week
    from pg_catalog.jsonb_array_elements(v_enrollment.weekly_plan_snapshot)
        as weeks(week)
    cross join lateral pg_catalog.jsonb_array_elements(
        coalesce(weeks.week -> 'tasks', '[]'::jsonb)
    ) as tasks(task)
    where tasks.task ->> 'id' = p_task_id::text
    limit 1;
    if not found then
        raise exception 'Task does not belong to this enrollment plan'
            using errcode = '22023';
    end if;
    if v_task_week is null then
        raise exception 'Task has an invalid weekly plan week'
            using errcode = '22023';
    end if;
    if v_task_week > v_available_week then
        raise exception 'This weekly task is not available yet'
            using errcode = '42501';
    end if;
    if v_task ? 'module_id' or v_task ? 'lesson_id' then
        raise exception 'Curriculum-linked weekly tasks are completed automatically'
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
