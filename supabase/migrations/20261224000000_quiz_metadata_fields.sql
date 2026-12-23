alter table public.quizzes
    add column if not exists title text not null default 'Course quiz',
    add column if not exists duration_minutes integer not null default 10
        check (duration_minutes between 1 and 240);

notify pgrst, 'reload schema';
