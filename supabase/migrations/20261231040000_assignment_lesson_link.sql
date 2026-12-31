alter table public.assignment
    add column if not exists lesson_id uuid
        references public.lesson (id) on delete set null;

create index if not exists assignment_lesson_id_idx
    on public.assignment (lesson_id)
    where lesson_id is not null;

create or replace function public.validate_assignment_lesson_module()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    if new.lesson_id is not null
       and not exists (
           select 1
           from public.lesson
           where id = new.lesson_id
             and module_id = new.module_id
       ) then
        raise exception using
            errcode = '23514',
            message = 'Assignment lesson must belong to its module.';
    end if;

    return new;
end;
$$;

drop trigger if exists validate_assignment_lesson_module
    on public.assignment;
create trigger validate_assignment_lesson_module
before insert or update of lesson_id, module_id
on public.assignment
for each row
execute function public.validate_assignment_lesson_module();

revoke all on function public.validate_assignment_lesson_module()
    from public, anon, authenticated;
