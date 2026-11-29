grant usage on schema public to anon, authenticated;
grant select on table public.categories to anon, authenticated;
grant insert, update, delete on table public.categories to authenticated;

alter table public.categories enable row level security;

drop policy if exists "Categories are readable" on public.categories;
create policy "Categories are readable"
on public.categories for select to anon, authenticated
using (true);

drop policy if exists "Admins manage categories" on public.categories;
create policy "Admins manage categories"
on public.categories for all to authenticated
using (
    exists (
        select 1 from public.users u
        where u.id = (select auth.uid()) and lower(u.role) = 'admin'
    )
)
with check (
    exists (
        select 1 from public.users u
        where u.id = (select auth.uid()) and lower(u.role) = 'admin'
    )
);
