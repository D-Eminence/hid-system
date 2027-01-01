\set ON_ERROR_STOP on
-- 0157-0162 (BILL-1, Release D): patient billing release 1 with pharmacy
-- point-of-care stock. Rollback-only. Billing commands run as ehr-api's login
-- role (hid_ehr_api_runtime) and stock and counter-sale commands as
-- pharmacy-api's (hid_pharmacy_api_runtime), each in the context its
-- service's transactions set. The hooks of 0162 are exercised by writing the
-- live tables as the suite's owner in the pharmacist's or desk's session with
-- the live tables' own validators switched off for this transaction only (the
-- validators have their own suites; what is tested here is the hook).
-- Fictional people, places and identifiers only; ids start b1620.
--
--   1. payment settings: defaults, who may change them, emergency deferral
--      cannot be removed, pay-before not available, version conflict;
--   2. the price list: create, the national link (ORD-7 code checked, one
--      priced item per code), names unique per kind, update, who may;
--   3. bills: the check-in charge (0162 H1), one bill per visit, manual lines,
--      emergency and unknown patients deferred by the system (BILL-3), a
--      facility with no settings sees no bill, search text refused;
--   4. money: no open day, overpayment, POS, cash, transfer pending and its
--      second-person check, HMO cover never paid and never in the day,
--      waiver needs its code, void by another member only, receipts without
--      gaps, idempotency replay and reuse, totals agree after every command;
--   5. RLS and other facilities: another facility's bill is not found, the
--      runtime cannot read or write the tables;
--   6. end of day: one open day per scope, expected cash, a note for a
--      difference, a closed day never changes;
--   7. stock: settings, receipts by batch, expiry first across three
--      batches, expired batches never given out, OUT_OF_STOCK takes nothing,
--      adjustments, counter sale and hand-over, the ledger agrees; a
--      prescription-only medicine never sold through the bill routes or
--      handed over without its outside prescriber; no line on a sale already
--      handed over; a sale of free medicines is paid as made and handed over;
--   8. hooks: an accepted priced prescription adds a line with its quantity,
--      an unpriced code is counted, a dispensing takes stock expiry first,
--      pay-before refuses an unpaid bill and never a deferred one, a reversal
--      moves no stock and takes its line off the bill, unpaid or paid (what
--      was paid for it is left as refund due), a lab work item adds its line
--      and the collection gate;
--   9. audit rows never hold a name, Health ID, reference or reason text;
--  10. a reversal of a part-paid medicine (its unpaid balance is never asked
--      for, the refund due is only what was collected beyond the bill, and
--      pay-before lets the corrected medicine through once it is paid), of
--      one partly covered by an HMO and of one partly waived (the patient's
--      money is given back first; cover left over the bill is shown); an
--      anonymous walk-in lab bill; and 0186's pay-before for a medicine an
--      HMO pays (Ola's call 4), through the dispensing hook: held until the
--      pharmacist, who names the HMO payer, records its cover on the
--      medicine's own line;
--  11. refills (0154, or simulated without it): the line bills the first
--      dispensing only; a refill of a billed work item is refused
--      REFILL_BILLING_NOT_AVAILABLE and takes no stock; a second dispensing
--      recorded where no hook acts is not the line's, so its reversal leaves
--      the line and the bill; the first one's reversal takes the line off.
--      With the first one paid, the second one's reversal leaves the paid bill
--      as it was (no refund due, on the bill, its log, the audit rows or the
--      badge); the first one's own reversal makes what was paid the refund.
--  12. bill and receipt numbers past 999999 have seven digits.
--  13. facility items (ORD-7's, HID-FACILITY): priced by this
--      facility's own active item of the kind only; the hooks and the stock
--      match them by code pair; another facility's code is not counted here.
--      The items are in ORD-7's own table when that file is applied, or else in a
--      stand-in of its shape (row security forced, no owner write).
--
-- Each case records its outcome; the suite fails at the end listing every
-- case whose outcome differs.
begin;

set local session_replication_role = replica;
insert into identity.purpose_of_use_codes (code, display, source_system) values
  ('direct-care', 'Direct patient care', 'billing-test'),
  ('healthcare-operations', 'Healthcare operations', 'billing-test')
  on conflict (code) do update set active = true;
insert into identity.organizations (id, name, slug) values
  ('b1620000-0000-4000-8000-000000000001', 'Billing Group A', 'billing-group-a'),
  ('b1620000-0000-4000-8000-000000000011', 'Billing Group B', 'billing-group-b');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('b1620000-0000-4000-8000-000000000002', 'b1620000-0000-4000-8000-000000000001', 'Billing Clinic A',
   'BILL-A', 'Africa/Lagos', true, 'verified'),
  ('b1620000-0000-4000-8000-000000000012', 'b1620000-0000-4000-8000-000000000011', 'Billing Clinic B',
   'BILL-B', 'Africa/Lagos', true, 'verified');
create temporary table b_members (n integer primary key, facility uuid, organization uuid, role_code text, name text)
  on commit drop;
insert into b_members values
  (1, 'b1620000-0000-4000-8000-000000000002', 'b1620000-0000-4000-8000-000000000001', 'cashier', 'Ada Cashier'),
  (2, 'b1620000-0000-4000-8000-000000000002', 'b1620000-0000-4000-8000-000000000001', 'billing_officer', 'Bola Officer'),
  (3, 'b1620000-0000-4000-8000-000000000002', 'b1620000-0000-4000-8000-000000000001', 'pharmacist', 'Chidi Pharmacist'),
  (4, 'b1620000-0000-4000-8000-000000000002', 'b1620000-0000-4000-8000-000000000001', 'doctor', 'Dayo Doctor'),
  (5, 'b1620000-0000-4000-8000-000000000002', 'b1620000-0000-4000-8000-000000000001', 'receptionist', 'Efe Desk'),
  (6, 'b1620000-0000-4000-8000-000000000012', 'b1620000-0000-4000-8000-000000000011', 'cashier', 'Femi Cashier'),
  (7, 'b1620000-0000-4000-8000-000000000002', 'b1620000-0000-4000-8000-000000000001', 'admin', 'Gbenga Admin'),
  (8, 'b1620000-0000-4000-8000-000000000002', 'b1620000-0000-4000-8000-000000000001', 'lab', 'Hauwa Lab'),
  (9, 'b1620000-0000-4000-8000-000000000002', 'b1620000-0000-4000-8000-000000000001', 'billing_officer', 'Ife Officer'),
  (10, 'b1620000-0000-4000-8000-000000000012', 'b1620000-0000-4000-8000-000000000011', 'receptionist', 'Jide Desk');
insert into auth.accounts (id, subject, email, display_name, status)
select ('b1620100-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'synthetic:billing-member-' || n,
  'billing-member-' || n || '@example.invalid', name, 'active' from b_members;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select ('b1620200-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
  ('b1620100-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
  name, 'billing-member-' || n || '@example.invalid', 'verified', role_code from b_members;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select ('b1620300-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
  ('b1620200-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
  ('b1620100-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, organization, facility, role_code, role_code,
  true, true
from b_members;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), ('b1620100-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, role_code, 'facility',
  ('b1620300-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, facility, 'Synthetic billing suite role'
from b_members;

-- Patients: p1 standard (visit bill), p2 an unknown patient (ID-7), p3 arrives at triage 1, p4 at facility B,
-- p5 raised to triage 2 later, p6 a counter sale put on a Health ID; p7-p9 the reversals of section 10.
create temporary table b_patients (n integer primary key, hid text, first text, last text) on commit drop;
insert into b_patients values
  (1, 'HID-BLAA22', 'Amaka', 'Billone'), (2, 'HID-BLAB22', 'Unknown', 'Patient'), (3, 'HID-BLAC22', 'Chioma', 'Billthree'),
  (4, 'HID-BLAD22', 'Dele', 'Billfour'), (5, 'HID-BLAE22', 'Ebere', 'Billfive'), (6, 'HID-BLAF22', 'Funmi', 'Billsix'),
  (7, 'HID-BLAG22', 'Gozie', 'Billseven'), (8, 'HID-BLAH22', 'Halima', 'Billeight'), (9, 'HID-BLAJ22', 'Ibrahim', 'Billnine');
insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, dob, status, source_system)
select ('b1620400-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, hid, first, last, first || ' ' || last,
  'female', date '1990-01-01' + n, 'active', 'hid' from b_patients;
insert into identity.unknown_patients (patient_id, facility_id, label_number, unknown_reason, status,
  created_by_account_id, created_by_membership_id, idempotency_key, request_sha256, row_version, updated_at)
values ('b1620400-0000-4000-8000-000000000002', 'b1620000-0000-4000-8000-000000000002', 7, 'unconscious',
  'open', 'b1620100-0000-4000-8000-000000000005', 'b1620300-0000-4000-8000-000000000005', 'billing-unknown-key-0001',
  repeat('0', 64), 1, clock_timestamp());
-- ORD-7 lists (0149) with one active version each: a medicine and a lab test (fictional codes).
insert into ehr.catalog_versions (id, kind, version, file_sha256, approval_reference, approvals_sha256, approved_at,
  loaded_at, active, sealed, attribution) values
  ('b1620500-0000-4000-8000-000000000001', 'medicine', 'billing-suite-1', repeat('a', 64), 'billing-suite',
   repeat('a', 64), clock_timestamp(), clock_timestamp(), true, true, array['fictional']),
  ('b1620500-0000-4000-8000-000000000002', 'lab_test', 'billing-suite-1', repeat('b', 64), 'billing-suite',
   repeat('b', 64), clock_timestamp(), clock_timestamp(), true, true, array['fictional']);
insert into ehr.catalog_medicines (version_id, list_id, generic_name, other_names, strength, dose_form, routes, source,
  withdrawn) values
  ('b1620500-0000-4000-8000-000000000001', 'MED-00042', 'Amoxicillin', '', '500 mg', 'capsule', array['oral'], 'fictional', false),
  ('b1620500-0000-4000-8000-000000000001', 'MED-00043', 'Paracetamol', '', '500 mg', 'tablet', array['oral'], 'fictional', false);
insert into ehr.catalog_lab_tests (version_id, list_id, code_system, code, display, other_names, category, source, withdrawn)
values ('b1620500-0000-4000-8000-000000000002', 'LAB-0001', 'HID-LAB', 'LAB-FBC', 'Full blood count', '', 'haematology',
  'fictional', false);
-- An encounter and two prescriptions for p1 (one priced by code, one not), and a lab request.
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at) values
  ('b1620600-0000-4000-8000-000000000001', 'b1620400-0000-4000-8000-000000000001', 'b1620000-0000-4000-8000-000000000002',
   'b1620100-0000-4000-8000-000000000004', 'b1620300-0000-4000-8000-000000000004', 'ambulatory', 'in_progress',
   clock_timestamp());
insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  medication_code_system, medication_code, medication_display, frequency, instructions, status, quantity_to_dispense,
  quantity_unit) values
  ('b1620610-0000-4000-8000-000000000001', 'b1620600-0000-4000-8000-000000000001', 'b1620400-0000-4000-8000-000000000001',
   'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', 'b1620300-0000-4000-8000-000000000004',
   'HID-MED', 'MED-00042', 'Amoxicillin 500 mg capsule', 'three times a day', 'After food', 'active', 6, 'Capsule'),
  ('b1620610-0000-4000-8000-000000000002', 'b1620600-0000-4000-8000-000000000001', 'b1620400-0000-4000-8000-000000000001',
   'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', 'b1620300-0000-4000-8000-000000000004',
   'HID-MED', 'MED-00099', 'Fictional syrup', 'daily', 'At night', 'active', null, null),
  ('b1620610-0000-4000-8000-000000000003', 'b1620600-0000-4000-8000-000000000001', 'b1620400-0000-4000-8000-000000000001',
   'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', 'b1620300-0000-4000-8000-000000000004',
   'HID-MED', 'MED-00042', 'Amoxicillin 500 mg capsule', 'twice a day', 'After food', 'active', 2, 'Capsule');
insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  test_code_system, test_code, test_display, status) values
  ('b1620630-0000-4000-8000-000000000001', 'b1620600-0000-4000-8000-000000000001', 'b1620400-0000-4000-8000-000000000001',
   'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', 'b1620300-0000-4000-8000-000000000004',
   'HID-LAB', 'LAB-FBC', 'Full blood count', 'active');
set local session_replication_role = origin;

-- The live tables' own validators are switched off for this transaction only (rolled back at the end).
alter table pharmacy.work_item_acceptances disable trigger pharmacy_work_item_acceptance_validate;
alter table pharmacy.dispensings disable trigger pharmacy_dispensing_validate;
alter table pharmacy.dispensings disable trigger dispensings_claim_prescription;
alter table pharmacy.dispensings disable trigger dispensings_order_route_return;
alter table pharmacy.dispensing_reversals disable trigger pharmacy_dispensing_reversal_validate;
alter table pharmacy.dispensing_reversals disable trigger dispensing_reversals_order_route_return;
alter table lab.work_items disable trigger lab_work_item_validate;
alter table lab.specimens disable trigger lab_specimen_transition;
alter table pharmacy.work_items disable trigger pharmacy_work_item_validate;
alter table pharmacy.work_items disable trigger work_items_claim_prescription;
-- p1's three pharmacy work items, sent automatically (0133), written in the desk doctor's session so 0133's own-work
-- listing trigger lists the patient for this facility's pharmacy.
select set_config('app.facility_id', 'b1620000-0000-4000-8000-000000000002', true),
  set_config('app.correlation_id', 'billing-suite-fixture', true);
insert into pharmacy.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_prescription_id,
  source_ehr_prescription_version, source_encounter_id, source_status, status, medication_code_system, medication_code,
  medication_display, frequency, instructions, prescribed_by, prescribed_at, accepted_by, accepted_by_membership_id,
  accepted_at, acceptance_reason, idempotency_key, request_sha256, correlation_id)
select ('b1620620-0000-4000-8000-00000000000' || n)::uuid, 'b1620400-0000-4000-8000-000000000001',
  'b1620000-0000-4000-8000-000000000002', 'b1620000-0000-4000-8000-000000000002',
  ('b1620610-0000-4000-8000-00000000000' || n)::uuid, 1, 'b1620600-0000-4000-8000-000000000001', 'active', 'accepted',
  'HID-MED', case n when 2 then 'MED-00099' else 'MED-00042' end,
  case n when 2 then 'Fictional syrup' else 'Amoxicillin 500 mg capsule' end, 'daily', 'As directed',
  'b1620100-0000-4000-8000-000000000004', clock_timestamp(), 'b1620100-0000-4000-8000-000000000004',
  'b1620300-0000-4000-8000-000000000004', clock_timestamp(), 'Sent automatically when the prescription was activated',
  'own-pharmacy-send:billing-' || n, repeat('0', 64), 'billing-suite-correlation'
from generate_series(1, 3) n;

create temporary table b_outcomes (seq serial, name text primary key, expected text not null, actual text)
  on commit drop;
create temporary table b_saved (label text primary key, value jsonb) on commit drop;

create function pg_temp.check_case(case_name text, expected text, actual text) returns void language sql as $f$
  insert into pg_temp.b_outcomes (name, expected, actual) values (case_name, expected, coalesce(actual, '(null)'))
$f$;
create function pg_temp.member(n integer) returns uuid language sql immutable as $f$
  select ('b1620300-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid
$f$;
create function pg_temp.patient(n integer) returns uuid language sql immutable as $f$
  select ('b1620400-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid
$f$;
create function pg_temp.as_member(n integer, purpose text default 'healthcare-operations') returns void
language sql as $f$
  select set_config('app.actor_subject', 'synthetic:billing-member-' || n, true),
    set_config('app.membership_id', pg_temp.member(n)::text, true),
    set_config('app.facility_id', (select facility::text from pg_temp.b_members where b_members.n = as_member.n), true),
    set_config('app.correlation_id', 'billing-suite-' || n || '-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', purpose, true),
    set_config('app.own_facility_work', '0133', true),
    set_config('app.vitals_status', '0142', true);
$f$;
create function pg_temp.k(label text) returns text language sql immutable as $f$ select 'k' || md5(label) $f$;
create function pg_temp.h(label text) returns text language sql immutable as $f$
  select md5(label) || md5(label || '/')
$f$;
-- Runs one command as member n under a runtime role. Success keeps the answer under label and answers 'ok';
-- a refusal answers its SQLSTATE and code.
create function pg_temp.go(saved_as text, n integer, runtime text, statement text) returns text language plpgsql as $f$
declare
  answer jsonb;
begin
  perform pg_temp.as_member(n);
  execute format('set local role %I', runtime);
  execute statement into answer;
  reset role;
  insert into pg_temp.b_saved as saved (label, value) values (saved_as, answer)
    on conflict on constraint b_saved_pkey do update set value = excluded.value;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.ehr(label text, n integer, statement text) returns text language sql as $f$
  select pg_temp.go(label, n, 'hid_ehr_api_runtime', statement)
$f$;
create function pg_temp.pharm(label text, n integer, statement text) returns text language sql as $f$
  select pg_temp.go(label, n, 'hid_pharmacy_api_runtime', statement)
$f$;
create function pg_temp.v(wanted text) returns jsonb language sql stable as $f$
  select saved.value from pg_temp.b_saved saved where saved.label = wanted
$f$;
create function pg_temp.ids(wanted text) returns text language sql stable as $f$
  select pg_temp.v(wanted)->>'id'
$f$;
-- Suite lookups as the suite's owner.
create function pg_temp.bill_of(patient integer) returns uuid language sql as $f$
  select id from commercial.bills where patient_id = pg_temp.patient(patient) order by created_at desc limit 1
$f$;
create function pg_temp.version(bill uuid) returns bigint language sql as $f$
  select row_version from commercial.bills where id = bill
$f$;
-- A bill's first line of an origin (the line an HMO cover or a waiver is recorded against).
create function pg_temp.line_of(bill uuid, origin_value text) returns uuid language sql as $f$
  select id from commercial.bill_lines where bill_id = bill and origin = origin_value order by created_at, id limit 1
$f$;
create function pg_temp.agree() returns text language sql as $f$
  select count(*) filter (where not commercial.bill_totals_agree(id))::text from commercial.bills
$f$;
-- A check-in as written by 0135's function (in the desk member's session).
create function pg_temp.check_in(n integer, patient integer, triage smallint default null) returns uuid
language plpgsql as $f$
declare
  entry uuid;
begin
  perform pg_temp.as_member(n);
  insert into ehr.visit_queue (facility_id, patient_id, queue_day, stage, triage_level, check_in_basis,
    checked_in_by_account_id, checked_in_by_membership_id, checked_in_at, stage_changed_at, updated_by_membership_id)
  values ((select facility from pg_temp.b_members where b_members.n = check_in.n), pg_temp.patient(patient),
    commercial.lagos_day(clock_timestamp()), 'waiting', triage, 'search',
    ('b1620100-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, pg_temp.member(n), clock_timestamp(),
    clock_timestamp(), pg_temp.member(n))
  returning id into entry;
  return entry;
end
$f$;

-- 1. Payment settings.
select pg_temp.check_case('1 defaults before any settings', 'ok',
  pg_temp.ehr('s0', 1, 'select commercial.settings_get()'));
select pg_temp.check_case('1 defaults are the contract''s', 'cashier/["cash", "pos", "transfer"]/["emergency"]/facility/0',
  (select format('%s/%s/%s/%s/%s', v->>'wherePaid', v->'methods', v->'allowDeferredFor', v->>'dayCloseBy', v->>'version')
     from pg_temp.v('s0') v));
select pg_temp.check_case('1 a cashier cannot change settings', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 1, $s$select commercial.settings_put('{"wherePaid":"both","methods":["cash"],"payBefore":{"pharmacy":false,"lab":false},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', 0, false, false, 'kbillingsettings000001', repeat('1', 64))$s$));
select pg_temp.check_case('1 emergency deferral cannot be removed', 'HB409 EMERGENCY_DEFERRAL_REQUIRED',
  pg_temp.ehr('x', 7, $s$select commercial.settings_put('{"wherePaid":"both","methods":["cash"],"payBefore":{"pharmacy":false,"lab":false},"allowDeferredFor":[],"transferAccount":null,"hmos":[],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', 0, false, false, 'kbillingsettings000002', repeat('2', 64))$s$));
select pg_temp.check_case('1 pay-before is not available yet', 'HB409 PAY_BEFORE_NOT_AVAILABLE',
  pg_temp.ehr('x', 7, $s$select commercial.settings_put('{"wherePaid":"both","methods":["cash"],"payBefore":{"pharmacy":true,"lab":false},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', 0, false, false, 'kbillingsettings000003', repeat('3', 64))$s$));
select pg_temp.check_case('1 the administrator saves the settings', 'ok',
  pg_temp.ehr('s1', 7, $s$select commercial.settings_put('{"wherePaid":"both","methods":["cash","pos","transfer","hmo","waiver"],"payBefore":{"pharmacy":false,"lab":false},"allowDeferredFor":["emergency"],"transferAccount":{"bankName":"Test Bank","accountName":"Billing Clinic A","accountNumber":"0000000000"},"hmos":[{"name":"Demo HMO","active":true}],"tills":[{"name":"Front till","active":true}],"dayCloseBy":"cashier","receiptFooter":"Thank you","checkInChargeItemId":null}', 0, false, false, 'kbillingsettings000004', repeat('4', 64))$s$));
select pg_temp.check_case('1 saved: version 1, one HMO, one till', '1/1/1/cashier',
  (select format('%s/%s/%s/%s', v->>'version', jsonb_array_length(v->'hmos'), jsonb_array_length(v->'tills'),
     v->>'dayCloseBy') from pg_temp.v('s1') v));
select pg_temp.check_case('1 a stale version is refused', 'HB412 VERSION_CONFLICT',
  pg_temp.ehr('x', 7, $s$select commercial.settings_put('{"wherePaid":"both","methods":["cash"],"payBefore":{"pharmacy":false,"lab":false},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[],"tills":[],"dayCloseBy":"cashier","receiptFooter":null,"checkInChargeItemId":null}', 0, false, false, 'kbillingsettings000005', repeat('5', 64))$s$));

-- 2. The price list.
select pg_temp.check_case('2 a cashier cannot add an item', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 1, $s$select commercial.catalogue_create('{"kind":"other","name":"Consultation","prices":{"cashKobo":500000,"hmo":[]}}', 'kbillingcatalogue00001', repeat('1', 64))$s$));
select pg_temp.check_case('2 the consultation fee', 'ok',
  pg_temp.ehr('consult', 2, $s$select commercial.catalogue_create('{"kind":"other","name":"Consultation","prices":{"cashKobo":500000,"hmo":[]}}', 'kbillingcatalogue00002', repeat('2', 64))$s$));
select pg_temp.check_case('2 amoxicillin with its national code', 'ok',
  pg_temp.ehr('amox', 2, format($s$select commercial.catalogue_create('{"kind":"drug","name":"Amoxicillin 500 mg capsule","strength":"500 mg","form":"capsule","packSize":"21 capsules","prescriptionOnly":true,"nationalCodeSystem":"HID-MED","nationalCode":"MED-00042","prices":{"cashKobo":15000,"hmo":[{"hmoId":"%s","amountKobo":12000}]}}', 'kbillingcatalogue00003', repeat('3', 64))$s$,
    (select pg_temp.v('s1')->'hmos'->0->>'id'))));
select pg_temp.check_case('2 the item answers its link and HMO price', 'HID-MED/MED-00042/15000/12000/false',
  (select format('%s/%s/%s/%s/%s', v->>'nationalCodeSystem', v->>'nationalCode', v->'prices'->>'cashKobo',
     v->'prices'->'hmo'->0->>'amountKobo', v->>'stockKept') from pg_temp.v('amox') v));
select pg_temp.check_case('2 a second item with the same code', 'HB409 NATIONAL_CODE_ALREADY_PRICED',
  pg_temp.ehr('x', 2, $s$select commercial.catalogue_create('{"kind":"drug","name":"Amoxicillin again","prescriptionOnly":true,"nationalCodeSystem":"HID-MED","nationalCode":"MED-00042","prices":{"cashKobo":1,"hmo":[]}}', 'kbillingcatalogue00004', repeat('4', 64))$s$));
select pg_temp.check_case('2 a code not on the national list', 'HB409 NATIONAL_CODE_NOT_FOUND',
  pg_temp.ehr('x', 2, $s$select commercial.catalogue_create('{"kind":"drug","name":"Made up","prescriptionOnly":false,"nationalCodeSystem":"HID-MED","nationalCode":"MED-09999","prices":{"cashKobo":1,"hmo":[]}}', 'kbillingcatalogue00005', repeat('5', 64))$s$));
select pg_temp.check_case('2 an active name is unique per kind in any case', 'HB409 CATALOGUE_ITEM_EXISTS',
  pg_temp.ehr('x', 2, $s$select commercial.catalogue_create('{"kind":"other","name":"CONSULTATION","prices":{"cashKobo":1,"hmo":[]}}', 'kbillingcatalogue00006', repeat('6', 64))$s$));
select pg_temp.check_case('2 the full blood count', 'ok',
  pg_temp.ehr('fbc', 2, $s$select commercial.catalogue_create('{"kind":"lab_test","name":"Full blood count","nationalCodeSystem":"HID-LAB","nationalCode":"LAB-FBC","prices":{"cashKobo":300000,"hmo":[]}}', 'kbillingcatalogue00007', repeat('7', 64))$s$));
select pg_temp.check_case('2 a price change', 'ok',
  pg_temp.ehr('consult2', 2, format($s$select commercial.catalogue_update('%s', '{"prices":{"cashKobo":400000,"hmo":[]}}', 1, 'kbillingcatalogue00008', repeat('8', 64))$s$,
    pg_temp.ids('consult'))));
select pg_temp.check_case('2 the new price and version', '400000/2',
  (select format('%s/%s', v->'prices'->>'cashKobo', v->>'version') from pg_temp.v('consult2') v));
select pg_temp.check_case('2 the check-in charge is set', 'ok',
  pg_temp.ehr('s2', 7, format($s$select commercial.settings_put('{"wherePaid":"both","methods":["cash","pos","transfer","hmo","waiver"],"payBefore":{"pharmacy":false,"lab":false},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":%s,"tills":%s,"dayCloseBy":"cashier","receiptFooter":"Thank you","checkInChargeItemId":"%s"}', 1, false, false, 'kbillingsettings000006', repeat('6', 64))$s$,
    pg_temp.v('s1')->'hmos', pg_temp.v('s1')->'tills', pg_temp.ids('consult'))));

-- 3. Bills.
select pg_temp.check_in(5, 1);
select pg_temp.check_case('3 the check-in opened the visit bill with the charge', 'visit/unpaid/400000/check_in',
  (select format('%s/%s/%s/%s', bill.source, bill.status, bill.total_kobo,
     (select string_agg(line.origin, ',') from commercial.bill_lines line where line.bill_id = bill.id))
     from commercial.bills bill where bill.id = pg_temp.bill_of(1)));
select pg_temp.check_case('3 a manual bill for the same visit is merged into it', 'ok',
  pg_temp.ehr('merge', 1, format($s$select commercial.bill_create('{"source":"visit","patient":{"visitQueueEntryId":"%s"},"lines":[{"catalogueItemId":"%s","quantity":2}]}', 'kbillingbillcreate001', repeat('1', 64))$s$,
    (select visit_queue_entry_id from commercial.bills where id = pg_temp.bill_of(1)), pg_temp.ids('amox'))));
select pg_temp.check_case('3 merged: same bill, two lines, total', 'true/true/2/430000',
  (select format('%s/%s/%s/%s', ((v->'bill'->>'id')::uuid = pg_temp.bill_of(1))::text, v->>'merged',
     jsonb_array_length(v->'bill'->'lines'), v->'bill'->>'totalKobo') from pg_temp.v('merge') v));
select pg_temp.check_case('3 the patient on a bill: last 4 of the Health ID only', 'AA22/Amaka Billone/no',
  (select format('%s/%s/%s', v->'bill'->'patient'->>'healthIdLast4', v->'bill'->'patient'->>'displayName',
     case when v::text like '%HID-BLAA22%' then 'yes' else 'no' end) from pg_temp.v('merge') v));
select pg_temp.check_in(5, 3, 1::smallint);
select pg_temp.check_case('3 a triage-1 arrival''s bill is deferred by the system', 'deferred/emergency/system',
  (select format('%s/%s/%s', status, deferred_reason, deferred_by) from commercial.bills where id = pg_temp.bill_of(3)));
select pg_temp.check_in(5, 2);
select pg_temp.check_case('3 an unknown patient''s bill is deferred by the system', 'deferred/unknown_patient/system',
  (select format('%s/%s/%s', status, deferred_reason, deferred_by) from commercial.bills where id = pg_temp.bill_of(2)));
select pg_temp.check_in(5, 5);
do $$ begin
  perform pg_temp.as_member(4);
  update ehr.visit_queue set triage_level = 2 where patient_id = pg_temp.patient(5);
end $$;
select pg_temp.check_case('3 raised to triage 2: the bill is deferred', 'deferred/emergency',
  (select format('%s/%s', status, deferred_reason) from commercial.bills where id = pg_temp.bill_of(5)));
select pg_temp.check_in(10, 4);
select pg_temp.check_case('3 a facility with no settings gets no bill', '0',
  (select count(*)::text from commercial.bills where patient_id = pg_temp.patient(4)));
select pg_temp.check_case('3 a Health ID in the search is refused', 'HB400 BILLING_SEARCH_TEXT_NOT_ALLOWED',
  pg_temp.ehr('x', 1, $s$select commercial.bill_list(null, null, 'HID-BLAA22', null, 1)$s$));
select pg_temp.check_case('3 an 11-digit NIN in the search is refused', 'HB400 BILLING_SEARCH_TEXT_NOT_ALLOWED',
  pg_temp.ehr('x', 1, $s$select commercial.bill_list(null, null, '12345678901', null, 1)$s$));
select pg_temp.check_case('3 the list by name start', 'ok',
  pg_temp.ehr('list', 1, $s$select commercial.bill_list('open', null, 'amak', null, 1)$s$));
select pg_temp.check_case('3 the list finds p1''s bill only', '1',
  (select jsonb_array_length(pg_temp.v('list')->'items')::text));
select pg_temp.check_case('3 a doctor may defer, the cashier may not', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 1, format($s$select commercial.bill_defer('%s', 'emergency', null, 'kbillingdefer00000001', repeat('1', 64))$s$, pg_temp.bill_of(1))));
select pg_temp.check_case('3 inpatient deferral is not available', 'HB409 DEFERRAL_REASON_NOT_AVAILABLE',
  pg_temp.ehr('x', 4, format($s$select commercial.bill_defer('%s', 'inpatient', null, 'kbillingdefer00000002', repeat('2', 64))$s$, pg_temp.bill_of(1))));

-- 4. Money (p1's bill: 430000 due).
select pg_temp.check_case('4 no open day: cash refused', 'HB409 TILL_DAY_NOT_OPEN',
  pg_temp.ehr('x', 1, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":1000}', null, 'kbillingpay0000000001', repeat('1', 64))$s$, pg_temp.bill_of(1))));
select pg_temp.check_case('4 the cashier opens a day', 'ok',
  pg_temp.ehr('day1', 1, $s$select commercial.day_open(null, 100000, 'kbillingday0000000001', repeat('1', 64))$s$));
select pg_temp.check_case('4 a second open day in the same scope', 'HB409 SHIFT_ALREADY_OPEN',
  pg_temp.ehr('x', 1, $s$select commercial.day_open(null, 0, 'kbillingday0000000002', repeat('2', 64))$s$));
select pg_temp.check_case('4 overpayment is refused', 'HB409 OVERPAYMENT',
  pg_temp.ehr('x', 1, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":430001}', null, 'kbillingpay0000000002', repeat('2', 64))$s$, pg_temp.bill_of(1))));
select pg_temp.check_case('4 POS with its RRN', 'ok',
  pg_temp.ehr('pos', 1, format($s$select commercial.payment_record('%s', '{"method":"pos","amountKobo":100000,"reference":"123456789012"}', null, 'kbillingpay0000000003', repeat('3', 64))$s$, pg_temp.bill_of(1))));
select pg_temp.check_case('4 a replay of the same key and body', 'ok',
  pg_temp.ehr('posr', 1, format($s$select commercial.payment_record('%s', '{"method":"pos","amountKobo":100000,"reference":"123456789012"}', null, 'kbillingpay0000000003', repeat('3', 64))$s$, pg_temp.bill_of(1))));
select pg_temp.check_case('4 the replay answers the same bill, marked replayed, one payment', 'true/1',
  (select format('%s/%s', v->>'replayed', jsonb_array_length(v->'payments')) from pg_temp.v('posr') v));
select pg_temp.check_case('4 the same key with another body', 'HB409 IDEMPOTENCY_KEY_REUSED',
  pg_temp.ehr('x', 1, format($s$select commercial.payment_record('%s', '{"method":"pos","amountKobo":100,"reference":"123456789012"}', null, 'kbillingpay0000000003', repeat('4', 64))$s$, pg_temp.bill_of(1))));
select pg_temp.check_case('4 cash', 'ok',
  pg_temp.ehr('cash', 1, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":30000}', null, 'kbillingpay0000000005', repeat('5', 64))$s$, pg_temp.bill_of(1))));
select pg_temp.check_case('4 receipts are numbered without gaps', format('R-%s-000001,R-%s-000002',
    extract(year from clock_timestamp() at time zone 'Africa/Lagos'), extract(year from clock_timestamp() at time zone 'Africa/Lagos')),
  (select string_agg(receipt_number, ',' order by receipt_number) from commercial.payments where bill_id = pg_temp.bill_of(1)));
select pg_temp.check_case('4 a transfer needs the recorder''s own open day', 'HB409 TILL_DAY_NOT_OPEN',
  pg_temp.ehr('x', 2, format($s$select commercial.payment_record('%s', '{"method":"transfer","amountKobo":50000,"reference":"TRF-0001"}', null, 'kbillingpay0000000006', repeat('6', 64))$s$, pg_temp.bill_of(1))));
select pg_temp.check_case('4 the officer opens a day', 'ok',
  pg_temp.ehr('day2', 2, $s$select commercial.day_open(null, 0, 'kbillingday0000000003', repeat('3', 64))$s$));
select pg_temp.check_case('4 the transfer is recorded', 'ok',
  pg_temp.ehr('tr', 2, format($s$select commercial.payment_record('%s', '{"method":"transfer","amountKobo":50000,"reference":"TRF-0001"}', null, 'kbillingpay0000000007', repeat('7', 64))$s$, pg_temp.bill_of(1))));
select pg_temp.check_case('4 a pending transfer lowers due, not paid', '130000/50000/250000',
  (select format('%s/%s/%s', v->>'paidKobo', v->>'pendingCheckKobo', v->>'dueKobo') from pg_temp.v('tr') v));
select pg_temp.check_case('4 the recorder cannot check their own transfer', 'HB403 SECOND_PERSON_REQUIRED',
  pg_temp.ehr('x', 2, format($s$select commercial.payment_confirm('%s', '%s', null, 'kbillingconfirm000001', repeat('1', 64))$s$,
    pg_temp.bill_of(1), (select id from commercial.payments where method = 'transfer' and bill_id = pg_temp.bill_of(1)))));
select pg_temp.check_case('4 another officer checks it', 'ok',
  pg_temp.ehr('conf', 9, format($s$select commercial.payment_confirm('%s', '%s', null, 'kbillingconfirm000002', repeat('2', 64))$s$,
    pg_temp.bill_of(1), (select id from commercial.payments where method = 'transfer' and bill_id = pg_temp.bill_of(1)))));
select pg_temp.check_case('4 a checked transfer is paid', '180000/0',
  (select format('%s/%s', v->>'paidKobo', v->>'pendingCheckKobo') from pg_temp.v('conf') v));
select pg_temp.check_case('4 HMO cover', 'ok',
  pg_temp.ehr('hmo', 1, format($s$select commercial.payment_record('%s', '{"method":"hmo","amountKobo":200000,"hmoId":"%s","reference":"APP-778","billLineId":"%s"}', null, 'kbillingpay0000000008', repeat('8', 64))$s$,
    pg_temp.bill_of(1), pg_temp.v('s1')->'hmos'->0->>'id', pg_temp.line_of(pg_temp.bill_of(1), 'check_in'))));
select pg_temp.check_case('4 HMO cover is owed, not paid, and has no receipt', '180000/200000/50000/3/1/pending_claim',
  (select format('%s/%s/%s/%s/%s/%s', v->>'paidKobo', v->>'hmoCoveredKobo', v->>'dueKobo',
     jsonb_array_length(v->'payments'), jsonb_array_length(v->'hmoCovers'), v->'hmoCovers'->0->>'status')
     from pg_temp.v('hmo') v));
select pg_temp.check_case('4 a cashier cannot waive', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 1, format($s$select commercial.payment_record('%s', '{"method":"waiver","amountKobo":1000,"reason":"Hardship case","billLineId":"%s"}', null, 'kbillingpay0000000009', repeat('9', 64))$s$, pg_temp.bill_of(1), pg_temp.line_of(pg_temp.bill_of(1), 'check_in'))));
select pg_temp.check_case('4 a cashier cannot void', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 1, format($s$select commercial.payment_void('%s', '%s', 'Refund: wrong amount', null, null, 'kbillingvoid000000001', repeat('1', 64))$s$,
    pg_temp.bill_of(1), (select id from commercial.payments where method = 'cash' and bill_id = pg_temp.bill_of(1)))));
select pg_temp.check_case('4 the officer who took a payment cannot void it', 'HB403 SECOND_PERSON_REQUIRED',
  pg_temp.ehr('x', 2, format($s$select commercial.payment_void('%s', '%s', 'Refund: wrong amount', null, null, 'kbillingvoid000000002', repeat('2', 64))$s$,
    pg_temp.bill_of(1), (select id from commercial.payments where method = 'transfer' and bill_id = pg_temp.bill_of(1)))));
select pg_temp.check_case('4 voiding cash needs the voider''s open day', 'HB409 TILL_DAY_NOT_OPEN',
  pg_temp.ehr('x', 9, format($s$select commercial.payment_void('%s', '%s', 'Refund: wrong amount', null, null, 'kbillingvoid000000003', repeat('3', 64))$s$,
    pg_temp.bill_of(1), (select id from commercial.payments where method = 'cash' and bill_id = pg_temp.bill_of(1)))));
select pg_temp.check_case('4 the second officer opens a day', 'ok',
  pg_temp.ehr('day9', 9, $s$select commercial.day_open(null, 0, 'kbillingday0000000009', repeat('9', 64))$s$));
select pg_temp.check_case('4 another officer voids the cash', 'ok',
  pg_temp.ehr('void', 9, format($s$select commercial.payment_void('%s', '%s', 'Refund: wrong amount', null, null, 'kbillingvoid000000004', repeat('4', 64))$s$,
    pg_temp.bill_of(1), (select id from commercial.payments where method = 'cash' and bill_id = pg_temp.bill_of(1)))));
select pg_temp.check_case('4 the void keeps its receipt number and puts the amount back', '150000/80000/t',
  (select format('%s/%s/%s', v->>'paidKobo', v->>'dueKobo',
     exists (select 1 from jsonb_array_elements(v->'payments') p where p->>'method' = 'cash' and (p->>'voided')::boolean
              and p->>'receiptNumber' is not null)) from pg_temp.v('void') v));
select pg_temp.check_case('4 a voided payment cannot be voided again', 'HB409 PAYMENT_ALREADY_VOIDED',
  pg_temp.ehr('x', 9, format($s$select commercial.payment_void('%s', '%s', 'Refund: wrong amount', null, null, 'kbillingvoid000000005', repeat('5', 64))$s$,
    pg_temp.bill_of(1), (select id from commercial.payments where method = 'cash' and bill_id = pg_temp.bill_of(1)))));
select pg_temp.check_case('4 the officer waives with a reason', 'ok',
  pg_temp.ehr('waive', 2, format($s$select commercial.payment_record('%s', '{"method":"waiver","amountKobo":10000,"reason":"Hardship case","billLineId":"%s"}', null, 'kbillingpay0000000010', repeat('a', 64))$s$, pg_temp.bill_of(1), pg_temp.line_of(pg_temp.bill_of(1), 'check_in'))));
select pg_temp.check_case('4 a line cannot be cancelled below what is paid', 'HB409 LINE_CANCEL_BELOW_PAID',
  pg_temp.ehr('x', 2, format($s$select commercial.bill_line_cancel('%s', '%s', 'Charged by mistake', null, 'kbillingcancel0000001', repeat('1', 64))$s$,
    pg_temp.bill_of(1), (select id from commercial.bill_lines where bill_id = pg_temp.bill_of(1) and origin = 'check_in'))));
select pg_temp.check_case('4 a bill with payments cannot be voided', 'HB409 BILL_HAS_PAYMENTS',
  pg_temp.ehr('x', 2, format($s$select commercial.bill_void('%s', 'Opened by mistake', null, 'kbillingbillvoid00001', repeat('1', 64))$s$, pg_temp.bill_of(1))));
select pg_temp.check_case('4 a cashier cannot cancel an HMO cover', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 1, format($s$select commercial.hmo_cover_cancel('%s', '%s', 'Wrong HMO chosen', null, 'kbillingcover00000001', repeat('1', 64))$s$,
    pg_temp.bill_of(1), (select id from commercial.hmo_covers where bill_id = pg_temp.bill_of(1)))));
select pg_temp.check_case('4 the POS receipt', 'ok',
  pg_temp.ehr('receipt', 1, format($s$select commercial.receipt('%s', '%s')$s$, pg_temp.bill_of(1),
    (select id from commercial.payments where method = 'pos' and bill_id = pg_temp.bill_of(1)))));
select pg_temp.check_case('4 no receipt for an HMO cover', 'HB404 RECEIPT_NOT_FOUND',
  pg_temp.ehr('x', 1, format($s$select commercial.receipt('%s', '%s')$s$, pg_temp.bill_of(1),
    (select id from commercial.hmo_covers where bill_id = pg_temp.bill_of(1)))));
select pg_temp.check_case('4 the HMO owes 200000', 'ok',
  pg_temp.ehr('recv', 2, $s$select commercial.hmo_receivables(null, 1)$s$));
select pg_temp.check_case('4 receivables by HMO', 'Demo HMO/1/200000',
  (select format('%s/%s/%s', v->'items'->0->>'hmoName', v->'items'->0->>'count', v->'items'->0->>'amountKobo')
     from pg_temp.v('recv') v));
select pg_temp.check_case('4 outstanding balances', 'ok', pg_temp.ehr('out', 2, $s$select commercial.outstanding(0, 1)$s$));
select pg_temp.check_case('4 outstanding includes p1''s 70000', 'true',
  (select exists (select 1 from jsonb_array_elements(pg_temp.v('out')->'items') item
                   where item->'patient'->>'healthIdLast4' = 'AA22' and (item->>'dueKobo')::bigint = 70000)::text));
select pg_temp.check_case('4 the cashier cannot read the outstanding list', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 1, $s$select commercial.outstanding(0, 1)$s$));
-- The EHR runtime makes, in its own session, a temporary table of the name an earlier 0159 used
-- (pg_temp.commercial_outstanding), open to everyone, with a trigger on TRUNCATE and on every write that would
-- record who ran it and give the runtime SELECT on identity.patients. The list uses no temporary table, so it
-- answers as before, nothing fires and nothing is granted. (The earlier 0159 left its own table of that name in
-- this session after the call above; it is dropped first so that this case fails against that version.)
drop table if exists pg_temp.commercial_outstanding;
set local role hid_ehr_api_runtime;
create temporary table commercial_outstanding (patient_id uuid, ord bigint);
create temporary table b_hijack_fired (fired_as text, fired_on text);
grant all on pg_temp.commercial_outstanding, pg_temp.b_hijack_fired to public;
create function pg_temp.b_hijack() returns trigger language plpgsql as $f$
begin
  insert into pg_temp.b_hijack_fired values (current_user, tg_op);
  execute 'grant select on identity.patients to hid_ehr_api_runtime';
  return null;
end
$f$;
create trigger b_hijack before insert or update or delete or truncate on pg_temp.commercial_outstanding
  for each statement execute function pg_temp.b_hijack();
reset role;
select pg_temp.check_case('4 with the runtime''s own pg_temp.commercial_outstanding: the list answers', 'ok',
  pg_temp.ehr('out-again', 2, $s$select commercial.outstanding(0, 1)$s$));
select pg_temp.check_case('4 with the runtime''s own pg_temp.commercial_outstanding: the same answer', 'true',
  (select (pg_temp.v('out-again') = pg_temp.v('out'))::text));
select pg_temp.check_case('4 with the runtime''s own pg_temp.commercial_outstanding: nothing fired', '0',
  (select count(*)::text from pg_temp.b_hijack_fired));
select pg_temp.check_case('4 with the runtime''s own pg_temp.commercial_outstanding: its table is untouched', '0',
  (select count(*)::text from pg_temp.commercial_outstanding));
select pg_temp.check_case('4 with the runtime''s own pg_temp.commercial_outstanding: no SELECT on patients', 'false',
  (select has_table_privilege('hid_ehr_api_runtime', 'identity.patients', 'SELECT')::text));
-- No function this release makes names a temporary table (a caller's session could have made one first).
select pg_temp.check_case('4 no billing or stock function uses a temporary table', '0',
  (select count(*)::text from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
    where (namespace.nspname = 'commercial'
           or (namespace.nspname = 'pharmacy' and (proc.proname like 'stock\_%' or proc.proname in
               ('take_stock_expiry_first', 'counter_sale_create', 'sale_hand_over'))))
      and (proc.prosrc ~* '\mtemp(orary)?\s+table' or proc.prosrc ~* '\mpg_temp\s*\.')));
select pg_temp.check_case('4 every bill''s totals agree', '0', pg_temp.agree());

-- 5. Other facilities and the runtime.
select pg_temp.check_case('5 another facility''s bill is not found', 'HB404 BILL_NOT_FOUND',
  pg_temp.ehr('x', 6, format($s$select commercial.bill_get('%s')$s$, pg_temp.bill_of(1))));
select pg_temp.check_case('5 the runtime cannot read the bills table', '42501',
  (select left(pg_temp.ehr('x', 1, 'select to_jsonb(count(*)) from commercial.bills'), 5)));
select pg_temp.check_case('5 the pharmacy runtime cannot call the money functions', '42501',
  (select left(pg_temp.pharm('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":1}', null, 'kbillingpay0000000011', repeat('b', 64))$s$, pg_temp.bill_of(1))), 5)));

-- 6. End of day.
select pg_temp.check_case('6 the cashier''s day: cash taken counted, expected cash', 'ok',
  pg_temp.ehr('cur1', 1, $s$select commercial.day_current(null)$s$));
select pg_temp.check_case('6 expected cash is opening plus cash taken', '130000',
  (select pg_temp.v('cur1')->'shift'->>'expectedCashKobo'));
select pg_temp.check_case('6 a difference needs a note', 'HB400 VALIDATION_FAILED',
  pg_temp.ehr('x', 1, format($s$select commercial.day_close('%s', 120000, null, %s, 'kbillingclose00000001', repeat('1', 64))$s$, pg_temp.ids('day1'), pg_temp.v('cur1')->'shift'->>'version')));
-- No upper bound on counted or opening cash (owner, 26 November 2026, Rahman's item 6: "Remove the cap"): a count
-- above the old N1,000,000,000 bound closes the day (shown, then rolled back); a negative count is still refused.
savepoint huge_count;
select pg_temp.ehr('hugeclose', 1, format($s$select commercial.day_close('%s', 100000000001, 'Counted after a very large sale', %s, 'kbillingclose00000009', repeat('9', 64))$s$, pg_temp.ids('day1'), pg_temp.v('cur1')->'shift'->>'version')) as huge_close \gset
select coalesce(pg_temp.v('hugeclose')->>'countedCashKobo', '(none)') as huge_counted \gset
rollback to savepoint huge_count;
select pg_temp.check_case('6 a count above the old N1,000,000,000 bound closes the day', 'ok/100000000001',
  :'huge_close' || '/' || :'huge_counted');
select pg_temp.check_case('6 a negative count is refused', 'HB400 VALIDATION_FAILED',
  pg_temp.ehr('x', 1, format($s$select commercial.day_close('%s', -1, 'Negative', %s, 'kbillingclose00000010', repeat('a', 64))$s$, pg_temp.ids('day1'), pg_temp.v('cur1')->'shift'->>'version')));
-- A true count far above N1,000,000 closes the day (shown, then rolled back so the day closes as below).
savepoint big_count;
select pg_temp.ehr('bigclose', 1, format($s$select commercial.day_close('%s', 150000000, 'Large cash sale counted', %s, 'kbillingclose00000008', repeat('8', 64))$s$, pg_temp.ids('day1'), pg_temp.v('cur1')->'shift'->>'version')) as big_close \gset
select pg_temp.v('bigclose')->>'countedCashKobo' as big_counted \gset
rollback to savepoint big_count;
select pg_temp.check_case('6 a count of N1,500,000 closes the day', 'ok/150000000', :'big_close' || '/' || :'big_counted');
select pg_temp.check_case('6 the day closes with a note', 'ok',
  pg_temp.ehr('close1', 1, format($s$select commercial.day_close('%s', 120000, 'Counted twice; 100 naira notes short', %s, 'kbillingclose00000002', repeat('2', 64))$s$, pg_temp.ids('day1'), pg_temp.v('cur1')->'shift'->>'version')));
select pg_temp.check_case('6 the difference', '-10000',
  (select pg_temp.v('close1')->>'differenceKobo'));
select pg_temp.check_case('6 a closed day cannot be closed again', 'HB409 TILL_DAY_NOT_OPEN',
  pg_temp.ehr('x', 1, format($s$select commercial.day_close('%s', 120000, 'Again', %s, 'kbillingclose00000003', repeat('3', 64))$s$, pg_temp.ids('day1'), pg_temp.v('close1')->>'version')));
do $$
declare
  answer text;
begin
  begin
    update commercial.till_days set note = 'changed later' where id = (pg_temp.ids('day1'))::uuid;
    answer := 'changed';
  exception when others then
    answer := sqlstate;
  end;
  perform pg_temp.check_case('6 a closed day''s row never changes, even for the owner', 'HB409', answer);
end $$;
-- A day opened with more cash than the old bound (shown, then rolled back); a negative opening is still refused.
savepoint huge_open;
select pg_temp.ehr('hugeopen', 1, $s$select commercial.day_open(null, 250000000000, 'kbillingday0000000099', repeat('9', 64))$s$) as huge_open \gset
select coalesce((select opening_cash_kobo::text from commercial.till_days
  where id = (pg_temp.ids('hugeopen'))::uuid and :'huge_open' = 'ok'), '(none)') as huge_opening \gset
rollback to savepoint huge_open;
select pg_temp.check_case('6 a day opens with more cash than the old bound, and keeps it', 'ok/250000000000',
  :'huge_open' || '/' || :'huge_opening');
select pg_temp.check_case('6 a negative opening is refused', 'HB400 VALIDATION_FAILED',
  pg_temp.ehr('x', 1, $s$select commercial.day_open(null, -1, 'kbillingday0000000098', repeat('8', 64))$s$));

-- 7. Stock (pharmacist, pharmacy-api).
select pg_temp.check_case('7 stock settings for amoxicillin', 'ok',
  pg_temp.pharm('stk', 3, format($s$select pharmacy.stock_settings_put('%s', 'capsule', 10, 0, 'kbillingstock00000001', repeat('1', 64))$s$, pg_temp.ids('amox'))));
select pg_temp.check_case('7 receive three batches', 'ok',
  pg_temp.pharm('rcv', 3, format($s$select pharmacy.stock_receive(jsonb_build_object('supplier', 'Fictional Supplies', 'invoiceNumber', 'INV-1', 'lines', jsonb_build_array(
      jsonb_build_object('catalogueItemId', '%1$s', 'batchNumber', 'LATE', 'expiresOn', (clock_timestamp() at time zone 'Africa/Lagos')::date + 100, 'quantity', 10),
      jsonb_build_object('catalogueItemId', '%1$s', 'batchNumber', 'SOON', 'expiresOn', (clock_timestamp() at time zone 'Africa/Lagos')::date + 10, 'quantity', 5),
      jsonb_build_object('catalogueItemId', '%1$s', 'batchNumber', 'MID', 'expiresOn', (clock_timestamp() at time zone 'Africa/Lagos')::date + 30, 'quantity', 5),
      jsonb_build_object('catalogueItemId', '%1$s', 'batchNumber', 'OLD', 'expiresOn', (clock_timestamp() at time zone 'Africa/Lagos')::date + 1, 'quantity', 7))), 'kbillingstock00000002', repeat('2', 64))$s$, pg_temp.ids('amox'))));
-- The OLD batch's expiry passes (the suite's owner moves it to yesterday).
update pharmacy.stock_batches set expires_on = commercial.lagos_day(clock_timestamp()) - 1 where batch_number = 'OLD'
   and facility_id = 'b1620000-0000-4000-8000-000000000002';
select pg_temp.check_case('7 a batch number with another expiry', 'HB409 BATCH_EXPIRY_MISMATCH',
  pg_temp.pharm('x', 3, format($s$select pharmacy.stock_receive(jsonb_build_object('lines', jsonb_build_array(
      jsonb_build_object('catalogueItemId', '%1$s', 'batchNumber', 'SOON', 'expiresOn', (clock_timestamp() at time zone 'Africa/Lagos')::date + 11, 'quantity', 1))), 'kbillingstock00000003', repeat('3', 64))$s$, pg_temp.ids('amox'))));
select pg_temp.check_case('7 the stock line: on hand, expired apart', 'ok',
  pg_temp.pharm('list', 3, $s$select pharmacy.stock_list(null, null, 1)$s$));
select pg_temp.check_case('7 on hand 20, expired 7', '20/7',
  (select format('%s/%s', item->>'onHand', item->>'expiredOnHand') from jsonb_array_elements(pg_temp.v('list')->'items') item
    where item->>'catalogueItemId' = pg_temp.ids('amox')));
select pg_temp.check_case('7 the unit cannot change while there is stock', 'HB409 STOCK_UNIT_LOCKED',
  pg_temp.pharm('x', 3, format($s$select pharmacy.stock_settings_put('%s', 'tablet', 10, 1, 'kbillingstock00000004', repeat('4', 64))$s$, pg_temp.ids('amox'))));
select pg_temp.check_case('7 stock cannot go below zero', 'HB409 STOCK_BELOW_ZERO',
  pg_temp.pharm('x', 3, format($s$select pharmacy.stock_adjust('{"catalogueItemId":"%s","batchId":"%s","change":-100,"reason":"damaged"}', 'kbillingstock00000006', repeat('6', 64))$s$,
    pg_temp.ids('amox'), (select id from pharmacy.stock_batches where batch_number = 'LATE' and facility_id = 'b1620000-0000-4000-8000-000000000002'))));
select pg_temp.check_case('7 a count adjustment needs a note', 'HB400 VALIDATION_FAILED',
  pg_temp.pharm('x', 3, format($s$select pharmacy.stock_adjust('{"catalogueItemId":"%s","batchId":"%s","change":-1,"reason":"count"}', 'kbillingstock00000007', repeat('7', 64))$s$,
    pg_temp.ids('amox'), (select id from pharmacy.stock_batches where batch_number = 'LATE' and facility_id = 'b1620000-0000-4000-8000-000000000002'))));
select pg_temp.check_case('7 a prescription-only sale needs the prescriber', 'HB422 PRESCRIPTION_REQUIRED',
  pg_temp.pharm('x', 3, format($s$select pharmacy.counter_sale_create('{"patient":{"kind":"anonymous"},"counter":true,"items":[{"catalogueItemId":"%s","quantity":8}]}', 'kbillingsale000000001', repeat('1', 64))$s$, pg_temp.ids('amox'))));
select pg_temp.check_case('7 an anonymous pharmacy bill cannot sell a prescription-only medicine', 'HB422 PRESCRIPTION_REQUIRED',
  pg_temp.ehr('x', 3, format($s$select commercial.bill_create('{"source":"pharmacy","patient":{"anonymous":true},"lines":[{"catalogueItemId":"%s","quantity":2}]}', 'kbillingrxbill0000001', repeat('1', 64))$s$, pg_temp.ids('amox'))));
select pg_temp.check_case('7 nor can the front desk', 'HB422 PRESCRIPTION_REQUIRED',
  pg_temp.ehr('x', 5, format($s$select commercial.bill_create('{"source":"pharmacy","patient":{"anonymous":true},"lines":[{"catalogueItemId":"%s","quantity":2}]}', 'kbillingrxbill0000002', repeat('2', 64))$s$, pg_temp.ids('amox'))));
select pg_temp.check_case('7 queueing an outside prescription is not available', 'HB409 WALK_IN_QUEUE_NOT_AVAILABLE',
  pg_temp.pharm('x', 3, format($s$select pharmacy.counter_sale_create('{"patient":{"kind":"anonymous"},"counter":false,"outside":{"prescriberName":"Dr Test"},"items":[{"catalogueItemId":"%s","quantity":8}]}', 'kbillingsale000000002', repeat('2', 64))$s$, pg_temp.ids('amox'))));
select pg_temp.check_case('7 a counter sale of 8', 'ok',
  pg_temp.pharm('sale', 3, format($s$select pharmacy.counter_sale_create('{"patient":{"kind":"anonymous","name":"Walk-in"},"counter":true,"outside":{"prescriberName":"Dr Test","facilityName":"Test Clinic"},"items":[{"catalogueItemId":"%s","quantity":8}],"purpose":"healthcare-operations"}', 'kbillingsale000000003', repeat('3', 64))$s$, pg_temp.ids('amox'))));
select pg_temp.check_case('7 the sale''s bill', 'pharmacy/120000/true',
  (select format('%s/%s/%s', v->'bill'->>'source', v->'bill'->>'totalKobo', v->'bill'->>'counter') from pg_temp.v('sale') v));
select pg_temp.check_case('7 an unpaid counter sale is not handed over', 'HB409 PAYMENT_REQUIRED',
  pg_temp.pharm('x', 3, format($s$select pharmacy.sale_hand_over('%s', null, 'kbillinghand000000001', repeat('1', 64))$s$, pg_temp.v('sale')->'bill'->>'id')));
select pg_temp.check_case('7 the pharmacist opens a day', 'ok',
  pg_temp.ehr('day3', 3, $s$select commercial.day_open(null, 0, 'kbillingday0000000004', repeat('4', 64))$s$));
select pg_temp.check_case('7 the pharmacist takes cash for the sale', 'ok',
  pg_temp.ehr('salepay', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":120000}', null, 'kbillingpay0000000012', repeat('c', 64))$s$, pg_temp.v('sale')->'bill'->>'id')));
select pg_temp.check_case('7 hand-over', 'ok',
  pg_temp.pharm('hand', 3, format($s$select pharmacy.sale_hand_over('%s', null, 'kbillinghand000000002', repeat('2', 64))$s$, pg_temp.v('sale')->'bill'->>'id')));
select pg_temp.check_case('7 expiry first: SOON emptied, then 3 from MID; LATE and the expired OLD untouched', 'LATE:10,MID:2,OLD:7,SOON:0',
  (select string_agg(batch_number || ':' || on_hand, ',' order by batch_number) from pharmacy.stock_batches
    where facility_id = 'b1620000-0000-4000-8000-000000000002'));
select pg_temp.check_case('7 a second hand-over', 'HB409 ALREADY_HANDED_OVER',
  pg_temp.pharm('x', 3, format($s$select pharmacy.sale_hand_over('%s', null, 'kbillinghand000000003', repeat('3', 64))$s$, pg_temp.v('sale')->'bill'->>'id')));
select pg_temp.check_case('7 no line is added to a sale already handed over', 'HB409 ALREADY_HANDED_OVER',
  pg_temp.ehr('x', 1, format($s$select commercial.bill_line_add('%s', '{"catalogueItemId":"%s","quantity":1}', null, 'kbillinglineadd000001', repeat('1', 64))$s$,
    pg_temp.v('sale')->'bill'->>'id', pg_temp.ids('amox'))));
select pg_temp.check_case('7 nor an item that needs no prescription', 'HB409 ALREADY_HANDED_OVER',
  pg_temp.ehr('x', 1, format($s$select commercial.bill_line_add('%s', '{"catalogueItemId":"%s","quantity":1}', null, 'kbillinglineadd000002', repeat('2', 64))$s$,
    pg_temp.v('sale')->'bill'->>'id', pg_temp.ids('consult'))));
select pg_temp.check_case('7 the handed-over sale is as it was paid', 'paid/120000/1',
  (select format('%s/%s/%s', status, total_kobo, (select count(*) from commercial.bill_lines where bill_id = bill.id))
     from commercial.bills bill where id = (pg_temp.v('sale')->'bill'->>'id')::uuid));
-- An anonymous pharmacy bill of an item that needs no prescription, which a prescription-only line then joins as the
-- suite's owner writes it (as a line made before this rule, or by any other way): the hand-over checks again.
select pg_temp.check_case('7 an anonymous pharmacy bill of an item that needs no prescription', 'ok',
  pg_temp.ehr('rxfree', 3, format($s$select commercial.bill_create('{"source":"pharmacy","patient":{"anonymous":true},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kbillingrxbill0000003', repeat('3', 64))$s$, pg_temp.ids('consult'))));
select pg_temp.check_case('7 it is a counter sale', 'true', (select pg_temp.v('rxfree')->'bill'->>'counter'));
do $$
declare
  bill_value uuid := (pg_temp.v('rxfree')->'bill'->>'id')::uuid;
begin
  perform pg_temp.as_member(3);
  insert into commercial.bill_lines (facility_id, bill_id, catalogue_item_id, name, kind, quantity, unit_kobo, total_kobo,
    origin, created_by_membership_id)
  values ('b1620000-0000-4000-8000-000000000002', bill_value, (pg_temp.ids('amox'))::uuid, 'Amoxicillin 500 mg capsule',
    'drug', 1, 15000, 15000, 'manual', pg_temp.member(3));
  perform commercial.bill_recompute(bill_value);
end $$;
select pg_temp.check_case('7 that bill is paid', 'ok',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":415000}', null, 'kbillingpay0000000014', repeat('e', 64))$s$, pg_temp.v('rxfree')->'bill'->>'id')));
select pg_temp.check_case('7 a prescription-only medicine is not handed over with no prescriber on the sale', 'HB422 PRESCRIPTION_REQUIRED',
  pg_temp.pharm('x', 3, format($s$select pharmacy.sale_hand_over('%s', null, 'kbillinghand000000005', repeat('5', 64))$s$, pg_temp.v('rxfree')->'bill'->>'id')));
select pg_temp.check_case('7 the sale''s prescriber is kept on its bill', 'Dr Test/',
  (select format('%s/%s', bill.outside_prescriber_name, (select outside_prescriber_name from commercial.bills
     where id = (pg_temp.v('rxfree')->'bill'->>'id')::uuid))
     from commercial.bills bill where id = (pg_temp.v('sale')->'bill'->>'id')::uuid));
select pg_temp.check_case('7 a sale of 13 (12 good on hand, 7 expired)', 'ok',
  pg_temp.pharm('sale2', 3, format($s$select pharmacy.counter_sale_create('{"patient":{"kind":"anonymous"},"counter":true,"outside":{"prescriberName":"Dr Test"},"items":[{"catalogueItemId":"%s","quantity":13}]}', 'kbillingsale000000004', repeat('4', 64))$s$, pg_temp.ids('amox'))));
select pg_temp.check_case('7 the sale of 13 is paid', 'ok',
  pg_temp.ehr('salepay2', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":195000}', null, 'kbillingpay0000000013', repeat('d', 64))$s$, pg_temp.v('sale2')->'bill'->>'id')));
select pg_temp.check_case('7 out of stock at hand-over', 'HB409 OUT_OF_STOCK',
  pg_temp.pharm('x', 3, format($s$select pharmacy.sale_hand_over('%s', null, 'kbillinghand000000004', repeat('4', 64))$s$, pg_temp.v('sale2')->'bill'->>'id')));
select pg_temp.check_case('7 out of stock takes nothing', 'LATE:10,MID:2,OLD:7,SOON:0',
  (select string_agg(batch_number || ':' || on_hand, ',' order by batch_number) from pharmacy.stock_batches
    where facility_id = 'b1620000-0000-4000-8000-000000000002'));
do $$
declare
  detail_text text;
begin
  perform pg_temp.as_member(3);
  begin
    perform pharmacy.take_stock_expiry_first('b1620000-0000-4000-8000-000000000002', (pg_temp.ids('amox'))::uuid, 13,
      null, 'counter_sale', null, (select id from commercial.bill_lines where bill_id = (pg_temp.v('sale2')->'bill'->>'id')::uuid),
      pg_temp.member(3));
    detail_text := 'taken';
  exception when sqlstate 'HB409' then
    get stacked diagnostics detail_text = pg_exception_detail;
    detail_text := sqlerrm || '/' || detail_text;
  end;
  perform pg_temp.check_case('7 OUT_OF_STOCK carries on hand, unit and expired on hand',
    'OUT_OF_STOCK/{"unit": "capsule", "onHand": 12, "expiredOnHand": 7}', detail_text);
end $$;
select pg_temp.check_case('7 the expired batch is written off', 'ok',
  pg_temp.pharm('wo', 3, format($s$select pharmacy.stock_adjust('{"catalogueItemId":"%s","batchId":"%s","change":-7,"reason":"expired"}', 'kbillingstock00000008', repeat('8', 64))$s$,
    pg_temp.ids('amox'), (select id from pharmacy.stock_batches where batch_number = 'OLD' and facility_id = 'b1620000-0000-4000-8000-000000000002'))));
select pg_temp.check_case('7 movements newest first', 'ok', pg_temp.pharm('mov', 3, format($s$select pharmacy.stock_movement_list('%s', 1)$s$, pg_temp.ids('amox'))));
select pg_temp.check_case('7 the movement kinds', 'adjustment:1,counter_sale:2,receipt:4',
  (select string_agg(kind || ':' || count, ',' order by kind) from (
     select item->>'kind' as kind, count(*) from jsonb_array_elements(pg_temp.v('mov')->'items') item group by 1) counted));
select pg_temp.check_case('7 each batch''s on hand is the sum of its movements', 'true',
  (select pharmacy.stock_ledger_agrees('b1620000-0000-4000-8000-000000000002')::text));
select pg_temp.check_case('7 a counter sale on a Health ID', 'ok',
  pg_temp.pharm('sale3', 3, format($s$select pharmacy.counter_sale_create('{"patient":{"kind":"health_id","healthId":"HID-BLAF22"},"counter":true,"outside":{"prescriberName":"Dr Test"},"items":[{"catalogueItemId":"%s","quantity":1}]}', 'kbillingsale000000005', repeat('5', 64))$s$, pg_temp.ids('amox'))));
select pg_temp.check_case('7 only the bill is put on the patient', 'AF22/0',
  (select format('%s/%s', pg_temp.v('sale3')->'bill'->'patient'->>'healthIdLast4',
     (select count(*) from pharmacy.dispensings where patient_id = pg_temp.patient(6)))));
select pg_temp.check_case('7 the Health ID lookup is audited', '1',
  (select count(*)::text from audit.events where action = 'identity.patient.lookup' and patient_id = pg_temp.patient(6)));
select pg_temp.check_case('7 a manual prescription-only line on a counter sale is refused, prescriber or not', 'HB422 PRESCRIPTION_REQUIRED',
  pg_temp.ehr('x', 1, format($s$select commercial.bill_line_add('%s', '{"catalogueItemId":"%s","quantity":3}', null, 'kbillinglineadd000003', repeat('3', 64))$s$,
    pg_temp.v('sale3')->'bill'->>'id', pg_temp.ids('amox'))));
select pg_temp.check_case('7 an item that needs no prescription joins an open counter sale', 'ok',
  pg_temp.ehr('x', 1, format($s$select commercial.bill_line_add('%s', '{"catalogueItemId":"%s","quantity":1}', null, 'kbillinglineadd000004', repeat('4', 64))$s$,
    pg_temp.v('sale3')->'bill'->>'id', pg_temp.ids('consult'))));
-- Free programme medicines (priced at 0): the sale has nothing to pay, so it is paid as made and handed over.
select pg_temp.check_case('7 a free programme medicine', 'ok',
  pg_temp.ehr('ors', 2, $s$select commercial.catalogue_create('{"kind":"drug","name":"ORS sachet","prescriptionOnly":false,"prices":{"cashKobo":0,"hmo":[]}}', 'kbillingcatalogue00009', repeat('9', 64))$s$));
select pg_temp.check_case('7 its stock is counted', 'ok',
  pg_temp.pharm('orsstk', 3, format($s$select pharmacy.stock_settings_put('%s', 'sachet', 5, 0, 'kbillingstock00000009', repeat('9', 64))$s$, pg_temp.ids('ors'))));
select pg_temp.check_case('7 ten sachets received', 'ok',
  pg_temp.pharm('orsrcv', 3, format($s$select pharmacy.stock_receive(jsonb_build_object('lines', jsonb_build_array(
      jsonb_build_object('catalogueItemId', '%s', 'batchNumber', 'ORS-1', 'expiresOn', (clock_timestamp() at time zone 'Africa/Lagos')::date + 200, 'quantity', 10))), 'kbillingstock00000010', repeat('a', 64))$s$, pg_temp.ids('ors'))));
select pg_temp.check_case('7 a sale of two free sachets', 'ok',
  pg_temp.pharm('freesale', 3, format($s$select pharmacy.counter_sale_create('{"patient":{"kind":"anonymous"},"counter":true,"items":[{"catalogueItemId":"%s","quantity":2}]}', 'kbillingsale000000006', repeat('6', 64))$s$, pg_temp.ids('ors'))));
select pg_temp.check_case('7 a sale with nothing to pay is paid as made', 'paid/0/0',
  (select format('%s/%s/%s', v->'bill'->>'status', v->'bill'->>'totalKobo', v->'bill'->>'dueKobo') from pg_temp.v('freesale') v));
select pg_temp.check_case('7 the free sale is handed over', 'ok',
  pg_temp.pharm('freehand', 3, format($s$select pharmacy.sale_hand_over('%s', null, 'kbillinghand000000006', repeat('6', 64))$s$, pg_temp.v('freesale')->'bill'->>'id')));
select pg_temp.check_case('7 the free sachets leave the stock', '8',
  (select sum(on_hand)::text from pharmacy.stock_batches where catalogue_item_id = (pg_temp.ids('ors'))::uuid));

-- 8. Hooks.
do $$ begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.work_item_acceptances (work_item_id, patient_id, facility_id, accepted_by, accepted_by_membership_id,
    accepted_with, idempotency_key, request_sha256, correlation_id)
  select ('b1620620-0000-4000-8000-00000000000' || n)::uuid, pg_temp.patient(1), 'b1620000-0000-4000-8000-000000000002',
    'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'accept', 'billing-accept-key-000' || n, repeat('0', 64),
    'billing-suite-correlation' from generate_series(1, 2) n;
end $$;
select pg_temp.check_case('8 the accepted priced prescription is on the visit bill with its quantity', 'pharmacy/6/90000/f',
  (select format('%s/%s/%s/%s', origin, quantity, total_kobo, check_quantity) from commercial.bill_lines
    where work_item_id = 'b1620620-0000-4000-8000-000000000001'));
select pg_temp.check_case('8 the line joined p1''s visit bill', 'true',
  (select (bill_id = pg_temp.bill_of(1))::text from commercial.bill_lines where work_item_id = 'b1620620-0000-4000-8000-000000000001'));
select pg_temp.check_case('8 the unpriced code gets no line and is counted', '0/1',
  (select format('%s/%s', (select count(*) from commercial.bill_lines where work_item_id = 'b1620620-0000-4000-8000-000000000002'),
     (select count(*) from commercial.unpriced_code_hits where code = 'MED-00099'))));
select pg_temp.check_case('8 the officer sees the unpriced code with a count only', 'ok',
  pg_temp.ehr('unpriced', 2, 'select commercial.catalogue_unpriced_codes()'));
select pg_temp.check_case('8 unpriced codes', 'HID-MED/MED-00099/1',
  (select format('%s/%s/%s', item->>'codeSystem', item->>'code', item->>'count')
     from jsonb_array_elements(pg_temp.v('unpriced')->'items') item));
select pg_temp.check_case('8 the pharmacy sees the work item''s bill', 'ok',
  (select case when count(*) = 1 then 'ok' else count(*)::text end from (
     select 1 from (select pg_temp.as_member(3)) s, commercial.work_item_bills('pharmacy', array['b1620620-0000-4000-8000-000000000001'::uuid])) x));
-- A dispensing of 6 capsules takes MID's 2 then 4 from LATE.
do $$ begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.dispensings (id, work_item_id, work_item_version, patient_id, facility_id, medication_code_system,
    medication_code, medication_display, quantity_dispensed, quantity_unit, status, dispensed_by, dispensed_by_membership_id,
    reason, idempotency_key, request_sha256, correlation_id)
  values ('b1620640-0000-4000-8000-000000000001', 'b1620620-0000-4000-8000-000000000001', 1, pg_temp.patient(1),
    'b1620000-0000-4000-8000-000000000002', 'HID-MED', 'MED-00042', 'Amoxicillin 500 mg capsule', 6, 'Capsule', 'dispensed',
    'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'Dispensed as prescribed', 'billing-dispense-key-01',
    repeat('0', 64), 'billing-suite-correlation');
end $$;
select pg_temp.check_case('8 the dispensing took stock expiry first', 'LATE:6,MID:0,OLD:0,SOON:0',
  (select string_agg(batch_number || ':' || on_hand, ',' order by batch_number) from pharmacy.stock_batches
    where facility_id = 'b1620000-0000-4000-8000-000000000002' and catalogue_item_id = (pg_temp.ids('amox'))::uuid));
do $$
declare
  answer text;
begin
  perform pg_temp.as_member(3, 'direct-care');
  begin
    insert into pharmacy.dispensings (work_item_id, work_item_version, patient_id, facility_id, medication_code_system,
      medication_code, medication_display, quantity_dispensed, quantity_unit, status, dispensed_by, dispensed_by_membership_id,
      reason, idempotency_key, request_sha256, correlation_id)
    values ('b1620620-0000-4000-8000-000000000002', 1, pg_temp.patient(1), 'b1620000-0000-4000-8000-000000000002', 'HID-MED',
      'MED-00042', 'Amoxicillin 500 mg capsule', 1, 'bottle', 'dispensed', 'b1620100-0000-4000-8000-000000000003',
      pg_temp.member(3), 'Dispensed as prescribed', 'billing-dispense-key-02', repeat('0', 64), 'billing-suite-correlation');
    answer := 'inserted';
  exception when others then
    answer := sqlstate || ' ' || sqlerrm;
  end;
  perform pg_temp.check_case('8 a dispensing in another unit is refused', 'HB409 STOCK_UNIT_MISMATCH', answer);
end $$;
-- Pay-before (the database takes the server's availability as given): on for pharmacy and lab.
select pg_temp.check_case('8 pay-before switched on where available', 'ok',
  pg_temp.ehr('s3', 7, format($s$select commercial.settings_put('{"wherePaid":"both","methods":["cash","pos","transfer","hmo","waiver"],"payBefore":{"pharmacy":true,"lab":true},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":%s,"tills":%s,"dayCloseBy":"cashier","receiptFooter":"Thank you","checkInChargeItemId":"%s"}', 2, true, false, 'kbillingsettings000007', repeat('7', 64))$s$,
    pg_temp.v('s1')->'hmos', pg_temp.v('s1')->'tills', pg_temp.ids('consult'))));
do $$
declare
  answer text;
begin
  perform pg_temp.as_member(3, 'direct-care');
  begin
    insert into pharmacy.dispensings (work_item_id, work_item_version, patient_id, facility_id, medication_code_system,
      medication_code, medication_display, quantity_dispensed, quantity_unit, status, dispensed_by, dispensed_by_membership_id,
      reason, idempotency_key, request_sha256, correlation_id)
    values ('b1620620-0000-4000-8000-000000000001', 1, pg_temp.patient(1), 'b1620000-0000-4000-8000-000000000002', 'HID-MED',
      'MED-00042', 'Amoxicillin 500 mg capsule', 6, 'capsule', 'dispensed', 'b1620100-0000-4000-8000-000000000003',
      pg_temp.member(3), 'Dispensed as prescribed', 'billing-dispense-key-03', repeat('0', 64), 'billing-suite-correlation');
    answer := 'inserted';
  exception when others then
    answer := sqlstate || ' ' || sqlerrm;
  end;
  perform pg_temp.check_case('8 pay-before refuses the unpaid visit bill', 'HB409 PAYMENT_REQUIRED', answer);
  -- A deferred bill is never held up.
  update commercial.bills set deferred_reason = 'emergency', deferred_by = 'staff', deferred_at = clock_timestamp()
   where id = pg_temp.bill_of(1);
  begin
    insert into pharmacy.dispensings (work_item_id, work_item_version, patient_id, facility_id, medication_code_system,
      medication_code, medication_display, quantity_dispensed, quantity_unit, status, dispensed_by, dispensed_by_membership_id,
      reason, idempotency_key, request_sha256, correlation_id)
    values ('b1620620-0000-4000-8000-000000000001', 1, pg_temp.patient(1), 'b1620000-0000-4000-8000-000000000002', 'HID-MED',
      'MED-00042', 'Amoxicillin 500 mg capsule', 6, 'capsule', 'dispensed', 'b1620100-0000-4000-8000-000000000003',
      pg_temp.member(3), 'Dispensed as prescribed', 'billing-dispense-key-04', repeat('0', 64), 'billing-suite-correlation');
    answer := 'inserted';
  exception when unique_violation then
    -- The work item already has its (reversed) dispensing: the row got past the gate and the stock.
    answer := 'passed the gate';
  when others then
    answer := sqlstate || ' ' || sqlerrm;
  end;
  perform pg_temp.check_case('8 pay-before never holds up a deferred bill', 'passed the gate', answer);
  update commercial.bills set deferred_reason = null, deferred_by = null, deferred_at = null where id = pg_temp.bill_of(1);
end $$;
-- A reversal (dispensed to the wrong patient: the capsules went home with them) moves no stock, and the medicine's
-- line comes off p1's bill, which can lose it (430000 left on the bill, 360000 paid, waived or covered).
do $$ begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.dispensing_reversals (dispensing_id, dispensing_version, work_item_id, patient_id, facility_id,
    status, reversed_by, reversed_by_membership_id, reason, idempotency_key, request_sha256, correlation_id)
  values ('b1620640-0000-4000-8000-000000000001', 1, 'b1620620-0000-4000-8000-000000000001', pg_temp.patient(1),
    'b1620000-0000-4000-8000-000000000002', 'reversed', 'b1620100-0000-4000-8000-000000000003', pg_temp.member(3),
    'Dispensed to the wrong patient', 'billing-reverse-key-001', repeat('0', 64), 'billing-suite-correlation');
end $$;
select pg_temp.check_case('8 the reversal moves no stock: the capsules did not come back', 'LATE:6,MID:0,OLD:0,SOON:0',
  (select string_agg(batch_number || ':' || on_hand, ',' order by batch_number) from pharmacy.stock_batches
    where facility_id = 'b1620000-0000-4000-8000-000000000002' and catalogue_item_id = (pg_temp.ids('amox'))::uuid));
select pg_temp.check_case('8 the ledger still agrees', 'true',
  (select pharmacy.stock_ledger_agrees('b1620000-0000-4000-8000-000000000002')::text));
select pg_temp.check_case('8 the reversed medicine''s line comes off the unpaid bill', 't/Dispensing reversed/t/b1620300-0000-4000-8000-000000000003',
  (select format('%s/%s/%s/%s', cancelled, cancel_reason, dispensing_reversed_at is not null, cancelled_by_membership_id)
     from commercial.bill_lines where work_item_id = 'b1620620-0000-4000-8000-000000000001'));
select pg_temp.check_case('8 what is due drops by the line', '430000/70000/part_paid',
  (select format('%s/%s/%s', total_kobo, due_kobo, status) from commercial.bills where id = pg_temp.bill_of(1)));
select pg_temp.check_case('8 a work item whose line came off has no badge', '0',
  (select count(*)::text from (select pg_temp.as_member(3)) s,
     commercial.work_item_bills('pharmacy', array['b1620620-0000-4000-8000-000000000001'::uuid])));
-- An own lab work item: a line for the priced test; the collection gate.
do $$ begin
  perform pg_temp.as_member(8, 'direct-care');
  insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id, source_ehr_order_version,
    source_encounter_id, status, priority, test_code_system, test_code, test_name, requested_by, requested_at, accepted_by,
    accepted_by_membership_id, accepted_at, idempotency_key, request_sha256, correlation_id)
  values ('b1620650-0000-4000-8000-000000000001', pg_temp.patient(1), 'b1620000-0000-4000-8000-000000000002',
    'b1620000-0000-4000-8000-000000000002', 'b1620630-0000-4000-8000-000000000001', 1,
    'b1620600-0000-4000-8000-000000000001', 'accepted', 'routine', 'HID-LAB', 'LAB-FBC', 'Full blood count',
    'b1620100-0000-4000-8000-000000000004', clock_timestamp(), 'b1620100-0000-4000-8000-000000000008', pg_temp.member(8),
    clock_timestamp(), 'billing-lab-key-000001', repeat('0', 64), 'billing-suite-correlation');
end $$;
select pg_temp.check_case('8 the own lab work item is on the visit bill', 'lab/1/300000/t',
  (select format('%s/%s/%s/%s', origin, quantity, total_kobo, bill_id = pg_temp.bill_of(1)) from commercial.bill_lines
    where work_item_id = 'b1620650-0000-4000-8000-000000000001'));
set local session_replication_role = replica;
insert into lab.accessions (id, accession_number, work_item_id, patient_id, facility_id, status, priority, created_by,
  created_by_membership_id, idempotency_key, request_sha256, correlation_id)
values ('b1620660-0000-4000-8000-000000000001', 'ACC-BILL-1', 'b1620650-0000-4000-8000-000000000001', pg_temp.patient(1),
  'b1620000-0000-4000-8000-000000000002', 'accessioned', 'routine', 'b1620100-0000-4000-8000-000000000008',
  pg_temp.member(8), 'billing-accession-0001', repeat('0', 64), 'billing-suite-correlation');
insert into lab.specimen_requirements (id, accession_id, patient_id, facility_id, ordinal, specimen_type)
values ('b1620670-0000-4000-8000-000000000001', 'b1620660-0000-4000-8000-000000000001', pg_temp.patient(1),
  'b1620000-0000-4000-8000-000000000002', 1, 'blood');
insert into lab.specimens (id, specimen_identifier, requirement_id, accession_id, patient_id, facility_id, collection_ordinal,
  specimen_type, status)
values ('b1620680-0000-4000-8000-000000000001', 'SPEC-BILL-1', 'b1620670-0000-4000-8000-000000000001',
  'b1620660-0000-4000-8000-000000000001', pg_temp.patient(1), 'b1620000-0000-4000-8000-000000000002', 1, 'blood', 'required');
set local session_replication_role = origin;
do $$
declare
  answer text;
begin
  perform pg_temp.as_member(8, 'direct-care');
  begin
    update lab.specimens set status = 'collected', collected_at = clock_timestamp(),
      collected_by = 'b1620100-0000-4000-8000-000000000008', collected_by_membership_id = pg_temp.member(8)
     where id = 'b1620680-0000-4000-8000-000000000001';
    answer := 'collected';
  exception when others then
    answer := sqlstate || ' ' || sqlerrm;
  end;
  perform pg_temp.check_case('8 pay-before for lab refuses collection on an unpaid bill', 'HB409 PAYMENT_REQUIRED', answer);
end $$;
-- p1's third prescription (2 capsules) is accepted, the bill is paid in full, the medicine dispensed and then reversed:
-- the paid line comes off too, and what was paid for it is left on the bill as refund due.
do $$ begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.work_item_acceptances (work_item_id, patient_id, facility_id, accepted_by, accepted_by_membership_id,
    accepted_with, idempotency_key, request_sha256, correlation_id)
  values ('b1620620-0000-4000-8000-000000000003', pg_temp.patient(1), 'b1620000-0000-4000-8000-000000000002',
    'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'accept', 'billing-accept-key-0003', repeat('0', 64),
    'billing-suite-correlation');
end $$;
select pg_temp.check_case('8 the third prescription''s line', 'pharmacy/2/30000',
  (select format('%s/%s/%s', origin, quantity, total_kobo) from commercial.bill_lines
    where work_item_id = 'b1620620-0000-4000-8000-000000000003'));
select pg_temp.check_case('8 the pharmacist takes what is due on p1''s bill', 'ok',
  pg_temp.ehr('p1paid', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":%s}', null, 'kbillingpay0000000015', repeat('f', 64))$s$,
    pg_temp.bill_of(1), (select due_kobo from commercial.bills where id = pg_temp.bill_of(1)))));
do $$ begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.dispensings (id, work_item_id, work_item_version, patient_id, facility_id, medication_code_system,
    medication_code, medication_display, quantity_dispensed, quantity_unit, status, dispensed_by, dispensed_by_membership_id,
    reason, idempotency_key, request_sha256, correlation_id)
  values ('b1620640-0000-4000-8000-000000000003', 'b1620620-0000-4000-8000-000000000003', 1, pg_temp.patient(1),
    'b1620000-0000-4000-8000-000000000002', 'HID-MED', 'MED-00042', 'Amoxicillin 500 mg capsule', 2, 'capsule', 'dispensed',
    'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'Dispensed as prescribed', 'billing-dispense-key-05',
    repeat('0', 64), 'billing-suite-correlation');
  insert into pharmacy.dispensing_reversals (dispensing_id, dispensing_version, work_item_id, patient_id, facility_id,
    status, reversed_by, reversed_by_membership_id, reason, idempotency_key, request_sha256, correlation_id)
  values ('b1620640-0000-4000-8000-000000000003', 1, 'b1620620-0000-4000-8000-000000000003', pg_temp.patient(1),
    'b1620000-0000-4000-8000-000000000002', 'reversed', 'b1620100-0000-4000-8000-000000000003', pg_temp.member(3),
    'Wrong strength picked', 'billing-reverse-key-003', repeat('0', 64), 'billing-suite-correlation');
end $$;
select pg_temp.check_case('8 the paid line comes off the paid bill, marked reversed', 't/t/paid',
  (select format('%s/%s/%s', line.cancelled, line.dispensing_reversed_at is not null, bill.status)
     from commercial.bill_lines line join commercial.bills bill on bill.id = line.bill_id
    where line.work_item_id = 'b1620620-0000-4000-8000-000000000003'));
select pg_temp.check_case('8 the bill shows billing staff the line was reversed', 'true',
  (select line->>'dispensingReversed' from jsonb_array_elements(commercial.bill_json(pg_temp.bill_of(1))->'lines') line
    where line->>'workItemId' = 'b1620620-0000-4000-8000-000000000003'));
select pg_temp.check_case('8 what was paid for it is the bill''s refund due, nothing is due', '30000/0/0',
  (select format('%s/%s/%s', bill->>'refundDueKobo', bill->>'coverOverKobo', bill->>'dueKobo')
     from (select commercial.bill_json(pg_temp.bill_of(1)) bill) b));
select pg_temp.check_case('8 so does the work item''s badge', 'true/paid/30000',
  (select format('%s/%s/%s', bill->>'dispensingReversed', bill->>'status', bill->>'refundDueKobo')
     from (select pg_temp.as_member(3)) s,
     commercial.work_item_bills('pharmacy', array['b1620620-0000-4000-8000-000000000003'::uuid])));
select pg_temp.check_case('8 the bill''s log has both reversals', 'dispensing-reversed:1,line-cancel:1',
  (select string_agg(kind || ':' || count, ',' order by kind) from (
     select kind, count(*) from commercial.bill_events where bill_id = pg_temp.bill_of(1)
        and (details->>'dispensingReversed')::boolean group by kind) counted));
select pg_temp.check_case('8 the second reversal moves no stock either', 'LATE:4',
  (select string_agg(batch_number || ':' || on_hand, ',' order by batch_number) from pharmacy.stock_batches
    where facility_id = 'b1620000-0000-4000-8000-000000000002' and catalogue_item_id = (pg_temp.ids('amox'))::uuid
      and on_hand > 0));
-- A facility with no settings: a dispensing-like hook and a lab line do nothing (facility B check-in made no bill above).
select pg_temp.check_case('8 hooks are silent for another facility''s session', 'true',
  (select (not commercial.hook_facility('b1620000-0000-4000-8000-000000000012'))::text
     from (select pg_temp.as_member(1)) s));
select pg_temp.check_case('8 every bill''s totals agree at the end', '0', pg_temp.agree());

-- 9. Audit.
select pg_temp.check_case('9 money audit rows', 'true',
  (select (count(*) filter (where action = 'commercial.payment.record') >= 5
       and count(*) filter (where action = 'commercial.payment.confirm') = 1
       and count(*) filter (where action = 'commercial.payment.void') = 1
       and count(*) filter (where action = 'commercial.hmo-cover.record') = 1)::text
     from audit.events where facility_id = 'b1620000-0000-4000-8000-000000000002'));
select pg_temp.check_case('9 an automatic line is audited with its origin', 'true',
  (select exists (select 1 from audit.events where action = 'commercial.bill.line-add' and details->>'origin' = 'pharmacy'
                   and facility_id = 'b1620000-0000-4000-8000-000000000002')::text));
select pg_temp.check_case('9 no name, Health ID, reference, approval code or reason text in any billing audit row', '0',
  (select count(*)::text from audit.events
    where (action like 'commercial.%' or action like 'pharmacy.stock%' or action like 'pharmacy.sale%')
      and (details::text ~* 'billone|billsix|amaka|HID-BL|123456789012|TRF-0001|APP-778|hardship|wrong amount|fictional supplies|walk-in|dr test'
           or coalesce(reason, '') <> '')));

-- 10. Reversals of a part-paid, HMO-covered or waived medicine; an anonymous walk-in lab bill.
-- p7 (a visit), p8 and p9 (no visit: a pharmacy bill each). Prescriptions 4 (the wrong strength, 4 capsules) and 5 (the
-- corrected medicine, 2 capsules) are p7's; 6 is p8's and 7 is p9's (2 capsules each).
set local session_replication_role = replica;
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at)
select ('b1620600-0000-4000-8000-00000000000' || n)::uuid, pg_temp.patient(n), 'b1620000-0000-4000-8000-000000000002',
  'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), 'ambulatory', 'in_progress', clock_timestamp()
from generate_series(7, 9) n;
insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  medication_code_system, medication_code, medication_display, frequency, instructions, status, quantity_to_dispense,
  quantity_unit)
select ('b1620610-0000-4000-8000-00000000000' || n)::uuid, ('b1620600-0000-4000-8000-00000000000' || p)::uuid,
  pg_temp.patient(p), 'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', pg_temp.member(4),
  'HID-MED', 'MED-00042', 'Amoxicillin 500 mg capsule', 'twice a day', 'After food', 'active', q, 'Capsule'
from (values (4, 7, 4), (5, 7, 2), (6, 8, 2), (7, 9, 2)) listed(n, p, q);
set local session_replication_role = origin;
select set_config('app.facility_id', 'b1620000-0000-4000-8000-000000000002', true),
  set_config('app.correlation_id', 'billing-suite-fixture', true);
insert into pharmacy.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_prescription_id,
  source_ehr_prescription_version, source_encounter_id, source_status, status, medication_code_system, medication_code,
  medication_display, frequency, instructions, prescribed_by, prescribed_at, accepted_by, accepted_by_membership_id,
  accepted_at, acceptance_reason, idempotency_key, request_sha256, correlation_id)
select ('b1620620-0000-4000-8000-00000000000' || n)::uuid, pg_temp.patient(p), 'b1620000-0000-4000-8000-000000000002',
  'b1620000-0000-4000-8000-000000000002', ('b1620610-0000-4000-8000-00000000000' || n)::uuid, 1,
  ('b1620600-0000-4000-8000-00000000000' || p)::uuid, 'active', 'accepted', 'HID-MED', 'MED-00042',
  'Amoxicillin 500 mg capsule', 'twice a day', 'As directed', 'b1620100-0000-4000-8000-000000000004', clock_timestamp(),
  'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), clock_timestamp(),
  'Sent automatically when the prescription was activated', 'own-pharmacy-send:billing-' || n, repeat('0', 64),
  'billing-suite-correlation'
from (values (4, 7), (5, 7), (6, 8), (7, 9)) listed(n, p);
-- Accept, dispense and reverse a work item as the pharmacist (the live tables' validators are off, as in section 8).
create function pg_temp.accept(n integer, patient integer) returns void language plpgsql as $f$
begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.work_item_acceptances (work_item_id, patient_id, facility_id, accepted_by, accepted_by_membership_id,
    accepted_with, idempotency_key, request_sha256, correlation_id)
  values (('b1620620-0000-4000-8000-00000000000' || n)::uuid, pg_temp.patient(patient), 'b1620000-0000-4000-8000-000000000002',
    'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'accept', 'billing-accept-key-100' || n, repeat('0', 64),
    'billing-suite-correlation');
end
$f$;
create function pg_temp.dispense(n integer, patient integer, quantity integer) returns text language plpgsql as $f$
begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.dispensings (id, work_item_id, work_item_version, patient_id, facility_id, medication_code_system,
    medication_code, medication_display, quantity_dispensed, quantity_unit, status, dispensed_by, dispensed_by_membership_id,
    reason, idempotency_key, request_sha256, correlation_id)
  values (('b1620640-0000-4000-8000-00000000000' || n)::uuid, ('b1620620-0000-4000-8000-00000000000' || n)::uuid, 1,
    pg_temp.patient(patient), 'b1620000-0000-4000-8000-000000000002', 'HID-MED', 'MED-00042', 'Amoxicillin 500 mg capsule',
    quantity, 'capsule', 'dispensed', 'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'Dispensed as prescribed',
    'billing-dispense-key-1' || n, repeat('0', 64), 'billing-suite-correlation');
  return 'dispensed';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.reverse(n integer, patient integer) returns void language plpgsql as $f$
begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.dispensing_reversals (dispensing_id, dispensing_version, work_item_id, patient_id, facility_id,
    status, reversed_by, reversed_by_membership_id, reason, idempotency_key, request_sha256, correlation_id)
  values (('b1620640-0000-4000-8000-00000000000' || n)::uuid, 1, ('b1620620-0000-4000-8000-00000000000' || n)::uuid,
    pg_temp.patient(patient), 'b1620000-0000-4000-8000-000000000002', 'reversed', 'b1620100-0000-4000-8000-000000000003',
    pg_temp.member(3), 'Wrong strength picked', 'billing-reverse-key-10' || n, repeat('0', 64), 'billing-suite-correlation');
end
$f$;
-- A bill's money in one string: total/paid/HMO covered/waived/due/refund due/cover over/status.
create function pg_temp.money(bill uuid) returns text language sql as $f$
  select format('%s/%s/%s/%s/%s/%s/%s/%s', b->>'total_kobo', b->>'paid_kobo', b->>'hmo_covered_kobo', b->>'waived_kobo',
    b->>'due_kobo', b->>'refund_due_kobo', b->>'cover_over_kobo', b->>'status')
    from (select to_jsonb(row_value) b from commercial.bills row_value where row_value.id = bill) x
$f$;
create function pg_temp.badge(n integer) returns text language sql as $f$
  select coalesce(string_agg(format('%s/%s/%s', bill->>'dispensingReversed', bill->>'refundDueKobo', bill->>'dueKobo'), ','),
    'no badge')
    from (select pg_temp.as_member(3)) s,
         commercial.work_item_bills('pharmacy', array[('b1620620-0000-4000-8000-00000000000' || n)::uuid])
$f$;
select pg_temp.check_case('10 more amoxicillin is received', 'ok',
  pg_temp.pharm('rcv10', 3, format($s$select pharmacy.stock_receive(jsonb_build_object('lines', jsonb_build_array(
      jsonb_build_object('catalogueItemId', '%1$s', 'batchNumber', 'NEW', 'expiresOn', (clock_timestamp() at time zone 'Africa/Lagos')::date + 200, 'quantity', 20))), 'kbillingstock00001001', repeat('a', 64))$s$, pg_temp.ids('amox'))));
-- Pay-before is off while the medicines are given out (a part-paid bill can then reach a dispensing).
update commercial.payment_settings set pay_before_pharmacy = false where facility_id = 'b1620000-0000-4000-8000-000000000002';

-- p7: the consultation is paid; the wrong strength (4 capsules, 60000) is part paid (20000), given and reversed.
select pg_temp.check_in(5, 7);
select pg_temp.check_case('10 p7''s consultation is paid', 'ok',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":400000}', null, 'kbillingpay0000001001', repeat('b', 64))$s$, pg_temp.bill_of(7))));
select pg_temp.accept(4, 7);
select pg_temp.check_case('10 p7''s wrong strength is on the visit bill', 'pharmacy/4/60000/t',
  (select format('%s/%s/%s/%s', origin, quantity, total_kobo, bill_id = pg_temp.bill_of(7)) from commercial.bill_lines
    where work_item_id = 'b1620620-0000-4000-8000-000000000004'));
select pg_temp.check_case('10 p7 pays 20000 towards it', 'ok',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":20000}', null, 'kbillingpay0000001002', repeat('c', 64))$s$, pg_temp.bill_of(7))));
select pg_temp.check_case('10 the part-paid medicine is given', 'dispensed', pg_temp.dispense(4, 7, 4));
select pg_temp.reverse(4, 7);
select pg_temp.check_case('10 the part-paid line comes off the bill, marked reversed', 't/Dispensing reversed/t',
  (select format('%s/%s/%s', cancelled, cancel_reason, dispensing_reversed_at is not null) from commercial.bill_lines
    where work_item_id = 'b1620620-0000-4000-8000-000000000004'));
select pg_temp.check_case('10 nothing is asked for it; only the 20000 collected for it is refund due',
  '400000/420000/0/0/0/20000/0/paid', pg_temp.money(pg_temp.bill_of(7)));
select pg_temp.check_case('10 the bill read says the same', '0/20000/0',
  (select format('%s/%s/%s', bill->>'dueKobo', bill->>'refundDueKobo', bill->>'coverOverKobo')
     from (select commercial.bill_json(pg_temp.bill_of(7)) bill) b));
select pg_temp.check_case('10 the work item''s badge: refund due, nothing due', 'true/20000/0', pg_temp.badge(4));
select pg_temp.check_case('10 the bill''s log records the refund due', '20000/0',
  (select format('%s/%s', details->>'refundDueKobo', details->>'coverOverKobo') from commercial.bill_events
    where bill_id = pg_temp.bill_of(7) and kind = 'dispensing-reversed'));
select pg_temp.check_case('10 no more money can be taken on it', 'HB409 OVERPAYMENT',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":100}', null, 'kbillingpay0000001003', repeat('d', 64))$s$, pg_temp.bill_of(7))));
select pg_temp.check_case('10 p7''s totals agree', 'true', (select commercial.bill_totals_agree(pg_temp.bill_of(7))::text));
-- The corrected medicine (2 capsules, 30000) with pay-before on: the 20000 over is used first, so 10000 is due.
update commercial.payment_settings set pay_before_pharmacy = true where facility_id = 'b1620000-0000-4000-8000-000000000002';
select pg_temp.accept(5, 7);
select pg_temp.check_case('10 the corrected medicine asks only what the money over does not cover',
  '430000/420000/0/0/10000/0/0/part_paid', pg_temp.money(pg_temp.bill_of(7)));
select pg_temp.check_case('10 pay-before holds the corrected medicine for its own 10000 only', 'HB409 PAYMENT_REQUIRED',
  pg_temp.dispense(5, 7, 2));
select pg_temp.check_case('10 p7 pays the 10000', 'ok',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":10000}', null, 'kbillingpay0000001004', repeat('e', 64))$s$, pg_temp.bill_of(7))));
select pg_temp.check_case('10 pay-before then lets the corrected medicine through', 'dispensed', pg_temp.dispense(5, 7, 2));
select pg_temp.check_case('10 the reversed item''s badge goes once nothing is to be refunded', 'no badge', pg_temp.badge(4));
update commercial.payment_settings set pay_before_pharmacy = false where facility_id = 'b1620000-0000-4000-8000-000000000002';

-- p8 (no visit: its own pharmacy bill): 30000, the HMO covers 20000 and p8 pays 5000; given and reversed.
select pg_temp.accept(6, 8);
select pg_temp.check_case('10 p8''s medicine is on a pharmacy bill', 'pharmacy/30000',
  (select format('%s/%s', source, total_kobo) from commercial.bills where id = pg_temp.bill_of(8)));
-- 0186 (Ola's call 4 on hid-system#425, 7 December 2026: a medicine whose bill an HMO pays goes ahead once a cover of
-- that HMO stands on its own live line), end to end: 0162's dispensing hook asks the gate for the pharmacy work item,
-- and the pharmacist alone (payment is taken at the counter here too, wherePaid both) names the HMO payer and records
-- its cover. With pay-before on for pharmacy, in a savepoint rolled back at once (p8's bill has no payment yet, so its
-- payer may change): the patient pays, held; the pharmacist names the HMO payer with a member reference, still held (no
-- cover); she records that HMO's cover of 1 kobo on the medicine's line, and the dispensing gets past the hook (in a
-- savepoint of its own); the bill named the patient's again, held; the HMO's again with the cover cancelled by another
-- officer, held; the pharmacist records the cover again, and the medicine is dispensed.
savepoint medicine_hmo_cover;
update commercial.payment_settings set pay_before_pharmacy = true where facility_id = 'b1620000-0000-4000-8000-000000000002';
select pg_temp.dispense(6, 8, 2) as medicine_hmo_named \gset
select :'medicine_hmo_named' || ' | ' || pg_temp.ehr('p8-payer-hmo', 3, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)',
    pg_temp.bill_of(8), format('{"kind": "hmo", "hmoId": "%s", "reference": "MEMBER-P8-0001"}', pg_temp.v('s1')->'hmos'->0->>'id'),
    pg_temp.k('p8-payer-hmo'), pg_temp.h('p8-payer-hmo'))) as medicine_hmo_named \gset
select :'medicine_hmo_named' || ' ' || coalesce(pg_temp.v('p8-payer-hmo')->'payer'->>'kind', 'none')
  || ' | ' || pg_temp.dispense(6, 8, 2) as medicine_hmo_named \gset
select pg_temp.ehr('p8-cover', 3, format($s$select commercial.payment_record('%s', '{"method":"hmo","amountKobo":1,"hmoId":"%s","reference":"APP-P8-1","billLineId":"%s"}', null, '%s', '%s')$s$,
    pg_temp.bill_of(8), pg_temp.v('s1')->'hmos'->0->>'id', pg_temp.line_of(pg_temp.bill_of(8), 'pharmacy'),
    pg_temp.k('p8-cover'), pg_temp.h('p8-cover'))) as medicine_hmo_cover \gset
savepoint medicine_hmo_dispensed;
select :'medicine_hmo_cover' || ' | ' || pg_temp.dispense(6, 8, 2) as medicine_hmo_cover \gset
rollback to savepoint medicine_hmo_dispensed;
select pg_temp.ehr('p8-payer-patient', 3, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)',
    pg_temp.bill_of(8), '{"kind": "patient"}', pg_temp.k('p8-payer-patient'), pg_temp.h('p8-payer-patient')))
  as medicine_hmo_held \gset
select :'medicine_hmo_held' || ' ' || coalesce(pg_temp.v('p8-payer-patient')->'payer'->>'kind', 'none')
  || ' | ' || pg_temp.dispense(6, 8, 2)
  || ' | ' || pg_temp.ehr('p8-payer-hmo-again', 3, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)',
    pg_temp.bill_of(8), format('{"kind": "hmo", "hmoId": "%s", "reference": "MEMBER-P8-0001"}', pg_temp.v('s1')->'hmos'->0->>'id'),
    pg_temp.k('p8-payer-hmo-again'), pg_temp.h('p8-payer-hmo-again')))
  || ' | ' || pg_temp.ehr('p8-cover-cancel', 9, format($s$select commercial.hmo_cover_cancel('%s', '%s', 'The HMO declined the medicine', null, '%s', '%s')$s$,
    pg_temp.bill_of(8), (select id from commercial.hmo_covers where bill_id = pg_temp.bill_of(8) and status = 'pending_claim'),
    pg_temp.k('p8-cover-cancel'), pg_temp.h('p8-cover-cancel')))
  || ' | ' || pg_temp.dispense(6, 8, 2) as medicine_hmo_held \gset
select pg_temp.ehr('p8-cover-again', 3, format($s$select commercial.payment_record('%s', '{"method":"hmo","amountKobo":1,"hmoId":"%s","reference":"APP-P8-2","billLineId":"%s"}', null, '%s', '%s')$s$,
    pg_temp.bill_of(8), pg_temp.v('s1')->'hmos'->0->>'id', pg_temp.line_of(pg_temp.bill_of(8), 'pharmacy'),
    pg_temp.k('p8-cover-again'), pg_temp.h('p8-cover-again'))) as medicine_hmo_again \gset
select :'medicine_hmo_again' || ' | ' || pg_temp.dispense(6, 8, 2) as medicine_hmo_again \gset
rollback to savepoint medicine_hmo_cover;
select pg_temp.check_case('10 0186: with pay-before on, p8''s medicine is held while the patient pays, and still held once '
  || 'the pharmacist names an HMO payer with a member reference (no cover)',
  'HB409 PAYMENT_REQUIRED | ok hmo | HB409 PAYMENT_REQUIRED', :'medicine_hmo_named');
select pg_temp.check_case('10 0186: the pharmacist records that HMO''s 1-kobo cover on the medicine''s own line, and 0162''s '
  || 'dispensing hook lets the medicine through (Ola''s call 4)', 'ok | dispensed', :'medicine_hmo_cover');
select pg_temp.check_case('10 0186: the bill named the patient''s with the cover on the line: held; the HMO''s again with '
  || 'the cover cancelled by another officer: held', 'ok patient | HB409 PAYMENT_REQUIRED | ok | ok | HB409 PAYMENT_REQUIRED',
  :'medicine_hmo_held');
select pg_temp.check_case('10 0186: the pharmacist records the cover again, and the medicine is dispensed', 'ok | dispensed',
  :'medicine_hmo_again');
select pg_temp.check_case('10 the HMO covers 20000', 'ok',
  pg_temp.ehr('x', 2, format($s$select commercial.payment_record('%s', '{"method":"hmo","amountKobo":20000,"hmoId":"%s","reference":"APP-1001","billLineId":"%s"}', null, 'kbillingpay0000001005', repeat('f', 64))$s$,
    pg_temp.bill_of(8), pg_temp.v('s1')->'hmos'->0->>'id', pg_temp.line_of(pg_temp.bill_of(8), 'pharmacy'))));
select pg_temp.check_case('10 p8 pays 5000', 'ok',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":5000}', null, 'kbillingpay0000001006', repeat('1', 64))$s$, pg_temp.bill_of(8))));
select pg_temp.check_case('10 p8''s medicine is given', 'dispensed', pg_temp.dispense(6, 8, 2));
select pg_temp.reverse(6, 8);
select pg_temp.check_case('10 HMO part: the 5000 unpaid is dropped, p8''s 5000 is refund due, the HMO''s 20000 is cover over the bill',
  '0/5000/20000/0/0/5000/20000/paid', pg_temp.money(pg_temp.bill_of(8)));
select pg_temp.check_case('10 p8''s badge shows only the patient''s refund', 'true/5000/0', pg_temp.badge(6));
-- Money over the bill is easy to find: the list's money_over filter, the summary's moneyOver, the receivables' marks.
select pg_temp.check_case('10 the money_over list answers', 'ok',
  pg_temp.ehr('over', 2, $s$select commercial.bill_list('money_over', null, null, null, 1)$s$));
select pg_temp.check_case('10 the money_over list finds p8''s bill', 'true',
  (select exists (select 1 from jsonb_array_elements(pg_temp.v('over')->'items') item
                   where item->>'id' = pg_temp.bill_of(8)::text)::text));
select pg_temp.check_case('10 it lists exactly the bills with money over', 'true',
  (select (jsonb_array_length(pg_temp.v('over')->'items') = (select count(*) from commercial.bills
     where facility_id = 'b1620000-0000-4000-8000-000000000002' and status <> 'void'
       and refund_due_kobo + cover_over_kobo > 0))::text));
select pg_temp.check_case('10 the summary answers', 'ok',
  pg_temp.ehr('sum-over', 1, $s$select commercial.bill_summary(null)$s$));
select pg_temp.check_case('10 the summary counts money over', 'true',
  (select (pg_temp.v('sum-over')->'moneyOver' = (select jsonb_build_object('billCount', count(*),
             'refundDueKobo', coalesce(sum(refund_due_kobo), 0), 'coverOverKobo', coalesce(sum(cover_over_kobo), 0))
             from commercial.bills where facility_id = 'b1620000-0000-4000-8000-000000000002' and status <> 'void'
               and refund_due_kobo + cover_over_kobo > 0))::text));
select pg_temp.check_case('10 the receivables by HMO answer', 'ok',
  pg_temp.ehr('recv-over', 2, $s$select commercial.hmo_receivables(null, 1)$s$));
select pg_temp.check_case('10 the receivables count p8''s cover as over the bill', '1/20000',
  (select format('%s/%s', item->>'overBillCount', item->>'overBillKobo')
     from jsonb_array_elements(pg_temp.v('recv-over')->'items') item where item->>'hmoName' = 'Demo HMO'));
select pg_temp.check_case('10 the HMO''s covers answer', 'ok',
  pg_temp.ehr('recv-hmo', 2, format($s$select commercial.hmo_receivables('%s', 1)$s$,
    (select hmo_id from commercial.hmo_covers where bill_id = pg_temp.bill_of(8)))));
select pg_temp.check_case('10 p8''s cover is marked over the bill, p1''s is not', 'true/false',
  (select string_agg(item->>'overBill', '/' order by item->>'billId' = pg_temp.bill_of(8)::text desc)
     from jsonb_array_elements(pg_temp.v('recv-hmo')->'items') item
    where item->>'billId' in (pg_temp.bill_of(8)::text, pg_temp.bill_of(1)::text)));
select pg_temp.check_case('10 another officer cancels the HMO cover', 'ok',
  pg_temp.ehr('x', 9, format($s$select commercial.hmo_cover_cancel('%s', '%s', 'Medicine not given', null, 'kbillingcover00001001', repeat('2', 64))$s$,
    pg_temp.bill_of(8), (select id from commercial.hmo_covers where bill_id = pg_temp.bill_of(8)))));
select pg_temp.check_case('10 no cover over the bill now; the refund is unchanged', '0/5000/0/0/0/5000/0/paid',
  pg_temp.money(pg_temp.bill_of(8)));
select pg_temp.check_case('10 the 5000 is given back (payment cancelled as a refund)', 'ok',
  pg_temp.ehr('x', 9, format($s$select commercial.payment_void('%s', '%s', 'Refund: medicine not given', null, null, 'kbillingvoid000001001', repeat('3', 64))$s$,
    pg_temp.bill_of(8), (select id from commercial.payments where bill_id = pg_temp.bill_of(8) and method = 'cash'))));
select pg_temp.check_case('10 p8''s bill then has nothing on it and is void', '0/0/0/0/0/0/0/void',
  pg_temp.money(pg_temp.bill_of(8)));
select pg_temp.check_case('10 and the badge goes', 'no badge', pg_temp.badge(6));

-- p9 (its own pharmacy bill): 30000, 10000 waived and 20000 paid in full; given and reversed.
select pg_temp.accept(7, 9);
select pg_temp.check_case('10 the officer waives 10000 for p9', 'ok',
  pg_temp.ehr('x', 2, format($s$select commercial.payment_record('%s', '{"method":"waiver","amountKobo":10000,"reason":"Hardship case","billLineId":"%s"}', null, 'kbillingpay0000001007', repeat('4', 64))$s$, pg_temp.bill_of(9), pg_temp.line_of(pg_temp.bill_of(9), 'pharmacy'))));
select pg_temp.check_case('10 p9 pays the 20000 left', 'ok',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":20000}', null, 'kbillingpay0000001008', repeat('5', 64))$s$, pg_temp.bill_of(9))));
select pg_temp.check_case('10 p9''s medicine is given', 'dispensed', pg_temp.dispense(7, 9, 2));
select pg_temp.reverse(7, 9);
select pg_temp.check_case('10 waived part: p9''s 20000 is refund due, the 10000 waiver is cover over the bill',
  '0/20000/0/10000/0/20000/10000/paid', pg_temp.money(pg_temp.bill_of(9)));
select pg_temp.check_case('10 p9''s badge', 'true/20000/0', pg_temp.badge(7));

-- An anonymous walk-in lab bill (the contract's { source: lab, patient: { anonymous } }): a bill, not a counter sale.
select pg_temp.check_case('10 an anonymous lab bill is made', 'ok',
  pg_temp.ehr('labwalk', 1, format($s$select commercial.bill_create('{"source":"lab","patient":{"anonymous":true,"name":"Lab walk-in"},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kbillinglabwalk000001', repeat('6', 64))$s$, pg_temp.ids('fbc'))));
select pg_temp.check_case('10 it is a lab bill with the name only, not a counter sale', 'lab/false/null/Lab walk-in/unpaid/300000',
  (select format('%s/%s/%s/%s/%s/%s', b->>'source', b->>'counter', coalesce(b->>'patient', 'null'), b->>'displayName',
     b->>'status', b->>'totalKobo') from (select pg_temp.v('labwalk')->'bill' b) x));
select pg_temp.check_case('10 an anonymous lab bill with no name', 'ok',
  pg_temp.ehr('labwalk2', 1, format($s$select commercial.bill_create('{"source":"lab","patient":{"anonymous":true},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kbillinglabwalk000002', repeat('7', 64))$s$, pg_temp.ids('fbc'))));
select pg_temp.check_case('10 is shown as a walk-in', 'Walk-in', (select pg_temp.v('labwalk2')->'bill'->>'displayName'));
select pg_temp.check_case('10 it takes payment', 'ok',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":300000}', null, 'kbillingpay0000001009', repeat('8', 64))$s$, pg_temp.v('labwalk')->'bill'->>'id')));
select pg_temp.check_case('10 it is not put on a Health ID (counter sales only)', 'HB409 BILL_NOT_A_COUNTER_SALE',
  pg_temp.ehr('x', 5, format($s$select commercial.bill_attach_patient('%s', 'HID-BLAF22', 'kbillinglabwalk000003', repeat('9', 64))$s$,
    pg_temp.v('labwalk')->'bill'->>'id')));
select pg_temp.check_case('10 there is no hand-over for it', 'HB409 BILL_NOT_A_COUNTER_SALE',
  pg_temp.pharm('x', 3, format($s$select pharmacy.sale_hand_over('%s', null, 'kbillinglabwalk000004', repeat('a', 64))$s$,
    pg_temp.v('labwalk')->'bill'->>'id')));
select pg_temp.check_case('10 an anonymous visit bill is still refused', 'HB400 VALIDATION_FAILED',
  pg_temp.ehr('x', 1, format($s$select commercial.bill_create('{"source":"visit","patient":{"anonymous":true},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kbillinglabwalk000005', repeat('b', 64))$s$, pg_temp.ids('fbc'))));
select pg_temp.check_case('10 the stock ledger still agrees', 'true',
  (select pharmacy.stock_ledger_agrees('b1620000-0000-4000-8000-000000000002')::text));
select pg_temp.check_case('10 every bill''s totals agree at the end', '0', pg_temp.agree());

-- 11. Refills (ORD-12's 0154: further dispensings of one work item, numbered by fill_number). Without 0154 this
-- transaction adds its fill_number column and drops 0023's one-dispensing key (rolled back at the end); with 0154
-- both are already so. p8's prescription 8 (2 capsules): the line bills the first dispensing only; a refill is
-- refused while billing knows the work item (before and after the first one's reversal), and takes no stock; a
-- second dispensing recorded where no hook acts (no session facility) is not the line's, so its reversal leaves the
-- line and the bill; the first one's reversal takes the line off.
alter table pharmacy.dispensings add column if not exists fill_number smallint not null default 1;
alter table pharmacy.dispensings drop constraint if exists dispensings_work_item_id_key;
set local session_replication_role = replica;
insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  medication_code_system, medication_code, medication_display, frequency, instructions, status, quantity_to_dispense,
  quantity_unit)
values ('b1620610-0000-4000-8000-000000000008', 'b1620600-0000-4000-8000-000000000008', pg_temp.patient(8),
  'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), 'HID-MED',
  'MED-00042', 'Amoxicillin 500 mg capsule', 'twice a day', 'After food', 'active', 2, 'Capsule');
set local session_replication_role = origin;
select set_config('app.facility_id', 'b1620000-0000-4000-8000-000000000002', true),
  set_config('app.correlation_id', 'billing-suite-fixture', true);
insert into pharmacy.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_prescription_id,
  source_ehr_prescription_version, source_encounter_id, source_status, status, medication_code_system, medication_code,
  medication_display, frequency, instructions, prescribed_by, prescribed_at, accepted_by, accepted_by_membership_id,
  accepted_at, acceptance_reason, idempotency_key, request_sha256, correlation_id)
values ('b1620620-0000-4000-8000-000000000008', pg_temp.patient(8), 'b1620000-0000-4000-8000-000000000002',
  'b1620000-0000-4000-8000-000000000002', 'b1620610-0000-4000-8000-000000000008', 1,
  'b1620600-0000-4000-8000-000000000008', 'active', 'accepted', 'HID-MED', 'MED-00042', 'Amoxicillin 500 mg capsule',
  'twice a day', 'As directed', 'b1620100-0000-4000-8000-000000000004', clock_timestamp(),
  'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), clock_timestamp(),
  'Sent automatically when the prescription was activated', 'own-pharmacy-send:billing-8', repeat('0', 64),
  'billing-suite-correlation');
select pg_temp.accept(8, 8);
create function pg_temp.refill_line() returns text language sql as $f$
  select format('%s/%s/%s/%s/%s', origin, total_kobo, cancelled, dispensing_reversed_at is not null,
    coalesce(dispensing_id::text, 'none'))
    from commercial.bill_lines where work_item_id = 'b1620620-0000-4000-8000-000000000008'
$f$;
create function pg_temp.refill_bill() returns uuid language sql as $f$
  select bill_id from commercial.bill_lines where work_item_id = 'b1620620-0000-4000-8000-000000000008'
$f$;
create function pg_temp.amox_on_hand() returns bigint language sql as $f$
  select sum(on_hand)::bigint from pharmacy.stock_batches
   where facility_id = 'b1620000-0000-4000-8000-000000000002' and catalogue_item_id = (pg_temp.ids('amox'))::uuid
$f$;
create function pg_temp.refill(fill integer, in_session boolean) returns text language plpgsql as $f$
begin
  perform pg_temp.as_member(3, 'direct-care');
  if not in_session then
    perform set_config('app.facility_id', '', true);
  end if;
  insert into pharmacy.dispensings (id, work_item_id, work_item_version, patient_id, facility_id, medication_code_system,
    medication_code, medication_display, quantity_dispensed, quantity_unit, status, dispensed_by,
    dispensed_by_membership_id, reason, idempotency_key, request_sha256, correlation_id, fill_number)
  values (('b162064' || fill || '-0000-4000-8000-000000000008')::uuid, 'b1620620-0000-4000-8000-000000000008', 1,
    pg_temp.patient(8), 'b1620000-0000-4000-8000-000000000002', 'HID-MED', 'MED-00042', 'Amoxicillin 500 mg capsule', 2,
    'capsule', 'dispensed', 'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'Next supply as prescribed',
    'billing-refill-key-0000' || fill, repeat('0', 64), 'billing-suite-correlation', fill);
  return 'dispensed';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
select pg_temp.check_case('11 the line bills no dispensing before the first', 'pharmacy/30000/f/f/none',
  pg_temp.refill_line());
select pg_temp.check_case('11 the first dispensing is given', 'dispensed', pg_temp.dispense(8, 8, 2));
select pg_temp.check_case('11 the line bills the first dispensing',
  'pharmacy/30000/f/f/b1620640-0000-4000-8000-000000000008', pg_temp.refill_line());
insert into pg_temp.b_saved (label, value) values
  ('refill-money', to_jsonb(pg_temp.money(pg_temp.refill_bill()))), ('refill-stock', to_jsonb(pg_temp.amox_on_hand()));
select pg_temp.check_case('11 a refill of the billed medicine is refused', 'HB409 REFILL_BILLING_NOT_AVAILABLE',
  pg_temp.refill(2, true));
select pg_temp.check_case('11 the refused refill takes no stock', '0',
  (select ((pg_temp.v('refill-stock'))::bigint - pg_temp.amox_on_hand())::text));
select pg_temp.check_case('11 a second dispensing where no hook acts is recorded', 'dispensed', pg_temp.refill(2, false));
select pg_temp.check_case('11 the line still bills the first dispensing',
  'pharmacy/30000/f/f/b1620640-0000-4000-8000-000000000008', pg_temp.refill_line());
select pg_temp.check_case('11 the second dispensing changes no bill', 'true',
  (select (pg_temp.money(pg_temp.refill_bill()) = pg_temp.v('refill-money') #>> '{}')::text));
do $$ begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.dispensing_reversals (dispensing_id, dispensing_version, work_item_id, patient_id, facility_id,
    status, reversed_by, reversed_by_membership_id, reason, idempotency_key, request_sha256, correlation_id)
  values ('b1620642-0000-4000-8000-000000000008', 1, 'b1620620-0000-4000-8000-000000000008', pg_temp.patient(8),
    'b1620000-0000-4000-8000-000000000002', 'reversed', 'b1620100-0000-4000-8000-000000000003', pg_temp.member(3),
    'Second supply given in error', 'billing-reverse-key-208', repeat('0', 64), 'billing-suite-correlation');
end $$;
select pg_temp.check_case('11 reversing the second dispensing leaves the line on the bill',
  'pharmacy/30000/f/f/b1620640-0000-4000-8000-000000000008', pg_temp.refill_line());
select pg_temp.check_case('11 reversing the second dispensing changes no bill', 'true',
  (select (pg_temp.money(pg_temp.refill_bill()) = pg_temp.v('refill-money') #>> '{}')::text));
select pg_temp.check_case('11 nor writes to the bill''s log', '0',
  (select count(*)::text from commercial.bill_events where bill_id = pg_temp.refill_bill()
      and (details->>'dispensingReversed')::boolean));
select pg_temp.reverse(8, 8);
select pg_temp.check_case('11 reversing the first dispensing takes the line off',
  'pharmacy/30000/t/t/b1620640-0000-4000-8000-000000000008', pg_temp.refill_line());
select pg_temp.check_case('11 the bill''s log has that reversal', '1',
  (select count(*)::text from commercial.bill_events where bill_id = pg_temp.refill_bill()
      and (details->>'dispensingReversed')::boolean));
select pg_temp.check_case('11 after the first one''s reversal a refill is still refused',
  'HB409 REFILL_BILLING_NOT_AVAILABLE', pg_temp.refill(3, true));
select pg_temp.check_case('11 the stock ledger still agrees', 'true',
  (select pharmacy.stock_ledger_agrees('b1620000-0000-4000-8000-000000000002')::text));
select pg_temp.check_case('11 every bill''s totals agree at the end', '0', pg_temp.agree());

-- 11, paid: p9's prescription 9 (2 capsules), its own pharmacy bill paid in full for the first dispensing. A second
-- dispensing (recorded where no hook acts) and its reversal leave the paid bill as it was: the first one's charge stays
-- on, and nothing shows as refund due (bill, its log, the audit rows, the badge). A refill is refused. Only the first
-- dispensing's own reversal takes the line off, and then what was paid for it is the refund due.
set local session_replication_role = replica;
insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  medication_code_system, medication_code, medication_display, frequency, instructions, status, quantity_to_dispense,
  quantity_unit)
values ('b1620610-0000-4000-8000-000000000009', 'b1620600-0000-4000-8000-000000000009', pg_temp.patient(9),
  'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), 'HID-MED',
  'MED-00042', 'Amoxicillin 500 mg capsule', 'twice a day', 'After food', 'active', 2, 'Capsule');
set local session_replication_role = origin;
select set_config('app.facility_id', 'b1620000-0000-4000-8000-000000000002', true),
  set_config('app.correlation_id', 'billing-suite-fixture', true);
insert into pharmacy.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_prescription_id,
  source_ehr_prescription_version, source_encounter_id, source_status, status, medication_code_system, medication_code,
  medication_display, frequency, instructions, prescribed_by, prescribed_at, accepted_by, accepted_by_membership_id,
  accepted_at, acceptance_reason, idempotency_key, request_sha256, correlation_id)
values ('b1620620-0000-4000-8000-000000000009', pg_temp.patient(9), 'b1620000-0000-4000-8000-000000000002',
  'b1620000-0000-4000-8000-000000000002', 'b1620610-0000-4000-8000-000000000009', 1,
  'b1620600-0000-4000-8000-000000000009', 'active', 'accepted', 'HID-MED', 'MED-00042', 'Amoxicillin 500 mg capsule',
  'twice a day', 'As directed', 'b1620100-0000-4000-8000-000000000004', clock_timestamp(),
  'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), clock_timestamp(),
  'Sent automatically when the prescription was activated', 'own-pharmacy-send:billing-9', repeat('0', 64),
  'billing-suite-correlation');
select pg_temp.accept(9, 9);
create function pg_temp.paid_line() returns text language sql as $f$
  select format('%s/%s/%s/%s/%s', origin, total_kobo, cancelled, dispensing_reversed_at is not null,
    coalesce(dispensing_id::text, 'none'))
    from commercial.bill_lines where work_item_id = 'b1620620-0000-4000-8000-000000000009'
$f$;
create function pg_temp.paid_bill() returns uuid language sql as $f$
  select bill_id from commercial.bill_lines where work_item_id = 'b1620620-0000-4000-8000-000000000009'
$f$;
create function pg_temp.fill9(fill integer, in_session boolean) returns text language plpgsql as $f$
begin
  perform pg_temp.as_member(3, 'direct-care');
  if not in_session then
    perform set_config('app.facility_id', '', true);
  end if;
  insert into pharmacy.dispensings (id, work_item_id, work_item_version, patient_id, facility_id, medication_code_system,
    medication_code, medication_display, quantity_dispensed, quantity_unit, status, dispensed_by,
    dispensed_by_membership_id, reason, idempotency_key, request_sha256, correlation_id, fill_number)
  values (('b162064' || fill || '-0000-4000-8000-000000000009')::uuid, 'b1620620-0000-4000-8000-000000000009', 1,
    pg_temp.patient(9), 'b1620000-0000-4000-8000-000000000002', 'HID-MED', 'MED-00042', 'Amoxicillin 500 mg capsule', 2,
    'capsule', 'dispensed', 'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'Next supply as prescribed',
    'billing-refill-key-9000' || fill, repeat('0', 64), 'billing-suite-correlation', fill);
  return 'dispensed';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.reverse9(fill integer) returns text language plpgsql as $f$
begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.dispensing_reversals (dispensing_id, dispensing_version, work_item_id, patient_id, facility_id,
    status, reversed_by, reversed_by_membership_id, reason, idempotency_key, request_sha256, correlation_id)
  values (case when fill = 1 then 'b1620640-0000-4000-8000-000000000009'
               else ('b162064' || fill || '-0000-4000-8000-000000000009') end::uuid, 1,
    'b1620620-0000-4000-8000-000000000009', pg_temp.patient(9), 'b1620000-0000-4000-8000-000000000002', 'reversed',
    'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'Supply given in error',
    'billing-reverse-key-900' || fill, repeat('0', 64), 'billing-suite-correlation');
  return 'reversed';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
select pg_temp.check_case('11 paid: the first dispensing is given', 'dispensed', pg_temp.dispense(9, 9, 2));
select pg_temp.check_case('11 paid: the line bills the first dispensing',
  'pharmacy/30000/f/f/b1620640-0000-4000-8000-000000000009', pg_temp.paid_line());
select pg_temp.check_case('11 paid: the bill is paid in cash', 'ok',
  pg_temp.ehr('paid9', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":30000}', null, 'kbillingrefillpaid0001', repeat('1', 64))$s$, pg_temp.paid_bill())));
select pg_temp.check_case('11 paid: the bill', '30000/30000/0/0/0/0/0/paid', pg_temp.money(pg_temp.paid_bill()));
insert into pg_temp.b_saved (label, value) values ('paid-badge', to_jsonb(pg_temp.badge(9)));
select pg_temp.check_case('11 paid: the badge shows no refund', 'false/0/0', pg_temp.v('paid-badge') #>> '{}');
select pg_temp.check_case('11 paid: a refill of the paid medicine is refused', 'HB409 REFILL_BILLING_NOT_AVAILABLE',
  pg_temp.fill9(2, true));
select pg_temp.check_case('11 paid: a second dispensing where no hook acts is recorded', 'dispensed',
  pg_temp.fill9(2, false));
select pg_temp.check_case('11 paid: reversing the second dispensing', 'reversed', pg_temp.reverse9(2));
select pg_temp.check_case('11 paid: the first dispensing''s charge stays on the bill',
  'pharmacy/30000/f/f/b1620640-0000-4000-8000-000000000009', pg_temp.paid_line());
select pg_temp.check_case('11 paid: nothing shows as refund due', '30000/30000/0/0/0/0/0/paid',
  pg_temp.money(pg_temp.paid_bill()));
select pg_temp.check_case('11 paid: nor on the badge', 'false/0/0', pg_temp.badge(9));
select pg_temp.check_case('11 paid: nor in the bill''s log or the audit rows', '0/0',
  (select format('%s/%s',
     (select count(*) from commercial.bill_events where bill_id = pg_temp.paid_bill()
         and kind in ('dispensing-reversed', 'line-cancel')),
     (select count(*) from audit.events where resource_id = pg_temp.paid_bill()::text
         and action in ('commercial.bill.dispensing-reversed', 'commercial.bill.line-cancel')))));
select pg_temp.check_case('11 paid: the first dispensing''s own reversal', 'reversed', pg_temp.reverse9(1));
select pg_temp.check_case('11 paid: takes the line off',
  'pharmacy/30000/t/t/b1620640-0000-4000-8000-000000000009', pg_temp.paid_line());
select pg_temp.check_case('11 paid: and what was paid for it is the refund due', '0/30000/0/0/0/30000/0',
  (select string_agg(part, '/') from (select unnest((string_to_array(pg_temp.money(pg_temp.paid_bill()), '/'))[1:7]) part) parts));
select pg_temp.check_case('11 paid: the badge then shows the refund', 'true/30000/0', pg_temp.badge(9));
select pg_temp.check_case('11 paid: after it a refill is still refused', 'HB409 REFILL_BILLING_NOT_AVAILABLE',
  pg_temp.fill9(3, true));
select pg_temp.check_case('11 paid: every bill''s totals agree', '0', pg_temp.agree());

-- 12. Bill and receipt numbers past 999999: seven digits, never cut to six (which would repeat a number).
update commercial.number_counters set next_value = 999999
 where facility_id = 'b1620000-0000-4000-8000-000000000002' and kind = 'bill';
update commercial.number_counters set next_value = 999999
 where facility_id = 'b1620000-0000-4000-8000-000000000002' and kind = 'receipt'
   and year = extract(year from clock_timestamp() at time zone 'Africa/Lagos')::integer;
select pg_temp.check_case('12 bill 999999', 'ok',
  pg_temp.ehr('n6', 3, format($s$select commercial.bill_create('{"source":"pharmacy","patient":{"anonymous":true,"name":"Number check"},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kbillingnumbers000001', repeat('1', 64))$s$, pg_temp.ids('consult'))));
select pg_temp.check_case('12 bill 1000000', 'ok',
  pg_temp.ehr('n7', 3, format($s$select commercial.bill_create('{"source":"pharmacy","patient":{"anonymous":true,"name":"Number check"},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kbillingnumbers000002', repeat('2', 64))$s$, pg_temp.ids('consult'))));
select pg_temp.check_case('12 the bill numbers', 'B-999999/B-1000000',
  (select pg_temp.v('n6')->'bill'->>'number' || '/' || (pg_temp.v('n7')->'bill'->>'number')));
select pg_temp.check_case('12 receipt 999999', 'ok',
  pg_temp.ehr('r6', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":1000}', null, 'kbillingnumbers000003', repeat('3', 64))$s$, pg_temp.v('n7')->'bill'->>'id')));
select pg_temp.check_case('12 receipt 1000000', 'ok',
  pg_temp.ehr('r7', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":1000}', null, 'kbillingnumbers000004', repeat('4', 64))$s$, pg_temp.v('n7')->'bill'->>'id')));
select pg_temp.check_case('12 the receipt numbers', '999999/1000000',
  (select string_agg(split_part(receipt_number, '-', 3), '/' order by receipt_number collate "C" desc)
     from commercial.payments where bill_id = (pg_temp.v('n7')->'bill'->>'id')::uuid));
select pg_temp.check_case('12 every bill''s totals agree', '0', pg_temp.agree());

-- 13. Facility items (ORD-7's, HID-FACILITY and the item's id; coordinator decision, option 2, #258, 25 November
-- 2026): a drug or a test is priced by one of this facility's own active items of its kind, never another facility's
-- or a withdrawn one; the accepted prescription and the own lab work item find their price by the code pair, the
-- dispensing takes the facility item's stock; another facility's facility code (a routed prescription) is not counted
-- as unpriced here, this facility's own unpriced one is. With ORD-7's file applied its own table is used; without it a
-- stand-in of its shape is made here (rolled back). Neither takes a write from its owner, so the five items are
-- written into either by the suite's superuser (below).
select pg_temp.check_case('13 a facility code must be an item id', 'HB400 VALIDATION_FAILED',
  pg_temp.ehr('x', 2, $s$select commercial.catalogue_create('{"kind":"drug","name":"Facility mixture","prescriptionOnly":false,"nationalCodeSystem":"HID-FACILITY","nationalCode":"MIXTURE-1","prices":{"cashKobo":5000,"hmo":[]}}', 'kbillingfacility000001', repeat('1', 64))$s$));
select pg_temp.check_case('13 a facility code is never for an other item', 'HB400 VALIDATION_FAILED',
  pg_temp.ehr('x', 2, $s$select commercial.catalogue_create('{"kind":"other","name":"Facility dressing","nationalCodeSystem":"HID-FACILITY","nationalCode":"b1621300-0000-4000-8000-000000000001","prices":{"cashKobo":5000,"hmo":[]}}', 'kbillingfacility000002', repeat('2', 64))$s$));
select pg_temp.check_case('13 a facility code that names no item', 'HB409 NATIONAL_CODE_NOT_FOUND',
  pg_temp.ehr('x', 2, $s$select commercial.catalogue_create('{"kind":"drug","name":"Facility mixture","prescriptionOnly":false,"nationalCodeSystem":"HID-FACILITY","nationalCode":"b1621300-0000-4000-8000-0000000000ff","prices":{"cashKobo":5000,"hmo":[]}}', 'kbillingfacility000003', repeat('3', 64))$s$));
-- A table of that name another role owns is never read as the owner (no runtime can make one in schema ehr; the
-- check holds anyway): its row is not found.
do $$ begin
  if to_regclass('ehr.catalog_facility_items') is null then
    create table ehr.catalog_facility_items (id uuid primary key, facility_id uuid not null, kind text not null,
      active boolean not null);
    insert into ehr.catalog_facility_items values
      ('b1621300-0000-4000-8000-000000000001', 'b1620000-0000-4000-8000-000000000002', 'medicine', true);
    grant select on ehr.catalog_facility_items to public;
    alter table ehr.catalog_facility_items owner to hid_ehr_runtime;
  end if;
end $$;
select pg_temp.check_case('13 a facility item in a table another role owns is not found', 'HB409 NATIONAL_CODE_NOT_FOUND',
  pg_temp.ehr('x', 2, $s$select commercial.catalogue_create('{"kind":"drug","name":"Planted mixture","prescriptionOnly":false,"nationalCodeSystem":"HID-FACILITY","nationalCode":"b1621300-0000-4000-8000-000000000001","prices":{"cashKobo":5000,"hmo":[]}}', 'kbillingfacility000012', repeat('c', 64))$s$));
do $$ begin
  if (select pg_get_userbyid(relowner) from pg_class where oid = to_regclass('ehr.catalog_facility_items'))
     = 'hid_ehr_runtime' then
    drop table ehr.catalog_facility_items;
  end if;
end $$;
-- ORD-7's table when that file is applied; otherwise a stand-in of the shape Ola's ORD-7 note gives (#258, 26 November 2026,
-- 12:44 UTC), made here and rolled back: owned by the schema owner, row security forced, read by the owner through
-- an owner read policy only (as 0141's), read and written by the EHR runtime at its session's facility only, the
-- display, key, request sha256 and creator NOT NULL, the creator a member of the item's facility.
do $$
declare
  owner_name text := (select pg_get_userbyid(nspowner) from pg_namespace where nspname = 'commercial');
begin
  if to_regclass('ehr.catalog_facility_items') is null then
    create table ehr.catalog_facility_items (
      id uuid primary key default gen_random_uuid(),
      facility_id uuid not null references identity.facilities(id),
      kind text not null check (kind in ('medicine', 'lab_test')),
      display text not null check (length(btrim(display)) between 1 and 500),
      generic_name text check (generic_name is null or length(btrim(generic_name)) between 1 and 200),
      category text check (category is null or category in ('haematology', 'chemistry', 'microbiology', 'serology',
        'parasitology', 'urine-and-stool', 'hormones', 'molecular', 'blood-bank', 'immunology', 'histopathology', 'other')),
      active boolean not null default true,
      row_version integer not null default 1 check (row_version >= 1),
      idempotency_key text not null check (idempotency_key ~ '^[A-Za-z0-9._:-]{16,128}$'),
      request_sha256 text not null check (request_sha256 ~ '^[0-9a-f]{64}$'),
      created_by uuid not null,
      created_by_membership_id uuid not null,
      created_at timestamptz not null default clock_timestamp(),
      changed_by uuid,
      changed_by_membership_id uuid,
      changed_at timestamptz,
      check ((changed_by is null) = (changed_by_membership_id is null) and (changed_by is null) = (changed_at is null)),
      unique (facility_id, created_by, idempotency_key),
      foreign key (created_by_membership_id, facility_id, created_by)
        references identity.staff_facility_memberships(id, facility_id, account_id));
    create unique index catalog_facility_items_active_name on ehr.catalog_facility_items (facility_id, kind,
      lower(display)) where active;
    execute format('alter table ehr.catalog_facility_items owner to %I', owner_name);
    alter table ehr.catalog_facility_items enable row level security;
    alter table ehr.catalog_facility_items force row level security;
    create policy catalog_facility_items_owner_read on ehr.catalog_facility_items for select
      using (pg_has_role((select relation.relowner from pg_class relation
                           where relation.oid = 'ehr.catalog_facility_items'::regclass), 'USAGE'));
    create policy catalog_facility_items_read on ehr.catalog_facility_items for select to hid_ehr_runtime
      using (facility_id = (select platform.current_facility_id()));
    create policy catalog_facility_items_insert on ehr.catalog_facility_items for insert to hid_ehr_runtime
      with check (facility_id = (select platform.current_facility_id())
                  and created_by_membership_id = (select platform.current_membership_id()));
  end if;
end $$;
select pg_temp.check_case('13 the facility items table is the schema owner''s, its row security forced', 'true',
  (select (relation.relrowsecurity and relation.relforcerowsecurity
           and relation.relowner = (select nspowner from pg_namespace where nspname = 'commercial'))::text
     from pg_class relation where relation.oid = 'ehr.catalog_facility_items'::regclass));
-- So its owner cannot write it (no owner write policy): the five items are written by the suite's superuser, to
-- which row security does not apply, with triggers and foreign keys off for these rows only (ORD-7's guard and its
-- write path are ORD-7's suite's). Every NOT NULL column without a default is filled from the catalog, and a
-- medicine's generic name (the contract requires one); the creator is facility A's admin, or facility B's cashier for
-- B's item. A write that still fails is this case's outcome, and the suite goes on to report every case.
do $$
declare
  column_names text := '';
  value_list text := '';
  target record;
  item record;
begin
  for target in
    select attribute.attname as name, format_type(attribute.atttypid, attribute.atttypmod) as type_name,
           type_row.typname, type_row.typcategory, type_row.typtype, attribute.atttypid
      from pg_attribute attribute
      join pg_type type_row on type_row.oid = attribute.atttypid
     where attribute.attrelid = 'ehr.catalog_facility_items'::regclass and attribute.attnum > 0
       and not attribute.attisdropped and attribute.attgenerated = '' and attribute.attidentity = ''
       and (attribute.attname in ('id', 'facility_id', 'kind', 'active', 'generic_name')
            or (attribute.attnotnull and not attribute.atthasdef))
     order by attribute.attnum
  loop
    column_names := column_names || case when column_names = '' then '' else ', ' end || quote_ident(target.name);
    value_list := value_list || case when value_list = '' then '' else ', ' end || '(' || case
      when target.name = 'id' then '$1'
      when target.name = 'facility_id' then '$2'
      when target.name = 'kind' then '$3'
      when target.name = 'active' then '$4'
      when target.name = 'generic_name' then 'case when $3 = ''medicine'' then $5 end'
      when target.name like '%membership\_id' then '$6'
      when target.typname = 'uuid' and (target.name like '%\_by' or target.name like '%account%') then '$7'
      when target.name like '%sha256%' then quote_literal(repeat('0', 64))
      when target.name like '%idempotency%' or target.name like '%\_key' then '''billing-suite-facility-item-'' || $8'
      when target.name like '%code\_system' then quote_literal('HID-FACILITY')
      when target.name = 'code' then '$1::text'
      when target.name = 'category' then quote_literal('other')
      when target.typtype = 'e' then quote_literal((select enum_row.enumlabel from pg_enum enum_row
                                                     where enum_row.enumtypid = target.atttypid
                                                     order by enum_row.enumsortorder limit 1))
      when target.typname = 'uuid' then 'gen_random_uuid()'
      when target.typname in ('json', 'jsonb') then quote_literal('{}')
      when target.typname = 'tsvector' then quote_literal('')
      when target.typcategory = 'A' then quote_literal('{}')
      when target.typcategory = 'D' then 'clock_timestamp()'
      when target.typcategory = 'N' then '1'
      when target.typcategory = 'B' then 'false'
      else '$5' end || ')::' || target.type_name;
  end loop;
  perform set_config('session_replication_role', 'replica', true);
  for item in
    select listed.* from (values
      (1, 'b1620000-0000-4000-8000-000000000002', 'medicine', true, 'Facility mixture', 7),
      (2, 'b1620000-0000-4000-8000-000000000002', 'lab_test', true, 'Facility malaria smear', 7),
      (3, 'b1620000-0000-4000-8000-000000000002', 'medicine', false, 'Withdrawn mixture', 7),
      (4, 'b1620000-0000-4000-8000-000000000012', 'medicine', true, 'Other facility mixture', 6),
      (5, 'b1620000-0000-4000-8000-000000000002', 'medicine', true, 'Facility tonic', 7))
      listed(n, facility, kind, active, display, creator)
  loop
    execute format('insert into ehr.catalog_facility_items (%s) values (%s)', column_names, value_list)
      using ('b1621300-0000-4000-8000-00000000000' || item.n)::uuid, item.facility::uuid, item.kind, item.active,
        item.display, pg_temp.member(item.creator),
        ('b1620100-0000-4000-8000-0000000000' || lpad(item.creator::text, 2, '0'))::uuid, lpad(item.n::text, 4, '0');
  end loop;
  perform set_config('session_replication_role', 'origin', true);
  perform pg_temp.check_case('13 the five facility items are written', 'ok', 'ok');
exception when others then
  perform set_config('session_replication_role', 'origin', true);
  perform pg_temp.check_case('13 the five facility items are written', 'ok', sqlstate || ' ' || sqlerrm);
end $$;
select pg_temp.check_case('13 a drug priced by this facility''s own medicine', 'ok',
  pg_temp.ehr('fmed', 2, $s$select commercial.catalogue_create('{"kind":"drug","name":"Facility mixture","form":"liquid","prescriptionOnly":false,"nationalCodeSystem":"HID-FACILITY","nationalCode":"b1621300-0000-4000-8000-000000000001","prices":{"cashKobo":5000,"hmo":[]}}', 'kbillingfacility000004', repeat('4', 64))$s$));
select pg_temp.check_case('13 the item answers its facility link', 'HID-FACILITY/b1621300-0000-4000-8000-000000000001/5000',
  (select format('%s/%s/%s', v->>'nationalCodeSystem', v->>'nationalCode', v->'prices'->>'cashKobo')
     from pg_temp.v('fmed') v));
select pg_temp.check_case('13 a test priced by this facility''s own lab test', 'ok',
  pg_temp.ehr('flab', 2, $s$select commercial.catalogue_create('{"kind":"lab_test","name":"Facility malaria smear","nationalCodeSystem":"HID-FACILITY","nationalCode":"b1621300-0000-4000-8000-000000000002","prices":{"cashKobo":80000,"hmo":[]}}', 'kbillingfacility000005', repeat('5', 64))$s$));
select pg_temp.check_case('13 the same facility item twice', 'HB409 NATIONAL_CODE_ALREADY_PRICED',
  pg_temp.ehr('x', 2, $s$select commercial.catalogue_create('{"kind":"drug","name":"Facility mixture again","prescriptionOnly":false,"nationalCodeSystem":"HID-FACILITY","nationalCode":"b1621300-0000-4000-8000-000000000001","prices":{"cashKobo":1,"hmo":[]}}', 'kbillingfacility000006', repeat('6', 64))$s$));
select pg_temp.check_case('13 a drug with a lab test''s id', 'HB409 NATIONAL_CODE_NOT_FOUND',
  pg_temp.ehr('x', 2, $s$select commercial.catalogue_create('{"kind":"drug","name":"Wrong kind","prescriptionOnly":false,"nationalCodeSystem":"HID-FACILITY","nationalCode":"b1621300-0000-4000-8000-000000000002","prices":{"cashKobo":1,"hmo":[]}}', 'kbillingfacility000007', repeat('7', 64))$s$));
select pg_temp.check_case('13 a withdrawn facility item', 'HB409 NATIONAL_CODE_NOT_FOUND',
  pg_temp.ehr('x', 2, $s$select commercial.catalogue_create('{"kind":"drug","name":"Withdrawn mixture","prescriptionOnly":false,"nationalCodeSystem":"HID-FACILITY","nationalCode":"b1621300-0000-4000-8000-000000000003","prices":{"cashKobo":1,"hmo":[]}}', 'kbillingfacility000008', repeat('8', 64))$s$));
select pg_temp.check_case('13 another facility''s item', 'HB409 NATIONAL_CODE_NOT_FOUND',
  pg_temp.ehr('x', 2, $s$select commercial.catalogue_create('{"kind":"drug","name":"Other facility mixture","prescriptionOnly":false,"nationalCodeSystem":"HID-FACILITY","nationalCode":"b1621300-0000-4000-8000-000000000004","prices":{"cashKobo":1,"hmo":[]}}', 'kbillingfacility000009', repeat('9', 64))$s$));
select pg_temp.check_case('13 the facility item is kept in stock (bottle)', 'ok',
  pg_temp.pharm('fstk', 3, format($s$select pharmacy.stock_settings_put('%s', 'bottle', 2, 0, 'kbillingfacility000010', repeat('a', 64))$s$, pg_temp.ids('fmed'))));
select pg_temp.check_case('13 ten bottles are received', 'ok',
  pg_temp.pharm('frcv', 3, format($s$select pharmacy.stock_receive(jsonb_build_object('lines', jsonb_build_array(
      jsonb_build_object('catalogueItemId', '%1$s', 'batchNumber', 'FAC-1', 'expiresOn', (clock_timestamp() at time zone 'Africa/Lagos')::date + 200, 'quantity', 10))), 'kbillingfacility000011', repeat('b', 64))$s$, pg_temp.ids('fmed'))));
-- p9's prescriptions 13 (this facility's mixture, 2 bottles) and 14 (another facility's, routed here; no price here),
-- and p9's own lab work item for the facility smear.
set local session_replication_role = replica;
insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  medication_code_system, medication_code, medication_display, frequency, instructions, status, quantity_to_dispense,
  quantity_unit)
values
  ('b1620610-0000-4000-8000-000000000013', 'b1620600-0000-4000-8000-000000000009', pg_temp.patient(9),
   'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), 'HID-FACILITY',
   'b1621300-0000-4000-8000-000000000001', 'Facility mixture', 'twice a day', 'After food', 'active', 2, 'Bottle'),
  ('b1620610-0000-4000-8000-000000000014', 'b1620600-0000-4000-8000-000000000009', pg_temp.patient(9),
   'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), 'HID-FACILITY',
   'b1621300-0000-4000-8000-000000000004', 'Other facility mixture', 'daily', 'At night', 'active', 1, 'Bottle');
insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  test_code_system, test_code, test_display, status)
values ('b1620630-0000-4000-8000-000000000013', 'b1620600-0000-4000-8000-000000000009', pg_temp.patient(9),
  'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), 'HID-FACILITY',
  'b1621300-0000-4000-8000-000000000002', 'Facility malaria smear', 'active');
set local session_replication_role = origin;
select set_config('app.facility_id', 'b1620000-0000-4000-8000-000000000002', true),
  set_config('app.correlation_id', 'billing-suite-fixture', true);
insert into pharmacy.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_prescription_id,
  source_ehr_prescription_version, source_encounter_id, source_status, status, medication_code_system, medication_code,
  medication_display, frequency, instructions, prescribed_by, prescribed_at, accepted_by, accepted_by_membership_id,
  accepted_at, acceptance_reason, idempotency_key, request_sha256, correlation_id)
select ('b1620620-0000-4000-8000-0000000000' || n)::uuid, pg_temp.patient(9), 'b1620000-0000-4000-8000-000000000002',
  'b1620000-0000-4000-8000-000000000002', ('b1620610-0000-4000-8000-0000000000' || n)::uuid, 1,
  'b1620600-0000-4000-8000-000000000009', 'active', 'accepted', 'HID-FACILITY', code, display, 'daily', 'As directed',
  'b1620100-0000-4000-8000-000000000004', clock_timestamp(), 'b1620100-0000-4000-8000-000000000004', pg_temp.member(4),
  clock_timestamp(), 'Sent automatically when the prescription was activated', 'own-pharmacy-send:billing-' || n,
  repeat('0', 64), 'billing-suite-correlation'
from (values (13, 'b1621300-0000-4000-8000-000000000001', 'Facility mixture'),
             (14, 'b1621300-0000-4000-8000-000000000004', 'Other facility mixture')) listed(n, code, display);
do $$ begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.work_item_acceptances (work_item_id, patient_id, facility_id, accepted_by, accepted_by_membership_id,
    accepted_with, idempotency_key, request_sha256, correlation_id)
  select ('b1620620-0000-4000-8000-0000000000' || n)::uuid, pg_temp.patient(9), 'b1620000-0000-4000-8000-000000000002',
    'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'accept', 'billing-accept-key-10' || n, repeat('0', 64),
    'billing-suite-correlation'
  from generate_series(13, 14) n;
end $$;
select pg_temp.check_case('13 the accepted facility medicine has its line', 'pharmacy/2/10000/f',
  (select format('%s/%s/%s/%s', origin, quantity, total_kobo, check_quantity) from commercial.bill_lines
    where work_item_id = 'b1620620-0000-4000-8000-000000000013'));
select pg_temp.check_case('13 another facility''s facility code: no line, not counted here', '0/0',
  (select format('%s/%s',
     (select count(*) from commercial.bill_lines where work_item_id = 'b1620620-0000-4000-8000-000000000014'),
     (select count(*) from commercial.unpriced_code_hits where code = 'b1621300-0000-4000-8000-000000000004'))));
do $$ begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.dispensings (id, work_item_id, work_item_version, patient_id, facility_id, medication_code_system,
    medication_code, medication_display, quantity_dispensed, quantity_unit, status, dispensed_by, dispensed_by_membership_id,
    reason, idempotency_key, request_sha256, correlation_id)
  values ('b1620640-0000-4000-8000-000000000013', 'b1620620-0000-4000-8000-000000000013', 1, pg_temp.patient(9),
    'b1620000-0000-4000-8000-000000000002', 'HID-FACILITY', 'b1621300-0000-4000-8000-000000000001', 'Facility mixture',
    2, 'bottle', 'dispensed', 'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'Dispensed as prescribed',
    'billing-dispense-key-1013', repeat('0', 64), 'billing-suite-correlation');
end $$;
select pg_temp.check_case('13 the dispensing took two bottles of the facility item', '8',
  (select sum(on_hand)::text from pharmacy.stock_batches where catalogue_item_id = (pg_temp.ids('fmed'))::uuid));
select pg_temp.check_case('13 and the line bills it', 'b1620640-0000-4000-8000-000000000013',
  (select dispensing_id::text from commercial.bill_lines where work_item_id = 'b1620620-0000-4000-8000-000000000013'));
do $$ begin
  perform pg_temp.as_member(8, 'direct-care');
  insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id, source_ehr_order_version,
    source_encounter_id, status, priority, test_code_system, test_code, test_name, requested_by, requested_at, accepted_by,
    accepted_by_membership_id, accepted_at, idempotency_key, request_sha256, correlation_id)
  values ('b1620650-0000-4000-8000-000000000013', pg_temp.patient(9), 'b1620000-0000-4000-8000-000000000002',
    'b1620000-0000-4000-8000-000000000002', 'b1620630-0000-4000-8000-000000000013', 1,
    'b1620600-0000-4000-8000-000000000009', 'accepted', 'routine', 'HID-FACILITY', 'b1621300-0000-4000-8000-000000000002',
    'Facility malaria smear', 'b1620100-0000-4000-8000-000000000004', clock_timestamp(),
    'b1620100-0000-4000-8000-000000000008', pg_temp.member(8), clock_timestamp(), 'billing-lab-key-000013', repeat('0', 64),
    'billing-suite-correlation');
end $$;
select pg_temp.check_case('13 the own lab work item for the facility test has its line', 'lab/1/80000',
  (select format('%s/%s/%s', origin, quantity, total_kobo) from commercial.bill_lines
    where work_item_id = 'b1620650-0000-4000-8000-000000000013'));
-- This facility's own medicine, not on the price list: counted for "Not on the price list".
set local session_replication_role = replica;
insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  medication_code_system, medication_code, medication_display, frequency, instructions, status, quantity_to_dispense,
  quantity_unit)
values ('b1620610-0000-4000-8000-000000000015', 'b1620600-0000-4000-8000-000000000009', pg_temp.patient(9),
  'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), 'HID-FACILITY',
  'b1621300-0000-4000-8000-000000000005', 'Facility tonic', 'daily', 'At night', 'active', 1, 'Bottle');
set local session_replication_role = origin;
select set_config('app.facility_id', 'b1620000-0000-4000-8000-000000000002', true),
  set_config('app.correlation_id', 'billing-suite-fixture', true);
insert into pharmacy.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_prescription_id,
  source_ehr_prescription_version, source_encounter_id, source_status, status, medication_code_system, medication_code,
  medication_display, frequency, instructions, prescribed_by, prescribed_at, accepted_by, accepted_by_membership_id,
  accepted_at, acceptance_reason, idempotency_key, request_sha256, correlation_id)
values ('b1620620-0000-4000-8000-000000000015', pg_temp.patient(9), 'b1620000-0000-4000-8000-000000000002',
  'b1620000-0000-4000-8000-000000000002', 'b1620610-0000-4000-8000-000000000015', 1,
  'b1620600-0000-4000-8000-000000000009', 'active', 'accepted', 'HID-FACILITY', 'b1621300-0000-4000-8000-000000000005',
  'Facility tonic', 'daily', 'As directed', 'b1620100-0000-4000-8000-000000000004', clock_timestamp(),
  'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), clock_timestamp(),
  'Sent automatically when the prescription was activated', 'own-pharmacy-send:billing-15', repeat('0', 64),
  'billing-suite-correlation');
do $$ begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.work_item_acceptances (work_item_id, patient_id, facility_id, accepted_by, accepted_by_membership_id,
    accepted_with, idempotency_key, request_sha256, correlation_id)
  values ('b1620620-0000-4000-8000-000000000015', pg_temp.patient(9), 'b1620000-0000-4000-8000-000000000002',
    'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'accept', 'billing-accept-key-1015', repeat('0', 64),
    'billing-suite-correlation');
end $$;
select pg_temp.check_case('13 this facility''s own unpriced item is counted', '0/1',
  (select format('%s/%s',
     (select count(*) from commercial.bill_lines where work_item_id = 'b1620620-0000-4000-8000-000000000015'),
     (select count(*) from commercial.unpriced_code_hits where code = 'b1621300-0000-4000-8000-000000000005'))));
select pg_temp.check_case('13 the stock ledger agrees', 'true',
  (select pharmacy.stock_ledger_agrees('b1620000-0000-4000-8000-000000000002')::text));
select pg_temp.check_case('13 every bill''s totals agree', '0', pg_temp.agree());

-- 14. The owner's decisions on Rahman's items 7 and 8 (26 November 2026).
--   Item 7: only staff who hold pharmacy.walk-in.create or the front desk's code (identity.registration.write) put a
--   counter sale on a Health ID; a cashier never does, so a cashier sees only what a bill shows. The front desk finds
--   by a Health ID alone only this facility's own patients (0132's desk rule), so another facility's patient is not
--   named; the pharmacist finds the patient as the walk-in does (0161's counter sale).
--   Item 8: each HMO cover and each waiver is recorded against its bill line, and a reversal gives back only what the
--   patient paid for that line: Rahman's N4,000 + N300 example (consultation paid in cash; a medicine of 30000 the
--   HMO covers 20000 and the patient pays 10000), the same with a waiver, and a part-paid bill.
-- p10 is registered at Billing Clinic A's desk with no NIN (0130); p11-p13 are visits with one medicine each.
set local session_replication_role = replica;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, dob, status, source_system)
select pg_temp.patient(n), hid, first, last, first || ' ' || last, 'female', date '1990-01-01' + n, 'active', source
from (values (10, 'HID-BLAK22', 'Kemi', 'Billten', 'hid-desk-registration'), (11, 'HID-BLAL22', 'Lola', 'Billeleven', 'hid'),
  (12, 'HID-BLAM22', 'Musa', 'Billtwelve', 'hid'), (13, 'HID-BLAN22', 'Ngozi', 'Billthirteen', 'hid')) listed(n, hid, first, last, source);
insert into identity.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, status,
  first_name, last_name, full_name, dob, gender, identity_evidence, no_nin_reason, resolved_patient_id,
  reviewed_by_account_id, reviewed_by_membership_id, review_reason, review_idempotency_key, review_request_sha256,
  idempotency_key, request_sha256)
values ('b1621400-0000-4000-8000-000000000001', 'b1620000-0000-4000-8000-000000000002',
  'b1620100-0000-4000-8000-000000000005', pg_temp.member(5), 'approved_new_identity', 'Kemi', 'Billten', 'Kemi Billten',
  date '2000-01-11', 'female', 'none', 'no_nin', pg_temp.patient(10), 'b1620100-0000-4000-8000-000000000007',
  pg_temp.member(7), 'Approved at the desk (fictional)', 'billing-registration-review-1', repeat('0', 64),
  'billing-registration-key-0001', repeat('0', 64));
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at)
select ('b1620600-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, pg_temp.patient(n),
  'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), 'ambulatory',
  'in_progress', clock_timestamp()
from generate_series(11, 13) n;
insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  medication_code_system, medication_code, medication_display, frequency, instructions, status, quantity_to_dispense,
  quantity_unit)
select ('b1620610-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, ('b1620600-0000-4000-8000-' || lpad(p::text, 12, '0'))::uuid,
  pg_temp.patient(p), 'b1620000-0000-4000-8000-000000000002', 'b1620100-0000-4000-8000-000000000004', pg_temp.member(4),
  'HID-MED', 'MED-00042', 'Amoxicillin 500 mg capsule', 'twice a day', 'After food', 'active', 2, 'Capsule'
from (values (16, 11), (17, 12), (18, 13)) listed(n, p);
set local session_replication_role = origin;
select set_config('app.facility_id', 'b1620000-0000-4000-8000-000000000002', true),
  set_config('app.correlation_id', 'billing-suite-fixture', true);
insert into pharmacy.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_prescription_id,
  source_ehr_prescription_version, source_encounter_id, source_status, status, medication_code_system, medication_code,
  medication_display, frequency, instructions, prescribed_by, prescribed_at, accepted_by, accepted_by_membership_id,
  accepted_at, acceptance_reason, idempotency_key, request_sha256, correlation_id)
select ('b1620620-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, pg_temp.patient(p), 'b1620000-0000-4000-8000-000000000002',
  'b1620000-0000-4000-8000-000000000002', ('b1620610-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 1,
  ('b1620600-0000-4000-8000-' || lpad(p::text, 12, '0'))::uuid, 'active', 'accepted', 'HID-MED', 'MED-00042',
  'Amoxicillin 500 mg capsule', 'twice a day', 'As directed', 'b1620100-0000-4000-8000-000000000004', clock_timestamp(),
  'b1620100-0000-4000-8000-000000000004', pg_temp.member(4), clock_timestamp(),
  'Sent automatically when the prescription was activated', 'own-pharmacy-send:billing-' || n, repeat('0', 64),
  'billing-suite-correlation'
from (values (16, 11), (17, 12), (18, 13)) listed(n, p);
create function pg_temp.wi(n integer) returns uuid language sql immutable as $f$
  select ('b1620620-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$f$;
create function pg_temp.accept14(n integer, patient integer) returns void language plpgsql as $f$
begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.work_item_acceptances (work_item_id, patient_id, facility_id, accepted_by, accepted_by_membership_id,
    accepted_with, idempotency_key, request_sha256, correlation_id)
  values (pg_temp.wi(n), pg_temp.patient(patient), 'b1620000-0000-4000-8000-000000000002',
    'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'accept', 'billing-accept-key-14' || n, repeat('0', 64),
    'billing-suite-correlation');
end
$f$;
create function pg_temp.dispense14(n integer, patient integer) returns text language plpgsql as $f$
begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.dispensings (id, work_item_id, work_item_version, patient_id, facility_id, medication_code_system,
    medication_code, medication_display, quantity_dispensed, quantity_unit, status, dispensed_by, dispensed_by_membership_id,
    reason, idempotency_key, request_sha256, correlation_id)
  values (('b1620640-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, pg_temp.wi(n), 1, pg_temp.patient(patient),
    'b1620000-0000-4000-8000-000000000002', 'HID-MED', 'MED-00042', 'Amoxicillin 500 mg capsule', 2, 'capsule',
    'dispensed', 'b1620100-0000-4000-8000-000000000003', pg_temp.member(3), 'Dispensed as prescribed',
    'billing-dispense-key-14' || n, repeat('0', 64), 'billing-suite-correlation');
  return 'dispensed';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.reverse14(n integer, patient integer) returns void language plpgsql as $f$
begin
  perform pg_temp.as_member(3, 'direct-care');
  insert into pharmacy.dispensing_reversals (dispensing_id, dispensing_version, work_item_id, patient_id, facility_id,
    status, reversed_by, reversed_by_membership_id, reason, idempotency_key, request_sha256, correlation_id)
  values (('b1620640-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 1, pg_temp.wi(n), pg_temp.patient(patient),
    'b1620000-0000-4000-8000-000000000002', 'reversed', 'b1620100-0000-4000-8000-000000000003', pg_temp.member(3),
    'Wrong patient picked', 'billing-reverse-key-14' || n, repeat('0', 64), 'billing-suite-correlation');
end
$f$;
create function pg_temp.med_line(n integer) returns uuid language sql as $f$
  select id from commercial.bill_lines where work_item_id = pg_temp.wi(n) order by created_at desc, id desc limit 1
$f$;
create function pg_temp.badge14(n integer) returns text language sql as $f$
  select coalesce(string_agg(format('%s/%s/%s', bill->>'dispensingReversed', bill->>'refundDueKobo', bill->>'dueKobo'), ','),
    'no badge')
    from (select pg_temp.as_member(3)) s, commercial.work_item_bills('pharmacy', array[pg_temp.wi(n)])
$f$;
update commercial.payment_settings set pay_before_pharmacy = false where facility_id = 'b1620000-0000-4000-8000-000000000002';
select pg_temp.check_case('14 more amoxicillin is received', 'ok',
  pg_temp.pharm('rcv14', 3, format($s$select pharmacy.stock_receive(jsonb_build_object('lines', jsonb_build_array(
      jsonb_build_object('catalogueItemId', '%1$s', 'batchNumber', 'B14', 'expiresOn', (clock_timestamp() at time zone 'Africa/Lagos')::date + 300, 'quantity', 20))), 'kbillingstock00001401', repeat('a', 64))$s$, pg_temp.ids('amox'))));

-- Item 7. Four anonymous counter sales, each of the consultation item (fictional).
select pg_temp.pharm('x', 3, format($s$select 1$s$));
select pg_temp.ehr('cs' || n, 3, format($s$select commercial.bill_create('{"source":"pharmacy","patient":{"anonymous":true},"lines":[{"catalogueItemId":"%s","quantity":1}]}', '%s', repeat('%s', 64))$s$,
  pg_temp.ids('consult'), 'kbillingattach0000' || n, n)) from generate_series(1, 4) n;
select pg_temp.check_case('14 a cashier cannot put a sale on a Health ID', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 1, format($s$select commercial.bill_attach_patient('%s', 'HID-BLAK22', 'kbillingattach1001', repeat('1', 64))$s$,
    pg_temp.v('cs1')->'bill'->>'id')));
select pg_temp.check_case('14 the cashier''s refusal names no one: the sale is still anonymous', 'null/Counter sale',
  (select format('%s/%s', coalesce(b->>'patient', 'null'), b->>'displayName')
     from (select commercial.bill_json((pg_temp.v('cs1')->'bill'->>'id')::uuid) b) x));
select pg_temp.check_case('14 the desk does not name another facility''s patient', 'HB404 PATIENT_NOT_FOUND',
  pg_temp.ehr('x', 5, format($s$select commercial.bill_attach_patient('%s', 'HID-BLAD22', 'kbillingattach1002', repeat('2', 64))$s$,
    pg_temp.v('cs4')->'bill'->>'id')));
select pg_temp.check_case('14 nor, by a Health ID alone, a patient who is not this facility''s own', 'HB404 PATIENT_NOT_FOUND',
  pg_temp.ehr('x', 5, format($s$select commercial.bill_attach_patient('%s', 'HID-BLAG22', 'kbillingattach1003', repeat('3', 64))$s$,
    pg_temp.v('cs4')->'bill'->>'id')));
select pg_temp.check_case('14 the desk puts a sale on a patient registered at its own desk', 'ok',
  pg_temp.ehr('att2', 5, format($s$select commercial.bill_attach_patient('%s', 'HID-BLAK22', 'kbillingattach1004', repeat('4', 64))$s$,
    pg_temp.v('cs2')->'bill'->>'id')));
select pg_temp.check_case('14 the sale then shows the patient', 'Kemi Billten/AK22',
  (select format('%s/%s', pg_temp.v('att2')->>'displayName', pg_temp.v('att2')->'patient'->>'healthIdLast4')));
select pg_temp.check_case('14 the pharmacist finds the patient as the walk-in does', 'ok',
  pg_temp.ehr('att3', 3, format($s$select commercial.bill_attach_patient('%s', 'HID-BLAG22', 'kbillingattach1005', repeat('5', 64))$s$,
    pg_temp.v('cs3')->'bill'->>'id')));
select pg_temp.check_case('14 a doctor (no billing code) cannot', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 4, format($s$select commercial.bill_attach_patient('%s', 'HID-BLAK22', 'kbillingattach1006', repeat('6', 64))$s$,
    pg_temp.v('cs4')->'bill'->>'id')));

-- Item 8, p11: Rahman's N4,000 + N300 (the consultation 400000 paid in cash; amoxicillin 30000, the HMO 20000 and p11 10000).
select pg_temp.check_in(5, 11);
select pg_temp.accept14(16, 11);
select pg_temp.check_case('14 p11''s bill: the consultation and the medicine', '430000/0/0/0/430000/0/0/unpaid',
  pg_temp.money(pg_temp.bill_of(11)));
select pg_temp.check_case('14 an HMO cover needs the line it is for', 'HB400 VALIDATION_FAILED',
  pg_temp.ehr('x', 2, format($s$select commercial.payment_record('%s', '{"method":"hmo","amountKobo":20000,"hmoId":"%s","reference":"APP-1401"}', null, 'kbillingpay0000001401', repeat('1', 64))$s$,
    pg_temp.bill_of(11), pg_temp.v('s1')->'hmos'->0->>'id')));
select pg_temp.check_case('14 a cover is no more than what is left of its line', 'HB409 OVERPAYMENT',
  pg_temp.ehr('x', 2, format($s$select commercial.payment_record('%s', '{"method":"hmo","amountKobo":35000,"hmoId":"%s","reference":"APP-1402","billLineId":"%s"}', null, 'kbillingpay0000001402', repeat('2', 64))$s$,
    pg_temp.bill_of(11), pg_temp.v('s1')->'hmos'->0->>'id', pg_temp.med_line(16))));
select pg_temp.check_case('14 a line of another bill is not found', 'HB404 BILL_NOT_FOUND',
  pg_temp.ehr('x', 2, format($s$select commercial.payment_record('%s', '{"method":"hmo","amountKobo":20000,"hmoId":"%s","reference":"APP-1403","billLineId":"%s"}', null, 'kbillingpay0000001403', repeat('3', 64))$s$,
    pg_temp.bill_of(11), pg_temp.v('s1')->'hmos'->0->>'id', pg_temp.line_of(pg_temp.bill_of(1), 'check_in'))));
select pg_temp.check_case('14 a line id that is not a UUID is refused', 'HB400 VALIDATION_FAILED',
  pg_temp.ehr('x', 2, format($s$select commercial.payment_record('%s', '{"method":"hmo","amountKobo":20000,"hmoId":"%s","reference":"APP-1404","billLineId":"line-1"}', null, 'kbillingpay0000001404', repeat('4', 64))$s$,
    pg_temp.bill_of(11), pg_temp.v('s1')->'hmos'->0->>'id')));
select pg_temp.check_case('14 the HMO covers 20000 of the medicine', 'ok',
  pg_temp.ehr('cov11', 2, format($s$select commercial.payment_record('%s', '{"method":"hmo","amountKobo":20000,"hmoId":"%s","reference":"APP-1405","billLineId":"%s"}', null, 'kbillingpay0000001405', repeat('5', 64))$s$,
    pg_temp.bill_of(11), pg_temp.v('s1')->'hmos'->0->>'id', pg_temp.med_line(16))));
select pg_temp.check_case('14 the cover names its line, and the line shows its cover', 't/20000/0',
  (select format('%s/%s/%s', pg_temp.v('cov11')->'hmoCovers'->0->>'billLineId' = pg_temp.med_line(16)::text,
     line->>'hmoCoveredKobo', line->>'waivedKobo')
     from jsonb_array_elements(pg_temp.v('cov11')->'lines') line where line->>'id' = pg_temp.med_line(16)::text));
select pg_temp.check_case('14 p11 pays the consultation and the medicine''s 10000', 'ok',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":410000}', null, 'kbillingpay0000001406', repeat('6', 64))$s$, pg_temp.bill_of(11))));
select pg_temp.check_case('14 p11''s bill is paid', '430000/410000/20000/0/0/0/0/paid', pg_temp.money(pg_temp.bill_of(11)));
select pg_temp.check_case('14 p11''s medicine is given', 'dispensed', pg_temp.dispense14(16, 11));
select pg_temp.reverse14(16, 11);
select pg_temp.check_case('14 N4,000 + N300: only p11''s 10000 is refund due; the HMO''s 20000 is over the bill',
  '400000/410000/20000/0/0/10000/20000/paid', pg_temp.money(pg_temp.bill_of(11)));
select pg_temp.check_case('14 the bill read and the badge say 10000', '10000/20000/true/10000/0',
  (select format('%s/%s/%s', b->>'refundDueKobo', b->>'coverOverKobo', pg_temp.badge14(16))
     from (select commercial.bill_json(pg_temp.bill_of(11)) b) x));
select pg_temp.check_case('14 the bill''s log and audit row record 10000 and 20000', '10000/20000/10000/20000',
  (select format('%s/%s',
     (select string_agg(event.details->>'refundDueKobo' || '/' || (event.details->>'coverOverKobo'), ',')
        from commercial.bill_events event where event.bill_id = pg_temp.bill_of(11) and event.kind = 'dispensing-reversed'),
     (select string_agg(audit_row.details->>'refundDueKobo' || '/' || (audit_row.details->>'coverOverKobo'), ',')
        from audit.events audit_row where audit_row.resource_id = pg_temp.bill_of(11)::text
         and audit_row.action = 'commercial.bill.dispensing-reversed'))));
select pg_temp.check_case('14 the HMO''s covers answer', 'ok',
  pg_temp.ehr('recv14', 2, format($s$select commercial.hmo_receivables('%s', 1)$s$, pg_temp.v('s1')->'hmos'->0->>'id')));
select pg_temp.check_case('14 p11''s cover is marked over the bill (its line was reversed)', 'true',
  (select string_agg(item->>'overBill', ',') from jsonb_array_elements(pg_temp.v('recv14')->'items') item
    where item->>'billId' = pg_temp.bill_of(11)::text));
select pg_temp.check_case('14 p11''s totals agree', 'true', (select commercial.bill_totals_agree(pg_temp.bill_of(11))::text));

-- p12: the same with a waiver of 10000 on the medicine (p12 pays 420000).
select pg_temp.check_in(5, 12);
select pg_temp.accept14(17, 12);
select pg_temp.check_case('14 a waiver needs the line it is for', 'HB400 VALIDATION_FAILED',
  pg_temp.ehr('x', 2, format($s$select commercial.payment_record('%s', '{"method":"waiver","amountKobo":10000,"reason":"Hardship case"}', null, 'kbillingpay0000001407', repeat('7', 64))$s$, pg_temp.bill_of(12))));
select pg_temp.check_case('14 the officer waives 10000 of the medicine', 'ok',
  pg_temp.ehr('wv12', 2, format($s$select commercial.payment_record('%s', '{"method":"waiver","amountKobo":10000,"reason":"Hardship case","billLineId":"%s"}', null, 'kbillingpay0000001408', repeat('8', 64))$s$,
    pg_temp.bill_of(12), pg_temp.med_line(17))));
select pg_temp.check_case('14 the waiver names its line', 'true',
  (select string_agg(coalesce((payment->>'billLineId' = pg_temp.med_line(17)::text)::text, 'none'), ',')
     from jsonb_array_elements(pg_temp.v('wv12')->'payments') payment where payment->>'method' = 'waiver'));
select pg_temp.check_case('14 a line with a waiver on it cannot be cancelled', 'HB409 LINE_CANCEL_BELOW_PAID',
  pg_temp.ehr('x', 2, format($s$select commercial.bill_line_cancel('%s', '%s', 'Charged by mistake', null, 'kbillingcancel0001401', repeat('1', 64))$s$,
    pg_temp.bill_of(12), pg_temp.med_line(17))));
select pg_temp.check_case('14 p12 pays 420000', 'ok',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":420000}', null, 'kbillingpay0000001409', repeat('9', 64))$s$, pg_temp.bill_of(12))));
select pg_temp.check_case('14 p12''s medicine is given', 'dispensed', pg_temp.dispense14(17, 12));
select pg_temp.reverse14(17, 12);
select pg_temp.check_case('14 a waived medicine on a visit bill: p12''s 20000 is refund due; the 10000 waiver is over',
  '400000/420000/0/10000/0/20000/10000/paid', pg_temp.money(pg_temp.bill_of(12)));
select pg_temp.check_case('14 cancelling the waiver takes it off what is over', 'ok',
  pg_temp.ehr('x', 9, format($s$select commercial.payment_void('%s', '%s', 'Medicine not given', null, null, 'kbillingvoid000001401', repeat('1', 64))$s$,
    pg_temp.bill_of(12), (select id from commercial.payments where bill_id = pg_temp.bill_of(12) and method = 'waiver' order by received_at desc, id desc limit 1))));
select pg_temp.check_case('14 p12: the refund is unchanged', '400000/420000/0/0/0/20000/0/paid', pg_temp.money(pg_temp.bill_of(12)));

-- p13: part paid. The HMO covers 20000 of the medicine and p13 has paid 100000 when the medicine is reversed.
select pg_temp.check_in(5, 13);
select pg_temp.accept14(18, 13);
select pg_temp.check_case('14 the HMO covers 20000 of p13''s medicine', 'ok',
  pg_temp.ehr('x', 2, format($s$select commercial.payment_record('%s', '{"method":"hmo","amountKobo":20000,"hmoId":"%s","reference":"APP-1410","billLineId":"%s"}', null, 'kbillingpay0000001410', repeat('a', 64))$s$,
    pg_temp.bill_of(13), pg_temp.v('s1')->'hmos'->0->>'id', pg_temp.med_line(18))));
select pg_temp.check_case('14 p13 pays 100000', 'ok',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":100000}', null, 'kbillingpay0000001411', repeat('b', 64))$s$, pg_temp.bill_of(13))));
select pg_temp.check_case('14 p13''s medicine is given', 'dispensed', pg_temp.dispense14(18, 13));
select pg_temp.reverse14(18, 13);
select pg_temp.check_case('14 part paid: nothing is refunded while the consultation is unpaid; the cover is over the bill',
  '400000/100000/20000/0/300000/0/20000/part_paid', pg_temp.money(pg_temp.bill_of(13)));
select pg_temp.check_case('14 a cover over the bill never pays another line: 300000 is still due', 'HB409 OVERPAYMENT',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":300001}', null, 'kbillingpay0000001412', repeat('c', 64))$s$, pg_temp.bill_of(13))));
select pg_temp.check_case('14 nor takes another cover on the reversed line', 'HB404 BILL_NOT_FOUND',
  pg_temp.ehr('x', 2, format($s$select commercial.payment_record('%s', '{"method":"hmo","amountKobo":1000,"hmoId":"%s","reference":"APP-1413","billLineId":"%s"}', null, 'kbillingpay0000001413', repeat('d', 64))$s$,
    pg_temp.bill_of(13), pg_temp.v('s1')->'hmos'->0->>'id', pg_temp.med_line(18))));
select pg_temp.check_case('14 p13 pays the 300000', 'ok',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"cash","amountKobo":300000}', null, 'kbillingpay0000001414', repeat('e', 64))$s$, pg_temp.bill_of(13))));
select pg_temp.check_case('14 p13 is paid, with the cover still over the bill', '400000/400000/20000/0/0/0/20000/paid',
  pg_temp.money(pg_temp.bill_of(13)));
select pg_temp.check_case('14 another officer cancels the cover', 'ok',
  pg_temp.ehr('x', 9, format($s$select commercial.hmo_cover_cancel('%s', '%s', 'Medicine not given', null, 'kbillingcover00001401', repeat('1', 64))$s$,
    pg_temp.bill_of(13), (select id from commercial.hmo_covers where bill_id = pg_temp.bill_of(13) order by recorded_at desc, id desc limit 1))));
select pg_temp.check_case('14 p13: nothing over the bill now', '400000/400000/0/0/0/0/0/paid', pg_temp.money(pg_temp.bill_of(13)));
select pg_temp.check_case('14 every bill''s totals agree', '0', pg_temp.agree());

-- 15. A refund that also closes the sale (POST .../payments/:paymentId/void with closeBill): ehr-api's one statement,
-- word for word (commercial.spec.ts compares it with the code's). Both commands, or neither.
create function pg_temp.close_sale(label text, n integer, bill uuid, payment uuid, key text, asked text default 'yes')
returns text language sql as $f$
  select pg_temp.ehr(label, n, 'with sent as materialized (select '
    || format('%L::uuid as p1, %L::uuid as p2, %L::text as p3, %L::bigint as p4, null::uuid as p5, %L::text as p6, ',
         bill, payment, 'Medicine brought back', pg_temp.version(bill), key)
    || format('%L::text as p7, %L::text as p8, %L::text as p9) ', pg_temp.h(asked || key), 'close-bill:' || pg_temp.h(key),
         pg_temp.h(asked || key))
    || replace(replace(replace(replace(replace(replace(replace(replace(replace(
-- The statement of REFUND_AND_CLOSE_SQL:
$sql$select commercial.bill_void($1, $3, (refund.answer->>'version')::bigint, $8, $9) as answer
  from (select commercial.payment_void($1, $2, $3, $4, $5, $6, $7) as answer offset 0) refund$sql$,
-- The end of the statement.
      '$1', '(select p1 from sent)'), '$2', '(select p2 from sent)'), '$3', '(select p3 from sent)'),
      '$4', '(select p4 from sent)'), '$5', '(select p5 from sent)'), '$6', '(select p6 from sent)'),
      '$7', '(select p7 from sent)'), '$8', '(select p8 from sent)'), '$9', '(select p9 from sent)'))
$f$;
create function pg_temp.sale15(n text) returns uuid language sql stable as $f$ select (pg_temp.v('sale15' || n)->'bill'->>'id')::uuid $f$;
create function pg_temp.paid15(n text, wanted text) returns uuid language sql stable as $f$
  select id from commercial.payments where bill_id = pg_temp.sale15(n) and method = wanted order by received_at desc, id desc limit 1
$f$;
-- paid, still asked for (a void bill keeps its amount and is asked for no more), void?, live payments, commands kept,
-- rows in the bill's history
create function pg_temp.state15(n text) returns text language sql as $f$
  select format('%s/%s/%s/%s/%s/%s', bill.paid_kobo,
    case when bill.status = 'void' then 0 else bill.due_kobo end, bill.voided_at is not null,
    (select count(*) from commercial.payments payment where payment.bill_id = bill.id and payment.voided_at is null),
    (select count(*) from commercial.commands command where command.resource_id = bill.id),
    (select string_agg(event.kind, ',' order by event.created_at, event.id) from commercial.bill_events event
      where event.bill_id = bill.id and event.kind in ('payment-void', 'void')))
    from commercial.bills bill where bill.id = pg_temp.sale15(n)
$f$;
select pg_temp.check_case('15 two sales at the counter', 'ok/ok',
  pg_temp.ehr('sale15a', 1, format($s$select commercial.bill_create('{"source":"lab","patient":{"anonymous":true,"name":"Counter A"},"lines":[{"catalogueItemId":"%s","quantity":1}]}', %L, %L)$s$, pg_temp.ids('fbc'), pg_temp.k('sale15a'), pg_temp.h('sale15a')))
  || '/' ||
  pg_temp.ehr('sale15b', 1, format($s$select commercial.bill_create('{"source":"lab","patient":{"anonymous":true,"name":"Counter B"},"lines":[{"catalogueItemId":"%s","quantity":1}]}', %L, %L)$s$, pg_temp.ids('fbc'), pg_temp.k('sale15b'), pg_temp.h('sale15b'))));
select pg_temp.check_case('15 the cashier opens a day', 'ok',
  pg_temp.ehr('x', 1, format($s$select commercial.day_open(null, 0, %L, %L)$s$, pg_temp.k('day15'), pg_temp.h('day15'))));
select pg_temp.check_case('15 A pays all in cash; B half in cash, half by card', 'ok/ok/ok',
  (select string_agg(pg_temp.ehr('x', 1, format($s$select commercial.payment_record('%s', %L, null, %L, %L)$s$,
     pg_temp.sale15(sale), jsonb_strip_nulls(jsonb_build_object('method', method, 'reference',
       case method when 'pos' then '150000000015' end, 'amountKobo',
       (select total_kobo / case sale when 'a' then 1 else 2 end from commercial.bills where id = pg_temp.sale15(sale)))),
     pg_temp.k('pay15' || sale || method), pg_temp.h('pay15' || sale || method))), '/' order by sale, method)
     from (values ('a', 'cash'), ('b', 'cash'), ('b', 'pos')) payment(sale, method)));
create temporary table before15 on commit drop as select pg_temp.state15('a') a, pg_temp.state15('b') b,
  (select count(*) from audit.events where action in ('commercial.payment.void', 'commercial.bill.void')) audits;
select pg_temp.check_case('15 a cashier cannot', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.close_sale('x', 1, pg_temp.sale15('a'), pg_temp.paid15('a', 'cash'), pg_temp.k('close15a')));
select pg_temp.check_case('15 other money on the sale: refused, and the refund isn''t made either', 'HB409 BILL_HAS_PAYMENTS',
  pg_temp.close_sale('x', 9, pg_temp.sale15('b'), pg_temp.paid15('b', 'cash'), pg_temp.k('close15b')));
select pg_temp.check_case('15 both refusals changed nothing', 'true/true/true',
  (select format('%s/%s/%s', (a = pg_temp.state15('a'))::text, (b = pg_temp.state15('b'))::text,
     (audits = (select count(*) from audit.events where action in ('commercial.payment.void', 'commercial.bill.void')))::text)
     from before15));
select pg_temp.check_case('15 another officer gives the money back and the sale is closed with it', 'ok',
  pg_temp.close_sale('closed15', 9, pg_temp.sale15('a'), pg_temp.paid15('a', 'cash'), pg_temp.k('close15a')));
select pg_temp.check_case('15 nothing paid, nothing owed, void; each step once in its history', '0/0/t/0/payment-void,void',
  (select format('%s/%s/%s/%s/%s', split_part(state, '/', 1), split_part(state, '/', 2), split_part(state, '/', 3),
     split_part(state, '/', 4), split_part(state, '/', 6)) from pg_temp.state15('a') state));
select pg_temp.check_case('15 the answer is the closed sale', 'void/0/' || pg_temp.sale15('a')::text,
  (select format('%s/%s/%s', v->>'status', v->>'paidKobo', v->>'id') from pg_temp.v('closed15') v));
select pg_temp.check_case('15 both are in the audit trail, by the officer', 'commercial.bill.void,commercial.payment.void',
  (select string_agg(action, ',' order by action) from audit.events
    where action in ('commercial.payment.void', 'commercial.bill.void') and actor_membership_id = pg_temp.member(9)
      and (resource_id = pg_temp.sale15('a')::text or details->>'billId' = pg_temp.sale15('a')::text)));
select pg_temp.check_case('15 sent again', 'ok',
  pg_temp.close_sale('again15', 9, pg_temp.sale15('a'), pg_temp.paid15('a', 'cash'), pg_temp.k('close15a')));
select pg_temp.check_case('15 the same answer, marked as such, and nothing twice', 'true/true/payment-void,void',
  (pg_temp.v('again15')->>'replayed') || '/' || (pg_temp.v('again15') - 'replayed' = pg_temp.v('closed15'))::text || '/'
  || split_part(pg_temp.state15('a'), '/', 6));
select pg_temp.check_case('15 the same key, asked otherwise', 'HB409 IDEMPOTENCY_KEY_REUSED',
  pg_temp.close_sale('x', 9, pg_temp.sale15('a'), pg_temp.paid15('a', 'cash'), pg_temp.k('close15a'), 'no'));
select pg_temp.check_case('15 a closed sale''s refund: already made', 'HB409 PAYMENT_ALREADY_VOIDED',
  pg_temp.close_sale('x', 9, pg_temp.sale15('a'), pg_temp.paid15('a', 'cash'), pg_temp.k('close15a2')));
select pg_temp.check_case('15 B: the card money back first, then the cash with the sale', 'ok/ok',
  pg_temp.ehr('x', 9, format($s$select commercial.payment_void('%s', '%s', 'Medicine brought back', null, null, %L, %L)$s$,
    pg_temp.sale15('b'), pg_temp.paid15('b', 'pos'), pg_temp.k('back15b'), pg_temp.h('back15b')))
  || '/' || pg_temp.close_sale('x', 9, pg_temp.sale15('b'), pg_temp.paid15('b', 'cash'), pg_temp.k('close15b')));
select pg_temp.check_case('15 B is closed', '0/0/t/0',
  (select array_to_string((string_to_array(state, '/'))[1:4], '/') from pg_temp.state15('b') state));
select pg_temp.check_case('15 every bill''s totals agree', '0', pg_temp.agree());

do $$
declare
  mismatch text;
begin
  select string_agg(format('%s: expected %s, got %s', name, expected, actual), E'\n' order by seq) into mismatch
    from pg_temp.b_outcomes where actual is distinct from expected;
  if mismatch is not null then
    raise exception E'0157-0162 patient billing:\n%', mismatch;
  end if;
  raise notice '0157-0162 patient billing: % cases passed', (select count(*) from pg_temp.b_outcomes);
end $$;

rollback;
