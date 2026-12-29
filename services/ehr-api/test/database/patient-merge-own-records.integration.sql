\set ON_ERROR_STOP on
-- What patients keep with their own login (0185 the records they add, 0186
-- their card links, 0187 the photos and files on those records) and joined
-- patient records (0174 the request, 0175 the link). Rollback-only;
-- fictional values only; uuid prefix e965. The commands run as the services
-- run them: hid_identity_api_runtime, hid_ehr_api_runtime and
-- hid_document_scanner. Run it on a database whose migrations were applied by
-- an owner that is neither a superuser nor BYPASSRLS as well as on the
-- acceptance shape.
--
-- All of these rows belong to a patient account, and a record with an account
-- is never joined into another one (0174, 0175). So the record that is joined
-- in (the source, S) holds none of them, no read of them follows the link
-- (identity.patient_record_ids), and the rows of the record that is kept (T)
-- stay as they are when a join is made and when it is undone.
--   1. No record with an account becomes a source: a desk record that has one
--      (MERGE_SOURCE_NOT_ALLOWED), a patient who registered themselves
--      (PATIENT_NOT_FOUND: not this facility's record), and a desk record
--      that gets one between the request and the approval
--      (MERGE_SOURCE_NOT_ALLOWED at approve, nothing written).
--   2. A record without an account gets none of these rows: every command
--      that creates one needs the patient's own login and takes the patient
--      from it.
--   3. A join and its undo with rows of all three on the record kept: an added
--      record with a confirmed, clean file and one still to confirm, a removed
--      record, a card link with an open view. The rows, the open view and what
--      each reader gets are the same before the join, while it stands and
--      after the undo; the patient can add and remove while it stands; nothing
--      of them is in the undo's report; the patient's Activity shows the join,
--      the undo and the card link.
--   4. The person who opened the card reads the kept record's visits and notes
--      only, never the joined record's, as the patient's own pages do.
--   5. The catalogue of the database's own statements: every table and view of
--      the three files, and every function that names one, with the patient it
--      reads or writes. A new one fails until it is classified.
set plpgsql.variable_conflict = error;
begin;
set constraints all deferred;
create temporary sequence e965_passed;
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $f$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'Own records and joined records suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  perform nextval('pg_temp.e965_passed');
end $f$;
create function pg_temp.id(kind integer, n integer) returns uuid language sql immutable as $f$
  select ('e965' || lpad(to_hex(kind), 2, '0') || '00-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid;
$f$;
create function pg_temp.h(value text) returns text language sql immutable as $f$
  select encode(sha256(convert_to('e965:' || value, 'UTF8')), 'hex');
$f$;

-- Fixtures. Members at one hospital: 1 desk, 2 and 3 admins, 4 a doctor with T's grant. Patients: 1 S, a desk record
-- without a login; 2 T, kept, with a login; 3 a desk record with a login; 4 a patient who registered themselves;
-- 5 a desk record that gets a login after the request. S and T each have a completed visit with a signed note.
create temporary table e965_members (n integer primary key, role_code text) on commit drop;
insert into e965_members values (1, 'receptionist'), (2, 'admin'), (3, 'admin'), (4, 'doctor');
insert into identity.purpose_of_use_codes (code, display, source_system) values
  ('direct-care', 'Direct patient care', 'own-records-test') on conflict (code) do update set active = true;
set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  (pg_temp.id(1, 1), 'Own Records Test Org', 'e965-own-records-test-org');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  (pg_temp.id(1, 2), pg_temp.id(1, 1), 'Own Records Hospital', 'E965-H', 'Africa/Lagos', true, 'verified');
insert into auth.accounts (id, subject, email, display_name, status, email_verified_at, source_system)
select pg_temp.id(2, n), 'synthetic:e965:member-' || n, 'member' || n || '@e965.invalid', 'Own Records Member ' || n,
  'active', clock_timestamp(), 'hid' from e965_members;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select pg_temp.id(3, n), pg_temp.id(2, n), 'Own Records Member ' || n, 'member' || n || '@e965.invalid', 'verified',
  role_code from e965_members;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id, membership_role,
  app_role, is_primary, active)
select pg_temp.id(4, n), pg_temp.id(3, n), pg_temp.id(2, n), pg_temp.id(1, 1), pg_temp.id(1, 2), role_code, role_code,
  true, true from e965_members;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select pg_temp.id(5, n), pg_temp.id(2, n), role_code, 'facility', pg_temp.id(4, n), pg_temp.id(1, 2),
  'Own records suite member' from e965_members;
insert into auth.accounts (id, subject, email, display_name, status, email_verified_at, source_system)
select pg_temp.id(2, 10 + n), 'patient:' || pg_temp.id(2, 10 + n), 'patient' || n || '@e965.invalid',
  'Own Records Patient ' || n, 'active', clock_timestamp(), 'hid' from unnest(array[2, 3, 4, 5]) n;
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, dob, gender, status,
  notifications_enabled, source_system) values
  (pg_temp.id(6, 1), null, 'HID-E9SRCA', 'Kemi', 'Ajala', 'Kemi Ajala', date '1990-02-03', 'female', 'active', true,
   'hid-desk-registration'),
  (pg_temp.id(6, 2), pg_temp.id(2, 12), 'HID-E9KEPB', 'Kemi', 'Ajala-Bello', 'Kemi Ajala-Bello', date '1990-02-04', 'female',
   'active', true, 'hid'),
  (pg_temp.id(6, 3), pg_temp.id(2, 13), 'HID-E9DESC', 'Tunde', 'Balogun', 'Tunde Balogun', date '1984-05-06', 'male', 'active',
   true, 'hid-desk-registration'),
  (pg_temp.id(6, 4), pg_temp.id(2, 14), 'HID-E9PATD', 'Uju', 'Eze', 'Uju Eze', date '1978-07-08', 'female', 'active', true,
   'hid'),
  (pg_temp.id(6, 5), null, 'HID-E9LATE', 'Femi', 'Lawal', 'Femi Lawal', date '1969-09-10', 'male', 'active', true,
   'hid-desk-registration');
insert into identity.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, status,
  first_name, last_name, full_name, dob, identity_evidence, no_nin_reason, idempotency_key, request_sha256,
  resolved_patient_id, reviewed_by_account_id, reviewed_by_membership_id, review_reason, review_idempotency_key,
  review_request_sha256)
select pg_temp.id(7, n), pg_temp.id(1, 2), pg_temp.id(2, 1), pg_temp.id(4, 1), 'approved_new_identity', patient.first_name,
  patient.last_name, patient.full_name, patient.dob, 'none', 'no_nin', 'e965-case-000000000' || n, repeat('b', 64),
  patient.id, pg_temp.id(2, 1), pg_temp.id(4, 1), 'Registered at the desk without a NIN', 'e965-review-0000000' || n,
  repeat('c', 64)
  from unnest(array[1, 3, 5]) n join identity.patients patient on patient.id = pg_temp.id(6, n);
insert into auth.sessions (id, account_id, family_id, refresh_token_sha256, access_jti, account_token_version,
  authentication_method, issued_at, expires_at, absolute_expires_at, session_kind, patient_id)
values (pg_temp.id(8, 2), pg_temp.id(2, 12), pg_temp.id(8, 2), pg_temp.h('session'), gen_random_uuid(), 1, 'password',
  clock_timestamp(), clock_timestamp() + interval '1 hour', clock_timestamp() + interval '2 hours', 'patient',
  pg_temp.id(6, 2));
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope,
  purpose_of_use, status, reason, starts_at, expires_at, break_glass)
values (pg_temp.id(9, 1), pg_temp.id(6, 2), pg_temp.id(3, 4), pg_temp.id(2, 4), pg_temp.id(4, 4), pg_temp.id(1, 2),
  'read_records', 'direct-care', 'active', 'Own records suite grant', clock_timestamp() - interval '1 minute',
  clock_timestamp() + interval '1 day', false);
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at, ended_at)
select pg_temp.id(10, n), pg_temp.id(6, n), pg_temp.id(1, 2), pg_temp.id(2, 4), pg_temp.id(4, 4), 'ambulatory', 'completed',
  clock_timestamp() - interval '2 days', clock_timestamp() - interval '1 day' from generate_series(1, 2) n;
insert into ehr.clinical_notes (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  note_type, title, status, current_revision_no, signed_at, signed_by)
select pg_temp.id(11, n), pg_temp.id(10, n), pg_temp.id(6, n), pg_temp.id(1, 2), pg_temp.id(2, 4), pg_temp.id(4, 4),
  'progress', 'Synthetic note', 'signed', 1, clock_timestamp() - interval '1 day', pg_temp.id(2, 4)
  from generate_series(1, 2) n;
insert into ehr.clinical_note_revisions (clinical_note_id, patient_id, facility_id, revision_no, content, change_reason,
  created_by, created_by_membership_id)
select id, patient_id, facility_id, 1, 'Synthetic content', 'Synthetic fixture create', created_by, created_by_membership_id
  from ehr.clinical_notes where id in (pg_temp.id(11, 1), pg_temp.id(11, 2));
set local session_replication_role = origin;

-- One statement in a context a service sets, as its role: the text answer, or 'ERR <sqlstate> <message>'. The role and
-- the context end with the subtransaction or are cleared after it.
create function pg_temp.settings(pairs text[]) returns void language plpgsql as $f$
declare
  name text;
begin
  foreach name in array array['app.actor_subject', 'app.account_id', 'app.session_id', 'app.patient_id', 'app.facility_id',
      'app.membership_id', 'app.purpose_of_use', 'app.self_authorized_until', 'app.card_view_digest', 'app.correlation_id'] loop
    perform set_config(name, '', true);
  end loop;
  for i in 1 .. array_length(pairs, 1) by 2 loop perform set_config(pairs[i], pairs[i + 1], true); end loop;
end $f$;
create function pg_temp.run(role_name text, pairs text[], statement text) returns text language plpgsql as $f$
declare
  answer text;
begin
  perform pg_temp.settings(pairs);
  begin
    execute format('set local role %I', role_name);
    execute statement into answer;
    execute 'reset role';
  exception when others then
    answer := 'ERR ' || sqlstate || ' ' || sqlerrm;
  end;
  perform pg_temp.settings(array['app.correlation_id', '']);
  return coalesce(answer, 'null');
end $f$;
-- Patient n's own session as ehr-api sets it (T's session unless another is named), claiming this patient.
create function pg_temp.self(statement text, claimed integer default 2) returns text language sql as $f$
  select pg_temp.run('hid_ehr_api_runtime', array['app.actor_subject', 'patient:' || pg_temp.id(2, 12),
    'app.account_id', pg_temp.id(2, 12)::text, 'app.session_id', pg_temp.id(8, 2)::text,
    'app.patient_id', pg_temp.id(6, claimed)::text, 'app.purpose_of_use', 'patient-self',
    'app.self_authorized_until', (clock_timestamp() + interval '30 seconds')::text, 'app.correlation_id', 'e965-self-0001'],
    statement);
$f$;
create function pg_temp.staff(member integer, role_name text, purpose text, statement text) returns text
language sql as $f$
  select pg_temp.run(role_name, array['app.actor_subject', 'synthetic:e965:member-' || member,
    'app.membership_id', pg_temp.id(4, member)::text, 'app.facility_id', pg_temp.id(1, 2)::text,
    'app.purpose_of_use', purpose, 'app.correlation_id', 'e965-staff-000' || member], statement);
$f$;
create function pg_temp.patient_identity(statement text) returns text language sql as $f$
  select pg_temp.run('hid_identity_api_runtime', array['app.actor_subject', 'patient:' || pg_temp.id(2, 12),
    'app.correlation_id', 'e965-card-0001'], statement);
$f$;
create function pg_temp.system(statement text) returns text language sql as $f$
  select pg_temp.run('hid_identity_api_runtime', array['app.actor_subject', 'system:auth', 'app.correlation_id',
    'e965-system-0001'], statement);
$f$;
-- The three commands of a join, each answered as text.
create function pg_temp.request(source integer, label text) returns text language plpgsql as $f$
declare
  token text := 'psr_' || substr(md5(label) || md5(label || '-2'), 1, 43);
  made timestamptz := clock_timestamp() - interval '1 minute';
begin
  insert into identity.patient_search_refs (token_sha256, patient_id, account_id, membership_id, facility_id,
    purpose_of_use, search_mode, created_at, expires_at)
  values (encode(sha256(convert_to(token, 'UTF8')), 'hex'), pg_temp.id(6, 2), pg_temp.id(2, 1), pg_temp.id(4, 1),
    pg_temp.id(1, 2), 'direct-care', 'standard', made, made + interval '10 minutes');
  return pg_temp.staff(1, 'hid_identity_api_runtime', 'healthcare-operations',
    format('select merge ->> ''mergeId'' from identity.request_patient_merge(%L, %L, %L, %L, %L)', pg_temp.id(6, source),
      token, 'Same person, confirmed at the desk', 'e965-request-key-' || label, pg_temp.h('request-' || label)));
end $f$;
create function pg_temp.approve(merge uuid, label text) returns text language sql as $f$
  select pg_temp.staff(2, 'hid_identity_api_runtime', 'healthcare-operations',
    format('select merge ->> ''status'' from identity.approve_patient_merge(%L, 1, %L, %L)', merge,
      'e965-approve-key-' || label, pg_temp.h('approve-' || label)));
$f$;
-- Everything the three files hold for a patient, as the tables' owner reads it: 'entries,files,scans,links,codes,views,
-- emails' and a digest of every row (each table's whole rows in their order).
create function pg_temp.held(patient uuid) returns text language sql as $f$
  with rows_held(part, body) as (
    select 1, to_jsonb(entry) from ehr.patient_entries entry where entry.patient_id = patient
    union all select 2, to_jsonb(file_row) from ehr.patient_entry_documents file_row where file_row.patient_id = patient
    union all select 3, to_jsonb(scan) from ehr.patient_entry_document_scan_events scan where scan.patient_id = patient
    union all select 4, to_jsonb(share) from identity.card_shares share where share.patient_id = patient
    union all select 5, to_jsonb(code) from identity.card_share_codes code
                join identity.card_shares share on share.id = code.share_id where share.patient_id = patient
    union all select 6, to_jsonb(view_row) from identity.card_share_views view_row
                join identity.card_shares share on share.id = view_row.share_id where share.patient_id = patient
    union all select 7, to_jsonb(email) from identity.card_share_patient_emails email where email.patient_id = patient)
  select (select string_agg((select count(*) from rows_held where rows_held.part = wanted.part)::text, ',' order by wanted.part)
            from generate_series(1, 7) wanted(part))
    || ' ' || md5(coalesce(string_agg(part || ':' || body::text, '|' order by part, body::text), ''))
    from rows_held;
$f$;
-- What the patient's own pages, the doctor with T's grant (naming T, then naming S) and the open card read, by id.
create function pg_temp.readers() returns text language sql as $f$
  select 'self ' || pg_temp.self($q$select format('%s/%s',
        (select string_agg(right(title, 1), ',' order by title) from ehr.patient_entries),
        (select string_agg(status || ':' || original_file_name, ',' order by original_file_name)
           from ehr.patient_entry_documents_effective))$q$)
    || ' | doctor ' || pg_temp.staff(4, 'hid_ehr_api_runtime', 'direct-care', format($q$select format('%%s/%%s',
        (select string_agg(right(title, 1), ',' order by title) from ehr.patient_entries where patient_id = %1$L),
        (select string_agg(status || ':' || original_file_name, ',' order by original_file_name)
           from ehr.patient_entry_documents_effective where patient_id = %1$L))$q$, pg_temp.id(6, 2)))
    || ' | naming S ' || pg_temp.staff(4, 'hid_ehr_api_runtime', 'direct-care', format($q$select format('%%s/%%s',
        (select count(*) from ehr.patient_entries where patient_id = %1$L),
        (select count(*) from ehr.patient_entry_documents_effective where patient_id = %1$L))$q$, pg_temp.id(6, 1)))
    || ' | card ' || pg_temp.run('hid_ehr_api_runtime', array['app.card_view_digest', pg_temp.h('view-secret'),
        'app.purpose_of_use', 'card-share', 'app.correlation_id', 'e965-card-read'], $q$select format('%s/%s/%s',
        (select string_agg(right(id::text, 2), ',' order by id) from ehr.encounters),
        (select string_agg(right(id::text, 2), ',' order by id) from ehr.clinical_notes),
        (select string_agg(right(title, 1), ',' order by title) from ehr.patient_entries))$q$);
$f$;

-- 1. No record with an account becomes a source.
select pg_temp.expect('1a the source rule: a desk record without an account, one with an account, a patient of their own',
  'allowed not_allowed not_found',
  (select string_agg(identity.patient_merge_source_state(pg_temp.id(6, n), pg_temp.id(1, 2)), ' ' order by ordinality)
     from unnest(array[1, 3, 4]) with ordinality asked(n, ordinality)));
select pg_temp.expect('1b asking to join a desk record with an account', 'ERR P0001 MERGE_SOURCE_NOT_ALLOWED',
  pg_temp.request(3, 'desk-login'));
select pg_temp.expect('1c asking to join a patient who registered themselves', 'ERR P0001 PATIENT_NOT_FOUND',
  pg_temp.request(4, 'own-signup'));
select pg_temp.request(5, 'late-login') as late_merge \gset
set local session_replication_role = replica;
update identity.patients set account_id = pg_temp.id(2, 15) where id = pg_temp.id(6, 5);
set local session_replication_role = origin;
select pg_temp.approve(:'late_merge', 'late-login') as late_answer \gset
select pg_temp.expect('1d an account given between the request and the approval: refused, nothing written',
  'ERR P0001 MERGE_SOURCE_NOT_ALLOWED | requested v1 active',
  :'late_answer' || ' | ' || (select merge_row.status || ' v' || merge_row.version || ' '
    || patient.status from identity.patient_merges merge_row join identity.patients patient
         on patient.id = merge_row.source_patient_id where merge_row.id = :'late_merge'));

-- 2. A record without an account gets none of these rows. Each command takes the patient from the login itself: claiming
-- S in T's session is refused, and a card link has no patient to name.
select pg_temp.expect('2a adding a record for S', 'ERR 42501 Patient self context is required',
  pg_temp.self(format($q$select outcome from ehr.create_my_patient_entry('test', 'Not S''s record', null, current_date - 3, null,
    'e965-entry-key-for-s', %L)$q$, pg_temp.h('entry-s')), 1));
select pg_temp.expect('2b adding a file for S', 'ERR 42501 Patient self context is required',
  pg_temp.self(format($q$select outcome from ehr.create_my_patient_entry_document_intent(gen_random_uuid(), 'x.jpg', 'image/jpeg',
    2048, %L, 'e965-file-key-for-s1', %L, 'hid-e965-documents', 'clinical/objects/e9650000-0000-4000-8000-0000000000f1')$q$,
    repeat('a', 64), pg_temp.h('file-s')), 1));
select pg_temp.expect('2c the session of an account that is no patient''s sends no card',
  'ERR 42501 Patient self session is required',
  pg_temp.run('hid_identity_api_runtime', array['app.actor_subject', 'synthetic:e965:member-1', 'app.correlation_id',
    'e965-card-0002'], format($q$select outcome from identity.create_my_card_share('synthetic:e965:member-1', %L, %L, %L,
    'x•••@example.invalid', decode(repeat('ab', 40), 'hex'), 'test-v1', %L, 'card', '24h', 'card-share-v1',
    'e965-card-key-staff1', %L)$q$, pg_temp.id(8, 2), pg_temp.id(12, 9), pg_temp.h('address-s'), pg_temp.h('token-s'),
    pg_temp.h('card-s'))));
select pg_temp.expect('2d S holds nothing', '0,0,0,0,0,0,0 d41d8cd98f00b204e9800998ecf8427e', pg_temp.held(pg_temp.id(6, 1)));

-- 3. T's own rows: record A with a confirmed, clean file and one still to confirm, record B removed, a card link with
-- an open view.
create function pg_temp.add_entry(title text) returns text language sql as $f$
  select pg_temp.self(format($q$select entry_id::text from ehr.create_my_patient_entry('test', %L, 'Fictional clinic',
    current_date - 3, null, %L, %L)$q$, title, 'e965-entry-key-' || right(title, 1) || '-0001', pg_temp.h(title)));
$f$;
create function pg_temp.add_file(entry text, n integer) returns text language sql as $f$
  select pg_temp.self(format($q$select document_id::text from ehr.create_my_patient_entry_document_intent(%L,
    'photo-%s.jpg', 'image/jpeg', 2048, %L, %L, %L, 'hid-e965-documents',
    'clinical/objects/e9650000-0000-4000-8000-0000000000a%s')$q$, entry, n, repeat('a', 64), 'e965-file-key-000' || n,
    pg_temp.h('file-' || n), n));
$f$;
select pg_temp.add_entry('Own record A') as entry_a, pg_temp.add_entry('Own record B') as entry_b \gset
select pg_temp.add_file(:'entry_a', 1) as file_one, pg_temp.add_file(:'entry_a', 2) as file_two \gset
select pg_temp.expect('3a T adds two records and two files, confirms one file and removes the second record', 'uploaded withdrawn',
  pg_temp.self(format('select outcome from ehr.complete_my_patient_entry_document(%L, %L, ''e965-version-1'', 2048, %L)',
    :'entry_a', :'file_one', repeat('a', 64)))
  || ' ' || pg_temp.self(format('select outcome from ehr.withdraw_my_patient_entry(%L)', :'entry_b')));
select pg_temp.expect('3b the scan finds the confirmed file clean', 'recorded',
  pg_temp.run('hid_document_scanner', array['app.actor_subject', 'hid:staging:document-scanner', 'app.correlation_id',
    'e965-scan-0001'], format($q$select case when ehr.append_patient_entry_document_scan_event(%L, 'e965-version-1', %L, 'clean',
    'image/jpeg', 'synthetic-engine', '1.0', null, 'e965-scan-key-00001', 'e965-scan-0001') is not null then 'recorded' end$q$,
    :'file_one', repeat('a', 64))));
create function pg_temp.card(n integer, scope text) returns text language plpgsql as $f$
declare
  answer text;
begin
  answer := pg_temp.patient_identity(format($q$select outcome from identity.create_my_card_share(%L, %L, %L, %L,
    'k•••@example.invalid', decode(repeat('ab', 40), 'hex'), 'test-v1', %L, %L, '24h', 'card-share-v1', %L, %L)$q$,
    'patient:' || pg_temp.id(2, 12), pg_temp.id(8, 2), pg_temp.id(12, n), pg_temp.h('address-' || n),
    pg_temp.h('token-' || n), scope, 'e965-card-key-0000' || n, pg_temp.h('card-' || n)));
  return answer || ' ' || pg_temp.patient_identity(format('select coalesce(identity.record_my_card_share_delivery(%L, %L, %L, '
    || '''accepted'', ''ses'', null)::text, ''sent'')', 'patient:' || pg_temp.id(2, 12), pg_temp.id(8, 2), pg_temp.id(12, n)));
end $f$;
select pg_temp.expect('3c T sends the card and records; the receiver opens it with the code', 'created sent issued opened',
  pg_temp.card(1, 'card_and_records')
  || ' ' || pg_temp.system(format('select outcome from identity.issue_card_share_code(%L, %L, %L, ''test-v1'', %L, %L)',
       pg_temp.h('token-1'), pg_temp.id(13, 1), pg_temp.h('code-1'), pg_temp.h('browser'), pg_temp.h('net')))
  || ' ' || pg_temp.system(format('select outcome from identity.verify_card_share_code(%L, %L, %L, %L, %L, %L)',
       pg_temp.h('token-1'), pg_temp.h('code-1'), pg_temp.h('browser'), pg_temp.id(14, 1), pg_temp.h('view-secret'),
       pg_temp.h('net'))));
select pg_temp.held(pg_temp.id(6, 2)) as held_before, pg_temp.readers() as readers_before \gset
select pg_temp.expect('3d what T holds before the join', '2,2,1,1,1,1', left(:'held_before', 11));
select pg_temp.expect('3e, 4a who reads what before the join: the card shows T''s visit, note and record',
  'self A/available:photo-1.jpg,initiated:photo-2.jpg | doctor A/available:photo-1.jpg | naming S 0/0 | card 02/02/A',
  :'readers_before');

-- The join: S into T.
select pg_temp.request(1, 'main') as merge_id \gset
select pg_temp.approve(:'merge_id', 'main') as approve_answer \gset
select pg_temp.expect('3f the join is made with rows of all three on the record kept', 'merged | merged active | true',
  :'approve_answer'
  || ' | ' || (select string_agg(status, ' ' order by id) from identity.patients where id in (pg_temp.id(6, 1), pg_temp.id(6, 2)))
  || ' | ' || pg_temp.staff(4, 'hid_ehr_api_runtime', 'direct-care', format(
       'select (identity.patient_record_ids(%L) @> array[%L, %L]::uuid[])::text', pg_temp.id(6, 2), pg_temp.id(6, 1), pg_temp.id(6, 2))));
select pg_temp.expect('3g no row of T''s is changed by the join, and S holds none', :'held_before' || ' | 0,0,0,0,0,0,0',
  pg_temp.held(pg_temp.id(6, 2)) || ' | ' || left(pg_temp.held(pg_temp.id(6, 1)), 13));
select pg_temp.expect('3h, 4b every reader reads the same while S is joined: the card never shows S''s visit or note',
  :'readers_before', pg_temp.readers());
select pg_temp.expect('4c the doctor''s chart of T does read S''s visit through the link (0175), so the join is live here', '01,02',
  pg_temp.staff(4, 'hid_ehr_api_runtime', 'direct-care', format($q$select string_agg(right(id::text, 2), ',' order by id)
    from ehr.encounters where patient_id = any((select identity.patient_record_ids(%L::uuid))::uuid[])$q$, pg_temp.id(6, 2))));
select pg_temp.expect('3i through the link the added records and files are T''s alone', '1 1 0',
  pg_temp.staff(4, 'hid_ehr_api_runtime', 'direct-care', format($q$select format('%%s %%s %%s',
      (select count(*) from ehr.patient_entries where patient_id = any(ids.list)),
      (select count(*) from ehr.patient_entry_documents_effective where patient_id = any(ids.list)),
      (select count(*) from ehr.patient_entries where patient_id = any(ids.list) and patient_id <> %1$L::uuid))
    from (select identity.patient_record_ids(%1$L::uuid) as list) ids$q$, pg_temp.id(6, 2))));
select pg_temp.expect('3j S still has no login while joined: nothing is added for it', 'ERR 42501 Patient self context is required',
  pg_temp.self(format($q$select outcome from ehr.create_my_patient_entry('test', 'Not S''s record', null, current_date - 3, null,
    'e965-entry-key-for-s', %L)$q$, pg_temp.h('entry-s')), 1));
-- T goes on while the join stands: a third record with a file, a second link, and the second file confirmed.
select pg_temp.add_entry('Own record C') as entry_c \gset
select pg_temp.add_file(:'entry_c', 3) as file_three \gset
select pg_temp.expect('3k T adds a record and a file, confirms one and sends a second link while S is joined',
  'uploaded created sent',
  pg_temp.self(format('select outcome from ehr.complete_my_patient_entry_document(%L, %L, ''e965-version-2'', 2048, %L)',
    :'entry_a', :'file_two', repeat('a', 64))) || ' ' || pg_temp.card(2, 'card'));
select pg_temp.held(pg_temp.id(6, 2)) as held_joined, pg_temp.readers() as readers_joined \gset
select pg_temp.expect('3l what T holds then, and who reads it', '3,3,1,2,1,1 self A,C/available:photo-1.jpg,uploaded:photo-2.jpg,'
  || 'initiated:photo-3.jpg | doctor A,C/available:photo-1.jpg,uploaded:photo-2.jpg | naming S 0/0 | card 02/02/A,C',
  left(:'held_joined', 11) || ' ' || :'readers_joined');

-- The undo.
select pg_temp.staff(3, 'hid_identity_api_runtime', 'healthcare-operations',
  format('select merge::text from identity.undo_patient_merge(%L, 2, ''Wrong record chosen at the desk'', ''e965-undo-key-main0'', %L)',
    :'merge_id', pg_temp.h('undo-main'))) as undo_answer \gset
select pg_temp.expect('3m the undo: undone, both records active, none of T''s own rows in its report',
  'undone 0 true | active active | false',
  (select concat_ws(' ', answer ->> 'status', answer -> 'undoReport' ->> 'reviewItems', answer -> 'undoReport' ->> 'complete')
     from (select :'undo_answer'::jsonb as answer) one)
  || ' | ' || (select string_agg(status, ' ' order by id) from identity.patients where id in (pg_temp.id(6, 1), pg_temp.id(6, 2)))
  || ' | ' || (select bool_or(:'undo_answer' like '%' || own.id || '%')::text
                 from unnest(array[:'entry_a', :'entry_b', :'entry_c', :'file_one', :'file_two', :'file_three',
                                   pg_temp.id(12, 1)::text, pg_temp.id(12, 2)::text]) own(id)));
select pg_temp.expect('3n no row of T''s is changed by the undo, and S holds none', :'held_joined' || ' | 0,0,0,0,0,0,0',
  pg_temp.held(pg_temp.id(6, 2)) || ' | ' || left(pg_temp.held(pg_temp.id(6, 1)), 13));
select pg_temp.expect('3o, 4d every reader reads the same after the undo', :'readers_joined', pg_temp.readers());
select pg_temp.expect('3p the page still finds the view open; T removes a record and ends the link', 'live withdrawn ended',
  pg_temp.system(format('select outcome from identity.card_share_view(%L, %L)', pg_temp.id(14, 1), pg_temp.h('view-secret')))
  || ' ' || pg_temp.self(format('select outcome from ehr.withdraw_my_patient_entry(%L)', :'entry_c'))
  || ' ' || pg_temp.patient_identity(format('select outcome from identity.end_my_card_share(%L, %L, %L)',
       'patient:' || pg_temp.id(2, 12), pg_temp.id(8, 2), pg_temp.id(12, 1))));
select pg_temp.expect('3q T''s Activity: the join, its undo, the two links, the opening and the end',
  'card_ended 1, card_opened 1, card_shared 2, records_merge_undone 1, records_merged_in 1',
  pg_temp.patient_identity(format($q$select string_agg(action || ' ' || times, ', ' order by action) from (
      select item ->> 'action' as action, count(*) as times
        from jsonb_array_elements(identity.patient_self_access_log(%L, %L, 50, null, null) -> 'events') item
       where item ->> 'action' ~ '^(card|records_merge)' group by 1) counted$q$, 'patient:' || pg_temp.id(2, 12), pg_temp.id(8, 2))));
select pg_temp.expect('3r no row of the three files names a record that was ever joined into another', '0',
  (select count(*)::text from identity.patient_merges merge_row
    where left(pg_temp.held(merge_row.source_patient_id), 13) <> '0,0,0,0,0,0,0'));

-- 5. The catalogue. Every table and view of the three files: whose rows it holds and why no read of it follows a join.
create temporary table own_objects (name text primary key, why text not null) on commit drop;
insert into own_objects values
  ('ehr.patient_entries', 'records the patient added with their own login'),
  ('ehr.patient_entry_documents', 'files on those records'),
  ('ehr.patient_entry_documents_effective', 'the same files with their scan state'),
  ('ehr.patient_entry_document_scan_events', 'with their file'),
  ('ehr.patient_entry_document_extractions', 'with their file'),
  ('identity.card_shares', 'links the patient sent with their own login'),
  ('identity.card_share_codes', 'with their link'),
  ('identity.card_share_views', 'with their link'),
  ('identity.card_share_patient_emails', 'with their link, to the account''s address'),
  ('identity.card_share_address_blocks', 'an address that asked for no more emails; names no patient');
select pg_temp.expect('5a every table and view of the three files is classified', '',
  (select coalesce(string_agg(coalesce(listed.name, found.name) || case when listed.name is null then ' (not classified)'
                                                                       else ' (not there)' end, ', '), '')
     from own_objects listed
     full join (select namespace.nspname || '.' || relation.relname as name from pg_class relation
                  join pg_namespace namespace on namespace.oid = relation.relnamespace
                 where relation.relkind in ('r', 'p', 'v', 'm') and namespace.nspname not like 'pg\_%'
                   and relation.relname ~ '^(patient_entr(y|ies)|card_share)') found on found.name = listed.name
    where listed.name is null or found.name is null));
-- Every function that names one of them, by whose rows it reaches. 'own login': the patient of the login itself
-- (ehr.patient_self_context or identity.patient_self_session). 'link': one card link, found by its token, code, view or
-- id. 'file': one file, found by its storage key or id. 'every': no patient at all (a sweep or a work list). None takes a
-- chart's patient, so none has a joined record to follow.
create temporary table own_functions (name text primary key, reaches text not null) on commit drop;
insert into own_functions values
  ('ehr.create_my_patient_entry', 'own login'), ('ehr.withdraw_my_patient_entry', 'own login'),
  ('ehr.create_my_patient_entry_document_intent', 'own login'), ('ehr.complete_my_patient_entry_document', 'own login'),
  ('identity.create_my_card_share', 'own login'), ('identity.list_my_card_shares', 'own login'),
  ('identity.end_my_card_share', 'own login'), ('identity.record_my_card_share_delivery', 'own login'),
  ('identity.patient_self_access_log', 'own login'),
  ('ehr.resolve_patient_entry_document_scan_target', 'file'), ('ehr.append_patient_entry_document_scan_event', 'file'),
  ('ehr.list_patient_entry_documents_awaiting_scan', 'every'),
  ('ehr.card_share_read_context', 'link'), ('ehr.card_share_view_context', 'link'),
  ('identity.issue_card_share_code', 'link'), ('identity.record_card_share_code_delivery', 'link'),
  ('identity.verify_card_share_code', 'link'), ('identity.card_share_view', 'link'), ('identity.end_card_share_view', 'link'),
  ('identity.stop_card_share_emails', 'link'), ('identity.remove_card_share_address_block', 'link'),
  ('identity.card_share_email_arrived', 'link'), ('identity.close_card_share_if_due', 'link'),
  ('identity.end_card_share_row', 'link'), ('identity.queue_card_share_patient_email', 'link'),
  ('identity.record_card_share_email_outcome', 'link'), ('identity.card_share_card', 'link'),
  ('identity.card_share_item', 'link'),
  ('identity.claim_card_share_emails', 'every'), ('identity.close_expired_card_shares', 'every'),
  ('identity.close_card_shares_for_deleted_account', 'every');
select pg_temp.expect('5b every function that names one of them is classified', '',
  (select coalesce(string_agg(coalesce(listed.name, found.name) || case when listed.name is null then ' (not classified)'
                                                                       else ' (names none)' end, ', '), '')
     from own_functions listed
     full join (select distinct namespace.nspname || '.' || proc.proname as name from pg_proc proc
                  join pg_namespace namespace on namespace.oid = proc.pronamespace
                 where namespace.nspname not like 'pg\_%' and namespace.nspname <> 'information_schema'
                   and (proc.prosrc ~ '\m(ehr\.patient_entr(y|ies)|identity\.card_share(s|_codes|_views|_patient_emails|_address_blocks)\M)'
                        or pg_get_function_identity_arguments(proc.oid) ~ '\mcard_share')) found on found.name = listed.name
    where listed.name is null or found.name is null));
select pg_temp.expect('5c each "own login" command takes the patient from the login, and none follows a join', '',
  (select coalesce(string_agg(listed.name, ', ' order by listed.name), '')
     from own_functions listed
     join pg_proc proc on proc.proname = split_part(listed.name, '.', 2)
                      and proc.pronamespace = split_part(listed.name, '.', 1)::regnamespace
    where proc.prosrc ~ 'patient_record_ids'
       or (listed.reaches = 'own login' and proc.prosrc !~ '(ehr\.patient_self_context|identity\.patient_self_session)\(')));

select last_value as passed from pg_temp.e965_passed \gset
\echo 'own records and joined records suite: ' :passed ' cases passed'
rollback;
