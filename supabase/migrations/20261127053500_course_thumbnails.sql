alter table public.course
    add column if not exists thumbnail_url text;

insert into storage.buckets (
    id,
    name,
    public,
    file_size_limit,
    allowed_mime_types
)
values (
    'Course_Thumbnails',
    'Course_Thumbnails',
    true,
    5242880,
    array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Course staff upload course thumbnails" on storage.objects;
create policy "Course staff upload course thumbnails"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'Course_Thumbnails'
    and array_length(storage.foldername(name), 1) = 1
    and exists (
        select 1
        from public.course c
        where c.id::text = (storage.foldername(name))[1]
          and public.is_lms_staff(c.id)
    )
);

drop policy if exists "Course staff delete course thumbnails" on storage.objects;
create policy "Course staff delete course thumbnails"
on storage.objects for delete to authenticated
using (
    bucket_id = 'Course_Thumbnails'
    and array_length(storage.foldername(name), 1) = 1
    and exists (
        select 1
        from public.course c
        where c.id::text = (storage.foldername(name))[1]
          and public.is_lms_staff(c.id)
    )
);
