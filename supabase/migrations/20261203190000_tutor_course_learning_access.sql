drop policy if exists "Enrolled students and course staff read resources"
    on storage.objects;
drop policy if exists "Course learners read resources" on storage.objects;
create policy "Course learners read resources"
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
              or public.has_lms_enrollment_access(m.course_id)
              or exists (
                  select 1
                  from public.course c
                  join public.users profile
                    on profile.id = (select auth.uid())
                  where c.id = m.course_id
                    and c.status = 'Published'
                    and lower(profile.role) = 'tutor'
              )
          )
    )
);
