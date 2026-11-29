grant usage on schema public to anon, authenticated;
grant select on table public.categories to anon, authenticated;

alter table public.categories enable row level security;

drop policy if exists "Categories are readable" on public.categories;
create policy "Categories are readable"
on public.categories for select to anon, authenticated
using (true);
