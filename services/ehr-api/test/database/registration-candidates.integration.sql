\set ON_ERROR_STOP on
-- 0182: the comparison both registration routes use to list patients for an
-- approver. Rollback-only. Fictional people only; ids start e1770. What two
-- approvals at the same moment do is identity-api's
-- scripts/verify-registration-second-approval-runtime.mjs.
--   1. names and dates that compare, and that do not;
--   2. what Identity's runtime role reads: best first, active patients only,
--      every date that compares, what compares, nothing without the
--      registration permission or of a sealed facility, and the comparison
--      itself is the commands' own;
--   3. the desk command sends a comparable patient, open registration or
--      unknown record in review for review, and still creates a new person at
--      once;
--   4. both routes with 120 patients registered earlier who share the last
--      name and the date of birth;
--   5. an approver's search again for a registration without a NIN: who is
--      listed since (names and date of birth, phone, stated Health ID), "a
--      new patient" refused until they are, the version (the outbox's too), who
--      may search and for which purpose, the event, that linking and rejecting
--      do not search, and that a stated Health ID is listed past 20 better
--      matches.
begin;

create temporary table outcomes (seq integer generated always as identity, name text, expected text, actual text) on commit drop;
grant insert on pg_temp.outcomes to public;
create function pg_temp.check_case(name text, expected text, actual text) returns void language sql as $f$
  insert into pg_temp.outcomes (name, expected, actual) values (name, expected, coalesce(actual, '(null)'))
$f$;

-- 1. The comparison.
select pg_temp.check_case('1 ' || label, expected,
    identity.registration_match_score(one_first, one_last, one_dob, other_first, other_last, other_dob)::text)
  from (values
    ('the same', '95', 'Ngozi', 'Okafor', date '1988-03-14', 'Ngozi', 'Okafor', date '1988-03-14'),
    ('capitals and spaces', '95', ' NGOZI', 'okafor ', '1988-03-14', 'Ngozi', 'Okafor', '1988-03-14'),
    ('marks', '95', 'Adébáyọ̀', 'Ògúnléyẹ', '1988-03-14', 'Adebayo', 'Ogunleye', '1988-03-14'),
    ('letters without a decomposition', '95', 'Ɗanladi', 'Ƙasim', '1988-03-14', 'Danladi', 'Kasim', '1988-03-14'),
    ('hyphen or space', '95', 'Musa', 'Abdul-Rahman', '1988-03-14', 'Musa', 'Abdulrahman', '1988-03-14'),
    ('apostrophe', '95', 'Musa', 'N''Diaye', '1988-03-14', 'Musa', 'NDiaye', '1988-03-14'),
    ('a second first name', '95', 'Ngozi Grace', 'Okafor', '1988-03-14', 'Ngozi', 'Okafor', '1988-03-14'),
    ('one letter', '90', 'Ngozi', 'Okafro', '1988-03-14', 'Ngozi', 'Okafor', '1988-03-14'),
    ('another spelling', '90', 'Mohammed', 'Bello', '1988-03-14', 'Muhammadu', 'Bello', '1988-03-14'),
    ('exchanged names', '90', 'Okafor', 'Ngozi', '1988-03-14', 'Ngozi', 'Okafor', '1988-03-14'),
    ('another first name', '75', 'Emeka', 'Okafor', '1988-03-14', 'Ngozi', 'Okafor', '1988-03-14'),
    ('another last name', '(null)', 'Ngozi', 'Danjuma', '1988-03-14', 'Ngozi', 'Okafor', '1988-03-14'),
    ('the next day', '79', 'Ngozi', 'Okafor', '1988-03-15', 'Ngozi', 'Okafor', '1988-03-14'),
    ('the next year', '79', 'Ngozi', 'Okafor', '1989-03-14', 'Ngozi', 'Okafor', '1988-03-14'),
    ('day and month exchanged', '79', 'Ngozi', 'Okafor', '1988-04-03', 'Ngozi', 'Okafor', '1988-03-04'),
    ('across a year end', '79', 'Ngozi', 'Okafor', '1989-01-01', 'Ngozi', 'Okafor', '1988-12-31'),
    ('a year of birth', '76', 'Ngozi', 'Okafor', '1988-01-01', 'Ngozi', 'Okafor', '1988-09-20'),
    ('dates 7', '(null)', 'Ngozi', 'Okafro', '1988-01-01', 'Ngozi', 'Okafor', '1988-09-20'),
    ('names 9', '(null)', 'Ngozi', 'Danjuma', '1988-01-01', 'Ngozi', 'Okafor', '1988-01-01'),
    ('dates 8', '(null)', 'Emeka', 'Okafor', '1988-03-15', 'Ngozi', 'Okafor', '1988-03-14'),
    ('names 10', '(null)', 'Ada', 'Obi', '1988-03-14', 'Ade', 'Obe', '1988-03-14'),
    ('another person', '(null)', 'Emeka', 'Danjuma', '1988-03-14', 'Ngozi', 'Okafor', '1988-03-14'),
    ('another date', '(null)', 'Ngozi', 'Okafor', '1988-05-29', 'Ngozi', 'Okafor', '1988-03-14'),
    ('29 February', '79', 'Ngozi', 'Okafor', '1988-02-29', 'Ngozi', 'Okafor', '1988-02-28'),
    ('both spelt another way 1', '85', 'Mohammed', 'Isa', '1988-03-14', 'Muhammad', 'Issa', '1988-03-14'),
    ('both spelt another way 2', '85', 'Aisha', 'Muhammad', '1988-03-14', 'Aishatu', 'Mohammed', '1988-03-14'),
    ('both spelt another way 3', '85', 'Usman', 'Ibrahim', '1988-03-14', 'Uthman', 'Ibraheem', '1988-03-14'),
    ('both spelt another way 4', '90', 'Ahmad', 'Bello', '1988-03-14', 'Amadu', 'Belo', '1988-03-14'),
    ('both spelt another way 5', '85', 'Rukayat', 'Ali', '1988-03-14', 'Ruqayyah', 'Aliyu', '1988-03-14'),
    ('both spelt another way 6', '85', 'Stephen', 'Eze', '1988-03-14', 'Steven', 'Ezeh', '1988-03-14'),
    ('a letter more in a short name', '90', 'Musa', 'Ani', '1988-03-14', 'Musa', 'Anni', '1988-03-14'),
    ('neighbours exchanged in a short name', '90', 'Musa', 'Ddee', '1988-03-14', 'Musa', 'Dede', '1988-03-14'),
    ('a short form 1', '85', 'Emeka', 'Okafor', '1988-03-14', 'Chukwuemeka', 'Okafo', '1988-03-14'),
    ('a short form 2', '85', 'Seun', 'Adeyemi', '1988-03-14', 'Oluwaseun', 'Adeyemo', '1988-03-14'),
    ('an ending, the next day', '78', 'Amina', 'Bello', '1988-03-14', 'Aminatu', 'Bello', '1988-03-15'),
    ('a short last name on 1 January', '90', 'Ngozi', 'Eze', '1988-01-01', 'Ngozi', 'Ezeh', '1988-01-01'),
    ('a third name on 1 January', '80', 'Musa', 'Ibrahim', '1988-01-01', 'Musa Ibrahim', 'Kano', '1988-01-01'),
    ('partly alike', '(null)', 'Olamide', 'Okonkwo', '1988-03-14', 'Lamidi', 'Nwankwo', '1988-03-14'),
    ('one name', '95', 'Musa', '.', '1980-01-01', 'Musa', '-', '1980-01-01'),
    ('one name, exchanged', '90', '.', 'Musa', '1980-01-01', 'Musa', '.', '1980-01-01'),
    ('the same last name, whatever it says 1', '75', 'Musa', '.', '1988-03-14', 'Grace', '.', '1988-03-14'),
    ('the same last name, whatever it says 2', '75', 'Musa', 'Nil', '1988-03-14', 'Sani', ' NIL ', '1988-03-14'),
    ('the same last name, whatever it says 3', '75', 'Baby', 'Boy', '1988-03-14', 'Baby', 'Boy', '1988-03-14'),
    ('the same last name, whatever it says 4', '75', 'Baby', 'Girl', '1988-03-14', 'Girl', 'Baby', '1988-03-14'),
    ('the same last name, whatever it says 5', '(null)', 'Musa', 'Nil', '1988-03-14', 'Sani', 'Nil', '1988-03-15'),
    ('a title', '95', 'Hajiya Aisha', 'Musa', '1960-05-05', 'Aisha', 'Musa', '1960-05-05'),
    ('a title shared', '(null)', 'Hajiya Aisha', 'Musa', '1960-05-05', 'Hajiya Binta', 'Garba', '1960-05-05'),
    ('a title shared, a year of birth', '(null)', 'Alhaji Musa', 'Ibrahim', '1950-01-01', 'Alhaji Sani', 'Ibrahim', '1950-08-14'),
    ('an opening shared', '(null)', 'Abdul Rahman', 'Musa', '1988-03-14', 'Abdul Malik', 'Garba', '1988-03-14'),
    ('a newborn', '95', 'Baby Girl', 'Okafor', '2024-05-05', 'Baby', 'Okafor', '2024-05-05'),
    ('two newborns', '(null)', 'Baby', 'Okafor', '2024-05-05', 'Baby', 'Bello', '2024-05-05'),
    ('two newborns, the next day', '(null)', 'Baby Girl', 'Bello', '2024-05-05', 'Baby Boy', 'Bello', '2024-05-06'),
    ('the last name before near dates', '75', 'Emeka', 'Okafor', '1988-01-01', 'Ngozi', 'Okafor', '1988-01-01'),
    ('an everyday form on 1 January 1', '95', 'Aisha', 'Mohd', '1988-01-01', 'Aisha', 'Mohammed', '1988-01-01'),
    ('an everyday form on 1 January 2', '90', 'Aisha', 'Moh''d', '1988-01-01', 'Aisha', 'Muhammad', '1988-01-01'),
    ('an everyday form on 1 January 3', '90', 'Ibrahim', 'Ahmadu', '1988-01-01', 'Ibrahim', 'Ahmed', '1988-01-01'),
    ('an everyday form on 1 January 4', '95', 'Aisha', 'Umoru', '1988-01-01', 'Aisha', 'Umar', '1988-01-01'),
    ('an everyday form 5', '90', 'Kabir', 'Mohammed', '1988-03-14', 'Kabiru', 'Md', '1988-03-14'),
    ('an everyday form 6', '85', 'Mustapha', 'Ahmed', '1988-03-14', 'Mustafa', 'Amadu', '1988-03-14'),
    ('a third name', '80', 'Musa', 'Ibrahim', '1988-03-14', 'Musa Ibrahim', 'Kano', '1988-03-14'),
    ('a third name, the next day', '76', 'Musa', 'Ibrahim', '1988-03-14', 'Musa Ibrahim', 'Kano', '1988-03-15'),
    ('a third name, a year of birth', '76', 'Musa', 'Ibrahim', '1988-01-01', 'Musa Ibrahim', 'Kano', '1988-09-20'),
    ('both names in one box, the next day', '76', 'Musa Ibrahim', '.', '1988-03-14', 'Musa', 'Ibrahim', '1988-03-15'),
    ('a short title shared', '(null)', 'Alh Musa', 'Ibrahim', '1950-03-04', 'Alh Sani', 'Garba', '1950-03-04'),
    ('a short title shared, the last name too', '75', 'Alh Musa', 'Ibrahim', '1950-01-01', 'Alh Sani', 'Ibrahim', '1950-01-01'),
    ('a short title shared, a year of birth', '(null)', 'Alh Musa', 'Ibrahim', '1950-01-01', 'Alh Sani', 'Ibrahim', '1950-08-14'),
    ('a title written two ways', '76', 'Alh Musa', 'Ibrahim', '1950-01-01', 'Alhaji Musa', 'Ibrahim', '1950-08-14'),
    ('a given name that is a title elsewhere', '95', 'Prince Emmanuel', 'Okafor', '1988-03-14', 'Prince', 'Okafor', '1988-03-14'),
    ('capitals in another alphabet', '95', 'ИВАН', 'ИВАНОВ', '1985-06-18', 'Иван', 'Иванов', '1985-06-18'),
    ('Arabic vowel marks', '95', 'مُحَمَّد', 'عَلِيّ', '1985-06-18', 'محمد', 'علي', '1985-06-18'),
    ('a turned e', '79', 'ǝlǝm', 'Bukar', '1988-03-14', 'Elem', 'Bukar', '1988-03-15'),
    ('Ahmad is not short for Muhammad', '(null)', 'Muhammad', 'Bello', '1988-03-14', 'Ahmad', 'Bello', '1988-03-15'),
    ('a shared abdul is not counted 1', '(null)', 'Abdulkadir', 'Musa', '1988-03-14', 'Abdulkarim', 'Musa', '1988-03-15'),
    ('a shared abdul is not counted 2', '78', 'Abdulkadir', 'Musa', '1988-03-14', 'Abdulqadri', 'Musa', '1988-03-15'),
    ('names 12', '(null)', 'Musa', 'Nil', '1988-03-14', 'Sani', 'N/A', '1988-03-14'),
    ('names 13', '(null)', '.', '.', '1988-03-14', '.', '-', '1988-03-14'),
    ('initials', '75', 'A.', 'Musa', '1988-03-14', 'N.', 'Musa', '1988-03-14'),
    ('names 14', '(null)', 'Baby', 'Mohammed', '2024-05-05', 'Aisha', 'Muhammad', '2024-05-05'),
    ('names 15', '(null)', 'Aishatu', '.', '1988-03-14', 'Aisha', 'Bello', '1988-03-14'),
    ('no first name, partly alike', '(null)', '.', 'Okafor', '1988-03-14', 'Ngozi', 'Okafors', '1988-03-14'),
    ('a slip in an everyday form 1', '90', 'Aisha', 'Mohd', '1988-01-01', 'Aisha', 'Modh', '1988-01-01'),
    ('a slip in an everyday form 2', '78', 'Musa', 'Umoru', '1988-03-14', 'Musa', 'Omoru', '1988-03-15'),
    ('a slip in an everyday form 3', '78', 'Ahmadu', 'Bello', '1988-03-14', 'Ahmedu', 'Bello', '1988-03-15'),
    ('a slip in an everyday form 4', '78', 'Muhd', 'Bello', '1988-03-14', 'Mhd', 'Bello', '1988-03-15'),
    ('Ahmadu and Hamadou', '78', 'Amadu', 'Bello', '1988-03-14', 'Hamadou', 'Bello', '1988-03-15'),
    ('Ahmadu and Ahamadu', '78', 'Ahmadu', 'Bello', '1988-03-14', 'Ahamadu', 'Bello', '1988-03-15'),
    ('Abdullahi and Abdulai', '78', 'Musa', 'Abdullahi', '1988-03-14', 'Musa', 'Abdulai', '1988-03-15'),
    ('Abdullahi and Abdoulaye', '78', 'Abdullahi', 'Bello', '1988-03-14', 'Abdoulaye', 'Bello', '1988-03-15'),
    ('Abdulrazaq and Abdulrasaki', '78', 'Abdulrazaq', 'Bello', '1988-03-14', 'Abdulrasaki', 'Bello', '1988-03-15'),
    ('Abdulhamid and Abdulamidu', '78', 'Abdulhamid', 'Bello', '1988-03-14', 'Abdulamidu', 'Bello', '1988-03-15'),
    ('Abdulhamid and Abdulmajid', '(null)', 'Abdulhamid', 'Bello', '1988-03-14', 'Abdulmajid', 'Bello', '1988-03-15'),
    ('initials, the next day', '79', 'N. A.', 'Okafor', '1988-03-14', 'N.A.', 'Okafor', '1988-03-15')
  ) pair(label, expected, one_first, one_last, one_dob, other_first, other_last, other_dob);
-- The order of the two people does not matter.
select pg_temp.check_case('1 a name is at most 100 letters', '100',
  length(identity.registration_name(repeat(U&'\FDFA', 98)))::text);
select pg_temp.check_case('1 both ways', '0', (select count(*)::text from (values
    ('Ngozi', 'Okafro', date '1988-03-15'), ('Okafor', 'Ngozi', '1988-03-14'), ('Ngozi', 'Okafor', '1988-01-01'),
    ('Emeka', 'Okafor', '1988-03-14'), ('Ngozika', 'Okoroafor', '1988-03-14'), ('Mrs Ngozi', 'Okafo', '1988-03-14'),
    ('Baby', 'Okafor', '1988-03-14'), ('Ngozi Okafor', 'Eze', '1988-03-14'), ('Ngozi', '.', '1988-03-14'),
    ('Ngozi Okafor', 'Eze', '1988-03-15'), ('.', 'Okafo', '1988-03-14'), ('Ngozika', '.', '1988-03-14')) other(first_name, last_name, dob)
  where identity.registration_match_score('Ngozi', 'Okafor', '1988-03-14', first_name, last_name, dob)
    is distinct from identity.registration_match_score(first_name, last_name, dob, 'Ngozi', 'Okafor', '1988-03-14')));

-- 2, 3 and 5. One facility, a desk member, a member without the permission, two approvers, one at another facility, and
-- eight patients, two of them unknown records.
set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  ('e1770000-0000-4000-8000-000000000001', 'Comparison Test Group', 'comparison-test-group');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('e1770000-0000-4000-8000-000000000002', 'e1770000-0000-4000-8000-000000000001', 'Comparison Clinic',
   'COMPARE-A', 'Africa/Lagos', true, 'verified'),
  ('e1770000-0000-4000-8000-000000000003', 'e1770000-0000-4000-8000-000000000001', 'Comparison Annex',
   'COMPARE-B', 'Africa/Lagos', true, 'verified');
create temporary table members (n integer primary key, role_code text, name text,
  facility uuid not null default 'e1770000-0000-4000-8000-000000000002') on commit drop;
grant select on pg_temp.members to hid_identity_api_runtime;
insert into members values (1, 'receptionist', 'Ada Desk'), (2, 'lab', 'Dayo Lab'), (3, 'admin', 'Chidi Approver'),
  (4, 'admin', 'Hauwa Approver');
insert into members values (5, 'admin', 'Femi Annex', 'e1770000-0000-4000-8000-000000000003');
insert into auth.accounts (id, subject, email, display_name, status)
select ('e1770100-0000-4000-8000-00000000000' || n)::uuid, 'synthetic:compare-member-' || n,
  'compare-member-' || n || '@example.invalid', name, 'active' from members;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select ('e1770200-0000-4000-8000-00000000000' || n)::uuid, ('e1770100-0000-4000-8000-00000000000' || n)::uuid,
  name, 'compare-member-' || n || '@example.invalid', 'verified', role_code from members;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select ('e1770300-0000-4000-8000-00000000000' || n)::uuid, ('e1770200-0000-4000-8000-00000000000' || n)::uuid,
  ('e1770100-0000-4000-8000-00000000000' || n)::uuid, 'e1770000-0000-4000-8000-000000000001',
  facility, role_code, role_code, true, true
from members;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), ('e1770100-0000-4000-8000-00000000000' || n)::uuid, role_code, 'facility',
  ('e1770300-0000-4000-8000-00000000000' || n)::uuid, facility,
  'Synthetic registration comparison suite role'
from members;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system) values
  ('e1770400-0000-4000-8000-000000000001', 'HID-CMP2A3', 'Ngozi', 'Okafor', 'Ngozi Okafor', '1931-03-14', 'female', 'active', 'fixture'),
  ('e1770400-0000-4000-8000-000000000002', 'HID-CMP4A5', 'Ngozi', 'Okafro', 'Ngozi Okafro', '1931-03-15', 'female', 'active', 'fixture'),
  ('e1770400-0000-4000-8000-000000000003', 'HID-CMP6A7', 'Ngozi', 'Okafor', 'Ngozi Okafor', '1931-03-14', 'female', 'inactive', 'fixture'),
  ('e1770400-0000-4000-8000-000000000004', 'HID-CMP8A9', 'Emeka', 'Danjuma', 'Emeka Danjuma', '1931-03-14', 'male', 'active', 'fixture'),
  ('e1770400-0000-4000-8000-000000000005', 'HID-CMR2A3', 'Zorina', 'Tamuno', 'Zorina Tamuno', '1941-03-04', 'female', 'active', 'fixture'),
  ('e1770400-0000-4000-8000-000000000006', 'HID-CMR4A5', 'Boma', 'Wokoma', 'Boma Wokoma', '1951-01-01', 'female', 'active', 'fixture'),
  ('e1770400-0000-4000-8000-000000000007', 'HID-CMR6A7', 'Unknown', 'Woman', 'Unknown Woman', '1961-07-01', 'female', 'active', 'fixture'),
  ('e1770400-0000-4000-8000-000000000008', 'HID-CMR8A9', 'Unknown', 'Woman', 'Unknown Woman', '1962-07-01', 'female', 'active', 'fixture');
insert into identity.unknown_patients (patient_id, facility_id, label_number, unknown_reason, status, created_by_account_id,
  created_by_membership_id, idempotency_key, request_sha256) values
  ('e1770400-0000-4000-8000-000000000007', 'e1770000-0000-4000-8000-000000000002', 1, 'unconscious', 'open',
   'e1770100-0000-4000-8000-000000000001', 'e1770300-0000-4000-8000-000000000001', 'compare-suite-unknown-1', repeat('a', 64)),
  ('e1770400-0000-4000-8000-000000000008', 'e1770000-0000-4000-8000-000000000002', 2, 'unconscious', 'open',
   'e1770100-0000-4000-8000-000000000001', 'e1770300-0000-4000-8000-000000000001', 'compare-suite-unknown-2', repeat('b', 64));
update identity.unknown_patients set status = 'sent_for_review', proposed_first_name = 'Kelechi', proposed_last_name = 'Umeh',
    proposed_dob = current_date - 800, proposed_gender = 'female', candidate_count = 0, candidates = '[]', open_registration_count = 1,
    identified_by_account_id = created_by_account_id, identified_by_membership_id = created_by_membership_id,
    identified_at = clock_timestamp(), identify_idempotency_key = 'compare-suite-identify-2', identify_request_sha256 = repeat('c', 64)
  where patient_id = 'e1770400-0000-4000-8000-000000000008';
set local session_replication_role = origin;

create function pg_temp.as_member(n integer) returns void language sql as $f$
  select set_config('app.actor_subject', 'synthetic:compare-member-' || n, true),
    set_config('app.membership_id', 'e1770300-0000-4000-8000-00000000000' || n, true),
    set_config('app.facility_id', (select facility::text from pg_temp.members where members.n = as_member.n), true),
    set_config('app.correlation_id', 'compare-suite-' || n || '-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', 'healthcare-operations', true);
$f$;
create function pg_temp.listed(n integer, first_name text, last_name text, dob date) returns text language plpgsql as $f$
begin
  perform pg_temp.as_member(n);
  return (select string_agg(format('%s %s %s', right(patient_id::text, 1), score, array_to_string(reasons, '+')), ', '
            order by score desc, patient_id) from identity.registration_candidates(first_name, last_name, dob));
end
$f$;
-- One registration of a child (no phone), as status/candidates/created.
create function pg_temp.register(first_name text, last_name text, dob date, serial integer) returns text
language plpgsql as $f$
declare
  answer record;
begin
  perform pg_temp.as_member(1);
  select * into answer from identity.register_patient_without_nin(
    ('e1770500-0000-4000-8000-' || lpad(serial::text, 12, '0'))::uuid, first_name, last_name, dob, 'female',
    'child', null, null, null, null, null, 'compare-suite-key-000' || serial, left(repeat(serial::text, 64), 64),
    case when serial < 10 then 'HID-CMQ' || serial else 'HID-CMU' || serial - 10 end || 'B3');
  return format('%s/%s/%s', answer.case_status, answer.candidate_count, answer.subject_patient_id is not null);
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;

set local role hid_identity_api_runtime;
-- 2. The list, as Identity reads it.
select pg_temp.check_case('2 best first, active only',
  '1 95 date_of_birth+first_name+last_name, 2 78 first_name+last_name',
  pg_temp.listed(1, 'Ngozi', 'Okafor', '1931-03-14'));
-- Every date the comparison takes is read, and what compares is named.
select pg_temp.check_case('2 ' || label, expected, pg_temp.listed(1, first_name, last_name, dob))
  from (values
    ('asked for a year of birth', '5 76 first_name+last_name', 'Zorina', 'Tamuno', date '1941-01-01'),
    ('recorded with a year of birth', '6 76 first_name+last_name', 'Boma', 'Wokoma', '1951-08-20'),
    ('the year before', '5 79 first_name+last_name', 'Zorina', 'Tamuno', '1940-03-04'),
    ('the year after', '5 79 first_name+last_name', 'Zorina', 'Tamuno', '1942-03-04'),
    ('the day before', '5 79 first_name+last_name', 'Zorina', 'Tamuno', '1941-03-03'),
    ('the day after', '5 79 first_name+last_name', 'Zorina', 'Tamuno', '1941-03-05'),
    ('day and month exchanged', '5 79 first_name+last_name', 'Zorina', 'Tamuno', '1941-04-03'),
    ('the first name', '(null)', 'Zorina', 'Bello', '1941-03-04'),
    ('the last name', '5 75 date_of_birth+last_name', 'Halima', 'Tamuno', '1941-03-04'),
    ('both partly', '(null)', 'Doriana', 'Tammy', '1941-03-04')
  ) asked(label, expected, first_name, last_name, dob);
select pg_temp.check_case('2 nobody for a new person', '(null)', pg_temp.listed(1, 'Bisi', 'Lawal', '1931-07-21'));
select pg_temp.check_case('2 nobody without the permission', '(null)', pg_temp.listed(2, 'Ngozi', 'Okafor', '1931-03-14'));
-- An approver's permission is enough, and a sealed facility and the others never see each other's patients.
select pg_temp.check_case('2 for an approver', '2 79 first_name+last_name', pg_temp.listed(3, 'Ngozi', 'Okafro', '1931-03-16'));
reset role;
set local session_replication_role = replica;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system) values
  ('e1770400-0000-4000-8000-000000000009', 'HID-CMT2A3', 'Zuwaira', 'Sealed', 'Zuwaira Sealed', '1933-02-03', 'female', 'active', 'fixture'),
  ('e1770400-0000-4000-8000-00000000000a', 'HID-CMT4A5', 'Zuwaira', 'Sealed', 'Zuwaira Sealed', '1933-02-03', 'female', 'active', 'fixture');
insert into identity.sealed_demo_members (member_kind, member_id) values
  ('facility', 'e1770000-0000-4000-8000-000000000003'), ('patient', 'e1770400-0000-4000-8000-000000000009');
set local session_replication_role = origin;
set local role hid_identity_api_runtime;
select pg_temp.check_case('2 ' || label, expected, pg_temp.listed(member, 'Zuwaira', 'Sealed', '1933-02-03'))
  from (values ('a sealed patient is not listed here', 3, 'a 95 date_of_birth+first_name+last_name'),
    ('and only they are at the sealed facility', 5, '9 95 date_of_birth+first_name+last_name')) seal(label, member, expected);
reset role;
set local session_replication_role = replica;
delete from identity.sealed_demo_members where member_id in ('e1770000-0000-4000-8000-000000000003', 'e1770400-0000-4000-8000-000000000009');
set local session_replication_role = origin;
set local role hid_identity_api_runtime;

-- 3. The desk command.
select pg_temp.check_case('3 a new child is created at once', 'approved_new_identity/0/t',
  pg_temp.register('Bisi', 'Lawal', current_date - 900, 2));
select pg_temp.check_case('3 a comparable patient goes to review', 'review_required/1/f',
  pg_temp.register('Bisi', 'Lawall', current_date - 899, 3));
select pg_temp.check_case('3 a comparable open registration goes to review', 'review_required/1/f',
  pg_temp.register('Bisi', 'Lawall', current_date - 900, 4));
select pg_temp.check_case('3 an unknown record in review that compares', 'review_required/0/f',
  pg_temp.register('Kelechi', 'Umeh', current_date - 799, 5));
-- The same date of birth and the same last name, with another first name: an open registration, an unknown record in
-- review, and a patient whose last name is no name.
select pg_temp.check_case('3 an open registration with the same last name', 'review_required/0/f',
  pg_temp.register('Grace', 'Lawall', current_date - 899, 12));
select pg_temp.check_case('3 an unknown record in review with the same last name', 'review_required/0/f',
  pg_temp.register('Bola', 'Umeh', current_date - 800, 13));
select pg_temp.check_case('3 the first of two ' || label, 'approved_new_identity/0/t', pg_temp.register(one, last_name, dob, serial))
  from (values ('with Nil', 'Musa', 'Nil', current_date - 650, 14), ('called Baby Boy', 'Baby', 'Boy', current_date - 640, 16))
    given(label, one, last_name, dob, serial);
select pg_temp.check_case('3 the second of two ' || label, 'review_required/1/f', pg_temp.register(two, last_name, dob, serial))
  from (values ('with Nil', 'Sani', 'nil', current_date - 650, 15), ('called Baby Boy', 'Baby', 'Boy', current_date - 640, 17))
    given(label, two, last_name, dob, serial);
reset role;
-- A record that is still unknown is never listed by the desk command.
set local session_replication_role = replica;
update identity.patients set first_name = 'Efosa', last_name = 'Osagie', full_name = 'Efosa Osagie', dob = current_date - 700
  where id = 'e1770400-0000-4000-8000-000000000007';
set local session_replication_role = origin;
set local role hid_identity_api_runtime;
select pg_temp.check_case('3 an open unknown record is not listed', 'approved_new_identity/0/t',
  pg_temp.register('Efosa', 'Osagie', current_date - 700, 6));
reset role;
select pg_temp.check_case('3 the open registration is counted', '1',
  (select event.details ->> 'openRegistrationCount' from identity.registration_case_events event
    where event.case_id = 'e1770500-0000-4000-8000-000000000004'));
select pg_temp.check_case('3 the kind is recorded', '["name_and_date_of_birth"]',
  (select (event.details -> 'duplicateKinds')::text from identity.registration_case_events event
    where event.case_id = 'e1770500-0000-4000-8000-000000000003'));

-- 4. 120 patients registered before Chiamaka Nwosu, with the same last name and date of birth, and one with the date
-- day and month exchanged. Identity's NIN route lists from 76 (nin-registration.service.ts).
set local session_replication_role = replica;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system, created_at)
select ('e1770600-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'HID-CMT' || translate(lpad(n::text, 3, '0'), '01', 'AB'),
  given, 'Nwosu', given || ' Nwosu', dob, 'female', 'active', 'fixture', timestamptz '2024-01-01' + n * interval '1 day'
  from (select n, case n when 121 then 'Chiamaka' when 122 then 'Tochukwu'
                 else (array['Bola', 'Musa', 'Grace', 'Halima', 'Peter', 'Zainab'])[1 + n % 6] end as given,
               case n when 122 then date '2012-07-05' else date '2012-05-07' end as dob
          from generate_series(1, 122) n) person;
set local session_replication_role = origin;
create function pg_temp.with_nin(first_name text, last_name text, dob date) returns text language plpgsql as $f$
begin
  perform pg_temp.as_member(1);
  return (select string_agg(format('%s %s', right(patient_id::text, 3), score), ', ' order by score desc, patient_id)
            from (select * from identity.registration_candidates(first_name, last_name, dob)
                   where score >= 76 order by score desc, patient_id limit 20) listed);
end
$f$;
set local role hid_identity_api_runtime;
select pg_temp.check_case('4 with a NIN, the one registered last', '121 95', pg_temp.with_nin('Chiamaka', 'Nwosu', '2012-05-07'));
select pg_temp.check_case('4 with a NIN, one letter', '121 90', pg_temp.with_nin('Chiamaka', 'Nwosuu', '2012-05-07'));
select pg_temp.check_case('4 with a NIN, day and month exchanged', '122 79', pg_temp.with_nin('Tochukwu', 'Nwosu', '2012-05-07'));
select pg_temp.check_case('4 with a NIN, a new person', '(null)', pg_temp.with_nin('Folasade', 'Nwosu', '2012-05-07'));
select pg_temp.check_case('4 without a NIN, the one registered last', 'review_required/20/f',
  pg_temp.register('Chiamaka', 'Nwosu', '2012-05-07', 7));
select pg_temp.check_case('4 without a NIN, day and month exchanged', 'review_required/20/f',
  pg_temp.register('Tochukwu', 'Nwosu', '2012-05-07', 8));
select pg_temp.check_case('4 without a NIN, a new person with the same last name and date of birth', 'review_required/20/f',
  pg_temp.register('Folasade', 'Nwosu', '2012-05-07', 9));
reset role;
select pg_temp.check_case('4 without a NIN, listed first ' || serial, expected,
    (select format('%s %s %s', right(candidate.patient_id::text, 3), candidate.match_score, candidate.match_reasons)
       from identity.registration_case_candidates candidate
      where candidate.case_id = ('e1770500-0000-4000-8000-00000000000' || serial)::uuid
      order by candidate.match_score desc, candidate.patient_id limit 1))
  from (values (7, '121 95 ["date_of_birth", "first_name", "last_name"]'), (8, '122 79 ["first_name", "last_name"]'),
    (9, '001 75 ["date_of_birth", "last_name"]')) asked(serial, expected);

-- 5. A registration without a NIN is decided on the patients who match it now. Cases 21-28.
create function pg_temp.start_case(n integer, serial integer, first_name text, last_name text, dob date, phone text default null,
  stated text default null) returns text language plpgsql as $f$
declare
  answer record;
begin
  perform pg_temp.as_member(n);
  select * into answer from identity.register_patient_without_nin(
    ('e1770500-0000-4000-8000-' || lpad(serial::text, 12, '0'))::uuid, first_name, last_name, dob, 'female',
    case when phone is null then 'child' else 'not_carried' end, phone,
    case when phone is not null then decode(repeat('11', 40), 'hex') end, case when phone is not null then decode(repeat('22', 60), 'hex') end,
    case when phone is not null then 'k1' end, stated, 'compare-suite-key-000' || serial, left(repeat(serial::text, 64), 64),
    'HID-CNQ' || translate(serial::text, '01', 'AB') || 'B3');
  return format('%s/%s/%s', answer.case_status, answer.candidate_count, answer.subject_patient_id is not null);
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.decide(n integer, serial integer, version bigint, decision text default 'create_new', patient uuid default null)
returns text language plpgsql as $f$
declare
  answer record;
  reason text;
begin
  perform pg_temp.as_member(n);
  select * into answer from identity.review_patient_without_nin(('e1770500-0000-4000-8000-' || lpad(serial::text, 12, '0'))::uuid,
    version, decision, patient, 'Seen with their card at the desk', format('compare-suite-review-%s-%s', serial, version),
    repeat('d', 64), case when decision = 'create_new' then 'HID-CNR' || translate(serial::text, '01', 'AB') || 'B3' end);
  return format('%s/%s/%s', answer.case_status, answer.case_version, answer.candidate_count);
exception when others then
  get stacked diagnostics reason = pg_exception_detail;
  return concat_ws(' ', sqlstate, sqlerrm, nullif(reason, ''));
end
$f$;
create function pg_temp.search_again(n integer, serial integer, purpose text default 'healthcare-operations') returns text
language plpgsql as $f$
begin
  perform pg_temp.as_member(n);
  perform set_config('app.purpose_of_use', purpose, true);
  return identity.search_again_without_nin(('e1770500-0000-4000-8000-' || lpad(serial::text, 12, '0'))::uuid)::text;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.refused(statement text) returns text language plpgsql as $f$
begin
  execute statement;
  return 'ran';
exception when others then
  return sqlstate;
end
$f$;
-- As status/version/listed, with each listed patient's score and reasons.
create function pg_temp.case_now(serial integer) returns text language sql as $f$
  select format('%s/%s/%s', registration.status, registration.row_version,
      (select string_agg(format('%s %s', candidate.match_score, candidate.match_reasons), ', ' order by candidate.match_score desc, candidate.created_at)
         from identity.registration_case_candidates candidate where candidate.case_id = registration.id))
    from identity.registration_cases registration where registration.id = ('e1770500-0000-4000-8000-' || lpad(serial::text, 12, '0'))::uuid
$f$;
set local session_replication_role = replica;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system) values
  ('e1770700-0000-4000-8000-000000000001', 'HID-CNS2A3', 'Ngozika', 'Etim', 'Ngozika Etim', '1986-07-08', 'female', 'active', 'fixture'),
  ('e1770700-0000-4000-8000-000000000002', 'HID-CNS4A5', 'Stella', 'Later', 'Stella Later', '1950-02-03', 'female', 'inactive', 'fixture'),
  ('e1770700-0000-4000-8000-000000000003', 'HID-CNS6A7', 'Rita', 'Ekong', 'Rita Ekong', '1987-07-08', 'female', 'active', 'fixture');
set local session_replication_role = origin;
set local role hid_identity_api_runtime;
--    The same person twice, one patient listed for each.
select pg_temp.check_case('5 started ' || serial, 'review_required/1/f', pg_temp.start_case(1, serial, 'Ngozi', 'Etim', '1986-07-08', phone))
  from (values (21, repeat('1', 64)), (22, repeat('2', 64))) given(serial, phone);
select pg_temp.check_case('5 nobody new', '0', pg_temp.search_again(3, 21));
select pg_temp.check_case('5 the other is approved', 'approved_new_identity/2/1', pg_temp.decide(3, 22, 1));
select pg_temp.check_case('5 refused past a match not listed ' || n, '55000 VERSION_CONFLICT REGISTRATION_NEW_MATCH_FOUND', pg_temp.decide(n, 21, 1))
  from (values (3), (4)) approver(n);
select pg_temp.check_case('5 the desk does not search', '42501 NO_NIN_REVIEW_DENIED', pg_temp.search_again(1, 21));
select pg_temp.check_case('5 nor another facility', 'P0002 REGISTRATION_CASE_NOT_FOUND', pg_temp.search_again(5, 21));
select pg_temp.check_case('5 one is listed since', '1', pg_temp.search_again(3, 21));
select pg_temp.check_case('5 and listed once', '0', pg_temp.search_again(4, 21));
select pg_temp.check_case('5 whatever the purpose: ' || purpose, '0', pg_temp.search_again(3, 21, purpose))
  from (values ('direct-care'), ('emergency')) asked(purpose);
select pg_temp.check_case('5 what was read before does not decide it', '55000 VERSION_CONFLICT', pg_temp.decide(3, 21, 1));
reset role;
select pg_temp.check_case('5 both are listed, at the next version',
  'review_required/2/95 ["date_of_birth", "first_name", "last_name"], 90 ["date_of_birth", "first_name", "last_name"]', pg_temp.case_now(21));
select pg_temp.check_case('5 on record, without a patient or a reviewer', '{"withoutNin": true, "newlyListed": 1, "candidateCount": 2}/t/3',
  (select format('%s/%s/%s', event.details, event.patient_id is null and registration.reviewed_by_account_id is null, right(event.actor_account_id::text, 1))
     from identity.registration_case_events event join identity.registration_cases registration on registration.id = event.case_id
    where event.case_id = 'e1770500-0000-4000-8000-000000000021' and event.details ? 'newlyListed'));
select pg_temp.check_case('5 no marker is left', '0', (select count(*)::text from identity.no_nin_case_writes
  where case_id::text like 'e1770500%'));
set local role hid_identity_api_runtime;
select pg_temp.check_case('5 seen, and another person after all', 'approved_new_identity/3/2', pg_temp.decide(3, 21, 2));
select pg_temp.check_case('5 a decided one is not searched', '0', pg_temp.search_again(4, 21));
reset role;
select pg_temp.check_case('5 the outbox has the version of the decision: ' || serial, expected,
    (select string_agg(event_type || ' ' || aggregate_version, ', ' order by event_type) from identity.outbox_events
      where aggregate_id = ('e1770500-0000-4000-8000-0000000000' || serial)::uuid))
  from (values (21, 'PatientRegistered 3'), (22, 'PatientRegistered 2'))
    given(serial, expected);
set local role hid_identity_api_runtime;
--    By phone only, and by the Health ID the patient stated.
select pg_temp.check_case('5 started 23', 'review_required/1/f', pg_temp.start_case(1, 23, 'Rita', 'Ekong', '1987-07-08', repeat('3', 64), 'HID-CNS4A5'));
select pg_temp.check_case('5 the same phone', 'review_required/0/f', pg_temp.start_case(1, 24, 'Uduak', 'Akpan', '1959-10-11', repeat('3', 64)));
select pg_temp.check_case('5 the same phone is approved', 'approved_new_identity/2/0', pg_temp.decide(3, 24, 1));
reset role;
set local session_replication_role = replica;
update identity.patients set status = 'active' where id = 'e1770700-0000-4000-8000-000000000002';
set local session_replication_role = origin;
set local role hid_identity_api_runtime;
select pg_temp.check_case('5 refused past a phone', '55000 VERSION_CONFLICT REGISTRATION_NEW_MATCH_FOUND', pg_temp.decide(3, 23, 1));
select pg_temp.check_case('5 a phone and a stated Health ID', '2', pg_temp.search_again(3, 23));
reset role;
select pg_temp.check_case('5 with their reasons',
  'review_required/2/95 ["date_of_birth", "first_name", "last_name"], 80 ["phone"], 65 ["stated_hid"]', pg_temp.case_now(23));
--    A record that is still unknown is not listed; linking and rejecting do not search.
set local role hid_identity_api_runtime;
select pg_temp.check_case('5 started ' || serial, 'review_required/1/f', pg_temp.start_case(1, serial, 'Rita', 'Ekong', '1987-07-08', phone))
  from (values (25, repeat('5', 64)), (26, repeat('6', 64)), (27, repeat('7', 64))) given(serial, phone);
reset role;
set local session_replication_role = replica;
update identity.patients set first_name = 'Rita', last_name = 'Ekong', full_name = 'Rita Ekong', dob = '1987-07-08'
  where id = 'e1770400-0000-4000-8000-000000000007';
set local session_replication_role = origin;
set local role hid_identity_api_runtime;
select pg_temp.check_case('5 an unknown record is not new', 'approved_new_identity/2/1', pg_temp.decide(3, 25, 1));
select pg_temp.check_case('5 linking does not search', 'linked_existing/2/1',
  pg_temp.decide(3, 26, 1, 'link_existing', 'e1770700-0000-4000-8000-000000000003'));
select pg_temp.check_case('5 nor does rejecting', 'rejected/2/1', pg_temp.decide(3, 27, 1, 'reject'));
--    An approver's own: neither searched nor decided by them.
select pg_temp.check_case('5 started 28', 'review_required/2/f', pg_temp.start_case(3, 28, 'Rita', 'Ekong', '1987-07-08', repeat('8', 64)));
reset role;
set local session_replication_role = replica;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system) values
  ('e1770700-0000-4000-8000-000000000004', 'HID-CNS8A9', 'Rita', 'Ekong', 'Rita Ekong', '1987-07-08', 'female', 'active', 'fixture');
set local session_replication_role = origin;
set local role hid_identity_api_runtime;
select pg_temp.check_case('5 not by the approver who started it', '0', pg_temp.search_again(3, 28));
select pg_temp.check_case('5 but by another', '1', pg_temp.search_again(4, 28));
select pg_temp.check_case('5 the inner lists are the commands'' own: ' || name, '42501', pg_temp.refused(statement))
  from (values ('scores', 'select * from identity.registration_scores(''Rita'', ''Ekong'', ''1987-07-08'')'),
    ('matches', 'select * from identity.registration_matches_without_nin(''Rita'', ''Ekong'', ''1987-07-08'', null, null)'),
    ('unlisted', 'select * from identity.unlisted_matches_without_nin(''e1770500-0000-4000-8000-000000000028'')')) inner_list(name, statement);
select pg_temp.as_member(4);
select pg_temp.check_case('5 only the command lists for a case without a NIN', '42501', pg_temp.refused(
  'insert into identity.registration_case_candidates (case_id, patient_id, match_score, match_reasons) values '
  || '(''e1770500-0000-4000-8000-000000000028'', ''e1770400-0000-4000-8000-000000000001'', 95, ''[]'')'));
--    A stated Health ID is listed past 20 better matches: for a child without a phone only the desk's search has it.
select pg_temp.check_case('5 started 29 among 120 alike', 'review_required/20/f',
  pg_temp.start_case(1, 29, 'Chiamaka', 'Nwosu', '2012-05-07', null, 'HID-CNS6A7'));
reset role;
select pg_temp.check_case('5 with the patient they stated', 'Ekong 65 ["stated_hid"]',
  (select format('%s %s %s', patient.last_name, candidate.match_score, candidate.match_reasons)
     from identity.registration_case_candidates candidate join identity.patients patient on patient.id = candidate.patient_id
    where candidate.case_id = 'e1770500-0000-4000-8000-000000000029' and candidate.match_reasons ? 'stated_hid'));
select pg_temp.check_case('5 and the best of the others', '95',
  (select max(match_score)::text from identity.registration_case_candidates where case_id = 'e1770500-0000-4000-8000-000000000029'));
--    The case trigger: the marker alone does not move a case when nobody was listed, nor for the member who started it.
insert into identity.no_nin_case_writes (case_id) values ('e1770500-0000-4000-8000-000000000028'),
  ('e1770500-0000-4000-8000-000000000005');
create function pg_temp.move(n integer, serial integer) returns text language plpgsql as $f$
begin
  perform pg_temp.as_member(n);
  update identity.registration_cases set row_version = row_version + 1
    where id = ('e1770500-0000-4000-8000-' || lpad(serial::text, 12, '0'))::uuid;
  return 'moved';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
select pg_temp.check_case('5 not moved by the member who started it', '42501 Registration review transition is invalid', pg_temp.move(3, 28));
select pg_temp.check_case('5 not moved when nobody is listed', '42501 Registration review transition is invalid', pg_temp.move(3, 5));

do $$
declare
  mismatch text;
begin
  select string_agg(format('%s: expected %s, got %s', name, expected, actual), E'\n' order by seq) into mismatch
    from pg_temp.outcomes where actual is distinct from expected;
  if mismatch is not null then raise exception E'0182 registration candidates:\n%', mismatch; end if;
  raise notice '0182 registration candidates: % cases passed', (select count(*) from pg_temp.outcomes);
end $$;

rollback;
