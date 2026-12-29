create table public.admin_audit_logs (
    id uuid primary key default gen_random_uuid(),
    actor_id uuid references public.users (id) on delete set null,
    actor_name text not null,
    actor_email text,
    action text not null,
    entity_type text not null,
    entity_id uuid,
    old_data jsonb,
    new_data jsonb,
    created_at timestamptz not null default now()
);

create index admin_audit_logs_created_at_idx
    on public.admin_audit_logs (created_at desc, id desc);
create index admin_audit_logs_entity_idx
    on public.admin_audit_logs (entity_type, entity_id, created_at desc);
create index admin_audit_logs_actor_idx
    on public.admin_audit_logs (actor_id, created_at desc);

alter table public.admin_audit_logs enable row level security;
revoke all on public.admin_audit_logs from public, anon, authenticated;

create or replace function public.audit_admin_lms_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor_id uuid := (select auth.uid());
    v_actor_name text;
    v_actor_email text;
    v_old_row jsonb := '{}'::jsonb;
    v_new_row jsonb := '{}'::jsonb;
    v_old_data jsonb;
    v_new_data jsonb;
    v_entity_id uuid;
    v_action text;
begin
    if v_actor_id is null then
        return null;
    end if;

    select pg_catalog.concat_ws(' ', u.first_name, u.second_name), u.email
    into v_actor_name, v_actor_email
    from public.users u
    where u.id = v_actor_id
      and lower(u.role) = 'admin';
    if not found then
        return null;
    end if;

    if tg_op in ('UPDATE', 'DELETE') then
        v_old_row := pg_catalog.to_jsonb(old);
    end if;
    if tg_op in ('INSERT', 'UPDATE') then
        v_new_row := pg_catalog.to_jsonb(new);
    end if;

    if tg_table_name = 'users' then
        v_action := 'user.role_changed';
        v_old_data := pg_catalog.jsonb_build_object(
            'id', v_old_row -> 'id',
            'email', v_old_row -> 'email',
            'role', v_old_row -> 'role'
        );
        v_new_data := pg_catalog.jsonb_build_object(
            'id', v_new_row -> 'id',
            'email', v_new_row -> 'email',
            'role', v_new_row -> 'role'
        );
    elsif tg_table_name = 'course' then
        v_action := 'course.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'title', v_old_row -> 'title',
                'status', v_old_row -> 'status',
                'instructor_id', v_old_row -> 'instructor_id'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'title', v_new_row -> 'title',
                'status', v_new_row -> 'status',
                'instructor_id', v_new_row -> 'instructor_id'
            ) end;
    elsif tg_table_name = 'categories' then
        v_action := 'category.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'name', v_old_row -> 'name',
                'slug', v_old_row -> 'slug'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'name', v_new_row -> 'name',
                'slug', v_new_row -> 'slug'
            ) end;
    elsif tg_table_name = 'module' then
        v_action := 'module.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'title', v_old_row -> 'title',
                'course_id', v_old_row -> 'course_id',
                'position', v_old_row -> 'position'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'title', v_new_row -> 'title',
                'course_id', v_new_row -> 'course_id',
                'position', v_new_row -> 'position'
            ) end;
    elsif tg_table_name = 'lesson' then
        v_action := 'lesson.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'title', v_old_row -> 'title',
                'module_id', v_old_row -> 'module_id',
                'type', v_old_row -> 'type',
                'position', v_old_row -> 'position'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'title', v_new_row -> 'title',
                'module_id', v_new_row -> 'module_id',
                'type', v_new_row -> 'type',
                'position', v_new_row -> 'position'
            ) end;
    elsif tg_table_name = 'quizzes' then
        v_action := 'quiz.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'title', v_old_row -> 'title',
                'lesson_id', v_old_row -> 'lesson_id',
                'duration_minutes', v_old_row -> 'duration_minutes'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'title', v_new_row -> 'title',
                'lesson_id', v_new_row -> 'lesson_id',
                'duration_minutes', v_new_row -> 'duration_minutes'
            ) end;
    elsif tg_table_name = 'question' then
        v_action := 'question.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'quizzes_id', v_old_row -> 'quizzes_id',
                'question_no', v_old_row -> 'question_no'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'quizzes_id', v_new_row -> 'quizzes_id',
                'question_no', v_new_row -> 'question_no'
            ) end;
    elsif tg_table_name = 'answer_options' then
        v_action := 'answer_options.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'question_id', v_old_row -> 'question_id'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'question_id', v_new_row -> 'question_id'
            ) end;
    elsif tg_table_name = 'assignment' then
        v_action := 'assignment.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'title', v_old_row -> 'title',
                'module_id', v_old_row -> 'module_id',
                'total_score', v_old_row -> 'total_score'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'title', v_new_row -> 'title',
                'module_id', v_new_row -> 'module_id',
                'total_score', v_new_row -> 'total_score'
            ) end;
    elsif tg_table_name = 'assignment_upload' then
        v_action := 'submission.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'user_id', v_old_row -> 'user_id',
                'module_id', v_old_row -> 'module_id',
                'assignment_id', v_old_row -> 'assignment_id',
                'score', v_old_row -> 'score',
                'xp_value', v_old_row -> 'xp_value'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'user_id', v_new_row -> 'user_id',
                'module_id', v_new_row -> 'module_id',
                'assignment_id', v_new_row -> 'assignment_id',
                'score', v_new_row -> 'score',
                'xp_value', v_new_row -> 'xp_value'
            ) end;
    elsif tg_table_name = 'certificate' then
        v_action := 'certificate.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'user_id', v_old_row -> 'user_id',
                'course_id', v_old_row -> 'course_id'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'user_id', v_new_row -> 'user_id',
                'course_id', v_new_row -> 'course_id'
            ) end;
    elsif tg_table_name = 'forums' then
        v_action := 'forum.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'course_id', v_old_row -> 'course_id'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'course_id', v_new_row -> 'course_id'
            ) end;
    elsif tg_table_name = 'discussions' then
        v_action := 'discussion.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'title', v_old_row -> 'title',
                'forum_id', v_old_row -> 'forum_id',
                'created_by', v_old_row -> 'created_by'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'title', v_new_row -> 'title',
                'forum_id', v_new_row -> 'forum_id',
                'created_by', v_new_row -> 'created_by'
            ) end;
    elsif tg_table_name = 'posts' then
        v_action := 'post.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'discussion_id', v_old_row -> 'discussion_id',
                'user_id', v_old_row -> 'user_id',
                'parent_id', v_old_row -> 'parent_id'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'discussion_id', v_new_row -> 'discussion_id',
                'user_id', v_new_row -> 'user_id',
                'parent_id', v_new_row -> 'parent_id'
            ) end;
    elsif tg_table_name = 'comments' then
        v_action := 'comment.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'lesson_id', v_old_row -> 'lesson_id',
                'user_id', v_old_row -> 'user_id'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'lesson_id', v_new_row -> 'lesson_id',
                'user_id', v_new_row -> 'user_id'
            ) end;
    elsif tg_table_name = 'enrollment' then
        v_action := 'enrollment.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'id', v_old_row -> 'id',
                'user_id', v_old_row -> 'user_id',
                'course_id', v_old_row -> 'course_id',
                'attempt_number', v_old_row -> 'attempt_number',
                'completed_at', v_old_row -> 'completed_at',
                'expires_at', v_old_row -> 'expires_at'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'id', v_new_row -> 'id',
                'user_id', v_new_row -> 'user_id',
                'course_id', v_new_row -> 'course_id',
                'attempt_number', v_new_row -> 'attempt_number',
                'completed_at', v_new_row -> 'completed_at',
                'expires_at', v_new_row -> 'expires_at'
            ) end;
    elsif tg_table_name = 'lms_xp_settings' then
        v_action := 'xp_settings.' || pg_catalog.lower(tg_op);
        v_old_data := case when tg_op in ('UPDATE', 'DELETE') then
            pg_catalog.jsonb_build_object(
                'action', v_old_row -> 'action',
                'points', v_old_row -> 'points'
            ) end;
        v_new_data := case when tg_op in ('INSERT', 'UPDATE') then
            pg_catalog.jsonb_build_object(
                'action', v_new_row -> 'action',
                'points', v_new_row -> 'points'
            ) end;
    else
        return null;
    end if;

    v_entity_id := coalesce(
        nullif(v_new_row ->> 'id', '')::uuid,
        nullif(v_old_row ->> 'id', '')::uuid
    );
    insert into public.admin_audit_logs (
        actor_id, actor_name, actor_email, action, entity_type, entity_id,
        old_data, new_data
    )
    values (
        v_actor_id,
        coalesce(nullif(pg_catalog.btrim(v_actor_name), ''), v_actor_email, 'Admin'),
        v_actor_email,
        v_action,
        tg_table_name,
        v_entity_id,
        v_old_data,
        v_new_data
    );
    return null;
end;
$$;

drop trigger if exists audit_admin_user_role_change on public.users;
create trigger audit_admin_user_role_change
after update of role on public.users
for each row
when (old.role is distinct from new.role)
execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_course_change on public.course;
create trigger audit_admin_course_change
after insert or update or delete on public.course
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_category_change on public.categories;
create trigger audit_admin_category_change
after insert or update or delete on public.categories
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_module_change on public.module;
create trigger audit_admin_module_change
after insert or update or delete on public.module
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_lesson_change on public.lesson;
create trigger audit_admin_lesson_change
after insert or update or delete on public.lesson
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_quiz_change on public.quizzes;
create trigger audit_admin_quiz_change
after insert or update or delete on public.quizzes
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_question_change on public.question;
create trigger audit_admin_question_change
after insert or update or delete on public.question
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_answer_options_change on public.answer_options;
create trigger audit_admin_answer_options_change
after insert or update or delete on public.answer_options
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_assignment_change on public.assignment;
create trigger audit_admin_assignment_change
after insert or update or delete on public.assignment
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_submission_change on public.assignment_upload;
create trigger audit_admin_submission_change
after insert or update or delete on public.assignment_upload
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_enrollment_change on public.enrollment;
create trigger audit_admin_enrollment_change
after insert or update or delete on public.enrollment
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_forum_change on public.forums;
create trigger audit_admin_forum_change
after insert or update or delete on public.forums
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_discussion_change on public.discussions;
create trigger audit_admin_discussion_change
after insert or update or delete on public.discussions
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_post_change on public.posts;
create trigger audit_admin_post_change
after insert or update or delete on public.posts
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_comment_change on public.comments;
create trigger audit_admin_comment_change
after insert or update or delete on public.comments
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_certificate_change on public.certificate;
create trigger audit_admin_certificate_change
after insert or update or delete on public.certificate
for each row execute function public.audit_admin_lms_change();

drop trigger if exists audit_admin_xp_settings_change on public.lms_xp_settings;
create trigger audit_admin_xp_settings_change
after insert or update or delete on public.lms_xp_settings
for each row execute function public.audit_admin_lms_change();

revoke all on function public.audit_admin_lms_change()
    from public, anon, authenticated;

create or replace function public.update_admin_user_role(
    p_user_id uuid,
    p_role text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor_id uuid := (select auth.uid());
    v_target public.users%rowtype;
begin
    if v_actor_id is null or not exists (
        select 1
        from public.users u
        where u.id = v_actor_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_user_id is null or p_role is null
       or p_role not in ('Student', 'Tutor', 'Admin') then
        raise exception 'Invalid user role' using errcode = '22023';
    end if;
    if p_user_id = v_actor_id then
        raise exception 'Admins cannot change their own role' using errcode = '22023';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext('admin_user_role_change'),
        0
    );
    if not exists (
        select 1
        from public.users u
        where u.id = v_actor_id
          and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    select * into v_target
    from public.users u
    where u.id = p_user_id
    for update;
    if not found then
        raise exception 'User not found' using errcode = 'P0002';
    end if;

    if lower(v_target.role) = 'admin' and p_role <> 'Admin'
       and (
           select count(*)
           from public.users u
           where lower(u.role) = 'admin'
       ) <= 1 then
        raise exception 'The last Admin cannot be demoted' using errcode = '22023';
    end if;

    update public.users u
    set role = p_role,
        updated_at = pg_catalog.now()
    where u.id = p_user_id
    returning * into v_target;

    return pg_catalog.jsonb_build_object(
        'user', pg_catalog.jsonb_build_object(
            'id', v_target.id,
            'first_name', v_target.first_name,
            'second_name', v_target.second_name,
            'email', v_target.email,
            'role', v_target.role
        )
    );
end;
$$;

revoke all on function public.update_admin_user_role(uuid, text)
    from public, anon, authenticated;
grant execute on function public.update_admin_user_role(uuid, text)
    to authenticated;

create or replace function public.get_admin_audit_logs(
    p_limit integer default 50,
    p_offset integer default 0,
    p_action text default null,
    p_entity_type text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_total bigint;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1 from public.users u
        where u.id = v_caller_id and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 500
       or p_offset is null or p_offset < 0 or p_offset > 100000 then
        raise exception 'Invalid audit log pagination' using errcode = '22023';
    end if;

    select count(*) into v_total
    from public.admin_audit_logs log
    where (p_action is null or log.action = p_action)
      and (p_entity_type is null or log.entity_type = p_entity_type);

    select coalesce(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'id', page.id,
                'actor_id', page.actor_id,
                'actor_name', page.actor_name,
                'actor_email', page.actor_email,
                'action', page.action,
                'entity_type', page.entity_type,
                'entity_id', page.entity_id,
                'old_data', page.old_data,
                'new_data', page.new_data,
                'created_at', page.created_at
            )
            order by page.created_at desc, page.id desc
        ),
        '[]'::jsonb
    )
    into v_results
    from (
        select log.id, log.actor_id, log.actor_name, log.actor_email,
               log.action, log.entity_type, log.entity_id,
               log.old_data, log.new_data, log.created_at
        from public.admin_audit_logs log
        where (p_action is null or log.action = p_action)
          and (p_entity_type is null or log.entity_type = p_entity_type)
        order by log.created_at desc, log.id desc
        limit p_limit offset p_offset
    ) page;

    return pg_catalog.jsonb_build_object(
        'total', v_total,
        'limit', p_limit,
        'offset', p_offset,
        'results', v_results
    );
end;
$$;

revoke all on function public.get_admin_audit_logs(integer, integer, text, text)
    from public, anon, authenticated;
grant execute on function public.get_admin_audit_logs(integer, integer, text, text)
    to authenticated;

create or replace function public.get_admin_lms_student_report(
    p_limit integer default 100,
    p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_total bigint;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1 from public.users u
        where u.id = v_caller_id and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 500
       or p_offset is null or p_offset < 0 or p_offset > 100000 then
        raise exception 'Invalid report pagination' using errcode = '22023';
    end if;

    select count(*) into v_total
    from public.users u
    where lower(u.role) = 'student';

    with enrollment_stats as (
        select e.user_id,
               count(*)::integer as enrollments_total,
               count(*) filter (where e.completed_at is not null)::integer
                   as enrollments_completed,
               count(*) filter (
                   where e.completed_at is null and e.expires_at > pg_catalog.now()
               )::integer as active_enrollments
        from public.enrollment e
        group by e.user_id
    ),
    lesson_stats as (
        select lp.user_id, count(*)::integer as lessons_completed
        from public.lesson_progress lp
        where lp.completed_at is not null
        group by lp.user_id
    ),
    quiz_stats as (
        select qt.user_id,
               count(*)::integer as quiz_attempts,
               count(*) filter (where qt.is_passed)::integer as quizzes_passed
        from public.quiz_table qt
        group by qt.user_id
    ),
    certificate_stats as (
        select c.user_id, count(*)::integer as certificates_issued
        from public.certificate c
        group by c.user_id
    ),
    xp_stats as (
        select x.user_id, coalesce(sum(x.points), 0)::bigint as xp_total
        from public.xp_events x
        group by x.user_id
    ),
    activity as (
        select activity_rows.user_id, max(activity_rows.activity_at) as last_activity_at
        from (
            select lp.user_id, lp.completed_at as activity_at
            from public.lesson_progress lp
            where lp.completed_at is not null
            union all
            select qt.user_id, qt.taken_at
            from public.quiz_table qt
            union all
            select upload_row.user_id, upload_row.created_at
            from public.assignment_upload upload_row
            union all
            select post_row.user_id, post_row.created_at
            from public.posts post_row
            union all
            select comment_row.user_id, comment_row.created_at
            from public.comments comment_row
        ) activity_rows
        group by activity_rows.user_id
    ),
    page as (
        select u.id, u.first_name, u.second_name, u.email, u.created_at,
               coalesce(es.enrollments_total, 0) as enrollments_total,
               coalesce(es.enrollments_completed, 0) as enrollments_completed,
               coalesce(es.active_enrollments, 0) as active_enrollments,
               coalesce(ls.lessons_completed, 0) as lessons_completed,
               coalesce(qs.quiz_attempts, 0) as quiz_attempts,
               coalesce(qs.quizzes_passed, 0) as quizzes_passed,
               coalesce(cs.certificates_issued, 0) as certificates_issued,
               coalesce(xs.xp_total, 0) as xp_total,
               activity.last_activity_at
        from public.users u
        left join enrollment_stats es on es.user_id = u.id
        left join lesson_stats ls on ls.user_id = u.id
        left join quiz_stats qs on qs.user_id = u.id
        left join certificate_stats cs on cs.user_id = u.id
        left join xp_stats xs on xs.user_id = u.id
        left join activity on activity.user_id = u.id
        where lower(u.role) = 'student'
        order by u.created_at desc, u.id
        limit p_limit offset p_offset
    )
    select coalesce(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'user_id', page.id,
                'first_name', page.first_name,
                'second_name', page.second_name,
                'email', page.email,
                'created_at', page.created_at,
                'enrollments_total', page.enrollments_total,
                'enrollments_completed', page.enrollments_completed,
                'active_enrollments', page.active_enrollments,
                'lessons_completed', page.lessons_completed,
                'quiz_attempts', page.quiz_attempts,
                'quizzes_passed', page.quizzes_passed,
                'certificates_issued', page.certificates_issued,
                'xp_total', page.xp_total,
                'last_activity_at', page.last_activity_at
            )
            order by page.created_at desc, page.id
        ),
        '[]'::jsonb
    )
    into v_results
    from page;

    return pg_catalog.jsonb_build_object(
        'total', v_total,
        'limit', p_limit,
        'offset', p_offset,
        'results', v_results
    );
end;
$$;

create or replace function public.get_admin_lms_tutor_report(
    p_limit integer default 100,
    p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_total bigint;
    v_results jsonb;
begin
    if v_caller_id is null or not exists (
        select 1 from public.users u
        where u.id = v_caller_id and lower(u.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 500
       or p_offset is null or p_offset < 0 or p_offset > 100000 then
        raise exception 'Invalid report pagination' using errcode = '22023';
    end if;

    select count(*) into v_total
    from public.users u
    where lower(u.role) = 'tutor';

    with tutor_courses as (
        select c.id, c.instructor_id, c.status
        from public.course c
        where c.instructor_id is not null
    ),
    course_stats as (
        select tc.instructor_id,
               count(*)::integer as courses_total,
               count(*) filter (where tc.status = 'Published')::integer
                   as published_courses
        from tutor_courses tc
        group by tc.instructor_id
    ),
    enrollment_progress as (
        select ranked.instructor_id, ranked.id as enrollment_id, ranked.user_id,
               ranked.completed_at,
               count(l.id)::integer as lessons_total,
               count(l.id) filter (
                   where lp.completed_at is not null
               )::integer as lessons_completed
        from (
            select tc.instructor_id, e.*,
                   pg_catalog.row_number() over (
                       partition by e.user_id, e.course_id
                       order by e.attempt_number desc, e.created_at desc
                   ) attempt_rank
            from tutor_courses tc
            join public.enrollment e on e.course_id = tc.id
        ) ranked
        left join public.module m on m.course_id = ranked.course_id
        left join public.lesson l on l.module_id = m.id
        left join public.lesson_progress lp
          on lp.lesson_id = l.id and lp.user_id = ranked.user_id
        where ranked.attempt_rank = 1
        group by ranked.instructor_id, ranked.id, ranked.user_id, ranked.completed_at
    ),
    enrollment_stats as (
        select ep.instructor_id,
               count(*)::integer as enrollments_total,
               count(distinct ep.user_id)::integer as students_enrolled,
               count(*) filter (where ep.completed_at is not null)::integer
                   as enrollments_completed,
               coalesce(
                   pg_catalog.round(
                       avg(
                           case when ep.lessons_total > 0 then
                               100.0 * ep.lessons_completed / ep.lessons_total
                           else 0 end
                       )::numeric,
                       2
                   ),
                   0
               ) as average_progress_percent
        from enrollment_progress ep
        group by ep.instructor_id
    ),
    pending_stats as (
        select tc.instructor_id, count(*)::integer as pending_submissions
        from tutor_courses tc
        join public.module m on m.course_id = tc.id
        join public.assignment_upload submission on submission.module_id = m.id
        where submission.score is null
        group by tc.instructor_id
    ),
    page as (
        select u.id, u.first_name, u.second_name, u.email, u.created_at,
               coalesce(cs.courses_total, 0) as courses_total,
               coalesce(cs.published_courses, 0) as published_courses,
               coalesce(es.enrollments_total, 0) as enrollments_total,
               coalesce(es.students_enrolled, 0) as students_enrolled,
               coalesce(es.enrollments_completed, 0) as enrollments_completed,
               coalesce(es.average_progress_percent, 0) as average_progress_percent,
               coalesce(ps.pending_submissions, 0) as pending_submissions
        from public.users u
        left join course_stats cs on cs.instructor_id = u.id
        left join enrollment_stats es on es.instructor_id = u.id
        left join pending_stats ps on ps.instructor_id = u.id
        where lower(u.role) = 'tutor'
        order by coalesce(cs.courses_total, 0) desc, u.created_at desc, u.id
        limit p_limit offset p_offset
    )
    select coalesce(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'user_id', page.id,
                'first_name', page.first_name,
                'second_name', page.second_name,
                'email', page.email,
                'created_at', page.created_at,
                'courses_total', page.courses_total,
                'published_courses', page.published_courses,
                'enrollments_total', page.enrollments_total,
                'students_enrolled', page.students_enrolled,
                'enrollments_completed', page.enrollments_completed,
                'average_progress_percent', page.average_progress_percent,
                'pending_submissions', page.pending_submissions
            )
            order by page.courses_total desc, page.created_at desc, page.id
        ),
        '[]'::jsonb
    )
    into v_results
    from page;

    return pg_catalog.jsonb_build_object(
        'total', v_total,
        'limit', p_limit,
        'offset', p_offset,
        'results', v_results
    );
end;
$$;

revoke all on function public.get_admin_audit_logs(integer, integer, text, text)
    from public, anon, authenticated;
revoke all on function public.get_admin_lms_student_report(integer, integer)
    from public, anon, authenticated;
revoke all on function public.get_admin_lms_tutor_report(integer, integer)
    from public, anon, authenticated;
grant execute on function public.get_admin_audit_logs(integer, integer, text, text)
    to authenticated;
grant execute on function public.get_admin_lms_student_report(integer, integer)
    to authenticated;
grant execute on function public.get_admin_lms_tutor_report(integer, integer)
    to authenticated;
