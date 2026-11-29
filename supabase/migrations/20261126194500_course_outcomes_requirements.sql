alter table public.course
    add column outcomes jsonb not null default '[]'::jsonb,
    add column requirements jsonb not null default '[]'::jsonb,
    add constraint course_outcomes_text_array check (
        jsonb_typeof(outcomes) = 'array'
        and not jsonb_path_exists(outcomes, '$[*] ? (@.type() != "string")')
    ),
    add constraint course_requirements_text_array check (
        jsonb_typeof(requirements) = 'array'
        and not jsonb_path_exists(requirements, '$[*] ? (@.type() != "string")')
    );
