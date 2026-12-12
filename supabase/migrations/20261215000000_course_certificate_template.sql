alter table public.course
    add column if not exists certificate_template text not null default 'classic-completion';

alter table public.course
    drop constraint if exists course_certificate_template_valid,
    add constraint course_certificate_template_valid
        check (
            certificate_template in (
                'dark-gold-achievement',
                'classic-completion',
                'blue-achievement',
                'navy-excellence',
                'green-achievement'
            )
        );
