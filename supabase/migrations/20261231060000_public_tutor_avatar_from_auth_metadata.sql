begin;

drop function if exists public.get_public_course_instructor(uuid);

create function public.get_public_course_instructor(p_course_id uuid)
returns table (
    id uuid,
    first_name text,
    second_name text,
    full_name text,
    avatar varchar,
    country text,
    socials jsonb,
    bio text,
    area_of_expertise text,
    academic_credentials text
)
language sql
stable
security definer
set search_path = ''
as $$
    select
        profile.id,
        profile.first_name,
        profile.second_name,
        nullif(pg_catalog.btrim(
            pg_catalog.concat_ws(' ', profile.first_name, profile.second_name)
        ), ''),
        coalesce(
            nullif(pg_catalog.btrim(auth_user.raw_user_meta_data ->> 'avatar_url'), ''),
            nullif(pg_catalog.btrim(auth_user.raw_user_meta_data ->> 'picture'), ''),
            nullif(pg_catalog.btrim(profile.avatar), '')
        )::varchar,
        profile.country,
        profile.socials,
        profile.bio,
        profile.area_of_expertise,
        profile.academic_credentials
    from public.course course
    join public.users profile on profile.id = course.instructor_id
    left join auth.users auth_user on auth_user.id = profile.id
    where course.id = p_course_id
      and course.status = 'Published';
$$;

revoke all on function public.get_public_course_instructor(uuid)
    from public, anon, authenticated;
grant execute on function public.get_public_course_instructor(uuid)
    to anon, authenticated;

commit;
