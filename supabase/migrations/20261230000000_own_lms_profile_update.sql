create or replace function public.update_own_lms_profile(p_profile jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_profile public.users%rowtype;
    v_key text;
    v_value text;
    v_limit integer;
begin
    if v_user_id is null or not exists (
        select 1
        from public.users profile
        where profile.id = v_user_id
    ) then
        raise exception 'A Techbridge profile is required' using errcode = '42501';
    end if;
    if p_profile is null
       or pg_catalog.jsonb_typeof(p_profile) is distinct from 'object'
       or p_profile = '{}'::jsonb then
        raise exception 'Profile fields must be a non-empty JSON object'
            using errcode = '22023';
    end if;
    if exists (
        select 1
        from pg_catalog.jsonb_object_keys(p_profile) supplied(key)
        where supplied.key not in (
            'first_name', 'second_name', 'bio', 'phone', 'headline',
            'website', 'linkedin', 'twitter'
        )
    ) then
        raise exception 'Unsupported profile fields' using errcode = '22023';
    end if;

    for v_key, v_value in
        select supplied.key, supplied.value #>> '{}'
        from pg_catalog.jsonb_each(p_profile) supplied(key, value)
    loop
        if pg_catalog.jsonb_typeof(p_profile -> v_key) is distinct from 'string' then
            raise exception 'Profile fields must be strings' using errcode = '22023';
        end if;
        v_limit := case v_key
            when 'first_name' then 100
            when 'second_name' then 100
            when 'bio' then 5000
            when 'phone' then 50
            when 'headline' then 2000
            else 2048
        end;
        if pg_catalog.length(v_value) > v_limit then
            raise exception 'Profile field exceeds its maximum length'
                using errcode = '22023';
        end if;
        if v_key in ('website', 'linkedin', 'twitter')
           and v_value <> ''
           and v_value !~ '^https?://[^[:space:]]+$' then
            raise exception 'Profile links must use HTTP or HTTPS'
                using errcode = '22023';
        end if;
    end loop;

    update public.users profile
    set first_name = case when p_profile ? 'first_name'
            then pg_catalog.btrim(p_profile ->> 'first_name') else profile.first_name end,
        second_name = case when p_profile ? 'second_name'
            then pg_catalog.btrim(p_profile ->> 'second_name') else profile.second_name end,
        bio = case when p_profile ? 'bio'
            then pg_catalog.btrim(p_profile ->> 'bio') else profile.bio end,
        phone = case when p_profile ? 'phone'
            then pg_catalog.btrim(p_profile ->> 'phone') else profile.phone end,
        area_of_expertise = case when p_profile ? 'headline'
            then pg_catalog.btrim(p_profile ->> 'headline') else profile.area_of_expertise end,
        socials = coalesce(profile.socials, '{}'::jsonb)
            || case when p_profile ? 'website'
                then pg_catalog.jsonb_build_object('website', p_profile -> 'website')
                else '{}'::jsonb end
            || case when p_profile ? 'linkedin'
                then pg_catalog.jsonb_build_object('linkedin', p_profile -> 'linkedin')
                else '{}'::jsonb end
            || case when p_profile ? 'twitter'
                then pg_catalog.jsonb_build_object('twitter', p_profile -> 'twitter')
                else '{}'::jsonb end,
        updated_at = pg_catalog.now()
    where profile.id = v_user_id
    returning * into v_profile;

    return pg_catalog.jsonb_build_object(
        'id', v_profile.id,
        'first_name', v_profile.first_name,
        'second_name', v_profile.second_name,
        'last_name', v_profile.second_name,
        'full_name', nullif(
            pg_catalog.btrim(pg_catalog.concat_ws(' ', v_profile.first_name, v_profile.second_name)),
            ''
        ),
        'email', v_profile.email,
        'phone', v_profile.phone,
        'socials', v_profile.socials,
        'website', v_profile.socials -> 'website',
        'linkedin', v_profile.socials -> 'linkedin',
        'twitter', v_profile.socials -> 'twitter',
        'role', v_profile.role,
        'avatar', v_profile.avatar,
        'bio', v_profile.bio,
        'headline', v_profile.area_of_expertise,
        'area_of_expertise', v_profile.area_of_expertise
    );
end;
$$;

revoke all on function public.update_own_lms_profile(jsonb)
    from public, anon, authenticated;
grant execute on function public.update_own_lms_profile(jsonb)
    to authenticated;
