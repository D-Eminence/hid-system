-- 0170 Admin dashboard counts: the super admin's activity figures and the
-- System health page's message failures (monitoring plan, owner-approved
-- 3 December 2026, "approve the monitoring plan"). Written on
-- staging-novu-ci-20261005 at f1c068f9 (0001-0164 applied) as 0165;
-- renumbered 0170 when merged with staging at d4879bb9 (release J-3,
-- 0001-0169 applied, 0165-0169 live in production). Only the number changed:
-- its messages, correlation id and source_system name it.
--
-- The number is PROVISIONAL: 0170 is the next contiguous number on this
-- base, so the release contract (every prefix from 0001 to the last one) and
-- the ledger accept it. Other branches hold 0170 onwards provisionally too
-- (the department lanes, EARN-1's 0210-0214); numbers are given at merge, in
-- release order, and only the number then changes (its messages,
-- correlation id and source_system name it). It reads nothing another
-- pending migration creates, and nothing 0165-0169 change. The declaration in
-- config/production-schema-compatibility.json lists it as an unsigned draft
-- until the owner signs this file; until then the deploy controller refuses
-- it as an unreviewed pending migration.
--
-- Why a migration at all: identity-api's runtime role has no rights on the
-- notification and ehr schemas, nor on auth.sessions' history beyond its own
-- session work, and the dashboard must count across them. Counts only: these
-- functions return numbers per day or per fixed code, never a row, an id, a
-- name, a contact or a correlation id.
--
-- What it changes (nothing else):
-- D1 auth.permissions       one code, platform.dashboard.read: read the
--                           super-admin dashboard figures (GET
--                           /admin/overview/activity and GET
--                           /admin/operations/health). The website already
--                           shows those cards only to holders of this code
--                           (Dashboard.tsx, "Super admin only"); no migration
--                           defined it until now.
-- D2 auth.role_permissions  two rows: platform_super_admin and
--                           platform_admin, the two roles 0027's
--                           last-super-admin guard counts as super admins.
--                           platform_operations_admin and security_auditor
--                           keep platform.operations.read and do not get it.
-- D3 audit.events           one row per role row added, as the system actor
--                           (as 0164 F3): auth.role-permission.add, resource
--                           role-permission "<role>/platform.dashboard.read".
-- D4 identity.admin_activity_counts(requested_days integer): one row per UTC
--    day for the last requested_days days (1-90, the API's longest period;
--    today included, oldest first, zero-filled): signups (identity.patients created that day),
--    registrations_completed (identity.registration_cases created that day
--    that ended with a Health ID: approved_new_identity,
--    resolved_existing_identity or linked_existing), appointments_booked
--    (ehr.appointments booked that day, any status) and active_accounts
--    (distinct accounts with a sign-in or refresh that day: auth.sessions
--    issued that day, service sessions left out). Sealed demo and sealed QA
--    patients, facilities and accounts are left out, as the platform overview
--    leaves them out. The clock is read once per call.
-- D5 identity.admin_message_failures(requested_hours integer): failed
--    messages in the last requested_hours hours (1-168) by fixed code:
--    notification.delivery_attempts with outcome definitive_failure (its
--    safe_code), ehr.appointment_email_outbox and ehr.appointment_sms_outbox
--    rows that failed (their error code), and
--    identity.emergency_contact_notifications that failed or expired (their
--    safe code, else their closing reason). Codes are upper-cased; a missing
--    one is UNSPECIFIED. Sealed facilities are left out of the appointment
--    and emergency-contact counts (delivery attempts carry no facility).
-- D6 identity.admin_activity_summary(requested_days integer): one row of
--    totals for the dashboard's People, Care activity and Migrate cards, so
--    the activity answer keeps the shape the website already reads. People
--    (patients not deleted, sealed members left out): accounts (patients
--    with a sign-in account, account_id not null; identity-api divides by
--    it for its two percentages); of those, NIN verified
--    (patient_assurance_states NIN_VERIFIED), profiles complete
--    (profile_percent 100) and with a sign-in or refresh in the period;
--    patients sharing with a facility now (an active, unexpired, unrevoked
--    consent grant that is neither break-glass nor the facility's
--    own-patient grant), with an active access PIN; patients created in the
--    period and in the period before it. Care and Migrate, in the period
--    (1-90 days), sealed facilities left out: visits (encounters started in
--    the period, leaving out Migrate's "Imported paper records" encounter,
--    0113's imported_paper_records, and cancelled and entered-in-error
--    ones), break-glass grants (emergency access), Health IDs created at
--    outreach, OCR pages read.
--    A figure the function cannot read whole is NULL ("not measured"), never
--    a short count: encounters only when the caller is a member of
--    ehr.encounters' owner (its encounters_owner_read policy), OCR pages
--    only when the caller is ocr.page_usage's owner (its page_usage_owner
--    policy). Health records, lab requests, prescriptions, records moved and
--    Ask answers are not counted here: their tables force row-level security
--    with no owner policy, and this migration adds no policy.
-- All three functions: plpgsql, STABLE, SECURITY DEFINER, search_path pg_catalog,
-- pg_temp, owned by identity.patients' owner (as 0120), EXECUTE for
-- hid_identity_runtime and hid_schema_test_runtime only (here and in
-- runtime-grants.sql). Each first refuses 42501 PLATFORM_DASHBOARD_REQUIRED
-- unless the session account (platform.current_account_id()) holds
-- platform.dashboard.read; then 22023 for an argument out of range. Each
-- reads the sealed demo and QA ids once per call (identity.sealed_*_ids)
-- and leaves them out with one anti-join per table, not a SECURITY DEFINER
-- helper call per row; auth.sessions is read once per function, bounded to
-- the period. auth.sessions has no index on issued_at, so that read is
-- still a sequential scan; an index is a separate step (CREATE INDEX
-- CONCURRENTLY cannot run inside this file's transaction), not part of
-- this migration.
-- Row-level security: identity.patients, ehr.appointments and the two
-- appointment outboxes enable it without FORCE, and notification.delivery_
-- attempts, identity.emergency_contact_notifications and auth.sessions have
-- none, so the owner reads them whole; identity.consent_grants enables it
-- without FORCE, and identity.patient_access_pins and
-- identity.patient_assurance_states have none. identity.registration_cases forces it:
-- its rows are read through 0027's registration_cases_platform_review_read
-- policy (platform.identity-review.read), which both roles above hold. No
-- table, column, policy or index changes.
--
-- Locks, taken first, NOWAIT, as 0164 takes them: SHARE ROW EXCLUSIVE on
-- auth.role_permissions (the role table cannot change between the
-- preconditions and the post-checks; readers go on), ROW EXCLUSIVE on
-- auth.permissions and audit.events, ROW SHARE on auth.roles and on the
-- tables audit.events' foreign keys open. The attempt is made 50 times, 100 ms
-- apart; when this transaction already holds an earlier migration's locks,
-- once. Both refusals begin "0170: " and end "run the release again at a
-- quieter time" (55P03, nothing applied).
--
-- Undo (not in the ledger; a migration only if the owner signs it): drop the
-- three functions, take the two rows out of auth.role_permissions (or mark the
-- code inactive). The dashboard cards then say they cannot be read.
--
-- 0. Locks. 1. Preconditions (55000, nothing applied): 0164 applied; every
--    table the functions read is there; "0170: already applied" when the
--    code, exactly the two rows and the three functions are there; "0170: the role
--    table is not in the reviewed state" when the code or a row is there
--    otherwise; both roles exist and are active;
--    auth.account_has_platform_permission and platform.current_account_id,
--    the gate every function calls first, are as 0001-0164 leave them (md5
--    of their bodies pinned, as 0164 pins its dependency). 2. D1-D3.
--    3. Post-checks. 4. D4-D6 and their owners and grants, then a post-check
--    (55000, nothing applied): each function is plpgsql, STABLE, SECURITY
--    DEFINER, with exactly search_path pg_catalog, pg_temp, owned by
--    identity.patients' owner, and EXECUTE is held by the owner and each of
--    hid_identity_runtime and hid_schema_test_runtime that exists, and by
--    nobody else (PUBLIC included; grantees read from pg_roles by oid).

do $hid0170$
declare
  v_attempt integer := 0;
  v_holding boolean := exists (
    select 1 from pg_locks held
      join pg_class relation on relation.oid = held.relation
      join pg_namespace namespace on namespace.oid = relation.relnamespace
     where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
       and held.database = (select database_row.oid from pg_database database_row
                             where database_row.datname = current_database())
       and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')
       and namespace.nspname <> 'migration');
  v_missing text;
  v_reason constant text := 'Monitoring plan: super-admin dashboard figures (owner, 3 December 2026)';
  v_correlation constant text := '0170-admin-dashboard-counts';
  v_rows_expected constant text := 'platform_admin platform.dashboard.read,platform_super_admin platform.dashboard.read';
  v_rows_before text;
  v_audited integer;
  -- The gate every function calls first, as 0001-0164 leave it (0164 pins its own dependency the same way).
  v_permission_check_md5 constant text := '2145c72b864abf1b69d23d96265e5ba7';
  v_current_account_md5 constant text := 'b715ffe72856836d13ab16656fa6e94a';
begin
  -- 0. The locks, NOWAIT.
  loop
  v_attempt := v_attempt + 1;
  begin
  lock table auth.role_permissions in share row exclusive mode nowait;
  lock table auth.permissions, audit.events in row exclusive mode nowait;
  lock table auth.roles, auth.accounts, identity.staff_facility_memberships, identity.organizations,
             identity.facilities, identity.patients
    in row share mode nowait;
  exit;
  exception when lock_not_available then
    if v_holding then
      raise exception using errcode = '55P03',
        message = '0170: auth.role_permissions, auth.permissions, audit.events or a table their rows reference is '
          || 'busy, and this transaction already holds an earlier migration''s locks, so it does not wait; nothing '
          || 'applied; run the release again at a quieter time';
    end if;
    if v_attempt >= 50 then
      raise exception using errcode = '55P03',
        message = '0170: auth.role_permissions, auth.permissions, audit.events or a table their rows reference '
          || 'stayed busy for 5 seconds; nothing applied; run the release again at a quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  -- 1. Preconditions.
  if to_regclass('ehr.ed_attendances') is null
     or not exists (select 1 from auth.permissions where code = 'ehr.ed.read') then
    raise exception using errcode = '55000', message = '0170: 0001-0164 must be applied first';
  end if;
  select string_agg(wanted.name, ', ' order by wanted.name) into v_missing
    from (values ('identity.patients'), ('identity.registration_cases'), ('ehr.appointments'),
                 ('auth.sessions'), ('notification.delivery_attempts'), ('ehr.appointment_email_outbox'),
                 ('ehr.appointment_sms_outbox'), ('identity.emergency_contact_notifications'),
                 ('identity.patient_assurance_states'), ('identity.patient_access_pins'), ('identity.consent_grants'),
                 ('ehr.encounters'), ('identity.outreach_registration_health_ids'), ('ocr.page_usage'))
         wanted(name)
   where to_regclass(wanted.name) is null;
  if v_missing is not null then
    raise exception using errcode = '55000', message = '0170: tables missing: ' || v_missing;
  end if;
  select string_agg(wanted.name, ', ' order by wanted.name) into v_missing
    from (values ('auth.account_has_platform_permission(uuid,text)'), ('platform.current_account_id()'),
                 ('identity.sealed_demo_ids(text)'), ('identity.sealed_qa_ids(text)'),
                 ('identity.sealed_demo_facility(uuid)'), ('identity.sealed_qa_facility(uuid)'))
         wanted(name)
   where to_regprocedure(wanted.name) is null;
  if v_missing is not null then
    raise exception using errcode = '55000', message = '0170: functions missing: ' || v_missing;
  end if;
  if (select md5(proc.prosrc) from pg_proc proc
       where proc.oid = to_regprocedure('auth.account_has_platform_permission(uuid,text)'))
       is distinct from v_permission_check_md5
     or (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure('platform.current_account_id()'))
       is distinct from v_current_account_md5 then
    raise exception using errcode = '55000',
      message = '0170: auth.account_has_platform_permission or platform.current_account_id is not as 0001-0164 leave '
        || 'it; nothing applied';
  end if;

  if (select count(*) from auth.permissions where code = 'platform.dashboard.read' and active) = 1
     and (select string_agg(grant_row.role_code || ' ' || grant_row.permission_code, ','
                            order by grant_row.role_code collate "C")
            from auth.role_permissions grant_row where grant_row.permission_code = 'platform.dashboard.read')
         is not distinct from v_rows_expected
     and to_regprocedure('identity.admin_activity_counts(integer)') is not null
     and to_regprocedure('identity.admin_message_failures(integer)') is not null
     and to_regprocedure('identity.admin_activity_summary(integer)') is not null then
    raise exception using errcode = '55000', message = '0170: already applied';
  end if;
  if exists (select 1 from auth.permissions where code = 'platform.dashboard.read')
     or exists (select 1 from auth.role_permissions where permission_code = 'platform.dashboard.read')
     or to_regprocedure('identity.admin_activity_counts(integer)') is not null
     or to_regprocedure('identity.admin_message_failures(integer)') is not null
     or to_regprocedure('identity.admin_activity_summary(integer)') is not null then
    raise exception using errcode = '55000',
      message = '0170: the role table is not in the reviewed state (platform.dashboard.read, one of its rows or '
        || 'one of the three count functions is there, but not exactly what 0170 leaves); nothing applied';
  end if;
  select string_agg(code, ', ' order by code) into v_missing
    from (values ('platform_super_admin'), ('platform_admin')) wanted(code)
   where not exists (select 1 from auth.roles role_row where role_row.code = wanted.code and role_row.active);
  if v_missing is not null then
    raise exception using errcode = '55000', message = '0170: role missing or inactive: ' || v_missing;
  end if;

  select string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' ' || grant_row.granted_at::text, ','
                    order by grant_row.role_code collate "C", grant_row.permission_code collate "C")
    into v_rows_before from auth.role_permissions grant_row;

  -- 2. D1. The code.
  insert into auth.permissions (code, description) values
    ('platform.dashboard.read',
     'Read the super-admin dashboard figures: activity counts, public-site visits and System health (0170)');

  -- D2. The two rows.
  insert into auth.role_permissions (role_code, permission_code) values
    ('platform_super_admin', 'platform.dashboard.read'), ('platform_admin', 'platform.dashboard.read');

  -- D3. One audit row per role row, as the system actor.
  insert into audit.events (
    correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use, reason,
    provenance, source_system, details
  )
  select v_correlation, 'system', 'auth.role-permission.add', 'success', 'role-permission',
         grant_row.role_code || '/' || grant_row.permission_code, 'healthcare-operations', v_reason, 'migration',
         'hid-0170',
         jsonb_build_object('roleCode', grant_row.role_code, 'permissionCode', grant_row.permission_code,
           'migration', '0170', 'decision', 'monitoring plan approved 3 December 2026')
    from auth.role_permissions grant_row
   where grant_row.permission_code = 'platform.dashboard.read'
   order by grant_row.role_code collate "C";

  -- 3. Post-checks.
  select count(*) into v_audited from audit.events event_row where event_row.correlation_id = v_correlation;
  if (select string_agg(grant_row.role_code || ' ' || grant_row.permission_code, ','
                        order by grant_row.role_code collate "C")
        from auth.role_permissions grant_row where grant_row.permission_code = 'platform.dashboard.read')
     is distinct from v_rows_expected
     or (select string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' ' || grant_row.granted_at::text,
                           ',' order by grant_row.role_code collate "C", grant_row.permission_code collate "C")
           from auth.role_permissions grant_row where grant_row.permission_code <> 'platform.dashboard.read')
        is distinct from v_rows_before
     or v_audited <> 2 then
    raise exception using errcode = '55000', message = '0170: post-check failed';
  end if;
end
$hid0170$;

-- 4. D4. Activity per UTC day.
create function identity.admin_activity_counts(requested_days integer)
returns table (day date, signups bigint, registrations_completed bigint, appointments_booked bigint,
  active_accounts bigint)
language plpgsql stable security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  -- The clock is read once, so the days and the window always agree (also across 00:00 UTC).
  checked_at timestamptz := clock_timestamp();
  last_day date;
  first_day date;
  window_start timestamptz;
  sealed_patients uuid[];
  sealed_accounts uuid[];
  sealed_facilities uuid[];
begin
  if platform.current_account_id() is null
     or not auth.account_has_platform_permission(platform.current_account_id(), 'platform.dashboard.read') then
    raise exception using errcode = '42501', message = 'PLATFORM_DASHBOARD_REQUIRED';
  end if;
  if requested_days is null or requested_days not between 1 and 90 then
    raise exception using errcode = '22023', message = 'Invalid activity period';
  end if;
  last_day := (checked_at at time zone 'UTC')::date;
  first_day := last_day - (requested_days - 1);
  window_start := first_day::timestamp at time zone 'UTC';
  -- The sealed demo and QA members, read once per call (each table below leaves them out with one anti-join, not a
  -- helper call per row).
  sealed_patients := identity.sealed_demo_ids('patient') || identity.sealed_qa_ids('patient');
  sealed_accounts := identity.sealed_demo_ids('account') || identity.sealed_qa_ids('account');
  sealed_facilities := identity.sealed_demo_ids('facility') || identity.sealed_qa_ids('facility');
  return query
  with days as (
    select generate_series(first_day, last_day, interval '1 day')::date as day
  ), patient_days as (
    select (patient.created_at at time zone 'UTC')::date as day, count(*) as total
      from identity.patients patient
     where patient.created_at >= window_start and patient.created_at <= checked_at
       and not exists (select 1 from unnest(sealed_patients) sealed(id) where sealed.id = patient.id)
     group by 1
  ), registration_days as (
    select (registration.created_at at time zone 'UTC')::date as day, count(*) as total
      from identity.registration_cases registration
     where registration.created_at >= window_start and registration.created_at <= checked_at
       and registration.status in ('approved_new_identity', 'resolved_existing_identity', 'linked_existing')
       and not exists (select 1 from unnest(sealed_facilities) sealed(id) where sealed.id = registration.facility_id)
     group by 1
  ), appointment_days as (
    select (appointment.booked_at at time zone 'UTC')::date as day, count(*) as total
      from ehr.appointments appointment
     where appointment.booked_at >= window_start and appointment.booked_at <= checked_at
       and not exists (select 1 from unnest(sealed_facilities) sealed(id) where sealed.id = appointment.facility_id)
     group by 1
  ), active_days as (
    -- One pass over the period's sessions.
    select (session_row.issued_at at time zone 'UTC')::date as day, count(distinct session_row.account_id) as total
      from auth.sessions session_row
     where session_row.issued_at >= window_start and session_row.issued_at <= checked_at
       and session_row.authentication_method <> 'service'
       and not exists (select 1 from unnest(sealed_accounts) sealed(id) where sealed.id = session_row.account_id)
     group by 1
  )
  select days.day, coalesce(patient_days.total, 0)::bigint, coalesce(registration_days.total, 0)::bigint,
         coalesce(appointment_days.total, 0)::bigint, coalesce(active_days.total, 0)::bigint
    from days
    left join patient_days on patient_days.day = days.day
    left join registration_days on registration_days.day = days.day
    left join appointment_days on appointment_days.day = days.day
    left join active_days on active_days.day = days.day
   order by days.day;
end
$$;

comment on function identity.admin_activity_counts(integer) is
  '0170: the super-admin dashboard''s activity, one row per UTC day for the last 1-90 days (today included, zero-filled): new patients (signups), facility registrations that ended with a Health ID, appointments booked, distinct accounts signed in or refreshed (service sessions left out). Sealed demo and QA members left out. Counts only. Identity runtime; refuses 42501 PLATFORM_DASHBOARD_REQUIRED unless the session account holds platform.dashboard.read (the route checks it too).';

-- D5. Failed messages by fixed code.
create function identity.admin_message_failures(requested_hours integer)
returns table (code text, failures bigint)
language plpgsql stable security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  window_start timestamptz;
  sealed_facilities uuid[];
begin
  if platform.current_account_id() is null
     or not auth.account_has_platform_permission(platform.current_account_id(), 'platform.dashboard.read') then
    raise exception using errcode = '42501', message = 'PLATFORM_DASHBOARD_REQUIRED';
  end if;
  if requested_hours is null or requested_hours not between 1 and 168 then
    raise exception using errcode = '22023', message = 'Invalid message failure window';
  end if;
  window_start := clock_timestamp() - make_interval(hours => requested_hours);
  sealed_facilities := identity.sealed_demo_ids('facility') || identity.sealed_qa_ids('facility');
  return query
  with failed as (
    select coalesce(attempt.safe_code, 'UNSPECIFIED') as failure_code
      from notification.delivery_attempts attempt
     where attempt.outcome = 'definitive_failure' and attempt.attempted_at >= window_start
    union all
    select coalesce(upper(email.last_error_code), 'UNSPECIFIED')
      from ehr.appointment_email_outbox email
     where email.state = 'failed' and email.finished_at >= window_start
       and not exists (select 1 from unnest(sealed_facilities) sealed(id) where sealed.id = email.facility_id)
    union all
    select coalesce(sms.last_error_code, 'UNSPECIFIED')
      from ehr.appointment_sms_outbox sms
     where sms.state = 'failed' and sms.created_at >= window_start
       and not exists (select 1 from unnest(sealed_facilities) sealed(id) where sealed.id = sms.facility_id)
    union all
    select coalesce(upper(alert.last_safe_code), upper(alert.closed_reason), 'UNSPECIFIED')
      from identity.emergency_contact_notifications alert
     where alert.status in ('failed', 'expired') and alert.updated_at >= window_start
       and not exists (select 1 from unnest(sealed_facilities) sealed(id) where sealed.id = alert.facility_id)
  )
  select case when failed.failure_code ~ '^[A-Z][A-Z0-9_]{1,79}$' then failed.failure_code else 'UNSPECIFIED' end,
         count(*)::bigint
    from failed
   group by 1
   order by 2 desc, 1;
end
$$;

comment on function identity.admin_message_failures(integer) is
  '0170: failed messages in the last 1-168 hours by fixed upper-case code (UNSPECIFIED when none): notification delivery attempts with a definitive failure, failed appointment emails and SMS, failed or expired emergency-contact alerts (sealed facilities left out). Counts only. Identity runtime; refuses 42501 PLATFORM_DASHBOARD_REQUIRED unless the session account holds platform.dashboard.read (the route checks it too).';

-- D6. The People, Care activity and Migrate totals for the period.
create function identity.admin_activity_summary(requested_days integer)
returns table (accounts bigint, verified_accounts bigint, profiles_complete bigint, active_in_period bigint,
  shared_with_facility bigint, access_pins bigint, new_in_period bigint, prev_new_in_period bigint,
  visits bigint, emergency_access bigint, outreach_signups bigint, pages_read bigint)
language plpgsql stable security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  window_start timestamptz;
  previous_start timestamptz;
  checked_at timestamptz := clock_timestamp();
  sealed_patients uuid[];
  sealed_facilities uuid[];
  reads_encounters boolean;
  reads_pages boolean;
begin
  if platform.current_account_id() is null
     or not auth.account_has_platform_permission(platform.current_account_id(), 'platform.dashboard.read') then
    raise exception using errcode = '42501', message = 'PLATFORM_DASHBOARD_REQUIRED';
  end if;
  if requested_days is null or requested_days not between 1 and 90 then
    raise exception using errcode = '22023', message = 'Invalid activity period';
  end if;
  -- The same period as admin_activity_counts: the last requested_days UTC days, today included.
  window_start := (((checked_at at time zone 'UTC')::date - (requested_days - 1))::timestamp) at time zone 'UTC';
  previous_start := window_start - make_interval(days => requested_days);
  -- The sealed demo and QA members, read once per call.
  sealed_patients := identity.sealed_demo_ids('patient') || identity.sealed_qa_ids('patient');
  sealed_facilities := identity.sealed_demo_ids('facility') || identity.sealed_qa_ids('facility');
  -- Forced row-level security hides rows rather than refusing: read a table only where its owner policy admits
  -- this function's owner, and answer NULL otherwise, never a short count.
  reads_encounters := pg_has_role(current_user,
    (select relation.relowner from pg_class relation where relation.oid = 'ehr.encounters'::regclass), 'USAGE');
  reads_pages := current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                                  where relation.oid = 'ocr.page_usage'::regclass);
  return query
  with people as (
    select patient.id, patient.account_id, patient.profile_percent
      from identity.patients patient
     where patient.status <> 'deleted'
       and not exists (select 1 from unnest(sealed_patients) sealed(id) where sealed.id = patient.id)
  ), account_holders as (
    -- accounts, and the denominator of the website's verified and profile-complete percentages: patients with a
    -- sign-in account only.
    select people.id, people.account_id, people.profile_percent from people where people.account_id is not null
  ), created as (
    select count(*) filter (where patient.created_at >= window_start) as in_period,
           count(*) filter (where patient.created_at >= previous_start and patient.created_at < window_start) as before
      from identity.patients patient
     where patient.created_at >= previous_start
       and not exists (select 1 from unnest(sealed_patients) sealed(id) where sealed.id = patient.id)
  )
  select
    (select count(*) from account_holders)::bigint,
    (select count(*) from account_holders
       join identity.patient_assurance_states assurance on assurance.patient_id = account_holders.id
      where assurance.state = 'NIN_VERIFIED')::bigint,
    (select count(*) from account_holders where account_holders.profile_percent >= 100)::bigint,
    -- One pass over the period's sessions, joined once to the account holders.
    (select count(distinct session_row.account_id) from auth.sessions session_row
      where session_row.issued_at >= window_start and session_row.issued_at <= checked_at
        and session_row.authentication_method <> 'service'
        and session_row.account_id in (select account_holders.account_id from account_holders))::bigint,
    (select count(distinct grant_row.patient_id) from identity.consent_grants grant_row
      where grant_row.patient_id in (select people.id from people)
        and grant_row.status = 'active' and grant_row.revoked_at is null and not grant_row.break_glass
        and grant_row.authorization_method is distinct from 'own_facility'
        and grant_row.starts_at <= checked_at and (grant_row.expires_at is null or grant_row.expires_at > checked_at)
        and not exists (select 1 from unnest(sealed_facilities) sealed(id) where sealed.id = grant_row.facility_id))::bigint,
    (select count(*) from people join identity.patient_access_pins pin on pin.patient_id = people.id
      where pin.status = 'active')::bigint,
    (select created.in_period from created)::bigint,
    (select created.before from created)::bigint,
    -- Visits: encounters that started in the period. Migrate's "Imported paper records" encounter (0113) is not a
    -- visit, nor is a cancelled or entered-in-error one.
    case when reads_encounters then
      (select count(*) from ehr.encounters encounter
        where encounter.started_at >= window_start and encounter.started_at <= checked_at
          and not encounter.imported_paper_records
          and encounter.status not in ('cancelled', 'entered_in_error')
          and not exists (select 1 from unnest(sealed_facilities) sealed(id) where sealed.id = encounter.facility_id))::bigint
    end,
    (select count(*) from identity.consent_grants grant_row
      where grant_row.break_glass and grant_row.created_at >= window_start
        and not exists (select 1 from unnest(sealed_facilities) sealed(id) where sealed.id = grant_row.facility_id))::bigint,
    (select count(*) from identity.outreach_registration_health_ids link
      where link.created_at >= window_start
        and not exists (select 1 from unnest(sealed_facilities) sealed(id) where sealed.id = link.facility_id))::bigint,
    case when reads_pages then
      (select coalesce(sum(usage.pages), 0) from ocr.page_usage usage
        where usage.recorded_at >= window_start
          and not exists (select 1 from unnest(sealed_facilities) sealed(id) where sealed.id = usage.facility_id))::bigint
    end;
end
$$;

comment on function identity.admin_activity_summary(integer) is
  '0170: the super-admin dashboard''s People, Care activity and Migrate totals for the last 1-90 UTC days (today included): patients with a sign-in account (not deleted), of those NIN verified, profiles complete and signed in during the period; patients sharing with a facility now, with an active access PIN, created in the period and the period before; visits (encounters started, not imported paper records, not cancelled or entered in error), break-glass grants, Health IDs created at outreach and OCR pages in the period. Sealed demo and QA members left out. NULL where a forced row-level security policy does not admit the owner (never a short count). Counts only. Identity runtime; refuses 42501 PLATFORM_DASHBOARD_REQUIRED unless the session account holds platform.dashboard.read (the route checks it too).';

-- Owners, ACLs and grants (here and in runtime-grants.sql), then their post-check.
do $hid0170owners$
declare
  owner_name name := (select pg_get_userbyid(relowner) from pg_class where oid = 'identity.patients'::regclass);
  role_name text;
  v_functions constant regprocedure[] := array['identity.admin_activity_counts(integer)'::regprocedure,
    'identity.admin_message_failures(integer)'::regprocedure, 'identity.admin_activity_summary(integer)'::regprocedure];
  v_mismatch text;
begin
  if owner_name <> current_user then
    if not (pg_has_role(current_user, owner_name, 'USAGE') and pg_has_role(current_user, owner_name, 'SET')) then
      raise exception using errcode = '42501', message = format(
        '0170: the applier (%s) must INHERIT and SET ROLE to the owner of identity.patients (%s)', current_user, owner_name);
    end if;
    execute format('alter function identity.admin_activity_counts(integer) owner to %I', owner_name);
    execute format('alter function identity.admin_message_failures(integer) owner to %I', owner_name);
    execute format('alter function identity.admin_activity_summary(integer) owner to %I', owner_name);
  end if;
  revoke all on function identity.admin_activity_counts(integer), identity.admin_message_failures(integer),
    identity.admin_activity_summary(integer) from public;
  foreach role_name in array array['hid_identity_runtime', 'hid_schema_test_runtime'] loop
    if exists (select 1 from pg_roles where rolname = role_name) then
      execute format('grant execute on function identity.admin_activity_counts(integer), '
        || 'identity.admin_message_failures(integer), identity.admin_activity_summary(integer) to %I', role_name);
    end if;
  end loop;

  -- Post-check (55000, nothing applied): each function is plpgsql, STABLE, SECURITY DEFINER, with exactly
  -- search_path pg_catalog, pg_temp and no other setting, owned by identity.patients' owner; EXECUTE is held by the
  -- owner and by each of the two runtimes that exists, and by nobody else (PUBLIC included).
  select string_agg(proc.oid::regprocedure::text, ', ' order by proc.oid::regprocedure::text) into v_mismatch
    from unnest(v_functions) wanted(oid)
    left join pg_proc proc on proc.oid = wanted.oid
   where proc.oid is null
      or proc.proowner is distinct from (select relowner from pg_class where oid = 'identity.patients'::regclass)
      or not proc.prosecdef or proc.provolatile <> 's'
      or proc.prolang is distinct from (select language_row.oid from pg_language language_row where language_row.lanname = 'plpgsql')
      or proc.proconfig is distinct from array['search_path=pg_catalog, pg_temp']::text[];
  if v_mismatch is not null then
    raise exception using errcode = '55000',
      message = '0170: post-check failed: owner, SECURITY DEFINER, volatility or settings of ' || v_mismatch;
  end if;
  select string_agg(holder.function_name || ' ' || holder.grantee_name, ', ' order by holder.function_name, holder.grantee_name)
    into v_mismatch
    from (select proc.oid::regprocedure::text as function_name,
                 case when privilege.grantee = 0 then 'PUBLIC' else coalesce(grantee_role.rolname::text, 'unknown role') end
                   as grantee_name
            from pg_proc proc
           cross join lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) privilege
            left join pg_roles grantee_role on grantee_role.oid = privilege.grantee
           where proc.oid = any (v_functions) and privilege.privilege_type = 'EXECUTE'
             and privilege.grantee <> proc.proowner
             and (privilege.grantee = 0 or grantee_role.rolname is null
                  or grantee_role.rolname not in ('hid_identity_runtime', 'hid_schema_test_runtime'))
          union all
          select wanted.oid::regprocedure::text, runtime.rolname || ' (missing)'
            from unnest(v_functions) wanted(oid)
           cross join pg_roles runtime
           where runtime.rolname in ('hid_identity_runtime', 'hid_schema_test_runtime')
             and not exists (select 1 from pg_proc proc
                              cross join lateral aclexplode(proc.proacl) privilege
                              where proc.oid = wanted.oid and privilege.privilege_type = 'EXECUTE'
                                and privilege.grantee = runtime.oid)) holder;
  if v_mismatch is not null then
    raise exception using errcode = '55000', message = '0170: post-check failed: EXECUTE is not as reviewed: ' || v_mismatch;
  end if;
  raise notice '0170: platform.dashboard.read is given to platform_super_admin and platform_admin (two role rows, two audit rows); identity.admin_activity_counts, identity.admin_message_failures and identity.admin_activity_summary are installed (counts only).';
end
$hid0170owners$;
