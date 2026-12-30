create or replace function public.update_admin_client_error_report_status(
    p_report_id uuid,
    p_status text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor_id uuid := (select auth.uid());
    v_actor_name text;
    v_actor_email text;
    v_report public.client_error_reports%rowtype;
    v_old_status text;
begin
    if v_actor_id is null then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    select pg_catalog.concat_ws(' ', profile.first_name, profile.second_name),
           profile.email
    into v_actor_name, v_actor_email
    from public.users profile
    where profile.id = v_actor_id
      and pg_catalog.lower(profile.role) = 'admin';
    if not found then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_status is null or p_status not in ('new', 'triaged', 'resolved') then
        raise exception 'Invalid error report status' using errcode = '22023';
    end if;

    select report.*
    into v_report
    from public.client_error_reports report
    where report.id = p_report_id
    for update;
    if not found then
        return null;
    end if;

    v_old_status := v_report.status;
    if v_old_status is distinct from p_status then
        update public.client_error_reports report
        set status = p_status
        where report.id = p_report_id
        returning report.* into v_report;

        insert into public.admin_audit_logs (
            actor_id, actor_name, actor_email, action, entity_type, entity_id,
            old_data, new_data
        )
        values (
            v_actor_id,
            coalesce(nullif(pg_catalog.btrim(v_actor_name), ''), v_actor_email, 'Admin'),
            v_actor_email,
            'client_error_report.status_changed',
            'client_error_reports',
            v_report.id,
            pg_catalog.jsonb_build_object(
                'id', v_report.id,
                'application', v_report.application,
                'status', v_old_status
            ),
            pg_catalog.jsonb_build_object(
                'id', v_report.id,
                'application', v_report.application,
                'status', v_report.status
            )
        );
    end if;

    return pg_catalog.jsonb_build_object(
        'report', pg_catalog.to_jsonb(v_report)
    );
end;
$$;

revoke all on function public.update_admin_client_error_report_status(uuid, text)
    from public, anon, authenticated;
grant execute on function public.update_admin_client_error_report_status(uuid, text)
    to authenticated;

create or replace function public.audit_client_error_report_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor_name text;
    v_actor_email text;
begin
    select pg_catalog.concat_ws(' ', profile.first_name, profile.second_name),
           profile.email
    into v_actor_name, v_actor_email
    from public.users profile
    where profile.id = new.user_id;

    insert into public.admin_audit_logs (
        actor_id, actor_name, actor_email, action, entity_type, entity_id,
        new_data
    )
    values (
        new.user_id,
        coalesce(nullif(pg_catalog.btrim(v_actor_name), ''), v_actor_email, 'User'),
        v_actor_email,
        'client_error_report.created',
        'client_error_reports',
        new.id,
        pg_catalog.jsonb_build_object(
            'id', new.id,
            'application', new.application,
            'pathname', new.pathname,
            'status', new.status
        )
    );
    return new;
end;
$$;

revoke all on function public.audit_client_error_report_insert()
    from public, anon, authenticated;

drop trigger if exists audit_client_error_report_insert on public.client_error_reports;
create trigger audit_client_error_report_insert
after insert on public.client_error_reports
for each row execute function public.audit_client_error_report_insert();
