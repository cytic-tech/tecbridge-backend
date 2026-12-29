-- Forward-only privacy remediation for tutor CV storage.
-- Existing buckets are preserved; no existing object or storage policy is deleted here.

insert into storage.buckets (
    id, name, public, file_size_limit, allowed_mime_types
)
values (
    'Tutor_CVs',
    'Tutor_CVs',
    false,
    10485760,
    array['application/pdf']
)
on conflict (id) do nothing;

-- This remediation deliberately switches the bucket private. Existing objects are preserved.
update storage.buckets
set public = false
where id = 'Tutor_CVs'
  and coalesce(public, false);

drop policy if exists "Tutors read own CVs" on storage.objects;
create policy "Tutors read own CVs"
on storage.objects for select to authenticated
using (
    bucket_id = 'Tutor_CVs'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and exists (
        select 1
        from public.users profile
        where profile.id = (select auth.uid())
          and pg_catalog.lower(profile.role) = 'tutor'
    )
);

drop policy if exists "Admins read tutor CVs" on storage.objects;
create policy "Admins read tutor CVs"
on storage.objects for select to authenticated
using (
    bucket_id = 'Tutor_CVs'
    and exists (
        select 1
        from public.users profile
        where profile.id = (select auth.uid())
          and pg_catalog.lower(profile.role) = 'admin'
    )
);

create or replace function public.set_own_tutor_cv(p_cv_reference text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_reference text := pg_catalog.nullif(pg_catalog.btrim(coalesce(p_cv_reference, '')), '');
    v_profile public.users%rowtype;
begin
    if v_user_id is null or not exists (
        select 1
        from public.users profile
        where profile.id = v_user_id
          and pg_catalog.lower(profile.role) = 'tutor'
    ) then
        raise exception 'Tutor role required' using errcode = '42501';
    end if;

    if v_reference is not null then
        if pg_catalog.length(v_reference) > 2048 then
            raise exception 'CV reference exceeds its maximum length' using errcode = '22023';
        end if;
        if v_reference like 'https://%' then
            if v_reference !~ '^https://[^[:space:]?#]+[^[:space:]?#]*$' then
                raise exception 'Invalid external CV URL' using errcode = '22023';
            end if;
        elsif v_reference !~ ('^' || v_user_id::text || '/[0-9a-f]{32}\.pdf$') then
            raise exception 'Invalid tutor CV storage path' using errcode = '22023';
        end if;
    end if;

    update public.users profile
    set cv_url = v_reference,
        updated_at = pg_catalog.now()
    where profile.id = v_user_id
    returning * into v_profile;

    return pg_catalog.jsonb_build_object(
        'id', v_profile.id,
        'cv_url', v_profile.cv_url
    );
end;
$$;

revoke all on function public.set_own_tutor_cv(text)
    from public, anon, authenticated;
grant execute on function public.set_own_tutor_cv(text)
    to authenticated;
