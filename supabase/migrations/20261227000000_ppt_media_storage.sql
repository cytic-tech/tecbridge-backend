insert into storage.buckets (
    id,
    name,
    public,
    file_size_limit,
    allowed_mime_types
)
values (
    'media',
    'media',
    true,
    104857600,
    array[
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'application/vnd.ms-powerpoint',
        'application/pdf',
        'audio/mpeg',
        'audio/wav',
        'audio/x-wav',
        'video/mp4',
        'video/webm',
        'image/jpeg',
        'image/png',
        'image/webp'
    ]
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "LMS staff upload media" on storage.objects;
create policy "LMS staff upload media"
on storage.objects for insert to authenticated
with check (
    bucket_id = 'media'
    and exists (
        select 1
        from public.users u
        where u.id = (select auth.uid())
          and lower(u.role) in ('admin', 'tutor')
    )
);

drop policy if exists "LMS staff update media" on storage.objects;
create policy "LMS staff update media"
on storage.objects for update to authenticated
using (
    bucket_id = 'media'
    and exists (
        select 1
        from public.users u
        where u.id = (select auth.uid())
          and lower(u.role) in ('admin', 'tutor')
    )
)
with check (
    bucket_id = 'media'
    and exists (
        select 1
        from public.users u
        where u.id = (select auth.uid())
          and lower(u.role) in ('admin', 'tutor')
    )
);

drop policy if exists "Public read media" on storage.objects;
create policy "Public read media"
on storage.objects for select to public
using (bucket_id = 'media');

drop policy if exists "LMS staff delete media" on storage.objects;
create policy "LMS staff delete media"
on storage.objects for delete to authenticated
using (
    bucket_id = 'media'
    and exists (
        select 1
        from public.users u
        where u.id = (select auth.uid())
          and lower(u.role) in ('admin', 'tutor')
    )
);
