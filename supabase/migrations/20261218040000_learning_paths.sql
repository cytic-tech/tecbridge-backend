create table public.learning_paths (
    id uuid primary key default gen_random_uuid(),
    slug text not null unique
        check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
    title text not null,
    description text not null default '',
    summary text not null default '',
    category text not null default 'Learning Path',
    duration text not null default '',
    level text not null default 'All Levels',
    featured boolean not null default false,
    skills text[] not null default '{}',
    position integer not null default 0 check (position >= 0),
    is_published boolean not null default false,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.learning_path_courses (
    learning_path_id uuid not null
        references public.learning_paths (id) on delete cascade,
    course_id uuid not null
        references public.course (id) on delete cascade,
    position integer not null default 0 check (position >= 0),
    primary key (learning_path_id, course_id),
    unique (learning_path_id, position)
);

create index learning_path_courses_course_idx
    on public.learning_path_courses (course_id);

alter table public.learning_paths enable row level security;
alter table public.learning_path_courses enable row level security;

revoke all on table public.learning_paths, public.learning_path_courses
    from public, anon, authenticated;
grant select on table public.learning_paths, public.learning_path_courses
    to anon, authenticated;

create policy "Published learning paths are readable"
on public.learning_paths for select to anon, authenticated
using (is_published);

create policy "Courses in published learning paths are readable"
on public.learning_path_courses for select to anon, authenticated
using (
    exists (
        select 1
        from public.learning_paths
        where learning_paths.id = learning_path_courses.learning_path_id
          and learning_paths.is_published
    )
);
