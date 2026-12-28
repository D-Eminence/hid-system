\set ON_ERROR_STOP on
-- 0177: a second approver registers the person in a NIN registration under
-- review as a new patient. Rollback-only. Every write runs as Identity's
-- runtime role, with the statements and the context Identity uses. Fictional
-- people, places and identifiers only; ids start e2260.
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
--      the read the service sends, word for word).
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
insert into identity.registration_case_candidates (case_id, patient_id, match_score, match_reasons)
select ('e2260500-0000-4000-8000-' || lpad(c.n::text, 12, '0'))::uuid, ('e2260400-0000-4000-8000-00000000000' || p)::uuid, 75,
  '["date_of_birth"]'
from second_cases c cross join generate_series(1, 2) p where c.status = 'review_required';
-- Case 10: a registration without a NIN under review, started by desk 1.
insert into identity.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, status,
  first_name, last_name, full_name, dob, gender, identity_evidence, no_nin_reason, idempotency_key, request_sha256) values
  ('e2260500-0000-4000-8000-000000000010', 'e2260000-0000-4000-8000-000000000002', 'e2260100-0000-4000-8000-000000000001',
   'e2260300-0000-4000-8000-000000000001', 'review_required', 'New', 'Person 10', 'New Person 10', '1980-01-02', 'female',
   'none', 'no_nin', 'second-suite-key-0010', repeat('e', 64));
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
create function pg_temp.add_nin(member integer, case_n integer, patient uuid, nin_case integer default null) returns text
language plpgsql as $f$
begin
  perform pg_temp.as_member(member);
  insert into identity.patient_identifiers (id, patient_id, identifier_type, value_ciphertext, lookup_hmac,
    encryption_key_version, display_hint, verified, verified_at, verification_provider, verification_reference,
    registration_case_id)
  values (gen_random_uuid(), patient, 'nin', decode(repeat('ab', 32), 'hex'), repeat(to_hex(coalesce(nin_case, case_n)), 64),
    'k1', '****' || lpad(case_n::text, 4, '0'), true, clock_timestamp(), 'deterministic-test', 'second-ref-' || case_n,
    ('e2260500-0000-4000-8000-' || lpad(case_n::text, 12, '0'))::uuid);
  return 'added';
exception when others then return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.decide(member integer, case_n integer, patient uuid, target text, given_reason text) returns text
language plpgsql as $f$
declare changed integer;
begin
  perform pg_temp.as_member(member);
  update identity.registration_cases set status = target, resolved_patient_id = patient,
      reviewed_by_account_id = ('e2260100-0000-4000-8000-00000000000' || member)::uuid,
      reviewed_by_membership_id = ('e2260300-0000-4000-8000-00000000000' || member)::uuid,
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
      else coalesce(nullif(btrim(starter_account.display_name), ''),
                    nullif(btrim(starter.full_name), '')) end as created_by_name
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
