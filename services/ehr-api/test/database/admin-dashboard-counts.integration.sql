\set ON_ERROR_STOP on
-- The super admin's dashboard counts (0170, provisional number; monitoring
-- plan of 3 December 2026), through the exact Identity API runtime role.
-- Rollback-only.
--   1. the code and its two role rows (platform_super_admin, platform_admin;
--      not platform_operations_admin, not security_auditor), the two audit
--      rows, and the three functions' security properties: SECURITY DEFINER, the
--      exact search_path, identity.patients' owner, EXECUTE for nobody but
--      the owner, hid_identity_runtime and hid_schema_test_runtime;
--   2. who may call them: no session account, an operations admin and a
--      security auditor are refused (42501 PLATFORM_DASHBOARD_REQUIRED); a
--      super admin and a legacy platform admin may; an argument out of range
--      or NULL is 22023 (days 1-90, hours 1-168);
--   3. what they count, as differences from the counts before the fixtures
--      (so the suite also runs on a copy with data): patients by the day
--      they were created; registrations that ended with a Health ID (not a
--      rejected one); appointments by the day they were booked; distinct
--      accounts with a session issued that day (a second session of the same
--      account and a service session are not counted); failed messages in
--      the window by upper-case code, from delivery attempts, appointment
--      emails and SMS and emergency-contact alerts (a delivery accepted and
--      one older than the window are not counted); the period's People, Care
--      activity and Migrate totals (accounts are patients with a sign-in
--      account, so Chidi, who has none, is not one; a deleted patient is not
--      an account but was created in the period before; an own-facility
--      grant and an expired one are not sharing; a disabled PIN is not
--      counted; Migrate's "Imported paper records" encounter and a cancelled
--      encounter are not visits); a sealed demo and a sealed QA facility,
--      account and patient, each with a row of every kind counted, change no
--      figure;
--   4. the answers carry counts only: no column of any result is an id;
--   5. "not measured": where the summary's owner is not admitted by
--      ehr.encounters' and ocr.page_usage's owner policies, visits and
--      pages_read are NULL, not a short count, and the other figures are
--      still counted (needs a superuser to make the two roles and move the
--      owners inside this transaction; skipped with a notice otherwise).
begin;

-- 1. The rows 0170 adds, and the functions' properties.
do $$
declare
  mismatch text;
begin
  if (select string_agg(role_code, ',' order by role_code collate "C") from auth.role_permissions
       where permission_code = 'platform.dashboard.read') is distinct from 'platform_admin,platform_super_admin'
     or not exists (select 1 from auth.permissions where code = 'platform.dashboard.read' and active)
     or (select count(*) from audit.events where correlation_id = '0170-admin-dashboard-counts'
           and action = 'auth.role-permission.add' and actor_type = 'system') <> 2 then
    raise exception '0170 rows are not as reviewed';
  end if;
  select string_agg(format('%s definer=%s config=%s owner=%s', p.oid::regprocedure, p.prosecdef, p.proconfig,
                           p.proowner::regrole), '; ')
    into mismatch
    from pg_proc p
   where p.oid in ('identity.admin_activity_counts(integer)'::regprocedure, 'identity.admin_message_failures(integer)'::regprocedure,
                   'identity.admin_activity_summary(integer)'::regprocedure)
     and (not p.prosecdef or p.provolatile <> 's' or p.proconfig is distinct from '{"search_path=pg_catalog, pg_temp"}'::text[]
       or p.proowner <> (select relowner from pg_class where oid = 'identity.patients'::regclass));
  if mismatch is not null then
    raise exception '0170 function properties differ: %', mismatch;
  end if;
  select string_agg(p.oid::regprocedure || ' ' || coalesce(nullif(privilege.grantee::regrole::text, '-'), 'public'), ', ')
    into mismatch
    from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) privilege
   where p.oid in ('identity.admin_activity_counts(integer)'::regprocedure, 'identity.admin_message_failures(integer)'::regprocedure,
                   'identity.admin_activity_summary(integer)'::regprocedure)
     and privilege.privilege_type = 'EXECUTE'
     and privilege.grantee <> p.proowner
     and (privilege.grantee = 0
          or privilege.grantee::regrole::text not in ('hid_identity_runtime', 'hid_schema_test_runtime'));
  if mismatch is not null then
    raise exception '0170 functions are executable by more than the Identity runtime: %', mismatch;
  end if;
end $$;

-- Fixtures (fictional only).
insert into auth.accounts (id, subject, email, status) values
  ('d2150000-0000-4000-8000-000000000001', 'synthetic:dashboard:super', 'super@dashboard.invalid', 'active'),
  ('d2150000-0000-4000-8000-000000000002', 'synthetic:dashboard:legacy-admin', 'legacy@dashboard.invalid', 'active'),
  ('d2150000-0000-4000-8000-000000000003', 'synthetic:dashboard:operations', 'operations@dashboard.invalid', 'active'),
  ('d2150000-0000-4000-8000-000000000004', 'synthetic:dashboard:auditor', 'auditor@dashboard.invalid', 'active'),
  ('d2150000-0000-4000-8000-000000000005', 'synthetic:dashboard:patient-a', 'a@dashboard.invalid', 'active'),
  ('d2150000-0000-4000-8000-000000000006', 'synthetic:dashboard:patient-b', 'b@dashboard.invalid', 'active');
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason) values
  ('d2150100-0000-4000-8000-000000000001', 'd2150000-0000-4000-8000-000000000001', 'platform_super_admin', 'platform',
   'Dashboard counts suite super admin'),
  ('d2150100-0000-4000-8000-000000000002', 'd2150000-0000-4000-8000-000000000002', 'platform_admin', 'platform',
   'Dashboard counts suite legacy admin'),
  ('d2150100-0000-4000-8000-000000000003', 'd2150000-0000-4000-8000-000000000003', 'platform_operations_admin', 'platform',
   'Dashboard counts suite operations admin'),
  ('d2150100-0000-4000-8000-000000000004', 'd2150000-0000-4000-8000-000000000004', 'security_auditor', 'platform',
   'Dashboard counts suite auditor');

create temporary table dashboard_before on commit drop as
select 'activity'::text as kind, null::text as code, day, signups, registrations_completed, appointments_booked, active_accounts,
       null::bigint as failures
  from identity.admin_activity_counts(7)
 where false;
grant all on dashboard_before to public;
create temporary table summary_before on commit drop as select * from identity.admin_activity_summary(7) where false;
grant all on summary_before to public;

set local role hid_identity_api_runtime;
select set_config('app.actor_subject', 'synthetic:dashboard:super', true),
  set_config('app.correlation_id', 'dashboard-counts-0001', true),
  set_config('app.purpose_of_use', 'healthcare-operations', true),
  set_config('app.facility_id', '', true),
  set_config('app.membership_id', '', true);
insert into dashboard_before
select 'activity', null, day, signups, registrations_completed, appointments_booked, active_accounts, null
  from identity.admin_activity_counts(7);
insert into dashboard_before
select 'messages', code, null, null, null, null, null, failures from identity.admin_message_failures(24);
insert into summary_before select * from identity.admin_activity_summary(7);

-- 2. Who may call them.
do $$
declare
  subject text;
  call text;
begin
  foreach subject in array array['', 'synthetic:dashboard:operations', 'synthetic:dashboard:auditor'] loop
    perform set_config('app.actor_subject', subject, true);
    begin
      perform identity.admin_activity_counts(7);
      raise exception 'admin_activity_counts answered for "%"', subject;
    exception when insufficient_privilege then
      if sqlerrm <> 'PLATFORM_DASHBOARD_REQUIRED' then raise; end if;
    end;
    begin
      perform identity.admin_message_failures(24);
      raise exception 'admin_message_failures answered for "%"', subject;
    exception when insufficient_privilege then
      if sqlerrm <> 'PLATFORM_DASHBOARD_REQUIRED' then raise; end if;
    end;
    begin
      perform identity.admin_activity_summary(7);
      raise exception 'admin_activity_summary answered for "%"', subject;
    exception when insufficient_privilege then
      if sqlerrm <> 'PLATFORM_DASHBOARD_REQUIRED' then raise; end if;
    end;
  end loop;
  perform set_config('app.actor_subject', 'synthetic:dashboard:legacy-admin', true);
  if (select count(*) from identity.admin_activity_counts(30)) <> 30 then
    raise exception 'a legacy platform admin did not get 30 days';
  end if;
  if (select count(*) from identity.admin_activity_summary(90)) <> 1 then
    raise exception 'a legacy platform admin did not get one row of totals';
  end if;
  perform set_config('app.actor_subject', 'synthetic:dashboard:super', true);
  foreach call in array array['identity.admin_activity_counts(0)', 'identity.admin_activity_counts(91)',
    'identity.admin_activity_counts(367)', 'identity.admin_activity_counts(null)', 'identity.admin_activity_summary(0)',
    'identity.admin_activity_summary(91)', 'identity.admin_activity_summary(367)', 'identity.admin_activity_summary(null)',
    'identity.admin_message_failures(0)', 'identity.admin_message_failures(169)', 'identity.admin_message_failures(null)'] loop
    begin
      execute 'select count(*) from ' || call;
      raise exception '% was accepted', call;
    exception when invalid_parameter_value then null;
    end;
  end loop;
end $$;
reset role;

-- 3. What they count.
insert into identity.organizations (id, name, slug) values
  ('d2150200-0000-4000-8000-000000000001', 'Dashboard Counts Organization', 'dashboard-counts-organization');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('d2150200-0000-4000-8000-000000000002', 'd2150200-0000-4000-8000-000000000001', 'Dashboard Counts Clinic',
   'DASH-COUNTS-A', 'Africa/Lagos', true, 'verified');
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, status, profile_percent,
  created_at) values
  ('d2150300-0000-4000-8000-000000000001', 'd2150000-0000-4000-8000-000000000005', 'HID-DSHCA2', 'Ada', 'Counts',
   'Ada Counts', 'active', 100, clock_timestamp()),
  ('d2150300-0000-4000-8000-000000000002', 'd2150000-0000-4000-8000-000000000006', 'HID-DSHCB3', 'Bola', 'Counts',
   'Bola Counts', 'active', 80, clock_timestamp()),
  ('d2150300-0000-4000-8000-000000000003', null, 'HID-DSHCC4', 'Chidi', 'Counts', 'Chidi Counts', 'active', 40,
   clock_timestamp() - interval '2 days'),
  ('d2150300-0000-4000-8000-000000000004', null, 'HID-DSHCD5', 'Dupe', 'Counts', 'Dupe Counts', 'deleted', 100,
   clock_timestamp() - interval '10 days');
insert into identity.patient_assurance_states (patient_id, account_id, state, source_system, verified_provider,
  nin_verified_at) values
  ('d2150300-0000-4000-8000-000000000001', 'd2150000-0000-4000-8000-000000000005', 'NIN_VERIFIED', 'hid', 'synthetic',
   clock_timestamp()),
  ('d2150300-0000-4000-8000-000000000002', 'd2150000-0000-4000-8000-000000000006', 'CONTACT_VERIFIED', 'hid', null, null);
insert into identity.patient_access_pins (patient_id, pin_hash, status, disabled_at, disabled_reason) values
  ('d2150300-0000-4000-8000-000000000002', '$2b$12$' || repeat('A', 53), 'active', null, null),
  ('d2150300-0000-4000-8000-000000000003', '$2b$12$' || repeat('B', 53), 'disabled', clock_timestamp(),
   'Fictional PIN switched off for the suite');

-- Sealed demo and sealed QA members (fictional): an account and its patient in each tenant, and one facility each.
-- Every row below that names them must leave every figure unchanged.
insert into auth.accounts (id, subject, email, status) values
  ('d2150000-0000-4000-8000-0000000000d1', 'synthetic:dashboard:sealed-demo', 'sealed-demo@dashboard.invalid', 'active'),
  ('d2150000-0000-4000-8000-0000000000e1', 'synthetic:dashboard:sealed-qa', 'sealed-qa@dashboard.invalid', 'active');
insert into identity.sealed_demo_members (member_kind, member_id) values
  ('facility', 'd2150200-0000-4000-8000-0000000000d1'), ('account', 'd2150000-0000-4000-8000-0000000000d1'),
  ('patient', 'd2150300-0000-4000-8000-0000000000d1');
insert into identity.sealed_qa_members (member_kind, member_id) values
  ('facility', 'd2150200-0000-4000-8000-0000000000e1'), ('account', 'd2150000-0000-4000-8000-0000000000e1'),
  ('patient', 'd2150300-0000-4000-8000-0000000000e1');
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, status, profile_percent,
  created_at) values
  ('d2150300-0000-4000-8000-0000000000d1', 'd2150000-0000-4000-8000-0000000000d1', 'HID-DSHCD7', 'Demo', 'Sealed',
   'Demo Sealed', 'active', 100, clock_timestamp()),
  ('d2150300-0000-4000-8000-0000000000e1', 'd2150000-0000-4000-8000-0000000000e1', 'HID-DSHCE8', 'Qa', 'Sealed',
   'Qa Sealed', 'active', 100, clock_timestamp());
insert into identity.patient_assurance_states (patient_id, account_id, state, source_system, verified_provider,
  nin_verified_at) values
  ('d2150300-0000-4000-8000-0000000000d1', 'd2150000-0000-4000-8000-0000000000d1', 'NIN_VERIFIED', 'hid', 'synthetic',
   clock_timestamp()),
  ('d2150300-0000-4000-8000-0000000000e1', 'd2150000-0000-4000-8000-0000000000e1', 'NIN_VERIFIED', 'hid', 'synthetic',
   clock_timestamp());
insert into identity.patient_access_pins (patient_id, pin_hash, status, disabled_at, disabled_reason) values
  ('d2150300-0000-4000-8000-0000000000d1', '$2b$12$' || repeat('D', 53), 'active', null, null),
  ('d2150300-0000-4000-8000-0000000000e1', '$2b$12$' || repeat('E', 53), 'active', null, null);

-- Sessions: patient A twice today and once yesterday, patient B once today, a service session today, and one
-- session today for each sealed account.
insert into auth.sessions (id, account_id, family_id, refresh_token_sha256, access_jti, account_token_version,
  authentication_method, issued_at, expires_at, absolute_expires_at)
select ('d2150400-0000-4000-8000-00000000000' || n)::uuid, account_id::uuid, gen_random_uuid(),
  md5('dashboard-session-' || n) || md5('dashboard-refresh-' || n), gen_random_uuid(), 1, method,
  issued, issued + interval '15 minutes', issued + interval '1 day'
  from (values (1, 'd2150000-0000-4000-8000-000000000005', 'password', clock_timestamp()),
               (2, 'd2150000-0000-4000-8000-000000000005', 'password', clock_timestamp()),
               (3, 'd2150000-0000-4000-8000-000000000005', 'password', clock_timestamp() - interval '1 day'),
               (4, 'd2150000-0000-4000-8000-000000000006', 'oidc', clock_timestamp()),
               (5, 'd2150000-0000-4000-8000-000000000003', 'service', clock_timestamp()),
               (6, 'd2150000-0000-4000-8000-0000000000d1', 'password', clock_timestamp()),
               (7, 'd2150000-0000-4000-8000-0000000000e1', 'oidc', clock_timestamp())) fixture(n, account_id, method, issued);

-- Rows whose other references the suite does not build (memberships, clinics, consent grants, contacts): the
-- foreign-key and validation triggers are skipped for these inserts only. Check constraints still apply.
set local session_replication_role = replica;
insert into identity.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, status,
  first_name, last_name, full_name, dob, identity_evidence, no_nin_reason, idempotency_key, request_sha256,
  resolved_patient_id, review_idempotency_key, review_request_sha256, reviewed_by_account_id, reviewed_by_membership_id,
  review_reason) values
  ('d2150500-0000-4000-8000-000000000001', 'd2150200-0000-4000-8000-000000000002', 'd2150000-0000-4000-8000-000000000001',
   'd2150500-0000-4000-8000-0000000000aa', 'approved_new_identity', 'Chidi', 'Counts', 'Chidi Counts', '1990-01-01', 'none',
   'no_nin', 'dashboard-registration-0001', repeat('a', 64), 'd2150300-0000-4000-8000-000000000003',
   'dashboard-review-key-0001', repeat('b', 64), 'd2150000-0000-4000-8000-000000000001',
   'd2150500-0000-4000-8000-0000000000aa', 'Fictional approval for the suite'),
  ('d2150500-0000-4000-8000-000000000002', 'd2150200-0000-4000-8000-000000000002', 'd2150000-0000-4000-8000-000000000001',
   'd2150500-0000-4000-8000-0000000000aa', 'rejected', 'Dayo', 'Counts', 'Dayo Counts', '1991-01-01', 'none',
   'no_nin', 'dashboard-registration-0002', repeat('c', 64), null,
   'dashboard-review-key-0002', repeat('d', 64), 'd2150000-0000-4000-8000-000000000001',
   'd2150500-0000-4000-8000-0000000000aa', 'Fictional rejection for the suite');
insert into ehr.appointments (id, facility_id, organization_id, patient_id, department_code, starts_at, length_minutes,
  ends_at, appointment_day, visit_type, booking_basis, booked_by_account_id, booked_by_membership_id,
  status_changed_by_membership_id, updated_by_membership_id)
select 'd2150600-0000-4000-8000-000000000001', 'd2150200-0000-4000-8000-000000000002',
  'd2150200-0000-4000-8000-000000000001', 'd2150300-0000-4000-8000-000000000001',
  (select code from unnest(identity.facility_department_codes()) as code order by code limit 1),
  slot, 15, slot + interval '15 minutes', (slot at time zone 'Africa/Lagos')::date, 'new_visit', 'search',
  'd2150000-0000-4000-8000-000000000001', 'd2150500-0000-4000-8000-0000000000aa', 'd2150500-0000-4000-8000-0000000000aa',
  'd2150500-0000-4000-8000-0000000000aa'
  from (select date_trunc('day', clock_timestamp()) + interval '3 days 9 hours' as slot) next_slot;
insert into ehr.appointment_email_outbox (id, appointment_id, facility_id, patient_id, notice_code, state, finished_at,
  last_error_code) values
  ('d2150700-0000-4000-8000-000000000001', 'd2150600-0000-4000-8000-000000000001', 'd2150200-0000-4000-8000-000000000002',
   'd2150300-0000-4000-8000-000000000001', 'APPOINTMENT_BOOKED', 'failed', clock_timestamp(), 'provider_timeout');
insert into ehr.appointment_sms_outbox (id, appointment_id, facility_id, patient_id, contact_id, state, last_error_code) values
  ('d2150800-0000-4000-8000-000000000001', 'd2150600-0000-4000-8000-000000000001', 'd2150200-0000-4000-8000-000000000002',
   'd2150300-0000-4000-8000-000000000001', gen_random_uuid(), 'failed', 'SMS_REJECTED');
insert into identity.emergency_contact_notifications (id, consent_grant_id, contact_id, patient_id, facility_id, channel,
  occurred_at, status, deliver_before, closed_reason, correlation_id) values
  ('d2150900-0000-4000-8000-000000000001', gen_random_uuid(), gen_random_uuid(), 'd2150300-0000-4000-8000-000000000002',
   'd2150200-0000-4000-8000-000000000002', 'sms', clock_timestamp() - interval '1 hour', 'expired',
   clock_timestamp() - interval '10 minutes', 'delivery_window_elapsed', 'dashboard-alert-0001');
-- Consent grants: Ada shares with the clinic (counted); Bola's own-facility grant and Chidi's expired share are not
-- sharing; Bola's break-glass grant today is one emergency access.
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope, status,
  reason, starts_at, expires_at, break_glass, purpose_of_use, authorization_method, source_system, created_at)
select id::uuid, patient::uuid, gen_random_uuid(), 'd2150000-0000-4000-8000-000000000001', gen_random_uuid(),
  'd2150200-0000-4000-8000-000000000002', scope, 'active', 'Fictional grant for the suite', starts, expires, glass,
  'direct-care', method, 'hid', clock_timestamp()
  from (values ('d2151000-0000-4000-8000-000000000001', 'd2150300-0000-4000-8000-000000000001', 'read_records', false, null,
                clock_timestamp() - interval '1 hour', clock_timestamp() + interval '30 days'),
               ('d2151000-0000-4000-8000-000000000002', 'd2150300-0000-4000-8000-000000000002', 'write_records', false,
                'own_facility', clock_timestamp() - interval '1 hour', clock_timestamp() + interval '30 days'),
               ('d2151000-0000-4000-8000-000000000003', 'd2150300-0000-4000-8000-000000000003', 'read_records', false, null,
                clock_timestamp() - interval '2 days', clock_timestamp() - interval '1 day'),
               ('d2151000-0000-4000-8000-000000000004', 'd2150300-0000-4000-8000-000000000002', 'break_glass', true, null,
                clock_timestamp() - interval '5 minutes', clock_timestamp() + interval '1 hour'))
       fixture(id, patient, scope, glass, method, starts, expires);
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at, created_at) values
  ('d2151100-0000-4000-8000-000000000001', 'd2150300-0000-4000-8000-000000000001', 'd2150200-0000-4000-8000-000000000002',
   'd2150000-0000-4000-8000-000000000001', 'd2150500-0000-4000-8000-0000000000aa', 'ambulatory', 'in_progress',
   clock_timestamp(), clock_timestamp());
insert into identity.outreach_registration_health_ids (registration_case_id, facility_id, patient_id, hid_code,
  created_by_account_id, created_by_membership_id, created_via, created_at) values
  (gen_random_uuid(), 'd2150200-0000-4000-8000-000000000002', 'd2150300-0000-4000-8000-000000000003', 'HID-DSHCC4',
   'd2150000-0000-4000-8000-000000000001', 'd2150500-0000-4000-8000-0000000000aa', 'unclaimed', clock_timestamp());
insert into ocr.page_usage (job_id, facility_id, usage_month, pages, recorded_at) values
  (gen_random_uuid(), 'd2150200-0000-4000-8000-000000000002', date_trunc('month', clock_timestamp())::date, 7,
   clock_timestamp());
-- Not visits: Migrate's "Imported paper records" encounter (0113's fixed shape) and a cancelled encounter, both at the
-- clinic today.
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at, ended_at, chief_complaint, imported_paper_records, created_at)
select id::uuid, patient::uuid, 'd2150200-0000-4000-8000-000000000002', 'd2150000-0000-4000-8000-000000000001',
  'd2150500-0000-4000-8000-0000000000aa', kind, status, now_row.at, case when imported then now_row.at end,
  case when imported then 'Imported paper records (Migrate)' end, imported, now_row.at
  from (values ('d2151100-0000-4000-8000-000000000002', 'd2150300-0000-4000-8000-000000000002', 'other', 'completed', true),
               ('d2151100-0000-4000-8000-000000000003', 'd2150300-0000-4000-8000-000000000001', 'ambulatory', 'cancelled',
                false)) fixture(id, patient, kind, status, imported),
       (select clock_timestamp() as at) now_row;
-- At the sealed demo (d1) and QA (e1) facilities: one row of every kind the functions count.
insert into identity.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, status,
  first_name, last_name, full_name, dob, identity_evidence, no_nin_reason, idempotency_key, request_sha256,
  resolved_patient_id, review_idempotency_key, review_request_sha256, reviewed_by_account_id, reviewed_by_membership_id,
  review_reason)
select ('d2150500-0000-4000-8000-0000000000' || tenant)::uuid, ('d2150200-0000-4000-8000-0000000000' || tenant)::uuid,
  'd2150000-0000-4000-8000-000000000001', 'd2150500-0000-4000-8000-0000000000aa', 'approved_new_identity', 'Sealed',
  'Counts', 'Sealed Counts', '1992-01-01', 'none', 'no_nin', 'dashboard-registration-' || tenant, repeat('e', 64),
  ('d2150300-0000-4000-8000-0000000000' || tenant)::uuid, 'dashboard-review-key-' || tenant, repeat('f', 64),
  'd2150000-0000-4000-8000-000000000001', 'd2150500-0000-4000-8000-0000000000aa', 'Fictional sealed approval for the suite'
  from unnest(array['d1', 'e1']) tenant;
insert into ehr.appointments (id, facility_id, organization_id, patient_id, department_code, starts_at, length_minutes,
  ends_at, appointment_day, visit_type, booking_basis, booked_by_account_id, booked_by_membership_id,
  status_changed_by_membership_id, updated_by_membership_id)
select ('d2150600-0000-4000-8000-0000000000' || tenant)::uuid, ('d2150200-0000-4000-8000-0000000000' || tenant)::uuid,
  'd2150200-0000-4000-8000-000000000001', ('d2150300-0000-4000-8000-0000000000' || tenant)::uuid,
  (select code from unnest(identity.facility_department_codes()) as code order by code limit 1),
  slot, 15, slot + interval '15 minutes', (slot at time zone 'Africa/Lagos')::date, 'new_visit', 'search',
  'd2150000-0000-4000-8000-000000000001', 'd2150500-0000-4000-8000-0000000000aa', 'd2150500-0000-4000-8000-0000000000aa',
  'd2150500-0000-4000-8000-0000000000aa'
  from unnest(array['d1', 'e1']) tenant,
       (select date_trunc('day', clock_timestamp()) + interval '3 days 10 hours' as slot) next_slot;
insert into ehr.appointment_email_outbox (id, appointment_id, facility_id, patient_id, notice_code, state, finished_at,
  last_error_code)
select ('d2150700-0000-4000-8000-0000000000' || tenant)::uuid, ('d2150600-0000-4000-8000-0000000000' || tenant)::uuid,
  ('d2150200-0000-4000-8000-0000000000' || tenant)::uuid, ('d2150300-0000-4000-8000-0000000000' || tenant)::uuid,
  'APPOINTMENT_BOOKED', 'failed', clock_timestamp(), 'provider_timeout'
  from unnest(array['d1', 'e1']) tenant;
insert into ehr.appointment_sms_outbox (id, appointment_id, facility_id, patient_id, contact_id, state, last_error_code)
select ('d2150800-0000-4000-8000-0000000000' || tenant)::uuid, ('d2150600-0000-4000-8000-0000000000' || tenant)::uuid,
  ('d2150200-0000-4000-8000-0000000000' || tenant)::uuid, ('d2150300-0000-4000-8000-0000000000' || tenant)::uuid,
  gen_random_uuid(), 'failed', 'SMS_REJECTED'
  from unnest(array['d1', 'e1']) tenant;
insert into identity.emergency_contact_notifications (id, consent_grant_id, contact_id, patient_id, facility_id, channel,
  occurred_at, status, deliver_before, closed_reason, correlation_id)
select ('d2150900-0000-4000-8000-0000000000' || tenant)::uuid, gen_random_uuid(), gen_random_uuid(),
  ('d2150300-0000-4000-8000-0000000000' || tenant)::uuid, ('d2150200-0000-4000-8000-0000000000' || tenant)::uuid, 'sms',
  clock_timestamp() - interval '1 hour', 'expired', clock_timestamp() - interval '10 minutes', 'delivery_window_elapsed',
  'dashboard-alert-' || tenant
  from unnest(array['d1', 'e1']) tenant;
-- Bola shares with each sealed facility (Bola shares nowhere else), and each sealed facility has a break-glass grant.
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope, status,
  reason, starts_at, expires_at, break_glass, purpose_of_use, authorization_method, source_system, created_at)
select ('d2151000-0000-4000-8000-0000000' || kind || tenant)::uuid, 'd2150300-0000-4000-8000-000000000002',
  gen_random_uuid(), 'd2150000-0000-4000-8000-000000000001', gen_random_uuid(),
  ('d2150200-0000-4000-8000-0000000000' || tenant)::uuid, case when kind = '001' then 'read_records' else 'break_glass' end,
  'active', 'Fictional sealed grant for the suite', clock_timestamp() - interval '5 minutes',
  clock_timestamp() + case when kind = '001' then interval '30 days' else interval '1 hour' end, kind = '002',
  'direct-care', null, 'hid', clock_timestamp()
  from unnest(array['d1', 'e1']) tenant, unnest(array['001', '002']) kind;
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at, created_at)
select ('d2151100-0000-4000-8000-0000000000' || tenant)::uuid, 'd2150300-0000-4000-8000-000000000001',
  ('d2150200-0000-4000-8000-0000000000' || tenant)::uuid, 'd2150000-0000-4000-8000-000000000001',
  'd2150500-0000-4000-8000-0000000000aa', 'ambulatory', 'in_progress', clock_timestamp(), clock_timestamp()
  from unnest(array['d1', 'e1']) tenant;
insert into identity.outreach_registration_health_ids (registration_case_id, facility_id, patient_id, hid_code,
  created_by_account_id, created_by_membership_id, created_via, created_at)
select gen_random_uuid(), ('d2150200-0000-4000-8000-0000000000' || tenant)::uuid,
  ('d2150300-0000-4000-8000-0000000000' || tenant)::uuid, hid_code, 'd2150000-0000-4000-8000-000000000001',
  'd2150500-0000-4000-8000-0000000000aa', 'unclaimed', clock_timestamp()
  from (values ('d1', 'HID-DSHCD7'), ('e1', 'HID-DSHCE8')) sealed(tenant, hid_code);
insert into ocr.page_usage (job_id, facility_id, usage_month, pages, recorded_at)
select gen_random_uuid(), ('d2150200-0000-4000-8000-0000000000' || tenant)::uuid,
  date_trunc('month', clock_timestamp())::date, 11, clock_timestamp()
  from unnest(array['d1', 'e1']) tenant;
set local session_replication_role = origin;
insert into notification.delivery_attempts (event_id, idempotency_key, workflow_id, channel, provider, outcome, safe_code,
  correlation_id, attempted_at)
select gen_random_uuid(), md5('dashboard-attempt-' || n) || md5('dashboard-attempt-key-' || n), 'dashboard-suite-workflow',
  'email', 'synthetic', outcome, safe_code, 'dashboard-attempt-000' || n, attempted
  from (values (1, 'definitive_failure', 'PROVIDER_REJECTED', clock_timestamp()),
               (2, 'definitive_failure', 'PROVIDER_REJECTED', clock_timestamp()),
               (3, 'definitive_failure', null, clock_timestamp()),
               (4, 'accepted', null, clock_timestamp()),
               (5, 'definitive_failure', 'PROVIDER_REJECTED', clock_timestamp() - interval '2 days'))
       fixture(n, outcome, safe_code, attempted);

set local role hid_identity_api_runtime;
do $$
declare
  today date := (clock_timestamp() at time zone 'UTC')::date;
  delta record;
  failures text;
begin
  select coalesce(sum(after.signups - before.signups) filter (where after.day = today), 0) as signups_today,
         coalesce(sum(after.signups - before.signups) filter (where after.day = today - 2), 0) as signups_two_days_ago,
         coalesce(sum(after.registrations_completed - before.registrations_completed), 0) as registrations,
         coalesce(sum(after.appointments_booked - before.appointments_booked) filter (where after.day = today), 0) as appointments,
         coalesce(sum(after.active_accounts - before.active_accounts) filter (where after.day = today), 0) as active_today,
         coalesce(sum(after.active_accounts - before.active_accounts) filter (where after.day = today - 1), 0) as active_yesterday,
         count(*) as days
    into delta
    from identity.admin_activity_counts(7) after
    join dashboard_before before on before.kind = 'activity' and before.day = after.day;
  if delta.days <> 7 or delta.signups_today <> 2 or delta.signups_two_days_ago <> 1 or delta.registrations <> 1
     or delta.appointments <> 1 or delta.active_today <> 2 or delta.active_yesterday <> 1 then
    raise exception 'admin_activity_counts differences are not the fixtures: %', row_to_json(delta);
  end if;
  if (select count(*) from identity.admin_activity_counts(7) where day > today or day < today - 6) <> 0 then
    raise exception 'admin_activity_counts answered days outside the period';
  end if;

  select string_agg(after.code || '=' || (after.failures - coalesce(before.failures, 0)), ',' order by after.code)
    into failures
    from identity.admin_message_failures(24) after
    left join dashboard_before before on before.kind = 'messages' and before.code = after.code
   where after.failures - coalesce(before.failures, 0) <> 0;
  if failures is distinct from 'DELIVERY_WINDOW_ELAPSED=1,PROVIDER_REJECTED=2,PROVIDER_TIMEOUT=1,SMS_REJECTED=1,UNSPECIFIED=1' then
    raise exception 'admin_message_failures differences are not the fixtures: %', failures;
  end if;

  select after.accounts - before.accounts as accounts, after.verified_accounts - before.verified_accounts as verified,
         after.profiles_complete - before.profiles_complete as complete, after.active_in_period - before.active_in_period as active,
         after.shared_with_facility - before.shared_with_facility as shared, after.access_pins - before.access_pins as pins,
         after.new_in_period - before.new_in_period as new_now, after.prev_new_in_period - before.prev_new_in_period as new_before,
         after.visits - before.visits as visits, after.emergency_access - before.emergency_access as emergency,
         after.outreach_signups - before.outreach_signups as outreach, after.pages_read - before.pages_read as pages
    into delta
    from identity.admin_activity_summary(7) after, summary_before before;
  -- accounts: Ada and Bola (Chidi has no sign-in account; Dupe is deleted; the sealed patients are left out).
  if delta.accounts <> 2 or delta.verified <> 1 or delta.complete <> 1 or delta.active <> 2 or delta.shared <> 1
     or delta.pins <> 1 or delta.new_now <> 3 or delta.new_before <> 1 or delta.visits <> 1 or delta.emergency <> 1
     or delta.outreach <> 1 or delta.pages <> 7 then
    raise exception 'admin_activity_summary differences are not the fixtures: %', row_to_json(delta);
  end if;
end $$;

-- 4. Counts only: the result columns are dates, codes and numbers.
do $$
begin
  if (select string_agg(format_type(type_oid, null), ',' order by ordinality)
        from pg_proc p, unnest(p.proallargtypes) with ordinality as argument(type_oid, ordinality)
       where p.oid = 'identity.admin_activity_counts(integer)'::regprocedure and ordinality > 1)
       is distinct from 'date,bigint,bigint,bigint,bigint'
     or (select string_agg(format_type(type_oid, null), ',' order by ordinality)
           from pg_proc p, unnest(p.proallargtypes) with ordinality as argument(type_oid, ordinality)
          where p.oid = 'identity.admin_message_failures(integer)'::regprocedure and ordinality > 1)
       is distinct from 'text,bigint'
     or (select string_agg(format_type(type_oid, null), ',' order by ordinality)
           from pg_proc p, unnest(p.proallargtypes) with ordinality as argument(type_oid, ordinality)
          where p.oid = 'identity.admin_activity_summary(integer)'::regprocedure and ordinality > 1)
       is distinct from rtrim(repeat('bigint,', 12), ',') then
    raise exception 'a dashboard count function returns more than counts';
  end if;
end $$;

-- 5. Not measured. Inside this rolled-back transaction only: ehr.encounters and ocr.page_usage get an owner that the
-- summary's owner is not a member of, and the summary gets an owner that inherits identity.patients' owner (so it
-- still reads every other table whole). visits and pages_read must then be NULL, and the rest still counted.
reset role;
do $$
declare
  patients_owner name := (select pg_get_userbyid(relowner) from pg_class where oid = 'identity.patients'::regclass);
  answer record;
begin
  if not (select rolsuper from pg_roles where rolname = current_user) then
    raise notice 'admin-dashboard-counts: the not-measured case needs a superuser to make two roles; skipped';
    return;
  end if;
  create role hid_dashboard_suite_table_owner nologin;
  create role hid_dashboard_suite_function_owner nologin inherit;
  execute format('grant %I to hid_dashboard_suite_function_owner', patients_owner);
  alter table ehr.encounters owner to hid_dashboard_suite_table_owner;
  alter table ocr.page_usage owner to hid_dashboard_suite_table_owner;
  alter function identity.admin_activity_summary(integer) owner to hid_dashboard_suite_function_owner;
  perform set_config('app.actor_subject', 'synthetic:dashboard:super', true);
  select * into answer from identity.admin_activity_summary(7);
  if answer.visits is not null or answer.pages_read is not null then
    raise exception 'not measured figures were counted: visits %, pages %', answer.visits, answer.pages_read;
  end if;
  if answer.accounts is null or answer.accounts < 2 or answer.emergency_access is null or answer.emergency_access < 1
     or answer.outreach_signups is null or answer.outreach_signups < 1 then
    raise exception 'the measured figures were not counted: %', row_to_json(answer);
  end if;
end $$;

rollback;
