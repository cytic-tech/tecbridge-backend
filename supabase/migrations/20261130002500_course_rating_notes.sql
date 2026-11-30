alter table public.course_rating
    add column note text,
    add constraint course_rating_note_valid check (
        note is null
        or (
            pg_catalog.char_length(note) <= 1000
            and note = pg_catalog.btrim(note)
            and note <> ''
        )
    );

create function public.get_course_rating_notes(p_course_id uuid)
returns table (rating integer, note text, created_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
    select rating.rating, rating.note, rating.created_at
    from public.course_rating rating
    where rating.course_id = p_course_id
      and rating.note is not null
      and exists (
          select 1
          from public.course course
          where course.id = p_course_id
            and course.status = 'Published'
      )
    order by rating.created_at desc;
$$;

revoke all on function public.get_course_rating_notes(uuid)
    from public, anon, authenticated;
grant execute on function public.get_course_rating_notes(uuid)
    to anon, authenticated;
