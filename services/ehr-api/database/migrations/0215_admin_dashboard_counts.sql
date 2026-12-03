-- 0215 Admin dashboard counts: the super admin's activity figures and the
-- System health page's message failures (monitoring plan, owner-approved
-- 3 December 2026, "approve the monitoring plan"). Written on
-- staging-novu-ci-20261005 at f1c068f9 (0001-0164 applied). It reads nothing
-- 0165-0214 create or change.
--
-- The number is PROVISIONAL: 0215 is the next number after the highest one
-- booked or held provisionally in the docs (EARN-1's 0210-0214, Partner Hub;
-- 0205-0209 held by Rahman's drafts; the department lanes from 0165).
-- Numbers are given at merge, in release order, and only the number then
-- changes (its messages, correlation id and source_system name it). The
-- declaration in config/production-schema-compatibility.json stays as it is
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
--    day for the last requested_days days (1-366, today included, oldest
--    first, zero-filled): signups (identity.patients created that day),
--    registrations_completed (identity.registration_cases created that day
--    that ended with a Health ID: approved_new_identity,
--    resolved_existing_identity or linked_existing), appointments_booked
--    (ehr.appointments booked that day, any status) and active_accounts
--    (distinct accounts with a sign-in or refresh that day: auth.sessions
--    issued that day, service sessions left out). Sealed demo and sealed QA
--    patients, facilities and accounts are left out, as the platform overview
--    leaves them out.
-- D5 identity.admin_message_failures(requested_hours integer): failed
--    messages in the last requested_hours hours (1-168) by fixed code:
--    notification.delivery_attempts with outcome definitive_failure (its
--    safe_code), ehr.appointment_email_outbox and ehr.appointment_sms_outbox
--    rows that failed (their error code), and
--    identity.emergency_contact_notifications that failed or expired (their
--    safe code, else their closing reason). Codes are upper-cased; a missing
--    one is UNSPECIFIED. Sealed facilities are left out of the appointment
--    and emergency-contact counts (delivery attempts carry no facility).
-- Both functions: plpgsql, STABLE, SECURITY DEFINER, search_path pg_catalog,
-- pg_temp, owned by identity.patients' owner (as 0120), EXECUTE for
-- hid_identity_runtime and hid_schema_test_runtime only (here and in
-- runtime-grants.sql). Each first refuses 42501 PLATFORM_DASHBOARD_REQUIRED
-- unless the session account (platform.current_account_id()) holds
-- platform.dashboard.read; then 22023 for an argument out of range.
-- Row-level security: identity.patients, ehr.appointments and the two
-- appointment outboxes enable it without FORCE, and notification.delivery_
-- attempts, identity.emergency_contact_notifications and auth.sessions have
-- none, so the owner reads them whole. identity.registration_cases forces it:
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
-- once. Both refusals begin "0215: " and end "run the release again at a
-- quieter time" (55P03, nothing applied).
--
-- Undo (not in the ledger; a migration only if the owner signs it): drop the
-- two functions, take the two rows out of auth.role_permissions (or mark the
-- code inactive). The dashboard cards then say they cannot be read.
--
-- 0. Locks. 1. Preconditions (55000, nothing applied): 0164 applied; every
--    table the functions read is there; "0215: already applied" when the
--    code, exactly the two rows and both functions are there; "0215: the role
--    table is not in the reviewed state" when the code or a row is there
--    otherwise; both roles exist and are active. 2. D1-D3. 3. Post-checks.
--    4. D4-D5 and their owners and grants.

do $hid0215$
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
  v_correlation constant text := '0215-admin-dashboard-counts';
  v_rows_expected constant text := 'platform_admin platform.dashboard.read,platform_super_admin platform.dashboard.read';
  v_rows_before text;
  v_audited integer;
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
        message = '0215: auth.role_permissions, auth.permissions, audit.events or a table their rows reference is '
          || 'busy, and this transaction already holds an earlier migration''s locks, so it does not wait; nothing '
          || 'applied; run the release again at a quieter time';
    end if;
    if v_attempt >= 50 then
      raise exception using errcode = '55P03',
        message = '0215: auth.role_permissions, auth.permissions, audit.events or a table their rows reference '
          || 'stayed busy for 5 seconds; nothing applied; run the release again at a quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  -- 1. Preconditions.
  if to_regclass('ehr.ed_attendances') is null
     or not exists (select 1 from auth.permissions where code = 'ehr.ed.read') then
    raise exception using errcode = '55000', message = '0215: 0001-0164 must be applied first';
  end if;
  select string_agg(wanted.name, ', ' order by wanted.name) into v_missing
    from (values ('identity.patients'), ('identity.registration_cases'), ('ehr.appointments'),
                 ('auth.sessions'), ('notification.delivery_attempts'), ('ehr.appointment_email_outbox'),
                 ('ehr.appointment_sms_outbox'), ('identity.emergency_contact_notifications'))
         wanted(name)
   where to_regclass(wanted.name) is null;
  if v_missing is not null then
    raise exception using errcode = '55000', message = '0215: tables missing: ' || v_missing;
  end if;
  select string_agg(wanted.name, ', ' order by wanted.name) into v_missing
    from (values ('auth.account_has_platform_permission(uuid,text)'), ('platform.current_account_id()'),
                 ('identity.sealed_demo_ids(text)'), ('identity.sealed_qa_ids(text)'),
                 ('identity.sealed_demo_facility(uuid)'), ('identity.sealed_qa_facility(uuid)'))
         wanted(name)
   where to_regprocedure(wanted.name) is null;
  if v_missing is not null then
    raise exception using errcode = '55000', message = '0215: functions missing: ' || v_missing;
  end if;

  if (select count(*) from auth.permissions where code = 'platform.dashboard.read' and active) = 1
     and (select string_agg(grant_row.role_code || ' ' || grant_row.permission_code, ','
                            order by grant_row.role_code collate "C")
            from auth.role_permissions grant_row where grant_row.permission_code = 'platform.dashboard.read')
         is not distinct from v_rows_expected
     and to_regprocedure('identity.admin_activity_counts(integer)') is not null
     and to_regprocedure('identity.admin_message_failures(integer)') is not null then
    raise exception using errcode = '55000', message = '0215: already applied';
  end if;
  if exists (select 1 from auth.permissions where code = 'platform.dashboard.read')
     or exists (select 1 from auth.role_permissions where permission_code = 'platform.dashboard.read')
     or to_regprocedure('identity.admin_activity_counts(integer)') is not null
     or to_regprocedure('identity.admin_message_failures(integer)') is not null then
    raise exception using errcode = '55000',
      message = '0215: the role table is not in the reviewed state (platform.dashboard.read, one of its rows or '
        || 'one of the two count functions is there, but not exactly what 0215 leaves); nothing applied';
  end if;
  select string_agg(code, ', ' order by code) into v_missing
    from (values ('platform_super_admin'), ('platform_admin')) wanted(code)
   where not exists (select 1 from auth.roles role_row where role_row.code = wanted.code and role_row.active);
  if v_missing is not null then
    raise exception using errcode = '55000', message = '0215: role missing or inactive: ' || v_missing;
  end if;

  select string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' ' || grant_row.granted_at::text, ','
                    order by grant_row.role_code collate "C", grant_row.permission_code collate "C")
    into v_rows_before from auth.role_permissions grant_row;

  -- 2. D1. The code.
  insert into auth.permissions (code, description) values
    ('platform.dashboard.read',
     'Read the super-admin dashboard figures: activity counts, public-site visits and System health (0215)');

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
         'hid-0215',
         jsonb_build_object('roleCode', grant_row.role_code, 'permissionCode', grant_row.permission_code,
           'migration', '0215', 'decision', 'monitoring plan approved 3 December 2026')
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
    raise exception using errcode = '55000', message = '0215: post-check failed';
  end if;
end
$hid0215$;

-- 4. D4. Activity per UTC day.
create function identity.admin_activity_counts(requested_days integer)
returns table (day date, signups bigint, registrations_completed bigint, appointments_booked bigint,
  active_accounts bigint)
language plpgsql stable security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  first_day date;
  window_start timestamptz;
begin
  if platform.current_account_id() is null
     or not auth.account_has_platform_permission(platform.current_account_id(), 'platform.dashboard.read') then
    raise exception using errcode = '42501', message = 'PLATFORM_DASHBOARD_REQUIRED';
  end if;
  if requested_days is null or requested_days not between 1 and 366 then
    raise exception using errcode = '22023', message = 'Invalid activity period';
  end if;
  first_day := (clock_timestamp() at time zone 'UTC')::date - (requested_days - 1);
  window_start := first_day::timestamp at time zone 'UTC';
  return query
  with days as (
    select generate_series(first_day, (clock_timestamp() at time zone 'UTC')::date, interval '1 day')::date as day
  ), patient_days as (
    select (patient.created_at at time zone 'UTC')::date as day, count(*) as total
      from identity.patients patient
     where patient.created_at >= window_start
       and (patient.id = any ((select identity.sealed_demo_ids('patient'))::uuid[])) is not true
       and (patient.id = any ((select identity.sealed_qa_ids('patient'))::uuid[])) is not true
     group by 1
  ), registration_days as (
    select (registration.created_at at time zone 'UTC')::date as day, count(*) as total
      from identity.registration_cases registration
     where registration.created_at >= window_start
       and registration.status in ('approved_new_identity', 'resolved_existing_identity', 'linked_existing')
       and not identity.sealed_demo_facility(registration.facility_id)
       and not identity.sealed_qa_facility(registration.facility_id)
     group by 1
  ), appointment_days as (
    select (appointment.booked_at at time zone 'UTC')::date as day, count(*) as total
      from ehr.appointments appointment
     where appointment.booked_at >= window_start
       and not identity.sealed_demo_facility(appointment.facility_id)
       and not identity.sealed_qa_facility(appointment.facility_id)
     group by 1
  ), active_days as (
    select (session_row.issued_at at time zone 'UTC')::date as day, count(distinct session_row.account_id) as total
      from auth.sessions session_row
     where session_row.issued_at >= window_start
       and session_row.authentication_method <> 'service'
       and (session_row.account_id = any ((select identity.sealed_demo_ids('account'))::uuid[])) is not true
       and (session_row.account_id = any ((select identity.sealed_qa_ids('account'))::uuid[])) is not true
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
  '0215: the super-admin dashboard''s activity, one row per UTC day for the last 1-366 days (today included, zero-filled): new patients (signups), facility registrations that ended with a Health ID, appointments booked, distinct accounts signed in or refreshed (service sessions left out). Sealed demo and QA members left out. Counts only. Identity runtime; refuses 42501 PLATFORM_DASHBOARD_REQUIRED unless the session account holds platform.dashboard.read (the route checks it too).';

-- D5. Failed messages by fixed code.
create function identity.admin_message_failures(requested_hours integer)
returns table (code text, failures bigint)
language plpgsql stable security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  window_start timestamptz;
begin
  if platform.current_account_id() is null
     or not auth.account_has_platform_permission(platform.current_account_id(), 'platform.dashboard.read') then
    raise exception using errcode = '42501', message = 'PLATFORM_DASHBOARD_REQUIRED';
  end if;
  if requested_hours is null or requested_hours not between 1 and 168 then
    raise exception using errcode = '22023', message = 'Invalid message failure window';
  end if;
  window_start := clock_timestamp() - make_interval(hours => requested_hours);
  return query
  with failed as (
    select coalesce(attempt.safe_code, 'UNSPECIFIED') as failure_code
      from notification.delivery_attempts attempt
     where attempt.outcome = 'definitive_failure' and attempt.attempted_at >= window_start
    union all
    select coalesce(upper(email.last_error_code), 'UNSPECIFIED')
      from ehr.appointment_email_outbox email
     where email.state = 'failed' and email.finished_at >= window_start
       and not identity.sealed_demo_facility(email.facility_id)
       and not identity.sealed_qa_facility(email.facility_id)
    union all
    select coalesce(sms.last_error_code, 'UNSPECIFIED')
      from ehr.appointment_sms_outbox sms
     where sms.state = 'failed' and sms.created_at >= window_start
       and not identity.sealed_demo_facility(sms.facility_id)
       and not identity.sealed_qa_facility(sms.facility_id)
    union all
    select coalesce(upper(alert.last_safe_code), upper(alert.closed_reason), 'UNSPECIFIED')
      from identity.emergency_contact_notifications alert
     where alert.status in ('failed', 'expired') and alert.updated_at >= window_start
       and (alert.facility_id is null or (not identity.sealed_demo_facility(alert.facility_id)
                                          and not identity.sealed_qa_facility(alert.facility_id)))
  )
  select case when failed.failure_code ~ '^[A-Z][A-Z0-9_]{1,79}$' then failed.failure_code else 'UNSPECIFIED' end,
         count(*)::bigint
    from failed
   group by 1
   order by 2 desc, 1;
end
$$;

comment on function identity.admin_message_failures(integer) is
  '0215: failed messages in the last 1-168 hours by fixed upper-case code (UNSPECIFIED when none): notification delivery attempts with a definitive failure, failed appointment emails and SMS, failed or expired emergency-contact alerts (sealed facilities left out). Counts only. Identity runtime; refuses 42501 PLATFORM_DASHBOARD_REQUIRED unless the session account holds platform.dashboard.read (the route checks it too).';

-- Owners, ACLs and grants (here and in runtime-grants.sql).
do $hid0215owners$
declare
  owner_name name := (select pg_get_userbyid(relowner) from pg_class where oid = 'identity.patients'::regclass);
  role_name text;
begin
  if owner_name <> current_user then
    if not (pg_has_role(current_user, owner_name, 'USAGE') and pg_has_role(current_user, owner_name, 'SET')) then
      raise exception using errcode = '42501', message = format(
        '0215: the applier (%s) must INHERIT and SET ROLE to the owner of identity.patients (%s)', current_user, owner_name);
    end if;
    execute format('alter function identity.admin_activity_counts(integer) owner to %I', owner_name);
    execute format('alter function identity.admin_message_failures(integer) owner to %I', owner_name);
  end if;
  revoke all on function identity.admin_activity_counts(integer), identity.admin_message_failures(integer) from public;
  foreach role_name in array array['hid_identity_runtime', 'hid_schema_test_runtime'] loop
    if exists (select 1 from pg_roles where rolname = role_name) then
      execute format('grant execute on function identity.admin_activity_counts(integer), '
        || 'identity.admin_message_failures(integer) to %I', role_name);
    end if;
  end loop;
  raise notice '0215: platform.dashboard.read is given to platform_super_admin and platform_admin (two role rows, two audit rows); identity.admin_activity_counts and identity.admin_message_failures are installed (counts only).';
end
$hid0215owners$;
