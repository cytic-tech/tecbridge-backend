grant usage on schema public to anon, authenticated;
grant select on table public.users, public.course to anon, authenticated;

alter table public.users enable row level security;
alter table public.course enable row level security;

drop policy if exists "Users can read their own profile" on public.users;
create policy "Users can read their own profile"
on public.users for select to authenticated
using (id = (select auth.uid()));

drop policy if exists "Published courses are readable" on public.course;
create policy "Published courses are readable"
on public.course for select to anon, authenticated
using (
    status = 'Published'
    or instructor_id = (select auth.uid())
    or exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid()) and lower(profile.role) = 'admin'
    )
);
