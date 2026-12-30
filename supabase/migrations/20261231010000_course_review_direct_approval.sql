create or replace function public.record_course_review(
    p_course_id uuid,
    p_action text,
    p_rubric jsonb default '{}'::jsonb,
    p_feedback text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_role text;
    v_course public.course%rowtype;
    v_review public.course_reviews%rowtype;
    v_feedback text := pg_catalog.btrim(coalesce(p_feedback, ''));
begin
    if v_user_id is null then
        raise exception using errcode = '42501', message = 'Authentication required.';
    end if;

    select pg_catalog.lower(profile.role)
    into v_role
    from public.users profile
    where profile.id = v_user_id;

    select *
    into v_course
    from public.course c
    where c.id = p_course_id
    for update;

    if not found then
        raise exception using errcode = 'P0002', message = 'Course not found.';
    end if;

    if p_action = 'submit' then
        if v_role is distinct from 'tutor'
           or v_course.instructor_id is distinct from v_user_id then
            raise exception using errcode = '42501', message = 'Only the course tutor can submit it for review.';
        end if;
        if v_course.status not in ('Draft', 'Cancelled', 'Published') then
            raise exception using errcode = '22023', message = 'This course cannot be submitted for review in its current state.';
        end if;

        update public.course
        set status = 'Pending Approval',
            updated_at = pg_catalog.now()
        where id = p_course_id
        returning * into v_course;

        insert into public.course_reviews (course_id, reviewer_id, action)
        values (p_course_id, v_user_id, 'submitted')
        returning * into v_review;
    elsif p_action in ('approve', 'request_changes') then
        if v_role is distinct from 'admin' then
            raise exception using errcode = '42501', message = 'Only an admin can review a course.';
        end if;
        if v_course.status <> 'Pending Approval' then
            raise exception using errcode = '22023', message = 'The course is not awaiting review.';
        end if;
        if pg_catalog.length(v_feedback) > 3000 then
            raise exception using errcode = '22023', message = 'Review feedback must be 3000 characters or fewer.';
        end if;

        if p_action = 'approve' then
            if pg_catalog.jsonb_typeof(p_rubric) is distinct from 'object' then
                raise exception using errcode = '22023', message = 'The review rubric must be a JSON object.';
            end if;
        elsif v_feedback = '' then
            raise exception using errcode = '22023', message = 'Feedback is required when requesting changes.';
        end if;

        insert into public.course_reviews (
            course_id, reviewer_id, action, rubric, feedback
        )
        values (
            p_course_id,
            v_user_id,
            case when p_action = 'approve' then 'approved' else 'changes_requested' end,
            case when p_action = 'approve' then p_rubric else '{}'::jsonb end,
            nullif(v_feedback, '')
        )
        returning * into v_review;

        update public.course
        set status = case when p_action = 'approve' then 'Published' else 'Draft' end,
            updated_at = pg_catalog.now()
        where id = p_course_id
        returning * into v_course;
    else
        raise exception using errcode = '22023', message = 'Unsupported course review action.';
    end if;

    return pg_catalog.jsonb_build_object(
        'course', pg_catalog.to_jsonb(v_course),
        'review', pg_catalog.to_jsonb(v_review)
    );
end;
$$;
