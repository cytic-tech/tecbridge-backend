do $$
begin
    if not exists (select 1 from storage.buckets where id = 'Profile_Images') then
        raise exception 'Supabase Storage bucket Profile_Images must exist.';
    end if;
    if not exists (select 1 from storage.buckets where id = 'Resources') then
        raise exception 'Supabase Storage bucket Resources must exist.';
    end if;
end;
$$;

update storage.buckets
set public = true,
    file_size_limit = 5242880,
    allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp']
where id = 'Profile_Images';

update storage.buckets
set public = false,
    file_size_limit = 104857600,
    allowed_mime_types = array[
        'image/jpeg',
        'image/png',
        'image/webp',
        'application/pdf',
        'application/vnd.ms-powerpoint',
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'audio/mpeg',
        'video/mp4'
    ]
where id = 'Resources';

drop policy if exists "Users upload own profile images" on storage.objects;
create policy "Users upload own profile images"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'Profile_Images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
);

drop policy if exists "Users delete own profile images" on storage.objects;
create policy "Users delete own profile images"
on storage.objects for delete to authenticated
using (
    bucket_id = 'Profile_Images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
);

drop policy if exists "Course staff upload resources" on storage.objects;
create policy "Course staff upload resources"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'Resources'
    and array_length(storage.foldername(name), 1) = 2
    and exists (
        select 1
        from public.module m
        where m.id::text = (storage.foldername(name))[2]
          and m.course_id::text = (storage.foldername(name))[1]
          and public.is_lms_staff(m.course_id)
    )
);

drop policy if exists "Course staff delete resources" on storage.objects;
create policy "Course staff delete resources"
on storage.objects for delete to authenticated
using (
    bucket_id = 'Resources'
    and array_length(storage.foldername(name), 1) = 2
    and exists (
        select 1
        from public.module m
        where m.id::text = (storage.foldername(name))[2]
          and m.course_id::text = (storage.foldername(name))[1]
          and public.is_lms_staff(m.course_id)
    )
);

drop policy if exists "Enrolled students and course staff read resources" on storage.objects;
create policy "Enrolled students and course staff read resources"
on storage.objects for select to authenticated
using (
    bucket_id = 'Resources'
    and array_length(storage.foldername(name), 1) = 2
    and exists (
        select 1
        from public.module m
        where m.id::text = (storage.foldername(name))[2]
          and m.course_id::text = (storage.foldername(name))[1]
          and (
              public.is_lms_staff(m.course_id)
              or exists (
                  select 1
                  from public.enrollment e
                  where e.course_id = m.course_id
                    and e.user_id = (select auth.uid())
              )
          )
    )
);

create or replace function public.set_own_profile_avatar(p_avatar_url text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
    if auth.uid() is null then
        raise exception 'Authentication is required.'
            using errcode = '42501';
    end if;
    if p_avatar_url is null or length(p_avatar_url) > 2048 then
        raise exception 'Avatar URL must be at most 2048 characters.'
            using errcode = '22023';
    end if;

    update public.users
    set avatar = p_avatar_url
    where id = (select auth.uid());

    if not found then
        raise exception 'Profile not found.'
            using errcode = 'P0002';
    end if;
end;
$$;

revoke all on function public.set_own_profile_avatar(text) from public, anon, authenticated;
grant execute on function public.set_own_profile_avatar(text) to authenticated;
