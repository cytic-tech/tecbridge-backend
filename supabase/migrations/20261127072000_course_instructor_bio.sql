alter table public.users
    add column if not exists bio text not null default '';

drop function if exists public.get_public_course_instructor(uuid);
create function public.get_public_course_instructor(p_course_id uuid)
returns table (
    id uuid,
    first_name text,
    second_name text,
    avatar varchar,
    country text,
    socials jsonb,
    bio text
)
language sql
stable
security definer
set search_path = ''
as $$
    select u.id, u.first_name, u.second_name, u.avatar, u.country, u.socials, u.bio
    from public.course c
    join public.users u on u.id = c.instructor_id
    where c.id = p_course_id
      and c.status = 'Published';
$$;

revoke all on function public.get_public_course_instructor(uuid) from public, anon, authenticated;
grant execute on function public.get_public_course_instructor(uuid) to anon, authenticated;
