alter table public.course
    drop constraint if exists course_certificate_template_valid;

alter table public.course
    alter column certificate_template set default 'techbridge-achievement';

update public.course
set certificate_template = 'techbridge-achievement';

alter table public.course
    add constraint course_certificate_template_valid
        check (certificate_template = 'techbridge-achievement');

create table if not exists public.lms_certificate_branding (
    id smallint primary key default 1 check (id = 1),
    company_slogan text not null default '',
    logo_url text,
    signature_url text,
    signatory_name text not null default '',
    signatory_title text not null default '',
    updated_at timestamptz not null default now()
);

insert into public.lms_certificate_branding (id)
values (1)
on conflict (id) do nothing;

alter table public.lms_certificate_branding enable row level security;
grant select on public.lms_certificate_branding to anon, authenticated;
grant insert, update on public.lms_certificate_branding to authenticated;

create policy "Certificate branding is publicly readable"
on public.lms_certificate_branding for select to anon, authenticated
using (true);

create policy "Admins can insert certificate branding"
on public.lms_certificate_branding for insert to authenticated
with check (
    exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid())
          and lower(profile.role) = 'admin'
    )
);

create policy "Admins can update certificate branding"
on public.lms_certificate_branding for update to authenticated
using (
    exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid())
          and lower(profile.role) = 'admin'
    )
)
with check (
    exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid())
          and lower(profile.role) = 'admin'
    )
);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
    'certificate-branding',
    'certificate-branding',
    true,
    5242880,
    array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update set
    public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create policy "Admins can upload certificate branding assets"
on storage.objects for insert to authenticated
with check (
    bucket_id in ('certificate-branding', 'Profile_Images')
    and exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid())
          and lower(profile.role) = 'admin'
    )
);
