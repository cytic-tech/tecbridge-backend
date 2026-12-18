alter table public.assignment
    add column if not exists pass_mark integer not null default 50;

alter table public.assignment
    drop constraint if exists assignment_pass_mark_check;

alter table public.assignment
    add constraint assignment_pass_mark_check
    check (pass_mark between 0 and 100);
