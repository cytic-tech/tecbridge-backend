create table public.client_error_reports (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.users (id) on delete cascade,
    application text not null
        check (application in ('student', 'tutor', 'admin')),
    message text not null
        check (length(message) between 1 and 2000),
    stack text
        check (stack is null or length(stack) <= 6000),
    pathname text not null
        check (length(pathname) between 1 and 300 and left(pathname, 1) = '/'),
    status text not null default 'new'
        check (status in ('new', 'triaged', 'resolved')),
    created_at timestamptz not null default now()
);

create index client_error_reports_created_at_idx
    on public.client_error_reports (created_at desc);
create index client_error_reports_status_created_at_idx
    on public.client_error_reports (status, created_at desc);

alter table public.client_error_reports enable row level security;
revoke all on public.client_error_reports from public, anon, authenticated;
grant insert, select on public.client_error_reports to authenticated;

create policy client_error_reports_insert_own
    on public.client_error_reports
    for insert
    to authenticated
    with check (user_id = (select auth.uid()));

create policy client_error_reports_read_own_or_admin
    on public.client_error_reports
    for select
    to authenticated
    using (
        user_id = (select auth.uid())
        or exists (
            select 1
            from public.users u
            where u.id = (select auth.uid())
              and lower(u.role) = 'admin'
        )
    );
