alter table public.course
    drop constraint if exists course_status_check;

alter table public.course
    add constraint course_status_check
    check (status in ('Draft', 'Pending Approval', 'Published', 'Cancelled'));
