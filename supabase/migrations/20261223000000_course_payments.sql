create table public.lms_payment_settings (
    id boolean primary key default true check (id),
    commission_percent integer not null default 20
        check (commission_percent between 0 and 100),
    updated_at timestamptz not null default now(),
    updated_by uuid references public.users (id) on delete set null
);

insert into public.lms_payment_settings (id, commission_percent)
values (true, 20)
on conflict (id) do nothing;

alter table public.lms_payment_settings enable row level security;
revoke all on public.lms_payment_settings from public, anon, authenticated;

create table public.lms_tutor_payment_destinations (
    user_id uuid primary key references public.users (id) on delete cascade,
    destination_type text not null
        check (destination_type in ('merchant', 'subaccount')),
    settlement_method text not null
        check (settlement_method in ('merchant', 'mobile_money', 'bank')),
    destination_id text not null,
    masked_last_four text,
    updated_at timestamptz not null default now()
);

alter table public.lms_tutor_payment_destinations enable row level security;
revoke all on public.lms_tutor_payment_destinations from public, anon, authenticated;
grant select on public.lms_tutor_payment_destinations to authenticated;

create policy "Tutors can read their own payment destination"
on public.lms_tutor_payment_destinations for select to authenticated
using (
    user_id = (select auth.uid())
    and exists (
        select 1 from public.users profile
        where profile.id = (select auth.uid())
          and lower(profile.role) = 'tutor'
    )
);

create table public.lms_course_payments (
    reference uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.users (id) on delete cascade,
    course_id uuid not null,
    instructor_id uuid not null,
    course_title text not null,
    course_slug text not null,
    method text not null check (method in ('mobile_money', 'card')),
    amount integer not null check (amount > 0),
    currency text not null check (currency = 'UGX'),
    commission_percent integer not null check (commission_percent between 0 and 100),
    platform_amount integer not null check (platform_amount >= 0),
    instructor_amount integer not null check (instructor_amount >= 0),
    status text not null default 'pending'
        check (status in ('pending', 'processing', 'completed', 'failed', 'cancelled')),
    provider text not null default 'makypay' check (provider = 'makypay'),
    provider_transaction_id text unique,
    provider_reference text,
    provider_split_rule_id text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    completed_at timestamptz,
    check (platform_amount + instructor_amount = amount)
);

create index lms_course_payments_user_history_idx
    on public.lms_course_payments (user_id, created_at desc, reference desc);

create unique index lms_course_payments_one_pending_per_course_idx
    on public.lms_course_payments (user_id, course_id)
    where status in ('pending', 'processing');

alter table public.lms_course_payments enable row level security;
revoke all on public.lms_course_payments from public, anon, authenticated;
grant select on public.lms_course_payments to authenticated;

create policy "Learners can read their own course payments"
on public.lms_course_payments for select to authenticated
using (user_id = (select auth.uid()));

create or replace function public.get_admin_lms_payment_settings()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_settings public.lms_payment_settings%rowtype;
begin
    if v_caller_id is null or not exists (
        select 1 from public.users profile
        where profile.id = v_caller_id
          and lower(profile.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    select * into v_settings
    from public.lms_payment_settings
    where id = true;

    return pg_catalog.jsonb_build_object(
        'commission_percent', v_settings.commission_percent,
        'updated_at', v_settings.updated_at
    );
end;
$$;

create or replace function public.update_admin_lms_payment_settings(
    p_commission_percent integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_caller_id uuid := (select auth.uid());
    v_old_percent integer;
begin
    if v_caller_id is null or not exists (
        select 1 from public.users profile
        where profile.id = v_caller_id
          and lower(profile.role) = 'admin'
    ) then
        raise exception 'Admin role required' using errcode = '42501';
    end if;

    if p_commission_percent is null or p_commission_percent not between 0 and 100 then
        raise exception 'Commission must be an integer between 0 and 100'
            using errcode = '22023';
    end if;

    select commission_percent into v_old_percent
    from public.lms_payment_settings
    where id = true
    for update;

    update public.lms_payment_settings
    set commission_percent = p_commission_percent,
        updated_at = pg_catalog.now(),
        updated_by = v_caller_id
    where id = true;

    insert into public.admin_audit_logs (
        actor_id, actor_name, actor_email, action, entity_type, old_data, new_data
    )
    select
        v_caller_id,
        pg_catalog.concat_ws(' ', profile.first_name, profile.second_name),
        profile.email,
        'payment_settings.commission_updated',
        'lms_payment_settings',
        pg_catalog.jsonb_build_object('commission_percent', v_old_percent),
        pg_catalog.jsonb_build_object('commission_percent', p_commission_percent)
    from public.users profile
    where profile.id = v_caller_id;

    return pg_catalog.jsonb_build_object(
        'commission_percent', p_commission_percent,
        'updated_at', pg_catalog.now()
    );
end;
$$;

create or replace function public.get_lms_payment_checkout_config(p_course_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course public.course%rowtype;
    v_destination public.lms_tutor_payment_destinations%rowtype;
    v_commission integer;
begin
    if v_user_id is null or not public.can_learn_lms_course(p_course_id) then
        raise exception 'Course purchase is not available to this account'
            using errcode = '42501';
    end if;

    select * into v_course
    from public.course
    where id = p_course_id and status = 'Published';
    if not found then
        raise exception 'Published course not found' using errcode = 'P0002';
    end if;

    select commission_percent into v_commission
    from public.lms_payment_settings
    where id = true;

    select * into v_destination
    from public.lms_tutor_payment_destinations
    where user_id = v_course.instructor_id;

    return pg_catalog.jsonb_build_object(
        'commission_percent', v_commission,
        'destination_type', v_destination.destination_type,
        'destination_id', v_destination.destination_id
    );
end;
$$;

create or replace function public.create_lms_payment_order(
    p_course_id uuid,
    p_method text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course public.course%rowtype;
    v_commission integer;
    v_platform_amount integer;
    v_payment public.lms_course_payments%rowtype;
    v_existing public.enrollment%rowtype;
begin
    if v_user_id is null or not public.can_learn_lms_course(p_course_id) then
        raise exception 'Course purchase is not available to this account'
            using errcode = '42501';
    end if;
    if p_method is null or p_method not in ('mobile_money', 'card') then
        raise exception 'Payment method must be mobile_money or card'
            using errcode = '22023';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_course_id::text)
    );

    select * into v_course
    from public.course
    where id = p_course_id and status = 'Published'
    for share;
    if not found then
        raise exception 'Published course not found' using errcode = 'P0002';
    end if;
    if v_course.price < 500 or v_course.price > 10000000
       or coalesce(v_course.currency, 'UGX') <> 'UGX' then
        raise exception 'Course price is not supported by MakyPay'
            using errcode = '22023';
    end if;
    if p_method = 'card' and v_course.price > 100000 then
        raise exception 'Card payments are limited to UGX 100,000 per payment'
            using errcode = '22023';
    end if;
    if v_course.instructor_id is null then
        raise exception 'Course tutor is not available for payouts'
            using errcode = '22023';
    end if;

    select * into v_existing
    from public.enrollment
    where user_id = v_user_id and course_id = p_course_id
    order by attempt_number desc
    limit 1
    for update;
    if found and (
        v_existing.completed_at is not null
        or v_existing.expires_at > pg_catalog.now()
    ) then
        raise exception 'An active or completed enrollment already exists'
            using errcode = '23505';
    end if;

    select commission_percent into v_commission
    from public.lms_payment_settings
    where id = true;
    v_platform_amount := pg_catalog.round(
        v_course.price::numeric * v_commission / 100
    )::integer;

    if v_commission < 100 and not exists (
        select 1 from public.lms_tutor_payment_destinations destination
        where destination.user_id = v_course.instructor_id
    ) then
        raise exception 'Course tutor has not configured a MakyPay payout destination'
            using errcode = '22023';
    end if;

    insert into public.lms_course_payments (
        user_id, course_id, instructor_id, course_title, course_slug, method,
        amount, currency, commission_percent, platform_amount, instructor_amount
    )
    values (
        v_user_id, v_course.id, v_course.instructor_id, v_course.title, v_course.slug,
        p_method, v_course.price, 'UGX', v_commission, v_platform_amount,
        v_course.price - v_platform_amount
    )
    returning * into v_payment;

    return pg_catalog.to_jsonb(v_payment);
end;
$$;

create or replace function public.set_lms_tutor_payment_destination(
    p_destination_type text,
    p_settlement_method text,
    p_destination_id text,
    p_masked_last_four text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_destination public.lms_tutor_payment_destinations%rowtype;
begin
    if v_user_id is null or not exists (
        select 1 from public.users profile
        where profile.id = v_user_id and lower(profile.role) = 'tutor'
    ) then
        raise exception 'Tutor role required' using errcode = '42501';
    end if;
    if p_destination_type is null
       or p_settlement_method is null
       or p_destination_type not in ('merchant', 'subaccount')
       or p_settlement_method not in ('merchant', 'mobile_money', 'bank')
       or (p_settlement_method = 'merchant' and p_destination_type <> 'merchant')
       or (p_settlement_method <> 'merchant' and p_destination_type <> 'subaccount')
       or p_destination_id is null
       or pg_catalog.length(p_destination_id) > 100
       or (p_masked_last_four is not null
           and p_masked_last_four !~ '^[0-9]{4}$') then
        raise exception 'Invalid MakyPay payout destination'
            using errcode = '22023';
    end if;

    insert into public.lms_tutor_payment_destinations (
        user_id, destination_type, settlement_method, destination_id,
        masked_last_four, updated_at
    )
    values (
        v_user_id, p_destination_type, p_settlement_method, p_destination_id,
        p_masked_last_four, pg_catalog.now()
    )
    on conflict (user_id) do update
    set destination_type = excluded.destination_type,
        settlement_method = excluded.settlement_method,
        destination_id = excluded.destination_id,
        masked_last_four = excluded.masked_last_four,
        updated_at = excluded.updated_at
    returning * into v_destination;

    return pg_catalog.jsonb_build_object(
        'settlement_method', v_destination.settlement_method,
        'masked_last_four', v_destination.masked_last_four,
        'updated_at', v_destination.updated_at
    );
end;
$$;

create or replace function public.cancel_lms_payment_order(p_reference uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
    update public.lms_course_payments
    set status = 'failed',
        updated_at = pg_catalog.now()
    where reference = p_reference
      and status = 'pending'
      and provider_transaction_id is null;
    return found;
end;
$$;

create or replace function public.process_lms_makypay_payment(
    p_reference uuid,
    p_transaction_id text,
    p_provider_reference text,
    p_status text,
    p_net_amount integer,
    p_currency text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_payment public.lms_course_payments%rowtype;
    v_course public.course%rowtype;
    v_previous public.enrollment%rowtype;
    v_attempt_number integer := 1;
    v_start timestamptz := pg_catalog.now();
    v_progress jsonb;
    v_enrollment public.enrollment%rowtype;
begin
    if p_status is null or p_status not in ('completed', 'failed', 'cancelled') then
        raise exception 'Unsupported MakyPay transaction status'
            using errcode = '22023';
    end if;

    select * into v_payment
    from public.lms_course_payments
    where reference = p_reference
    for update;
    if not found then
        raise exception 'Payment reference not found' using errcode = 'P0002';
    end if;

    if v_payment.status = 'completed' then
        if v_payment.provider_transaction_id is distinct from p_transaction_id then
            raise exception 'Payment was already completed by another transaction'
                using errcode = '23505';
        end if;
        select * into v_enrollment
        from public.enrollment
        where user_id = v_payment.user_id
          and course_id = v_payment.course_id
        order by attempt_number desc
        limit 1;
        return pg_catalog.jsonb_build_object(
            'payment', pg_catalog.to_jsonb(v_payment),
            'enrollment', pg_catalog.to_jsonb(v_enrollment)
        );
    end if;
    if v_payment.status in ('failed', 'cancelled') then
        return pg_catalog.jsonb_build_object(
            'payment', pg_catalog.to_jsonb(v_payment),
            'enrollment', null
        );
    end if;

    if p_status = 'failed' or p_status = 'cancelled' then
        update public.lms_course_payments
        set status = p_status,
            provider_transaction_id = p_transaction_id,
            provider_reference = p_provider_reference,
            updated_at = pg_catalog.now()
        where reference = p_reference
        returning * into v_payment;
        return pg_catalog.jsonb_build_object(
            'payment', pg_catalog.to_jsonb(v_payment),
            'enrollment', null
        );
    end if;

    if p_net_amount is distinct from v_payment.amount
       or p_currency is distinct from v_payment.currency
       or p_transaction_id is null
       or p_transaction_id = '' then
        raise exception 'Verified MakyPay amount or currency does not match the order'
            using errcode = '22023';
    end if;

    select * into v_course
    from public.course
    where id = v_payment.course_id
    for share;
    if not found then
        raise exception 'Purchased course no longer exists' using errcode = 'P0002';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_payment.user_id::text),
        pg_catalog.hashtext(v_payment.course_id::text)
    );

    select * into v_previous
    from public.enrollment
    where user_id = v_payment.user_id and course_id = v_payment.course_id
    order by attempt_number desc
    limit 1
    for update;

    if found then
        if v_previous.completed_at is not null or v_previous.expires_at > v_start then
            v_enrollment := v_previous;
        else
            v_attempt_number := v_previous.attempt_number + 1;
            select coalesce(
                pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object(
                        'lesson_id', progress.lesson_id,
                        'completed_at', progress.completed_at
                    )
                    order by progress.lesson_id
                ),
                '[]'::jsonb
            )
            into v_progress
            from public.lesson_progress progress
            join public.lesson lesson on lesson.id = progress.lesson_id
            join public.module module on module.id = lesson.module_id
            where progress.user_id = v_payment.user_id
              and module.course_id = v_payment.course_id
              and progress.completed_at is not null;

            update public.enrollment
            set progress_snapshot = v_progress
            where id = v_previous.id;

            update public.lesson_progress progress
            set completed_at = null
            from public.lesson lesson
            join public.module module on module.id = lesson.module_id
            where progress.lesson_id = lesson.id
              and module.course_id = v_payment.course_id
              and progress.user_id = v_payment.user_id;
        end if;
    end if;

    if v_enrollment.id is null then
        insert into public.enrollment (
            user_id, course_id, created_at, updated_at, starts_at, timeframe_days,
            weekly_plan_snapshot, expires_at, attempt_number
        )
        values (
            v_payment.user_id, v_payment.course_id, v_start, v_start, v_start,
            v_course.timeframe_days, v_course.weekly_plan,
            v_start + pg_catalog.make_interval(days => v_course.timeframe_days * 2),
            v_attempt_number
        )
        returning * into v_enrollment;
    end if;

    update public.lms_course_payments
    set status = 'completed',
        provider_transaction_id = p_transaction_id,
        provider_reference = p_provider_reference,
        updated_at = pg_catalog.now(),
        completed_at = pg_catalog.now()
    where reference = p_reference
    returning * into v_payment;

    return pg_catalog.jsonb_build_object(
        'payment', pg_catalog.to_jsonb(v_payment),
        'enrollment', pg_catalog.to_jsonb(v_enrollment)
    );
end;
$$;

revoke all on function public.get_admin_lms_payment_settings()
    from public, anon, authenticated;
grant execute on function public.get_admin_lms_payment_settings()
    to authenticated;

revoke all on function public.update_admin_lms_payment_settings(integer)
    from public, anon, authenticated;
grant execute on function public.update_admin_lms_payment_settings(integer)
    to authenticated;

revoke all on function public.get_lms_payment_checkout_config(uuid)
    from public, anon;
grant execute on function public.get_lms_payment_checkout_config(uuid)
    to authenticated;

revoke all on function public.create_lms_payment_order(uuid, text)
    from public, anon;
grant execute on function public.create_lms_payment_order(uuid, text)
    to authenticated;

revoke all on function public.set_lms_tutor_payment_destination(text, text, text, text)
    from public, anon, authenticated;
grant execute on function public.set_lms_tutor_payment_destination(text, text, text, text)
    to authenticated;

revoke all on function public.cancel_lms_payment_order(uuid)
    from public, anon, authenticated;
grant execute on function public.cancel_lms_payment_order(uuid)
    to service_role;

revoke all on function public.process_lms_makypay_payment(
    uuid, text, text, text, integer, text
) from public, anon, authenticated;
grant execute on function public.process_lms_makypay_payment(
    uuid, text, text, text, integer, text
) to service_role;

create or replace function public.create_lms_enrollment(p_course_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := (select auth.uid());
    v_course public.course%rowtype;
    v_previous public.enrollment%rowtype;
    v_attempt_number integer := 1;
    v_start timestamptz := pg_catalog.now();
    v_progress jsonb;
    v_enrollment public.enrollment%rowtype;
begin
    if v_user_id is null then
        raise exception 'Authentication is required' using errcode = '42501';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_course_id::text)
    );

    select * into v_course
    from public.course c
    where c.id = p_course_id and c.status = 'Published'
    for share;
    if not found then
        raise exception 'Published course not found' using errcode = 'P0002';
    end if;
    if v_course.price > 0 then
        raise exception 'Payment is required before enrolling in this course'
            using errcode = '42501';
    end if;
    if not public.can_learn_lms_course(p_course_id) then
        raise exception 'Only students and tutors learning another tutor''s published course may enroll'
            using errcode = '42501';
    end if;

    select * into v_previous
    from public.enrollment e
    where e.user_id = v_user_id and e.course_id = p_course_id
    order by e.attempt_number desc
    limit 1
    for update;

    if found then
        if v_previous.completed_at is not null then
            raise exception 'This course has already been completed'
                using errcode = '23505';
        end if;
        if v_previous.expires_at > v_start then
            raise exception 'An active course enrollment already exists'
                using errcode = '23505';
        end if;

        v_attempt_number := v_previous.attempt_number + 1;
        select coalesce(
            pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'lesson_id', lp.lesson_id,
                    'completed_at', lp.completed_at
                )
                order by lp.lesson_id
            ),
            '[]'::jsonb
        )
        into v_progress
        from public.lesson_progress lp
        join public.lesson l on l.id = lp.lesson_id
        join public.module m on m.id = l.module_id
        where lp.user_id = v_user_id
          and m.course_id = p_course_id
          and lp.completed_at is not null;

        update public.enrollment
        set progress_snapshot = v_progress
        where id = v_previous.id;

        update public.lesson_progress lp
        set completed_at = null
        from public.lesson l
        join public.module m on m.id = l.module_id
        where lp.lesson_id = l.id
          and m.course_id = p_course_id
          and lp.user_id = v_user_id;
    end if;

    insert into public.enrollment (
        user_id, course_id, created_at, updated_at, starts_at, timeframe_days,
        weekly_plan_snapshot, expires_at, attempt_number
    )
    values (
        v_user_id, p_course_id, v_start, v_start, v_start, v_course.timeframe_days,
        v_course.weekly_plan,
        v_start + pg_catalog.make_interval(days => v_course.timeframe_days * 2),
        v_attempt_number
    )
    returning * into v_enrollment;

    return pg_catalog.to_jsonb(v_enrollment);
end;
$$;

revoke all on function public.create_lms_enrollment(uuid) from public, anon, authenticated;
grant execute on function public.create_lms_enrollment(uuid) to authenticated;
