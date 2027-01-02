\set ON_ERROR_STOP on
-- 0177: a second approver registers the person in a NIN registration under
-- review as a new patient, on the patients who match it now. Rollback-only.
-- Every write runs as Identity's runtime role, with the statements and the
-- context Identity uses. Fictional people, places and identifiers only; ids
-- start e2260.
--
--   1. an approver who did not start the case: the patient, their NIN, the
--      decision with its reason and the event are written;
--   2. the person who started it cannot, approver or not: the patient's row,
--      the NIN's row and the decision are each refused;
--   3. nor can a member without the permission, or an approver at another
--      facility;
--   4. the decision needs a reason, and the patient made for this case: not a
--      listed patient, nor one without this case's NIN, with another case's NIN
--      too, or not active;
--   5. what was allowed before still is (a link, a decision on a case with
--      nobody listed), and a registration without a NIN still has its own
--      command only;
--   6. Identity's read of one case under review: the person it is about and who
--      started it (nin-registration-second-approval.spec.ts checks that this is
--      the read the service sends, word for word);
--   7. the search again: a patient registered after the case was started is
--      found and listed by the approver before anything is decided; then the
--      case is linked, or decided by someone who did not start it;
--   8. the same for a case with nobody listed, which is then under review;
--   9. who lists a patient, and when: nobody without the permission or from
--      another facility, not on a decided case or one without a NIN, and the
--      case is not put back under review without a newly listed patient;
--  10. closing: an approver of the facility, also the one who started it, with
--      a reason, and the NIN can then be registered again.
--
-- Each case records its outcome; the suite fails at the end listing every case
-- whose outcome differs.
begin;

set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  ('e2260000-0000-4000-8000-000000000001', 'Second Approval Group A', 'second-approval-group-a'),
  ('e2260000-0000-4000-8000-000000000011', 'Second Approval Group B', 'second-approval-group-b');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('e2260000-0000-4000-8000-000000000002', 'e2260000-0000-4000-8000-000000000001', 'Second Approval Clinic A',
   'SECOND-A', 'Africa/Lagos', true, 'verified'),
  ('e2260000-0000-4000-8000-000000000012', 'e2260000-0000-4000-8000-000000000011', 'Second Approval Clinic B',
   'SECOND-B', 'Africa/Lagos', true, 'verified');
create temporary table second_members (n integer primary key, facility uuid, organization uuid, role_code text, name text)
  on commit drop;
insert into second_members values
  (1, 'e2260000-0000-4000-8000-000000000002', 'e2260000-0000-4000-8000-000000000001', 'receptionist', 'Ada Desk'),
  (2, 'e2260000-0000-4000-8000-000000000002', 'e2260000-0000-4000-8000-000000000001', 'receptionist', 'Bola Desk'),
  (3, 'e2260000-0000-4000-8000-000000000002', 'e2260000-0000-4000-8000-000000000001', 'admin', 'Chidi Approver'),
  (4, 'e2260000-0000-4000-8000-000000000002', 'e2260000-0000-4000-8000-000000000001', 'admin', 'Dayo Approver'),
  (5, 'e2260000-0000-4000-8000-000000000012', 'e2260000-0000-4000-8000-000000000011', 'admin', 'Efe Approver');
insert into auth.accounts (id, subject, email, display_name, status)
select ('e2260100-0000-4000-8000-00000000000' || n)::uuid, 'synthetic:second-member-' || n,
  'second-member-' || n || '@example.invalid', name, 'active' from second_members;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select ('e2260200-0000-4000-8000-00000000000' || n)::uuid, ('e2260100-0000-4000-8000-00000000000' || n)::uuid,
  name, 'second-member-' || n || '@example.invalid', 'verified', role_code from second_members;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select ('e2260300-0000-4000-8000-00000000000' || n)::uuid, ('e2260200-0000-4000-8000-00000000000' || n)::uuid,
  ('e2260100-0000-4000-8000-00000000000' || n)::uuid, organization, facility, role_code, role_code, true, true
from second_members;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), ('e2260100-0000-4000-8000-00000000000' || n)::uuid, role_code, 'facility',
  ('e2260300-0000-4000-8000-00000000000' || n)::uuid, facility, 'Synthetic second approval suite role'
from second_members;
-- Two patients the cases list, one of them registered with a NIN.
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system) values
  ('e2260400-0000-4000-8000-000000000001', 'HID-SCND2A3', 'Listed', 'First', 'Listed First', '1980-01-02', 'female', 'active', 'hid-nin-registration'),
  ('e2260400-0000-4000-8000-000000000002', 'HID-SCND4B5', 'Listed', 'Second', 'Listed Second', '1980-01-02', 'female', 'active', 'hid');
-- Cases, all at clinic A: 1-7 and 9 under review with both patients listed;
-- 8 with nobody listed; 11 to 13 under review too, 11 and 12 with the same
-- details. Approver 3 started 2 and desk 1 the others.
create temporary table second_cases (n integer primary key, member integer, status text, last_name text) on commit drop;
insert into second_cases (n, member, status) values (1, 1, 'review_required'), (2, 3, 'review_required'), (3, 1, 'review_required'),
  (4, 1, 'review_required'), (5, 1, 'review_required'), (6, 1, 'review_required'), (7, 1, 'review_required'),
  (8, 1, 'pending_new_identity_approval'), (9, 1, 'review_required'),
  (11, 1, 'review_required'), (12, 1, 'review_required'), (13, 1, 'review_required');
update second_cases set last_name = case when n in (11, 12) then 'Person Same' else 'Person ' || n end;
insert into identity.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, status,
  first_name, last_name, full_name, dob, gender, nin_ciphertext, nin_lookup_hmac, nin_last4, nin_key_version,
  verification_provider, verification_reference, verified_at, idempotency_key, request_sha256)
select ('e2260500-0000-4000-8000-' || lpad(c.n::text, 12, '0'))::uuid, 'e2260000-0000-4000-8000-000000000002',
  ('e2260100-0000-4000-8000-00000000000' || c.member)::uuid, ('e2260300-0000-4000-8000-00000000000' || c.member)::uuid,
  c.status, 'New', c.last_name, 'New ' || c.last_name, '1980-01-02', 'female', decode(repeat('ab', 32), 'hex'),
  repeat(to_hex(c.n), 64), lpad(c.n::text, 4, '0'), 'k1', 'deterministic-test', 'second-ref-' || c.n, clock_timestamp(),
  'second-suite-key-' || lpad(c.n::text, 4, '0'), repeat('e', 64)
from second_cases c;
insert into identity.registration_case_candidates (case_id, patient_id, match_score, match_reasons, created_at)
select ('e2260500-0000-4000-8000-' || lpad(c.n::text, 12, '0'))::uuid, ('e2260400-0000-4000-8000-00000000000' || p)::uuid, 75,
  '["date_of_birth"]', transaction_timestamp() - interval '1 hour'
from second_cases c cross join generate_series(1, 2) p where c.status = 'review_required';
-- Case 10: a registration without a NIN under review, started by desk 1.
insert into identity.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, status,
  first_name, last_name, full_name, dob, gender, identity_evidence, no_nin_reason, idempotency_key, request_sha256) values
  ('e2260500-0000-4000-8000-000000000010', 'e2260000-0000-4000-8000-000000000002', 'e2260100-0000-4000-8000-000000000001',
   'e2260300-0000-4000-8000-000000000001', 'review_required', 'New', 'Person 10', 'New Person 10', '1980-01-02', 'female',
   'none', 'no_nin', 'second-suite-key-0010', repeat('e', 64));
-- 7 and 8: two people at the desk, 'Ngozi Since' (case 21) and 'Bukola Alone'
-- (case 23), and a patient already registered who may be the first, listed for
-- her case an hour ago. Nobody is listed for the second.
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system, created_at) values
  ('e2260400-0000-4000-8000-000000000003', 'HID-SCND6C7', 'Ngozika', 'Since', 'Ngozika Since', '1986-07-08', 'female', 'active', 'hid',
   clock_timestamp() - interval '1 year'),
  -- 9: a patient who is not active.
  ('e2260400-0000-4000-8000-000000000004', 'HID-SCND7D8', 'Ngozi', 'Before', 'Ngozi Before', '1986-07-08', 'female', 'inactive', 'hid',
   clock_timestamp() - interval '1 year');
insert into identity.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, status,
  first_name, last_name, full_name, dob, gender, nin_ciphertext, nin_lookup_hmac, nin_last4, nin_key_version,
  verification_provider, verification_reference, verified_at, idempotency_key, request_sha256)
select ('e2260500-0000-4000-8000-0000000000' || c.n)::uuid, 'e2260000-0000-4000-8000-000000000002',
  ('e2260100-0000-4000-8000-00000000000' || c.member)::uuid, ('e2260300-0000-4000-8000-00000000000' || c.member)::uuid,
  c.status, c.first_name, c.last_name, c.first_name || ' ' || c.last_name, c.dob, 'female', decode(repeat('ab', 32), 'hex'),
  repeat(c.n::text, 32), '00' || c.n, 'k1', 'deterministic-test', 'second-ref-' || c.n, clock_timestamp(),
  'second-suite-key-00' || c.n, repeat('e', 64)
from (values (21, 1, 'review_required', 'Ngozi', 'Since', date '1986-07-08'),
             (23, 3, 'pending_new_identity_approval', 'Bukola', 'Alone', date '1979-11-12'),
             (24, 1, 'review_required', 'Ngozi', 'Later', date '1986-07-08'),
             -- 10: started by approver 3.
             (25, 3, 'pending_new_identity_approval', 'Kemi', 'Closed', date '1992-05-06')) c(n, member, status, first_name, last_name, dob);
insert into identity.registration_case_candidates (case_id, patient_id, match_score, match_reasons, created_at) values
  ('e2260500-0000-4000-8000-000000000021', 'e2260400-0000-4000-8000-000000000003', 95, '["date_of_birth", "first_name", "last_name"]',
   transaction_timestamp() - interval '1 hour'),
  ('e2260500-0000-4000-8000-000000000024', 'e2260400-0000-4000-8000-000000000003', 95, '["date_of_birth"]',
   transaction_timestamp() + interval '1 day');
set local session_replication_role = origin;

create temporary table second_outcomes (seq serial, name text primary key, expected text not null, actual text)
  on commit drop;
grant select, insert on pg_temp.second_outcomes to hid_identity_api_runtime;
grant select on pg_temp.second_members, pg_temp.second_cases to hid_identity_api_runtime;
grant usage on sequence pg_temp.second_outcomes_seq_seq to hid_identity_api_runtime;
create function pg_temp.check_case(case_name text, expected text, actual text) returns void language sql as $f$
  insert into pg_temp.second_outcomes (name, expected, actual) values (case_name, expected, coalesce(actual, '(null)'))
$f$;
create function pg_temp.as_member(n integer) returns void language sql as $f$
  select set_config('app.actor_subject', 'synthetic:second-member-' || n, true),
    set_config('app.membership_id', 'e2260300-0000-4000-8000-00000000000' || n, true),
    set_config('app.facility_id', (select facility::text from pg_temp.second_members where second_members.n = as_member.n), true),
    set_config('app.correlation_id', 'second-suite-' || n, true),
    set_config('app.purpose_of_use', 'healthcare-operations', true);
$f$;

-- One of Identity's statements, as approveNew sends them: the outcome, or the refusal's code and message.
create function pg_temp.add_patient(member integer, case_n integer, patient uuid, patient_status text default 'active')
returns text language plpgsql as $f$
declare
  surname constant text := coalesce((select c.last_name from pg_temp.second_cases c where c.n = case_n), 'Person ' || case_n);
begin
  perform pg_temp.as_member(member);
  insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system)
  values (patient, 'HID-SCNDN' || substr('23456789ABCDEFGH', case_n, 1) || 'M' || member + 1, 'New', surname, 'New ' || surname,
    '1980-01-02', 'female', patient_status, 'hid-nin-registration');
  return 'added';
exception when others then return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.add_patient_named(member integer, case_n integer, patient uuid, first text, last text, born date) returns text
language plpgsql as $f$
begin
  perform pg_temp.as_member(member);
  insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system)
  values (patient, 'HID-SCNDX' || case_n || 'M' || member + 1, first, last, first || ' ' || last, born, 'female', 'active', 'hid-nin-registration');
  return 'added';
exception when others then return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.add_nin(member integer, case_n integer, patient uuid, nin_case integer default null) returns text
language plpgsql as $f$
begin
  perform pg_temp.as_member(member);
  insert into identity.patient_identifiers (id, patient_id, identifier_type, value_ciphertext, lookup_hmac,
    encryption_key_version, display_hint, verified, verified_at, verification_provider, verification_reference,
    registration_case_id)
  values (gen_random_uuid(), patient, 'nin', decode(repeat('ab', 32), 'hex'), rpad('', 64, case when coalesce(nin_case, case_n) < 16 then to_hex(coalesce(nin_case, case_n)) else coalesce(nin_case, case_n)::text end),
    'k1', '****' || lpad(case_n::text, 4, '0'), true, clock_timestamp(), 'deterministic-test', 'second-ref-' || case_n,
    ('e2260500-0000-4000-8000-' || lpad(case_n::text, 12, '0'))::uuid);
  return 'added';
exception when others then return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.decide(member integer, case_n integer, patient uuid, target text, given_reason text,
  reviewer integer default null) returns text
language plpgsql as $f$
declare changed integer;
begin
  perform pg_temp.as_member(member);
  update identity.registration_cases set status = target, resolved_patient_id = patient,
      reviewed_by_account_id = ('e2260100-0000-4000-8000-00000000000' || coalesce(reviewer, member))::uuid,
      reviewed_by_membership_id = ('e2260300-0000-4000-8000-00000000000' || coalesce(reviewer, member))::uuid,
      review_reason = given_reason, review_idempotency_key = 'second-review-key-' || case_n || '-' || member,
      review_request_sha256 = repeat('d', 64), row_version = row_version + 1, updated_at = clock_timestamp()
    where id = ('e2260500-0000-4000-8000-' || lpad(case_n::text, 12, '0'))::uuid;
  get diagnostics changed = row_count;
  return 'decided ' || changed;
exception when check_violation then return sqlstate || ' check';
  when others then return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.new_patient(n integer) returns uuid language sql as $f$
  select ('e2260600-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$f$;

set local role hid_identity_api_runtime;

-- 1. The second approver.
select pg_temp.check_case('1 the patient', 'added', pg_temp.add_patient(3, 1, pg_temp.new_patient(1)));
select pg_temp.check_case('1 the NIN', 'added', pg_temp.add_nin(3, 1, pg_temp.new_patient(1)));
select pg_temp.check_case('1 the decision', 'decided 1',
  pg_temp.decide(3, 1, pg_temp.new_patient(1), 'approved_new_identity', 'Seen with their card: another person'));
select pg_temp.as_member(3);
insert into identity.registration_case_events (case_id, event_type, actor_account_id, actor_membership_id, facility_id,
  patient_id, reason, details) values ('e2260500-0000-4000-8000-000000000001', 'approved_new_identity',
  'e2260100-0000-4000-8000-000000000003', 'e2260300-0000-4000-8000-000000000003', 'e2260000-0000-4000-8000-000000000002',
  pg_temp.new_patient(1), 'Seen with their card: another person', '{"afterReview": true, "candidateCount": 2}');
select pg_temp.check_case('1 as stored', 'approved_new_identity/2/3/Seen with their card: another person/hid-nin-registration/2',
  (select format('%s/%s/%s/%s/%s/%s', registration.status, registration.row_version,
      right(registration.reviewed_by_account_id::text, 1), registration.review_reason, patient.source_system,
      (select count(*) from identity.registration_case_candidates candidate where candidate.case_id = registration.id))
     from identity.registration_cases registration
     join identity.patients patient on patient.id = registration.resolved_patient_id
     join identity.patient_identifiers identifier on identifier.patient_id = patient.id
      and identifier.registration_case_id = registration.id and identifier.verified
    where registration.id = 'e2260500-0000-4000-8000-000000000001'));
select pg_temp.check_case('1 decided once', '42501 Registration review transition is invalid',
  pg_temp.decide(4, 1, pg_temp.new_patient(1), 'approved_new_identity', 'A second decision on the case'));

-- 2. The person who started it: approver 3 started case 2.
select pg_temp.check_case('2 the patient', '42501 new row violates row-level security policy for table "patients"',
  pg_temp.add_patient(3, 2, pg_temp.new_patient(2)));
select pg_temp.check_case('2 the patient, by another approver', 'added', pg_temp.add_patient(4, 2, pg_temp.new_patient(2)));
select pg_temp.check_case('2 the NIN', '42501 new row violates row-level security policy for table "patient_identifiers"',
  pg_temp.add_nin(3, 2, pg_temp.new_patient(2)));
select pg_temp.check_case('2 the NIN, by another approver', 'added', pg_temp.add_nin(4, 2, pg_temp.new_patient(2)));
select pg_temp.check_case('2 the decision', '42501 Registration review transition is invalid',
  pg_temp.decide(3, 2, pg_temp.new_patient(2), 'approved_new_identity', 'I started this registration'));
select pg_temp.check_case('2 the decision, by another approver', 'decided 1',
  pg_temp.decide(4, 2, pg_temp.new_patient(2), 'approved_new_identity', 'Seen with their card: another person'));

-- 3. Without the permission; at another facility.
select pg_temp.check_case('3 another desk member: the patient',
  '42501 new row violates row-level security policy for table "patients"', pg_temp.add_patient(2, 3, pg_temp.new_patient(3)));
select pg_temp.check_case('3 an approver elsewhere: the patient',
  '42501 new row violates row-level security policy for table "patients"', pg_temp.add_patient(5, 3, pg_temp.new_patient(3)));
select pg_temp.check_case('3 the patient and NIN are ready', 'added added',
  pg_temp.add_patient(3, 3, pg_temp.new_patient(3)) || ' ' || pg_temp.add_nin(3, 3, pg_temp.new_patient(3)));
select pg_temp.check_case('3 another desk member: the decision', 'decided 0',
  pg_temp.decide(2, 3, pg_temp.new_patient(3), 'approved_new_identity', 'Not an approver at this clinic'));
select pg_temp.check_case('3 an approver elsewhere: the decision', 'decided 0',
  pg_temp.decide(5, 3, pg_temp.new_patient(3), 'approved_new_identity', 'An approver at another clinic'));

-- 4. A reason, and this case's own patient.
select pg_temp.check_case('4 no reason', '23514 check',
  pg_temp.decide(3, 3, pg_temp.new_patient(3), 'approved_new_identity', null));
select pg_temp.check_case('4 a short reason', '23514 check',
  pg_temp.decide(3, 3, pg_temp.new_patient(3), 'approved_new_identity', '  short  '));
select pg_temp.check_case('4 another case''s patient', '42501 Registration review transition is invalid',
  pg_temp.decide(3, 4, pg_temp.new_patient(3), 'approved_new_identity', 'The patient of another case'));
select pg_temp.check_case('4 no NIN on the patient', 'added 42501 Registration review transition is invalid',
  pg_temp.add_patient(3, 4, pg_temp.new_patient(4)) || ' '
    || pg_temp.decide(3, 4, pg_temp.new_patient(4), 'approved_new_identity', 'The NIN was not added yet'));
select pg_temp.check_case('4 another NIN on the patient',
  '42501 new row violates row-level security policy for table "patient_identifiers"',
  pg_temp.add_nin(3, 4, pg_temp.new_patient(4), 5));
select pg_temp.check_case('4 a listed patient, as new', 'added 42501 Registration review transition is invalid',
  pg_temp.add_nin(3, 5, 'e2260400-0000-4000-8000-000000000001') || ' '
    || pg_temp.decide(3, 5, 'e2260400-0000-4000-8000-000000000001', 'approved_new_identity', 'A listed patient is not new'));
select pg_temp.check_case('4 one patient with the NINs of two cases', 'added added added',
  pg_temp.add_patient(3, 11, pg_temp.new_patient(11)) || ' ' || pg_temp.add_nin(3, 11, pg_temp.new_patient(11)) || ' '
    || pg_temp.add_nin(3, 12, pg_temp.new_patient(11)));
select pg_temp.check_case('4 decides neither case', '42501 Registration review transition is invalid 42501 Registration review transition is invalid',
  pg_temp.decide(3, 12, pg_temp.new_patient(11), 'approved_new_identity', 'The patient made for case 11') || ' '
    || pg_temp.decide(3, 11, pg_temp.new_patient(11), 'approved_new_identity', 'Who holds the NIN of case 12'));
select pg_temp.check_case('4 a patient who is not active', 'added added 42501 Registration review transition is invalid',
  pg_temp.add_patient(3, 13, pg_temp.new_patient(13), 'inactive') || ' ' || pg_temp.add_nin(3, 13, pg_temp.new_patient(13)) || ' '
    || pg_temp.decide(3, 13, pg_temp.new_patient(13), 'approved_new_identity', 'A record that is not active'));

-- 5. As before.
select pg_temp.check_case('5 a link to a listed patient', 'added decided 1',
  pg_temp.add_nin(3, 6, 'e2260400-0000-4000-8000-000000000002') || ' '
    || pg_temp.decide(3, 6, 'e2260400-0000-4000-8000-000000000002', 'linked_existing', 'The same person as the one listed'));
select pg_temp.check_case('5 a rejection', 'decided 1', pg_temp.decide(3, 7, null, 'rejected', 'Entered by mistake at the desk'));
select pg_temp.check_case('5 a case with nobody listed', 'added added decided 1',
  pg_temp.add_patient(3, 8, pg_temp.new_patient(8)) || ' ' || pg_temp.add_nin(3, 8, pg_temp.new_patient(8)) || ' '
    || pg_temp.decide(3, 8, pg_temp.new_patient(8), 'approved_new_identity', 'Nobody else has these details'));
select pg_temp.check_case('5 without a NIN: the patient',
  '42501 new row violates row-level security policy for table "patients"', pg_temp.add_patient(3, 10, pg_temp.new_patient(10)));
select pg_temp.check_case('5 without a NIN: the decision', '42501 A registration without a NIN is written only by its commands',
  pg_temp.decide(3, 10, pg_temp.new_patient(9), 'approved_new_identity', 'Decided by its own command only'));

-- 6. The read of one case.
prepare case_person as select
    registration.full_name,
    registration.dob::text as dob,
    registration.gender,
    registration.created_by_membership_id::text as created_by_membership_id,
    case when starter_account.status = 'deleted' then null
      when nullif(btrim(starter.full_name), '') is null then nullif(btrim(starter_account.display_name), '')
      when nullif(btrim(starter_account.display_name), '') is null
        or normalize(btrim(starter_account.display_name), nfc) = normalize(btrim(starter.full_name), nfc)
        then btrim(starter.full_name)
      else btrim(starter_account.display_name) || ' (registered as ' || btrim(starter.full_name) || ')'
      end as created_by_name
  from identity.registration_cases registration
  left join identity.staff_facility_memberships starter_membership
    on starter_membership.id = registration.created_by_membership_id
   and starter_membership.facility_id = registration.facility_id
  left join identity.staff starter
    on starter.id = starter_membership.staff_id
   and starter.account_id = starter_membership.account_id
  left join auth.accounts starter_account on starter_account.id = starter.account_id
  where registration.id = $1 and registration.facility_id = platform.current_facility_id();
select pg_temp.as_member(3);
execute case_person('e2260500-0000-4000-8000-000000000009') \gset nin_
execute case_person('e2260500-0000-4000-8000-000000000010') \gset none_
select pg_temp.check_case('6 a NIN case, read by an approver', 'New Person 9/1980-01-02/female/1/Ada Desk',
  concat_ws('/', :'nin_full_name', :'nin_dob', :'nin_gender', right(:'nin_created_by_membership_id', 1), :'nin_created_by_name'));
select pg_temp.check_case('6 a case without a NIN', 'New Person 10/1980-01-02/female/1/Ada Desk',
  concat_ws('/', :'none_full_name', :'none_dob', :'none_gender', right(:'none_created_by_membership_id', 1), :'none_created_by_name'));

-- 7. The search again, as Identity sends it (word for word, checked by the same spec).
prepare people_now as select match.patient_id::text as "patientId", match.score, match.reasons,
              exists (select 1 from identity.registration_case_candidates candidate
                       where candidate.case_id = $4 and candidate.patient_id = match.patient_id) as listed
         from identity.registration_candidates($1, $2, $3::date) match
        where match.score >= 76
        order by match.score desc, match.patient_id;
create function pg_temp.people(member integer, case_n integer, born date) returns text language plpgsql as $f$
declare found_people text;
begin
  perform pg_temp.as_member(member);
  perform set_config('app.purpose_of_use', '', true);
  execute (select format('create temporary table people_found on commit drop as execute people_now(%L, %L, %L, %L)',
      registration.first_name, registration.last_name, born, registration.id)
    from identity.registration_cases registration where registration.id = ('e2260500-0000-4000-8000-' || lpad(case_n::text, 12, '0'))::uuid);
  select string_agg(patient.full_name || case when listed then ' (listed)' else ' (not listed)' end, ', ' order by patient.full_name desc)
    into found_people from people_found join identity.patients patient on patient.id = "patientId"::uuid;
  drop table people_found;
  return coalesce(found_people, 'nobody');
end
$f$;
--    Who was saved since a search began, as Identity asks it behind the locks (word for word too).
prepare saved_since as select patient.first_name, patient.last_name
         from identity.patients patient
        where patient.status = 'active'
          and patient.dob between make_date(extract(year from $1::date)::integer - 1, 1, 1)
                              and make_date(extract(year from $1::date)::integer + 1, 12, 31)
          and patient.xmin = any (array(select xid(number::text::xid8)
                from generate_series($2::bigint, pg_snapshot_xmax(pg_current_snapshot())::text::bigint) number));
create function pg_temp.saved_since(member integer, born date, before text) returns text language plpgsql as $f$
declare saved_people text;
begin
  perform pg_temp.as_member(member);
  perform set_config('app.purpose_of_use', '', true);
  execute format('create temporary table saved_found on commit drop as execute saved_since(%L, %L)', born, before);
  select string_agg(first_name || ' ' || last_name, ', ' order by first_name desc) into saved_people
    from saved_found where last_name in ('Since', 'Alone');
  drop table saved_found;
  return coalesce(saved_people, 'nobody');
end
$f$;
create function pg_temp.list_match(member integer, case_n integer, patient uuid) returns text language plpgsql as $f$
begin
  perform pg_temp.as_member(member);
  insert into identity.registration_case_candidates (case_id, patient_id, match_score, match_reasons)
  values (('e2260500-0000-4000-8000-' || lpad(case_n::text, 12, '0'))::uuid, patient, 100, '["date_of_birth", "first_name", "last_name"]');
  return 'listed';
exception when others then return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.back_to_review(member integer, case_n integer, started_later interval default '0') returns text language plpgsql as $f$
declare changed integer;
begin
  perform pg_temp.as_member(member);
  update identity.registration_cases
    set status = 'review_required', row_version = row_version + 1, updated_at = clock_timestamp(), created_at = created_at + started_later
    where id = ('e2260500-0000-4000-8000-' || lpad(case_n::text, 12, '0'))::uuid;
  get diagnostics changed = row_count;
  return 'moved ' || changed;
exception when others then return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.as_kept(case_n integer) returns text language sql as $f$
  select format('%s/%s/%s', status, row_version, (select count(*) from identity.registration_case_candidates candidate
    where candidate.case_id = registration.id)) from identity.registration_cases registration
   where id = ('e2260500-0000-4000-8000-' || lpad(case_n::text, 12, '0'))::uuid
$f$;
--    One patient is listed, and nobody else matches.
select pg_temp.check_case('7 one patient listed', 'Ngozika Since (listed)', pg_temp.people(3, 21, '1986-07-08'));
--    Another registration is approved (0130, 0145): one more patient who matches.
select pg_temp.as_member(2);
select case_status, subject_patient_id is null as undecided from identity.register_patient_without_nin(
  'e2260500-0000-4000-8000-000000000031', 'Ngozi', 'Since', '1986-07-08', 'female', 'not_carried', repeat('7', 64),
  decode(repeat('ab', 40), 'hex'), decode(repeat('ab', 40), 'hex'), 'k1', null, 'second-suite-key-0031', repeat('a', 64), 'HID-SCND8D9') \gset
select pg_temp.check_case('7 sent for review', 'review_required/t', :'case_status' || '/' || :'undecided');
select pg_temp.as_member(3);
select case_status, subject_patient_id::text as since_id from identity.review_patient_without_nin(
  'e2260500-0000-4000-8000-000000000031', 1, 'create_new', null, 'Seen with their card: another person',
  'second-review-key-31-3', repeat('d', 64), 'HID-SCND8D9') \gset
select pg_temp.check_case('7 approved as a new patient', 'approved_new_identity', :'case_status');
--    The search finds that patient too, and says who is listed.
select pg_temp.check_case('7 the case as kept', 'review_required/1/1', pg_temp.as_kept(21));
select pg_temp.check_case('7 the search now', 'Ngozika Since (listed), Ngozi Since (not listed)', pg_temp.people(3, 21, '1986-07-08'));
--    All of this is one transaction: it saved both, also for a date a day or a year away, and a later one saved nobody.
select pg_snapshot_xmin(pg_current_snapshot())::text as this_one, pg_snapshot_xmax(pg_current_snapshot())::text as a_later_one \gset
select pg_temp.check_case('7 saved since', 'Ngozika Since, Ngozi Since', pg_temp.saved_since(3, '1986-07-08', :'this_one'));
select pg_temp.check_case('7 saved since, a year away', 'Ngozika Since, Ngozi Since', pg_temp.saved_since(3, '1985-07-08', :'this_one'));
select pg_temp.check_case('7 saved since, two years away', 'nobody', pg_temp.saved_since(3, '1984-07-08', :'this_one'));
select pg_temp.check_case('7 saved later', 'nobody', pg_temp.saved_since(3, '1986-07-08', :'a_later_one'));
--    They are listed before the case is decided (Identity's refusal until then is in the spec and the runtime check).
select pg_temp.check_case('7 the case is not moved without a newly listed patient', '42501 Registration review transition is invalid',
  pg_temp.back_to_review(3, 21));
select pg_temp.check_case('7 the approver lists them', 'listed', pg_temp.list_match(3, 21, :'since_id'));
select pg_temp.check_case('7 and the version moves', 'moved 1 review_required/2/2', pg_temp.back_to_review(3, 21) || ' ' || pg_temp.as_kept(21));
select pg_temp.check_case('7 nobody is left out', 'Ngozika Since (listed), Ngozi Since (listed)', pg_temp.people(4, 21, '1986-07-08'));
select pg_temp.check_case('7 the case can be linked to them', 'added decided 1',
  pg_temp.add_nin(3, 21, :'since_id', 21) || ' ' || pg_temp.decide(3, 21, :'since_id', 'linked_existing', 'The same person as the one listed'));

-- 8. The same for a case approver 3 started, with nobody listed.
select pg_temp.as_member(1);
select case_status, subject_patient_id::text as alone_id from identity.register_patient_without_nin(
  'e2260500-0000-4000-8000-000000000032', 'Bukola', 'Alone', '1979-11-12', 'female', 'not_carried', repeat('8', 64),
  decode(repeat('ab', 40), 'hex'), decode(repeat('ab', 40), 'hex'), 'k1', null, 'second-suite-key-0032', repeat('a', 64), 'HID-SCNDAE2') \gset
select pg_temp.check_case('8 registered at the desk', 'approved_new_identity', :'case_status');
select pg_temp.check_case('8 the search now', 'Bukola Alone (not listed)', pg_temp.people(3, 23, '1979-11-12'));
select pg_temp.check_case('8 not under review without a listed patient', '42501 Registration review transition is invalid',
  pg_temp.back_to_review(3, 23));
select pg_temp.check_case('8 who started it lists them', 'listed', pg_temp.list_match(3, 23, :'alone_id'));
select pg_temp.check_case('8 no longer a case with nobody listed',
  '42501 new row violates row-level security policy for table "patients"',
  pg_temp.add_patient_named(4, 23, pg_temp.new_patient(23), 'Bukola', 'Alone', '1979-11-12'));
select pg_temp.check_case('8 under review', 'moved 1 review_required/2/1', pg_temp.back_to_review(3, 23) || ' ' || pg_temp.as_kept(23));
select pg_temp.check_case('8 not a new patient by who started it', '42501 new row violates row-level security policy for table "patients"',
  pg_temp.add_patient_named(3, 23, pg_temp.new_patient(23), 'Bukola', 'Alone', '1979-11-12'));
select pg_temp.check_case('8 a new patient by another approver', 'added added decided 1',
  pg_temp.add_patient_named(4, 23, pg_temp.new_patient(23), 'Bukola', 'Alone', '1979-11-12') || ' '
    || pg_temp.add_nin(4, 23, pg_temp.new_patient(23), 23) || ' '
    || pg_temp.decide(4, 23, pg_temp.new_patient(23), 'approved_new_identity', 'Seen with their card: another person'));

-- 9. Who lists a patient, and when.
select pg_temp.check_case('9 another desk member', '42501 new row violates row-level security policy for table "registration_case_candidates"',
  pg_temp.list_match(2, 9, :'since_id'));
select pg_temp.check_case('9 an approver elsewhere', '42501 new row violates row-level security policy for table "registration_case_candidates"',
  pg_temp.list_match(5, 9, :'since_id'));
select pg_temp.check_case('9 a decided case', '42501 new row violates row-level security policy for table "registration_case_candidates"',
  pg_temp.list_match(4, 1, :'since_id'));
select pg_temp.check_case('9 a case without a NIN', '42501 new row violates row-level security policy for table "registration_case_candidates"',
  pg_temp.list_match(4, 10, :'since_id'));
select pg_temp.check_case('9 a patient who is not active', '42501 new row violates row-level security policy for table "registration_case_candidates"',
  pg_temp.list_match(4, 9, 'e2260400-0000-4000-8000-000000000004'));
select pg_temp.check_case('9 the case is not moved by a patient listed for a later time', '42501 Registration review transition is invalid',
  pg_temp.back_to_review(4, 24));
select pg_temp.check_case('9 twice', 'listed 23505', pg_temp.list_match(4, 9, :'since_id') || ' ' || left(pg_temp.list_match(3, 9, :'since_id'), 5));
select pg_temp.check_case('9 when the case was started does not change', '42501 Registration review transition is invalid',
  pg_temp.back_to_review(4, 9, interval '1 day'));
select pg_temp.check_case('9 a desk member does not move the case', 'moved 0', pg_temp.back_to_review(1, 9));
select pg_temp.check_case('9 nor an approver elsewhere', 'moved 0', pg_temp.back_to_review(5, 9));
select pg_temp.check_case('9 a decided case stays decided', '42501 Registration review transition is invalid', pg_temp.back_to_review(4, 1));
select pg_temp.check_case('9 also one with a patient listed just before', '42501 Registration review transition is invalid', pg_temp.back_to_review(4, 21));
select pg_temp.check_case('9 whoever decides is named', '42501 Registration review transition is invalid',
  pg_temp.decide(4, 9, null, 'rejected', 'Decided in the name of another', 3));
select pg_temp.check_case('9 no reviewer is named', '23514 check', pg_temp.decide(4, 9, null, 'review_required', 'Not a decision at all'));

-- 10. An approver closes an undecided case with a NIN, one they started too: no patient, and the NIN can be registered again.
create function pg_temp.register_nin_of(member integer, case_n integer) returns text language plpgsql as $f$
begin
  perform pg_temp.as_member(member);
  insert into identity.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, status,
    first_name, last_name, full_name, dob, gender, nin_ciphertext, nin_lookup_hmac, nin_last4, nin_key_version,
    verification_provider, verification_reference, verified_at, idempotency_key, request_sha256)
  select ('e2260500-0000-4000-8000-' || lpad((case_n + 100)::text, 12, '0'))::uuid, registration.facility_id,
    ('e2260100-0000-4000-8000-00000000000' || member)::uuid, ('e2260300-0000-4000-8000-00000000000' || member)::uuid,
    'pending_new_identity_approval', 'New', 'Person Again', 'New Person Again', '1980-01-02', 'female', registration.nin_ciphertext,
    registration.nin_lookup_hmac, registration.nin_last4, 'k1', 'deterministic-test', 'second-ref-again-' || case_n, clock_timestamp(),
    'second-suite-key-again-' || case_n, repeat('e', 64)
  from identity.registration_cases registration where registration.id = ('e2260500-0000-4000-8000-' || lpad(case_n::text, 12, '0'))::uuid;
  return 'registered';
exception when others then return sqlstate;
end
$f$;
select pg_temp.check_case('10 a NIN in an undecided case', '23505', pg_temp.register_nin_of(1, 25));
select pg_temp.check_case('10 a desk member does not close it', 'decided 0', pg_temp.decide(1, 25, null, 'cancelled', 'The patient left before a decision'));
select pg_temp.check_case('10 nor an approver elsewhere', 'decided 0', pg_temp.decide(5, 25, null, 'cancelled', 'The patient left before a decision'));
select pg_temp.check_case('10 not without a reason', '23514 check', pg_temp.decide(4, 25, null, 'cancelled', null));
select pg_temp.check_case('10 whoever closes it is named', '42501 Registration review transition is invalid',
  pg_temp.decide(4, 25, null, 'cancelled', 'Closed in the name of another', 3));
select pg_temp.check_case('10 the approver who started it', 'decided 1', pg_temp.decide(3, 25, null, 'cancelled', 'The patient left before a decision'));
select pg_temp.check_case('10 the NIN again', 'registered', pg_temp.register_nin_of(1, 25));
select pg_temp.check_case('10 another approver', 'decided 1', pg_temp.decide(4, 9, null, 'cancelled', 'The patient left before a decision'));
select pg_temp.check_case('10 a closed case stays closed', '42501 Registration review transition is invalid', pg_temp.decide(4, 9,
  'e2260400-0000-4000-8000-000000000001', 'linked_existing', 'The same person as the one listed'));
select pg_temp.check_case('10 a decided case is not closed', '42501 Registration review transition is invalid',
  pg_temp.decide(4, 1, null, 'cancelled', 'The patient left before a decision'));
reset role;

do $$
declare failures text;
begin
  select string_agg(format('%s: expected %s, got %s', name, expected, actual), E'\n' order by seq) into failures
    from pg_temp.second_outcomes where actual is distinct from expected;
  if failures is not null then raise exception E'0177 registration second approval:\n%', failures; end if;
  raise notice '0177 registration second approval: % cases passed', (select count(*) from pg_temp.second_outcomes);
end
$$;
rollback;
