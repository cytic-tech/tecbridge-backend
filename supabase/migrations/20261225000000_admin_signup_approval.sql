alter table public.users
    add column admin_signup_status text not null default 'not_requested'
        check (admin_signup_status in ('not_requested', 'pending', 'approved'));

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_admin_signup boolean;
begin
    v_admin_signup := pg_catalog.lower(pg_catalog.btrim(
        coalesce(new.raw_user_meta_data ->> 'role', '')
    )) = 'admin';
    insert into public.users (
        id, first_name, second_name, email, role, admin_signup_status
    )
    values (
        new.id,
        coalesce(new.raw_user_meta_data ->> 'first_name', ''),
        coalesce(new.raw_user_meta_data ->> 'second_name', ''),
        new.email,
        case
            when v_admin_signup then 'Student'
            when pg_catalog.lower(coalesce(new.raw_user_meta_data ->> 'role', '')) = 'tutor'
                then 'Tutor'
            else 'Student'
        end,
        case when v_admin_signup then 'pending' else 'not_requested' end
    )
    on conflict (id) do nothing;
    return new;
end;
$$;

revoke all on function public.handle_new_auth_user()
    from public, anon, authenticated;

create or replace function public.get_current_lms_profile()
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
    select pg_catalog.jsonb_build_object(
        'id', u.id,
        'first_name', u.first_name,
        'second_name', u.second_name,
        'email', u.email,
        'phone', u.phone,
        'country', u.country,
        'socials', u.socials,
        'role', u.role,
        'avatar', u.avatar,
        'bio', u.bio,
        'admin_signup_status', u.admin_signup_status
    )
    from public.users u
    where u.id = (select auth.uid());
$$;

revoke all on function public.get_current_lms_profile()
    from public, anon, authenticated;
grant execute on function public.get_current_lms_profile() to authenticated;

create or replace function public.approve_admin_signup_request(p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor_id uuid := (select auth.uid());
    v_target public.users%rowtype;
begin
    if v_actor_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_actor_id
          and pg_catalog.lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_user_id is null then
        raise exception 'User ID is required' using errcode = '22023';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext('admin_user_role_change'),
        0
    );
    if not exists (
        select 1
        from public.users u
        where u.id = v_actor_id
          and pg_catalog.lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    select * into v_target
    from public.users u
    where u.id = p_user_id
    for update;
    if not found then
        raise exception 'User not found' using errcode = 'P0002';
    end if;
    if v_target.admin_signup_status <> 'pending' then
        raise exception 'Admin signup request is not pending' using errcode = '22023';
    end if;

    update public.users u
    set role = 'Admin',
        admin_signup_status = 'approved',
        updated_at = pg_catalog.now()
    where u.id = p_user_id
    returning * into v_target;

    return pg_catalog.jsonb_build_object(
        'user', pg_catalog.jsonb_build_object(
            'id', v_target.id,
            'first_name', v_target.first_name,
            'second_name', v_target.second_name,
            'email', v_target.email,
            'role', v_target.role,
            'admin_signup_status', v_target.admin_signup_status
        )
    );
end;
$$;

revoke all on function public.approve_admin_signup_request(uuid)
    from public, anon, authenticated;
grant execute on function public.approve_admin_signup_request(uuid)
    to authenticated;
