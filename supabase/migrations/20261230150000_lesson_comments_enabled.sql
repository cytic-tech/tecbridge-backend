alter table public.lesson
    add column if not exists comments_enabled boolean not null default false;

notify pgrst, 'reload schema';
