create or replace function public.create_forum_for_new_course()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    insert into public.forums (course_id)
    values (new.id)
    on conflict (course_id) do nothing;
    return new;
end;
$$;

revoke all on function public.create_forum_for_new_course() from public, anon, authenticated;

drop trigger if exists course_create_forum on public.course;
create trigger course_create_forum
after insert on public.course
for each row
execute function public.create_forum_for_new_course();

insert into public.forums (course_id)
select c.id
from public.course c
on conflict (course_id) do nothing;
