alter table public.course
    drop constraint if exists course_certificate_template_valid;

alter table public.course
    alter column certificate_template set default 'techbridge-achievement';

update public.course
set certificate_template = 'techbridge-achievement';

alter table public.course
    add constraint course_certificate_template_valid
        check (certificate_template = 'techbridge-achievement');
k
Z
