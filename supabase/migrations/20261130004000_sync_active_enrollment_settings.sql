update public.enrollment e
set timeframe_days = c.timeframe_days,
    expires_at = e.starts_at
        + pg_catalog.make_interval(days => c.timeframe_days * 2)
from public.course c
where c.id = e.course_id
  and e.completed_at is null
  and e.expires_at > pg_catalog.now()
  and e.timeframe_days is distinct from c.timeframe_days;

update public.enrollment e
set weekly_plan_snapshot = c.weekly_plan
from public.course c
where c.id = e.course_id
  and e.completed_at is null
  and e.expires_at > pg_catalog.now()
  and e.weekly_plan_snapshot = '[]'::jsonb
  and c.weekly_plan <> '[]'::jsonb;

create or replace function public.sync_active_lms_enrollment_course_settings()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    if new.timeframe_days is distinct from old.timeframe_days then
        update public.enrollment e
        set timeframe_days = new.timeframe_days,
            expires_at = e.starts_at
                + pg_catalog.make_interval(days => new.timeframe_days * 2)
        where e.course_id = new.id
          and e.completed_at is null
          and e.expires_at > pg_catalog.now();
    end if;

    if new.weekly_plan is distinct from old.weekly_plan
       and new.weekly_plan <> '[]'::jsonb then
        update public.enrollment e
        set weekly_plan_snapshot = new.weekly_plan
        where e.course_id = new.id
          and e.completed_at is null
          and e.expires_at > pg_catalog.now()
          and e.weekly_plan_snapshot = '[]'::jsonb;
    end if;

    return new;
end;
$$;

revoke all on function public.sync_active_lms_enrollment_course_settings()
    from public, anon, authenticated;

create trigger sync_active_lms_enrollment_course_settings
after update of timeframe_days, weekly_plan on public.course
for each row
when (
    old.timeframe_days is distinct from new.timeframe_days
    or old.weekly_plan is distinct from new.weekly_plan
)
execute function public.sync_active_lms_enrollment_course_settings();
