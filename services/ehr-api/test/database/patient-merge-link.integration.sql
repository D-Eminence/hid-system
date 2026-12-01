\set ON_ERROR_STOP on
-- ID-8b (0208): a merge links two records. Rollback-only, fictional values
-- only. The commands run as the Identity API's runtime role
-- (hid_identity_api_runtime) in the staff context identity-api sets; the
-- reads as the EHR, Lab and Pharmacy API runtimes in a clinician's context.
--
--   1. structure: the live-link index, the gate's attributes and its
--      reached functions, the helper (SQL, STABLE, STRICT, SECURITY DEFINER,
--      search_path, owner) and who may execute it, approve and undo for the
--      Identity runtime alone, the two owner readers for the owner alone,
--      no new function named like patient_merge but approve and undo;
--   2. inert by data: with no live link the gate answers as 0104's body over
--      a matrix of patients, members, actions and purposes, and the helper
--      answers the patient alone;
--   3. approve's refusals: a desk member (MERGE_DENIED), the member who
--      asked (MERGE_SECOND_PERSON_REQUIRED), another facility's approver
--      (MERGE_NOT_FOUND), input (MERGE_INVALID), the version
--      (VERSION_CONFLICT), a legal hold on the source (MERGE_SOURCE_HELD, and
--      a released hold does not refuse), an open account deletion of the
--      target (MERGE_TARGET_DELETION_PENDING, awaiting confirmation or
--      pending), the source still in care (MERGE_SOURCE_IN_CARE naming each
--      open item: waiting list, emergency department and appointments when
--      those tables exist, own lab work, own pharmacy work (a pending send or
--      an undispensed own claim), a live consultation draft; a closed or
--      finished item does not refuse; a forced lane table is
--      MERGE_CARE_CHECK_UNAVAILABLE), a source that is a live target
--      (MERGE_CHAIN); nothing is written by a refusal;
--   4. approve: the link (status, version, merged_at, undo_until 30 days),
--      the source's status, every active grant on the source at any facility
--      revoked (consent, own facility, break-glass; already revoked and
--      lapsed ones untouched), pending access requests expired (approved and
--      denied ones untouched), the answer's counts, the allergy keys held,
--      replay and key reuse, MERGE_ALREADY_DECIDED, the one live link per
--      source, the source no longer requestable;
--   5. the gate follows the link for read_records: the EHR tables (visits,
--      allergies, prescriptions, diagnoses, vitals, lab requests), lab's and
--      pharmacy's context, the imported-records reader; a source visit at
--      another facility stays hidden there and shows at that facility to a
--      member with the target's grant there; break-glass on the target; the
--      records-processing cover on the target; write_records is not mapped;
--      a member whose only grant is on the source reads nothing; the deny
--      directives of both records apply; identity.own_facility_basis does
--      not follow the link; requested, refused, cancelled and undone links
--      map nothing;
--   6. the helper: the target and its live sources in merged order for a
--      member who may read the target, the patient alone otherwise, null for
--      null, and the same for the Lab, Pharmacy and Identity runtimes;
--   7. 0145's unknown record merged in: not listed, identify and decide not
--      found (notFoundReason merged); listed again after its undo;
--   8. audit and the access log: approve's two rows, one close row per grant
--      and request, never a name, date of birth or Health ID; the target's
--      access log shows records_merged_in, then records_merge_undone;
--   9. undo: a desk member, the reason, the version, an expired link
--      (MERGE_UNDO_EXPIRED), a link not merged (MERGE_NOT_MERGED), any
--      approver at the facility; the source active again, its grants not
--      restored, the link gone from every read; replay, key reuse, a second
--      undo, approve's replay after undo; the source requestable again.
begin;

set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  ('e2080000-0000-4000-8000-000000000001', 'Merge Link Hospital Group', 'merge-link-hospital-group'),
  ('e2080000-0000-4000-8000-000000000002', 'Merge Link Other Group', 'merge-link-other-group');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('e2081000-0000-4000-8000-000000000001', 'e2080000-0000-4000-8000-000000000001', 'Merge Link Hospital', 'MLK-H',
   'Africa/Lagos', true, 'verified'),
  ('e2081000-0000-4000-8000-000000000002', 'e2080000-0000-4000-8000-000000000002', 'Merge Link Other', 'MLK-X',
   'Africa/Lagos', true, 'verified');
create function pg_temp.id(kind integer, n integer) returns uuid language sql immutable as $f$
  select ('e208' || to_hex(kind) || '000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid;
$f$;
-- Members: 1 desk H, 2 admin H, 3 admin H, 4 doctor H, 5 doctor H, 6 doctor H, 7 doctor X, 8 admin X, 9 lab H,
-- 10 pharmacist H.
create function pg_temp.facility_of(member integer) returns uuid language sql immutable as $f$
  select case when member in (7, 8) then 'e2081000-0000-4000-8000-000000000002'::uuid
              else 'e2081000-0000-4000-8000-000000000001'::uuid end;
$f$;
create temporary table link_members (n integer primary key, role_code text) on commit drop;
insert into link_members values (1, 'receptionist'), (2, 'admin'), (3, 'admin'), (4, 'doctor'), (5, 'doctor'),
  (6, 'doctor'), (7, 'doctor'), (8, 'admin'), (9, 'lab'), (10, 'pharmacist');
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.id(2, n), 'synthetic:merge-link:member-' || n, 'member' || n || '@merge-link.invalid',
  'Merge Link Member ' || n, 'active' from link_members;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select pg_temp.id(3, n), pg_temp.id(2, n), 'Merge Link Member ' || n, 'member' || n || '@merge-link.invalid', 'verified',
  role_code from link_members;
insert into identity.staff_facility_memberships
  (id, staff_id, account_id, organization_id, facility_id, membership_role, app_role, is_primary, active)
select pg_temp.id(4, n), pg_temp.id(3, n), pg_temp.id(2, n),
  case when n in (7, 8) then 'e2080000-0000-4000-8000-000000000002'::uuid else 'e2080000-0000-4000-8000-000000000001'::uuid end,
  pg_temp.facility_of(n), role_code, role_code, true, true from link_members;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select pg_temp.id(5, n), pg_temp.id(2, n), role_code, 'facility', pg_temp.id(4, n), pg_temp.facility_of(n),
  'Merge link suite member' from link_members;

-- Patients (fictional): 1 S1 desk record at H (the main source), 2 T the kept record (standard, with a login), 3 U an
-- unknown record at H (open), 4 S4 desk record (in care), 5 S5 desk record (held), 6 T6 standard with a login (its
-- deletion), 7 S7 desk record (a live target, then a source), 8 S8 desk record, 9 S9 desk record (requested, refused,
-- cancelled), 10 S10 desk record, 11 S11 desk record (asked to merge into a merged record).
create function pg_temp.patient(n integer) returns uuid language sql immutable as $f$ select pg_temp.id(6, n); $f$;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system) values
  (pg_temp.patient(1), 'HID-MLKA2B', 'Kunle', 'Afolabi', 'Kunle Afolabi', date '1992-04-11', 'male', 'active', 'hid-desk-registration'),
  (pg_temp.patient(2), 'HID-MLKC3D', 'Kunle', 'Afolabi-Ade', 'Kunle Afolabi-Ade', date '1985-05-05', 'male', 'active', 'hid'),
  (pg_temp.patient(3), 'HID-MLKE4F', 'Unknown', 'U-0001', 'Unknown patient U-0001', null, 'male', 'active', 'hid-unknown-patient'),
  (pg_temp.patient(4), 'HID-MLKG5H', 'Bola', 'Okafor', 'Bola Okafor', date '1980-01-02', 'female', 'active', 'hid-desk-registration'),
  (pg_temp.patient(5), 'HID-MLKJ6K', 'Chidi', 'Nnaji', 'Chidi Nnaji', date '1975-03-04', 'male', 'active', 'hid-desk-registration'),
  (pg_temp.patient(6), 'HID-MLKL7M', 'Dayo', 'Ilori', 'Dayo Ilori', date '1970-07-08', 'female', 'active', 'hid'),
  (pg_temp.patient(7), 'HID-MLKN8P', 'Efe', 'Oghene', 'Efe Oghene', date '1991-09-10', 'female', 'active', 'hid-desk-registration'),
  (pg_temp.patient(8), 'HID-MLKQ9R', 'Efe', 'Ogene', 'Efe Ogene', date '1991-09-10', 'female', 'active', 'hid-desk-registration'),
  (pg_temp.patient(9), 'HID-MLKS2T', 'Funmi', 'Ade', 'Funmi Ade', date '1999-11-12', 'female', 'active', 'hid-desk-registration'),
  (pg_temp.patient(10), 'HID-MLKU3V', 'Gbenga', 'Uche', 'Gbenga Uche', date '1966-12-13', 'male', 'active', 'hid-desk-registration'),
  (pg_temp.patient(11), 'HID-MLKW4X', 'Hauwa', 'Sani', 'Hauwa Sani', date '1988-08-08', 'female', 'active', 'hid-desk-registration');
insert into auth.accounts (id, subject, email, display_name, status) values
  (pg_temp.id(2, 20), 'synthetic:merge-link:patient-2', 'patient2@merge-link.invalid', 'Merge Link Patient 2', 'active'),
  (pg_temp.id(2, 21), 'synthetic:merge-link:patient-6', 'patient6@merge-link.invalid', 'Merge Link Patient 6', 'active');
update identity.patients set account_id = pg_temp.id(2, 20) where id = pg_temp.patient(2);
update identity.patients set account_id = pg_temp.id(2, 21) where id = pg_temp.patient(6);
insert into auth.sessions (id, account_id, family_id, refresh_token_sha256, access_jti, account_token_version,
  authentication_method, issued_at, expires_at, absolute_expires_at, session_kind, patient_id)
values (pg_temp.id(7, 90), pg_temp.id(2, 20), pg_temp.id(7, 91), repeat('d', 64), pg_temp.id(7, 92), 1, 'password',
  clock_timestamp() - interval '1 minute', clock_timestamp() + interval '1 hour', clock_timestamp() + interval '1 day',
  'patient', pg_temp.patient(2));
insert into identity.unknown_patients (patient_id, facility_id, label_number, unknown_reason, status, created_by_account_id,
  created_by_membership_id, idempotency_key, request_sha256)
values (pg_temp.patient(3), 'e2081000-0000-4000-8000-000000000001', 1, 'unconscious', 'open', pg_temp.id(2, 1),
  pg_temp.id(4, 1), 'merge-link-unknown-0003', repeat('a', 64));
insert into identity.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, status,
  first_name, last_name, full_name, dob, identity_evidence, no_nin_reason, idempotency_key, request_sha256,
  resolved_patient_id, reviewed_by_account_id, reviewed_by_membership_id, review_reason, review_idempotency_key,
  review_request_sha256)
select pg_temp.id(7, n), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 1), pg_temp.id(4, 1),
  'approved_new_identity', patient.first_name, patient.last_name, patient.full_name, patient.dob, 'none', 'no_nin',
  'merge-link-case-' || lpad(n::text, 4, '0'), repeat('b', 64), patient.id, pg_temp.id(2, 1), pg_temp.id(4, 1),
  'Registered at the desk without a NIN', 'merge-link-review-' || lpad(n::text, 4, '0'), repeat('c', 64)
  from unnest(array[1, 4, 5, 7, 8, 9, 10, 11]) n join identity.patients patient on patient.id = pg_temp.patient(n);

-- Clinical rows: S1's visit here (1) and at X (2), T's own visit here (3), S4's visit here (4); on S1's visit an
-- allergy (Penicillin), a prescription (amoxicillin), a diagnosis, a reading and a lab request; T's own allergy.
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at)
values
  (pg_temp.id(9, 1), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4), pg_temp.id(4, 4),
   'ambulatory', 'in_progress', clock_timestamp() - interval '2 days'),
  (pg_temp.id(9, 2), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000002', pg_temp.id(2, 7), pg_temp.id(4, 7),
   'ambulatory', 'in_progress', clock_timestamp() - interval '1 day'),
  (pg_temp.id(9, 3), pg_temp.patient(2), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4), pg_temp.id(4, 4),
   'ambulatory', 'in_progress', clock_timestamp()),
  (pg_temp.id(9, 4), pg_temp.patient(4), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4), pg_temp.id(4, 4),
   'ambulatory', 'in_progress', clock_timestamp());
insert into ehr.recorded_allergies (id, patient_id, facility_id, created_by, created_by_membership_id, substance, severity)
values (pg_temp.id(12, 1), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4), pg_temp.id(4, 4),
        'Penicillin', 'severe'),
       (pg_temp.id(12, 2), pg_temp.patient(2), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4), pg_temp.id(4, 4),
        'Latex', 'mild');
insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  medication_display, frequency, instructions, status)
values (pg_temp.id(12, 3), pg_temp.id(9, 1), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), 'Amoxicillin 500 mg capsule', 'three times daily', 'After food', 'active');
insert into ehr.diagnoses (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id, code_system,
  code, display, clinical_status, verification_status)
values (pg_temp.id(12, 4), pg_temp.id(9, 1), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), 'icd11', 'XX01', 'Fictional finding', 'active', 'confirmed');
insert into ehr.vitals (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id, recorded_at,
  pulse_bpm, status)
values (pg_temp.id(12, 5), pg_temp.id(9, 1), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), clock_timestamp(), 88, 'recorded');
insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  test_code_system, test_code, test_display, status)
values (pg_temp.id(12, 6), pg_temp.id(9, 1), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), 'local', 'FBC', 'Fictional count', 'active'),
       (pg_temp.id(12, 7), pg_temp.id(9, 4), pg_temp.patient(4), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), 'local', 'FBC', 'Fictional count', 'active');

-- Access: member 4 (doctor H) holds T's write grant from T's approval of its access request (so 0104's
-- records-processing cover applies to T); member 7 (doctor X) T's read grant at X. On S1: member 5's consent and
-- own-facility grants, member 6's break-glass, member 7's grant at X (all four end at approve), one already revoked
-- and one lapsed (untouched); pending requests of members 6 and 7 (expire), an approved and a denied one (untouched).
insert into identity.access_requests (id, patient_id, staff_id, membership_id, facility_id, scope, reason, status,
  requested_duration_minutes, approved_by_patient_id, approved_at, denied_at, denied_reason, purpose_of_use)
values
  (pg_temp.id(11, 1), pg_temp.patient(2), pg_temp.id(3, 4), pg_temp.id(4, 4), 'e2081000-0000-4000-8000-000000000001',
   'write_records', 'Clinic review today', 'approved', 1440, pg_temp.patient(2), clock_timestamp(), null, null, 'direct-care'),
  (pg_temp.id(11, 2), pg_temp.patient(1), pg_temp.id(3, 6), pg_temp.id(4, 6), 'e2081000-0000-4000-8000-000000000001',
   'read_records', 'Review the visit', 'pending', 60, null, null, null, null, 'direct-care'),
  (pg_temp.id(11, 3), pg_temp.patient(1), pg_temp.id(3, 7), pg_temp.id(4, 7), 'e2081000-0000-4000-8000-000000000002',
   'read_records', 'Review the visit', 'pending', 60, null, null, null, null, 'direct-care'),
  (pg_temp.id(11, 4), pg_temp.patient(1), pg_temp.id(3, 5), pg_temp.id(4, 5), 'e2081000-0000-4000-8000-000000000001',
   'read_records', 'Review the visit', 'approved', 60, pg_temp.patient(1), clock_timestamp(), null, null, 'direct-care'),
  (pg_temp.id(11, 5), pg_temp.patient(1), pg_temp.id(3, 5), pg_temp.id(4, 5), 'e2081000-0000-4000-8000-000000000001',
   'read_records', 'Review the visit', 'denied', 60, null, null, clock_timestamp(), 'Not today', 'direct-care');
insert into identity.consent_grants (id, request_id, patient_id, staff_id, account_id, membership_id, facility_id, scope,
  status, granted_by_patient_id, reason, starts_at, expires_at, revoked_at, revoked_reason, break_glass, purpose_of_use,
  authorization_method)
values
  (pg_temp.id(10, 1), pg_temp.id(11, 1), pg_temp.patient(2), pg_temp.id(3, 4), pg_temp.id(2, 4), pg_temp.id(4, 4),
   'e2081000-0000-4000-8000-000000000001', 'write_records', 'active', pg_temp.patient(2), 'Clinic review today',
   clock_timestamp() - interval '1 hour', clock_timestamp() + interval '1 day', null, null, false, 'direct-care', null),
  (pg_temp.id(10, 6), null, pg_temp.patient(2), pg_temp.id(3, 7), pg_temp.id(2, 7), pg_temp.id(4, 7),
   'e2081000-0000-4000-8000-000000000002', 'read_records', 'active', null, 'Shared care',
   clock_timestamp() - interval '1 hour', clock_timestamp() + interval '1 day', null, null, false, 'direct-care', null),
  (pg_temp.id(10, 2), null, pg_temp.patient(1), pg_temp.id(3, 5), pg_temp.id(2, 5), pg_temp.id(4, 5),
   'e2081000-0000-4000-8000-000000000001', 'read_records', 'active', null, 'Clinic review',
   clock_timestamp() - interval '1 hour', clock_timestamp() + interval '1 day', null, null, false, 'direct-care', null),
  (pg_temp.id(10, 3), null, pg_temp.patient(1), pg_temp.id(3, 5), pg_temp.id(2, 5), pg_temp.id(4, 5),
   'e2081000-0000-4000-8000-000000000001', 'write_records', 'active', null, 'Own facility patient',
   clock_timestamp() - interval '1 hour', clock_timestamp() + interval '1 day', null, null, false, 'direct-care', 'own_facility'),
  (pg_temp.id(10, 4), null, pg_temp.patient(1), pg_temp.id(3, 6), pg_temp.id(2, 6), pg_temp.id(4, 6),
   'e2081000-0000-4000-8000-000000000001', 'break_glass', 'active', null, 'Unconscious on arrival, no consent possible',
   clock_timestamp() - interval '1 hour', clock_timestamp() + interval '1 hour', null, null, true, 'emergency', null),
  (pg_temp.id(10, 5), null, pg_temp.patient(1), pg_temp.id(3, 7), pg_temp.id(2, 7), pg_temp.id(4, 7),
   'e2081000-0000-4000-8000-000000000002', 'read_records', 'active', null, 'Shared care',
   clock_timestamp() - interval '1 hour', clock_timestamp() + interval '1 day', null, null, false, 'direct-care', null),
  (pg_temp.id(10, 7), null, pg_temp.patient(1), pg_temp.id(3, 5), pg_temp.id(2, 5), pg_temp.id(4, 5),
   'e2081000-0000-4000-8000-000000000001', 'read_records', 'revoked', null, 'Clinic review',
   clock_timestamp() - interval '2 hours', clock_timestamp() + interval '1 day', clock_timestamp() - interval '1 hour',
   'Ended by the clinic', false, 'direct-care', null),
  (pg_temp.id(10, 8), null, pg_temp.patient(1), pg_temp.id(3, 5), pg_temp.id(2, 5), pg_temp.id(4, 5),
   'e2081000-0000-4000-8000-000000000001', 'read_records', 'active', null, 'Clinic review',
   clock_timestamp() - interval '3 days', clock_timestamp() - interval '2 days', null, null, false, 'direct-care', null);
set local session_replication_role = origin;

-- The staff context identity-api and ehr-api set.
create function pg_temp.context(member integer, purpose text, correlation text) returns void language sql as $f$
  select set_config('app.actor_subject', 'synthetic:merge-link:member-' || member, true),
    set_config('app.membership_id', pg_temp.id(4, member)::text, true),
    set_config('app.facility_id', pg_temp.facility_of(member)::text, true),
    set_config('app.correlation_id', correlation, true), set_config('app.purpose_of_use', purpose, true);
$f$;
-- One statement as a role in a member's context: its single text answer, or 'ERR <sqlstate> <message>'. The role is
-- set and reset inside a subtransaction, so an error leaves the suite's own role.
create function pg_temp.as_role(role_name text, member integer, purpose text, statement text) returns text
language plpgsql as $f$
declare
  answer text;
begin
  perform pg_temp.context(member, purpose, 'merge-link-read-' || lpad(member::text, 4, '0'));
  begin
    execute format('set local role %I', role_name);
    execute statement into answer;
    execute 'reset role';
  exception when others then
    return 'ERR ' || sqlstate || ' ' || sqlerrm;
  end;
  return coalesce(answer, 'null');
end
$f$;
-- How many rows of a table naming a patient a member sees, as the EHR runtime under direct care (or the purpose).
create function pg_temp.seen(member integer, table_name text, patient uuid, purpose text default 'direct-care')
returns text language sql as $f$
  select pg_temp.as_role('hid_ehr_api_runtime', member, purpose,
    format('select count(*)::text from %s row_ where row_.patient_id = %L', table_name, patient));
$f$;
-- Every EHR table of the chart, for S1, in one line.
create function pg_temp.chart(member integer, purpose text default 'direct-care') returns text language sql as $f$
  select string_agg(table_name || '=' || pg_temp.seen(member, 'ehr.' || table_name, pg_temp.patient(1), purpose), ' '
                    order by ord)
    from unnest(array['encounters', 'recorded_allergies', 'prescriptions', 'diagnoses', 'vitals', 'lab_requests'])
         with ordinality as wanted(table_name, ord);
$f$;
-- A command as the Identity runtime: {"rows": [...]} or {"error": "<sqlstate> <message>", "detail": ...}.
create function pg_temp.call(member integer, correlation text, statement text) returns jsonb language plpgsql as $f$
declare
  answer jsonb;
  state text;
  message text;
  detail text;
begin
  perform pg_temp.context(member, 'healthcare-operations', correlation);
  begin
    set local role hid_identity_api_runtime;
    execute format('select coalesce(jsonb_agg(to_jsonb(call_row)), ''[]''::jsonb) from (%s) call_row', statement)
      into answer;
    reset role;
    return jsonb_build_object('rows', answer);
  exception when others then
    get stacked diagnostics state = returned_sqlstate, message = message_text, detail = pg_exception_detail;
    begin
      return jsonb_build_object('error', state || ' ' || message, 'detail', nullif(detail, '')::jsonb);
    exception when invalid_text_representation then
      return jsonb_build_object('error', state || ' ' || message, 'detail', to_jsonb(detail));
    end;
  end;
end
$f$;
create function pg_temp.outcome(answer jsonb) returns text language sql immutable as $f$
  select coalesce(answer ->> 'error', 'ok');
$f$;
create function pg_temp.try(statement text) returns text language plpgsql as $f$
declare
  constraint_text text;
begin
  execute statement;
  return 'ok';
exception when others then
  get stacked diagnostics constraint_text = constraint_name;
  return sqlstate || coalesce(' ' || nullif(constraint_text, ''), '');
end
$f$;
create function pg_temp.key(label text) returns text language sql immutable as $f$ select 'merge-link-key-' || label; $f$;
create function pg_temp.sha(label text) returns text language sql immutable as $f$
  select encode(sha256(convert_to('merge-link-' || label, 'UTF8')), 'hex');
$f$;
create function pg_temp.token(label text) returns text language sql immutable as $f$
  select 'psr_' || substr(md5(label) || md5(label || '-2'), 1, 43);
$f$;
-- A ref as 0132's search writes it (member's own standard search under direct care, a minute ago).
create function pg_temp.ref(label text, patient uuid, member integer) returns text language plpgsql as $f$
declare
  made timestamptz := clock_timestamp() - interval '1 minute';
begin
  insert into identity.patient_search_refs (token_sha256, patient_id, account_id, membership_id, facility_id,
    purpose_of_use, search_mode, created_at, expires_at)
  values (encode(sha256(convert_to(pg_temp.token(label), 'UTF8')), 'hex'), patient, pg_temp.id(2, member),
    pg_temp.id(4, member), pg_temp.facility_of(member), 'direct-care', 'standard', made, made + interval '10 minutes');
  return pg_temp.token(label);
end
$f$;
-- Ask (member), approve and undo (as given): the answer of the call.
create function pg_temp.request(member integer, source uuid, target uuid, label text) returns jsonb language sql as $f$
  select pg_temp.call(member, 'merge-link-request-' || label,
    format('select * from identity.request_patient_merge(%L, %L, %L, %L, %L)', source, pg_temp.ref(label, target, member),
      'Same person, confirmed at the desk', pg_temp.key('request-' || label), pg_temp.sha('request-' || label)));
$f$;
create function pg_temp.approve(member integer, merge uuid, version bigint, label text, sha_label text default null)
returns jsonb language sql as $f$
  select pg_temp.call(member, 'merge-link-approve-' || label,
    format('select * from identity.approve_patient_merge(%L, %s, %L, %L)', merge, version, pg_temp.key('approve-' || label),
      pg_temp.sha('approve-' || coalesce(sha_label, label))));
$f$;
create function pg_temp.undo(member integer, merge uuid, version bigint, label text,
  reason text default 'Wrong record chosen at the desk', sha_label text default null) returns jsonb language sql as $f$
  select pg_temp.call(member, 'merge-link-undo-' || label,
    format('select * from identity.undo_patient_merge(%L, %s, %L, %L, %L)', merge, version, reason,
      pg_temp.key('undo-' || label), pg_temp.sha('undo-' || coalesce(sha_label, label))));
$f$;
create function pg_temp.merge_id(answer jsonb) returns uuid language sql immutable as $f$
  select (answer -> 'rows' -> 0 -> 'merge' ->> 'mergeId')::uuid;
$f$;
-- A case: stops the suite at once when it fails.
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $f$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception '0208 merge link suite failed: %: expected [%] got [%]', case_name, expected, coalesce(actual, 'null');
  end if;
  perform set_config('m208.passed', (coalesce(nullif(current_setting('m208.passed', true), ''), '0')::integer + 1)::text,
    true);
end
$f$;
-- The owner's view of a merge and of the audit rows of a correlation.
create function pg_temp.merge_state(merge uuid) returns text language sql as $f$
  select merge_row.status || ' v' || merge_row.version from identity.patient_merges merge_row where merge_row.id = merge;
$f$;
create function pg_temp.audited(correlation text) returns text language sql as $f$
  select coalesce(string_agg(event.action || ' ' || event.outcome || ' ' || coalesce(event.patient_id::text, '-'), '; '
                             order by event.sequence_id), 'none')
    from audit.events event where event.correlation_id = correlation;
$f$;
-- 0104's gate, rebuilt from 0208's text (the same text with the effective patient) and checked by its md5, for the
-- inert comparison.
do $$
declare
  body text := (select proc.prosrc from pg_proc proc
                 where proc.oid = 'identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)'::regprocedure);
begin
  body := replace(body, 'directive.patient_id in (effective.patient_id, request_patient_id)',
    'directive.patient_id = request_patient_id');
  body := replace(body, 'effective.patient_id', 'request_patient_id');
  body := regexp_replace(body, '\n  -- 0208 \(ID-8b\).*$', E'\n');
  if md5(body) <> '732d11892dd4e27e1ff9093ae3b7de5a' then
    raise exception '0208 merge link suite failed: 0104''s gate could not be rebuilt (md5 %)', md5(body);
  end if;
  execute format('create function pg_temp.gate_0104(request_patient_id uuid, request_subject text, '
    || 'request_membership_id uuid, request_facility_id uuid, request_action text, request_purpose text, '
    || 'at_time timestamp with time zone default current_timestamp) returns boolean language sql stable '
    || 'set search_path = identity, auth, pg_temp as %L', body);
end
$$;
grant execute on all functions in schema pg_temp to hid_identity_api_runtime, hid_ehr_api_runtime, hid_lab_api_runtime,
  hid_pharmacy_api_runtime;

-- 1. Structure.
select pg_temp.expect('1a the live-link index',
  'CREATE UNIQUE INDEX patient_merges_one_live_link_per_source_ux ON identity.patient_merges USING btree (source_patient_id) WHERE (status = ''merged''::text)',
  (select pg_get_indexdef('identity.patient_merges_one_live_link_per_source_ux'::regclass)));
select pg_temp.expect('1b the gate keeps 0104''s attributes and owner; its body is 0208''s',
  'sql/s/t/{"search_path=identity, auth, pg_temp"}/relb_migrator/38da7d3bfc6c78d30a1f4ad5640ba07a',
  (select format('%s/%s/%s/%s/%s/%s', language.lanname, proc.provolatile, proc.prosecdef, proc.proconfig,
                 pg_get_userbyid(proc.proowner), md5(proc.prosrc))
     from pg_proc proc join pg_language language on language.oid = proc.prolang
    where proc.oid = 'identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)'::regprocedure));
select pg_temp.expect('1c the gate reaches the same functions as 0104''s (the lookup is inline)',
  'identity.has_active_membership identity.records_processing_direct_care_cover',
  (select string_agg(distinct called[1] || '.' || called[2], ' ' order by called[1] || '.' || called[2])
     from pg_proc proc cross join lateral regexp_matches(proc.prosrc, '([a-z_]+)\.([a-z_][a-z0-9_]*)\s*\(', 'g') called
    where proc.oid = 'identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)'::regprocedure
      and exists (select 1 from pg_namespace namespace where namespace.nspname = called[1])));
select pg_temp.expect('1d the helper: SQL, STABLE, STRICT, SECURITY DEFINER, its search_path, the gate''s owner, uuid[]',
  'sql/s/t/t/{"search_path=pg_catalog, pg_temp"}/relb_migrator/uuid[]',
  (select format('%s/%s/%s/%s/%s/%s/%s', language.lanname, proc.provolatile, proc.proisstrict, proc.prosecdef,
                 proc.proconfig, pg_get_userbyid(proc.proowner), format_type(proc.prorettype, null))
     from pg_proc proc join pg_language language on language.oid = proc.prolang
    where proc.oid = 'identity.patient_record_ids(uuid)'::regprocedure));
select pg_temp.expect('1e who may execute the helper, approve, undo and the two readers',
  'helper: hid_ehr_runtime,hid_identity_runtime,hid_lab_runtime,hid_pharmacy_runtime,hid_schema_test_runtime | '
  || 'approve: hid_identity_runtime | undo: hid_identity_runtime | held: - | deletion: -',
  (select string_agg(label || ': ' || coalesce((select string_agg(pg_get_userbyid(acl.grantee), ',' order by pg_get_userbyid(acl.grantee))
                                                 from pg_proc proc, lateral aclexplode(proc.proacl) acl
                                                where proc.oid = wanted.signature::regprocedure
                                                  and acl.grantee <> proc.proowner), '-'), ' | ' order by ord)
     from (values (1, 'helper', 'identity.patient_record_ids(uuid)'),
                  (2, 'approve', 'identity.approve_patient_merge(uuid,bigint,text,text)'),
                  (3, 'undo', 'identity.undo_patient_merge(uuid,bigint,text,text,text)'),
                  (4, 'held', 'identity.record_merge_source_held(uuid)'),
                  (5, 'deletion', 'identity.record_merge_target_deletion_pending(uuid)')) wanted(ord, label, signature)));
select pg_temp.expect('1f the API runtimes'' EXECUTE through their groups; OCR none; PUBLIC none',
  'ehr t lab t pharmacy t identity t ocr f | approve: identity t ehr f',
  format('ehr %s lab %s pharmacy %s identity %s ocr %s | approve: identity %s ehr %s',
    has_function_privilege('hid_ehr_api_runtime', 'identity.patient_record_ids(uuid)', 'EXECUTE'),
    has_function_privilege('hid_lab_api_runtime', 'identity.patient_record_ids(uuid)', 'EXECUTE'),
    has_function_privilege('hid_pharmacy_api_runtime', 'identity.patient_record_ids(uuid)', 'EXECUTE'),
    has_function_privilege('hid_identity_api_runtime', 'identity.patient_record_ids(uuid)', 'EXECUTE'),
    has_function_privilege('hid_ocr_api_runtime', 'identity.patient_record_ids(uuid)', 'EXECUTE'),
    has_function_privilege('hid_identity_api_runtime', 'identity.approve_patient_merge(uuid,bigint,text,text)', 'EXECUTE'),
    has_function_privilege('hid_ehr_api_runtime', 'identity.approve_patient_merge(uuid,bigint,text,text)', 'EXECUTE')));
select pg_temp.expect('1g identity functions named like patient_merge: 0207''s eleven, approve and undo',
  '13 approve_patient_merge,undo_patient_merge',
  (select count(*) || ' ' || string_agg(proc.proname, ',' order by proc.proname)
            filter (where proc.proname in ('approve_patient_merge', 'undo_patient_merge'))
     from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
    where namespace.nspname = 'identity' and proc.proname like '%patient\_merge%'));
select pg_temp.expect('1h the portal''s context is not changed (Q3: 0096''s body, as d18 pins it)',
  '9878cfbd3dec68263d2e4bffc7cd9975',
  (select md5(proc.prosrc) from pg_proc proc where proc.oid = 'ehr.patient_self_context(uuid)'::regprocedure));

-- 2. Inert by data: no live link, so the gate answers as 0104's for every patient, member, action and purpose here,
-- and the helper answers the patient alone.
select pg_temp.expect('2a no live link yet: the gate equals 0104''s over the matrix', '0 differences of 360',
  (select count(*) filter (where identity.has_active_consent_grant(patient.id, 'synthetic:merge-link:member-' || member.n,
             pg_temp.id(4, member.n), pg_temp.facility_of(member.n), action.name, purpose.code)
           is distinct from pg_temp.gate_0104(patient.id, 'synthetic:merge-link:member-' || member.n,
             pg_temp.id(4, member.n), pg_temp.facility_of(member.n), action.name, purpose.code))
          || ' differences of ' || count(*)
     from generate_series(1, 6) patient_n cross join lateral (select pg_temp.patient(patient_n) as id) patient
     cross join (values (4), (5), (6), (7), (9)) member(n)
     cross join (values ('read_records'), ('write_records'), ('break_glass')) action(name)
     cross join (values ('direct-care'), ('emergency'), ('healthcare-operations'), ('research')) purpose(code)));
select pg_temp.expect('2b ... and some of them allow (the matrix is not all false)', 'true',
  (select bool_or(identity.has_active_consent_grant(pg_temp.patient(2), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
     pg_temp.facility_of(4), 'read_records', 'direct-care'))::text));
select pg_temp.expect('2c the helper answers the patient alone', '{' || pg_temp.patient(2) || '}',
  pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care',
    format('select identity.patient_record_ids(%L)::text', pg_temp.patient(2))));
select pg_temp.expect('2d before the link member 4 (T''s grant) sees none of S1''s rows; member 5 (S1''s grant) all of them here',
  'encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0 | '
  || 'encounters=1 recorded_allergies=1 prescriptions=1 diagnoses=1 vitals=1 lab_requests=1',
  pg_temp.chart(4) || ' | ' || pg_temp.chart(5));
select identity.own_facility_basis(pg_temp.patient(2), 'e2081000-0000-4000-8000-000000000001') as basis_before \gset

-- Requests (0207): M1 S1 -> T by member 1; MU U -> T by member 1; M4 S4 -> T by member 1; M5 S5 -> T by member 2
-- (an approver who asked); M10 S10 -> T6; M8 S8 -> S7; M9 S9 -> T.
select pg_temp.merge_id(pg_temp.request(1, pg_temp.patient(1), pg_temp.patient(2), 'm1')) as m1 \gset
select pg_temp.merge_id(pg_temp.request(1, pg_temp.patient(3), pg_temp.patient(2), 'mu')) as mu \gset
select pg_temp.merge_id(pg_temp.request(1, pg_temp.patient(4), pg_temp.patient(2), 'm4')) as m4 \gset
select pg_temp.merge_id(pg_temp.request(2, pg_temp.patient(5), pg_temp.patient(2), 'm5')) as m5 \gset
select pg_temp.merge_id(pg_temp.request(1, pg_temp.patient(10), pg_temp.patient(6), 'm10')) as m10 \gset
select pg_temp.merge_id(pg_temp.request(1, pg_temp.patient(8), pg_temp.patient(7), 'm8')) as m8 \gset
select pg_temp.merge_id(pg_temp.request(1, pg_temp.patient(9), pg_temp.patient(2), 'm9')) as m9 \gset
select pg_temp.expect('2e seven requests made', 'requested v1 requested v1 requested v1 requested v1 requested v1 requested v1 requested v1',
  concat_ws(' ', pg_temp.merge_state(:'m1'), pg_temp.merge_state(:'mu'), pg_temp.merge_state(:'m4'),
    pg_temp.merge_state(:'m5'), pg_temp.merge_state(:'m10'), pg_temp.merge_state(:'m8'), pg_temp.merge_state(:'m9')));
select pg_temp.expect('2f a requested link maps nothing', 'encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0',
  pg_temp.chart(4));

-- 3. Approve's refusals (each writes nothing: the merge stays requested v1).
select pg_temp.expect('3a a desk member may not approve', '42501 MERGE_DENIED',
  pg_temp.outcome(pg_temp.approve(1, :'m1', 1, 'r-desk')));
select pg_temp.expect('3b the approver who asked may not approve (Q127 A)', '42501 MERGE_SECOND_PERSON_REQUIRED',
  pg_temp.outcome(pg_temp.approve(2, :'m5', 1, 'r-self')));
select pg_temp.expect('3c another facility''s approver: not found, no ids', 'P0001 MERGE_NOT_FOUND {}',
  (select pg_temp.outcome(answer) || ' ' || coalesce(answer ->> 'detail', 'null') from pg_temp.approve(8, :'m1', 1, 'r-other') answer));
select pg_temp.expect('3d a stale version', '40001 VERSION_CONFLICT', pg_temp.outcome(pg_temp.approve(2, :'m1', 7, 'r-version')));
select pg_temp.expect('3e a malformed key', '22023 MERGE_INVALID',
  pg_temp.outcome(pg_temp.call(2, 'merge-link-approve-r-key',
    format('select * from identity.approve_patient_merge(%L, 1, %L, %L)', :'m1', 'short', pg_temp.sha('x')))));
select pg_temp.expect('3f under direct care (healthcare operations only)', 'ERR 42501 MERGE_DENIED',
  pg_temp.as_role('hid_identity_api_runtime', 2, 'direct-care',
    format('select merge::text from identity.approve_patient_merge(%L, 1, %L, %L)', :'m1', pg_temp.key('approve-r-purpose'),
      pg_temp.sha('approve-r-purpose'))));
-- A legal hold on the source (0096), read through the holds owner's reader.
insert into platform.legal_holds (id, subject_type, subject_id, reason, reference, placed_by_account_id)
values (pg_temp.id(13, 1), 'patient', pg_temp.patient(5), 'Fictional litigation hold for the suite', 'CASE-001',
  pg_temp.id(2, 2));
select pg_temp.expect('3g a legal hold on the source', 'P0001 MERGE_SOURCE_HELD ' || :'m5',
  (select pg_temp.outcome(answer) || ' ' || (answer -> 'detail' ->> 'mergeId') from pg_temp.approve(3, :'m5', 1, 'r-held') answer));
savepoint released_hold;
update platform.legal_holds set released_at = clock_timestamp(), released_by_account_id = pg_temp.id(2, 2),
  release_reason = 'Fictional release for the suite' where id = pg_temp.id(13, 1);
select pg_temp.expect('3h a released hold does not refuse', 'ok merged', (select pg_temp.outcome(answer) || ' '
  || (answer -> 'rows' -> 0 -> 'merge' ->> 'status') from pg_temp.approve(3, :'m5', 1, 'r-released') answer));
rollback to savepoint released_hold;
select pg_temp.expect('3h2 the hold is read by its owner''s reader only', 'true false',
  identity.record_merge_source_held(pg_temp.patient(5))::text || ' '
  || has_function_privilege('hid_identity_api_runtime', 'identity.record_merge_source_held(uuid)', 'EXECUTE')::text);
-- An open account deletion of the target (0096): awaiting confirmation, then pending.
set local session_replication_role = replica;
insert into identity.patient_account_deletion_requests (id, account_id, patient_id, requested_session_id, state,
  confirmation_token_sha256, confirmation_expires_at, correlation_id)
values (pg_temp.id(13, 2), pg_temp.id(2, 21), pg_temp.patient(6), pg_temp.id(13, 3), 'awaiting_confirmation',
  repeat('e', 64), clock_timestamp() + interval '1 hour', 'merge-link-deletion-0001');
set local session_replication_role = origin;
select pg_temp.expect('3i the target''s deletion awaiting confirmation', 'P0001 MERGE_TARGET_DELETION_PENDING',
  pg_temp.outcome(pg_temp.approve(2, :'m10', 1, 'r-deletion-1')));
set local session_replication_role = replica;
update identity.patient_account_deletion_requests
   set state = 'pending', confirmation_consumed_at = clock_timestamp(), confirmed_at = clock_timestamp(),
       waiting_period = interval '30 days', scheduled_for = clock_timestamp() + interval '30 days'
 where id = pg_temp.id(13, 2);
set local session_replication_role = origin;
select pg_temp.expect('3j the target''s deletion pending', 'P0001 MERGE_TARGET_DELETION_PENDING',
  pg_temp.outcome(pg_temp.approve(2, :'m10', 1, 'r-deletion-2')));
set local session_replication_role = replica;
update identity.patient_account_deletion_requests
   set state = 'cancelled', cancelled_at = clock_timestamp() where id = pg_temp.id(13, 2);
set local session_replication_role = origin;
savepoint cancelled_deletion;
select pg_temp.expect('3k a cancelled deletion does not refuse', 'ok',
  pg_temp.outcome(pg_temp.approve(2, :'m10', 1, 'r-deletion-3')));
rollback to savepoint cancelled_deletion;

-- Q4: S4 in care. Each open item alone, in a savepoint, then all together.
create function pg_temp.in_care() returns text language sql as $f$
  select coalesce(answer ->> 'error', 'ok') || ' ' || coalesce((answer -> 'detail' -> 'open')::text, '-')
    from pg_temp.approve(2, current_setting('m208.m4')::uuid, 1, 'in-care-' || md5(clock_timestamp()::text)) answer;
$f$;
grant execute on all functions in schema pg_temp to hid_identity_api_runtime;
select set_config('m208.m4', :'m4', true);
savepoint care;
insert into ehr.visit_queue (facility_id, patient_id, queue_day, stage, check_in_basis, checked_in_by_account_id,
  checked_in_by_membership_id, updated_by_membership_id)
values ('e2081000-0000-4000-8000-000000000001', pg_temp.patient(4), (clock_timestamp() at time zone 'Africa/Lagos')::date,
  'waiting', 'search', pg_temp.id(2, 1), pg_temp.id(4, 1), pg_temp.id(4, 1));
select pg_temp.expect('3l an open waiting-list entry', 'P0001 MERGE_SOURCE_IN_CARE ["waiting_list"]', pg_temp.in_care());
update ehr.visit_queue set stage = 'finished', closed_at = clock_timestamp() where patient_id = pg_temp.patient(4);
select pg_temp.expect('3m a closed waiting-list entry does not refuse', 'ok -', pg_temp.in_care());
rollback to savepoint care;
set local session_replication_role = replica;
insert into ehr.consultation_drafts (patient_id, facility_id, account_id, membership_id, encounter_id, form_version,
  content, size_bytes, saved_at, expires_at)
values (pg_temp.patient(4), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4), pg_temp.id(4, 4), pg_temp.id(9, 4), 1,
  '{"note": "x"}'::jsonb, 13, clock_timestamp(), clock_timestamp() + interval '7 days');
set local session_replication_role = origin;
select pg_temp.expect('3n a live consultation draft (read through 0141''s owner read)', 'P0001 MERGE_SOURCE_IN_CARE ["consultation_draft"]',
  pg_temp.in_care());
rollback to savepoint care;
insert into identity.own_work_patients (kind, facility_id, patient_id, work_item_id)
values ('lab', 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(4), pg_temp.id(14, 1));
select pg_temp.expect('3o own lab work with the lab request open (read through 0145''s marker)', 'P0001 MERGE_SOURCE_IN_CARE ["lab_work"]',
  pg_temp.in_care());
set local session_replication_role = replica;
update ehr.lab_requests set status = 'completed' where id = pg_temp.id(12, 7);
set local session_replication_role = origin;
select pg_temp.expect('3p own lab work whose request is completed does not refuse', 'ok -', pg_temp.in_care());
select pg_temp.expect('3p2 ... and the marker is not left behind', '0',
  (select count(*)::text from ehr.unknown_patient_cancel_scans scan where scan.backend_pid = pg_backend_pid()));
rollback to savepoint care;
insert into pharmacy.own_prescription_sends (prescription_id, prescription_version, patient_id, facility_id, encounter_id,
  sent_by_account_id, sent_by_membership_id)
values (pg_temp.id(14, 2), 1, pg_temp.patient(4), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(9, 4), pg_temp.id(2, 4),
  pg_temp.id(4, 4));
select pg_temp.expect('3q an own prescription send pending', 'P0001 MERGE_SOURCE_IN_CARE ["pharmacy_work"]', pg_temp.in_care());
rollback to savepoint care;
insert into identity.own_work_patients (kind, facility_id, patient_id, work_item_id)
values ('pharmacy', 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(4), pg_temp.id(14, 3));
insert into pharmacy.prescription_item_claims (work_item_id, prescription_id, order_route_id, facility_id)
values (pg_temp.id(14, 3), pg_temp.id(14, 4), null, 'e2081000-0000-4000-8000-000000000001');
select pg_temp.expect('3r an own pharmacy item not dispensed', 'P0001 MERGE_SOURCE_IN_CARE ["pharmacy_work"]', pg_temp.in_care());
update pharmacy.prescription_item_claims set dispensed_at = clock_timestamp() where work_item_id = pg_temp.id(14, 3);
select pg_temp.expect('3s ... dispensed does not refuse', 'ok -', pg_temp.in_care());
rollback to savepoint care;
-- The lanes' tables, when they exist (0168's ED board, Appointments): stand-ins with their columns the check reads.
create table ehr.ed_attendances (patient_id uuid not null, status text not null);
create table ehr.appointments (patient_id uuid not null, status text not null, starts_at timestamptz not null);
alter table ehr.ed_attendances owner to relb_migrator;
alter table ehr.appointments owner to relb_migrator;
insert into ehr.ed_attendances values (pg_temp.patient(4), 'decided'), (pg_temp.patient(1), 'open');
insert into ehr.appointments values (pg_temp.patient(4), 'booked', clock_timestamp() + interval '2 days'),
  (pg_temp.patient(4), 'booked', clock_timestamp() - interval '2 days'), (pg_temp.patient(4), 'cancelled', clock_timestamp() + interval '3 days');
select pg_temp.expect('3t an ED attendance not closed, and an appointment booked for later',
  'P0001 MERGE_SOURCE_IN_CARE ["emergency_department", "appointments"]', pg_temp.in_care());
savepoint care_lanes;
update ehr.ed_attendances set status = 'closed';
delete from ehr.appointments where starts_at > clock_timestamp() and status = 'booked';
select pg_temp.expect('3u a closed ED attendance and past or cancelled appointments do not refuse', 'ok -', pg_temp.in_care());
rollback to savepoint care_lanes;
alter table ehr.ed_attendances force row level security;
select pg_temp.expect('3v a lane table the owner cannot read in full refuses to guess', '55000 MERGE_CARE_CHECK_UNAVAILABLE -',
  pg_temp.in_care());
rollback to savepoint care;
-- Everything at once.
insert into ehr.visit_queue (facility_id, patient_id, queue_day, stage, check_in_basis, checked_in_by_account_id,
  checked_in_by_membership_id, updated_by_membership_id)
values ('e2081000-0000-4000-8000-000000000001', pg_temp.patient(4), (clock_timestamp() at time zone 'Africa/Lagos')::date,
  'triage', 'search', pg_temp.id(2, 1), pg_temp.id(4, 1), pg_temp.id(4, 1));
create table ehr.ed_attendances (patient_id uuid not null, status text not null);
create table ehr.appointments (patient_id uuid not null, status text not null, starts_at timestamptz not null);
alter table ehr.ed_attendances owner to relb_migrator;
alter table ehr.appointments owner to relb_migrator;
insert into ehr.ed_attendances values (pg_temp.patient(4), 'open');
insert into ehr.appointments values (pg_temp.patient(4), 'booked', clock_timestamp() + interval '2 days');
insert into identity.own_work_patients (kind, facility_id, patient_id, work_item_id)
values ('lab', 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(4), pg_temp.id(14, 1));
insert into pharmacy.own_prescription_sends (prescription_id, prescription_version, patient_id, facility_id, encounter_id,
  sent_by_account_id, sent_by_membership_id)
values (pg_temp.id(14, 2), 1, pg_temp.patient(4), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(9, 4), pg_temp.id(2, 4),
  pg_temp.id(4, 4));
set local session_replication_role = replica;
insert into ehr.consultation_drafts (patient_id, facility_id, account_id, membership_id, encounter_id, form_version,
  content, size_bytes, saved_at, expires_at)
values (pg_temp.patient(4), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4), pg_temp.id(4, 4), pg_temp.id(9, 4), 1,
  '{"note": "x"}'::jsonb, 13, clock_timestamp(), clock_timestamp() + interval '7 days');
set local session_replication_role = origin;
select pg_temp.expect('3w everything open is named, in a fixed order',
  'P0001 MERGE_SOURCE_IN_CARE ["waiting_list", "emergency_department", "appointments", "lab_work", "pharmacy_work", "consultation_draft"]',
  pg_temp.in_care());
select pg_temp.expect('3x the refusal closed nothing', 'triage 1 open 1', (select stage || ' ' || count(*) over () from ehr.visit_queue
  where patient_id = pg_temp.patient(4)) || ' ' || (select status || ' ' || count(*) over () from ehr.ed_attendances));
rollback to savepoint care;
select pg_temp.expect('3y nothing open: approve goes ahead (in a savepoint)', 'ok merged',
  (select pg_temp.outcome(answer) || ' ' || (answer -> 'rows' -> 0 -> 'merge' ->> 'status')
     from pg_temp.approve(2, :'m4', 1, 'm4-ok') answer));
rollback to savepoint care;
select pg_temp.expect('3z every refusal wrote nothing: the requests are as made',
  'requested v1 requested v1 requested v1 requested v1 none none',
  concat_ws(' ', pg_temp.merge_state(:'m1'), pg_temp.merge_state(:'m4'), pg_temp.merge_state(:'m5'),
    pg_temp.merge_state(:'m10'), pg_temp.audited('merge-link-approve-r-held'), pg_temp.audited('merge-link-approve-r-version')));

-- 4. Approve M1 (member 2).
select pg_temp.approve(2, :'m1', 1, 'm1') as m1_answer \gset
select pg_temp.expect('4a merged, version 2, not replayed; four grants and two requests closed', 'merged 2 false 4 2',
  (select concat_ws(' ', answer -> 'merge' ->> 'status', answer -> 'merge' ->> 'version', answer ->> 'replayed',
                    answer -> 'merge' ->> 'grantsClosed', answer -> 'merge' ->> 'requestsClosed')
     from (select :'m1_answer'::jsonb -> 'rows' -> 0 as answer) one));
select pg_temp.expect('4b the link: merged_at and undo_until 30 days on, the decision columns', 'merged t t t',
  (select concat_ws(' ', merge_row.status, merge_row.undo_until = merge_row.merged_at + interval '30 days',
                    merge_row.decided_by_account_id = pg_temp.id(2, 2), merge_row.decided_at = merge_row.merged_at)
     from identity.patient_merges merge_row where merge_row.id = :'m1'));
select pg_temp.expect('4c the source''s status is merged, its row_version one more', 'merged 2',
  (select status || ' ' || row_version from identity.patients where id = pg_temp.patient(1)));
select pg_temp.expect('4d every active grant on S1, at any facility, revoked as Record merged; the revoked and lapsed ones untouched',
  'e208a000-0000-4000-8000-000000000002 revoked Record merged t | e208a000-0000-4000-8000-000000000003 revoked Record merged t | '
  || 'e208a000-0000-4000-8000-000000000004 revoked Record merged t | e208a000-0000-4000-8000-000000000005 revoked Record merged t | '
  || 'e208a000-0000-4000-8000-000000000007 revoked Ended by the clinic f | e208a000-0000-4000-8000-000000000008 active - f',
  (select string_agg(concat_ws(' ', grant_row.id, grant_row.status, coalesce(grant_row.revoked_reason, '-'),
                               grant_row.revoked_by is not distinct from pg_temp.id(2, 2)), ' | ' order by grant_row.id)
     from identity.consent_grants grant_row where grant_row.patient_id = pg_temp.patient(1)));
select pg_temp.expect('4e the pending requests expired; the approved and denied ones untouched',
  'e208b000-0000-4000-8000-000000000002 expired | e208b000-0000-4000-8000-000000000003 expired | '
  || 'e208b000-0000-4000-8000-000000000004 approved | e208b000-0000-4000-8000-000000000005 denied',
  (select string_agg(request_row.id || ' ' || request_row.status, ' | ' order by request_row.id)
     from identity.access_requests request_row where request_row.patient_id = pg_temp.patient(1)));
select pg_temp.expect('4f approve holds both records'' allergy keys (as ehr-api''s check takes them)', '2',
  (select count(*)::text from unnest(array[pg_temp.patient(1), pg_temp.patient(2)]) patient(id)
    where exists (select 1 from pg_locks held
                   where held.pid = pg_backend_pid() and held.locktype = 'advisory' and held.granted
                     and held.classid = ((hashtext('ehr.allergy:' || patient.id::text)::bigint >> 32) & 4294967295)::oid
                     and held.objid = (hashtext('ehr.allergy:' || patient.id::text)::bigint & 4294967295)::oid
                     and held.objsubid = 1)));
select pg_temp.expect('4g the replay: the same answer, replayed, nothing more closed', 'merged 2 true 4 2 ' || :'m1',
  (select concat_ws(' ', answer -> 'merge' ->> 'status', answer -> 'merge' ->> 'version', answer ->> 'replayed',
                    answer -> 'merge' ->> 'grantsClosed', answer -> 'merge' ->> 'requestsClosed', answer -> 'merge' ->> 'mergeId')
     from (select pg_temp.approve(2, :'m1', 1, 'm1') -> 'rows' -> 0 as answer) one));
select pg_temp.expect('4h the same key with another request', '23505 IDEMPOTENCY_KEY_REUSED',
  pg_temp.outcome(pg_temp.approve(2, :'m1', 1, 'm1', 'm1-other')));
select pg_temp.expect('4i another approve of a merged request', 'P0001 MERGE_ALREADY_DECIDED',
  pg_temp.outcome(pg_temp.approve(3, :'m1', 2, 'm1-again')));
select pg_temp.expect('4j a merged source cannot be asked for again (not active: 0207''s source rule)', 'P0001 PATIENT_NOT_FOUND',
  pg_temp.outcome(pg_temp.request(1, pg_temp.patient(1), pg_temp.patient(2), 'm1-again')));
select pg_temp.expect('4k a merged source is no target either', 'P0001 MERGE_TARGET_NOT_ALLOWED',
  pg_temp.outcome(pg_temp.request(1, pg_temp.patient(11), pg_temp.patient(1), 'into-merged')));
savepoint second_link;
select pg_temp.expect('4l one live link per source (the index)', '23505 patient_merges_one_live_link_per_source_ux',
  pg_temp.try(format('insert into identity.patient_merges (id, facility_id, source_patient_id, target_patient_id, '
    || 'requested_by_account_id, requested_by_membership_id, reason, status, version, request_idempotency_key, request_sha256, '
    || 'decided_by_account_id, decided_by_membership_id, decided_at, decision_idempotency_key, decision_request_sha256, '
    || 'merged_at, undo_until) select gen_random_uuid(), facility_id, source_patient_id, %L, requested_by_account_id, '
    || 'requested_by_membership_id, reason, ''merged'', 2, ''merge-link-key-second-request'', request_sha256, '
    || 'decided_by_account_id, decided_by_membership_id, decided_at, ''merge-link-key-second-decision'', '
    || 'decision_request_sha256, merged_at, undo_until from identity.patient_merges where id = %L',
    pg_temp.patient(6), :'m1')));
rollback to savepoint second_link;

-- 5. The gate follows the link (read_records).
select pg_temp.expect('5a member 4 (T''s grant here) now reads S1''s rows here: every EHR table of the chart',
  'encounters=1 recorded_allergies=1 prescriptions=1 diagnoses=1 vitals=1 lab_requests=1', pg_temp.chart(4));
select pg_temp.expect('5b ... but not S1''s visit at the other facility (the facility test stays)', '0',
  (select pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care',
     format('select count(*)::text from ehr.encounters where id = %L', pg_temp.id(9, 2)))));
select pg_temp.expect('5c member 7 at X (T''s grant there) reads S1''s visit at X and the allergy recorded at H',
  'encounters=1 recorded_allergies=1 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0', pg_temp.chart(7));
select pg_temp.expect('5d lab''s and pharmacy''s context and the imported-records reader follow it (member 4)', 'true true true',
  pg_temp.as_role('hid_lab_api_runtime', 4, 'direct-care',
    format('select lab.context_allows(%L, %L, ''read_records'')::text', pg_temp.patient(1), pg_temp.facility_of(4)))
  || ' ' || pg_temp.as_role('hid_pharmacy_api_runtime', 4, 'direct-care',
    format('select pharmacy.context_allows(%L, %L, ''read_records'')::text', pg_temp.patient(1), pg_temp.facility_of(4)))
  || ' ' || pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care',
    format('select ehr.imported_record_read_context(%L)::text', pg_temp.patient(1))));
select pg_temp.expect('5e write_records is not mapped (Q1 open): T''s write grant does not write S1''s rows', 'false false true',
  pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care',
    format('select ehr.context_allows(%L, %L, ''write_records'')::text', pg_temp.patient(1), pg_temp.facility_of(4)))
  || ' ' || identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
       pg_temp.facility_of(4), 'write_records', 'direct-care')::text
  || ' ' || identity.has_active_consent_grant(pg_temp.patient(2), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
       pg_temp.facility_of(4), 'write_records', 'direct-care')::text);
select pg_temp.expect('5f member 5 (only S1''s grants, now ended) reads nothing of S1', 'encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0',
  pg_temp.chart(5));
savepoint source_grant;
update identity.consent_grants set status = 'active', revoked_at = null, revoked_by = null, revoked_reason = null
 where id = pg_temp.id(10, 2);
select pg_temp.expect('5g a grant on the source alone (made active again here) reads nothing through the link', 'encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0',
  pg_temp.chart(5));
rollback to savepoint source_grant;
select pg_temp.expect('5h member 6 (no grant on T, its break-glass on S1 ended) reads nothing of S1 under emergency',
  'encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0', pg_temp.chart(6, 'emergency'));
set local session_replication_role = replica;
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope, status, reason,
  starts_at, expires_at, break_glass, purpose_of_use)
values (pg_temp.id(10, 9), pg_temp.patient(2), pg_temp.id(3, 6), pg_temp.id(2, 6), pg_temp.id(4, 6),
  'e2081000-0000-4000-8000-000000000001', 'break_glass', 'active', 'Collapsed in the clinic, unresponsive',
  clock_timestamp() - interval '1 minute', clock_timestamp() + interval '1 hour', true, 'emergency');
set local session_replication_role = origin;
select pg_temp.expect('5h2 with break-glass on T, member 6 reads S1''s rows here under emergency, not under direct care',
  'encounters=1 recorded_allergies=1 prescriptions=1 diagnoses=1 vitals=1 lab_requests=1 | encounters=0',
  pg_temp.chart(6, 'emergency') || ' | encounters=' || pg_temp.seen(6, 'ehr.encounters', pg_temp.patient(1)));
select pg_temp.expect('5i the records-processing cover on T (healthcare operations) covers S1''s rows; before the link it did not',
  'true false encounters=1',
  identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
    pg_temp.facility_of(4), 'read_records', 'healthcare-operations')::text
  || ' ' || pg_temp.gate_0104(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
    pg_temp.facility_of(4), 'read_records', 'healthcare-operations')::text
  || ' encounters=' || pg_temp.seen(4, 'ehr.encounters', pg_temp.patient(1), 'healthcare-operations'));
-- Deny directives of both records apply.
create function pg_temp.deny(patient uuid, n integer) returns void language sql as $f$
  insert into identity.consent_directives (id, patient_id, current_version) values (pg_temp.id(15, n), patient, 1);
  insert into identity.consent_directive_versions (id, directive_id, patient_id, version_no, status, provision_type,
    grantee_type, grantee_id, starts_at, source_reference, reason, content_sha256)
  values (pg_temp.id(15, n + 50), pg_temp.id(15, n), patient, 1, 'active', 'deny', 'facility',
    'e2081000-0000-4000-8000-000000000001', clock_timestamp() - interval '1 minute', 'merge-link-suite',
    'Fictional deny for the suite', repeat('f', 64));
$f$;
savepoint deny_source;
select pg_temp.deny(pg_temp.patient(1), 1);
select pg_temp.expect('5j a deny on the source hides S1''s rows from T''s grant; T''s own rows stay', 'encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0 | 1',
  pg_temp.chart(4) || ' | ' || pg_temp.seen(4, 'ehr.encounters', pg_temp.patient(2)));
rollback to savepoint deny_source;
select pg_temp.deny(pg_temp.patient(2), 2);
select pg_temp.expect('5k a deny on the target hides both', 'encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0 | 0',
  pg_temp.chart(4) || ' | ' || pg_temp.seen(4, 'ehr.encounters', pg_temp.patient(2)));
rollback to savepoint deny_source;
select pg_temp.expect('5l identity.own_facility_basis does not follow the link (T''s basis here is as before)', :'basis_before',
  identity.own_facility_basis(pg_temp.patient(2), 'e2081000-0000-4000-8000-000000000001'));
-- M9 (S9 -> T): refused; then a new request cancelled; then a third left requested: none maps S9 (member 4 holds T's
-- grant, so a live link would allow).
create function pg_temp.maps_s9() returns text language sql as $f$
  select identity.has_active_consent_grant(pg_temp.patient(9), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
    pg_temp.facility_of(4), 'read_records', 'direct-care')::text;
$f$;
select pg_temp.expect('5m a refused link maps nothing', 'ok false',
  pg_temp.outcome(pg_temp.call(2, 'merge-link-refuse-m9', format('select * from identity.refuse_patient_merge(%L, 1, %L, %L, %L)',
    :'m9', 'Not the same person after all', pg_temp.key('refuse-m9'), pg_temp.sha('refuse-m9'))))
  || ' ' || pg_temp.maps_s9());
select pg_temp.merge_id(pg_temp.request(1, pg_temp.patient(9), pg_temp.patient(2), 'm9b')) as m9b \gset
select pg_temp.expect('5n a cancelled link maps nothing', 'ok false',
  pg_temp.outcome(pg_temp.call(1, 'merge-link-cancel-m9b', format('select * from identity.cancel_patient_merge(%L, 1, %L, %L)',
    :'m9b', pg_temp.key('cancel-m9b'), pg_temp.sha('cancel-m9b'))))
  || ' ' || pg_temp.maps_s9());
select pg_temp.merge_id(pg_temp.request(1, pg_temp.patient(9), pg_temp.patient(2), 'm9c')) as m9c \gset
select pg_temp.expect('5o a requested link maps nothing', 'requested v1 false', pg_temp.merge_state(:'m9c') || ' ' || pg_temp.maps_s9());

-- 6. The helper.
select pg_temp.merge_id(pg_temp.approve(3, :'mu', 1, 'mu')) as mu_check \gset
select pg_temp.expect('6a the target and its live sources, in merged order, for a member who may read T',
  '{' || pg_temp.patient(2) || ',' || pg_temp.patient(1) || ',' || pg_temp.patient(3) || '}',
  pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care', format('select identity.patient_record_ids(%L)::text', pg_temp.patient(2))));
select pg_temp.expect('6b the same for the Lab, Pharmacy and Identity runtimes', 'true true true',
  (select string_agg((pg_temp.as_role(role_name, 4, 'direct-care',
      format('select identity.patient_record_ids(%L)::text', pg_temp.patient(2)))
    = '{' || pg_temp.patient(2) || ',' || pg_temp.patient(1) || ',' || pg_temp.patient(3) || '}')::text, ' ' order by role_name)
     from unnest(array['hid_identity_api_runtime', 'hid_lab_api_runtime', 'hid_pharmacy_api_runtime']) role_name));
select pg_temp.expect('6c the patient alone for a member who may not read T (member 5), and for the source itself',
  '{' || pg_temp.patient(2) || '} {' || pg_temp.patient(1) || '}',
  pg_temp.as_role('hid_ehr_api_runtime', 5, 'direct-care', format('select identity.patient_record_ids(%L)::text', pg_temp.patient(2)))
  || ' ' || pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care', format('select identity.patient_record_ids(%L)::text', pg_temp.patient(1))));
select pg_temp.expect('6d null for null; the OCR runtime may not run it', 'null ERR 42501',
  pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care', 'select identity.patient_record_ids(null)::text')
  || ' ' || left(pg_temp.as_role('hid_ocr_api_runtime', 4, 'direct-care', format('select identity.patient_record_ids(%L)::text',
    pg_temp.patient(2))), 9));
select pg_temp.expect('6e a service read with the helper (once per statement) answers S1''s allergy on T''s chart',
  'Latex,Penicillin',
  pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care',
    format('select string_agg(allergy.substance, '','' order by allergy.substance) from ehr.recorded_allergies allergy '
      || 'where allergy.patient_id = any((select identity.patient_record_ids(%L::uuid))::uuid[])', pg_temp.patient(2))));

-- 7. 0145's unknown record U, merged into T.
select pg_temp.expect('7a U is not listed (open or all)', '0 0',
  (select count(*) from jsonb_array_elements(pg_temp.call(1, 'merge-link-list-0001',
     'select * from identity.list_unknown_patients(''open'', 100, null, null)') -> 'rows') item
    where item ->> 'patient_id' = pg_temp.patient(3)::text)
  || ' ' || (select count(*) from jsonb_array_elements(pg_temp.call(1, 'merge-link-list-0002',
     'select * from identity.list_unknown_patients(''all'', 100, null, null)') -> 'rows') item
    where item ->> 'patient_id' = pg_temp.patient(3)::text));
select pg_temp.call(1, 'merge-link-identify-0001', format('select * from identity.identify_unknown_patient(%L, 1, ''Ada'', '
  || '''Obi'', date ''2015-01-01'', ''female'', null, null, null, null, %L, %L)', pg_temp.patient(3),
  pg_temp.key('identify-u'), pg_temp.sha('identify-u'))) -> 'rows' -> 0 ->> 'outcome' as identify_outcome \gset
select pg_temp.expect('7b identify answers not_found, audited with notFoundReason merged', 'not_found merged',
  :'identify_outcome' || ' ' || (select event.details ->> 'notFoundReason' from audit.events event
    where event.correlation_id = 'merge-link-identify-0001' and event.action = 'identity.unknown-patient.identify'));
select pg_temp.call(2, 'merge-link-decide-0001', format('select * from identity.decide_unknown_patient(%L, ''cancel'', 1, '
  || '''Registered in error at triage'', %L, %L)', pg_temp.patient(3), pg_temp.key('decide-u'), pg_temp.sha('decide-u')))
  -> 'rows' -> 0 ->> 'outcome' as decide_outcome \gset
select pg_temp.expect('7c decide (cancel) answers not_found, audited with notFoundReason merged; U untouched',
  'not_found merged open merged',
  :'decide_outcome' || ' ' || (select event.details ->> 'notFoundReason' from audit.events event
    where event.correlation_id = 'merge-link-decide-0001' and event.action = 'identity.unknown-patient.cancel')
  || ' ' || (select status from identity.unknown_patients where patient_id = pg_temp.patient(3))
  || ' ' || (select status from identity.patients where id = pg_temp.patient(3)));
savepoint undo_u;
select pg_temp.expect('7d after U''s undo it is listed again', 'ok 1',
  pg_temp.outcome(pg_temp.undo(3, :'mu', 2, 'mu')) || ' '
  || (select count(*) from jsonb_array_elements(pg_temp.call(1, 'merge-link-list-0003',
     'select * from identity.list_unknown_patients(''open'', 100, null, null)') -> 'rows') item
    where item ->> 'patient_id' = pg_temp.patient(3)::text));
rollback to savepoint undo_u;

-- Chain: M8 (S8 -> S7) merged, then S7 -> T is refused MERGE_CHAIN.
select pg_temp.expect('7e S8 merged into S7', 'ok', pg_temp.outcome(pg_temp.approve(2, :'m8', 1, 'm8')));
select pg_temp.merge_id(pg_temp.request(1, pg_temp.patient(7), pg_temp.patient(2), 'm7')) as m7 \gset
select pg_temp.expect('7f S7 (a live target) into T: MERGE_CHAIN, with the ids', 'P0001 MERGE_CHAIN ' || pg_temp.patient(7),
  (select pg_temp.outcome(answer) || ' ' || (answer -> 'detail' ->> 'sourcePatientId') from pg_temp.approve(2, :'m7', 1, 'm7') answer));

-- 8. Audit and the access log.
select pg_temp.expect('8a approve''s rows: one close row per grant and per request, then the source''s and the target''s',
  'identity.consent-grant.close success ' || pg_temp.patient(1) || '; identity.consent-grant.close success ' || pg_temp.patient(1)
  || '; identity.consent-grant.close success ' || pg_temp.patient(1) || '; identity.consent-grant.close success ' || pg_temp.patient(1)
  || '; identity.access-request.close success ' || pg_temp.patient(1) || '; identity.access-request.close success ' || pg_temp.patient(1)
  || '; identity.patient-merge.approve success ' || pg_temp.patient(1) || '; identity.patient-merge.approve success ' || pg_temp.patient(2)
  || '; identity.patient-merge.approve success ' || pg_temp.patient(1) || '; identity.patient-merge.approve success ' || pg_temp.patient(2),
  pg_temp.audited('merge-link-approve-m1'));
select pg_temp.expect('8b the rows'' details: records, counts, the grant''s facility, the cause',
  'source ' || pg_temp.patient(2) || ' 4 2 false | target ' || pg_temp.patient(1) || ' | '
  || 'break_glass,consent,consent,own_facility record-merged e2081000-0000-4000-8000-000000000002 | expired,expired',
  (select concat_ws(' ', details ->> 'record', details ->> 'targetPatientId', details ->> 'grantsClosed', details ->> 'requestsClosed',
                    details ->> 'replayed')
     from audit.events where correlation_id = 'merge-link-approve-m1' and action = 'identity.patient-merge.approve'
      and details ->> 'record' = 'source' and details ->> 'replayed' = 'false')
  || ' | ' || (select concat_ws(' ', details ->> 'record', details ->> 'sourcePatientId') from audit.events
                where correlation_id = 'merge-link-approve-m1' and action = 'identity.patient-merge.approve'
                  and details ->> 'record' = 'target' and details ->> 'replayed' = 'false')
  || ' | ' || (select string_agg(details ->> 'access', ',' order by details ->> 'access') || ' ' || min(details ->> 'cause') || ' '
                      || max(details ->> 'grantFacilityId')
                 from audit.events where correlation_id = 'merge-link-approve-m1' and action = 'identity.consent-grant.close')
  || ' | ' || (select string_agg(details ->> 'status', ',') from audit.events
                where correlation_id = 'merge-link-approve-m1' and action = 'identity.access-request.close'));
select pg_temp.expect('8c no row of approve or undo holds a name, a date of birth or a Health ID', '0',
  (select count(*)::text from audit.events event, identity.patients patient
    where event.correlation_id like 'merge-link-%' and patient.id = any (array[pg_temp.patient(1), pg_temp.patient(2),
            pg_temp.patient(3), pg_temp.patient(7), pg_temp.patient(8)])
      and (event.action like 'identity.patient-merge.%' or event.action like 'identity.%.close')
      and ((event.details::text || coalesce(event.reason, '')) like '%' || patient.full_name || '%'
           or (event.details::text || coalesce(event.reason, '')) like '%' || patient.hid_code || '%'
           or (patient.dob is not null and (event.details::text || coalesce(event.reason, '')) like '%' || patient.dob::text || '%'))));
create function pg_temp.access_log() returns text language plpgsql as $f$
declare
  answer jsonb;
begin
  perform set_config('app.actor_subject', 'synthetic:merge-link:patient-2', true),
    set_config('app.correlation_id', 'merge-link-access-log-0001', true);
  set local role hid_identity_api_runtime;
  answer := identity.patient_self_access_log('synthetic:merge-link:patient-2', 'e2087000-0000-4000-8000-000000000090', 50,
    null, null);
  reset role;
  return (select string_agg(item ->> 'action', ',' order by ordinality)
            from jsonb_array_elements(answer -> 'events') with ordinality entry(item, ordinality)
           where item ->> 'action' like 'records_%');
end
$f$;
select pg_temp.expect('8d T''s access log shows the merges into it (M1''s and U''s; a replay is not a second one)',
  'records_merged_in,records_merged_in', pg_temp.access_log());

-- 9. Undo.
select pg_temp.expect('9a a desk member may not undo', '42501 MERGE_DENIED', pg_temp.outcome(pg_temp.undo(1, :'m1', 2, 'u-desk')));
select pg_temp.expect('9b a reason of 7 characters', '22023 MERGE_INVALID',
  pg_temp.outcome(pg_temp.undo(3, :'m1', 2, 'u-short', 'Wrong r')));
select pg_temp.expect('9c a stale version', '40001 VERSION_CONFLICT', pg_temp.outcome(pg_temp.undo(3, :'m1', 1, 'u-version')));
select pg_temp.expect('9d a link not merged (requested; refused)', 'P0001 MERGE_NOT_MERGED P0001 MERGE_NOT_MERGED',
  pg_temp.outcome(pg_temp.undo(3, :'m9c', 1, 'u-requested')) || ' ' || pg_temp.outcome(pg_temp.undo(3, :'m9', 2, 'u-refused')));
savepoint expired;
update identity.patient_merges set merged_at = merged_at - interval '31 days', undo_until = undo_until - interval '31 days',
  decided_at = decided_at - interval '31 days' where id = :'m1';
select pg_temp.expect('9e after 30 days', 'P0001 MERGE_UNDO_EXPIRED', pg_temp.outcome(pg_temp.undo(3, :'m1', 2, 'u-expired')));
rollback to savepoint expired;
select pg_temp.undo(3, :'m1', 2, 'm1') as m1_undo \gset
select pg_temp.expect('9f member 3 (an approver, not the one who approved) undoes: undone, version 3', 'ok undone 3 false',
  (select pg_temp.outcome(answer) || ' ' || concat_ws(' ', answer -> 'rows' -> 0 -> 'merge' ->> 'status',
     answer -> 'rows' -> 0 -> 'merge' ->> 'version', answer -> 'rows' -> 0 ->> 'replayed') from (select :'m1_undo'::jsonb as answer) one));
select pg_temp.expect('9g the undo columns, the source active again (row_version one more), its grants not restored',
  'undone t Wrong record chosen at the desk | active 3 | 0',
  (select concat_ws(' ', status, undone_by_account_id = pg_temp.id(2, 3), undo_reason) from identity.patient_merges where id = :'m1')
  || ' | ' || (select status || ' ' || row_version from identity.patients where id = pg_temp.patient(1))
  || ' | ' || (select count(*) from identity.consent_grants where patient_id = pg_temp.patient(1) and status = 'active'
                 and expires_at > clock_timestamp()));
select pg_temp.expect('9h the link is gone from every read: member 4 sees none of S1''s rows; the helper answers T and U',
  'encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0 | {'
  || pg_temp.patient(2) || ',' || pg_temp.patient(3) || '}',
  pg_temp.chart(4) || ' | ' || pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care',
    format('select identity.patient_record_ids(%L)::text', pg_temp.patient(2))));
select pg_temp.expect('9i undo''s two rows with the typed reason', 'identity.patient-merge.undo success ' || pg_temp.patient(1)
  || '; identity.patient-merge.undo success ' || pg_temp.patient(2) || ' | Wrong record chosen at the desk',
  pg_temp.audited('merge-link-undo-m1') || ' | ' || (select string_agg(distinct reason, ',') from audit.events
    where correlation_id = 'merge-link-undo-m1'));
select pg_temp.expect('9j the replay', 'ok undone true', (select pg_temp.outcome(answer) || ' '
  || (answer -> 'rows' -> 0 -> 'merge' ->> 'status') || ' ' || (answer -> 'rows' -> 0 ->> 'replayed')
  from pg_temp.undo(3, :'m1', 2, 'm1') answer));
select pg_temp.expect('9k the same key with another request', '23505 IDEMPOTENCY_KEY_REUSED',
  pg_temp.outcome(pg_temp.undo(3, :'m1', 2, 'm1', 'Wrong record chosen at the desk', 'm1-other')));
select pg_temp.expect('9l a second undo', 'P0001 MERGE_NOT_MERGED', pg_temp.outcome(pg_temp.undo(2, :'m1', 3, 'm1-again')));
select pg_temp.expect('9m approve''s replay after the undo is refused as a fresh approve is', 'P0001 MERGE_ALREADY_DECIDED',
  pg_temp.outcome(pg_temp.approve(2, :'m1', 1, 'm1')));
select pg_temp.expect('9n T''s access log shows the undo, newest first (its replay not again)', 'records_merge_undone,records_merged_in,records_merged_in',
  pg_temp.access_log());
select pg_temp.expect('9o an undone link maps nothing; S1 may be asked for again', 'false ok',
  identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
    pg_temp.facility_of(4), 'read_records', 'direct-care')::text
  || ' ' || pg_temp.outcome(pg_temp.request(1, pg_temp.patient(1), pg_temp.patient(2), 'm1-after-undo')));

select current_setting('m208.passed') as passed \gset
\echo '0208 merge link suite: ' :passed ' cases passed'
rollback;
