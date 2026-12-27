create or replace function public.require_admin_course_approval()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    requesting_role text;
begin
    select lower(profile.role)
    into requesting_role
    from public.users as profile
    where profile.id = (select auth.uid());

    if new.status = 'Published'
       and (tg_op = 'INSERT' or old.status is distinct from 'Published')
       and coalesce((select auth.role()), '') <> 'service_role'
       and requesting_role is distinct from 'admin' then
        raise exception using
            errcode = '42501',
            message = 'Only an admin can publish a course. Tutors must submit it for approval.';
    end if;

    return new;
end;
$$;

drop trigger if exists require_admin_course_approval on public.course;
create trigger require_admin_course_approval
before insert or update of status on public.course
for each row
execute function public.require_admin_course_approval();
