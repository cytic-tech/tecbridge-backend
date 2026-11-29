create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    insert into public.users (id, first_name, second_name, email, role)
    values (
        new.id,
        coalesce(new.raw_user_meta_data ->> 'first_name', ''),
        coalesce(new.raw_user_meta_data ->> 'second_name', ''),
        new.email,
        case lower(coalesce(new.raw_user_meta_data ->> 'role', ''))
            when 'tutor' then 'Tutor'
            else 'Student'
        end
    )
    on conflict (id) do nothing;
    return new;
end;
$$;

revoke all on function public.handle_new_auth_user() from public, anon, authenticated;

grant usage on schema public to anon, authenticated;
grant select on table public.users, public.course to anon, authenticated;
