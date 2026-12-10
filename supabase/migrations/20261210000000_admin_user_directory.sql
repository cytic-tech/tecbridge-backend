create or replace function public.is_lms_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.users as profile
        where profile.id = (select auth.uid())
          and lower(profile.role) = 'admin'
    );
$$;

revoke all on function public.is_lms_admin() from public, anon, authenticated;
grant execute on function public.is_lms_admin() to authenticated;

drop policy if exists "Admins can read user profiles" on public.users;
create policy "Admins can read user profiles"
on public.users for select to authenticated
using (public.is_lms_admin());
