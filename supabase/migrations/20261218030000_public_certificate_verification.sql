create or replace function public.get_public_certificate_verification(
    p_certificate_id uuid
)
returns table (
    certificate_id uuid,
    recipient_name text,
    course_title text,
    issued_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
    select
        certificate.id,
        coalesce(
            nullif(
                pg_catalog.btrim(
                    pg_catalog.concat_ws(
                        ' ',
                        nullif(pg_catalog.btrim(recipient.first_name), ''),
                        nullif(pg_catalog.btrim(recipient.second_name), '')
                    )
                ),
                ''
            ),
            'Learner'
        ),
        course.title,
        certificate.issued_at
    from public.certificate
    join public.users recipient on recipient.id = certificate.user_id
    join public.course on course.id = certificate.course_id
    where certificate.id = p_certificate_id;
$$;

revoke all on function public.get_public_certificate_verification(uuid)
    from public, anon, authenticated;
grant execute on function public.get_public_certificate_verification(uuid)
    to anon, authenticated;
