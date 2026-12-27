\set ON_ERROR_STOP on
-- Outreach sensitive test results (0171): one row per (registration, test) in
-- their own table, read and written only with outreach.sensitive-test.read /
-- .write (clinicians and nurses at hospitals and clinics, organisers and
-- volunteers at outreach groups) at the case's facility for a case the session can see;
-- every test on everywhere (owner decision of 17 December 2026, DPO signed),
-- refused only for a test the owner switched off at that facility
-- (outreach.sensitive_test_settings, the OFF list: no row, every test on) and
-- its reason; nothing a person leaves empty stops a save (the owner's
-- decisions of 17 December 2026: the consent tick, since the registration's
-- consent covers the sensitive tests, the tester, who tested and counselled,
-- the trained tick, HIV counselling, the consent method and notice, the
-- guardian's name and a reactive or positive result's follow-up are all
-- optional), with each test's results, the lengths and HIV-only pre-test
-- counselling kept; "declined" (0225: the person refused this test) for each
-- of the seven tests, as sensitive as a result; no
-- pregnancy test for a registration recorded as male (female, unknown and
-- other are taken); versioned; never deleted by the
-- runtime and deleted when the registration is redacted; the settings are the
-- owner's only. Rollback-only. Fictional people and places only; ids start 5e0.
--
-- Fixtures are inserted with session_replication_role = replica. Every case
-- runs as the production Outreach runtime role under the session that service
-- sets (or as the owner, where it says so); the suite fails at the end listing
-- every case whose outcome differs.
begin;

-- 0. The objects as 0171 makes them.
do $$
begin
  if to_regclass('outreach.registration_sensitive_tests') is null
     or to_regclass('outreach.sensitive_test_settings') is null
     or has_table_privilege('hid_outreach_api_runtime', 'outreach.registration_sensitive_tests', 'DELETE')
     or not has_table_privilege('hid_outreach_api_runtime', 'outreach.registration_sensitive_tests', 'SELECT,INSERT,UPDATE')
     or has_table_privilege('hid_identity_api_runtime', 'outreach.registration_sensitive_tests', 'SELECT')
     or has_table_privilege('hid_ehr_api_runtime', 'outreach.registration_sensitive_tests', 'SELECT')
     or not has_function_privilege('hid_outreach_api_runtime', 'outreach.sensitive_tests_enabled(uuid)', 'EXECUTE')
     or has_function_privilege('hid_ehr_api_runtime', 'outreach.sensitive_tests_enabled(uuid)', 'EXECUTE')
     or has_function_privilege('hid_identity_api_runtime', 'outreach.sensitive_tests_enabled(uuid)', 'EXECUTE')
     or not exists (select 1 from pg_class where oid = 'outreach.registration_sensitive_tests'::regclass
                     and relrowsecurity and relforcerowsecurity)
     or not exists (select 1 from pg_class where oid = 'outreach.sensitive_test_settings'::regclass and relrowsecurity)
     -- A result's facility is a real facility (its own foreign key, as the OFF list's), on top of the trigger's
     -- rule that it equals the case's.
     or not exists (select 1 from pg_constraint
                     where conrelid = 'outreach.registration_sensitive_tests'::regclass and contype = 'f'
                       and confrelid = 'identity.facilities'::regclass and confdeltype = 'r'
                       and conkey = array[(select attnum from pg_attribute
                                            where attrelid = 'outreach.registration_sensitive_tests'::regclass
                                              and attname = 'facility_id')])
     or exists (select 1 from pg_roles role_row
                 where role_row.rolname like 'hid\_%'
                   and role_row.oid <> (select relowner from pg_class
                                         where oid = 'outreach.sensitive_test_settings'::regclass)
                   and (has_table_privilege(role_row.oid, 'outreach.sensitive_test_settings', 'SELECT')
                        or has_table_privilege(role_row.oid, 'outreach.sensitive_test_settings', 'INSERT')
                        or has_table_privilege(role_row.oid, 'outreach.sensitive_test_settings', 'UPDATE')
                        or has_table_privilege(role_row.oid, 'outreach.registration_sensitive_tests', 'DELETE')
                        or has_function_privilege(role_row.oid, 'outreach.validate_registration_sensitive_tests()', 'EXECUTE')
                        or has_function_privilege(role_row.oid, 'outreach.registration_case_sensitive_tests_redact()', 'EXECUTE')
                        or has_function_privilege(role_row.oid, 'outreach.sensitive_test_settings_stamp()', 'EXECUTE')))
     or (select count(*) from pg_proc
          where oid in ('outreach.validate_registration_sensitive_tests()'::regprocedure,
                        'outreach.registration_case_sensitive_tests_redact()'::regprocedure)
            and prosecdef and proconfig = '{"search_path=pg_catalog, pg_temp"}'::text[]) <> 2
     or not exists (select 1 from pg_proc where oid = 'outreach.sensitive_tests_enabled(uuid)'::regprocedure
                     and prosecdef and provolatile = 's' and proconfig = '{search_path=pg_catalog}'::text[])
     or exists (select 1 from outreach.sensitive_test_settings)
     -- The trigger reads the case for share, so a redaction cannot commit between its check and the write.
     or (select prosrc from pg_proc where oid = 'outreach.validate_registration_sensitive_tests()'::regprocedure)
        !~ 'where case_row\.id = new\.registration_case_id for share;'
     -- No check requires the consent tick, who tested and counselled, the trained tick or a reactive result's
     -- follow-up, or ties the consent's method, notice or guardian to the tick (the owner's decisions of 17 December
     -- 2026), and the tester's name may be empty: the table's only two named checks are the results and HIV-only
     -- pre-test counselling.
     or (select string_agg(conname, ',' order by conname collate "C") from pg_constraint
          where conrelid = 'outreach.registration_sensitive_tests'::regclass and contype = 'c'
            and conname not like '%\_check')
        is distinct from 'registration_sensitive_tests_hiv_counselling_ck,registration_sensitive_tests_result_ck'
     or exists (select 1 from pg_attribute where attrelid = 'outreach.registration_sensitive_tests'::regclass
                 and attname = 'tester_name' and attnotnull)
     or (select string_agg(role_code || '/' || permission_code, ',' order by role_code collate "C", permission_code collate "C")
           from auth.role_permissions where permission_code like 'outreach.sensitive-test.%')
        is distinct from 'clinician/outreach.sensitive-test.read,clinician/outreach.sensitive-test.write,'
          || 'nurse/outreach.sensitive-test.read,nurse/outreach.sensitive-test.write,'
          || 'outreach_organiser/outreach.sensitive-test.read,outreach_organiser/outreach.sensitive-test.write,'
          || 'outreach_volunteer/outreach.sensitive-test.read,outreach_volunteer/outreach.sensitive-test.write' then
    raise exception 'the sensitive test objects are not as 0171 makes them';
  end if;
end $$;

-- Fixtures. Hospital H (5e00...02) with clinician C (n=1), nurse N (n=2),
-- receptionist R (n=3), admin A (n=4) and doctor D (n=5); hospital H2
-- (5e00...12) with clinician C2 (n=6); outreach group G (5e00...22) with
-- organiser O (n=7) and volunteer V (n=8); support S (n=9). Campaign 1 at H
-- (C, N, R, A, D its members), campaign 2 at H2 (C2), campaign 3 at G (O, V).
-- Registrations: 1 and 2 (female, male) in campaign 1, 3 in campaign 2, 4 in
-- campaign 3, 5 and 6 (sex unknown, other) in campaign 1, each with a consent.
set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  ('5e000000-0000-4000-8000-000000000001', 'Sensitive Test Hospital Group', 'sensitive-test-hospital-group'),
  ('5e000000-0000-4000-8000-000000000011', 'Sensitive Test Other Hospital Group', 'sensitive-test-other-hospital'),
  ('5e000000-0000-4000-8000-000000000021', 'Sensitive Test Outreach Group', 'sensitive-test-outreach-group');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('5e000000-0000-4000-8000-000000000002', '5e000000-0000-4000-8000-000000000001', 'Sensitive Test Hospital',
   'SENSITIVE-H', 'Africa/Lagos', true, 'verified'),
  ('5e000000-0000-4000-8000-000000000012', '5e000000-0000-4000-8000-000000000011', 'Sensitive Test Other Hospital',
   'SENSITIVE-H2', 'Africa/Lagos', true, 'verified'),
  ('5e000000-0000-4000-8000-000000000022', '5e000000-0000-4000-8000-000000000021', 'Sensitive Test Outreach Group',
   'SENSITIVE-G', 'Africa/Lagos', true, 'verified');
insert into identity.outreach_organisations (organization_id, facility_id, kind, display_name, organiser_account_id,
  contact_phone_lookup_hmac, contact_phone_ciphertext, contact_key_version, origin, terms_version, terms_accepted_at,
  status) values
  ('5e000000-0000-4000-8000-000000000021', '5e000000-0000-4000-8000-000000000022', 'group',
   'Sensitive Test Outreach Group', '5e010000-0000-4000-8000-000000000007', repeat('e', 64), decode(repeat('ef', 32), 'hex'),
   'k1', 'existing_account', '2026-11-01', clock_timestamp(), 'active');
create temporary table st_people (n integer primary key, subject text, role_code text, facility uuid, organization uuid)
  on commit drop;
insert into st_people values
  (1, 'synthetic:st-clinician', 'clinician', '5e000000-0000-4000-8000-000000000002', '5e000000-0000-4000-8000-000000000001'),
  (2, 'synthetic:st-nurse', 'nurse', '5e000000-0000-4000-8000-000000000002', '5e000000-0000-4000-8000-000000000001'),
  (3, 'synthetic:st-receptionist', 'receptionist', '5e000000-0000-4000-8000-000000000002', '5e000000-0000-4000-8000-000000000001'),
  (4, 'synthetic:st-admin', 'admin', '5e000000-0000-4000-8000-000000000002', '5e000000-0000-4000-8000-000000000001'),
  (5, 'synthetic:st-doctor', 'doctor', '5e000000-0000-4000-8000-000000000002', '5e000000-0000-4000-8000-000000000001'),
  (6, 'synthetic:st-clinician-two', 'clinician', '5e000000-0000-4000-8000-000000000012', '5e000000-0000-4000-8000-000000000011'),
  (7, 'synthetic:st-organiser', 'outreach_organiser', '5e000000-0000-4000-8000-000000000022', '5e000000-0000-4000-8000-000000000021'),
  (8, 'synthetic:st-volunteer', 'outreach_volunteer', '5e000000-0000-4000-8000-000000000022', '5e000000-0000-4000-8000-000000000021');
insert into auth.accounts (id, subject, email, display_name, status)
select ('5e010000-0000-4000-8000-00000000000' || n)::uuid, subject, replace(subject, 'synthetic:', '') || '@example.invalid',
       'Test Person ' || n, 'active' from st_people;
insert into auth.accounts (id, subject, email, display_name, status) values
  ('5e010000-0000-4000-8000-000000000009', 'synthetic:st-support', 'st-support@example.invalid', 'Test Support', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select ('5e020000-0000-4000-8000-00000000000' || n)::uuid, ('5e010000-0000-4000-8000-00000000000' || n)::uuid,
       'Test Person ' || n, replace(subject, 'synthetic:', '') || '@example.invalid', 'verified', role_code from st_people;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select ('5e030000-0000-4000-8000-00000000000' || n)::uuid, ('5e020000-0000-4000-8000-00000000000' || n)::uuid,
       ('5e010000-0000-4000-8000-00000000000' || n)::uuid, organization, facility, role_code, role_code, true, true
  from st_people;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), ('5e010000-0000-4000-8000-00000000000' || n)::uuid, role_code, 'facility',
       ('5e030000-0000-4000-8000-00000000000' || n)::uuid, facility, 'Synthetic sensitive test suite role'
  from st_people;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason) values
  (gen_random_uuid(), '5e010000-0000-4000-8000-000000000009', 'platform_admin', 'platform', null, null,
   'Synthetic sensitive test suite support role');
insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services, status,
  starts_at)
values
  ('5e070000-0000-4000-8000-000000000001', '5e000000-0000-4000-8000-000000000002', '5e010000-0000-4000-8000-000000000001',
   '5e030000-0000-4000-8000-000000000001', 'Sensitive Campaign 1', array['registration']::text[], 'active', now() - interval '1 day'),
  ('5e070000-0000-4000-8000-000000000002', '5e000000-0000-4000-8000-000000000012', '5e010000-0000-4000-8000-000000000006',
   '5e030000-0000-4000-8000-000000000006', 'Sensitive Campaign 2', array['registration']::text[], 'active', now() - interval '1 day'),
  ('5e070000-0000-4000-8000-000000000003', '5e000000-0000-4000-8000-000000000022', '5e010000-0000-4000-8000-000000000007',
   '5e030000-0000-4000-8000-000000000007', 'Sensitive Campaign 3', array['registration']::text[], 'active', now() - interval '1 day');
insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id)
select case when n <= 5 then '5e070000-0000-4000-8000-000000000001' when n = 6 then '5e070000-0000-4000-8000-000000000002'
            else '5e070000-0000-4000-8000-000000000003' end::uuid,
       facility, ('5e030000-0000-4000-8000-00000000000' || n)::uuid, 'admin',
       ('5e010000-0000-4000-8000-00000000000' || n)::uuid, ('5e030000-0000-4000-8000-00000000000' || n)::uuid
  from st_people;
insert into outreach.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, local_command_id,
  temporary_patient_id, full_name, sex, age_years, phone, campaign_id, created_at)
values
  ('5e080000-0000-4000-8000-000000000001', '5e000000-0000-4000-8000-000000000002', '5e010000-0000-4000-8000-000000000001',
   '5e030000-0000-4000-8000-000000000001', gen_random_uuid(), 'tmp_' || gen_random_uuid(), 'Ada Person', 'female', 29,
   '+2348000000101', '5e070000-0000-4000-8000-000000000001', now() - interval '2 hours'),
  ('5e080000-0000-4000-8000-000000000002', '5e000000-0000-4000-8000-000000000002', '5e010000-0000-4000-8000-000000000001',
   '5e030000-0000-4000-8000-000000000001', gen_random_uuid(), 'tmp_' || gen_random_uuid(), 'Bayo Person', 'male', 41,
   '+2348000000102', '5e070000-0000-4000-8000-000000000001', now() - interval '2 hours'),
  ('5e080000-0000-4000-8000-000000000003', '5e000000-0000-4000-8000-000000000012', '5e010000-0000-4000-8000-000000000006',
   '5e030000-0000-4000-8000-000000000006', gen_random_uuid(), 'tmp_' || gen_random_uuid(), 'Chika Person', 'female', 33,
   '+2348000000103', '5e070000-0000-4000-8000-000000000002', now() - interval '2 hours'),
  ('5e080000-0000-4000-8000-000000000004', '5e000000-0000-4000-8000-000000000022', '5e010000-0000-4000-8000-000000000007',
   '5e030000-0000-4000-8000-000000000007', gen_random_uuid(), 'tmp_' || gen_random_uuid(), 'Dayo Person', 'female', 25,
   '+2348000000104', '5e070000-0000-4000-8000-000000000003', now() - interval '2 hours'),
  ('5e080000-0000-4000-8000-000000000005', '5e000000-0000-4000-8000-000000000002', '5e010000-0000-4000-8000-000000000001',
   '5e030000-0000-4000-8000-000000000001', gen_random_uuid(), 'tmp_' || gen_random_uuid(), 'Ebun Person', 'unknown', 27,
   '+2348000000105', '5e070000-0000-4000-8000-000000000001', now() - interval '2 hours'),
  ('5e080000-0000-4000-8000-000000000006', '5e000000-0000-4000-8000-000000000002', '5e010000-0000-4000-8000-000000000001',
   '5e030000-0000-4000-8000-000000000001', gen_random_uuid(), 'tmp_' || gen_random_uuid(), 'Funmi Person', 'other', 31,
   '+2348000000106', '5e070000-0000-4000-8000-000000000001', now() - interval '2 hours');
insert into outreach.registration_consents (registration_case_id, facility_id, consent_text_version, language, method,
  captured_by_account_id, captured_by_membership_id)
select case_row.id, case_row.facility_id, 'notice-2026-11-01', 'en', 'verbal_read_aloud', case_row.created_by_account_id,
       case_row.created_by_membership_id
  from outreach.registration_cases case_row where case_row.id::text like '5e080000-%';
set local session_replication_role = origin;

create temporary table st_cases (seq serial, name text primary key, expected text not null, actual text) on commit drop;
grant select, insert on st_cases to public;
grant usage on sequence st_cases_seq_seq to public;

create function pg_temp.st_try(run_role text, subject text, facility text, membership text, statement text,
  keep boolean, kind text, purpose text default 'direct-care') returns text language plpgsql as $$
declare outcome text; affected bigint;
begin
  perform set_config('app.actor_subject', coalesce(subject, ''), true),
          set_config('app.facility_id', coalesce(facility, ''), true),
          set_config('app.membership_id', coalesce(membership, ''), true),
          set_config('app.correlation_id', 'outreach-sensitive-tests-suite', true),
          set_config('app.purpose_of_use', case when subject is null then '' else purpose end, true);
  if run_role is not null then execute format('set local role %I', run_role); end if;
  begin
    if kind = 'query' then
      execute format('select coalesce(string_agg(row_text::text, %L), %L) from (%s) answered(row_text)', ' | ', 'none', statement)
        into outcome;
    else
      execute statement;
      get diagnostics affected = row_count;
      outcome := case when kind = 'count' then 'rows ' || affected else 'ok' end;
    end if;
    if not keep then raise exception using errcode = 'P0001', message = 'outreach-sensitive-tests-suite: undo'; end if;
  exception when others then
    if sqlerrm <> 'outreach-sensitive-tests-suite: undo' then outcome := sqlstate || ': ' || sqlerrm; end if;
  end;
  if run_role is not null then reset role; end if;
  return outcome;
end $$;
-- As person n (1-8) through the Outreach runtime.
create function pg_temp.as_person(case_name text, expected text, n integer, statement text, keep boolean default false,
  kind text default 'query') returns void language plpgsql as $$
declare person record;
begin
  select * into person from pg_temp.st_people where st_people.n = as_person.n;
  insert into pg_temp.st_cases (name, expected, actual)
  values (case_name, expected, pg_temp.st_try('hid_outreach_api_runtime', person.subject, person.facility::text,
    '5e030000-0000-4000-8000-00000000000' || n, statement, keep, kind));
end $$;
-- As the session user (the switch's owner here), with no staff session.
create function pg_temp.as_owner(case_name text, expected text, statement text, keep boolean default false,
  kind text default 'query') returns void language plpgsql as $$
begin
  insert into pg_temp.st_cases (name, expected, actual)
  values (case_name, expected, pg_temp.st_try(null, null, null, null, statement, keep, kind));
end $$;
create function pg_temp.support(case_name text, expected text, statement text) returns void language plpgsql as $$
begin
  insert into pg_temp.st_cases (name, expected, actual)
  values (case_name, expected, pg_temp.st_try('hid_identity_api_runtime', 'synthetic:st-support', null, null, statement,
    true, 'query', 'healthcare-operations'));
end $$;
-- An insert of registration c's result of one test by person n, with extra columns (the consent among them). The
-- tester, who tested and counselled ('Counsellor Bisi') and the trained tick are always given.
create function pg_temp.ins(c integer, n integer, test text, result text, cols text default '', vals text default '')
returns text language sql as $$
  select format($i$insert into outreach.registration_sensitive_tests (registration_case_id, facility_id, test, result,
      tester_name, counsellor_name, tester_trained, version, set_version, recorded_by_account_id,
      recorded_by_membership_id, updated_by_account_id,
      updated_by_membership_id, idempotency_key, request_sha256%s) values ('5e080000-0000-4000-8000-00000000000%s',
      (select facility from pg_temp.st_people where n = %s), %L, %L, 'Nurse Ama, HTS counsellor', 'Counsellor Bisi',
      true, 1, 1,
      '5e010000-0000-4000-8000-00000000000%s', '5e030000-0000-4000-8000-00000000000%s',
      '5e010000-0000-4000-8000-00000000000%s', '5e030000-0000-4000-8000-00000000000%s', 'sensitive-suite-key-0001',
      repeat('a', 64)%s)$i$,
    case when cols = '' then '' else ', ' || cols end, c, n, test, result, n, n, n, n,
    case when vals = '' then '' else ', ' || vals end) $$;
-- The consent columns, ticked by the person themself.
create function pg_temp.cc(extra text default '') returns text language sql as $$
  select 'consented, consent_method, consent_notice_version' || case when extra = '' then '' else ', ' || extra end $$;
create function pg_temp.cv(extra text default '') returns text language sql as $$
  select 'true, ''self'', ''sensitive-notice-2026-12-17''' || case when extra = '' then '' else ', ' || extra end $$;
-- An update of registration c's row of a test by person n to the next version, setting cols.
create function pg_temp.upd(c integer, n integer, test text, sets text) returns text language sql as $$
  select format($u$update outreach.registration_sensitive_tests set %s, version = version + 1, set_version = set_version + 1,
      updated_by_account_id = '5e010000-0000-4000-8000-00000000000%s',
      updated_by_membership_id = '5e030000-0000-4000-8000-00000000000%s',
      idempotency_key = 'sensitive-suite-key-0002', request_sha256 = repeat('b', 64)
      where registration_case_id = '5e080000-0000-4000-8000-00000000000%s' and test = %L$u$, sets, n, n, c, test) $$;
grant select on pg_temp.st_people to public;
grant execute on function pg_temp.ins(integer, integer, text, text, text, text), pg_temp.cc(text), pg_temp.cv(text),
  pg_temp.upd(integer, integer, text, text) to public;
create function pg_temp.check_message(constraint_name text) returns text language sql as $$
  select '23514: new row for relation "registration_sensitive_tests" violates check constraint "' || constraint_name || '"' $$;
create function pg_temp.settings_message(constraint_name text) returns text language sql as $$
  select '23514: new row for relation "sensitive_test_settings" violates check constraint "' || constraint_name || '"' $$;
\set follow '''result_given_in_person, posttest_counselled, referred_to'''
\set follow_ok '''true, true, ''''HTS clinic, Ilorin'''''''

-- 1. Every test is on everywhere at first: no switch-on step, at a hospital or a newly signed-up outreach group.
\set all_tests '''{hiv,hbsag,anti_hcv,anti_hav_igm,syphilis,pregnancy,genotype}'''
select pg_temp.as_owner('1a no facility has an OFF row', '0',
  $s$select count(*) from outreach.sensitive_test_settings$s$);
select pg_temp.as_person('1b the runtime reads every test on at the hospital', :all_tests,
  1, $s$select outreach.sensitive_tests_enabled('5e000000-0000-4000-8000-000000000002')::text$s$);
select pg_temp.as_person('1c and at the outreach group', :all_tests,
  7, $s$select outreach.sensitive_tests_enabled('5e000000-0000-4000-8000-000000000022')::text$s$);
select pg_temp.as_person('1d the runtime cannot read the OFF list', '42501: permission denied for table sensitive_test_settings',
  1, $s$select disabled_tests from outreach.sensitive_test_settings$s$);
select pg_temp.as_person('1e nor switch a test off', '42501: permission denied for table sensitive_test_settings',
  1, $s$insert into outreach.sensitive_test_settings (facility_id, disabled_tests, reason)
       values ('5e000000-0000-4000-8000-000000000002', '{hiv}', 'x')$s$, false, 'statement');

-- 2. The OFF list (the owner's, for emergencies): a reason whenever a test is off; the seven tests only.
select pg_temp.as_owner('2a a test off without a reason is refused', pg_temp.settings_message('sensitive_test_settings_reason_ck'),
  $s$insert into outreach.sensitive_test_settings (facility_id, disabled_tests)
       values ('5e000000-0000-4000-8000-000000000012', '{hiv}')$s$, false, 'statement');
select pg_temp.as_owner('2b an unknown test ("aids") is refused', pg_temp.settings_message('sensitive_test_settings_tests_ck'),
  $s$insert into outreach.sensitive_test_settings (facility_id, disabled_tests, reason)
       values ('5e000000-0000-4000-8000-000000000012', '{aids}', 'Synthetic reason')$s$, false, 'statement');
select pg_temp.as_owner('2c a row with nothing off needs no reason', 'rows 1',
  $s$insert into outreach.sensitive_test_settings (facility_id) values ('5e000000-0000-4000-8000-000000000012')$s$,
  false, 'count');
select pg_temp.as_owner('2d HIV and hepatitis B off at hospital H2, with the reason', 'rows 1',
  $s$insert into outreach.sensitive_test_settings (facility_id, disabled_tests, reason)
       values ('5e000000-0000-4000-8000-000000000012', '{hiv,hbsag}', 'Synthetic: test kits recalled')$s$, true, 'count');
select pg_temp.as_owner('2e the change is stamped', 'true',
  $s$select (changed_at > now() - interval '1 minute')::text from outreach.sensitive_test_settings$s$);
select pg_temp.as_person('2f the runtime reads H2''s tests without them', '{anti_hcv,anti_hav_igm,syphilis,pregnancy,genotype}',
  6, $s$select outreach.sensitive_tests_enabled('5e000000-0000-4000-8000-000000000012')::text$s$);
select pg_temp.as_person('2g and every test still on at hospital H', :all_tests,
  1, $s$select outreach.sensitive_tests_enabled('5e000000-0000-4000-8000-000000000002')::text$s$);

-- 3. The rules of a result (at H, every test on with no row).
-- Nothing a person leaves empty stops a save (the owner's decisions of 17 December 2026), the consent tick included:
-- the registration's consent covers the sensitive tests.
select pg_temp.as_person('3a an HIV result without pre-test counselling is taken', 'ok',
  1, pg_temp.ins(1, 1, 'hiv', 'non_reactive', pg_temp.cc(), pg_temp.cv()), false, 'statement');
select pg_temp.as_person('3b HIV not done needs no counselling and no consent', 'ok',
  1, pg_temp.ins(1, 1, 'hiv', 'not_done', 'consented', 'false'), false, 'statement');
select pg_temp.as_person('3c a result without the consent tick is taken', 'ok',
  1, pg_temp.ins(1, 1, 'hbsag', 'non_reactive', 'consented', 'false'), false, 'statement');
select pg_temp.as_person('3d a consent without its method and notice is taken', 'ok',
  1, pg_temp.ins(1, 1, 'hbsag', 'non_reactive', 'consented', 'true'), false, 'statement');
select pg_temp.as_person('3d2 and a consent method without the consent tick', 'ok',
  1, pg_temp.ins(1, 1, 'hbsag', 'not_done', 'consented, consent_method', $v$false, 'self'$v$), false, 'statement');
select pg_temp.as_person('3d3 and a notice version without it', 'ok',
  1, pg_temp.ins(1, 1, 'hbsag', 'not_done', 'consented, consent_notice_version',
     $v$false, 'sensitive-notice-2026-12-17'$v$), false, 'statement');
select pg_temp.as_person('3e a guardian''s consent without the guardian''s name is taken', 'ok',
  1, pg_temp.ins(1, 1, 'hbsag', 'non_reactive', 'consented, consent_method, consent_notice_version',
     $v$true, 'guardian', 'sensitive-notice-2026-12-17'$v$), false, 'statement');
select pg_temp.as_person('3f a guardian''s name with the person''s own consent is taken (both kept as given)', 'ok',
  1, pg_temp.ins(1, 1, 'hbsag', 'non_reactive', pg_temp.cc('guardian_name'), pg_temp.cv('''Mama Ada''')), false, 'statement');
select pg_temp.as_person('3f2 a guardian''s name without the consent tick is taken', 'ok',
  1, pg_temp.ins(1, 1, 'hbsag', 'not_done', 'consented, guardian_name', $v$false, 'Mama Ada'$v$), false, 'statement');
select pg_temp.as_person('3f3 a guardian''s name with a consent whose method is not given is taken', 'ok',
  1, pg_temp.ins(1, 1, 'hbsag', 'non_reactive', 'consented, guardian_name', $v$true, 'Mama Ada'$v$), false, 'statement');
select pg_temp.as_person('3g a guardian''s consent with the name is taken', 'ok',
  1, pg_temp.ins(1, 1, 'hbsag', 'non_reactive', 'consented, consent_method, consent_notice_version, guardian_name',
     $v$true, 'guardian', 'sensitive-notice-2026-12-17', 'Mama Ada'$v$), false, 'statement');
select pg_temp.as_person('3h a reactive result without its follow-up is taken (the website still asks for it)', 'ok',
  1, pg_temp.ins(1, 1, 'hbsag', 'reactive', pg_temp.cc(), pg_temp.cv()), false, 'statement');
select pg_temp.as_person('3i and with its ticks but without the referral', 'ok',
  1, pg_temp.ins(1, 1, 'hbsag', 'reactive', pg_temp.cc('result_given_in_person, posttest_counselled'),
     pg_temp.cv('true, true')), false, 'statement');
select pg_temp.as_person('3j "positive" is no rapid-test result', pg_temp.check_message('registration_sensitive_tests_result_ck'),
  1, pg_temp.ins(1, 1, 'hiv', 'positive', pg_temp.cc('hiv_pretest_counselled, ' || :follow),
     pg_temp.cv('true, ' || :follow_ok)), false, 'statement');
select pg_temp.as_person('3k pre-test counselling is recorded for HIV only',
  pg_temp.check_message('registration_sensitive_tests_hiv_counselling_ck'),
  1, pg_temp.ins(1, 1, 'syphilis', 'non_reactive', pg_temp.cc('hiv_pretest_counselled'), pg_temp.cv('true')),
  false, 'statement');
-- (The trigger runs before the checks: a test no facility can switch on is never on.)
select pg_temp.as_person('3l an unknown test is refused', '55000: OUTREACH_SENSITIVE_TEST_OFF',
  1, pg_temp.ins(1, 1, 'aids', 'reactive', pg_temp.cc(), pg_temp.cv()), false, 'statement');
select pg_temp.as_person('3m a blank tester is refused',
  '23514: new row for relation "registration_sensitive_tests" violates check constraint "registration_sensitive_tests_tester_name_check"',
  1, replace(pg_temp.ins(1, 1, 'syphilis', 'non_reactive', pg_temp.cc(), pg_temp.cv()), '''Nurse Ama, HTS counsellor''',
     ''' '''), false, 'statement');
select pg_temp.as_person('3m2 a result without the tester''s name is taken', 'ok',
  1, replace(pg_temp.ins(1, 1, 'syphilis', 'non_reactive', pg_temp.cc(), pg_temp.cv()), '''Nurse Ama, HTS counsellor''',
     'null'), false, 'statement');
select pg_temp.as_person('3n the clinician records a reactive HIV result with its follow-up', 'rows 1',
  1, pg_temp.ins(1, 1, 'hiv', 'reactive', pg_temp.cc('hiv_pretest_counselled, ' || :follow),
     pg_temp.cv('true, ' || :follow_ok)), true, 'count');
select pg_temp.as_person('3o a second HIV row for the registration is refused',
  '23505: duplicate key value violates unique constraint "registration_sensitive_tests_pkey"',
  1, pg_temp.ins(1, 1, 'hiv', 'not_done', 'consented', 'false'), false, 'statement');
select pg_temp.as_person('3p another account cannot be named as the recorder', '42501: OUTREACH_SENSITIVE_TESTS_ACTOR_MISMATCH',
  2, pg_temp.ins(1, 1, 'syphilis', 'not_done', 'consented', 'false'), false, 'statement');
select pg_temp.as_person('3p2 an insert names the actor as the recorder, not another account',
  '23514: OUTREACH_SENSITIVE_TESTS_VERSION_INVALID',
  1, regexp_replace(pg_temp.ins(1, 1, 'syphilis', 'not_done', 'consented', 'false'),
     '5e010000-0000-4000-8000-000000000001', '5e010000-0000-4000-8000-000000000002'), false, 'statement');
select pg_temp.as_person('3p3 nor another membership', '23514: OUTREACH_SENSITIVE_TESTS_VERSION_INVALID',
  1, regexp_replace(pg_temp.ins(1, 1, 'syphilis', 'not_done', 'consented', 'false'),
     '5e030000-0000-4000-8000-000000000001', '5e030000-0000-4000-8000-000000000002'), false, 'statement');
select pg_temp.as_person('3p4 an insert starts at version 1', '23514: OUTREACH_SENSITIVE_TESTS_VERSION_INVALID',
  1, replace(pg_temp.ins(1, 1, 'syphilis', 'not_done', 'consented', 'false'), 'true, 1, 1,', 'true, 2, 1,'),
  false, 'statement');
select pg_temp.as_person('3p5 a referral over 200 characters is refused',
  pg_temp.check_message('registration_sensitive_tests_referred_to_check'),
  1, pg_temp.ins(1, 1, 'hbsag', 'reactive', pg_temp.cc(:follow), pg_temp.cv('true, true, repeat(''r'', 201)')),
  false, 'statement');
select pg_temp.as_person('3p6 a referral of 200 characters is taken', 'ok',
  1, pg_temp.ins(1, 1, 'hbsag', 'reactive', pg_temp.cc(:follow), pg_temp.cv('true, true, repeat(''r'', 200)')),
  false, 'statement');
select pg_temp.as_person('3q a genotype needs no follow-up', 'rows 1',
  1, pg_temp.ins(1, 1, 'genotype', 'SS', pg_temp.cc(), pg_temp.cv()), true, 'count');
select pg_temp.as_person('3r "reactive" is no genotype', pg_temp.check_message('registration_sensitive_tests_result_ck'),
  1, pg_temp.ins(1, 1, 'genotype', 'reactive', pg_temp.cc(:follow), pg_temp.cv(:follow_ok)), false, 'statement');
select pg_temp.as_person('3s a positive pregnancy test without its follow-up is taken', 'ok',
  1, pg_temp.ins(1, 1, 'pregnancy', 'positive', pg_temp.cc(), pg_temp.cv()), false, 'statement');
select pg_temp.as_person('3t "reactive" is no pregnancy result', pg_temp.check_message('registration_sensitive_tests_result_ck'),
  1, pg_temp.ins(1, 1, 'pregnancy', 'reactive', pg_temp.cc(:follow), pg_temp.cv(:follow_ok)), false, 'statement');
select pg_temp.as_person('3u a positive pregnancy test with its follow-up is taken', 'rows 1',
  1, pg_temp.ins(1, 1, 'pregnancy', 'positive', pg_temp.cc(:follow), pg_temp.cv(:follow_ok)), true, 'count');
select pg_temp.as_person('3v no pregnancy test for a registration recorded as male',
  '23514: OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE',
  1, pg_temp.ins(2, 1, 'pregnancy', 'negative', pg_temp.cc(), pg_temp.cv()), false, 'statement');
select pg_temp.as_person('3v2 a pregnancy test for a registration whose sex is unknown is taken', 'rows 1',
  1, pg_temp.ins(5, 1, 'pregnancy', 'negative', pg_temp.cc(), pg_temp.cv()), false, 'count');
select pg_temp.as_person('3v3 and for one recorded as other', 'rows 1',
  1, pg_temp.ins(6, 1, 'pregnancy', 'positive', pg_temp.cc(), pg_temp.cv()), false, 'count');
select pg_temp.as_person('3w his syphilis result is taken', 'rows 1',
  1, pg_temp.ins(2, 1, 'syphilis', 'non_reactive', pg_temp.cc(), pg_temp.cv()), true, 'count');
select pg_temp.as_person('3x a repeat after an invalid kit is marked', 'rows 1',
  1, pg_temp.ins(2, 1, 'hbsag', 'non_reactive', pg_temp.cc('repeated_after_invalid'), pg_temp.cv('true')), true, 'count');
-- Not enforced (the owner's decision of 17 December 2026, overruling the clinical lead's condition): an HIV,
-- syphilis, HBsAg or anti-HCV result is taken without who did the test and the counselling, and with the trained tick
-- false.
select pg_temp.as_person('3y an HIV result without who tested and counselled is taken', 'ok',
  1, replace(pg_temp.ins(2, 1, 'hiv', 'non_reactive', pg_temp.cc('hiv_pretest_counselled'), pg_temp.cv('true')),
     '''Counsellor Bisi''', 'null'), false, 'statement');
select pg_temp.as_person('3y2 an HIV result with the trained tick false is taken', 'ok',
  1, replace(pg_temp.ins(2, 1, 'hiv', 'invalid', pg_temp.cc('hiv_pretest_counselled'), pg_temp.cv('true')),
     'true, 1, 1,', 'false, 1, 1,'), false, 'statement');
-- (3y3, 3y5, 3y11, 3y12 and 3y13 are on registration 1, which has no syphilis, HBsAg or anti-HCV row, so each insert
-- is taken, not refused as a duplicate.)
select pg_temp.as_person('3y3 and a reactive syphilis result with the trained tick false', 'ok',
  1, replace(pg_temp.ins(1, 1, 'syphilis', 'reactive', pg_temp.cc(:follow), pg_temp.cv(:follow_ok)),
     'true, 1, 1,', 'false, 1, 1,'), false, 'statement');
select pg_temp.as_person('3y13 and a syphilis result without who tested and counselled', 'ok',
  1, replace(pg_temp.ins(1, 1, 'syphilis', 'non_reactive', pg_temp.cc(), pg_temp.cv()), '''Counsellor Bisi''', 'null'),
  false, 'statement');
select pg_temp.as_person('3y4 and an anti-HCV result without who tested and counselled', 'ok',
  1, replace(pg_temp.ins(2, 1, 'anti_hcv', 'non_reactive', pg_temp.cc(), pg_temp.cv()), '''Counsellor Bisi''', 'null'),
  false, 'statement');
select pg_temp.as_person('3y5 and an HBsAg result without the trained tick (it defaults to false)', 'ok',
  1, replace(replace(pg_temp.ins(1, 1, 'hbsag', 'invalid', pg_temp.cc(), pg_temp.cv()), 'tester_trained, ', ''),
     'true, 1, 1,', '1, 1,'), false, 'statement');
select pg_temp.as_person('3y11 and an anti-HCV result with the trained tick false', 'ok',
  1, replace(pg_temp.ins(1, 1, 'anti_hcv', 'non_reactive', pg_temp.cc(), pg_temp.cv()), 'true, 1, 1,', 'false, 1, 1,'),
  false, 'statement');
select pg_temp.as_person('3y12 and an HBsAg result without who tested and counselled', 'ok',
  1, replace(pg_temp.ins(1, 1, 'hbsag', 'non_reactive', pg_temp.cc(), pg_temp.cv()), '''Counsellor Bisi''', 'null'),
  false, 'statement');
select pg_temp.as_person('3y14 and an HIV result with neither, nor a tester', 'ok',
  1, replace(replace(replace(pg_temp.ins(2, 1, 'hiv', 'reactive', pg_temp.cc(), pg_temp.cv()), '''Counsellor Bisi''',
     'null'), 'true, 1, 1,', 'false, 1, 1,'), '''Nurse Ama, HTS counsellor''', 'null'), false, 'statement');
select pg_temp.as_person('3y6 a blank name of who tested and counselled is refused',
  '23514: new row for relation "registration_sensitive_tests" violates check constraint "registration_sensitive_tests_counsellor_name_check"',
  1, replace(pg_temp.ins(2, 1, 'anti_hcv', 'non_reactive', pg_temp.cc(), pg_temp.cv()), '''Counsellor Bisi''', ''' '''),
  false, 'statement');
select pg_temp.as_person('3y7 a name over 100 characters is refused',
  '23514: new row for relation "registration_sensitive_tests" violates check constraint "registration_sensitive_tests_counsellor_name_check"',
  1, replace(pg_temp.ins(2, 1, 'anti_hcv', 'non_reactive', pg_temp.cc(), pg_temp.cv()), '''Counsellor Bisi''',
     'repeat(''c'', 101)'), false, 'statement');
select pg_temp.as_person('3y8 HIV not done needs neither', 'ok',
  1, replace(replace(pg_temp.ins(2, 1, 'hiv', 'not_done', 'consented', 'false'), '''Counsellor Bisi''', 'null'),
     'true, 1, 1,', 'false, 1, 1,'), false, 'statement');
select pg_temp.as_person('3y9 a hepatitis A, pregnancy or genotype result needs neither', 'ok',
  1, format('do $x$ begin %s; %s; %s; end $x$',
     replace(replace(pg_temp.ins(2, 1, 'anti_hav_igm', 'non_reactive', pg_temp.cc(), pg_temp.cv()),
       '''Counsellor Bisi''', 'null'), 'true, 1, 1,', 'false, 1, 1,'),
     pg_temp.upd(1, 1, 'pregnancy', 'counsellor_name = null, tester_trained = false'),
     replace(replace(pg_temp.ins(2, 1, 'genotype', 'AA', pg_temp.cc(), pg_temp.cv()),
       '''Counsellor Bisi''', 'null'), 'true, 1, 1,', 'false, 1, 1,')), false, 'statement');
select pg_temp.as_person('3y10 the tester may be the one who counselled, and a correction may clear the name', 'ok',
  1, format('do $x$ begin %s; %s; end $x$', pg_temp.upd(2, 1, 'syphilis', 'counsellor_name = tester_name'),
     replace(pg_temp.upd(2, 1, 'syphilis', 'counsellor_name = null'), 'sensitive-suite-key-0002',
       'sensitive-suite-key-0004')), false, 'statement');

-- 3z. "declined" (0225): the person refused this test. Registration 5 (sex unknown) has no row, so each insert is
-- taken or refused on its own; nothing but the test and its result is given (the consent answer, not null, is false).
create function pg_temp.bare(c integer, n integer, test text, result text) returns text language sql as $$
  select replace(replace(replace(pg_temp.ins(c, n, test, result, 'consented', 'false'), '''Counsellor Bisi''', 'null'),
    'true, 1, 1,', 'false, 1, 1,'), '''Nurse Ama, HTS counsellor''', 'null') $$;
grant execute on function pg_temp.bare(integer, integer, text, text) to public;
select pg_temp.as_person('3z1 ' || test || ' takes declined with nothing else given', 'rows 1',
  1, pg_temp.bare(5, 1, test, 'declined'), false, 'count')
  from unnest(array['hiv', 'hbsag', 'anti_hcv', 'anti_hav_igm', 'syphilis', 'pregnancy', 'genotype']) test;
-- Every value 0171 took is still taken, not_done among them (32 pairs).
select pg_temp.as_person('3z2 ' || test || ' still takes ' || result, 'rows 1',
  1, pg_temp.bare(5, 1, test, result), false, 'count')
  from (values ('hiv', array['non_reactive', 'reactive', 'invalid', 'not_done']),
               ('hbsag', array['non_reactive', 'reactive', 'invalid', 'not_done']),
               ('anti_hcv', array['non_reactive', 'reactive', 'invalid', 'not_done']),
               ('anti_hav_igm', array['non_reactive', 'reactive', 'invalid', 'not_done']),
               ('syphilis', array['non_reactive', 'reactive', 'invalid', 'not_done']),
               ('pregnancy', array['positive', 'negative', 'invalid', 'not_done']),
               ('genotype', array['AA', 'AS', 'AC', 'SS', 'SC', 'CC', 'invalid', 'not_done'])) tests(test, results),
       unnest(tests.results) result;
select pg_temp.as_person('3z3 ' || test || ' takes no other word for it (' || result || ')',
  pg_temp.check_message('registration_sensitive_tests_result_ck'),
  1, pg_temp.bare(5, 1, test, result), false, 'statement')
  from unnest(array['hiv', 'pregnancy', 'genotype']) test, unnest(array['Declined', 'refused', '']) result;
select pg_temp.as_person('3z4 a declined pregnancy test is still not recorded for a person registered as male',
  '23514: OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE', 1, pg_temp.bare(2, 1, 'pregnancy', 'declined'), false, 'statement');
select pg_temp.as_person('3z5 counselled, then declined: the counselling and the tester are kept as given', 'ok',
  1, pg_temp.ins(5, 1, 'hiv', 'declined', 'consented, hiv_pretest_counselled', 'false, true'), false, 'statement');
-- A correction overwrites the row, whichever way it goes (0171: no history). Registration 6 keeps the row.
select pg_temp.as_person('3z6 a reactive result with its follow-up', 'rows 1',
  1, pg_temp.ins(6, 1, 'syphilis', 'reactive', pg_temp.cc(:follow), pg_temp.cv(:follow_ok)), true, 'count');
select pg_temp.as_person('3z7 saved again as declined by the nurse', 'rows 1',
  2, pg_temp.upd(6, 2, 'syphilis', 'result = ''declined'', consented = false, consent_method = null, '
     || 'consent_notice_version = null, result_given_in_person = null, posttest_counselled = null, referred_to = null'),
  true, 'count');
select pg_temp.as_person('3z8 leaves nothing of the earlier result', 'syphilis/declined/2/-/-/-',
  2, $s$select concat_ws('/', test, result, version, coalesce(result_given_in_person::text, '-'),
              coalesce(posttest_counselled::text, '-'), coalesce(referred_to, '-'))
       from outreach.registration_sensitive_tests
       where registration_case_id = '5e080000-0000-4000-8000-000000000006'$s$);
select pg_temp.as_person('3z9 and the test may be done after all', 'rows 1',
  2, pg_temp.upd(6, 2, 'syphilis', 'result = ''non_reactive'''), false, 'count');

-- 4. Who reads and writes.
select pg_temp.as_person('4a the nurse reads registration 1''s results', 'genotype/SS/1|hiv/reactive/1|pregnancy/positive/1',
  2, $s$select string_agg(concat_ws('/', test, result, version), '|' order by test) from outreach.registration_sensitive_tests
       where registration_case_id = '5e080000-0000-4000-8000-000000000001'$s$);
select pg_temp.as_person('4b the nurse corrects the genotype to the next version', 'rows 1',
  2, pg_temp.upd(1, 2, 'genotype', 'result = ''SC'''), true, 'count');
select pg_temp.as_person('4c skipping a version is refused', '23514: OUTREACH_SENSITIVE_TESTS_VERSION_INVALID',
  2, replace(pg_temp.upd(1, 2, 'genotype', 'result = ''AS'''), 'version = version + 1', 'version = version + 2'),
  false, 'statement');
select pg_temp.as_person('4d an update with the same set version is refused', '23514: OUTREACH_SENSITIVE_TESTS_VERSION_INVALID',
  2, replace(pg_temp.upd(1, 2, 'genotype', 'result = ''AS'''), 'set_version = set_version + 1', 'set_version = set_version'),
  false, 'statement');
select pg_temp.as_person('4e the test of a row never changes', '23514: OUTREACH_SENSITIVE_TESTS_VERSION_INVALID',
  2, pg_temp.upd(1, 2, 'genotype', 'test = ''hbsag'', result = ''non_reactive'''), false, 'statement');
select pg_temp.as_person('4f the receptionist reads none', 'none', 3,
  $s$select registration_case_id from outreach.registration_sensitive_tests$s$);
select pg_temp.as_person('4g though the receptionist sees the registration', '1',
  3, $s$select count(*) from outreach.registration_cases where id = '5e080000-0000-4000-8000-000000000001'$s$);
select pg_temp.as_person('4h nor records any', '42501: new row violates row-level security policy for table "registration_sensitive_tests"',
  3, pg_temp.ins(1, 3, 'syphilis', 'not_done', 'consented', 'false'), false, 'statement');
select pg_temp.as_person('4i nor changes any', 'rows 0',
  3, pg_temp.upd(1, 3, 'genotype', 'result = ''AA'''), false, 'count');
select pg_temp.as_person('4j the admin reads none', 'none', 4,
  $s$select registration_case_id from outreach.registration_sensitive_tests$s$);
select pg_temp.as_person('4k nor records any', '42501: new row violates row-level security policy for table "registration_sensitive_tests"',
  4, pg_temp.ins(1, 4, 'syphilis', 'not_done', 'consented', 'false'), false, 'statement');
select pg_temp.as_person('4l the doctor reads none', 'none', 5,
  $s$select registration_case_id from outreach.registration_sensitive_tests$s$);
select pg_temp.as_person('4m a clinician at another hospital reads none', 'none', 6,
  $s$select registration_case_id from outreach.registration_sensitive_tests$s$);
select pg_temp.as_person('4n nor records one for a registration of H', '23514: OUTREACH_REGISTRATION_NOT_FOUND',
  6, pg_temp.ins(1, 6, 'syphilis', 'not_done', 'consented', 'false'), false, 'statement');
select pg_temp.as_person('4o nor an HIV result at its own hospital, where the owner switched HIV off',
  '55000: OUTREACH_SENSITIVE_TEST_OFF',
  6, pg_temp.ins(3, 6, 'hiv', 'non_reactive', pg_temp.cc('hiv_pretest_counselled'), pg_temp.cv('true')), false, 'statement');
select pg_temp.as_person('4o2 but a hepatitis A result there, still on', 'rows 1',
  6, pg_temp.ins(3, 6, 'anti_hav_igm', 'reactive', pg_temp.cc(:follow), pg_temp.cv(:follow_ok)), false, 'count');
select pg_temp.as_person('4p the runtime never deletes', '42501: permission denied for table registration_sensitive_tests',
  1, $s$delete from outreach.registration_sensitive_tests$s$, false, 'statement');
-- Nor does the owner outside a retention run. Only a role that bypasses row-level security (a superuser build)
-- reaches the trigger's refusal; the owner of a NOSUPERUSER build is stopped first by the forced policies (no row
-- to delete), and a session user without DELETE by the privilege. Nothing is deleted either way.
select case when (select rolsuper or rolbypassrls from pg_roles where rolname = current_user)
            then '55000: OUTREACH_SENSITIVE_TESTS_IMMUTABLE'
            when has_table_privilege('outreach.registration_sensitive_tests', 'DELETE') then 'rows 0'
            else '42501: permission denied for table registration_sensitive_tests' end as owner_delete \gset
select pg_temp.as_owner('4p2 the owner deletes nothing outside a retention run', :'owner_delete',
  $s$delete from outreach.registration_sensitive_tests$s$, false, 'count');
-- A clinician of H who is in no campaign of the case does not see it (the restrictive case policy).
set local session_replication_role = replica;
delete from outreach.campaign_members where membership_id = '5e030000-0000-4000-8000-000000000001';
set local session_replication_role = origin;
select pg_temp.as_person('4q a clinician outside the case''s campaign reads none', 'none', 1,
  $s$select registration_case_id from outreach.registration_sensitive_tests$s$);
set local session_replication_role = replica;
insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id)
values ('5e070000-0000-4000-8000-000000000001', '5e000000-0000-4000-8000-000000000002', '5e030000-0000-4000-8000-000000000001',
        'admin', '5e010000-0000-4000-8000-000000000001', '5e030000-0000-4000-8000-000000000001');
set local session_replication_role = origin;
-- Reading is not writing: a nurse whose role has .read but not .write reads the results and records and changes none.
set local session_replication_role = replica;
create temporary table st_saved_write on commit drop as
  select * from auth.role_permissions where role_code = 'nurse' and permission_code = 'outreach.sensitive-test.write';
delete from auth.role_permissions where role_code = 'nurse' and permission_code = 'outreach.sensitive-test.write';
set local session_replication_role = origin;
select pg_temp.as_person('4r a nurse with .read and not .write reads registration 1''s results', '3',
  2, $s$select count(*) from outreach.registration_sensitive_tests
       where registration_case_id = '5e080000-0000-4000-8000-000000000001'$s$);
select pg_temp.as_person('4s but records none', '42501: new row violates row-level security policy for table "registration_sensitive_tests"',
  2, pg_temp.ins(1, 2, 'syphilis', 'not_done', 'consented', 'false'), false, 'statement');
select pg_temp.as_person('4t nor changes any', 'rows 0',
  2, pg_temp.upd(1, 2, 'genotype', 'result = ''AA'''), false, 'count');
set local session_replication_role = replica;
insert into auth.role_permissions select * from st_saved_write;
set local session_replication_role = origin;

-- Declined is as sensitive as a result: the same readers and writers.
select pg_temp.as_person('4u the receptionist does not see that a test was declined', 'none', 3,
  $s$select result from outreach.registration_sensitive_tests
       where registration_case_id = '5e080000-0000-4000-8000-000000000006'$s$);
select pg_temp.as_person('4v nor records it',
  '42501: new row violates row-level security policy for table "registration_sensitive_tests"',
  3, pg_temp.bare(5, 3, 'hiv', 'declined'), false, 'statement');
select pg_temp.as_person('4w the volunteer of a group records it there', 'rows 1',
  8, pg_temp.bare(4, 8, 'syphilis', 'declined'), false, 'count');

-- 5. An outreach group: its organiser and its volunteer record with no switch-on step and no tester role (owner
-- decisions, 17 December 2026).
select pg_temp.as_person('5a the organiser reads none of the hospital''s results', 'none', 7,
  $s$select registration_case_id from outreach.registration_sensitive_tests$s$);
select pg_temp.as_person('5b the organiser records an HIV result at the group, nothing switched on first', 'rows 1',
  7, pg_temp.ins(4, 7, 'hiv', 'non_reactive', pg_temp.cc('hiv_pretest_counselled'), pg_temp.cv('true')), true, 'count');
select pg_temp.as_person('5c and reads it back', 'hiv/non_reactive', 7,
  $s$select concat_ws('/', test, result) from outreach.registration_sensitive_tests$s$);
select pg_temp.as_owner('5d the owner switches hepatitis B off at the group', 'rows 1',
  $s$insert into outreach.sensitive_test_settings (facility_id, disabled_tests, reason)
       values ('5e000000-0000-4000-8000-000000000022', '{hbsag}', 'Synthetic: kits failed quality control')$s$,
  true, 'count');
select pg_temp.as_person('5e so no hepatitis B result at the group', '55000: OUTREACH_SENSITIVE_TEST_OFF',
  7, pg_temp.ins(4, 7, 'hbsag', 'non_reactive', pg_temp.cc(), pg_temp.cv()), false, 'statement');
select pg_temp.as_person('5f the volunteer reads the group''s results', 'hiv/non_reactive', 8,
  $s$select concat_ws('/', test, result) from outreach.registration_sensitive_tests$s$);
select pg_temp.as_person('5g and records one, naming who tested and counselled, trained', 'rows 1',
  8, pg_temp.ins(4, 8, 'syphilis', 'non_reactive', pg_temp.cc(), pg_temp.cv()), false, 'count');
select pg_temp.as_person('5g2 and one without the trained tick', 'ok',
  8, replace(pg_temp.ins(4, 8, 'syphilis', 'non_reactive', pg_temp.cc(), pg_temp.cv()), 'true, 1, 1,', 'false, 1, 1,'),
  false, 'statement');
select pg_temp.as_person('5g3 nor reads a hospital''s results', 'none', 8,
  $s$select registration_case_id from outreach.registration_sensitive_tests
       where registration_case_id <> '5e080000-0000-4000-8000-000000000004'$s$);
select pg_temp.as_person('5h the hospital''s clinician reads none of the group''s', 'none', 1,
  $s$select test from outreach.registration_sensitive_tests
       where registration_case_id = '5e080000-0000-4000-8000-000000000004'$s$);
select pg_temp.as_owner('5i a suspended group records nothing', '55000: OUTREACH_ORGANISER_SUSPENDED',
  format($d$do $x$ begin
    update identity.outreach_organisations set status = 'suspended', suspended_at = clock_timestamp(),
      suspended_by_account_id = '5e010000-0000-4000-8000-000000000009', suspension_reason = 'Synthetic suspension for the suite'
     where facility_id = '5e000000-0000-4000-8000-000000000022';
    perform set_config('app.actor_subject', 'synthetic:st-organiser', true),
            set_config('app.facility_id', '5e000000-0000-4000-8000-000000000022', true),
            set_config('app.membership_id', '5e030000-0000-4000-8000-000000000007', true),
            set_config('app.purpose_of_use', 'direct-care', true);
    set local role hid_outreach_api_runtime;
    %s;
  end $x$$d$, pg_temp.upd(4, 7, 'hiv', 'result = ''not_done''')), false, 'statement');

-- 6. Every test switched off at H: a stored result stays, may be withdrawn (not done), but not changed.
select pg_temp.as_owner('6a every test off at H', 'rows 1',
  $s$insert into outreach.sensitive_test_settings (facility_id, disabled_tests, reason)
       values ('5e000000-0000-4000-8000-000000000002', '{hiv,hbsag,anti_hcv,anti_hav_igm,syphilis,pregnancy,genotype}',
               'Synthetic: emergency stop')$s$, true, 'count');
select pg_temp.as_person('6a2 the runtime reads nothing on at H', '{}',
  2, $s$select outreach.sensitive_tests_enabled('5e000000-0000-4000-8000-000000000002')::text$s$);
select pg_temp.as_person('6b the genotype cannot be changed', '55000: OUTREACH_SENSITIVE_TEST_OFF',
  2, pg_temp.upd(1, 2, 'genotype', 'result = ''AA'''), false, 'statement');
select pg_temp.as_person('6c it can be withdrawn', 'rows 1',
  2, pg_temp.upd(1, 2, 'genotype', 'result = ''not_done'', consented = false, consent_method = null, '
     || 'consent_notice_version = null'), false, 'count');
select pg_temp.as_person('6d no new row is taken', '55000: OUTREACH_SENSITIVE_TEST_OFF',
  2, pg_temp.ins(1, 2, 'syphilis', 'not_done', 'consented', 'false'), false, 'statement');

select pg_temp.as_person('6e a stored result of a switched-off test is not changed to declined',
  '55000: OUTREACH_SENSITIVE_TEST_OFF',
  2, pg_temp.upd(1, 2, 'genotype', 'result = ''declined'''), false, 'statement');
select pg_temp.as_person('6f nor is a declined one recorded', '55000: OUTREACH_SENSITIVE_TEST_OFF',
  2, pg_temp.bare(5, 2, 'syphilis', 'declined'), false, 'statement');
select pg_temp.as_person('6g a stored declined one may be withdrawn as not done', 'rows 1',
  2, pg_temp.upd(6, 2, 'syphilis', 'result = ''not_done'''), false, 'count');

-- 7. A screening save never touches these rows.
select pg_temp.as_person('7a a screening of registration 1 is saved beside them', 'rows 1',
  1, $s$insert into outreach.registration_screenings (registration_case_id, facility_id, respiratory_rate, version,
       recorded_by_account_id, recorded_by_membership_id, updated_by_account_id, updated_by_membership_id,
       idempotency_key, request_sha256) values ('5e080000-0000-4000-8000-000000000001',
       '5e000000-0000-4000-8000-000000000002', 18, 1, '5e010000-0000-4000-8000-000000000001',
       '5e030000-0000-4000-8000-000000000001', '5e010000-0000-4000-8000-000000000001',
       '5e030000-0000-4000-8000-000000000001', 'sensitive-suite-key-0003', repeat('c', 64))$s$, true, 'count');
select pg_temp.as_owner('7b the results are as the nurse left them', 'genotype/SC/2|hiv/reactive/1|pregnancy/positive/1',
  $s$select string_agg(concat_ws('/', test, result, version), '|' order by test) from outreach.registration_sensitive_tests
       where registration_case_id = '5e080000-0000-4000-8000-000000000001'$s$);

-- 8. Redaction: support redacts the group's registration 4 (0116: an outreach group's unlinked registration); its
-- results go with it, registrations 1's and 2's stay.
select pg_temp.support('8a support redacts registration 4', 'redacted',
  $s$select identity.admin_redact_outreach_registration('5e080000-0000-4000-8000-000000000004', 'Caller asked us to delete her details')$s$);
select pg_temp.as_owner('8b its results are gone; the others stay', '1:3|2:2|4:0',
  $s$select string_agg(right(case_id::text, 1) || ':' || (select count(*) from outreach.registration_sensitive_tests sensitive
                                 where sensitive.registration_case_id = case_id), '|' order by case_id)
       from unnest(array['5e080000-0000-4000-8000-000000000001', '5e080000-0000-4000-8000-000000000002',
                         '5e080000-0000-4000-8000-000000000004']::uuid[]) case_id$s$);
select pg_temp.as_person('8c nothing can be recorded for it again', '55000: OUTREACH_REGISTRATION_REDACTED',
  7, pg_temp.ins(4, 7, 'hiv', 'not_done', 'consented', 'false'), false, 'statement');
select pg_temp.as_owner('8d the audit rows name ids and codes only', '10|0',
  $s$select count(*) || '|' || count(*) filter (where details::text ~* 'reactive|positive|negative|declined')
       from audit.events where correlation_id = '0171-outreach-sensitive-tests'$s$);

-- 9. Result.
do $$
declare failed text;
begin
  select string_agg(format('%s: expected [%s] got [%s]', name, expected, coalesce(actual, 'null')), E'\n' order by seq)
    into failed from pg_temp.st_cases where actual is distinct from expected;
  if failed is not null then
    raise exception E'Outreach sensitive tests suite failed:\n%', failed;
  end if;
  raise notice 'Outreach sensitive tests suite: % cases passed', (select count(*) from pg_temp.st_cases);
end $$;

rollback;
