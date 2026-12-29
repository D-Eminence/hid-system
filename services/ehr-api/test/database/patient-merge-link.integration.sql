\set ON_ERROR_STOP on
-- ID-8b (0175): a merge links two records. Rollback-only, fictional values
-- only. The commands run as the Identity API's runtime role
-- (hid_identity_api_runtime) in the staff context identity-api sets; the
-- reads as the EHR, Lab and Pharmacy API runtimes in a clinician's context.
--
--   1. structure: the live-link index, the gate's attributes and its
--      reached functions, the helper (SQL, STABLE, STRICT, SECURITY DEFINER,
--      search_path, owner) and who may execute it, approve and undo for the
--      Identity runtime alone, the two owner readers for the owner alone,
--      no new function named like patient_merge but approve and undo; 0133's
--      two own-work tests with 0133's attributes, owner and grants, 0175's
--      bodies (L9) and the functions 0133's reach;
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
--      those tables exist: real rows in the lanes' own tables when they are
--      there (0155, 0163), stand-ins with the columns the check reads when
--      not; an appointment counts while booked on today's Lagos day or later,
--      one whose start passed earlier today included, one left booked on an
--      earlier day not), open own-facility lab work (an open request that a
--      facility's own lab took in: a request no lab took in, an unrelated
--      finished own item, or one taken in on a route, which the fixture makes
--      although a source never has a route, does not refuse), own pharmacy
--      work (a pending send or an undispensed own claim), a live consultation
--      draft;
--      a closed or finished item does not refuse; a forced lane table is
--      MERGE_CARE_CHECK_UNAVAILABLE), a source that is a live target
--      (MERGE_CHAIN); nothing is written by a refusal; the marker reads of
--      lab.work_items and ehr.record_versions open to the owner only; approve
--      answers the source's own orders that can still send a notice, each
--      with the account it goes to, in its answer and the source's audit
--      row, and its replay the same (S3);
--   4. approve: the link (status, version, merged_at, undo_until 30 days),
--      the source's status, every active grant on the source at any facility
--      revoked (consent, own facility, break-glass; already revoked and
--      lapsed ones untouched), pending access requests expired (approved and
--      denied ones untouched), the answer's counts, the allergy keys held,
--      replay and key reuse, MERGE_ALREADY_DECIDED, the one live link per
--      source, the source no longer requestable; approve and undo lock the
--      source's row FOR UPDATE and the target's FOR NO KEY UPDATE, last;
--   5. the gate follows the link for read_records: the EHR tables (visits,
--      allergies, prescriptions, diagnoses, vitals, lab requests), lab's and
--      pharmacy's context, the imported-records reader; a source visit at
--      another facility stays hidden there and shows at that facility to a
--      member with the target's grant there; break-glass on the target; the
--      records-processing cover on the target; write_records on the target's
--      grants only while app.merged_record_correction names the source (a
--      transaction's setting, as ehr-api sets it inside the five named
--      corrections): the kept record's chart may then make the five named
--      corrections of the source's rows (Q1: a medicine held or stopped, an
--      allergy or a diagnosis entered in error, an open lab request
--      cancelled, a visit ended), never at another facility nor on a read
--      grant; without the setting, or with it naming another patient, set
--      in another transaction or in a subtransaction rolled back, a new row
--      and an edit on the source are refused; inside it the database does
--      not tell the five from another change (ehr-api does); a read does not
--      read it; a member whose only grant is on the source (one made while
--      approve ran) reads and writes nothing, with the setting too; no other
--      action; as defence, on route rows the fixture makes (a source never
--      has an order route: V12 needs the patient's app account and 0174
--      refuses a source with one), a route's basis is not the gate's (a lab
--      result made, the pharmacy wrapper true; refused once the route's
--      writes end); the deny directives of both records apply, under direct
--      care and under the records-processing cover; Q10 A (0175 L9), as the
--      real Lab and Pharmacy runtimes, H's own lab and pharmacy without a
--      grant: the lab still lists the source's item and its collected sample
--      (the request completed early), receives it, enters, checks and
--      releases a result and corrects the released result, which the kept
--      record's chart reads through the link; the pharmacy reverses a
--      dispensing and gives a remaining refill; nothing new is made on the
--      source (lab-api's intake and pharmacy-api's acceptance refused even
--      with the target's write grant, so no claim and no listing; ehr-api's
--      send never reaches it; 0133's D7 alone makes no item where the owner
--      is held by row-level security); another facility's lab and pharmacy
--      gain nothing; the deny directives of both records apply (L9, as the
--      gate): a deny on the target, as on the source, stops the own work on
--      the source's items, as it hides the chart's reads, and after undo only
--      the item's own patient's directives count; 0133's text rebuilt from
--      L9's, and L9's answers for the merged source equal 0133's for it
--      active over a matrix; after undo they equal 0133's again; a patient
--      listed for own work at H that is inactive, deceased or deleted,
--      merged with no link, or merged with only requested, refused and
--      cancelled links, gets nothing from either test, as from 0133's;
--      identity.own_facility_basis does not follow the link; requested,
--      refused, cancelled and undone links map nothing; MR-ALR (Q9, S2, S3):
--      a result released and corrected after approve reaches its requester
--      through the notice triggers, naming the kept record, and approve's
--      replay lists S1's own orders with their requester; a critical notice
--      on S1's order names the kept record for a member with its grant (list
--      and Seen, with the audit's viaMerge), is access ended for S1's doctor
--      until the desk gives a basis on the kept record, then names it;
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
--      approver at the facility; a grant and an access request written on the
--      source while approve ran open nothing while linked and end at the undo
--      (counted, one close row each); the source active again, its grants not
--      restored, the link gone from every read; replay, key reuse, a second
--      undo, approve's replay after undo; the source requestable again; the
--      undo report (S1, the owner's U1): the five corrections made through
--      the link and another change, T's own allergy entered in error and
--      T's own visit ended then, and the five rows written on T, with who
--      and when, nothing reverted or deleted, the same in the source's audit
--      row and the counts in T's, the same on replay; a change of S1's row,
--      a row written on T and a change of it before the merge are not in
--      it; a long report (164 entries) is answered whole and listed to 100
--      in the audit row, under 64 kB; after undo a notice on S1's order no
--      longer names T: T's grant gets it as access ended, and a member with
--      a basis on S1 again gets it naming S1, in the list and Seen and in
--      their audit rows (no viaMerge);
--  10. the catalogue: every table in ehr, lab and pharmacy with a patient_id
--      column is classified here: forced row-level security, a chart's read
--      through the helper ('helper read') or 'not a chart read'; not forced,
--      read only by its owner's functions (ehr.order_notices among them: S4).
--      A new table fails until it is classified. The patient's card links
--      (0186) are in schema identity, so their tables are classified beside
--      them (10d); patient-merge-own-records.integration.sql runs a join and
--      its undo with rows of 0185 to 0187 on the kept record.
-- The cases are counted in a temporary sequence, so a case inside a savepoint
-- that is later rolled back still counts.
-- 5p4: app.merged_record_correction made in a transaction of its own (this statement), which ends before the begin.
select set_config('app.merged_record_correction', 'e2086000-0000-4000-8000-000000000001', true) is not null
  as m208_marked_elsewhere \gset
begin;
create temporary sequence m208_link_passed;
-- The schema's owner, read from the catalogue (the owner of 0003's identity.consent_grants, which 0104's gate reads;
-- 0175 makes its functions the gate's owner's), and whether it bypasses row-level security: relb_migrator (NOBYPASSRLS)
-- in production, the acceptance run's own user (a superuser) in CI. No case names the role.
select pg_get_userbyid(relation.relowner) as m208_owner,
       (select role_row.rolsuper or role_row.rolbypassrls from pg_roles role_row where role_row.oid = relation.relowner)
         as m208_owner_bypasses_rls
  from pg_class relation where relation.oid = 'identity.consent_grants'::regclass \gset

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
-- 10 pharmacist H, 11 lab X, 12 pharmacist X.
create function pg_temp.facility_of(member integer) returns uuid language sql immutable as $f$
  select case when member in (7, 8, 11, 12) then 'e2081000-0000-4000-8000-000000000002'::uuid
              else 'e2081000-0000-4000-8000-000000000001'::uuid end;
$f$;
create temporary table link_members (n integer primary key, role_code text) on commit drop;
insert into link_members values (1, 'receptionist'), (2, 'admin'), (3, 'admin'), (4, 'doctor'), (5, 'doctor'),
  (6, 'doctor'), (7, 'doctor'), (8, 'admin'), (9, 'lab'), (10, 'pharmacist'), (11, 'lab'), (12, 'pharmacist');
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.id(2, n), 'synthetic:merge-link:member-' || n, 'member' || n || '@merge-link.invalid',
  'Merge Link Member ' || n, 'active' from link_members;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select pg_temp.id(3, n), pg_temp.id(2, n), 'Merge Link Member ' || n, 'member' || n || '@merge-link.invalid', 'verified',
  role_code from link_members;
insert into identity.staff_facility_memberships
  (id, staff_id, account_id, organization_id, facility_id, membership_role, app_role, is_primary, active)
select pg_temp.id(4, n), pg_temp.id(3, n), pg_temp.id(2, n),
  case when n in (7, 8, 11, 12) then 'e2080000-0000-4000-8000-000000000002'::uuid
       else 'e2080000-0000-4000-8000-000000000001'::uuid end,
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
-- A fixture id as 'kind-n' (pg_temp.id's two numbers), any other text as it is.
create function pg_temp.short(id text) returns text language sql immutable as $f$
  select case when id ~ '^e208[0-9a-f]000-0000-4000-8000-0000000000[0-9]{2}$'
              then ('x' || substr(id, 5, 1))::bit(4)::integer || '-' || right(id, 2)::integer else coalesce(id, '-') end;
$f$;
-- Approve's orders still in work (S3), one line: kind, order, item, facility, who asked ('-' for none).
create function pg_temp.orders_in_work(orders jsonb) returns text language sql immutable as $f$
  select coalesce(string_agg(concat_ws(' ', item ->> 'kind', item ->> 'orderId', item ->> 'workItemId', item ->> 'facilityId',
                                       coalesce(item ->> 'requestedByAccountId', '-')), ' | ' order by ordinality), 'none')
    from jsonb_array_elements(orders) with ordinality listed(item, ordinality);
$f$;
-- A case: stops the suite at once when it fails.
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $f$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception '0175 merge link suite failed: %: expected [%] got [%]', case_name, expected, coalesce(actual, 'null');
  end if;
  perform nextval('pg_temp.m208_link_passed');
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
-- 0104's gate, rebuilt from 0175's text (the same text with the effective patient, the correction test for
-- write_records on a live source, and the source's deny in the cover branch) and checked by its md5, for the inert
-- comparison.
do $$
declare
  body text := (select proc.prosrc from pg_proc proc
                 where proc.oid = 'identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)'::regprocedure);
  clause_start integer;
  clause_end integer;
begin
  clause_start := strpos(body, E'\n    -- 0173 (ID-8b): write_records on a live source');
  clause_end := strpos(body, E'\n    )\n    and exists (\n      select 1\n      from identity.purpose_of_use_codes purpose');
  if clause_start = 0 or clause_end < clause_start then
    raise exception '0175 merge link suite failed: the gate''s correction test is not where 0175 puts it';
  end if;
  body := left(body, clause_start - 1) || substr(body, clause_end + length(E'\n    )'));
  clause_start := strpos(body, E'\n        -- 0173 (ID-8b): the cover tests');
  clause_end := strpos(body, E'\n      )\n    )\n  -- 0173 (ID-8b): the effective patient');
  if clause_start = 0 or clause_end < clause_start then
    raise exception '0175 merge link suite failed: the gate''s cover clause is not where 0175 puts it';
  end if;
  body := left(body, clause_start - 1) || substr(body, clause_end);
  body := replace(body, 'directive.patient_id in (effective.patient_id, request_patient_id)',
    'directive.patient_id = request_patient_id');
  body := replace(body, 'effective.patient_id', 'request_patient_id');
  body := regexp_replace(body, '\n  -- 0173 \(ID-8b\).*$', E'\n');
  if md5(body) <> '732d11892dd4e27e1ff9093ae3b7de5a' then
    raise exception '0175 merge link suite failed: 0104''s gate could not be rebuilt (md5 %)', md5(body);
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
select pg_temp.expect('1b the gate keeps 0104''s attributes and owner; its body is 0175''s',
  format('sql/s/t/{"search_path=identity, auth, pg_temp"}/%s/e71c7b0e27a5ec62c308043ca6ee0f0b', :'m208_owner'),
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
  format('sql/s/t/t/{"search_path=pg_catalog, pg_temp"}/%s/uuid[]', :'m208_owner'),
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
select pg_temp.expect('1g identity functions named like patient_merge: 0174''s eleven, approve and undo',
  '13 approve_patient_merge,undo_patient_merge',
  (select count(*) || ' ' || string_agg(proc.proname, ',' order by proc.proname)
            filter (where proc.proname in ('approve_patient_merge', 'undo_patient_merge'))
     from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
    where namespace.nspname = 'identity' and proc.proname like '%patient\_merge%'));
select pg_temp.expect('1h the portal''s context is not changed (Q3: 0096''s body, as d18 pins it)',
  '9878cfbd3dec68263d2e4bffc7cd9975',
  (select md5(proc.prosrc) from pg_proc proc where proc.oid = 'ehr.patient_self_context(uuid)'::regprocedure));
select pg_temp.expect('1i 0133''s two own-work tests keep 0133''s attributes, owner and grants (each to its own runtime and the '
    || 'schema test runtime); their bodies are 0175''s (L9), reaching the same functions as 0133''s',
  format('lab sql/s/t/t/{"search_path=pg_catalog, pg_temp"}/%1$s/hid_lab_runtime,hid_schema_test_runtime/'
    || '470e0ea4abc292065b1fc13dd55482cd | pharmacy sql/s/t/t/{"search_path=pg_catalog, pg_temp"}/%1$s/'
    || 'hid_pharmacy_runtime,hid_schema_test_runtime/d30cd1a52f0020355afe0a62dd7827e9 | reaches platform.current_actor_subject '
    || 'platform.current_facility_id platform.current_membership_id platform.current_purpose_of_use', :'m208_owner'),
  (select string_agg(kind || ' ' || format('%s/%s/%s/%s/%s/%s/%s/%s', language.lanname, proc.provolatile, proc.proisstrict,
                       proc.prosecdef, proc.proconfig, pg_get_userbyid(proc.proowner),
                       (select string_agg(pg_get_userbyid(acl.grantee), ',' order by pg_get_userbyid(acl.grantee))
                          from aclexplode(proc.proacl) acl where acl.grantee <> proc.proowner), md5(proc.prosrc)), ' | '
                     order by kind)
     from unnest(array['lab', 'pharmacy']) kind
     join pg_proc proc on proc.oid = format('identity.%s_work_patient_allows(uuid,uuid,uuid,text)', kind)::regprocedure
     join pg_language language on language.oid = proc.prolang)
  || ' | reaches ' || (select string_agg(distinct called[1] || '.' || called[2], ' ' order by called[1] || '.' || called[2])
     from pg_proc proc cross join lateral regexp_matches(proc.prosrc, '([a-z_]+)\.([a-z_][a-z0-9_]*)\s*\(', 'g') called
    where proc.oid in ('identity.lab_work_patient_allows(uuid,uuid,uuid,text)'::regprocedure,
                       'identity.pharmacy_work_patient_allows(uuid,uuid,uuid,text)'::regprocedure)
      and exists (select 1 from pg_namespace namespace where namespace.nspname = called[1])));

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

-- Requests (0174): M1 S1 -> T by member 1; MU U -> T by member 1; M4 S4 -> T by member 1; M5 S5 -> T by member 2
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
-- A live draft, saved_at and expires_at from one clock reading (0141's CHECKs: expires_at = saved_at + 7 days,
-- saved_at >= created_at; the guard that sets them is off in replica mode).
create function pg_temp.draft(patient uuid, encounter uuid) returns void language sql as $f$
  insert into ehr.consultation_drafts (patient_id, facility_id, account_id, membership_id, encounter_id, form_version,
    content, size_bytes, created_at, saved_at, expires_at)
  select patient, 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4), pg_temp.id(4, 4), encounter, 1,
    '{"note": "x"}'::jsonb, 13, reading.at, reading.at, reading.at + interval '7 days'
    from (select clock_timestamp() as at) reading;
$f$;
-- Own lab work: a lab.work_items row as lab-api's intake writes it, for one request (H's own lab, member 9), or on a
-- route (route given: X's lab, the order's facility H). Replica mode skips lab's own checks; 0133's listing trigger
-- (ENABLE ALWAYS) still lists an own item's patient in identity.own_work_patients, as it does for every own item.
create function pg_temp.lab_item(item integer, request uuid, route uuid default null) returns void language sql as $f$
  insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id,
    source_ehr_order_version, source_encounter_id, priority, test_code_system, test_code, test_name, requested_by,
    requested_at, accepted_by, accepted_by_membership_id, idempotency_key, request_sha256, correlation_id,
    order_route_id)
  select pg_temp.id(14, item), request_row.patient_id,
    case when route is null then request_row.facility_id else 'e2081000-0000-4000-8000-000000000002'::uuid end,
    request_row.facility_id, request_row.id,
    request_row.row_version, request_row.encounter_id, 'routine', request_row.test_code_system, request_row.test_code,
    request_row.test_display, request_row.created_by, request_row.created_at, pg_temp.id(2, 9), pg_temp.id(4, 9),
    'merge-link-lab-item-' || lpad(item::text, 4, '0'), repeat('a', 64), 'merge-link-lab-item-' || item, route
    from ehr.lab_requests request_row where request_row.id = request;
$f$;
-- 0175's marker read of lab.work_items (L8): the table's owner sees the item only while this transaction holds the
-- marker; a runtime holding it sees nothing more by it.
create function pg_temp.items_seen(role_name text, member integer) returns text language sql as $f$
  select pg_temp.as_role(role_name, member, 'healthcare-operations',
    format('select count(*)::text from lab.work_items where id = %L', pg_temp.id(14, 1)));
$f$;
-- The lanes' tables (Emergency's ED board, 0163; Appointments, 0155): real rows in the real tables when they exist,
-- written as their own functions write them (columns, CHECKs and foreign keys; replica mode skips their triggers),
-- else stand-ins with the columns the check reads, owned by the check's owner (approve's, read from the catalogue).
create function pg_temp.lane_tables() returns text language plpgsql as $f$
declare
  check_owner name := (select pg_get_userbyid(proc.proowner) from pg_proc proc
                        where proc.oid = 'identity.approve_patient_merge(uuid,bigint,text,text)'::regprocedure);
begin
  if to_regclass('ehr.ed_attendances') is null then
    create table ehr.ed_attendances (patient_id uuid not null, status text not null);
    execute format('alter table ehr.ed_attendances owner to %I', check_owner);
  end if;
  if to_regclass('ehr.appointments') is null then
    create table ehr.appointments (patient_id uuid not null, status text not null, starts_at timestamptz not null,
      status_changed_at timestamptz not null default clock_timestamp());
    execute format('alter table ehr.appointments owner to %I', check_owner);
  end if;
  return concat_ws(' ',
    case when pg_temp.lane_real('ehr.ed_attendances') then 'ED real' else 'ED stand-in' end,
    case when pg_temp.lane_real('ehr.appointments') then 'appointments real' else 'appointments stand-in' end);
end
$f$;
create function pg_temp.lane_real(table_name text) returns boolean language sql as $f$
  select exists (select 1 from pg_attribute attribute where attribute.attrelid = to_regclass(table_name)
                  and attribute.attname = 'facility_id' and not attribute.attisdropped);
$f$;
-- A waiting-list entry at H (closed unless the stage is open); its id.
create function pg_temp.queue_entry(patient uuid, stage text) returns uuid language sql as $f$
  insert into ehr.visit_queue (facility_id, patient_id, queue_day, stage, check_in_basis, checked_in_by_account_id,
    checked_in_by_membership_id, updated_by_membership_id, closed_at)
  values ('e2081000-0000-4000-8000-000000000001', patient, (clock_timestamp() at time zone 'Africa/Lagos')::date, stage,
    'search', pg_temp.id(2, 1), pg_temp.id(4, 1), pg_temp.id(4, 1),
    case when stage in ('finished', 'left', 'cancelled') then clock_timestamp() end)
  returning id;
$f$;
-- An ED record at H on a waiting-list entry: open, or decided (discharged by member 4).
create function pg_temp.ed_record(patient uuid, status text, entry uuid) returns void language plpgsql as $f$
begin
  if pg_temp.lane_real('ehr.ed_attendances') then
    execute 'insert into ehr.ed_attendances (facility_id, organization_id, patient_id, visit_queue_entry_id, '
      || 'arrival_basis, arrival_mode, arrived_at, arrival_day, status, disposition_outcome, decided_at, '
      || 'decided_by_membership_id, arrived_by_account_id, arrived_by_membership_id, updated_by_membership_id) '
      || 'select $1, $2, $3, $4, ''search'', ''walk_in'', arrival.at, (arrival.at at time zone ''Africa/Lagos'')::date, $5, '
      || 'case when $5 = ''decided'' then ''discharged'' end, case when $5 = ''decided'' then arrival.at end, '
      || 'case when $5 = ''decided'' then $6 end, $7, $8, $8 from (select clock_timestamp() as at) arrival'
      using 'e2081000-0000-4000-8000-000000000001'::uuid, 'e2080000-0000-4000-8000-000000000001'::uuid, patient, entry,
        status, pg_temp.id(4, 4), pg_temp.id(2, 1), pg_temp.id(4, 1);
  else
    insert into ehr.ed_attendances (patient_id, status) values (patient, status);
  end if;
end
$f$;
-- Every ED record closed, as the board closes it (left, by the board after a disposition or cancelled before one).
create function pg_temp.ed_close() returns void language plpgsql as $f$
begin
  if pg_temp.lane_real('ehr.ed_attendances') then
    execute 'update ehr.ed_attendances set status = ''closed'', left_at = clock_timestamp(), '
      || 'closed_via = case when disposition_outcome is null then ''cancel'' else ''board'' end';
  else
    update ehr.ed_attendances set status = 'closed';
  end if;
end
$f$;
-- An appointment at H booked by member 1, on a five-minute mark.
create function pg_temp.appointment(patient uuid, status text, starts timestamptz) returns void language plpgsql as $f$
declare
  mark timestamptz := to_timestamp(floor(extract(epoch from starts) / 300) * 300);
begin
  if pg_temp.lane_real('ehr.appointments') then
    execute 'insert into ehr.appointments (facility_id, organization_id, patient_id, department_code, starts_at, '
      || 'length_minutes, ends_at, appointment_day, visit_type, status, booking_basis, booked_by_account_id, '
      || 'booked_by_membership_id, status_changed_by_membership_id, updated_by_membership_id) '
      || 'values ($1, $2, $3, ''general_outpatient'', $4, 15, $4 + interval ''15 minutes'', '
      || '($4 at time zone ''Africa/Lagos'')::date, ''follow_up'', $5, ''search'', $6, $7, $7, $7)'
      using 'e2081000-0000-4000-8000-000000000001'::uuid, 'e2080000-0000-4000-8000-000000000001'::uuid, patient, mark,
        status, pg_temp.id(2, 1), pg_temp.id(4, 1);
  else
    insert into ehr.appointments (patient_id, status, starts_at) values (patient, status, mark);
  end if;
end
$f$;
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
select pg_temp.draft(pg_temp.patient(4), pg_temp.id(9, 4));
set local session_replication_role = origin;
select pg_temp.expect('3n a live consultation draft (read through 0141''s owner read)', 'P0001 MERGE_SOURCE_IN_CARE ["consultation_draft"]',
  pg_temp.in_care());
rollback to savepoint care;
-- A second request of S4 on its visit, completed: its own lab work is finished.
set local session_replication_role = replica;
insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  test_code_system, test_code, test_display, status)
values (pg_temp.id(12, 8), pg_temp.id(9, 4), pg_temp.patient(4), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), 'local', 'GLU', 'Fictional glucose', 'completed');
set local session_replication_role = origin;
savepoint care_lab;
set local session_replication_role = replica;
select pg_temp.lab_item(1, pg_temp.id(12, 7));
set local session_replication_role = origin;
select pg_temp.expect('3o an open lab request that the facility''s own lab took in (requests and items read through 0145''s marker)',
  'P0001 MERGE_SOURCE_IN_CARE ["lab_work"] | listed 1',
  pg_temp.in_care() || ' | listed ' || (select count(*) from identity.own_work_patients listed
    where listed.kind = 'lab' and listed.patient_id = pg_temp.patient(4)));
set local session_replication_role = replica;
update ehr.lab_requests set status = 'on_hold' where id = pg_temp.id(12, 7);
set local session_replication_role = origin;
select pg_temp.expect('3o2 ... on hold, the same', 'P0001 MERGE_SOURCE_IN_CARE ["lab_work"]', pg_temp.in_care());
set local session_replication_role = replica;
update ehr.lab_requests set status = 'completed' where id = pg_temp.id(12, 7);
set local session_replication_role = origin;
select pg_temp.expect('3p own lab work whose request is completed does not refuse', 'ok -', pg_temp.in_care());
select pg_temp.expect('3p2 ... and the marker is not left behind', '0',
  (select count(*)::text from ehr.unknown_patient_cancel_scans scan where scan.backend_pid = pg_backend_pid()));
rollback to savepoint care_lab;
set local session_replication_role = replica;
select pg_temp.lab_item(2, pg_temp.id(12, 8));
set local session_replication_role = origin;
savepoint care_approved;
select pg_temp.expect('3p3 finished own lab work for another request, and an open request no lab took in: no refusal (F16: '
    || 'the open request carries over; the kept record''s chart may cancel it)',
  'ok - | listed 1 | request active, items 0',
  pg_temp.in_care() || ' | listed ' || (select count(*) from identity.own_work_patients listed
    where listed.kind = 'lab' and listed.patient_id = pg_temp.patient(4))
  || ' | request ' || (select status from ehr.lab_requests where id = pg_temp.id(12, 7)) || ', items '
  || (select count(*) from lab.work_items where source_ehr_order_id = pg_temp.id(12, 7)));
rollback to savepoint care_approved;
set local session_replication_role = replica;
select pg_temp.lab_item(1, pg_temp.id(12, 7));
set local session_replication_role = origin;
select pg_temp.expect('3p4 ... until the facility''s own lab takes the open request in', 'P0001 MERGE_SOURCE_IN_CARE ["lab_work"]',
  pg_temp.in_care());
rollback to savepoint care_lab;
set local session_replication_role = replica;
select pg_temp.lab_item(1, pg_temp.id(12, 7), pg_temp.id(14, 9));
set local session_replication_role = origin;
select pg_temp.expect('3p5 (defence, a fixture route: a source never has one) the open request taken in on an order route does not refuse',
  'ok - | listed 0', pg_temp.in_care() || ' | listed ' || (select count(*) from identity.own_work_patients listed
    where listed.kind = 'lab' and listed.patient_id = pg_temp.patient(4)));
select pg_temp.items_seen(:'m208_owner', 2) as owner_unmarked \gset
insert into ehr.unknown_patient_cancel_scans (backend_pid, transaction_started_at)
values (pg_backend_pid(), transaction_timestamp());
select pg_temp.expect('3p6 the marker read of lab.work_items: the owner sees the item only under the marker (an owner that '
    || 'bypasses row-level security, as a superuser build''s, sees it either way); a runtime never by it',
  case when :'m208_owner_bypasses_rls'::boolean then 'owner 1 then 1 | lab 0' else 'owner 0 then 1 | lab 0' end,
  'owner ' || :'owner_unmarked' || ' then ' || pg_temp.items_seen(:'m208_owner', 2)
  || ' | lab ' || pg_temp.items_seen('hid_lab_api_runtime', 9));
delete from ehr.unknown_patient_cancel_scans where backend_pid = pg_backend_pid();
-- The same for ehr.record_versions (L8), which undo's report reads: one version row of S1's allergy.
insert into ehr.record_versions (resource_type, resource_id, version_no, operation, patient_id, facility_id, changed_by,
  changed_by_membership_id, actor_subject, correlation_id, change_reason, prior_state, resulting_state, content_sha256)
values ('recorded_allergies', pg_temp.id(12, 1)::text, 7, 'update', pg_temp.patient(1), pg_temp.facility_of(4),
  pg_temp.id(2, 4), pg_temp.id(4, 4), 'synthetic:merge-link:member-4', 'merge-link-version-0007', 'A fixture change',
  '{"status": "active"}', '{"status": "active"}', repeat('0', 64));
create function pg_temp.versions_seen(role_name text, member integer) returns text language sql as $f$
  select pg_temp.as_role(role_name, member, 'healthcare-operations',
    format('select count(*)::text from ehr.record_versions where resource_id = %L and version_no = 7', pg_temp.id(12, 1)));
$f$;
select pg_temp.versions_seen(:'m208_owner', 2) as versions_unmarked \gset
insert into ehr.unknown_patient_cancel_scans (backend_pid, transaction_started_at)
values (pg_backend_pid(), transaction_timestamp());
select pg_temp.expect('3p7 the marker read of ehr.record_versions: the owner sees a version row only under the marker (an '
    || 'owner that bypasses row-level security sees it either way); a runtime never by it',
  case when :'m208_owner_bypasses_rls'::boolean then 'owner 1 then 1 | ehr 0' else 'owner 0 then 1 | ehr 0' end,
  'owner ' || :'versions_unmarked' || ' then ' || pg_temp.versions_seen(:'m208_owner', 2)
  || ' | ehr ' || pg_temp.versions_seen('hid_ehr_api_runtime', 2));
delete from ehr.unknown_patient_cancel_scans where backend_pid = pg_backend_pid();
rollback to savepoint care;
insert into pharmacy.own_prescription_sends (prescription_id, prescription_version, patient_id, facility_id, encounter_id,
  sent_by_account_id, sent_by_membership_id)
values (pg_temp.id(14, 2), 1, pg_temp.patient(4), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(9, 4), pg_temp.id(2, 4),
  pg_temp.id(4, 4));
select pg_temp.expect('3q an own prescription send pending', 'P0001 MERGE_SOURCE_IN_CARE ["pharmacy_work"]', pg_temp.in_care());
rollback to savepoint care;
insert into identity.own_work_patients (kind, facility_id, patient_id, work_item_id)
values ('pharmacy', 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(4), pg_temp.id(14, 3)),
       ('pharmacy', 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(4), pg_temp.id(14, 5));
insert into pharmacy.prescription_item_claims (work_item_id, prescription_id, order_route_id, facility_id, dispensed_at)
values (pg_temp.id(14, 5), pg_temp.id(14, 6), null, 'e2081000-0000-4000-8000-000000000001', clock_timestamp());
savepoint care_approved;
select pg_temp.expect('3r0 an own pharmacy item already dispensed alone does not refuse (each item by its own claim)', 'ok -',
  pg_temp.in_care());
rollback to savepoint care_approved;
insert into pharmacy.prescription_item_claims (work_item_id, prescription_id, order_route_id, facility_id)
values (pg_temp.id(14, 3), pg_temp.id(14, 4), null, 'e2081000-0000-4000-8000-000000000001');
select pg_temp.expect('3r an own pharmacy item not dispensed', 'P0001 MERGE_SOURCE_IN_CARE ["pharmacy_work"]', pg_temp.in_care());
update pharmacy.prescription_item_claims set dispensed_at = clock_timestamp() where work_item_id = pg_temp.id(14, 3);
-- 3s2 (S3, Q10 A): approve answers the source's orders that can still send a notice, each with the account it goes to
-- (the lab item's requester, the prescription's maker), and writes the same in the source's row; the desk then
-- arranges each one a basis on the kept record (Q8). Here S4's two own pharmacy items (dispensed, claims live): 14-5's
-- prescription 14-6, made by member 5, and 14-3's prescription 14-4, which the fixture never made (no account); an own
-- lab item on a completed request (member 4 asked). A released claim and a routed lab item are not listed.
savepoint care_orders;
set local session_replication_role = replica;
insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  test_code_system, test_code, test_display, status)
values (pg_temp.id(12, 8), pg_temp.id(9, 4), pg_temp.patient(4), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), 'local', 'GLU', 'Fictional glucose', 'completed');
select pg_temp.lab_item(40, pg_temp.id(12, 8)), pg_temp.lab_item(41, pg_temp.id(12, 7), pg_temp.id(14, 9));
insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  medication_display, frequency, instructions, status)
values (pg_temp.id(14, 6), pg_temp.id(9, 4), pg_temp.patient(4), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 5),
  pg_temp.id(4, 5), 'Fictional syrup', 'twice daily', 'After food', 'active');
insert into identity.own_work_patients (kind, facility_id, patient_id, work_item_id)
values ('pharmacy', 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(4), pg_temp.id(14, 7));
insert into pharmacy.prescription_item_claims (work_item_id, prescription_id, order_route_id, facility_id, released_at,
  released_by_route_id)
values (pg_temp.id(14, 7), pg_temp.id(14, 8), null, 'e2081000-0000-4000-8000-000000000001', clock_timestamp(),
  pg_temp.id(14, 9));
set local session_replication_role = origin;
savepoint care_approved;
select pg_temp.approve(2, :'m4', 1, 'm4-orders') as m4_orders \gset
select pg_temp.expect('3s2 approve answers S4''s orders still in work with who asked for each (the lab item''s requester, the '
    || 'prescription''s maker), and the source''s row carries the same; a released claim and a routed item are not listed',
  'ok merged | lab ' || pg_temp.id(12, 8) || ' ' || pg_temp.id(14, 40) || ' e2081000-0000-4000-8000-000000000001 '
  || pg_temp.id(2, 4) || ' | pharmacy ' || pg_temp.id(14, 4) || ' ' || pg_temp.id(14, 3)
  || ' e2081000-0000-4000-8000-000000000001 - | pharmacy ' || pg_temp.id(14, 6) || ' ' || pg_temp.id(14, 5)
  || ' e2081000-0000-4000-8000-000000000001 ' || pg_temp.id(2, 5) || ' | audited true | marker 0',
  (select pg_temp.outcome(answer) || ' ' || (answer -> 'rows' -> 0 -> 'merge' ->> 'status') || ' | '
          || pg_temp.orders_in_work(answer -> 'rows' -> 0 -> 'merge' -> 'ordersInWork')
     from (select :'m4_orders'::jsonb as answer) one)
  || ' | audited ' || (select (event.details -> 'ordersInWork' = :'m4_orders'::jsonb -> 'rows' -> 0 -> 'merge' -> 'ordersInWork')::text
                         from audit.events event
                        where event.correlation_id = 'merge-link-approve-m4-orders'
                          and event.action = 'identity.patient-merge.approve' and event.details ->> 'record' = 'source')
  || ' | marker ' || (select count(*) from ehr.unknown_patient_cancel_scans scan where scan.backend_pid = pg_backend_pid()));
select pg_temp.expect('3s3 ... its replay answers the same list', 'true true',
  (select (answer -> 'rows' -> 0 ->> 'replayed') || ' ' || ((answer -> 'rows' -> 0 -> 'merge' -> 'ordersInWork')
            = :'m4_orders'::jsonb -> 'rows' -> 0 -> 'merge' -> 'ordersInWork')::text
     from pg_temp.approve(2, :'m4', 1, 'm4-orders') answer));
rollback to savepoint care_orders;
select pg_temp.expect('3s ... dispensed does not refuse', 'ok -', pg_temp.in_care());
rollback to savepoint care;
select pg_temp.lane_tables() as lane_tables \gset
\echo '0175 merge link suite: the lanes'' tables here: ' :lane_tables
set local session_replication_role = replica;
select pg_temp.ed_record(pg_temp.patient(4), 'decided', pg_temp.queue_entry(pg_temp.patient(4), 'finished')),
  pg_temp.ed_record(pg_temp.patient(1), 'open', pg_temp.queue_entry(pg_temp.patient(1), 'finished')),
  pg_temp.appointment(pg_temp.patient(4), 'booked', clock_timestamp() + interval '2 days'),
  pg_temp.appointment(pg_temp.patient(4), 'booked', clock_timestamp() - interval '2 days'),
  pg_temp.appointment(pg_temp.patient(4), 'cancelled', clock_timestamp() + interval '3 days');
set local session_replication_role = origin;
select pg_temp.expect('3t an ED record not closed, and an appointment booked for later',
  'P0001 MERGE_SOURCE_IN_CARE ["emergency_department", "appointments"]', pg_temp.in_care());
savepoint care_lanes;
set local session_replication_role = replica;
select pg_temp.ed_close();
set local session_replication_role = origin;
delete from ehr.appointments where starts_at > clock_timestamp() and status = 'booked';
savepoint care_lanes_closed;
select pg_temp.expect('3u a closed ED record, a cancelled appointment and one left booked on an earlier Lagos day do not refuse',
  'ok -', pg_temp.in_care());
rollback to savepoint care_lanes_closed;
-- A booking whose start passed earlier today (as 09:00 seen at 09:20: twenty minutes ago, or the start of today's Lagos
-- day when that is later), not checked in: its day is today by 0155's day (the Lagos date of starts_at, its
-- appointment_day, which its check-in compares with today's), so it is care in progress although its start is past.
-- Within a minute of Lagos midnight the cases below wait for the new day, so the booking and approve read one date.
select pg_sleep(greatest(0, 61 - extract(epoch from (date_trunc('day', clock_timestamp() at time zone 'Africa/Lagos')
  + interval '1 day' - (clock_timestamp() at time zone 'Africa/Lagos'))))::double precision)
 where (date_trunc('day', clock_timestamp() at time zone 'Africa/Lagos') + interval '1 day'
        - (clock_timestamp() at time zone 'Africa/Lagos')) < interval '1 minute';
set local session_replication_role = replica;
select pg_temp.appointment(pg_temp.patient(4), 'booked',
  greatest(date_trunc('day', clock_timestamp() at time zone 'Africa/Lagos') at time zone 'Africa/Lagos',
           clock_timestamp() - interval '20 minutes'));
set local session_replication_role = origin;
select pg_temp.expect('3u2 an appointment booked for earlier today, its start past and not checked in, refuses',
  'P0001 MERGE_SOURCE_IN_CARE ["appointments"] | booked 1, started 1, today 1',
  pg_temp.in_care() || ' | ' || (select 'booked ' || count(*) || ', started ' || count(*) filter (where starts_at < clock_timestamp())
    || ', today ' || count(*) filter (where (starts_at at time zone 'Africa/Lagos')::date
                                          = (clock_timestamp() at time zone 'Africa/Lagos')::date)
    from ehr.appointments where patient_id = pg_temp.patient(4) and status = 'booked'
      and starts_at >= clock_timestamp() - interval '1 day'));
update ehr.appointments set status = 'no_show', status_changed_at = clock_timestamp()
 where patient_id = pg_temp.patient(4) and status = 'booked' and starts_at < clock_timestamp();
select pg_temp.expect('3u3 ... the same appointment marked no-show today, which check-in still takes today, refuses',
  'P0001 MERGE_SOURCE_IN_CARE ["appointments"]', pg_temp.in_care());
update ehr.appointments set status_changed_at = clock_timestamp() - interval '2 days'
 where patient_id = pg_temp.patient(4) and status = 'no_show';
select pg_temp.expect('3u4 ... marked no-show on an earlier day (check-in refuses it today) does not refuse', 'ok -',
  pg_temp.in_care());
rollback to savepoint care_lanes;
alter table ehr.ed_attendances force row level security;
select pg_temp.expect('3v a lane table the owner cannot read in full refuses to guess (the ED board)',
  '55000 MERGE_CARE_CHECK_UNAVAILABLE -', pg_temp.in_care());
rollback to savepoint care_lanes;
alter table ehr.appointments force row level security;
select pg_temp.expect('3v2 ... (the appointments)', '55000 MERGE_CARE_CHECK_UNAVAILABLE -', pg_temp.in_care());
rollback to savepoint care;
-- Everything at once.
select pg_temp.lane_tables() as lane_tables \gset
set local session_replication_role = replica;
select pg_temp.ed_record(pg_temp.patient(4), 'open', pg_temp.queue_entry(pg_temp.patient(4), 'triage')),
  pg_temp.appointment(pg_temp.patient(4), 'booked', clock_timestamp() + interval '2 days'),
  pg_temp.lab_item(1, pg_temp.id(12, 7)), pg_temp.draft(pg_temp.patient(4), pg_temp.id(9, 4));
set local session_replication_role = origin;
insert into pharmacy.own_prescription_sends (prescription_id, prescription_version, patient_id, facility_id, encounter_id,
  sent_by_account_id, sent_by_membership_id)
values (pg_temp.id(14, 2), 1, pg_temp.patient(4), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(9, 4), pg_temp.id(2, 4),
  pg_temp.id(4, 4));
select pg_temp.expect('3w everything open is named, in a fixed order',
  'P0001 MERGE_SOURCE_IN_CARE ["waiting_list", "emergency_department", "appointments", "lab_work", "pharmacy_work", "consultation_draft"]',
  pg_temp.in_care());
select pg_temp.expect('3x the refusal closed nothing (the source''s rows)', 'triage 1 open 1 booked 1 active 1',
  (select stage || ' ' || count(*) over () from ehr.visit_queue where patient_id = pg_temp.patient(4))
  || ' ' || (select status || ' ' || count(*) over () from ehr.ed_attendances where patient_id = pg_temp.patient(4))
  || ' ' || (select status || ' ' || count(*) over () from ehr.appointments where patient_id = pg_temp.patient(4))
  || ' ' || (select status || ' ' || count(*) over () from ehr.lab_requests where id = pg_temp.id(12, 7)));
rollback to savepoint care;
select pg_temp.expect('3y nothing open: approve goes ahead (in a savepoint)', 'ok merged',
  (select pg_temp.outcome(answer) || ' ' || (answer -> 'rows' -> 0 -> 'merge' ->> 'status')
     from pg_temp.approve(2, :'m4', 1, 'm4-ok') answer));
rollback to savepoint care;
select pg_temp.expect('3z every refusal wrote nothing: the requests are as made',
  'requested v1 requested v1 requested v1 requested v1 none none',
  concat_ws(' ', pg_temp.merge_state(:'m1'), pg_temp.merge_state(:'m4'), pg_temp.merge_state(:'m5'),
    pg_temp.merge_state(:'m10'), pg_temp.audited('merge-link-approve-r-held'), pg_temp.audited('merge-link-approve-r-version')));

-- Before the merge (the undo report's lower bound, 9f2): member 5 (S1's own-facility write grant) changes the note on
-- S1's diagnosis, and member 4 (T's write grant) records a diagnosis on T's visit and marks it entered in error. Their
-- version rows are older than the merge, so undo's report leaves them out.
create function pg_temp.write_now(member integer, statement text) returns text language plpgsql as $f$
declare
  before text := coalesce(current_setting('app.change_reason', true), '');
  answer text;
begin
  perform set_config('app.change_reason', 'Written before the merge', true);
  answer := pg_temp.as_role('hid_ehr_api_runtime', member, 'direct-care',
    'with changed as (' || statement || ' returning 1) select count(*)::text from changed');
  perform set_config('app.change_reason', before, true);
  return answer;
end
$f$;
select pg_temp.expect('4a0 before the merge: a change of S1''s diagnosis, a diagnosis written on T and a change of it',
  '1 1 1',
  concat_ws(' ',
    pg_temp.write_now(5, format('update ehr.diagnoses set notes = ''Seen before the merge'' where id = %L',
      pg_temp.id(12, 4))),
    pg_temp.write_now(4, format('insert into ehr.diagnoses (id, encounter_id, patient_id, facility_id, created_by, '
      || 'created_by_membership_id, code_system, code, display, clinical_status, verification_status) values (%L, %L, '
      || '%L, %L, %L, %L, ''icd11'', ''XX03'', ''Fictional finding three'', ''active'', ''provisional'')',
      pg_temp.id(12, 25), pg_temp.id(9, 3), pg_temp.patient(2), pg_temp.facility_of(4), pg_temp.id(2, 4),
      pg_temp.id(4, 4))),
    pg_temp.write_now(4, format('update ehr.diagnoses set verification_status = ''entered_in_error'' where id = %L',
      pg_temp.id(12, 25)))));

-- 4. Approve M1 (member 2).
select pg_temp.approve(2, :'m1', 1, 'm1') as m1_answer \gset
select pg_temp.expect('4a merged, version 2, not replayed; four grants and two requests closed', 'merged 2 false 4 2',
  (select concat_ws(' ', answer -> 'merge' ->> 'status', answer -> 'merge' ->> 'version', answer ->> 'replayed',
                    answer -> 'merge' ->> 'grantsClosed', answer -> 'merge' ->> 'requestsClosed')
     from (select :'m1_answer'::jsonb -> 'rows' -> 0 as answer) one));
select pg_temp.expect('4a2 S1 had no own lab or pharmacy item at approve: no orders in work, in the answer and the source''s row',
  'none none',
  pg_temp.orders_in_work(:'m1_answer'::jsonb -> 'rows' -> 0 -> 'merge' -> 'ordersInWork') || ' '
  || (select pg_temp.orders_in_work(event.details -> 'ordersInWork') from audit.events event
       where event.correlation_id = 'merge-link-approve-m1' and event.action = 'identity.patient-merge.approve'
         and event.details ->> 'record' = 'source' and event.details ->> 'replayed' = 'false'));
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
select pg_temp.expect('4f2 approve and undo lock the source''s row FOR UPDATE and the target''s FOR NO KEY UPDATE, in UUID order, '
    || 'after the unknown record, 0174''s key and the allergy keys (a write naming the source in flight commits first)',
  'approve true | undo true',
  (select string_agg(label || ' ' || (strpos(proc.prosrc, 'from identity.unknown_patients unknown_record') > 0
       and strpos(proc.prosrc, 'from identity.unknown_patients unknown_record')
           < strpos(proc.prosrc, '''patient-merge-source:''')
       and strpos(proc.prosrc, '''patient-merge-source:''') < strpos(proc.prosrc, '''ehr.allergy:''')
       and strpos(proc.prosrc, '''ehr.allergy:''') < strpos(proc.prosrc, E'       order by patient_key.id\n    loop\n'
         || E'      if locked_patient = merge_row.source_patient_id then\n'
         || E'        perform 1 from identity.patients patient where patient.id = locked_patient for update;\n'
         || E'      else\n'
         || E'        perform 1 from identity.patients patient where patient.id = locked_patient for no key update;\n'
         || E'      end if;\n    end loop;\n'))::text, ' | ' order by label)
     from (values ('approve', 'identity.approve_patient_merge(uuid,bigint,text,text)'::regprocedure),
                  ('undo', 'identity.undo_patient_merge(uuid,bigint,text,text,text)'::regprocedure)) wanted(label, signature)
     join pg_proc proc on proc.oid = wanted.signature));
select pg_temp.expect('4g the replay: the same answer, replayed, nothing more closed', 'merged 2 true 4 2 ' || :'m1',
  (select concat_ws(' ', answer -> 'merge' ->> 'status', answer -> 'merge' ->> 'version', answer ->> 'replayed',
                    answer -> 'merge' ->> 'grantsClosed', answer -> 'merge' ->> 'requestsClosed', answer -> 'merge' ->> 'mergeId')
     from (select pg_temp.approve(2, :'m1', 1, 'm1') -> 'rows' -> 0 as answer) one));
select pg_temp.expect('4h the same key with another request', '23505 IDEMPOTENCY_KEY_REUSED',
  pg_temp.outcome(pg_temp.approve(2, :'m1', 1, 'm1', 'm1-other')));
select pg_temp.expect('4i another approve of a merged request', 'P0001 MERGE_ALREADY_DECIDED',
  pg_temp.outcome(pg_temp.approve(3, :'m1', 2, 'm1-again')));
select pg_temp.expect('4j a merged source cannot be asked for again (not active: 0174''s source rule)', 'P0001 PATIENT_NOT_FOUND',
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
-- write_records on S1 follows the link only inside a named correction: while this transaction's
-- app.merged_record_correction names S1 (ehr-api sets it with set_config(..., true) inside the five commands, Q1, for
-- the row's own patient). pg_temp.mark sets it (null: unset) for the cases below; each case puts it back.
create function pg_temp.mark(marked text) returns text language sql as $f$
  select set_config('app.merged_record_correction', coalesce(marked, ''), true);
$f$;
select pg_temp.expect('5e without app.merged_record_correction T''s write grant writes nothing of S1 (EHR''s context, the gate); '
    || 'T''s own rows as before', 'false false true',
  pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care',
    format('select ehr.context_allows(%L, %L, ''write_records'')::text', pg_temp.patient(1), pg_temp.facility_of(4)))
  || ' ' || identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
       pg_temp.facility_of(4), 'write_records', 'direct-care')::text
  || ' ' || identity.has_active_consent_grant(pg_temp.patient(2), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
       pg_temp.facility_of(4), 'write_records', 'direct-care')::text);
select pg_temp.mark(pg_temp.patient(1)::text);
select pg_temp.expect('5e1 with it naming S1, write_records follows the link (Q1): T''s write grant writes S1''s rows here',
  'true true true',
  pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care',
    format('select ehr.context_allows(%L, %L, ''write_records'')::text', pg_temp.patient(1), pg_temp.facility_of(4)))
  || ' ' || identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
       pg_temp.facility_of(4), 'write_records', 'direct-care')::text
  || ' ' || identity.has_active_consent_grant(pg_temp.patient(2), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
       pg_temp.facility_of(4), 'write_records', 'direct-care')::text);
select pg_temp.expect('5e2 ... never on a read grant (member 7 at X), nor for any other action', 'false false false | false',
  pg_temp.as_role('hid_ehr_api_runtime', 7, 'direct-care',
    format('select ehr.context_allows(%L, %L, ''write_records'')::text', pg_temp.patient(1), pg_temp.facility_of(7)))
  || ' ' || identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
       pg_temp.facility_of(4), 'break_glass', 'emergency')::text
  || ' ' || identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
       pg_temp.facility_of(4), 'delete_records', 'direct-care')::text
  || ' | ' || identity.has_active_consent_grant(pg_temp.patient(2), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
       pg_temp.facility_of(4), 'delete_records', 'direct-care')::text);
select pg_temp.mark(null);
-- Q1: the five named corrections of S1's rows from T's chart, as ehr-api's commands write them (the EHR runtime, a
-- typed reason): the number of rows each changes or makes. marked: the text app.merged_record_correction holds for
-- the write ('' unset), put back after; null leaves it as it is.
create function pg_temp.correct(member integer, statement text, marked text) returns text language plpgsql as $f$
declare
  before text := coalesce(current_setting('app.merged_record_correction', true), '');
  answer text;
begin
  perform set_config('app.change_reason', 'Corrected from the kept record''s chart', true);
  if marked is not null then
    perform set_config('app.merged_record_correction', marked, true);
  end if;
  answer := pg_temp.as_role('hid_ehr_api_runtime', member, 'direct-care',
    'with changed as (' || statement || ' returning 1) select count(*)::text from changed');
  perform set_config('app.merged_record_correction', before, true);
  return answer;
end
$f$;
create function pg_temp.corrections(member integer, marked text) returns text language sql as $f$
  select concat_ws(' ',
    pg_temp.correct(member, format('update ehr.prescriptions set status = ''on_hold'' where id = %L', pg_temp.id(12, 3)), marked),
    pg_temp.correct(member, format('update ehr.prescriptions set status = ''cancelled'' where id = %L', pg_temp.id(12, 3)),
      marked),
    pg_temp.correct(member, format('update ehr.recorded_allergies set status = ''entered_in_error'', entered_in_error_by = %L, '
      || 'entered_in_error_reason = ''Recorded on the wrong record'' where id = %L', pg_temp.id(2, member), pg_temp.id(12, 1)),
      marked),
    pg_temp.correct(member, format('update ehr.diagnoses set verification_status = ''entered_in_error'' where id = %L',
      pg_temp.id(12, 4)), marked),
    pg_temp.correct(member, format('update ehr.lab_requests set status = ''cancelled'' where id = %L', pg_temp.id(12, 6)),
      marked),
    pg_temp.correct(member, format('update ehr.encounters set status = ''completed'', ended_at = clock_timestamp() where id = %L',
      pg_temp.id(9, 1)), marked));
$f$;
-- A new row naming S1 and an edit outside the five (a medicine's instructions), by member 4.
create function pg_temp.stray_writes(marked text) returns text language sql as $f$
  select left(pg_temp.correct(4, format('insert into ehr.recorded_allergies (patient_id, facility_id, created_by, '
      || 'created_by_membership_id, substance, severity) values (%L, %L, %L, %L, ''Fictional substance'', ''mild'')',
      pg_temp.patient(1), pg_temp.facility_of(4), pg_temp.id(2, 4), pg_temp.id(4, 4)), marked), 9)
    || ' | ' || pg_temp.correct(4, format('update ehr.prescriptions set instructions = ''With water'' where id = %L',
      pg_temp.id(12, 3)), marked);
$f$;
savepoint corrections;
select pg_temp.corrections(4, pg_temp.patient(1)::text) as corrected \gset
select pg_temp.expect('5p the kept record''s chart corrects S1''s rows (Q1), each with app.merged_record_correction naming S1: a '
    || 'medicine held then stopped, the allergy and the diagnosis entered in error, the open lab request cancelled (F16: it '
    || 'carried over), the visit ended; S1''s version rows',
  '1 1 1 1 1 1 | diagnoses,encounters,lab_requests,prescriptions,prescriptions,recorded_allergies',
  :'corrected' || ' | ' || (select string_agg(version_row.resource_type, ',' order by version_row.resource_type)
    from ehr.record_versions version_row
   where version_row.patient_id = pg_temp.patient(1) and version_row.operation = 'update'
     and version_row.recorded_at >= (select merged_at from identity.patient_merges where id = :'m1')));
rollback to savepoint corrections;
select pg_temp.expect('5p2 ... not by member 7 (T''s read grant at X), nor by member 5 (S1''s grants, ended), nor S1''s visit at X '
    || 'from H, though the setting names S1', '0 0 0 0 0 0 | 0 0 0 0 0 0 | 0',
  pg_temp.corrections(7, pg_temp.patient(1)::text) || ' | ' || pg_temp.corrections(5, pg_temp.patient(1)::text) || ' | '
  || pg_temp.correct(4, format('update ehr.encounters set status = ''completed'', ended_at = clock_timestamp() where id = %L',
       pg_temp.id(9, 2)), pg_temp.patient(1)::text));
rollback to savepoint corrections;
select pg_temp.expect('5p3 the setting naming another patient opens nothing on S1: T (the chart patient), S4, S1''s id in capitals; '
    || 'nor unset', '0 0 0 0 0 0 | 0 0 0 0 0 0 | 0 0 0 0 0 0 | 0 0 0 0 0 0',
  pg_temp.corrections(4, pg_temp.patient(2)::text) || ' | ' || pg_temp.corrections(4, pg_temp.patient(4)::text) || ' | '
  || pg_temp.corrections(4, upper(pg_temp.patient(1)::text)) || ' | ' || pg_temp.corrections(4, ''));
rollback to savepoint corrections;
-- Set in another transaction: this suite set it to S1 in its own transaction before its begin (top of the file).
select pg_temp.expect('5p4 the setting made in another transaction opens nothing: the one this suite made before its begin ended '
    || 'with that transaction (the gate, a correction)', '[] false 0',
  '[' || coalesce(current_setting('app.merged_record_correction', true), 'unset') || '] '
  || identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
       pg_temp.facility_of(4), 'write_records', 'direct-care')::text
  || ' ' || pg_temp.correct(4, format('update ehr.prescriptions set status = ''on_hold'' where id = %L', pg_temp.id(12, 3)),
       null));
savepoint marked_then_rolled_back;
select pg_temp.mark(pg_temp.patient(1)::text);
rollback to savepoint marked_then_rolled_back;
select pg_temp.expect('5p5 ... nor one made in a subtransaction rolled back', '[] false 0',
  '[' || coalesce(current_setting('app.merged_record_correction', true), 'unset') || '] '
  || identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
       pg_temp.facility_of(4), 'write_records', 'direct-care')::text
  || ' ' || pg_temp.correct(4, format('update ehr.prescriptions set status = ''on_hold'' where id = %L', pg_temp.id(12, 3)),
       null));
rollback to savepoint corrections;
-- A read does not read the setting.
select pg_temp.chart(4) as chart_unmarked, pg_temp.chart(7) as chart7_unmarked \gset
select pg_temp.mark(pg_temp.patient(1)::text);
select pg_temp.chart(4) as chart_marked_s1, pg_temp.chart(5) as chart5_marked_s1, pg_temp.chart(7) as chart7_marked_s1,
  identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
    pg_temp.facility_of(4), 'read_records', 'direct-care')::text as read_marked_s1 \gset
select pg_temp.mark(pg_temp.patient(2)::text);
select pg_temp.chart(4) as chart_marked_t \gset
select pg_temp.mark(null);
select pg_temp.expect('5p6 a read does not read the setting: member 4''s and member 7''s charts of S1 are the same unset, naming S1 '
    || 'and naming T; member 5 (S1''s grants ended) reads nothing of S1 with it naming S1',
  'encounters=1 recorded_allergies=1 prescriptions=1 diagnoses=1 vitals=1 lab_requests=1 | true true true true | '
  || 'encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0',
  :'chart_unmarked' || ' | ' || (:'chart_marked_s1' = :'chart_unmarked')::text || ' '
  || (:'chart_marked_t' = :'chart_unmarked')::text || ' ' || (:'chart7_marked_s1' = :'chart7_unmarked')::text || ' '
  || :'read_marked_s1' || ' | ' || :'chart5_marked_s1');
select pg_temp.expect('5q without the setting T''s write grant makes and changes nothing on S1: a new row naming S1 (42501) and an '
    || 'edit outside the five (a medicine''s instructions: 0 rows); ehr-api writes every new row on the chart patient',
  'ERR 42501 | 0', pg_temp.stray_writes(''));
rollback to savepoint corrections;
select pg_temp.expect('5q2 inside a correction (the setting names S1) the database answers T''s write basis for any row or field '
    || 'of S1: the setting guards against a write path not meant to reach a source, not against the runtime, and ehr-api''s '
    || 'command decides the change', '1 | 1', pg_temp.stray_writes(pg_temp.patient(1)::text));
rollback to savepoint corrections;
-- Defence only: a merge source never has an order route (ehr.send_order_route, V12, needs the patient's active app
-- account; 0174 refuses a source with an account, and no path clears account_id; an unknown record refuses a login),
-- so the route rows below are made by this fixture, not by any path a source can take. They show that if one existed,
-- the link would not change it (Q7): 0086's wrappers (lab.context_allows, pharmacy.context_allows, the work items'
-- lab.work_item_allows) OR the gate with the route's basis, and ehr.order_route_access_allows reads the route of the
-- row's own patient and never the gate, so neither the link nor the setting changes it. Owner SQL, triggers and keys
-- off: S1's new lab request at H routed to X's lab and accepted there (its work item, an accession and a completed
-- execution at X), and S1's prescription routed to X's pharmacy and accepted. Approve writes none of these rows (it
-- writes identity tables only), so writing them now is the same as writing them before it.
savepoint routed;
-- The route access control on, and readable by its reader, platform.control_enabled (the owner's definer function,
-- on a table whose forced row-level security admits platform readers only), as the order-route suites make it where
-- the owner does not bypass row-level security.
do $$
begin
  if not (select role_row.rolsuper or role_row.rolbypassrls from pg_proc proc
            join pg_roles role_row on role_row.oid = proc.proowner
           where proc.oid = 'platform.control_enabled(text)'::regprocedure) then
    alter table platform.control_settings no force row level security;
  end if;
end $$;
set local session_replication_role = replica;
update platform.control_settings set enabled = true where control_key = 'cross_facility_route_access_enabled';
insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  test_code_system, test_code, test_display, status)
values (pg_temp.id(12, 9), pg_temp.id(9, 1), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), 'local', 'FBC', 'Fictional count', 'active');
insert into ehr.order_routes (id, kind, patient_id, ordering_organization_id, ordering_facility_id, source_lab_request_id,
  source_prescription_id, source_encounter_id, source_order_version, receiving_organization_id, receiving_facility_id,
  state, sent_by_account_id, sent_by_membership_id, created_at, respond_by, patient_agreement, attestation_text_version,
  attested_by_name, attested_receiving_facility_name, orderer_account_id, orderer_membership_id, orderer_name,
  test_code_system, test_code, test_display, priority, requested_at, medication_display, frequency, instructions,
  prescribed_at, accepted_at, accepted_by_account_id, accepted_by_membership_id, accept_idempotency_key,
  accept_request_sha256, lab_work_item_id, pharmacy_work_item_id, writes_end_at, access_ends_at, idempotency_key,
  request_sha256, correlation_id)
select route.id, route.kind, pg_temp.patient(1), 'e2080000-0000-4000-8000-000000000001',
  'e2081000-0000-4000-8000-000000000001', route.lab_request, route.prescription, pg_temp.id(9, 1), 1,
  'e2080000-0000-4000-8000-000000000002', 'e2081000-0000-4000-8000-000000000002', 'accepted', pg_temp.id(2, 4),
  pg_temp.id(4, 4), reading.at - interval '1 day', reading.at - interval '1 day' + interval '168 hours', 'clinician_attested',
  route.kind || '-attestation-v1', 'Merge Link Member 4', 'Merge Link Other', pg_temp.id(2, 4), pg_temp.id(4, 4),
  'Merge Link Member 4', route.test_system, route.test_code, route.test_display, route.priority, route.requested_at,
  route.medication, route.frequency, route.instructions, route.prescribed_at, reading.at - interval '1 hour',
  pg_temp.id(2, route.receiver), pg_temp.id(4, route.receiver), 'merge-link-route-accept-' || route.label,
  repeat('a', 64), route.lab_item, route.pharmacy_item, reading.at + interval '29 days', reading.at + interval '30 days',
  'merge-link-route-send-' || route.label, repeat('a', 64), 'merge-link-route-' || route.label
  from (select clock_timestamp() as at) reading,
  lateral (values
    (pg_temp.id(14, 7), 'lab_request', pg_temp.id(12, 9), null::uuid, 'local', 'FBC', 'Fictional count', 'routine',
     reading.at - interval '1 day', null, null, null, null::timestamptz, 11, pg_temp.id(14, 8), null::uuid, 'lab0001'),
    (pg_temp.id(14, 10), 'prescription', null::uuid, pg_temp.id(12, 3), null, null, null, null, null::timestamptz,
     'Amoxicillin 500 mg capsule', 'three times daily', 'After food', reading.at - interval '1 day', 12, null::uuid,
     pg_temp.id(14, 11), 'rx000001')
  ) route(id, kind, lab_request, prescription, test_system, test_code, test_display, priority, requested_at, medication,
          frequency, instructions, prescribed_at, receiver, lab_item, pharmacy_item, label);
select pg_temp.lab_item(8, pg_temp.id(12, 9), pg_temp.id(14, 7));
insert into lab.accessions (id, work_item_id, patient_id, facility_id, priority, created_by, created_by_membership_id,
  idempotency_key, request_sha256, correlation_id)
values (pg_temp.id(14, 12), pg_temp.id(14, 8), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000002', 'routine',
  pg_temp.id(2, 11), pg_temp.id(4, 11), 'merge-link-accession-0012', repeat('a', 64), 'merge-link-accession');
insert into lab.test_executions (id, accession_id, specimen_id, requested_test_id, patient_id, facility_id, status,
  started_by, started_by_membership_id, started_at, completed_by, completed_by_membership_id, completed_at,
  idempotency_key, request_sha256, correlation_id, row_version)
values (pg_temp.id(14, 13), pg_temp.id(14, 12), pg_temp.id(14, 14), pg_temp.id(14, 15), pg_temp.patient(1),
  'e2081000-0000-4000-8000-000000000002', 'completed', pg_temp.id(2, 11), pg_temp.id(4, 11), clock_timestamp(),
  pg_temp.id(2, 11), pg_temp.id(4, 11), clock_timestamp(), 'merge-link-execution-0013', repeat('a', 64),
  'merge-link-execution', 2);
set local session_replication_role = origin;
-- X's lab member's result for S1's routed request, as lab-api writes it (the Lab runtime, member 11 at X).
create function pg_temp.routed_result(n integer) returns text language sql as $f$
  select left(pg_temp.as_role('hid_lab_api_runtime', 11, 'direct-care',
    format('with made as (insert into lab.results (id, execution_id, patient_id, facility_id, created_by, '
      || 'created_by_membership_id) values (%L, %L, %L, %L, %L, %L) returning 1) select count(*)::text from made',
      pg_temp.id(14, n), pg_temp.id(14, 13), pg_temp.patient(1), pg_temp.facility_of(11), pg_temp.id(2, 11),
      pg_temp.id(4, 11))), 9);
$f$;
savepoint routed_result;
select pg_temp.expect('5r (defence, a fixture route) X''s lab (member 11, no grant) writes its result for S1''s routed request, on the route: '
    || 'the gate false, the lab wrapper and the work item''s true, the result made', 'false true true 1',
  identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-11', pg_temp.id(4, 11),
    pg_temp.facility_of(11), 'write_records', 'direct-care')::text
  || ' ' || pg_temp.as_role('hid_lab_api_runtime', 11, 'direct-care',
    format('select lab.context_allows(%L, %L, ''write_records'')::text || '' '' || '
      || 'lab.work_item_allows(%L, %L, %L, ''write_records'')::text', pg_temp.patient(1), pg_temp.facility_of(11),
      pg_temp.patient(1), pg_temp.facility_of(11), pg_temp.id(14, 7)))
  || ' ' || pg_temp.routed_result(16));
rollback to savepoint routed_result;
select pg_temp.mark(pg_temp.patient(1)::text);
select pg_temp.expect('5r1 ... the same with the setting naming S1 (it opens nothing for a member with no basis on T)',
  'false 1',
  identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-11', pg_temp.id(4, 11),
    pg_temp.facility_of(11), 'write_records', 'direct-care')::text || ' ' || pg_temp.routed_result(16));
rollback to savepoint routed_result;
select pg_temp.expect('5r2 X''s pharmacy (member 12, no grant) on S1''s prescription routed there: the gate false, the pharmacy '
    || 'wrapper (its dispensing''s insert policy) true', 'false true',
  identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-12', pg_temp.id(4, 12),
    pg_temp.facility_of(12), 'write_records', 'direct-care')::text
  || ' ' || pg_temp.as_role('hid_pharmacy_api_runtime', 12, 'direct-care',
    format('select pharmacy.context_allows(%L, %L, ''write_records'')::text', pg_temp.patient(1), pg_temp.facility_of(12))));
set local session_replication_role = replica;
update ehr.order_routes set writes_end_at = clock_timestamp() - interval '1 minute' where id in (pg_temp.id(14, 7), pg_temp.id(14, 10));
set local session_replication_role = origin;
select pg_temp.expect('5r3 ... the route is what admits them: with its writes ended, the result is refused (42501) and the pharmacy '
    || 'wrapper false', 'ERR 42501 | false',
  pg_temp.routed_result(16)
  || ' | ' || pg_temp.as_role('hid_pharmacy_api_runtime', 12, 'direct-care',
    format('select pharmacy.context_allows(%L, %L, ''write_records'')::text', pg_temp.patient(1), pg_temp.facility_of(12))));
rollback to savepoint routed;
select pg_temp.expect('5f member 5 (only S1''s grants, now ended) reads nothing of S1', 'encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0',
  pg_temp.chart(5));
savepoint source_grant;
update identity.consent_grants set status = 'active', revoked_at = null, revoked_by = null, revoked_reason = null
 where id = pg_temp.id(10, 2);
select pg_temp.expect('5g a grant on the source alone (made active again here) reads nothing through the link', 'encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0',
  pg_temp.chart(5));
update identity.consent_grants set status = 'active', revoked_at = null, revoked_by = null, revoked_reason = null
 where id = pg_temp.id(10, 3);
select pg_temp.mark(pg_temp.patient(1)::text);
select pg_temp.expect('5g2 ... nor writes (F1: its own-facility write grant, as one made while approve ran), with the setting naming '
    || 'S1: the gate, a new row, a correction', 'false false | ERR 42501 | 0',
  identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-5', pg_temp.id(4, 5),
    pg_temp.facility_of(5), 'write_records', 'direct-care')::text
  || ' ' || identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-5', pg_temp.id(4, 5),
    pg_temp.facility_of(5), 'read_records', 'direct-care')::text
  || ' | ' || left(pg_temp.as_role('hid_ehr_api_runtime', 5, 'direct-care',
    format('insert into ehr.recorded_allergies (patient_id, facility_id, created_by, created_by_membership_id, substance, '
      || 'severity) values (%L, %L, %L, %L, ''Fictional substance'', ''mild'')', pg_temp.patient(1), pg_temp.facility_of(5),
      pg_temp.id(2, 5), pg_temp.id(4, 5))), 9)
  || ' | ' || pg_temp.correct(5, format('update ehr.prescriptions set status = ''on_hold'' where id = %L', pg_temp.id(12, 3)),
       pg_temp.patient(1)::text));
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
select pg_temp.mark(pg_temp.patient(1)::text);
select pg_temp.expect('5j2 ... and from T''s records-processing cover (F3: healthcare operations; the write with the setting naming '
    || 'S1); T''s own rows stay',
  'false false | encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0 | true 1',
  identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
    pg_temp.facility_of(4), 'read_records', 'healthcare-operations')::text
  || ' ' || identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
    pg_temp.facility_of(4), 'write_records', 'healthcare-operations')::text
  || ' | ' || pg_temp.chart(4, 'healthcare-operations')
  || ' | ' || identity.has_active_consent_grant(pg_temp.patient(2), 'synthetic:merge-link:member-4', pg_temp.id(4, 4),
    pg_temp.facility_of(4), 'read_records', 'healthcare-operations')::text
  || ' ' || pg_temp.seen(4, 'ehr.encounters', pg_temp.patient(2), 'healthcare-operations'));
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

-- Q10 A (owner, 1 December 2026, hid-system#258 7328240646): "after approve, the facility's own lab and pharmacy keep
-- working on their existing items for the merged record; no new items on it." 0175 L9: 0133's two own-work tests (the
-- row's half of every staff_own_work_* policy: identity.lab_work_patient_allows, identity.pharmacy_work_patient_allows)
-- accept a live merge source where they accept an active patient; every other rule is 0133's.
-- The fixture, as lab-api and pharmacy-api wrote it before approve (owner SQL, replica mode; approve writes none of
-- these rows, and its care check passes them: 3p, own lab work whose request is completed; 3s, own pharmacy items
-- dispensed): H's lab (member 9; member 13, a second lab member, made here) took in S1's glucose request, accessioned
-- it and collected the sample, and the doctor then completed the request before the sample was received (the
-- stranded case: lab_work reads the request's status); H's pharmacy (member 10) holds S1's amoxicillin (12-3),
-- dispensed two days ago, and a metformin prescription with two refills of 30 days each (12-11), first filled 40 days
-- ago. None of them holds a grant. T has own lab and pharmacy work at H too (listed).
savepoint q10;
set local session_replication_role = replica;
insert into auth.accounts (id, subject, email, display_name, status)
values (pg_temp.id(2, 13), 'synthetic:merge-link:member-13', 'member13@merge-link.invalid', 'Merge Link Member 13', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
values (pg_temp.id(3, 13), pg_temp.id(2, 13), 'Merge Link Member 13', 'member13@merge-link.invalid', 'verified', 'lab');
insert into identity.staff_facility_memberships
  (id, staff_id, account_id, organization_id, facility_id, membership_role, app_role, is_primary, active)
values (pg_temp.id(4, 13), pg_temp.id(3, 13), pg_temp.id(2, 13), 'e2080000-0000-4000-8000-000000000001',
  pg_temp.facility_of(13), 'lab', 'lab', true, true);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
values (pg_temp.id(5, 13), pg_temp.id(2, 13), 'lab', 'facility', pg_temp.id(4, 13), pg_temp.facility_of(13),
  'Merge link suite member');
insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  test_code_system, test_code, test_display, status)
values (pg_temp.id(12, 10), pg_temp.id(9, 1), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), 'local', 'GLU', 'Fictional glucose', 'completed'),
       (pg_temp.id(12, 13), pg_temp.id(9, 3), pg_temp.patient(2), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), 'local', 'FBC', 'Fictional count', 'active');
select pg_temp.lab_item(20, pg_temp.id(12, 10));
insert into lab.work_item_requested_tests (id, work_item_id, facility_id, patient_id, ordinal, code_system, code, name)
values (pg_temp.id(14, 21), pg_temp.id(14, 20), 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(1), 1, 'local',
  'GLU', 'Fictional glucose');
insert into lab.accessions (id, work_item_id, patient_id, facility_id, priority, created_by, created_by_membership_id,
  idempotency_key, request_sha256, correlation_id)
values (pg_temp.id(14, 22), pg_temp.id(14, 20), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000001', 'routine',
  pg_temp.id(2, 9), pg_temp.id(4, 9), 'merge-link-accession-0022', repeat('c', 64), 'merge-link-q10');
insert into lab.specimen_requirements (id, accession_id, patient_id, facility_id, ordinal, specimen_type)
values (pg_temp.id(14, 23), pg_temp.id(14, 22), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000001', 1, 'blood');
insert into lab.specimens (id, requirement_id, accession_id, patient_id, facility_id, specimen_type, status, collected_at,
  collected_by, collected_by_membership_id, row_version)
values (pg_temp.id(14, 24), pg_temp.id(14, 23), pg_temp.id(14, 22), pg_temp.patient(1),
  'e2081000-0000-4000-8000-000000000001', 'blood', 'collected', clock_timestamp() - interval '3 hours', pg_temp.id(2, 9),
  pg_temp.id(4, 9), 2);
insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  medication_display, frequency, instructions, status, refills_allowed, duration_value, duration_unit)
values (pg_temp.id(12, 11), pg_temp.id(9, 1), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), 'Metformin 500 mg tablet', 'twice daily', 'With food', 'active', 2, 30, 'day'),
       (pg_temp.id(12, 12), pg_temp.id(9, 1), pg_temp.patient(1), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), 'Paracetamol 500 mg tablet', 'when needed', 'Up to four a day', 'active', null, null, null),
       (pg_temp.id(12, 14), pg_temp.id(9, 3), pg_temp.patient(2), 'e2081000-0000-4000-8000-000000000001', pg_temp.id(2, 4),
  pg_temp.id(4, 4), 'Paracetamol 500 mg tablet', 'when needed', 'Up to four a day', 'active', null, null, null);
-- An own pharmacy item as pharmacy-api's acceptance writes it (0133's ENABLE ALWAYS triggers claim the prescription and
-- list the patient), and its first fill.
insert into pharmacy.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_prescription_id,
  source_ehr_prescription_version, source_encounter_id, source_status, medication_code_system, medication_code,
  medication_display, dose_quantity, dose_unit, route_code, frequency, instructions, starts_on, ends_on, prescribed_by,
  prescribed_at, accepted_by, accepted_by_membership_id, acceptance_reason, idempotency_key, request_sha256,
  correlation_id)
select pg_temp.id(14, item.n), source.patient_id, source.facility_id, source.facility_id, source.id, source.row_version,
  source.encounter_id, 'active', source.medication_code_system, source.medication_code, source.medication_display,
  source.dose_quantity, source.dose_unit, source.route_code, source.frequency, source.instructions, source.starts_on,
  source.ends_on, source.created_by, source.created_at, pg_temp.id(2, 10), pg_temp.id(4, 10), 'Accepted by the pharmacist',
  'merge-link-rx-item-' || lpad(item.n::text, 4, '0'), repeat('b', 64), 'merge-link-q10'
  from (values (30, pg_temp.id(12, 3)), (32, pg_temp.id(12, 11))) item(n, prescription)
  join ehr.prescriptions source on source.id = item.prescription;
insert into pharmacy.dispensings (id, work_item_id, work_item_version, patient_id, facility_id, medication_code_system,
  medication_code, medication_display, quantity_dispensed, quantity_unit, dispensed_by, dispensed_by_membership_id,
  dispensed_at, reason, idempotency_key, request_sha256, correlation_id, fill_number)
select pg_temp.id(14, fill.n), item.id, 1, item.patient_id, item.facility_id, item.medication_code_system,
  item.medication_code, item.medication_display, 21, 'tablet', pg_temp.id(2, 10), pg_temp.id(4, 10),
  clock_timestamp() - fill.ago, 'Dispensed to the patient', 'merge-link-dispense-' || lpad(fill.n::text, 4, '0'),
  repeat('d', 64), 'merge-link-q10', 1
  from (values (31, pg_temp.id(14, 30), interval '2 days'), (33, pg_temp.id(14, 32), interval '40 days')) fill(n, item_id, ago)
  join pharmacy.work_items item on item.id = fill.item_id;
insert into identity.own_work_patients (kind, facility_id, patient_id, work_item_id)
values ('lab', 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(2), pg_temp.id(14, 19)),
       ('pharmacy', 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(2), pg_temp.id(14, 39));
set local session_replication_role = origin;
-- The new lab-api, pharmacy-api and ehr-api images set this in every staff transaction (0133 D13).
select set_config('app.own_facility_work', '0133', true);
-- One statement as the Lab or Pharmacy runtime in a member's context (direct care): its single text answer, or
-- 'ERR <sqlstate> <message>'; a write's rows ('rows=N'), RETURNING 1 so the new row must pass the read policies too, as
-- the services' RETURNING does.
create function pg_temp.lab(member integer, statement text) returns text language sql as $f$
  select pg_temp.as_role('hid_lab_api_runtime', member, 'direct-care', statement);
$f$;
create function pg_temp.rx(member integer, statement text) returns text language sql as $f$
  select pg_temp.as_role('hid_pharmacy_api_runtime', member, 'direct-care', statement);
$f$;
create function pg_temp.wrote(role_name text, member integer, statement text) returns text language sql as $f$
  select pg_temp.as_role(role_name, member, 'direct-care',
    'with written as (' || statement || ' returning 1) select ''rows='' || count(*) from written');
$f$;
-- The two own-work tests for S1 and T at H as the member's session asks them (its session's half given).
create function pg_temp.own_work_tests(member integer, action text default 'write_records') returns text language sql as $f$
  select concat_ws(' ',
    'lab S1', pg_temp.as_role('hid_lab_api_runtime', member, 'direct-care', format('select coalesce(identity.lab_work_patient_allows('
      || 'identity.facility_work_session_membership(''lab''), %L, %L, %L), false)::text', pg_temp.patient(1),
      pg_temp.facility_of(member), action)),
    'T', pg_temp.as_role('hid_lab_api_runtime', member, 'direct-care', format('select coalesce(identity.lab_work_patient_allows('
      || 'identity.facility_work_session_membership(''lab''), %L, %L, %L), false)::text', pg_temp.patient(2),
      pg_temp.facility_of(member), action)),
    '| pharmacy S1', pg_temp.as_role('hid_pharmacy_api_runtime', member, 'direct-care',
      format('select coalesce(identity.pharmacy_work_patient_allows(identity.facility_work_session_membership(''pharmacy''), '
      || '%L, %L, %L), false)::text', pg_temp.patient(1), pg_temp.facility_of(member), action)),
    'T', pg_temp.as_role('hid_pharmacy_api_runtime', member, 'direct-care',
      format('select coalesce(identity.pharmacy_work_patient_allows(identity.facility_work_session_membership(''pharmacy''), '
      || '%L, %L, %L), false)::text', pg_temp.patient(2), pg_temp.facility_of(member), action)));
$f$;
select pg_temp.expect('5s S1 is merged (a live link); H''s own lab (member 9) and pharmacy (member 10), without a grant, keep '
    || 'their own-work basis on S1 at H, as on T (0175 L9, Q10 A)',
  'merged merged v2 | lab S1 true T true | pharmacy S1 false T false | lab S1 false T false | pharmacy S1 true T true',
  (select patient.status || ' ' || pg_temp.merge_state(:'m1') from identity.patients patient where patient.id = pg_temp.patient(1))
  || ' | ' || split_part(pg_temp.own_work_tests(9), ' | ', 1) || ' | ' || split_part(pg_temp.own_work_tests(9), ' | ', 2)
  || ' | ' || split_part(pg_temp.own_work_tests(10), ' | ', 1) || ' | ' || split_part(pg_temp.own_work_tests(10), ' | ', 2));
select pg_temp.expect('5s1 H''s own lab still sees S1''s item in its work list, with its collected sample, its card, its basis '
    || '(own-work) and what it may write (lab-api''s reads)',
  'items 1 | accessions 1 | specimens collected:2 | card Kunle Afolabi | basis own-work | specimen write own-work',
  pg_temp.lab(9, format('select concat_ws('' | '', ''items '' || (select count(*) from lab.work_items where patient_id = %1$L), '
    || '''accessions '' || (select count(*) from lab.accessions where patient_id = %1$L), '
    || '''specimens '' || (select string_agg(status || '':'' || row_version, '','') from lab.specimens where patient_id = %1$L), '
    || '''card '' || (select string_agg(card.patient_full_name, '','') from lab.work_item_patient_cards(array[%2$L]::uuid[]) card), '
    || '''basis '' || (select string_agg(item.basis, '','') from lab.own_work_item_bases(array[%2$L]::uuid[]) item), '
    || '''specimen write '' || (select string_agg(access.basis, '','') from lab.own_work_access_for(''specimen'', %3$L, '
    || '''write_records'') access))', pg_temp.patient(1), pg_temp.id(14, 20), pg_temp.id(14, 24))));
-- lab-api's own statements (LabAccessionsService, LabExecutionsService) on the stranded sample: receive it, start and
-- complete the test, enter a result (member 9), check it (member 13: a result is checked by another person) and release
-- it (member 9); then correct the released result (lab.result.revise-released, which the lab role holds), check and
-- release the correction.
create function pg_temp.q10_lab(step text) returns text language sql as $f$
  select case step
    when 'receive' then format($i$update lab.specimens set status = 'received', received_at = clock_timestamp(),
      received_by = %1$L, received_by_membership_id = %2$L, receipt_condition = null, row_version = row_version + 1
      where id = %3$L and accession_id = %4$L and facility_id = %5$L and row_version = 2$i$, pg_temp.id(2, 9),
      pg_temp.id(4, 9), pg_temp.id(14, 24), pg_temp.id(14, 22), pg_temp.facility_of(9))
    when 'receive key' then format($i$insert into lab.specimen_command_idempotency (facility_id, patient_id, actor_id,
      idempotency_key, operation, specimen_id, request_sha256, result_version) values (%1$L, %2$L, %3$L,
      'merge-link-receive-0024', 'receive', %4$L, repeat('a', 64), 3)$i$, pg_temp.facility_of(9), pg_temp.patient(1),
      pg_temp.id(2, 9), pg_temp.id(14, 24))
    when 'receive event' then format($i$insert into lab.specimen_events (specimen_id, accession_id, patient_id,
      facility_id, event_version, event_type, actor_id, actor_membership_id, reason, correlation_id) values (%1$L, %2$L,
      %3$L, %4$L, 3, 'specimen_received', %5$L, %6$L, 'Received after the merge', current_setting('app.correlation_id'))$i$,
      pg_temp.id(14, 24), pg_temp.id(14, 22), pg_temp.patient(1), pg_temp.facility_of(9), pg_temp.id(2, 9), pg_temp.id(4, 9))
    when 'start' then format($i$insert into lab.test_executions (id, accession_id, specimen_id, requested_test_id,
      patient_id, facility_id, method, started_by, started_by_membership_id, started_at, idempotency_key, request_sha256,
      correlation_id) values (%1$L, %2$L, %3$L, %4$L, %5$L, %6$L, null, %7$L, %8$L, clock_timestamp(),
      'merge-link-start-0025', repeat('f', 64), current_setting('app.correlation_id'))$i$, pg_temp.id(14, 25),
      pg_temp.id(14, 22), pg_temp.id(14, 24), pg_temp.id(14, 21), pg_temp.patient(1), pg_temp.facility_of(9),
      pg_temp.id(2, 9), pg_temp.id(4, 9))
    when 'complete' then format($i$update lab.test_executions set status = 'completed', completed_at = clock_timestamp(),
      completed_by = %1$L, completed_by_membership_id = %2$L, completion_notes = null,
      completed_idempotency_key = 'merge-link-complete-0025', completed_request_sha256 = repeat('f', 64),
      row_version = row_version + 1 where id = %3$L and status = 'in_progress' and row_version = 1$i$, pg_temp.id(2, 9),
      pg_temp.id(4, 9), pg_temp.id(14, 25))
    when 'result' then format($i$insert into lab.results (id, execution_id, patient_id, facility_id, created_by,
      created_by_membership_id) values (%1$L, %2$L, %3$L, %4$L, %5$L, %6$L)$i$, pg_temp.id(14, 26), pg_temp.id(14, 25),
      pg_temp.patient(1), pg_temp.facility_of(9), pg_temp.id(2, 9), pg_temp.id(4, 9))
    when 'revision 1' then format($i$insert into lab.result_revisions (result_id, execution_id, patient_id, facility_id,
      version, result_type, numeric_value, text_value, unit, reference_range, abnormal_flag, entered_by,
      entered_by_membership_id, correction_reason, idempotency_key, request_sha256, correlation_id, revision_kind,
      supersedes_version) values (%1$L, %2$L, %3$L, %4$L, 1, 'numeric', 11.2, null, 'mmol/L', '3.9-5.5', 'high', %5$L,
      %6$L, null, 'merge-link-result-0026', repeat('9', 64), current_setting('app.correlation_id'), 'original', null)$i$,
      pg_temp.id(14, 26), pg_temp.id(14, 25), pg_temp.patient(1), pg_temp.facility_of(9), pg_temp.id(2, 9),
      pg_temp.id(4, 9))
    when 'correct' then format($i$update lab.results set current_version = current_version + 1
      where id = %1$L and execution_id = %2$L and current_version = 1
        and (not exists (select 1 from lab.result_releases where result_id = %1$L and result_version = 1) or true)$i$,
      pg_temp.id(14, 26), pg_temp.id(14, 25))
    when 'revision 2' then format($i$insert into lab.result_revisions (result_id, execution_id, patient_id, facility_id,
      version, result_type, numeric_value, text_value, unit, reference_range, abnormal_flag, entered_by,
      entered_by_membership_id, correction_reason, idempotency_key, request_sha256, correlation_id, revision_kind,
      supersedes_version) values (%1$L, %2$L, %3$L, %4$L, 2, 'numeric', 6.1, null, 'mmol/L', '3.9-5.5', 'high', %5$L,
      %6$L, 'Haemolysed sample, read again', 'merge-link-result-0027', repeat('9', 64),
      current_setting('app.correlation_id'), 'correction', 1)$i$, pg_temp.id(14, 26), pg_temp.id(14, 25),
      pg_temp.patient(1), pg_temp.facility_of(9), pg_temp.id(2, 9), pg_temp.id(4, 9))
  end;
$f$;
create function pg_temp.q10_result_event(version integer, event_type text) returns text language sql as $f$
  select format($i$insert into lab.result_events (result_id, execution_id, patient_id, facility_id, event_version,
    event_type, actor_id, actor_membership_id, reason, correlation_id) values (%1$L, %2$L, %3$L, %4$L, %5$s, %6$L, %7$L,
    %8$L, 'Own work after the merge', current_setting('app.correlation_id'))$i$, pg_temp.id(14, 26), pg_temp.id(14, 25),
    pg_temp.patient(1), pg_temp.facility_of(9), version, event_type, pg_temp.id(2, 9), pg_temp.id(4, 9));
$f$;
create function pg_temp.q10_execution_event(version integer, event_type text) returns text language sql as $f$
  select format($i$insert into lab.execution_events (execution_id, patient_id, facility_id, event_version, event_type,
    actor_id, actor_membership_id, reason, correlation_id) values (%1$L, %2$L, %3$L, %4$s, %5$L, %6$L, %7$L,
    'Own work after the merge', current_setting('app.correlation_id'))$i$, pg_temp.id(14, 25), pg_temp.patient(1),
    pg_temp.facility_of(9), version, event_type, pg_temp.id(2, 9), pg_temp.id(4, 9));
$f$;
-- A check (member) or a release (member) of a result version, as LabExecutionsService.govern writes them.
create function pg_temp.q10_govern(operation text, member integer, version integer) returns text language sql as $f$
  select case operation
    when 'verify' then format($i$insert into lab.result_verifications (result_id, execution_id, patient_id, facility_id,
      result_version, verified_by, verified_by_membership_id, verified_at, reason, idempotency_key, request_sha256,
      correlation_id) values (%1$L, %2$L, %3$L, %4$L, %5$s, %6$L, %7$L, clock_timestamp(), 'Checked after the merge',
      'merge-link-verify-' || %5$s, repeat('8', 64), current_setting('app.correlation_id'))$i$, pg_temp.id(14, 26),
      pg_temp.id(14, 25), pg_temp.patient(1), pg_temp.facility_of(9), version, pg_temp.id(2, member), pg_temp.id(4, member))
    else format($i$insert into lab.result_releases (verification_id, result_id, execution_id, patient_id, facility_id,
      result_version, released_by, released_by_membership_id, released_at, reason, idempotency_key, request_sha256,
      correlation_id) select verification.id, %1$L, %2$L, %3$L, %4$L, %5$s, %6$L, %7$L, clock_timestamp(),
      'Released after the merge', 'merge-link-release-' || %5$s, repeat('7', 64), current_setting('app.correlation_id')
      from lab.result_verifications verification where verification.result_id = %1$L and verification.result_version = %5$s$i$,
      pg_temp.id(14, 26), pg_temp.id(14, 25), pg_temp.patient(1), pg_temp.facility_of(9), version, pg_temp.id(2, member),
      pg_temp.id(4, member)) end;
$f$;
select pg_temp.expect('5s2 the stranded sample: H''s own lab receives it (the update, its command key, its event), starts '
    || 'and completes the test, enters a result; another lab member checks it, and it is released',
  'rows=1 rows=1 rows=1 | rows=1 rows=1 rows=1 rows=1 | rows=1 rows=1 rows=1 | rows=1 rows=1',
  concat_ws(' ', pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_lab('receive')),
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_lab('receive key')),
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_lab('receive event')), '|',
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_lab('start')),
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_execution_event(1, 'execution_started')),
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_lab('complete')),
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_execution_event(2, 'execution_completed')), '|',
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_lab('result')),
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_lab('revision 1')),
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_result_event(1, 'result_entered')), '|',
    pg_temp.wrote('hid_lab_api_runtime', 13, pg_temp.q10_govern('verify', 13, 1)),
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_govern('release', 9, 1))));
select pg_temp.expect('5s3 ... and corrects the released result (a new version), which is checked and released in turn',
  'rows=1 rows=1 rows=1 | rows=1 rows=1',
  concat_ws(' ', pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_lab('correct')),
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_lab('revision 2')),
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_result_event(2, 'result_corrected')), '|',
    pg_temp.wrote('hid_lab_api_runtime', 13, pg_temp.q10_govern('verify', 13, 2)),
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_govern('release', 9, 2))));
select pg_temp.expect('5s4 the kept record''s chart (member 4, T''s grant, as the Lab runtime through identity.patient_record_ids) '
    || 'reads the corrected result through the link: both releases, the current version and its value',
  'releases 1,2 | current 2 6.1 correction',
  pg_temp.lab(4, format('select ''releases '' || (select string_agg(release.result_version::text, '','' '
    || 'order by release.result_version) from lab.result_releases release where release.patient_id = '
    || 'any((select identity.patient_record_ids(%1$L::uuid))::uuid[])) || '' | current '' || (select result_row.current_version '
    || '|| '' '' || revision.numeric_value || '' '' || revision.revision_kind from lab.results result_row join '
    || 'lab.result_revisions revision on revision.result_id = result_row.id and revision.version = result_row.current_version '
    || 'where result_row.patient_id = any((select identity.patient_record_ids(%1$L::uuid))::uuid[]))', pg_temp.patient(2))));
select pg_temp.expect('5s4b (MR-ALR, Q9, S3) the result released after approve and its correction reach their requester '
    || '(the notice triggers'' own-work notices to the item''s requested_by, member 4), who reads the kept record: the list '
    || 'names T, from the merged record, not S1',
  'lab_result_corrected false ' || pg_temp.patient(2) || ' Kunle Afolabi-Ade KC3D Fictional glucose merged true | '
  || 'lab_result_ready false ' || pg_temp.patient(2) || ' Kunle Afolabi-Ade KC3D Fictional glucose merged true',
  pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care', format('select string_agg(concat_ws('' '', listing.kind, '
    || 'listing.access_ended::text, listing.patient_id, listing.full_name, listing.health_id_last4, listing.display, '
    || '''merged '' || listing.from_merged_record::text), '' | '' '
    || 'order by listing.kind) from ehr.list_order_notices(''all'', null, null, null, 50) listing '
    || 'where listing.order_id = %L', pg_temp.id(12, 10))));
select pg_temp.expect('5s4c (S3) approve''s replay now lists S1''s own orders that can still send a notice, each with its '
    || 'requester (member 4): the stranded lab item and the two pharmacy items',
  'lab ' || pg_temp.id(12, 10) || ' ' || pg_temp.id(14, 20) || ' e2081000-0000-4000-8000-000000000001 ' || pg_temp.id(2, 4)
  || ' | pharmacy ' || pg_temp.id(12, 3) || ' ' || pg_temp.id(14, 30) || ' e2081000-0000-4000-8000-000000000001 '
  || pg_temp.id(2, 4) || ' | pharmacy ' || pg_temp.id(12, 11) || ' ' || pg_temp.id(14, 32)
  || ' e2081000-0000-4000-8000-000000000001 ' || pg_temp.id(2, 4) || ' | 3',
  (select pg_temp.orders_in_work(answer -> 'rows' -> 0 -> 'merge' -> 'ordersInWork') || ' | '
          || (answer -> 'rows' -> 0 -> 'merge' ->> 'ordersInWorkCount')
     from pg_temp.approve(2, :'m1', 1, 'm1') answer));
select pg_temp.expect('5s5 H''s own pharmacy (member 10) still sees S1''s two items and their fills, their basis, and the '
    || 'metformin''s refill open (pharmacy-api''s reads)',
  'items 2 | fills 2 | states own-work,own-work | refill open 1 of 2, 1 recorded | dispensing write own-work',
  pg_temp.rx(10, format('select concat_ws('' | '', ''items '' || (select count(*) from pharmacy.work_items where patient_id = %1$L), '
    || '''fills '' || (select count(*) from pharmacy.dispensings where patient_id = %1$L), '
    || '''states '' || (select string_agg(state.basis, '','' order by state.work_item_id) from '
    || 'pharmacy.own_work_item_states(array[%2$L, %3$L]::uuid[]) state), '
    || '''refill '' || (select case when refill.refill_open then ''open'' else ''closed '' || refill.closed_reason end '
    || '|| '' '' || (refill.fills_recorded) || '' of '' || refill.refills_allowed || '', '' || refill.fills_recorded '
    || '|| '' recorded'' from pharmacy.work_item_refills(array[%3$L]::uuid[]) refill), '
    || '''dispensing write '' || (select string_agg(access.basis, '','') from pharmacy.own_work_access_for(''dispensing'', '
    || '%4$L, ''write_records'') access))', pg_temp.patient(1), pg_temp.id(14, 30), pg_temp.id(14, 32), pg_temp.id(14, 31))));
-- pharmacy-api's own statements: the reversal of the amoxicillin's dispensing, and the metformin's second fill.
select concat_ws(' ', pg_temp.wrote('hid_pharmacy_api_runtime', 10, format($i$insert into pharmacy.dispensing_reversals (id,
      dispensing_id, dispensing_version, work_item_id, patient_id, facility_id, reversed_by, reversed_by_membership_id,
      reason, idempotency_key, request_sha256, correlation_id) values (gen_random_uuid(), %1$L, 1, %2$L, %3$L, %4$L, %5$L,
      %6$L, 'Dispensed in error, returned', 'merge-link-reverse-0031', repeat('e', 64),
      current_setting('app.correlation_id'))$i$, pg_temp.id(14, 31), pg_temp.id(14, 30), pg_temp.patient(1),
      pg_temp.facility_of(10), pg_temp.id(2, 10), pg_temp.id(4, 10))),
    pg_temp.wrote('hid_pharmacy_api_runtime', 10, format($i$insert into pharmacy.dispensings (id, work_item_id,
      work_item_version, patient_id, facility_id, medication_code_system, medication_code, medication_display,
      quantity_dispensed, quantity_unit, dispensed_by, dispensed_by_membership_id, reason, idempotency_key,
      request_sha256, correlation_id, fill_number) select %4$L, item.id, 1, item.patient_id, item.facility_id,
      item.medication_code_system, item.medication_code, item.medication_display, 21, 'tablet', %2$L, %3$L,
      'Second fill', 'merge-link-dispense-0034', repeat('d', 64), current_setting('app.correlation_id'), 2
      from pharmacy.work_items item where item.id = %1$L$i$, pg_temp.id(14, 32), pg_temp.id(2, 10), pg_temp.id(4, 10),
      pg_temp.id(14, 34)))) as q10_dispensed \gset
select pg_temp.expect('5s6 ... reverses the amoxicillin''s dispensing and dispenses the metformin''s remaining refill (fill 2), '
    || 'with pharmacy-api''s statements; nothing else is claimed',
  'rows=1 rows=1 | reversed 1 | fills 1,2 | claims 2 dispensed',
  :'q10_dispensed'
  || ' | reversed ' || (select count(*) from pharmacy.dispensing_reversals where dispensing_id = pg_temp.id(14, 31))
  || ' | fills ' || (select string_agg(fill_number::text, ',' order by fill_number) from pharmacy.dispensings
                      where work_item_id = pg_temp.id(14, 32))
  || ' | claims ' || (select count(*) || ' ' || string_agg(distinct case when dispensed_at is null then 'live'
                                                                          else 'dispensed' end, ',')
                       from pharmacy.prescription_item_claims where work_item_id in (pg_temp.id(14, 30), pg_temp.id(14, 32))));
-- Nothing new on S1 (Q10 A: "no new items on it"). An item is made under the work items' insert policy (0086's
-- work_item_allows: the consent gate's write_records, or an order route), never the own-work tests; so even H's lab and
-- pharmacy members holding T's write grant (made here) make none on S1, and a claim (made with an item) and a listing
-- with it; on T they do. lab-api and pharmacy-api ask Identity first, which refuses a merged record.
create function pg_temp.q10_intake(request uuid) returns text language sql as $f$
  select format($i$insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id,
    source_ehr_order_version, source_encounter_id, status, priority, test_code_system, test_code, test_name,
    clinical_indication, requested_by, requested_at, accepted_by, accepted_by_membership_id, idempotency_key,
    request_sha256, correlation_id) values (gen_random_uuid(), %1$L, %2$L, %2$L, %3$L, %4$s, %5$L, 'accepted', %6$L, %7$L,
    %8$L, %9$L, %10$L, %11$L, %12$L, %13$L, %14$L, %15$L, repeat('a', 64), current_setting('app.correlation_id'))$i$,
    source.patient_id, source.facility_id, source.id, source.row_version, source.encounter_id, source.priority,
    source.test_code_system, source.test_code, source.test_display, source.clinical_information, source.created_by,
    source.created_at, pg_temp.id(2, 9), pg_temp.id(4, 9), 'ehr-lab-order:' || source.id || ':v' || source.row_version)
    from ehr.lab_requests source where source.id = request;
$f$;
create function pg_temp.q10_accept(prescription uuid) returns text language sql as $f$
  select format($i$insert into pharmacy.work_items (id, patient_id, facility_id, ordering_facility_id,
    source_ehr_prescription_id, source_ehr_prescription_version, source_encounter_id, source_status, medication_code_system,
    medication_code, medication_display, dose_quantity, dose_unit, route_code, frequency, instructions, starts_on, ends_on,
    prescribed_by, prescribed_at, accepted_by, accepted_by_membership_id, acceptance_reason, idempotency_key,
    request_sha256, correlation_id) values (gen_random_uuid(), %1$L, %2$L, %2$L, %3$L, %4$s, %5$L, 'active', %6$L, %7$L,
    %8$L, %9$L, %10$L, %11$L, %12$L, %13$L, %14$L, %15$L, %16$L, %17$L, %18$L, %19$L, 'Accepted by the pharmacist',
    %20$L, repeat('b', 64), current_setting('app.correlation_id'))$i$,
    source.patient_id, source.facility_id, source.id, source.row_version, source.encounter_id,
    source.medication_code_system, source.medication_code, source.medication_display, source.dose_quantity,
    source.dose_unit, source.route_code, source.frequency, source.instructions, source.starts_on, source.ends_on,
    source.created_by, source.created_at, pg_temp.id(2, 10), pg_temp.id(4, 10), 'merge-link-accept-' || source.id)
    from ehr.prescriptions source where source.id = prescription;
$f$;
-- A refusal, by the work items' insert policy (42501) or by their check (23514), which reads the source as the
-- check's owner: an owner held by row-level security finds no prescription it may lock outside a correction.
create function pg_temp.q10_refused(answer text) returns text language sql immutable as $f$
  select case when answer ~ '^ERR (42501|23514) ' then 'refused' else answer end;
$f$;
create function pg_temp.q10_made() returns text language sql as $f$
  select format('lab items %s, pharmacy items %s, claims %s, listed %s, sends %s',
    (select count(*) from lab.work_items where patient_id = pg_temp.patient(1)),
    (select count(*) from pharmacy.work_items where patient_id = pg_temp.patient(1)),
    (select count(*) from pharmacy.prescription_item_claims claim join pharmacy.work_items item on item.id = claim.work_item_id
      where item.patient_id = pg_temp.patient(1)),
    (select count(*) from identity.own_work_patients where patient_id = pg_temp.patient(1)),
    (select count(*) from pharmacy.own_prescription_sends where patient_id = pg_temp.patient(1)));
$f$;
savepoint q10_new;
set local session_replication_role = replica;
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope, status, reason,
  starts_at, expires_at, break_glass, purpose_of_use)
select pg_temp.id(10, 20 + member), pg_temp.patient(2), pg_temp.id(3, member), pg_temp.id(2, member), pg_temp.id(4, member),
  'e2081000-0000-4000-8000-000000000001', 'write_records', 'active', 'Ward round', clock_timestamp() - interval '1 minute',
  clock_timestamp() + interval '1 day', false, 'direct-care'
  from unnest(array[9, 10]) member;
set local session_replication_role = origin;
select pg_temp.q10_made() as q10_made_before \gset
select pg_temp.expect('5s7 nothing new on S1: lab-api''s intake of S1''s open request (12-6, carried over) and pharmacy-api''s '
    || 'acceptance of S1''s paracetamol (12-12) are refused for H''s lab and pharmacy members holding T''s write grant, and '
    || 'nothing is claimed or listed; the same of T''s are made',
  'S1 refused refused | T rows=1 rows=1 | ' || :'q10_made_before',
  concat_ws(' ', 'S1', pg_temp.q10_refused(pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_intake(pg_temp.id(12, 6)))),
    pg_temp.q10_refused(pg_temp.wrote('hid_pharmacy_api_runtime', 10, pg_temp.q10_accept(pg_temp.id(12, 12)))), '| T',
    pg_temp.wrote('hid_lab_api_runtime', 9, pg_temp.q10_intake(pg_temp.id(12, 13))),
    pg_temp.wrote('hid_pharmacy_api_runtime', 10, pg_temp.q10_accept(pg_temp.id(12, 14))), '|', pg_temp.q10_made()));
rollback to savepoint q10_new;
-- ehr-api's "Send to pharmacy" never reaches S1: naming S1 it is a write on S1, which the gate refuses outside a
-- correction (as 5e; Identity refuses a merged record first), and from T's chart its lock names the chart patient, T,
-- so it finds no row of S1's (the verifier answers 404). 0133's D7 called on its own by the EHR runtime (no ehr-api
-- path does) as the prescriber, member 4, holding T's grant: the item's check (0100) reads the prescription FOR SHARE as
-- its owner, which needs the write basis the gate refuses on S1 outside a correction, so no item and no claim are made
-- and D7 keeps its send row pending (its attempt failed), as for any patient the prescriber may read and not write. An
-- owner that bypasses row-level security (the acceptance run's superuser) is not held by the policies, so there D7
-- makes the item, as every definer function of that build reads and writes past them.
select pg_temp.expect('5s8 ehr-api''s send never reaches S1 (its write test false); D7 on its own makes no item on S1 where the '
    || 'owner is held by row-level security',
  'write false | ' || case when :'m208_owner_bypasses_rls'::boolean
                           then 'sent | lab items 1, pharmacy items 3, claims 3, listed 4, sends 1'
                           else 'pending | lab items 1, pharmacy items 2, claims 2, listed 3, sends 1' end,
  'write ' || pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care',
    format('select ehr.context_allows(%L, %L, ''write_records'')::text', pg_temp.patient(1), pg_temp.facility_of(4)))
  || ' | ' || pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care',
    format('select string_agg(outcome, '','') from ehr.send_prescription_to_own_pharmacy(%L, 1)', pg_temp.id(12, 12)))
  || ' | ' || pg_temp.q10_made());
rollback to savepoint q10_new;
select pg_temp.expect('5s9 another facility''s lab (member 11) and pharmacy (member 12) gain nothing: none of S1''s items or '
    || 'their rows, no basis on them, and no own-work basis on S1 at X',
  'lab 0 0 0 none | pharmacy 0 0 none | lab S1 false T false | pharmacy S1 false T false',
  'lab ' || pg_temp.lab(11, format('select (select count(*) from lab.work_items where patient_id = %1$L) || '' '' || (select '
    || 'count(*) from lab.specimens where patient_id = %1$L) || '' '' || (select count(*) from lab.results where patient_id = '
    || '%1$L) || '' '' || coalesce((select string_agg(access.basis, '','') from lab.own_work_access_for(''specimen'', %2$L, '
    || '''read_records'') access), ''none'')', pg_temp.patient(1), pg_temp.id(14, 24)))
  || ' | pharmacy ' || pg_temp.rx(12, format('select (select count(*) from pharmacy.work_items where patient_id = %1$L) || '' '' '
    || '|| (select count(*) from pharmacy.dispensings where patient_id = %1$L) || '' '' || coalesce((select '
    || 'string_agg(access.basis, '','') from pharmacy.own_work_access_for(''dispensing'', %2$L, ''read_records'') access), '
    || '''none'')', pg_temp.patient(1), pg_temp.id(14, 33)))
  || ' | ' || split_part(pg_temp.own_work_tests(11, 'read_records'), ' | ', 1)
  || ' | ' || split_part(pg_temp.own_work_tests(12, 'read_records'), ' | ', 2));
-- The deny directives of both records apply (0175 L9, as the gate's read through the link): a directive on the kept
-- record of a live link counts as one on its source. A deny on T (the kept record) for H stops H's own lab and pharmacy
-- on T's items and on S1's, as it hides the chart's reads of S1's rows; a deny on S1 for H stops them on S1's items
-- only. After undo only the item's own patient's directives count (5s13).
-- One own-work test, as a member's runtime role (5s10b, 5s10c, 5s14b).
create function pg_temp.q10_allows(member integer, kind text, patient uuid) returns text language sql as $f$
  select pg_temp.as_role(case kind when 'lab' then 'hid_lab_api_runtime' else 'hid_pharmacy_api_runtime' end, member,
    'direct-care', format('select coalesce(identity.%1$s_work_patient_allows(identity.facility_work_session_membership(%1$L), '
    || '%2$L, %3$L, ''write_records''), false)::text', kind, patient, pg_temp.facility_of(member)));
$f$;
savepoint q10_deny;
select pg_temp.deny(pg_temp.patient(2), 3);
select pg_temp.expect('5s10 a deny on T for H: none on T, and none on S1''s items (both records'' directives apply, as the '
    || 'chart''s reads through the link)',
  'lab S1 false T false | pharmacy S1 false T false | specimens 0',
  split_part(pg_temp.own_work_tests(9), ' | ', 1) || ' | ' || split_part(pg_temp.own_work_tests(10), ' | ', 2)
  || ' | specimens ' || pg_temp.lab(9, format('select count(*)::text from lab.specimens where patient_id = %L', pg_temp.patient(1))));
-- Nothing wider: with the deny on T in place, an active patient listed at H with no link, and one whose only link to T
-- is requested (not live), keep their own-work basis; and the deny on T counts for S1 whatever T's status.
set local session_replication_role = replica;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system)
select pg_temp.patient(item.n), 'HID-MLKZ' || item.code, 'Deny', 'Case ' || item.n, 'Deny Case ' || item.n,
  date '1990-01-01', 'female', 'active', 'hid-desk-registration'
  from (values (17, '7F'), (18, '8G')) item(n, code);
insert into identity.patient_merges (id, facility_id, source_patient_id, target_patient_id, requested_by_account_id,
  requested_by_membership_id, reason, status, request_idempotency_key, request_sha256)
values (pg_temp.id(8, 18), 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(18), pg_temp.patient(2),
  pg_temp.id(2, 1), pg_temp.id(4, 1), 'Same person, confirmed at the desk', 'requested', 'merge-link-deny-case-18',
  repeat('a', 64));
insert into identity.own_work_patients (kind, facility_id, patient_id, work_item_id)
select kind, 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(n), pg_temp.id(14, 80 + n)
  from unnest(array['lab', 'pharmacy']) kind, generate_series(17, 18) n;
set local session_replication_role = origin;
select pg_temp.expect('5s10b ... nothing wider: with the deny on T, an active patient with no link and one with only a requested '
    || 'link to T keep the own-work basis at H',
  'no link: lab true pharmacy true | requested link: lab true pharmacy true',
  'no link: lab ' || pg_temp.q10_allows(9, 'lab', pg_temp.patient(17)) || ' pharmacy '
    || pg_temp.q10_allows(10, 'pharmacy', pg_temp.patient(17))
  || ' | requested link: lab ' || pg_temp.q10_allows(9, 'lab', pg_temp.patient(18)) || ' pharmacy '
    || pg_temp.q10_allows(10, 'pharmacy', pg_temp.patient(18)));
set local session_replication_role = replica;
update identity.patients set status = 'inactive' where id = pg_temp.patient(2);
set local session_replication_role = origin;
select pg_temp.expect('5s10c ... and the deny on T counts for S1''s items whatever T''s status (T made inactive)',
  'lab S1 false | pharmacy S1 false',
  'lab S1 ' || pg_temp.q10_allows(9, 'lab', pg_temp.patient(1)) || ' | pharmacy S1 '
    || pg_temp.q10_allows(10, 'pharmacy', pg_temp.patient(1)));
rollback to savepoint q10_deny;
select pg_temp.deny(pg_temp.patient(1), 4);
select pg_temp.expect('5s11 a deny on S1 for H: none on S1, T''s as before (0133''s)',
  'lab S1 false T true | pharmacy S1 false T true',
  split_part(pg_temp.own_work_tests(9), ' | ', 1) || ' | ' || split_part(pg_temp.own_work_tests(10), ' | ', 2));
rollback to savepoint q10_deny;
-- 0133's text, rebuilt from L9's by its two hunks reversed (the status test and the deny test; checked by 0133's md5),
-- so the rest of 0133's rules are shown unchanged; then L9's answers for S1 merged equal 0133's for S1 active (made
-- active for that read, in a savepoint), over members, patients, facilities, actions and both kinds.
do $$
declare
  kind text;
  body text;
  expected text;
begin
  foreach kind in array array['lab', 'pharmacy'] loop
    body := (select proc.prosrc from pg_proc proc
              where proc.oid = format('identity.%s_work_patient_allows(uuid,uuid,uuid,text)', kind)::regprocedure);
    body := replace(body, $b$                 where patient.id = row_patient_id
                   and (patient.status = 'active'
                     -- 0173 (ID-8b, Q10 A): or merged into another record by a live link (its identity.patient_merges
                     -- row 'merged'): the facility's own lab or pharmacy keeps working on the items it already holds
                     -- for it.
                     or (patient.status = 'merged'
                         and exists (select 1 from identity.patient_merges merge_row
                                      where merge_row.source_patient_id = patient.id
                                        and merge_row.status = 'merged'))))
$b$, $b$                 where patient.id = row_patient_id and patient.status = 'active')
$b$);
    body := replace(body, $b$       where directive.patient_id in (row_patient_id,
               -- 0173 (ID-8b): and the kept record of a live link whose source is the row's patient (the deny
               -- directives of both records apply, as in the gate).
               (select merge_row.target_patient_id from identity.patient_merges merge_row
                 where merge_row.status = 'merged' and merge_row.source_patient_id = row_patient_id))
$b$, $b$       where directive.patient_id = row_patient_id
$b$);
    expected := case kind when 'lab' then 'ef568a87ef2d6d35004638e12796f969' else 'cfc636db0a3457b5661adde458d4d07a' end;
    if md5(body) <> expected then
      raise exception '0175 merge link suite failed: 0133''s % test could not be rebuilt (md5 %)', kind, md5(body);
    end if;
    execute format('create function pg_temp.%I(session_membership_id uuid, row_patient_id uuid, row_facility_id uuid, '
      || 'requested_action text) returns boolean language sql stable strict set search_path = pg_catalog, pg_temp as %L',
      kind || '_work_0133', body);
  end loop;
end
$$;
create temporary table q10_answers (label text, kind text, member integer, patient integer, facility uuid, action text,
  allowed boolean) on commit drop;
-- Every combination, in each member's session (its session's half given, as the policies give it).
create function pg_temp.q10_matrix(label text, use_0133 boolean, patients integer[] default array[1, 2, 4]) returns void
language plpgsql as $f$
declare
  member_n integer;
  kind text;
begin
  foreach member_n in array array[1, 4, 9, 10, 11, 12, 13] loop
    perform pg_temp.context(member_n, 'direct-care', 'merge-link-q10-matrix');
    foreach kind in array array['lab', 'pharmacy'] loop
      execute format('insert into q10_answers select %L, %L, %s, patient_n, facility.id, action.name, coalesce(%s('
        || 'identity.facility_work_session_membership(%L), pg_temp.patient(patient_n), facility.id, action.name), false) '
        || 'from unnest(%L::integer[]) patient_n, (values (%L::uuid), (%L::uuid)) facility(id), '
        || '(values (''read_records''), (''write_records''), (''delete_records'')) action(name)',
        label, kind, member_n,
        case when use_0133 then format('pg_temp.%I', kind || '_work_0133')
             else format('identity.%I', kind || '_work_patient_allows') end,
        kind, patients, 'e2081000-0000-4000-8000-000000000001', 'e2081000-0000-4000-8000-000000000002');
    end loop;
  end loop;
end
$f$;
select pg_temp.q10_matrix('merged', false);
create function pg_temp.q10_compare(first_label text, other_label text) returns text language sql as $f$
  select count(*) filter (where one.allowed is distinct from two.allowed) || ' differences of ' || count(*) || ', '
         || count(*) filter (where one.allowed) || ' allow'
    from q10_answers one
    join q10_answers two on two.label = other_label and (two.kind, two.member, two.patient, two.facility, two.action)
                                                        = (one.kind, one.member, one.patient, one.facility, one.action)
   where one.label = first_label;
$f$;
savepoint q10_active;
update identity.patients set status = 'active' where id = pg_temp.patient(1);
select pg_temp.q10_matrix('active by 0133', true);
select pg_temp.q10_compare('merged', 'active by 0133') as q10_compared \gset
rollback to savepoint q10_active;
select pg_temp.expect('5s12 0133''s text is L9''s with its two hunks reversed (the status test and the deny test); L9''s answers for S1 merged are 0133''s for S1 '
    || 'active, over 7 members, 3 patients, 2 facilities, 3 actions and both kinds (some allow)',
  '0 differences of 252, 12 allow', :'q10_compared');
-- Undo (the status back to active) needs nothing new: S1 is an active record with no link, so L9 answers as 0133's,
-- and only the item's own patient's directives count: with a deny on T, H's own work on S1 goes on and H's pharmacy
-- still reverses the refill it gave on S1 (its latest fill).
savepoint q10_undo;
select pg_temp.outcome(pg_temp.undo(3, :'m1', 2, 'q10')) as q10_undone \gset
select :'q10_undone' || ' ' || status as q10_undone from identity.patients where id = pg_temp.patient(1) \gset
select pg_temp.q10_matrix('undone', false), pg_temp.q10_matrix('undone by 0133', true);
select pg_temp.deny(pg_temp.patient(2), 5);
select pg_temp.expect('5s13 after undo S1 is active with no link: L9''s answers are 0133''s over the same matrix; a deny on T '
    || 'no longer counts for S1''s items: H''s own work on S1 goes on and H''s pharmacy reverses the refill',
  'ok active | 0 differences of 252, 12 allow | lab S1 true T false | pharmacy S1 true T false | rows=1',
  :'q10_undone' || ' | ' || pg_temp.q10_compare('undone', 'undone by 0133')
  || ' | ' || split_part(pg_temp.own_work_tests(9, 'read_records'), ' | ', 1)
  || ' | ' || split_part(pg_temp.own_work_tests(10, 'read_records'), ' | ', 2)
  || ' | ' || pg_temp.wrote('hid_pharmacy_api_runtime', 10, format($i$insert into pharmacy.dispensing_reversals (id,
      dispensing_id, dispensing_version, work_item_id, patient_id, facility_id, reversed_by, reversed_by_membership_id,
      reason, idempotency_key, request_sha256, correlation_id) values (gen_random_uuid(), %1$L, 1, %2$L, %3$L, %4$L, %5$L,
      %6$L, 'Given in error, returned', 'merge-link-reverse-0034', repeat('e', 64),
      current_setting('app.correlation_id'))$i$, pg_temp.id(14, 34), pg_temp.id(14, 32), pg_temp.patient(1),
      pg_temp.facility_of(10), pg_temp.id(2, 10), pg_temp.id(4, 10))));
-- L9 accepts a patient that is not active only when it is merged and the source of a live link; every other status
-- (0002's CHECK: inactive, deceased, deleted), a merged record with no link, and one whose links are only requested,
-- refused or cancelled get nothing, as from 0133's. Back to S1 merged (its live link M1), five more patients listed for
-- own lab and pharmacy work at H (owner SQL, replica mode): 12 inactive, 13 deceased, 14 deleted, 15 merged with no
-- identity.patient_merges row, 16 merged whose rows are one requested, one refused and one cancelled.
rollback to savepoint q10_undo;
set local session_replication_role = replica;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system)
select pg_temp.patient(item.n), 'HID-MLKZ' || item.code, 'Status', 'Case ' || item.n, 'Status Case ' || item.n,
  date '1990-01-01', 'female', item.status, 'hid-desk-registration'
  from (values (12, '2A', 'inactive'), (13, '3B', 'deceased'), (14, '4C', 'deleted'), (15, '5D', 'merged'),
               (16, '6E', 'merged')) item(n, code, status);
insert into identity.patient_merges (id, facility_id, source_patient_id, target_patient_id, requested_by_account_id,
  requested_by_membership_id, reason, status, request_idempotency_key, request_sha256, decided_by_account_id,
  decided_by_membership_id, decided_at, decision_reason, decision_idempotency_key, decision_request_sha256, cancelled_at,
  cancel_idempotency_key, cancel_request_sha256)
select pg_temp.id(8, item.n), 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(16), pg_temp.patient(2),
  pg_temp.id(2, 1), pg_temp.id(4, 1), 'Same person, confirmed at the desk', item.status,
  'merge-link-status-case-' || item.n, repeat('a', 64),
  case when item.status = 'refused' then pg_temp.id(2, 2) end, case when item.status = 'refused' then pg_temp.id(4, 2) end,
  case when item.status = 'refused' then clock_timestamp() end,
  case when item.status = 'refused' then 'Not the same person after all' end,
  case when item.status = 'refused' then 'merge-link-status-refuse-' || item.n end,
  case when item.status = 'refused' then repeat('b', 64) end,
  case when item.status = 'cancelled' then clock_timestamp() end,
  case when item.status = 'cancelled' then 'merge-link-status-cancel-' || item.n end,
  case when item.status = 'cancelled' then repeat('c', 64) end
  from (values (1, 'requested'), (2, 'refused'), (3, 'cancelled')) item(n, status);
insert into identity.own_work_patients (kind, facility_id, patient_id, work_item_id)
select kind, 'e2081000-0000-4000-8000-000000000001', pg_temp.patient(n), pg_temp.id(14, 60 + n)
  from unnest(array['lab', 'pharmacy']) kind, generate_series(12, 16) n;
set local session_replication_role = origin;
select pg_temp.q10_matrix('statuses', false, array[12, 13, 14, 15, 16]),
       pg_temp.q10_matrix('statuses by 0133', true, array[12, 13, 14, 15, 16]);
-- The same five made active (in a savepoint): each is then allowed, so only its status refused it above.
savepoint q10_statuses;
update identity.patients set status = 'active' where id in (select pg_temp.patient(n) from generate_series(12, 16) n);
select pg_temp.q10_matrix('statuses made active', false, array[12, 13, 14, 15, 16]),
       pg_temp.q10_matrix('statuses made active by 0133', true, array[12, 13, 14, 15, 16]);
select pg_temp.q10_compare('statuses made active', 'statuses made active by 0133') as q10_made_active \gset
rollback to savepoint q10_statuses;
select pg_temp.expect('5s14 listed at H, inactive, deceased, deleted, merged with no link, and merged with only requested, '
    || 'refused and cancelled links (S1''s live link there): no allow from either test, as 0133''s, over 7 members, 2 '
    || 'facilities, 3 actions and both kinds; each made active is allowed',
  'inactive deceased deleted merged merged | 16: cancelled,refused,requested | S1 merged v2 | 0 differences of 420, 0 allow '
    || '| made active: 0 differences of 420, 30 allow',
  (select string_agg(patient.status, ' ' order by patient.id) from identity.patients patient
    where patient.id in (select pg_temp.patient(n) from generate_series(12, 16) n))
  || ' | 16: ' || (select string_agg(merge_row.status, ',' order by merge_row.status) from identity.patient_merges merge_row
                    where merge_row.source_patient_id in (select pg_temp.patient(n) from generate_series(12, 16) n))
  || ' | S1 ' || pg_temp.merge_state(:'m1')
  || ' | ' || pg_temp.q10_compare('statuses', 'statuses by 0133')
  || ' | made active: ' || :'q10_made_active');
-- The status test is a conjunct: a live link whose source is not 'merged' (owner SQL: the deceased case 13 made the
-- source of a merged row, a copy of M1's with its own keys) opens nothing.
savepoint q10_live_not_merged;
set local session_replication_role = replica;
create temporary table q10_link on commit drop as select * from identity.patient_merges where id = :'m1';
update q10_link set id = pg_temp.id(8, 13), source_patient_id = pg_temp.patient(13),
  request_idempotency_key = 'merge-link-live-not-merged-13', decision_idempotency_key = 'merge-link-live-not-merged-d13';
insert into identity.patient_merges select * from q10_link;
set local session_replication_role = origin;
select pg_temp.expect('5s14b a live link whose source is deceased, not merged, opens nothing for either test',
  'deceased merged | lab false | pharmacy false',
  (select patient.status from identity.patients patient where patient.id = pg_temp.patient(13))
  || ' ' || (select merge_row.status from identity.patient_merges merge_row where merge_row.id = pg_temp.id(8, 13))
  || ' | lab ' || pg_temp.q10_allows(9, 'lab', pg_temp.patient(13)) || ' | pharmacy '
  || pg_temp.q10_allows(10, 'pharmacy', pg_temp.patient(13)));
rollback to savepoint q10_live_not_merged;
rollback to savepoint q10;
-- MR-ALR (Q9, S2 and S3): a critical result on S1's lab request (12-6), as the notice trigger writes it for the order's
-- requester, here written directly (owner SQL): one to member 4 (T's grant), one to member 5 (S1's treating doctor,
-- whose grants on S1 approve ended; no basis on T).
create function pg_temp.notices(member integer) returns text language sql as $f$
  select pg_temp.as_role('hid_ehr_api_runtime', member, 'direct-care', 'select string_agg(concat_ws('' '', listing.kind, '
    || 'listing.access_ended::text, coalesce(listing.patient_id::text, ''-''), coalesce(listing.full_name, ''-''), '
    || 'coalesce(listing.health_id_last4, ''-''), coalesce(listing.display, ''-''), '
    || '''merged '' || listing.from_merged_record::text), '' | '' order by listing.notice_id) '
    || 'from ehr.list_order_notices(''all'', null, null, null, 50) listing');
$f$;
create function pg_temp.notice_seen(member integer, notice uuid) returns text language sql as $f$
  select pg_temp.as_role('hid_ehr_api_runtime', member, 'direct-care', format('select concat_ws('' '', seen.kind, '
    || 'seen.access_ended::text, seen.patient_id, seen.full_name, seen.health_id_last4, (seen.seen_at is not null)::text, '
    || '''merged '' || seen.from_merged_record::text) from ehr.mark_order_notice_seen(%L) seen', notice));
$f$;
savepoint notices;
set local session_replication_role = replica;
insert into ehr.order_notices (id, order_kind, order_id, patient_id, kind, first_event_at, last_event_at, source_table,
  source_row_id, result_id, result_version, recipient_account_id, ordering_facility_id, needs_seen)
select pg_temp.id(15, n), 'lab_request', pg_temp.id(12, 6), pg_temp.patient(1), 'lab_result_critical', clock_timestamp(),
  clock_timestamp(), 'lab.result_releases', pg_temp.id(15, 10 + n), pg_temp.id(15, 20 + n), 1, pg_temp.id(2, member),
  'e2081000-0000-4000-8000-000000000001', true
  from (values (1, 4), (2, 5)) recipient(n, member);
set local session_replication_role = origin;
select pg_temp.expect('5t (MR-ALR, Q9) member 4 (T''s grant) lists the critical notice on S1''s order: it names the kept '
    || 'record T (id, name, Health ID last 4), with the order''s test, not the merged record',
  'lab_result_critical false ' || pg_temp.patient(2) || ' Kunle Afolabi-Ade KC3D Fictional count merged true',
  pg_temp.notices(4));
select pg_temp.notice_seen(4, pg_temp.id(15, 1)) as seen_by_4 \gset
select pg_temp.expect('5t1 ... Seen names T too; the list''s shown row and the Seen row name T, the Seen row with S1 as the '
    || 'order''s own record',
  'lab_result_critical false ' || pg_temp.patient(2) || ' Kunle Afolabi-Ade KC3D true merged true | shown ' || pg_temp.patient(2)
  || ' | list true ["' || pg_temp.patient(1) || '"] | seen ' || pg_temp.patient(2) || ' true ' || pg_temp.patient(1),
  :'seen_by_4'
  || ' | shown ' || (select string_agg(event.patient_id::text, ',') from audit.events event
                      where event.correlation_id = 'merge-link-read-0004' and event.action = 'ehr.order-notice.list.shown')
  || ' | list ' || (select string_agg(concat_ws(' ', event.details ->> 'viaMerge', event.details ->> 'recordPatientIds'), ',')
                      from audit.events event
                     where event.correlation_id = 'merge-link-read-0004' and event.action = 'ehr.order-notice.list')
  || ' | seen ' || (select concat_ws(' ', event.patient_id, event.details ->> 'viaMerge', event.details ->> 'recordPatientId')
                      from audit.events event
                     where event.correlation_id = 'merge-link-read-0004' and event.action = 'ehr.order-notice.seen'));
select pg_temp.expect('5t2 (MR-ALR, S3) member 5, S1''s treating doctor with no basis on T: the critical result is access '
    || 'ended (no patient, no test) and Seen is refused, until a basis on T is arranged',
  'lab_result_critical true - - - - merged false | ERR 42501 ORDER_NOTICE_CONSENT_REQUIRED',
  pg_temp.notices(5) || ' | ' || pg_temp.notice_seen(5, pg_temp.id(15, 2)));
-- The desk arranges member 5 a basis on the kept record (Q8; approve's ordersInWork names the requester, 3s2).
set local session_replication_role = replica;
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope, status,
  reason, starts_at, expires_at, break_glass, purpose_of_use)
values (pg_temp.id(10, 11), pg_temp.patient(2), pg_temp.id(3, 5), pg_temp.id(2, 5), pg_temp.id(4, 5),
  'e2081000-0000-4000-8000-000000000001', 'read_records', 'active', 'Clinic review', clock_timestamp() - interval '1 minute',
  clock_timestamp() + interval '1 day', false, 'direct-care');
set local session_replication_role = origin;
select pg_temp.expect('5t3 ... then the critical result reaches member 5 naming T, and Seen is recorded',
  'lab_result_critical false ' || pg_temp.patient(2) || ' Kunle Afolabi-Ade KC3D Fictional count merged true '
  || '| lab_result_critical false ' || pg_temp.patient(2) || ' Kunle Afolabi-Ade KC3D true merged true',
  pg_temp.notices(5) || ' | ' || pg_temp.notice_seen(5, pg_temp.id(15, 2)));
rollback to savepoint notices;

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
-- What approve's race can leave (F1, F2): a grant maker and an access request that read S1 as active before
-- approve's locks and wrote after them, made here directly on the merged S1 (member 6: an own-facility write grant
-- and a pending request).
set local session_replication_role = replica;
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope, status, reason,
  starts_at, expires_at, break_glass, purpose_of_use, authorization_method)
values (pg_temp.id(10, 10), pg_temp.patient(1), pg_temp.id(3, 6), pg_temp.id(2, 6), pg_temp.id(4, 6),
  'e2081000-0000-4000-8000-000000000001', 'write_records', 'active', 'Own facility patient',
  clock_timestamp() - interval '1 minute', clock_timestamp() + interval '1 day', false, 'direct-care', 'own_facility');
insert into identity.access_requests (id, patient_id, staff_id, membership_id, facility_id, scope, reason, status,
  requested_duration_minutes, purpose_of_use)
values (pg_temp.id(11, 6), pg_temp.patient(1), pg_temp.id(3, 6), pg_temp.id(4, 6), 'e2081000-0000-4000-8000-000000000001',
  'read_records', 'Review the visit', 'pending', 60, 'direct-care');
set local session_replication_role = origin;
select pg_temp.expect('9e2 a grant written on S1 while approve ran opens nothing while the link stands (F1)',
  'false false | encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0',
  identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-6', pg_temp.id(4, 6),
    pg_temp.facility_of(6), 'write_records', 'direct-care')::text
  || ' ' || identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-6', pg_temp.id(4, 6),
    pg_temp.facility_of(6), 'read_records', 'direct-care')::text
  || ' | ' || pg_temp.chart(6));
-- S1 and U1, what undo reports: while the link stands member 4 (T's write grant) makes the five corrections of S1's
-- rows from T's chart (Q1: the medicine held then stopped, the allergy and the diagnosis entered in error, the open lab
-- request cancelled, the visit ended) and one more change inside a correction (the stopped medicine's instructions),
-- writes an allergy, a diagnosis, a prescription, a lab request and a visit on T, and changes two of T's own rows as a
-- clinician misled by the merged chart might (T's allergy entered in error, T's visit ended).
create function pg_temp.kept_writes(member integer) returns text language sql as $f$
  select concat_ws(' ',
    pg_temp.correct(member, format('insert into ehr.encounters (id, patient_id, facility_id, created_by, '
      || 'created_by_membership_id, encounter_type, status, started_at) values (%L, %L, %L, %L, %L, ''ambulatory'', '
      || '''in_progress'', clock_timestamp())', pg_temp.id(9, 5), pg_temp.patient(2), pg_temp.facility_of(member),
      pg_temp.id(2, member), pg_temp.id(4, member)), null),
    pg_temp.correct(member, format('insert into ehr.recorded_allergies (id, patient_id, facility_id, created_by, '
      || 'created_by_membership_id, substance, severity) values (%L, %L, %L, %L, %L, ''Fictional dust'', ''mild'')',
      pg_temp.id(12, 20), pg_temp.patient(2), pg_temp.facility_of(member), pg_temp.id(2, member), pg_temp.id(4, member)),
      null),
    pg_temp.correct(member, format('insert into ehr.diagnoses (id, encounter_id, patient_id, facility_id, created_by, '
      || 'created_by_membership_id, code_system, code, display, clinical_status, verification_status) values (%L, %L, '
      || '%L, %L, %L, %L, ''icd11'', ''XX02'', ''Fictional finding two'', ''active'', ''provisional'')',
      pg_temp.id(12, 21), pg_temp.id(9, 5), pg_temp.patient(2), pg_temp.facility_of(member), pg_temp.id(2, member),
      pg_temp.id(4, member)), null),
    pg_temp.correct(member, format('insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, '
      || 'created_by_membership_id, medication_display, frequency, instructions, status) values (%L, %L, %L, %L, %L, %L, '
      || '''Fictional tablet'', ''once daily'', ''With water'', ''active'')', pg_temp.id(12, 22), pg_temp.id(9, 5),
      pg_temp.patient(2), pg_temp.facility_of(member), pg_temp.id(2, member), pg_temp.id(4, member)), null),
    pg_temp.correct(member, format('insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, '
      || 'created_by_membership_id, test_code_system, test_code, test_display, status) values (%L, %L, %L, %L, %L, %L, '
      || '''local'', ''UE'', ''Fictional electrolytes'', ''active'')', pg_temp.id(12, 23), pg_temp.id(9, 5),
      pg_temp.patient(2), pg_temp.facility_of(member), pg_temp.id(2, member), pg_temp.id(4, member)), null));
$f$;
select pg_temp.corrections(4, pg_temp.patient(1)::text) || ' | '
  || pg_temp.correct(4, format('update ehr.prescriptions set instructions = ''With water'' where id = %L', pg_temp.id(12, 3)),
       pg_temp.patient(1)::text) || ' | ' || pg_temp.kept_writes(4) || ' | '
  || pg_temp.correct(4, format('update ehr.recorded_allergies set status = ''entered_in_error'', entered_in_error_by = %L, '
       || 'entered_in_error_reason = ''The merged chart said otherwise'' where id = %L', pg_temp.id(2, 4), pg_temp.id(12, 2)),
       null)
  || ' ' || pg_temp.correct(4, format('update ehr.encounters set status = ''completed'', ended_at = clock_timestamp() '
       || 'where id = %L', pg_temp.id(9, 3)), null) as link_written \gset
select pg_temp.expect('9e3 while the link stands: the five corrections of S1''s rows and another change inside one, five '
    || 'rows written on T, and T''s own allergy entered in error and T''s own visit ended',
  '1 1 1 1 1 1 | 1 | 1 1 1 1 1 | 1 1', :'link_written');
-- The undo report, one line: each list in order, each entry its id, its status change (changes) and who.
create function pg_temp.report_changes(report jsonb, part text) returns text language sql immutable as $f$
  select string_agg(listed.list || ': ' || coalesce((select string_agg(concat_ws(' ', pg_temp.short(entry.item ->> 'id'),
         entry.item ->> 'kind', (entry.item ->> 'previousStatus') || '>' || (entry.item ->> 'status'),
         'by ' || pg_temp.short(entry.item ->> 'byAccountId')), ', ' order by entry.ordinality)
         from jsonb_array_elements(report -> part -> listed.list) with ordinality entry(item, ordinality)),
         'none'), ' | ' order by listed.ord)
    from unnest(array['allergiesEnteredInError', 'medicinesStoppedOrHeld', 'diagnosesEnteredInError',
                      'labRequestsCancelled', 'visitsEnded', 'otherChanges']) with ordinality listed(list, ord);
$f$;
create function pg_temp.report_line(report jsonb) returns text language sql immutable as $f$
  select concat_ws(' || ', pg_temp.report_changes(report, 'correctionsDuringLink'),
    pg_temp.report_changes(report, 'keptRecordChanges'),
    (select string_agg(listed.list || ': ' || coalesce((select string_agg(pg_temp.short(entry.item ->> 'id') || ' by '
         || pg_temp.short(entry.item ->> 'byAccountId'), ', ' order by entry.ordinality)
         from jsonb_array_elements(report -> 'writtenOnKeptRecord' -> listed.list) with ordinality entry(item, ordinality)),
         'none'), ' | ' order by listed.ord)
       from unnest(array['allergies', 'diagnoses', 'prescriptions', 'labRequests', 'visits']) with ordinality listed(list, ord)),
    'items ' || (report ->> 'reviewItems'));
$f$;
-- How many entries a report lists (its three parts), and how many of them are corrections and changes of T's rows.
create function pg_temp.report_entries(report jsonb) returns text language sql immutable as $f$
  select (select count(*) from unnest(array['correctionsDuringLink', 'keptRecordChanges', 'writtenOnKeptRecord']) part(name),
            jsonb_each(report -> part.name) list(name, items), jsonb_array_elements(list.items) item) || ' entries, '
         || (select count(*) from jsonb_each(report -> 'correctionsDuringLink') list(name, items),
               jsonb_array_elements(list.items) item) || ' corrections, '
         || (select count(*) from jsonb_each(report -> 'keptRecordChanges') list(name, items),
               jsonb_array_elements(list.items) item) || ' changes';
$f$;
-- Each part's counts added up (corrections, changes of T's rows, rows written on T), and whether every list's count is
-- its length.
create function pg_temp.report_counts(report jsonb) returns text language sql immutable as $f$
  select string_agg(part.total::text, ' ' order by part.ord) || ' ' || bool_and(part.matches)::text
    from (select parts.ord, sum((report -> 'counts' -> parts.name ->> list.name)::integer) as total,
                 bool_and((report -> 'counts' -> parts.name ->> list.name)::integer = jsonb_array_length(list.items))
                   as matches
            from unnest(array['correctionsDuringLink', 'keptRecordChanges', 'writtenOnKeptRecord'])
                   with ordinality parts(name, ord),
                 jsonb_each(report -> parts.name) list(name, items)
           group by parts.ord) part;
$f$;
-- 9f0: a long report. 150 more allergies written on T while the link stands (their version rows, as the trigger writes
-- them): the answer lists all 164 entries; the source's undo row lists the first 100 (the corrections first, then the
-- changes of T's rows), with every count whole and complete false, and stays under audit.events' 64 kB limit on details.
savepoint undo_many;
insert into ehr.record_versions (resource_type, resource_id, version_no, operation, patient_id, facility_id, changed_by,
  changed_by_membership_id, actor_subject, correlation_id, change_reason, resulting_state, content_sha256)
select 'recorded_allergies', gen_random_uuid()::text, 1, 'create', pg_temp.patient(2), pg_temp.facility_of(4),
  pg_temp.id(2, 4), pg_temp.id(4, 4), 'synthetic:merge-link:member-4', 'merge-link-many-rows', 'create',
  '{"status": "active"}', repeat('0', 64)
  from generate_series(1, 150);
select pg_temp.undo(3, :'m1', 2, 'm1-many') as many_undo \gset
select pg_temp.expect('9f0 a long report: the answer lists all 164 entries; the source''s row the first 100, corrections '
    || 'first, then the changes of T''s rows, every count whole, complete false, under 64 kB',
  'ok 164 164 true 164 entries, 7 corrections, 2 changes | 100 false 164 151 100 entries, 7 corrections, 2 changes small',
  (select concat_ws(' ', pg_temp.outcome(answer), report ->> 'reviewItems', report ->> 'listed', report ->> 'complete',
            pg_temp.report_entries(report))
     from (select :'many_undo'::jsonb as answer, :'many_undo'::jsonb -> 'rows' -> 0 -> 'merge' -> 'undoReport' as report) one)
  || ' | ' || (select concat_ws(' ', event.details -> 'undoReport' ->> 'listed', event.details -> 'undoReport' ->> 'complete',
            event.details -> 'undoReport' ->> 'reviewItems',
            event.details -> 'undoReport' -> 'counts' -> 'writtenOnKeptRecord' ->> 'allergies',
            pg_temp.report_entries(event.details -> 'undoReport'),
            case when octet_length(event.details::text) < 65536 then 'small' else 'large' end)
     from audit.events event
    where event.correlation_id = 'merge-link-undo-m1-many' and event.action = 'identity.patient-merge.undo'
      and event.details ->> 'record' = 'source'));
rollback to savepoint undo_many;
select pg_temp.undo(3, :'m1', 2, 'm1') as m1_undo \gset
select pg_temp.expect('9f member 3 (an approver, not the one who approved) undoes: undone, version 3; the raced grant and request '
    || 'closed', 'ok undone 3 false 1 1',
  (select pg_temp.outcome(answer) || ' ' || concat_ws(' ', answer -> 'rows' -> 0 -> 'merge' ->> 'status',
     answer -> 'rows' -> 0 -> 'merge' ->> 'version', answer -> 'rows' -> 0 ->> 'replayed',
     answer -> 'rows' -> 0 -> 'merge' ->> 'grantsClosed', answer -> 'rows' -> 0 -> 'merge' ->> 'requestsClosed')
     from (select :'m1_undo'::jsonb as answer) one));
select pg_temp.expect('9f2 (S1, U1) undo''s report for a clinician: each correction made through the link (its kind, status '
    || 'change and who), the other change apart, each change of T''s own rows then, and each row written on T while the '
    || 'link stood; from the merge to the undo (what was written before the merge, 4a0, is not in it); nothing reverted',
  'allergiesEnteredInError: 12-1 allergy active>entered_in_error by 2-4 | medicinesStoppedOrHeld: 12-3 prescription '
  || 'active>on_hold by 2-4, 12-3 prescription on_hold>cancelled by 2-4 | diagnosesEnteredInError: 12-4 diagnosis '
  || 'confirmed>entered_in_error by 2-4 | labRequestsCancelled: 12-6 labRequest active>cancelled by 2-4 | visitsEnded: 9-1 '
  || 'visit in_progress>completed by 2-4 | otherChanges: 12-3 prescription cancelled>cancelled by 2-4 || '
  || 'allergiesEnteredInError: 12-2 allergy active>entered_in_error by 2-4 | medicinesStoppedOrHeld: none | '
  || 'diagnosesEnteredInError: none | labRequestsCancelled: none | visitsEnded: 9-3 visit in_progress>completed by 2-4 | '
  || 'otherChanges: none || allergies: 12-20 by 2-4 | diagnoses: 12-21 by 2-4 | '
  || 'prescriptions: 12-22 by 2-4 | labRequests: 12-23 by 2-4 | visits: 9-5 by 2-4 || items 14 | counts 7 2 5 true | '
  || 'window true true | entries true',
  pg_temp.report_line(:'m1_undo'::jsonb -> 'rows' -> 0 -> 'merge' -> 'undoReport')
  || ' | counts ' || pg_temp.report_counts(:'m1_undo'::jsonb -> 'rows' -> 0 -> 'merge' -> 'undoReport')
  || ' | window ' || (select ((:'m1_undo'::jsonb -> 'rows' -> 0 -> 'merge' -> 'undoReport' ->> 'from')::timestamptz
                             = merge_row.merged_at)::text || ' '
                             || ((:'m1_undo'::jsonb -> 'rows' -> 0 -> 'merge' -> 'undoReport' ->> 'until')::timestamptz
                                 = merge_row.undone_at)::text
                        from identity.patient_merges merge_row where merge_row.id = :'m1')
  || ' | entries ' || (select bool_and((entry.item ->> 'at')::timestamptz between merge_row.merged_at and merge_row.undone_at
                                       and entry.item ->> 'byMembershipId' = pg_temp.id(4, 4)::text
                                       and entry.item ->> 'facilityId' = pg_temp.facility_of(4)::text)::text
                         from identity.patient_merges merge_row,
                              lateral (select item from jsonb_each(:'m1_undo'::jsonb -> 'rows' -> 0 -> 'merge' -> 'undoReport'
                                                                     -> 'correctionsDuringLink') list(name, items),
                                              jsonb_array_elements(list.items) item
                                       union all
                                       select item from jsonb_each(:'m1_undo'::jsonb -> 'rows' -> 0 -> 'merge' -> 'undoReport'
                                                                     -> 'keptRecordChanges') list(name, items),
                                              jsonb_array_elements(list.items) item
                                       union all
                                       select item from jsonb_each(:'m1_undo'::jsonb -> 'rows' -> 0 -> 'merge' -> 'undoReport'
                                                                     -> 'writtenOnKeptRecord') list(name, items),
                                              jsonb_array_elements(list.items) item) entry
                        where merge_row.id = :'m1'));
select pg_temp.expect('9f3 nothing clinical is deleted or put back: S1''s corrected rows stay corrected, T''s five rows stay on T, '
    || 'T''s changed rows stay changed',
  'entered_in_error cancelled entered_in_error cancelled completed | 5 | entered_in_error completed',
  (select concat_ws(' ', (select status from ehr.recorded_allergies where id = pg_temp.id(12, 1)),
                    (select status from ehr.prescriptions where id = pg_temp.id(12, 3)),
                    (select verification_status from ehr.diagnoses where id = pg_temp.id(12, 4)),
                    (select status from ehr.lab_requests where id = pg_temp.id(12, 6)),
                    (select status from ehr.encounters where id = pg_temp.id(9, 1))))
  || ' | ' || ((select count(*) from ehr.encounters where id = pg_temp.id(9, 5) and patient_id = pg_temp.patient(2))
              + (select count(*) from ehr.recorded_allergies where id = pg_temp.id(12, 20) and patient_id = pg_temp.patient(2))
              + (select count(*) from ehr.diagnoses where id = pg_temp.id(12, 21) and patient_id = pg_temp.patient(2))
              + (select count(*) from ehr.prescriptions where id = pg_temp.id(12, 22) and patient_id = pg_temp.patient(2))
              + (select count(*) from ehr.lab_requests where id = pg_temp.id(12, 23) and patient_id = pg_temp.patient(2)))
  || ' | ' || (select status from ehr.recorded_allergies where id = pg_temp.id(12, 2))
  || ' ' || (select status from ehr.encounters where id = pg_temp.id(9, 3)));
select pg_temp.expect('9f4 the source''s undo row carries the same report; the target''s row its counts; no undo row holds a '
    || 'name, a date of birth or a Health ID; the marker is not left behind',
  'true 14 0 0',
  (select (event.details -> 'undoReport' = :'m1_undo'::jsonb -> 'rows' -> 0 -> 'merge' -> 'undoReport')::text
     from audit.events event where event.correlation_id = 'merge-link-undo-m1' and event.action = 'identity.patient-merge.undo'
      and event.details ->> 'record' = 'source')
  || ' ' || (select event.details -> 'undoReport' ->> 'reviewItems' from audit.events event
              where event.correlation_id = 'merge-link-undo-m1' and event.action = 'identity.patient-merge.undo'
                and event.details ->> 'record' = 'target')
  || ' ' || (select count(*) from audit.events event, identity.patients patient
              where event.correlation_id = 'merge-link-undo-m1' and patient.id in (pg_temp.patient(1), pg_temp.patient(2))
                and ((event.details::text || coalesce(event.reason, '')) like '%' || patient.full_name || '%'
                     or (event.details::text || coalesce(event.reason, '')) like '%' || patient.hid_code || '%'
                     or (event.details::text || coalesce(event.reason, '')) like '%' || patient.dob::text || '%'))
  || ' ' || (select count(*) from ehr.unknown_patient_cancel_scans scan where scan.backend_pid = pg_backend_pid()));
-- 9f5: after the undo the notice list reads S1's order on S1 again: member 4 (T's grant only) gets it as access ended,
-- not under T.
savepoint notices_undone;
set local session_replication_role = replica;
insert into ehr.order_notices (id, order_kind, order_id, patient_id, kind, first_event_at, last_event_at, source_table,
  source_row_id, result_id, result_version, recipient_account_id, ordering_facility_id, needs_seen)
values (pg_temp.id(15, 3), 'lab_request', pg_temp.id(12, 6), pg_temp.patient(1), 'lab_result_critical', clock_timestamp(),
  clock_timestamp(), 'lab.result_releases', pg_temp.id(15, 13), pg_temp.id(15, 23), 1, pg_temp.id(2, 4),
  'e2081000-0000-4000-8000-000000000001', true);
set local session_replication_role = origin;
select pg_temp.expect('9f5 after the undo the notice on S1''s order no longer names T: member 4 gets it as access ended',
  'lab_result_critical true - - - - merged false', pg_temp.notices(4));
-- 9f6: a member with a basis on S1 again (member 5, given a grant on S1 after the undo) gets a critical notice on S1's
-- order naming S1, not T, in the list and in Seen; neither audit row says viaMerge.
set local session_replication_role = replica;
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope, status,
  reason, starts_at, expires_at, break_glass, purpose_of_use)
values (pg_temp.id(10, 12), pg_temp.patient(1), pg_temp.id(3, 5), pg_temp.id(2, 5), pg_temp.id(4, 5),
  'e2081000-0000-4000-8000-000000000001', 'read_records', 'active', 'Clinic review', clock_timestamp() - interval '1 minute',
  clock_timestamp() + interval '1 day', false, 'direct-care');
insert into ehr.order_notices (id, order_kind, order_id, patient_id, kind, first_event_at, last_event_at, source_table,
  source_row_id, result_id, result_version, recipient_account_id, ordering_facility_id, needs_seen)
values (pg_temp.id(15, 4), 'lab_request', pg_temp.id(12, 6), pg_temp.patient(1), 'lab_result_critical', clock_timestamp(),
  clock_timestamp(), 'lab.result_releases', pg_temp.id(15, 14), pg_temp.id(15, 24), 1, pg_temp.id(2, 5),
  'e2081000-0000-4000-8000-000000000001', true);
set local session_replication_role = origin;
select pg_temp.notices(5) as listed_after_undo \gset
select pg_temp.notice_seen(5, pg_temp.id(15, 4)) as seen_after_undo \gset
select pg_temp.expect('9f6 ... and a member with a basis on S1 again gets the critical notice naming S1, in the list and Seen; '
    || 'the list''s rows name S1 with no viaMerge, the Seen row S1 with no recordPatientId',
  'lab_result_critical false ' || pg_temp.patient(1) || ' Kunle Afolabi KA2B Fictional count merged false | '
  || 'lab_result_critical false ' || pg_temp.patient(1) || ' Kunle Afolabi KA2B true merged false | shown '
  || pg_temp.patient(1) || ' | list - - | seen ' || pg_temp.patient(1) || ' - -',
  :'listed_after_undo' || ' | ' || :'seen_after_undo'
  || ' | shown ' || (select string_agg(event.patient_id::text, ',') from audit.events event
                      where event.correlation_id = 'merge-link-read-0005' and event.action = 'ehr.order-notice.list.shown')
  || ' | list ' || (select string_agg(concat_ws(' ', coalesce(event.details ->> 'viaMerge', '-'),
                                                coalesce(event.details ->> 'recordPatientIds', '-')), ',')
                      from audit.events event
                     where event.correlation_id = 'merge-link-read-0005' and event.action = 'ehr.order-notice.list')
  || ' | seen ' || (select concat_ws(' ', event.patient_id, coalesce(event.details ->> 'viaMerge', '-'),
                                     coalesce(event.details ->> 'recordPatientId', '-'))
                      from audit.events event
                     where event.correlation_id = 'merge-link-read-0005' and event.action = 'ehr.order-notice.seen'));
rollback to savepoint notices_undone;
select pg_temp.expect('9g the undo columns, the source active again (row_version one more), its grants not restored',
  'undone t Wrong record chosen at the desk | active 3 | 0',
  (select concat_ws(' ', status, undone_by_account_id = pg_temp.id(2, 3), undo_reason) from identity.patient_merges where id = :'m1')
  || ' | ' || (select status || ' ' || row_version from identity.patients where id = pg_temp.patient(1))
  || ' | ' || (select count(*) from identity.consent_grants where patient_id = pg_temp.patient(1) and status = 'active'
                 and expires_at > clock_timestamp()));
select pg_temp.expect('9g2 the raced grant revoked and the raced request expired at the undo, by the undoer; member 6 reads '
    || 'nothing of S1 after it', 'revoked Record merged t t | expired true | false',
  (select concat_ws(' ', grant_row.status, grant_row.revoked_reason, grant_row.revoked_by = pg_temp.id(2, 3),
                    grant_row.revoked_at = merge_row.undone_at)
     from identity.consent_grants grant_row, identity.patient_merges merge_row
    where grant_row.id = pg_temp.id(10, 10) and merge_row.id = :'m1')
  || ' | ' || (select request_row.status || ' ' || (request_row.updated_at = merge_row.undone_at)
                 from identity.access_requests request_row, identity.patient_merges merge_row
                where request_row.id = pg_temp.id(11, 6) and merge_row.id = :'m1')
  || ' | ' || identity.has_active_consent_grant(pg_temp.patient(1), 'synthetic:merge-link:member-6', pg_temp.id(4, 6),
    pg_temp.facility_of(6), 'read_records', 'direct-care')::text);
select pg_temp.expect('9h the link is gone from every read: member 4 sees none of S1''s rows; the helper answers T and U',
  'encounters=0 recorded_allergies=0 prescriptions=0 diagnoses=0 vitals=0 lab_requests=0 | {'
  || pg_temp.patient(2) || ',' || pg_temp.patient(3) || '}',
  pg_temp.chart(4) || ' | ' || pg_temp.as_role('hid_ehr_api_runtime', 4, 'direct-care',
    format('select identity.patient_record_ids(%L)::text', pg_temp.patient(2))));
select pg_temp.expect('9i undo''s rows: one close row each for the raced grant and request, then its two rows with the typed '
    || 'reason; the counts in the source''s row',
  'identity.consent-grant.close success ' || pg_temp.patient(1) || '; identity.access-request.close success ' || pg_temp.patient(1)
  || '; identity.patient-merge.undo success ' || pg_temp.patient(1)
  || '; identity.patient-merge.undo success ' || pg_temp.patient(2) || ' | Record merged,Wrong record chosen at the desk | '
  || 'own_facility record-merged 1 1',
  pg_temp.audited('merge-link-undo-m1') || ' | ' || (select string_agg(distinct reason, ',' order by reason) from audit.events
    where correlation_id = 'merge-link-undo-m1')
  || ' | ' || (select concat_ws(' ', details ->> 'access', details ->> 'cause') from audit.events
                where correlation_id = 'merge-link-undo-m1' and action = 'identity.consent-grant.close')
  || ' ' || (select concat_ws(' ', details ->> 'grantsClosed', details ->> 'requestsClosed') from audit.events
              where correlation_id = 'merge-link-undo-m1' and action = 'identity.patient-merge.undo'
                and details ->> 'record' = 'source'));
select pg_temp.correct(4, format('insert into ehr.recorded_allergies (id, patient_id, facility_id, created_by, '
  || 'created_by_membership_id, substance, severity) values (%L, %L, %L, %L, %L, ''Fictional pollen'', ''mild'')',
  pg_temp.id(12, 24), pg_temp.patient(2), pg_temp.facility_of(4), pg_temp.id(2, 4), pg_temp.id(4, 4)), null)
  as written_after_undo \gset
select pg_temp.expect('9j the replay, with the same counts and the same report (a row written on T after the undo is not in it)',
  '1 | ok undone true 1 1 true', :'written_after_undo' || ' | ' || (select pg_temp.outcome(answer) || ' '
  || (answer -> 'rows' -> 0 -> 'merge' ->> 'status') || ' ' || (answer -> 'rows' -> 0 ->> 'replayed') || ' '
  || (answer -> 'rows' -> 0 -> 'merge' ->> 'grantsClosed') || ' ' || (answer -> 'rows' -> 0 -> 'merge' ->> 'requestsClosed')
  || ' ' || ((answer -> 'rows' -> 0 -> 'merge' -> 'undoReport') = (:'m1_undo'::jsonb -> 'rows' -> 0 -> 'merge' -> 'undoReport'))::text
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

-- 10. The catalogue (Ola's condition: every chart read follows the link through identity.patient_record_ids, each
-- pinned). Every table in ehr, lab and pharmacy with a patient_id column is classified here, with the read that
-- decides it. Forced row-level security: 'helper read' (a chart's read of it, or of the row it hangs on, uses the
-- helper) or 'not a chart read' (why). Not forced: read only by its owner's functions, never a chart read. A table
-- not listed, or listed under the wrong kind, fails until someone classifies it.
create temporary table chart_catalogue (table_name text primary key, forced boolean not null, kind text not null,
  why text not null) on commit drop;
insert into chart_catalogue values
  -- EHR (ehr-api).
  ('ehr.encounters', true, 'helper read', 'visit lists, chart summary recent and emergency visits'),
  ('ehr.diagnoses', true, 'helper read', 'diagnosis list, chart summary active problems'),
  ('ehr.prescriptions', true, 'helper read', 'prescription list, duplicate medicines, chart summary medications'),
  ('ehr.prescription_allergy_acknowledgements', true, 'helper read', 'read with the prescriptions they acknowledge'),
  ('ehr.recorded_allergies', true, 'helper read', 'allergy list, the prescribing check, emergency allergies'),
  ('ehr.vitals', true, 'helper read', 'vitals list, latest vitals'),
  ('ehr.vital_corrections', true, 'helper read', 'read with their reading (latest vitals, the corrections list)'),
  ('ehr.lab_requests', true, 'helper read', 'chart summary open lab requests, the per-visit list'),
  ('ehr.clinical_notes', true, 'helper read', 'notes list and read, emergency records (F9, F10)'),
  ('ehr.clinical_note_revisions', true, 'helper read', 'read with their note'),
  ('ehr.ocr_import_provenance', true, 'helper read', 'read with its note'),
  ('ehr.documents', true, 'helper read', 'the documents list (F9)'),
  ('ehr.document_scan_events', true, 'helper read', 'read with their document (ehr.documents_effective)'),
  ('ehr.imported_medical_records', true, 'not a chart read',
   'imported history comes from the cutover (migration runs); a merge source is a desk or unknown record made here (0174 D2)'),
  ('ehr.imported_medical_record_versions', true, 'not a chart read', 'with its imported record'),
  ('ehr.imported_medical_record_files', true, 'not a chart read', 'with its imported record'),
  ('ehr.imported_attachment_bindings', true, 'not a chart read', 'with its imported record'),
  ('ehr.imported_attachment_scan_events', true, 'not a chart read', 'with its imported record'),
  ('ehr.imported_patient_health_profiles', true, 'not a chart read', 'imported with the history, as above'),
  ('ehr.patient_reported_health_profiles', true, 'not a chart read', 'what the patient reported, kept record only'),
  ('ehr.staff_evidence_chunks', true, 'not a chart read', 'the staff record chat''s evidence (F8, decided in its query)'),
  ('ehr.staff_attachment_extractions', true, 'not a chart read', 'the staff record chat''s evidence'),
  ('ehr.staff_document_extractions', true, 'not a chart read', 'the staff record chat''s evidence'),
  ('ehr.staff_chat_messages', true, 'not a chart read', 'a clinician''s chat'),
  ('ehr.staff_chat_state', true, 'not a chart read', 'a clinician''s chat'),
  ('ehr.patient_chat_messages', true, 'not a chart read', 'the portal chat (Q3: no linked rows)'),
  ('ehr.patient_chat_state', true, 'not a chart read', 'the portal chat'),
  ('ehr.patient_evidence_chunks', true, 'not a chart read', 'the portal chat''s evidence'),
  ('ehr.patient_attachment_extractions', true, 'not a chart read', 'the portal chat''s evidence'),
  ('ehr.patient_document_extractions', true, 'not a chart read', 'the portal chat''s evidence'),
  ('ehr.patient_record_embeddings', true, 'not a chart read', 'no service reads it'),
  ('ehr.patient_entries', true, 'not a chart read',
   'records the patient added with their own login (0185); a merge source has no login (0174), so it holds none'),
  ('ehr.patient_entry_documents', true, 'not a chart read', 'photos and files on those records (0187), as above'),
  ('ehr.patient_entry_document_scan_events', true, 'not a chart read', 'with their file (0187)'),
  ('ehr.patient_entry_document_extractions', true, 'not a chart read', 'with their file (0187)'),
  ('ehr.consultation_drafts', true, 'not a chart read', 'a clinician''s unsaved draft (Q4: a live one refuses approve)'),
  ('ehr.idempotency_keys', true, 'not a chart read', 'the command replay store'),
  ('ehr.record_versions', true, 'not a chart read', 'change history'),
  ('ehr.order_routes', true, 'not a chart read', 'order routes keep the order''s own patient (Q7)'),
  ('ehr.order_route_correction_capabilities', true, 'not a chart read', 'order routes (Q7)'),
  ('ehr.visit_queue', false, 'owner only', 'the waiting list (Q4)'),
  ('ehr.appointments', false, 'owner only', 'Appointments (Q4)'),
  ('ehr.appointment_events', false, 'owner only', 'Appointments'),
  ('ehr.appointment_email_outbox', false, 'owner only', 'Appointments'),
  ('ehr.appointment_sms_outbox', false, 'owner only', 'Appointments'),
  ('ehr.ed_attendances', false, 'owner only', 'the ED board (Q4)'),
  ('ehr.ed_attendance_events', false, 'owner only', 'the ED board'),
  ('ehr.order_notices', false, 'owner only',
   'notices to the ordering doctor (0168): read through ehr.list_order_notices, per order by ehr.context_allows; '
   || 'the card names the kept record (L10)'),
  -- Lab (lab-api).
  ('lab.work_items', true, 'helper read', 'work item progress'),
  ('lab.work_item_requested_tests', true, 'helper read', 'work item progress, results'),
  ('lab.accessions', true, 'helper read', 'work item progress'),
  ('lab.specimens', true, 'helper read', 'work item progress, results'),
  ('lab.test_executions', true, 'helper read', 'work item progress, results'),
  ('lab.results', true, 'helper read', 'results'),
  ('lab.result_verifications', true, 'helper read', 'results'),
  ('lab.result_revisions', true, 'helper read', 'results'),
  ('lab.result_releases', true, 'helper read', 'work item progress, results'),
  ('lab.result_invalidations', true, 'helper read', 'work item progress, results'),
  ('lab.imported_evidence', true, 'helper read', 'lab imports'),
  ('lab.imported_observations', true, 'helper read', 'read with their import'),
  ('lab.accession_events', true, 'not a chart read', 'the lab''s command history'),
  ('lab.execution_events', true, 'not a chart read', 'the lab''s command history'),
  ('lab.result_events', true, 'not a chart read', 'the lab''s command history'),
  ('lab.specimen_events', true, 'not a chart read', 'the lab''s command history'),
  ('lab.work_item_events', true, 'not a chart read', 'the lab''s command history'),
  ('lab.specimen_requirements', true, 'not a chart read', 'the lab''s collection step'),
  ('lab.specimen_command_idempotency', true, 'not a chart read', 'the command replay store'),
  ('lab.outbox_events', true, 'not a chart read', 'the outbox'),
  ('lab.result_discussion_events', true, 'not a chart read',
   'the marks "discussed with the patient" (0180), read only by its functions'),
  -- Pharmacy (pharmacy-api).
  ('pharmacy.work_items', true, 'helper read', 'work item progress'),
  ('pharmacy.dispensings', true, 'helper read', 'work item progress'),
  ('pharmacy.dispensing_reversals', true, 'helper read', 'work item progress'),
  ('pharmacy.imported_medication_evidence', true, 'helper read', 'pharmacy imports'),
  ('pharmacy.work_item_acceptances', true, 'not a chart read', 'the pharmacist''s acceptance step'),
  ('pharmacy.work_item_events', true, 'not a chart read', 'the pharmacy''s command history'),
  ('pharmacy.outbox_events', true, 'not a chart read', 'the outbox'),
  ('pharmacy.own_prescription_sends', false, 'owner only', 'own sends (Q4)');
select pg_temp.expect('10a every table in ehr, lab and pharmacy with a patient_id column is classified, as forced or not', '',
  coalesce((select string_agg(namespace.nspname || '.' || relation.relname
                              || case when listed.table_name is null then ' (not classified)'
                                      else ' (forced ' || relation.relforcerowsecurity || ', classified as ' || listed.kind || ')' end,
                              ', ' order by namespace.nspname, relation.relname)
              from pg_class relation
              join pg_namespace namespace on namespace.oid = relation.relnamespace
              left join chart_catalogue listed on listed.table_name = namespace.nspname || '.' || relation.relname
             where namespace.nspname in ('ehr', 'lab', 'pharmacy') and relation.relkind in ('r', 'p')
               and exists (select 1 from pg_attribute attribute where attribute.attrelid = relation.oid
                            and attribute.attname = 'patient_id' and not attribute.attisdropped)
               and (listed.table_name is null or listed.forced is distinct from relation.relforcerowsecurity
                    or (relation.relforcerowsecurity and listed.kind not in ('helper read', 'not a chart read'))
                    or (not relation.relforcerowsecurity
                        and (listed.kind <> 'owner only' or not relation.relrowsecurity
                             or exists (select 1 from pg_policy policy_row where policy_row.polrelid = relation.oid))))),
    ''));
select pg_temp.expect('10b ... and every classified table is one (the lanes'' tables only where their release is applied)', '',
  coalesce((select string_agg(listed.table_name, ', ' order by listed.table_name) from chart_catalogue listed
             where to_regclass(listed.table_name) is null
               and listed.table_name not in ('ehr.ed_attendances', 'ehr.ed_attendance_events',
                                             'lab.result_discussion_events', 'ehr.patient_entries',
                                             'ehr.patient_entry_documents', 'ehr.patient_entry_document_scan_events',
                                             'ehr.patient_entry_document_extractions')), ''));
select pg_temp.expect('10c the forced tables classified here', '40 ehr, 21 lab, 7 pharmacy forced; 29 helper reads',
  (select count(*) filter (where table_name like 'ehr.%' and forced) || ' ehr, '
          || count(*) filter (where table_name like 'lab.%' and forced) || ' lab, '
          || count(*) filter (where table_name like 'pharmacy.%' and forced) || ' pharmacy forced; '
          || count(*) filter (where kind = 'helper read') || ' helper reads'
     from chart_catalogue));
-- 10d. 0186's tables, in schema identity. The patient sends a card link with their own login and a merge source has no
-- login (0174), so a source has none; what the opened card reads of the EHR is the sender's own rows (0186's policies
-- compare the row's patient with the link's, never identity.patient_record_ids). Before 0186 there is none to find.
select pg_temp.expect('10d the card-link tables are classified, forced, and none is a chart read', '',
  (select coalesce(string_agg(coalesce(listed.table_name, relation.relname) || case when listed.table_name is null
                                then ' (not classified)' else ' (not forced or not there)' end, ', '), '')
     from (values ('card_shares', 'links the patient sent'), ('card_share_codes', 'with their link'),
                  ('card_share_views', 'with their link'), ('card_share_patient_emails', 'with their link'),
                  ('card_share_address_blocks', 'names no patient')) listed(table_name, why)
     full join (select found.relname, found.relforcerowsecurity from pg_class found
                 where found.relnamespace = 'identity'::regnamespace and found.relkind in ('r', 'p')
                   and found.relname like 'card\_share%') relation on relation.relname = listed.table_name
    where to_regclass('identity.card_shares') is not null
      and (listed.table_name is null or relation.relforcerowsecurity is distinct from true)));
select pg_temp.expect('10e the opened card follows no link: its read test and its policies name no record ids', '0',
  (select count(*)::text from (
     select proc.prosrc as body from pg_proc proc where proc.oid = to_regprocedure('ehr.card_share_read_context(uuid,text)')
     union all select policy.qual from pg_policies policy where policy.policyname like '%\_card\_share\_read') card
    where card.body ~ 'patient_record_ids'));

select last_value as passed from pg_temp.m208_link_passed \gset
\echo '0175 merge link suite: ' :passed ' cases passed'
rollback;
