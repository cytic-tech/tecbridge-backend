alter table public.course
    drop constraint if exists course_level_check,
    add constraint course_level_check
        check (level in ('General', 'Fundamental', 'Intermediate', 'Advanced'));

create table public.course_rating (
    id uuid primary key default gen_random_uuid(),
    course_id uuid not null references public.course (id) on delete cascade,
    user_id uuid not null references public.users (id) on delete cascade,
    rating integer not null check (rating between 1 and 5),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (course_id, user_id)
);

create index course_rating_course_id_idx on public.course_rating (course_id);
alter table public.course_rating enable row level security;
revoke all on public.course_rating from public, anon, authenticated;
grant select, insert, update on public.course_rating to authenticated;

create policy "Students can read their own course ratings"
on public.course_rating for select to authenticated
using (user_id = (select auth.uid()));

create policy "Enrolled students can submit their own ratings"
on public.course_rating for insert to authenticated
with check (
    user_id = (select auth.uid())
    and exists (
        select 1
        from public.enrollment e
        where e.user_id = (select auth.uid())
          and e.course_id = course_rating.course_id
          and (
              e.completed_at is not null
              or e.expires_at > pg_catalog.now()
          )
    )
);

create policy "Students can update their own course rating"
on public.course_rating for update to authenticated
using (user_id = (select auth.uid()))
with check (
    user_id = (select auth.uid())
    and exists (
        select 1
        from public.enrollment e
        where e.user_id = (select auth.uid())
          and e.course_id = course_rating.course_id
          and (
              e.completed_at is not null
              or e.expires_at > pg_catalog.now()
          )
    )
);

create function public.get_course_rating_summaries(p_course_ids uuid[])
returns table (course_id uuid, avg_rating numeric, total_reviews bigint)
language sql
stable
security definer
set search_path = ''
as $$
    select
        rating.course_id,
        pg_catalog.round(pg_catalog.avg(rating.rating)::numeric, 1),
        pg_catalog.count(*)
    from public.course_rating rating
    where rating.course_id = any(p_course_ids)
    group by rating.course_id;
$$;

revoke all on function public.get_course_rating_summaries(uuid[])
    from public, anon, authenticated;
grant execute on function public.get_course_rating_summaries(uuid[])
    to anon, authenticated;

create trigger set_course_rating_updated_at
before update on public.course_rating
for each row execute function public.set_updated_at();
