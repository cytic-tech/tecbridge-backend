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

drop policy if exists "Tutor and Admin upload staged course thumbnails" on storage.objects;
create policy "Tutor and Admin upload staged course thumbnails"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'Course_Thumbnails'
    and storage.foldername(name) = array['courses', 'thumbnails']
    and exists (
        select 1
        from public.users u
        where u.id = (select auth.uid())
          and lower(u.role) in ('tutor', 'admin')
    )
);
