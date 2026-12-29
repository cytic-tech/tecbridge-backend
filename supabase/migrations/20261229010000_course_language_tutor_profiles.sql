alter table public.course
    add column if not exists language text;

update public.course
set language = 'English'
where language is null or pg_catalog.btrim(language) = '';

alter table public.course
    alter column language set default 'English',
    alter column language set not null;

alter table public.users
    add column if not exists area_of_expertise text not null default '',
    add column if not exists academic_credentials text not null default '',
    add column if not exists cv_url text;

update public.users profile
set first_name = case
        when pg_catalog.btrim(coalesce(profile.first_name, '')) = ''
        then pg_catalog.substr(pg_catalog.btrim(coalesce(auth_user.raw_user_meta_data ->> 'first_name', '')), 1, 100)
        else profile.first_name end,
    second_name = case
        when pg_catalog.btrim(coalesce(profile.second_name, '')) = ''
        then pg_catalog.substr(pg_catalog.btrim(coalesce(auth_user.raw_user_meta_data ->> 'second_name', '')), 1, 100)
        else profile.second_name end,
    bio = case
        when pg_catalog.btrim(coalesce(profile.bio, '')) = ''
        then pg_catalog.substr(pg_catalog.btrim(coalesce(auth_user.raw_user_meta_data ->> 'bio', '')), 1, 5000)
        else profile.bio end,
    area_of_expertise = case
        when pg_catalog.btrim(coalesce(profile.area_of_expertise, '')) = ''
        then pg_catalog.substr(pg_catalog.btrim(coalesce(auth_user.raw_user_meta_data ->> 'area_of_expertise', '')), 1, 2000)
        else profile.area_of_expertise end,
    academic_credentials = case
        when pg_catalog.btrim(coalesce(profile.academic_credentials, '')) = ''
        then pg_catalog.substr(pg_catalog.btrim(coalesce(auth_user.raw_user_meta_data ->> 'academic_credentials', '')), 1, 4000)
        else profile.academic_credentials end
from auth.users auth_user
where auth_user.id = profile.id
  and pg_catalog.lower(profile.role) = 'tutor';

create or replace function public.update_own_tutor_profile(p_profile jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_profile public.users%rowtype;
    v_key text;
    v_value text;
begin
    if v_user_id is null or not exists (
        select 1
        from public.users profile
        where profile.id = v_user_id
          and pg_catalog.lower(profile.role) = 'tutor'
    ) then
        raise exception 'Tutor role required' using errcode = '42501';
    end if;
    if p_profile is null
       or pg_catalog.jsonb_typeof(p_profile) is distinct from 'object' then
        raise exception 'Tutor profile must be a JSON object'
            using errcode = '22023';
    end if;
    if not (p_profile ?| array[
           'first_name', 'second_name', 'bio', 'area_of_expertise',
           'academic_credentials', 'cv_url'
       ])
       or exists (
           select 1
           from pg_catalog.jsonb_object_keys(p_profile) supplied(key)
           where supplied.key not in (
               'first_name', 'second_name', 'bio', 'area_of_expertise',
               'academic_credentials', 'cv_url'
           )
       ) then
        raise exception 'Unsupported tutor profile fields' using errcode = '22023';
    end if;

    for v_key, v_value in
        select supplied.key, supplied.value #>> '{}'
        from pg_catalog.jsonb_each(p_profile) supplied(key, value)
    loop
        if pg_catalog.jsonb_typeof(p_profile -> v_key) is distinct from 'string' then
            raise exception 'Tutor profile fields must be strings'
                using errcode = '22023';
        end if;
        if pg_catalog.length(v_value) > (case v_key
            when 'first_name' then 100
            when 'second_name' then 100
            when 'bio' then 5000
            when 'area_of_expertise' then 2000
            when 'academic_credentials' then 4000
            when 'cv_url' then 2048
        end) then
            raise exception 'Tutor profile field exceeds its maximum length'
                using errcode = '22023';
        end if;
        if v_key = 'cv_url' and v_value <> ''
           and v_value !~ '^https://[^[:space:]]+$' then
            raise exception 'CV URL must use HTTPS' using errcode = '22023';
        end if;
    end loop;

    update public.users profile
    set first_name = case when p_profile ? 'first_name'
            then pg_catalog.btrim(p_profile ->> 'first_name') else profile.first_name end,
        second_name = case when p_profile ? 'second_name'
            then pg_catalog.btrim(p_profile ->> 'second_name') else profile.second_name end,
        bio = case when p_profile ? 'bio'
            then pg_catalog.btrim(p_profile ->> 'bio') else profile.bio end,
        area_of_expertise = case when p_profile ? 'area_of_expertise'
            then pg_catalog.btrim(p_profile ->> 'area_of_expertise')
            else profile.area_of_expertise end,
        academic_credentials = case when p_profile ? 'academic_credentials'
            then pg_catalog.btrim(p_profile ->> 'academic_credentials')
            else profile.academic_credentials end,
        cv_url = case when p_profile ? 'cv_url'
            then nullif(pg_catalog.btrim(p_profile ->> 'cv_url'), '')
            else profile.cv_url end,
        updated_at = pg_catalog.now()
    where profile.id = v_user_id
    returning * into v_profile;

    return pg_catalog.jsonb_build_object(
        'id', v_profile.id,
        'first_name', v_profile.first_name,
        'second_name', v_profile.second_name,
        'bio', v_profile.bio,
        'area_of_expertise', v_profile.area_of_expertise,
        'academic_credentials', v_profile.academic_credentials,
        'cv_url', v_profile.cv_url
    );
end;
$$;

revoke all on function public.update_own_tutor_profile(jsonb)
    from public, anon, authenticated;
grant execute on function public.update_own_tutor_profile(jsonb)
    to authenticated;

create or replace function public.get_current_lms_profile()
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
    select pg_catalog.jsonb_build_object(
        'id', profile.id,
        'first_name', profile.first_name,
        'second_name', profile.second_name,
        'email', profile.email,
        'phone', profile.phone,
        'country', profile.country,
        'socials', profile.socials,
        'role', profile.role,
        'avatar', profile.avatar,
        'bio', profile.bio,
        'area_of_expertise', profile.area_of_expertise,
        'academic_credentials', profile.academic_credentials,
        'cv_url', profile.cv_url,
        'admin_signup_status', profile.admin_signup_status
    )
    from public.users profile
    where profile.id = (select auth.uid());
$$;

revoke all on function public.get_current_lms_profile()
    from public, anon, authenticated;
grant execute on function public.get_current_lms_profile()
    to authenticated;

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
        profile.avatar,
        profile.country,
        profile.socials,
        profile.bio,
        profile.area_of_expertise,
        profile.academic_credentials
    from public.course course
    join public.users profile on profile.id = course.instructor_id
    where course.id = p_course_id
      and course.status = 'Published';
$$;

revoke all on function public.get_public_course_instructor(uuid)
    from public, anon, authenticated;
grant execute on function public.get_public_course_instructor(uuid)
    to anon, authenticated;

create function public.get_public_course_instructor_profiles(p_course_ids uuid[])
returns table (
    course_id uuid,
    id uuid,
    first_name text,
    second_name text,
    full_name text
)
language sql
stable
security definer
set search_path = ''
as $$
    select
        course.id,
        profile.id,
        profile.first_name,
        profile.second_name,
        nullif(pg_catalog.btrim(
            pg_catalog.concat_ws(' ', profile.first_name, profile.second_name)
        ), '')
    from public.course course
    join public.users profile on profile.id = course.instructor_id
    where course.id = any(p_course_ids)
      and course.status = 'Published';
$$;

revoke all on function public.get_public_course_instructor_profiles(uuid[])
    from public, anon, authenticated;
grant execute on function public.get_public_course_instructor_profiles(uuid[])
    to anon, authenticated;

insert into storage.buckets (
    id, name, public, file_size_limit, allowed_mime_types
)
values (
    'Tutor_CVs',
    'Tutor_CVs',
    false,
    10485760,
    array['application/pdf']
)
on conflict (id) do nothing;

drop policy if exists "Tutors upload own CVs" on storage.objects;
create policy "Tutors upload own CVs"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'Tutor_CVs'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and exists (
        select 1
        from public.users profile
        where profile.id = (select auth.uid())
          and pg_catalog.lower(profile.role) = 'tutor'
    )
);

drop policy if exists "Tutors delete own CVs" on storage.objects;
create policy "Tutors delete own CVs"
on storage.objects for delete to authenticated
using (
    bucket_id = 'Tutor_CVs'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and exists (
        select 1
        from public.users profile
        where profile.id = (select auth.uid())
          and pg_catalog.lower(profile.role) = 'tutor'
    )
);
