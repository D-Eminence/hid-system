\set ON_ERROR_STOP on
-- 0174: OCR reading corrections, and 0172's observations with their
-- content-free columns. Rollback-only. Every person, facility, document and
-- line of text here is made up (Test Patient Amaka Example, Corrections Test
-- Clinic A/B, "Fictional" readings and storage keys that name no real object).
--
-- Proves, as the exact runtime roles (hid_ocr_api_runtime for the record
-- command, hid_ocr_worker for the purges) with the session settings each
-- service sets:
--   - the security properties and EXECUTE grants of the 0174 functions (and
--     the replaced 0172 and 0112 commands keep theirs); forced row-level
--     security with one owner policy; no runtime role has any privilege on
--     the table; no column for a staff id;
--   - recording from a fictional reading with boxes: one row per corrected
--     field, the item's kind, page, box, cited line boxes in order,
--     handwriting, confidence, reasons, read_by and hard page taken from the
--     reading, the versions from the provenance (codes only), the change
--     reason of the item applied to each of its fields, values cut to 500
--     characters, created_at the validation's; a replay adds nothing; a
--     correction whose itemId is not in the reading, whose field does not fit
--     the item, or that is not an object with an itemId is ignored; a note is
--     never recorded, and the table refuses one; no staff or membership id is
--     stored anywhere in a row;
--   - the value saved is the one the review accepted for that item and field,
--     where accepted_fields holds it (saved_value_checked), else the
--     correction's own; a field saved as it was read is not recorded;
--   - the value read is the reader's own field from the reading, not the old
--     value the browser sent (a summary sentence, an abbreviation); a Dose
--     correction is recorded with no value read (the reader reads none);
--   - ocr.learning_review_check says whether a review may be recorded from:
--     no for a sensitive reading or a sensitive value saved, by the
--     database's check or because ocr-api says so (an answer left out counts
--     as sensitive), for a rejection too, and where another review of the
--     document was never checked; the record commands then refuse the review
--     (55000). When a later review, accepted or rejected, shows a document is
--     sensitive, its earlier rows, observations, showings and marks go in the
--     same call, and every rule they helped is judged again: one that no
--     longer reaches the switch-on terms is retired, one that does stays with
--     its counts as they are now;
--   - what no check could do, ocr.purge_unchecked_learning does later: a
--     document with a review older than 10 minutes that nobody checked, and
--     one read again with no checked review of that reading, sensitive or not,
--     lose what they have, also after their content was deleted (the 7-day
--     deletion leaves a flag on the marks); one that fails is counted as
--     pending, keeps no other from its turn and goes in the next round; a page
--     of documents at a time, each page after the last one's; the worker only,
--     and its limit is checked. In the website's order, review first and
--     patient confirmation after, a sensitive confirmation takes what the
--     review recorded (on legal hold too, and also when the 7-day deletion
--     came first); a clean one loses nothing and is asked about once;
--   - misread is true only for that reason, so a count of the reader's
--     mistakes never takes in a paper out of date or a reason nobody gave, nor
--     a value ocr-api says is only spelled another way;
--   - where the owner of the functions does not bypass row-level security (so
--     the 7-day deletion finds no document) nothing is saved, and the source
--     purge and the backstop say so (55000) instead of leaving rows without a
--     word. The suite proves that under such an owner on every database (its
--     own, or one made here), then runs the rest under an owner that bypasses
--     (its own, or its own made to until the ROLLBACK);
--   - ocr.correction_capture_test_facility is true only for a sealed demo or
--     QA facility, and only the OCR API may ask it;
--   - refused: another facility's, another membership's, an older (10
--     minutes) or a rejected validation (P0002); a membership without
--     ocr.validation.write and a NULL validation (42501); the worker and every
--     direct table access (42501);
--   - append-only: UPDATE, TRUNCATE and a DELETE of a row whose reading
--     content is kept are refused (55000); rows whose reading content is
--     deleted go without the word check;
--   - the 0112 purge deletes the document's rows with its content and counts
--     them in its audit row; a document on legal hold is not due, so its rows
--     stay;
--   - the worker's backstop deletes rows whose extraction content is already
--     deleted, up to its limit, and nothing else; it is the worker's only;
--   - 0172's record command takes the five content-free keys, stores them,
--     still takes its own four-key form, and refuses bad values (22023).
begin;

-- Security properties.
do $$
declare
  mismatch text;
  ocr_owner oid := (select relowner from pg_class where oid = 'ocr.jobs'::regclass);
begin
  select string_agg(format('%s: definer=%s config=%s owner=%s', p.oid::regprocedure, p.prosecdef, p.proconfig,
           p.proowner::regrole), '; ')
    into mismatch
    from pg_proc p
    join (values
      ('ocr.record_reading_corrections(uuid,jsonb)'::regprocedure,
       '{"search_path=pg_catalog, ocr, auth, platform, pg_temp"}'::text[], true),
      ('ocr.learning_review_check(uuid,boolean)'::regprocedure,
       '{"search_path=pg_catalog, ocr, auth, platform, pg_temp"}'::text[], true),
      ('ocr.purge_unchecked_learning(integer,uuid)'::regprocedure,
       '{"search_path=pg_catalog, ocr, auth, platform, pg_temp",lock_timeout=500ms}'::text[], true),
      ('ocr.learning_forget_document(uuid)'::regprocedure, '{"search_path=pg_catalog, ocr, pg_temp"}'::text[], false),
      ('ocr.learning_reading_unchecked(uuid,uuid)'::regprocedure, '{"search_path=pg_catalog, ocr, pg_temp"}'::text[], false),
      ('ocr.purge_deleted_reading_corrections(integer)'::regprocedure,
       '{"search_path=pg_catalog, ocr, auth, platform, pg_temp"}'::text[], true),
      ('ocr.record_correction_observations(uuid,jsonb)'::regprocedure,
       '{"search_path=pg_catalog, ocr, auth, platform, pg_temp"}'::text[], true),
      ('ocr.purge_worker_source_document(uuid,integer,text)'::regprocedure,
       '{"search_path=pg_catalog, ocr, ehr, audit, auth, platform, pg_temp"}'::text[], true),
      ('ocr.correction_capture_test_facility()'::regprocedure,
       '{"search_path=pg_catalog, ocr, identity, platform, pg_temp"}'::text[], true),
      ('ocr.reading_box(jsonb)'::regprocedure, '{"search_path=pg_catalog, pg_temp"}'::text[], false),
      ('ocr.reading_document_sensitive(uuid)'::regprocedure, '{"search_path=pg_catalog, ocr, pg_temp"}'::text[], false),
      ('ocr.reading_corrections_append_only()'::regprocedure,
       '{"search_path=pg_catalog, ocr, pg_temp"}'::text[], false),
      ('ocr.reading_corrections_delete_check()'::regprocedure,
       '{"search_path=pg_catalog, ocr, pg_temp"}'::text[], false))
      expected(proc, config, definer) on p.oid = expected.proc
   where p.prosecdef <> expected.definer or p.proconfig is distinct from expected.config or p.proowner <> ocr_owner;
  if mismatch is not null then
    raise exception '0174 function properties differ: %', mismatch;
  end if;
  select string_agg(format('%s to %s', p.oid::regprocedure, coalesce(grantee.rolname, 'PUBLIC')), '; ')
    into mismatch
    from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) privilege
    left join pg_roles grantee on grantee.oid = privilege.grantee
   where p.pronamespace = 'ocr'::regnamespace
     and p.proname in ('record_reading_corrections', 'purge_deleted_reading_corrections', 'reading_box',
       'reading_document_sensitive', 'reading_corrections_append_only', 'reading_corrections_delete_check',
       'record_correction_observations', 'purge_worker_source_document',
       'learning_review_check', 'learning_forget_document', 'learning_reading_unchecked', 'purge_unchecked_learning',
       'correction_capture_test_facility')
     and privilege.privilege_type = 'EXECUTE' and privilege.grantee <> p.proowner
     and (p.proname, coalesce(grantee.rolname, 'PUBLIC')) not in (
       ('record_reading_corrections', 'hid_ocr_runtime'),
       ('correction_capture_test_facility', 'hid_ocr_runtime'),
       ('learning_review_check', 'hid_ocr_runtime'),
       ('purge_unchecked_learning', 'hid_ocr_worker'),
       ('purge_deleted_reading_corrections', 'hid_ocr_worker'),
       ('record_correction_observations', 'hid_ocr_runtime'),
       ('purge_worker_source_document', 'hid_ocr_worker'));
  if mismatch is not null then
    raise exception 'unexpected EXECUTE grants on the 0174 functions: %', mismatch;
  end if;
  if (select count(*) from pg_proc p, aclexplode(p.proacl) privilege
       where p.pronamespace = 'ocr'::regnamespace and privilege.privilege_type = 'EXECUTE'
         and (p.proname, privilege.grantee::regrole::text) in (
           ('record_reading_corrections', 'hid_ocr_runtime'),
           ('correction_capture_test_facility', 'hid_ocr_runtime'),
           ('learning_review_check', 'hid_ocr_runtime'),
           ('purge_unchecked_learning', 'hid_ocr_worker'),
           ('purge_deleted_reading_corrections', 'hid_ocr_worker'),
           ('record_correction_observations', 'hid_ocr_runtime'),
           ('purge_worker_source_document', 'hid_ocr_worker'))) <> 7 then
    raise exception 'the 0174 EXECUTE grants are incomplete';
  end if;
  -- Of the runtime roles, only the OCR API (through hid_ocr_runtime) may record.
  select string_agg(role_row.rolname, ', ') into mismatch
    from pg_roles role_row
   where role_row.rolname like 'hid\_%' and not role_row.rolsuper
     and not pg_has_role(role_row.oid, ocr_owner, 'MEMBER')
     and has_function_privilege(role_row.oid, 'ocr.record_reading_corrections(uuid,jsonb)', 'EXECUTE')
     and role_row.rolname not in ('hid_ocr_runtime', 'hid_ocr_api_runtime');
  if mismatch is not null then
    raise exception 'a runtime role other than the OCR API may record reading corrections: %', mismatch;
  end if;
  if not has_function_privilege('hid_ocr_api_runtime', 'ocr.record_reading_corrections(uuid,jsonb)', 'EXECUTE') then
    raise exception 'hid_ocr_api_runtime must be able to record reading corrections';
  end if;
  select string_agg(format('%s %s', role_row.rolname, privilege), '; ') into mismatch
    from pg_roles role_row
    cross join unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER']) privilege
   where role_row.rolname like 'hid\_%' and not role_row.rolsuper
     and not pg_has_role(role_row.oid, ocr_owner, 'MEMBER')
     and has_table_privilege(role_row.oid, 'ocr.reading_corrections', privilege);
  if mismatch is not null then
    raise exception 'a runtime role has a privilege on ocr.reading_corrections: %', mismatch;
  end if;
  if not exists (select 1 from pg_class c
                  where c.oid = 'ocr.reading_corrections'::regclass and c.relrowsecurity and c.relforcerowsecurity
                    and not exists (select 1 from aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
                                     where a.grantee <> c.relowner)
                    and (select count(*) from pg_policy p where p.polrelid = c.oid) = 1) then
    raise exception 'ocr.reading_corrections must force row-level security, grant nothing and have one owner policy';
  end if;
  -- The policy follows the table's owner; no function body names a migration number.
  if not exists (select 1 from pg_policy p
                  where p.polrelid = 'ocr.reading_corrections'::regclass
                    and pg_get_expr(p.polqual, p.polrelid) like '%relowner%'
                    and pg_get_expr(p.polqual, p.polrelid) = pg_get_expr(p.polwithcheck, p.polrelid)) then
    raise exception 'the 0174 policy must compare the running role with the table''s owner';
  end if;
  select string_agg(p.oid::regprocedure::text, ', ') into mismatch from pg_proc p
   where p.pronamespace = 'ocr'::regnamespace and p.prosrc ~ '\m0[0-9]{3}\M'
     and p.proname in ('record_reading_corrections', 'purge_deleted_reading_corrections', 'reading_box',
       'reading_document_sensitive', 'reading_corrections_append_only', 'reading_corrections_delete_check',
       'record_correction_observations', 'purge_worker_source_document', 'correction_capture_test_facility',
       'learning_review_check', 'learning_forget_document', 'learning_reading_unchecked', 'purge_unchecked_learning');
  if mismatch is not null then
    raise exception 'a function body names a migration number: %', mismatch;
  end if;
  -- No staff or membership id: the only uuid columns are the five record ids.
  select string_agg(column_name, ', ') into mismatch
    from information_schema.columns
   where table_schema = 'ocr' and table_name = 'reading_corrections' and data_type = 'uuid'
     and column_name not in ('id', 'facility_id', 'document_id', 'job_id', 'extraction_id', 'validation_id');
  if mismatch is not null
     or exists (select 1 from information_schema.columns
                 where table_schema = 'ocr' and table_name = 'reading_corrections'
                   and (column_name ~ '(staff|account|membership|reviewer|validated_by|image|crop)'
                        or data_type = 'bytea')) then
    raise exception 'ocr.reading_corrections has a column for a person or an image: %', coalesce(mismatch, 'by name');
  end if;
end $$;

-- Fixtures (triggers and references skipped while they are inserted).
set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  ('d1740000-0000-4000-8000-000000000001', 'Corrections Test Organization', 'corrections-test-organization');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('d1740000-0000-4000-8000-00000000000a', 'd1740000-0000-4000-8000-000000000001', 'Corrections Test Clinic A',
   'CORRECTIONS-A', 'Africa/Lagos', true, 'verified'),
  ('d1740000-0000-4000-8000-00000000000b', 'd1740000-0000-4000-8000-000000000001', 'Corrections Test Clinic B',
   'CORRECTIONS-B', 'Africa/Lagos', true, 'verified');
insert into auth.accounts (id, subject, email, display_name, status) values
  ('d1741000-0000-4000-8000-000000000001', 'staff:corrections-doctor', 'corrections-doctor@example.invalid',
   'Corrections Doctor', 'active'),
  ('d1741000-0000-4000-8000-000000000003', 'staff:corrections-pharmacist', 'corrections-pharmacist@example.invalid',
   'Corrections Pharmacist', 'active'),
  ('d1741000-0000-4000-8000-000000000004', 'workload:corrections-worker', null, 'Corrections Worker', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role) values
  ('d1742000-0000-4000-8000-000000000001', 'd1741000-0000-4000-8000-000000000001', 'Corrections Doctor',
   'corrections-doctor@example.invalid', 'verified', 'doctor'),
  ('d1742000-0000-4000-8000-000000000003', 'd1741000-0000-4000-8000-000000000003', 'Corrections Pharmacist',
   'corrections-pharmacist@example.invalid', 'verified', 'pharmacist');
-- Memberships: doctor at A (1) and B (4); pharmacist at A (3).
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, active)
select ('d1743000-0000-4000-8000-00000000000' || m.n)::uuid, ('d1742000-0000-4000-8000-00000000000' || m.staff)::uuid,
       ('d1741000-0000-4000-8000-00000000000' || m.staff)::uuid, 'd1740000-0000-4000-8000-000000000001',
       ('d1740000-0000-4000-8000-00000000000' || m.facility)::uuid, m.role, m.role, true
  from (values (1, 1, 'a', 'doctor'), (3, 3, 'a', 'pharmacist'), (4, 1, 'b', 'doctor')) m(n, staff, facility, role);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select ('d1744000-0000-4000-8000-00000000000' || m.n)::uuid, ('d1741000-0000-4000-8000-00000000000' || m.staff)::uuid,
       m.role, 'facility', ('d1743000-0000-4000-8000-00000000000' || m.n)::uuid,
       ('d1740000-0000-4000-8000-00000000000' || m.facility)::uuid, 'Synthetic corrections test'
  from (values (1, 1, 'a', 'doctor'), (3, 3, 'a', 'pharmacist'), (4, 1, 'b', 'doctor')) m(n, staff, facility, role);
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason) values
  ('d1744000-0000-4000-8000-000000000009', 'd1741000-0000-4000-8000-000000000004', 'ocr_worker', 'platform',
   'Synthetic corrections worker');
insert into identity.patients (id, hid_code, first_name, last_name, full_name, status) values
  ('d1745000-0000-4000-8000-000000000001', 'HID-CRRTST', 'Amaka', 'Example', 'Test Patient Amaka Example', 'active');
-- Documents, jobs, extractions and validations 1-9 (6 at clinic B).
--   1 a full reading; 2 its validation is 20 minutes old; 3 a sensitive reading; 4 on legal hold, finished 8 days ago;
--   5 claimed for deletion (source_deleting), finished 8 days ago; 6 at clinic B; 7 a rejection; 8 whose reading
--   content is blanked later (the backstop); 9 a sensitive value saved.
insert into ehr.documents (id, patient_id, facility_id, created_by, created_by_membership_id, original_file_name,
  storage_bucket, storage_key, object_version_id, declared_media_type, size_bytes, sha256_hex, status,
  retention_class, legal_hold)
select ('d1746000-0000-4000-8000-00000000000' || n)::uuid, 'd1745000-0000-4000-8000-000000000001',
       case when n = 6 then 'd1740000-0000-4000-8000-00000000000b' else 'd1740000-0000-4000-8000-00000000000a' end::uuid,
       'd1741000-0000-4000-8000-000000000001',
       case when n = 6 then 'd1743000-0000-4000-8000-000000000004' else 'd1743000-0000-4000-8000-000000000001' end::uuid,
       'Fictional corrections scan ' || n || '.pdf', 'synthetic-bucket',
       'clinical/objects/d1746000-0000-4000-8000-00000000000' || n, 'corrections-v' || n, 'application/pdf', 2048,
       repeat(n::text, 64), case when n = 5 then 'source_deleting' else 'uploaded' end, 'clinical_record', n = 4
  from generate_series(1, 9) n;
insert into ocr.jobs (id, facility_id, document_id, patient_id, source_object_version_id, source_sha256_hex,
  idempotency_key, request_sha256, provider, max_attempts, created_by, created_by_membership_id, correlation_id,
  status, attempt_count, completed_at)
select ('d1747000-0000-4000-8000-00000000000' || n)::uuid,
       case when n = 6 then 'd1740000-0000-4000-8000-00000000000b' else 'd1740000-0000-4000-8000-00000000000a' end::uuid,
       ('d1746000-0000-4000-8000-00000000000' || n)::uuid, 'd1745000-0000-4000-8000-000000000001',
       'corrections-v' || n, repeat(n::text, 64), 'corrections-fixture-000' || n, repeat('e', 64),
       'corrections-provider', 3, 'd1741000-0000-4000-8000-000000000001',
       case when n = 6 then 'd1743000-0000-4000-8000-000000000004' else 'd1743000-0000-4000-8000-000000000001' end::uuid,
       'corrections-fixture', case when n = 7 then 'rejected' else 'validated' end, 1,
       clock_timestamp() - case when n in (4, 5) then interval '8 days' else interval '0' end
  from generate_series(1, 9) n;
-- The reading: four items over two pages, page 1 a hard page; line boxes in page fractions.
create temporary table corrections_reading (n integer primary key, payload jsonb, provenance jsonb) on commit drop;
insert into corrections_reading (n, payload, provenance)
select n, jsonb_build_object('contract', 'hid-paper-reading-v2',
  'pages', jsonb_build_array(
    jsonb_build_object('page', 1, 'flagged', true, 'flagReasons', jsonb_build_array('handwriting'), 'lines', jsonb_build_array(
      jsonb_build_object('id', 'p1-l1', 'text', case when n = 3 then 'Tenofovir 300mg od' else 'Fictional Amoxil 50mg tds' end,
        'box', jsonb_build_object('left', 0.1, 'top', 0.2, 'width', 0.5, 'height', 0.03), 'confidence', 0.62,
        'handwritten', true),
      jsonb_build_object('id', 'p1-l2', 'text', 'x 5/7', 'box',
        jsonb_build_object('left', 0.1, 'top', 0.24, 'width', 0.2, 'height', 0.03), 'confidence', 0.7,
        'handwritten', false),
      jsonb_build_object('id', 'p1-l3', 'text', 'Hb 11.2 g/dl', 'box',
        jsonb_build_object('left', 0.12, 'top', 0.4, 'width', 0.3, 'height', 0.03), 'confidence', 0.9,
        'handwritten', false),
      jsonb_build_object('id', 'p1-l4', 'text', 'Review in clinic', 'box', null, 'confidence', 0.95,
        'handwritten', false))),
    jsonb_build_object('page', 2, 'flagged', false, 'flagReasons', '[]'::jsonb, 'lines', jsonb_build_array(
      jsonb_build_object('id', 'p2-l1', 'text', 'BP 120/80', 'box',
        jsonb_build_object('left', 0.3333333333, 'top', 0.1, 'width', 0.2, 'height', 0.05), 'confidence', 0.5,
        'handwritten', true)))),
  'identity', jsonb_build_object('nameAsWritten', 'Fictional Amaka Example', 'lineIds', '[]'::jsonb, 'box', null),
  'items', jsonb_build_array(
    jsonb_build_object('id', 'it-0000000000000a01', 'kind', 'medicine',
      'asWritten', case when n = 3 then 'Tenofovir 300mg od' else 'Fictional Amoxil 50mg tds' end,
      'plain', 'Amoxil 50 mg three times a day', 'dateAsWritten', null, 'page', 1,
      'lineIds', jsonb_build_array('p1-l1', 'p1-l2'),
      'box', jsonb_build_object('left', 0.1, 'top', 0.2, 'width', 0.5, 'height', 0.07),
      'confidence', 'check_carefully', 'checkReasons', jsonb_build_array('strength_mismatch',
        'low_ocr_confidence_handwritten', 'Not A Code'), 'checkReason', 'A dose on the paper does not match.',
      'readBy', 'reread', 'prescription', null,
      'fields', jsonb_build_object('name', case when n = 3 then 'Tenofovir' else 'Amoxil' end, 'strength', '50mg',
        'form', null, 'route', null, 'frequency', 'tds', 'duration', null, 'status', 'current')),
    jsonb_build_object('id', 'it-0000000000000a02', 'kind', 'lab_result', 'asWritten', 'Hb 11.2 g/dl',
      'plain', 'Haemoglobin 11.2 g/dL', 'dateAsWritten', null, 'page', 1, 'lineIds', jsonb_build_array('p1-l3'),
      'box', jsonb_build_object('left', 0.12, 'top', 0.4, 'width', 0.3, 'height', 0.03), 'confidence', 'clear',
      'checkReasons', '[]'::jsonb, 'checkReason', null, 'readBy', 'first_pass', 'prescription', null,
      'fields', jsonb_build_object('test', 'Hb', 'value', '11.2', 'unit', 'g/dl', 'referenceRange', null,
        'flag', null)),
    jsonb_build_object('id', 'it-0000000000000a03', 'kind', 'note', 'asWritten', 'Review in clinic',
      'plain', 'Review in clinic', 'dateAsWritten', null, 'page', 1, 'lineIds', jsonb_build_array('p1-l4'),
      'box', jsonb_build_object('left', 0.1, 'top', 0.6, 'width', 0.4, 'height', 0.03), 'confidence', 'clear',
      'checkReasons', '[]'::jsonb, 'checkReason', null, 'readBy', 'first_pass', 'prescription', null,
      'fields', jsonb_build_object('text', 'Review in clinic')),
    jsonb_build_object('id', 'it-0000000000000a04', 'kind', 'vital', 'asWritten', 'BP 120/80',
      'plain', 'Blood pressure 120/80', 'dateAsWritten', null, 'page', 2, 'lineIds', jsonb_build_array('p2-l1'),
      'box', jsonb_build_object('left', 0.3, 'top', 0.1, 'width', 0.2, 'height', 2), 'confidence', 'clear',
      'checkReasons', '[]'::jsonb, 'checkReason', null, 'readBy', 'first_pass', 'prescription', null,
      'fields', jsonb_build_object('measure', 'blood_pressure', 'value', '120/80', 'unit', null))),
  'reading', jsonb_build_object('status', 'read', 'itemCount', 4, 'promptVersion', 'hid-paper-reading-prompt-13')),
  jsonb_build_object('processingContract', 'hid-textract-v2', 'pageCount', 2, 'reading', jsonb_build_object(
    'promptVersion', 'hid-paper-reading-prompt-13', 'listVersion', '0123456789abcdef',
    'schemaVersion', 'hid-paper-reading-schema-2', 'firstPassModel', 'fictional-model-a',
    'rereadModel', 'fictional-model-b', 'imagePromptVersion', null,
    'hardPagePromptVersion', E'Not\na code', 'hardPages', jsonb_build_array(1), 'requests', 3))
  from generate_series(1, 9) n;
insert into ocr.extractions (id, job_id, facility_id, document_id, patient_id, extraction_version, attempt_no,
  provider, provider_model, provider_result_key, content_sha256, source_object_version_id, source_sha256_hex,
  raw_text, structured_payload, confidence, provenance)
select ('d1748000-0000-4000-8000-00000000000' || r.n)::uuid, ('d1747000-0000-4000-8000-00000000000' || r.n)::uuid,
       case when r.n = 6 then 'd1740000-0000-4000-8000-00000000000b' else 'd1740000-0000-4000-8000-00000000000a' end::uuid,
       ('d1746000-0000-4000-8000-00000000000' || r.n)::uuid, 'd1745000-0000-4000-8000-000000000001', 1, 1,
       'corrections-provider', 'synthetic-model', 'corrections-result-' || r.n, repeat('a', 64),
       'corrections-v' || r.n, repeat(r.n::text, 64), 'Fictional reading line', r.payload, 0.8, r.provenance
  from corrections_reading r;
-- The corrections the website sent (reviewPayload.ts shape), with cases to ignore.
create temporary table corrections_sent (n integer primary key, corrections jsonb) on commit drop;
insert into corrections_sent (n, corrections)
select n, jsonb_build_array(
  jsonb_build_object('itemId', 'it-0000000000000a01', 'kind', 'medicine', 'page', 1, 'field', 'strengthText',
    'oldValue', '50mg', 'newValue', '500mg', 'fields', jsonb_build_array('strength'), 'changeReason', 'misread'),
  jsonb_build_object('itemId', 'it-0000000000000a01', 'kind', 'medicine', 'page', 1, 'field', 'frequencyText',
    'oldValue', 'tds', 'newValue', case when n = 9 then 'Pulmonary Koch''s, on treatment' else 'bd' end,
    'fields', jsonb_build_array('frequency')),
  jsonb_build_object('itemId', 'it-0000000000000a01', 'field', 'strengthText', 'oldValue', 'again',
    'newValue', 'again'),
  jsonb_build_object('itemId', 'it-0000000000000a01', 'kind', 'medicine', 'page', 1, 'field', 'medicationText',
    'oldValue', 'Amoxil 50 mg three times a day', 'newValue', 'Amoxicillin', 'fields', jsonb_build_array('name')),
  jsonb_build_object('itemId', 'it-0000000000000a01', 'kind', 'medicine', 'page', 1, 'field', 'doseText',
    'oldValue', '', 'newValue', '1 tab'),
  jsonb_build_object('itemId', 'it-0000000000000a02', 'kind', 'lab_result', 'page', 1, 'field', 'result',
    'oldValue', '11.2 g/dl', 'newValue', '12.2 g/dL', 'fields', jsonb_build_array('value'),
    'changeReason', 'clinical_update'),
  jsonb_build_object('itemId', 'it-0000000000000a03', 'kind', 'note', 'page', 1, 'field', 'reading',
    'oldValue', 'Review in clinic', 'newValue', 'Fictional ' || repeat('x', 600)),
  jsonb_build_object('itemId', 'it-0000000000000a04', 'kind', 'vital', 'page', 2, 'field', 'reading',
    'oldValue', 'BP 120/80', 'newValue', 'BP 130/80', 'staffId', 'd1741000-0000-4000-8000-000000000001',
    'membershipId', 'd1743000-0000-4000-8000-000000000001'),
  jsonb_build_object('itemId', 'it-00000000000000ff', 'field', 'reading', 'oldValue', 'Not on the reading',
    'newValue', 'Still not'),
  jsonb_build_object('itemId', 'it-0000000000000a02', 'field', 'medicationText', 'oldValue', 'Hb',
    'newValue', 'Amoxil'),
  jsonb_build_object('field', 'reading', 'oldValue', 'No item id', 'newValue', 'None'),
  to_jsonb('Fictional loose string'::text))
  from generate_series(1, 9) n;
-- Validations: V1 the doctor's at A now; V2 20 minutes ago; V3-V5, V8, V9 now at A; V6 the doctor's at B now;
-- V7 a rejection.
insert into ocr.validations (id, job_id, facility_id, extraction_id, validation_version, validated_payload,
  corrections, reason, validated_by, validated_by_membership_id, disposition, target_domain, candidate_type,
  accepted_fields, rejected_fields, provenance, idempotency_key, request_sha256, created_at)
select ('d1749000-0000-4000-8000-00000000000' || v.n)::uuid, ('d1747000-0000-4000-8000-00000000000' || v.n)::uuid,
       ('d1740000-0000-4000-8000-00000000000' || v.facility)::uuid,
       ('d1748000-0000-4000-8000-00000000000' || v.n)::uuid, 1, '{"note":"Fictional"}'::jsonb, sent.corrections,
       'Reviewer checked the fictional page', 'd1741000-0000-4000-8000-000000000001',
       ('d1743000-0000-4000-8000-00000000000' || v.membership)::uuid, v.disposition, 'EHR', 'clinical_note',
       '{"note":"Fictional"}'::jsonb, '[]'::jsonb, '{"source":"human_review"}'::jsonb,
       'corrections-validation-' || v.n || 'xxxxx', repeat('b', 64), date_trunc('milliseconds', clock_timestamp()) - v.age
  from (values (1, 'a', 1, 'validated', interval '0'), (2, 'a', 1, 'validated', interval '20 minutes'),
               (3, 'a', 1, 'validated', interval '0'), (4, 'a', 1, 'validated', interval '0'),
               (5, 'a', 1, 'validated', interval '0'), (6, 'b', 4, 'validated', interval '0'),
               (7, 'a', 1, 'rejected', interval '0'), (8, 'a', 1, 'validated', interval '0'),
               (9, 'a', 1, 'validated', interval '0'))
       v(n, facility, membership, disposition, age)
  join corrections_sent sent on sent.n = v.n;
set local session_replication_role = origin;

create temporary table corrections_cases (seq serial, name text, expected text, actual text) on commit drop;
grant insert, select on corrections_cases to public;
grant usage on sequence corrections_cases_seq_seq to public;
create function pg_temp.corrections_try(case_name text, statement text, expected text) returns void
language plpgsql as $$
declare
  outcome text := 'ok';
begin
  begin
    execute statement;
  exception when others then
    outcome := sqlstate;
  end;
  insert into corrections_cases (name, expected, actual) values (case_name, expected, outcome);
end $$;
create function pg_temp.corrections_check(case_name text, ok boolean) returns void language plpgsql as $$
begin
  insert into corrections_cases (name, expected, actual) values (case_name, 'true', coalesce(ok, false)::text);
end $$;
create function pg_temp.as_staff(subject text, facility text, membership text) returns void language sql as $$
  select set_config('app.actor_subject', subject, true), set_config('app.facility_id', facility, true),
    set_config('app.membership_id', membership, true), set_config('app.correlation_id', 'corrections-suite-staff', true),
    set_config('app.purpose_of_use', 'healthcare-operations', true);
$$;
create function pg_temp.as_worker(subject text) returns void language sql as $$
  select set_config('app.actor_subject', subject, true), set_config('app.facility_id', '', true),
    set_config('app.membership_id', '', true), set_config('app.correlation_id', 'corrections-suite-worker', true);
$$;
grant execute on function pg_temp.corrections_try(text, text, text), pg_temp.corrections_check(text, boolean),
  pg_temp.as_staff(text, text, text), pg_temp.as_worker(text) to public;

-- 0. An owner that row-level security limits (should-fix 3 of the review of 2026-12-27): the suite's own where it is
-- one, else a role made here that the functions and the table are lent to, with the privileges they use. Everything
-- in the block is undone; what it found is kept in its variables.
do $$
declare
  owner_role name := (select pg_get_userbyid(relowner) from pg_class where oid = 'ocr.jobs'::regclass);
  owner_bypasses boolean := (select rolsuper or rolbypassrls from pg_roles where rolname = owner_role);
  recorded text;
  purged text;
  swept text;
  swept_empty text;
  swept_blank integer;
begin
  begin
    if owner_bypasses then
      create role ocr_0174_suite_owner nologin nosuperuser nobypassrls noinherit;
      grant usage, create on schema ocr to ocr_0174_suite_owner;
      grant usage on schema ehr, audit, auth, platform, identity, public to ocr_0174_suite_owner;
      grant execute on all functions in schema ocr, ehr, auth, platform, identity, public to ocr_0174_suite_owner;
      -- (What the policies of ehr.documents read, too.)
      grant select on all tables in schema ehr, auth, identity to ocr_0174_suite_owner;
      grant select on ocr.patient_confirmations to ocr_0174_suite_owner;
      grant select, update on ocr.jobs, ocr.validations, ocr.extractions, ehr.documents to ocr_0174_suite_owner;
      alter table ocr.reading_corrections owner to ocr_0174_suite_owner;
      alter table ocr.learning_checked_reviews owner to ocr_0174_suite_owner;
      alter function ocr.record_reading_corrections(uuid,jsonb) owner to ocr_0174_suite_owner;
      alter function ocr.purge_deleted_reading_corrections(integer) owner to ocr_0174_suite_owner;
      alter function ocr.purge_worker_source_document(uuid,integer,text) owner to ocr_0174_suite_owner;
      raise notice 'ocr-reading-corrections: lent to ocr_0174_suite_owner for the owner cases (owner % bypasses RLS)', owner_role;
    else
      raise notice 'ocr-reading-corrections: the owner cases run under the owner % itself', owner_role;
    end if;
    -- (Its document was checked before.)
    set local session_replication_role = replica;
    insert into ocr.learning_checked_reviews (validation_id, facility_id, document_id)
    values ('d1749000-0000-4000-8000-000000000001', 'd1740000-0000-4000-8000-00000000000a',
      'd1746000-0000-4000-8000-000000000001');
    set local session_replication_role = origin;
    set local role hid_ocr_api_runtime;
    perform pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
      'd1743000-0000-4000-8000-000000000001');
    begin
      perform ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', '[]');
      recorded := 'ok';
    exception when others then recorded := sqlstate || ' ' || sqlerrm;
    end;
    reset role;
    set local role hid_ocr_worker;
    perform pg_temp.as_worker('workload:corrections-worker');
    begin
      perform * from ocr.purge_worker_source_document('d1746000-0000-4000-8000-000000000005', 2, 'corrections-suite-owner');
      purged := 'ok';
    exception when others then purged := sqlstate || ' ' || sqlerrm;
    end;
    begin
      swept_empty := ocr.purge_deleted_reading_corrections(10)::text;
    exception when others then swept_empty := sqlstate;
    end;
    reset role;
    -- Rows saved while the owner still bypassed: one whose reading content is deleted (8), one whose is kept (1).
    set local session_replication_role = replica;
    update ocr.extractions set structured_payload = '{}'::jsonb where id = 'd1748000-0000-4000-8000-000000000008';
    insert into ocr.reading_corrections (facility_id, document_id, job_id, extraction_id, validation_id, item_id,
      item_kind, field, saved_value_checked, created_at)
    select 'd1740000-0000-4000-8000-00000000000a', ('d1746000-0000-4000-8000-00000000000' || n)::uuid,
           ('d1747000-0000-4000-8000-00000000000' || n)::uuid, ('d1748000-0000-4000-8000-00000000000' || n)::uuid,
           ('d1749000-0000-4000-8000-00000000000' || n)::uuid, 'it-0000000000000a01', 'medicine', 'strengthText',
           false, clock_timestamp()
      from unnest(array[1, 8]) n;
    set local session_replication_role = origin;
    set local role hid_ocr_worker;
    swept_blank := ocr.purge_deleted_reading_corrections(10);
    begin
      perform ocr.purge_deleted_reading_corrections(10);
      swept := 'ok';
    exception when others then swept := sqlstate || ' ' || sqlerrm;
    end;
    reset role;
    raise exception using errcode = 'ZZ174', message = 'undo the owner cases';
  exception when sqlstate 'ZZ174' then null;
  end;
  perform pg_temp.corrections_check('an owner RLS limits: nothing is saved, and it says why',
    recorded like '55000 %does not bypass row-level security%');
  perform pg_temp.corrections_check('an owner RLS limits: the source purge says why it finds no document',
    purged like '55000 %does not bypass row-level security%');
  perform pg_temp.corrections_check('an owner RLS limits: the backstop with no row answers 0', swept_empty = '0');
  perform pg_temp.corrections_check('an owner RLS limits: the backstop still deletes a row whose content is deleted',
    swept_blank = 1);
  perform pg_temp.corrections_check('an owner RLS limits: a row left that no deletion reaches is refused loudly',
    swept like '55000 %does not bypass row-level security%');
  -- The rest runs under an owner that bypasses row-level security, as the 7-day deletion needs.
  if not owner_bypasses then
    execute format('alter role %I bypassrls', owner_role);
    raise notice 'ocr-reading-corrections: % bypasses row-level security until the ROLLBACK', owner_role;
  end if;
end $$;
select pg_temp.corrections_check('the owner cases left nothing behind',
  not exists (select 1 from ocr.reading_corrections)
  and not exists (select 1 from pg_roles where rolname = 'ocr_0174_suite_owner'));

-- 1. The OCR API records.
set local role hid_ocr_api_runtime;
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000001');
select pg_temp.corrections_try('V1 before anybody checked it: no correction is recorded',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', '[]')$q$, '55000');
select pg_temp.corrections_try('nor an observation',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-000000000001', '[]')$q$, '55000');
select pg_temp.corrections_try('nor a showing',
  $q$select ocr.learning_after_validation('d1749000-0000-4000-8000-000000000001', '[]')$q$, '55000');
select pg_temp.corrections_check('V1, V4, V5 and V8 are found ordinary, V1 twice over; so is V7, a rejection',
  ocr.learning_review_check('d1749000-0000-4000-8000-000000000001', true)
  and ocr.learning_review_check('d1749000-0000-4000-8000-000000000001', true)
  and ocr.learning_review_check('d1749000-0000-4000-8000-000000000004', true)
  and ocr.learning_review_check('d1749000-0000-4000-8000-000000000005', true)
  and ocr.learning_review_check('d1749000-0000-4000-8000-000000000008', true)
  and ocr.learning_review_check('d1749000-0000-4000-8000-000000000007', true));
select pg_temp.corrections_check('V3 (a sensitive reading) and V9 (a sensitive value saved) are not, whatever ocr-api says',
  not ocr.learning_review_check('d1749000-0000-4000-8000-000000000003', true)
  and not ocr.learning_review_check('d1749000-0000-4000-8000-000000000009', true));
select pg_temp.corrections_try('V2, older than 10 minutes, may not be checked',
  $q$select ocr.learning_review_check('d1749000-0000-4000-8000-000000000002', true)$q$, 'P0002');
select pg_temp.corrections_try('nor clinic B''s V6 from A',
  $q$select ocr.learning_review_check('d1749000-0000-4000-8000-000000000006', false)$q$, 'P0002');
select pg_temp.corrections_try('nor an unknown review',
  $q$select ocr.learning_review_check(gen_random_uuid(), true)$q$, 'P0002');
select pg_temp.corrections_try('nor a NULL one', $q$select ocr.learning_review_check(null, true)$q$, '42501');
select pg_temp.corrections_try('the OCR API reads no mark', $q$select count(*) from ocr.learning_checked_reviews$q$, '42501');
select pg_temp.corrections_try('nor runs the sweep', $q$select * from ocr.purge_unchecked_learning(10, null)$q$, '42501');
select pg_temp.corrections_check('V1: six corrected fields recorded, the note and the rest ignored',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', '[]') = 6);
select pg_temp.corrections_check('a replay of V1 adds nothing',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', '[]') = 0);
select pg_temp.corrections_try('a sensitive reading (V3) records nothing',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000003', '[]')$q$, '55000');
select pg_temp.corrections_try('a sensitive value saved (V9) records nothing',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000009', '[]')$q$, '55000');
select pg_temp.corrections_check('V4 (legal hold) records its six',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000004', '[]') = 6);
select pg_temp.corrections_check('V5 (claimed for deletion) records its six',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000005', '[]') = 6);
select pg_temp.corrections_check('V8 records its six, the name only spelled another way',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000008',
    '[{"itemId":"it-0000000000000a01","field":"medicationText"},{"itemId":"it-00000000000000ff","field":"reading"}]') = 6);
select pg_temp.corrections_try('D8: respelled fields: ' || bad.name,
  format('select ocr.record_reading_corrections(%L, %s)', 'd1749000-0000-4000-8000-000000000008', bad.value), '22023')
  from (values ('NULL', 'null'), ('an object', $q$'{}'$q$), ('a text entry', $q$'["it-0000000000000a01"]'$q$),
    ('an entry without its field', $q$'[{"itemId":"it-0000000000000a01"}]'$q$),
    ('an entry with a key of its own', $q$'[{"itemId":"it-0000000000000a01","field":"medicationText","value":"x"}]'$q$),
    ('a field that is a number', $q$'[{"itemId":"it-0000000000000a01","field":5}]'$q$),
    ('1001 of them', $q$(select jsonb_agg(jsonb_build_object('itemId', 'it-0000000000000a01', 'field', 'x')) from generate_series(1, 1001))$q$)) bad(name, value);
select pg_temp.corrections_try('V2 is older than 10 minutes',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000002', '[]')$q$, 'P0002');
select pg_temp.corrections_try('V7 is a rejection',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000007', '[]')$q$, 'P0002');
select pg_temp.corrections_try('V6 is clinic B''s validation',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000006', '[]')$q$, 'P0002');
select pg_temp.corrections_try('an unknown validation',
  $q$select ocr.record_reading_corrections(gen_random_uuid(), '[]')$q$, 'P0002');
select pg_temp.corrections_try('a NULL validation',
  $q$select ocr.record_reading_corrections(null, '[]')$q$, '42501');
-- No direct table access.
select pg_temp.corrections_try('the OCR API reads no row', $q$select count(*) from ocr.reading_corrections$q$, '42501');
select pg_temp.corrections_try('the OCR API inserts no row',
  $q$insert into ocr.reading_corrections (facility_id, document_id, job_id, extraction_id, validation_id, item_id,
       item_kind, field, created_at)
     values ('d1740000-0000-4000-8000-00000000000a', gen_random_uuid(), gen_random_uuid(), gen_random_uuid(),
       gen_random_uuid(), 'it-0000000000000a01', 'medicine', 'reading', now())$q$, '42501');
select pg_temp.corrections_try('the OCR API updates no row',
  $q$update ocr.reading_corrections set value_saved = 'x'$q$, '42501');
select pg_temp.corrections_try('the OCR API deletes no row', $q$delete from ocr.reading_corrections$q$, '42501');
select pg_temp.corrections_try('the OCR API cannot run the backstop',
  $q$select ocr.purge_deleted_reading_corrections(10)$q$, '42501');
-- The doctor at clinic B records V6 there, not V1.
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000b',
  'd1743000-0000-4000-8000-000000000004');
select pg_temp.corrections_check('the doctor at B records V6',
  ocr.learning_review_check('d1749000-0000-4000-8000-000000000006', true)
  and ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000006', '[]') = 6);
select pg_temp.corrections_try('the doctor at B cannot record clinic A''s V1',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', '[]')$q$, 'P0002');
-- The pharmacist's membership has no ocr.validation.write.
select pg_temp.as_staff('staff:corrections-pharmacist', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000003');
select pg_temp.corrections_try('the pharmacist may check no review',
  $q$select ocr.learning_review_check('d1749000-0000-4000-8000-000000000001', false)$q$, '42501');
select pg_temp.corrections_try('the pharmacist lacks ocr.validation.write',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', '[]')$q$, '42501');
reset role;
-- The worker and the other runtimes may not record.
set local role hid_ocr_worker;
select pg_temp.as_worker('workload:corrections-worker');
select pg_temp.corrections_try('the worker cannot check a review',
  $q$select ocr.learning_review_check('d1749000-0000-4000-8000-000000000001', false)$q$, '42501');
select pg_temp.corrections_try('the worker cannot record',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', '[]')$q$, '42501');
select pg_temp.corrections_try('the worker reads no row', $q$select count(*) from ocr.reading_corrections$q$, '42501');
reset role;
set local role hid_ehr_api_runtime;
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000001');
select pg_temp.corrections_try('the EHR API cannot record',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', '[]')$q$, '42501');
reset role;

-- 2. What was stored (as the suite's superuser, which row-level security does not limit).
do $$
declare
  validation_time timestamptz := (select created_at from ocr.validations
                                   where id = 'd1749000-0000-4000-8000-000000000001');
  strength record;
begin
  select * into strength from ocr.reading_corrections
   where validation_id = 'd1749000-0000-4000-8000-000000000001' and item_id = 'it-0000000000000a01'
     and field = 'strengthText';
  perform pg_temp.corrections_check('V1 rows: one per item and field, the ignored ones absent',
    (select array_agg(item_id || ':' || field order by item_id, field) from ocr.reading_corrections
      where validation_id = 'd1749000-0000-4000-8000-000000000001')
    = array['it-0000000000000a01:doseText', 'it-0000000000000a01:frequencyText',
            'it-0000000000000a01:medicationText', 'it-0000000000000a01:strengthText', 'it-0000000000000a02:result',
            'it-0000000000000a04:reading']);
  perform pg_temp.corrections_check('the ids are the validation''s, its job''s, extraction''s and document''s',
    strength.facility_id = 'd1740000-0000-4000-8000-00000000000a'
    and strength.document_id = 'd1746000-0000-4000-8000-000000000001'
    and strength.job_id = 'd1747000-0000-4000-8000-000000000001'
    and strength.extraction_id = 'd1748000-0000-4000-8000-000000000001');
  perform pg_temp.corrections_check('the first correction of a field is kept (a repeated field adds nothing)',
    strength.value_read = '50mg' and strength.value_saved = '500mg' and not strength.saved_value_checked);
  perform pg_temp.corrections_check('kind, page, reason and the reading''s flags',
    strength.item_kind = 'medicine' and strength.page = 1 and strength.change_reason = 'misread'
    and strength.reading_confidence = 'check_carefully' and strength.read_by = 'reread'
    and strength.check_reasons = array['strength_mismatch', 'low_ocr_confidence_handwritten']
    and strength.source_handwritten and strength.hard_page);
  perform pg_temp.corrections_check('the item box and both cited line boxes, in order, page fractions only',
    strength.item_box = '{"left":0.1,"top":0.2,"width":0.5,"height":0.07}'::jsonb
    and strength.line_boxes = '[{"left":0.1,"top":0.2,"width":0.5,"height":0.03},
                                {"left":0.1,"top":0.24,"width":0.2,"height":0.03}]'::jsonb);
  perform pg_temp.corrections_check('the reader versions from the provenance, codes only',
    strength.reader_versions = '{"processingContract":"hid-textract-v2","promptVersion":"hid-paper-reading-prompt-13",
      "listVersion":"0123456789abcdef","schemaVersion":"hid-paper-reading-schema-2",
      "firstPassModel":"fictional-model-a","rereadModel":"fictional-model-b"}'::jsonb);
  perform pg_temp.corrections_check('created_at is the validation''s', strength.created_at = validation_time);
  perform pg_temp.corrections_check('the name read is the reader''s field, not the summary the browser sent',
    (select value_read = 'Amoxil' and value_saved = 'Amoxicillin' from ocr.reading_corrections
      where validation_id = 'd1749000-0000-4000-8000-000000000001' and item_id = 'it-0000000000000a01'
        and field = 'medicationText'));
  perform pg_temp.corrections_check('a Dose correction is kept with no value read (the reader reads no dose)',
    (select value_read is null and value_saved = '1 tab' and change_reason = 'misread' from ocr.reading_corrections
      where validation_id = 'd1749000-0000-4000-8000-000000000001' and item_id = 'it-0000000000000a01'
        and field = 'doseText'));
  perform pg_temp.corrections_check('a reading correction''s value read is the item''s plain reading',
    (select value_read = 'Blood pressure 120/80' and value_saved = 'BP 130/80' from ocr.reading_corrections
      where validation_id = 'd1749000-0000-4000-8000-000000000001' and item_id = 'it-0000000000000a04'));
  perform pg_temp.corrections_check('the item''s change reason applies to each of its fields',
    (select change_reason = 'misread' from ocr.reading_corrections
      where validation_id = 'd1749000-0000-4000-8000-000000000001' and item_id = 'it-0000000000000a01'
        and field = 'frequencyText'));
  perform pg_temp.corrections_check('a lab result: its own reason, first pass, not handwritten',
    (select change_reason = 'clinical_update' and read_by = 'first_pass' and reading_confidence = 'clear'
            and check_reasons = '{}'::text[] and not source_handwritten and hard_page
            and value_read = '11.2 g/dl' and value_saved = '12.2 g/dL'
       from ocr.reading_corrections
      where validation_id = 'd1749000-0000-4000-8000-000000000001' and item_id = 'it-0000000000000a02'));
  perform pg_temp.corrections_check('B2: misread is true for that reason alone: not for a paper out of date, nor with no reason',
    (select bool_and(misread = (item_id = 'it-0000000000000a01'))
            and count(*) filter (where item_id = 'it-0000000000000a02' and change_reason = 'clinical_update') = 1
            and count(*) filter (where item_id = 'it-0000000000000a04' and change_reason is null) = 1
       from ocr.reading_corrections where validation_id = 'd1749000-0000-4000-8000-000000000001'));
  perform pg_temp.corrections_check('D8: a value only spelled another way is no mistake of the reader''s, whatever the reason says',
    (select bool_and(respelled = (field = 'medicationText') and misread = (change_reason = 'misread' and field <> 'medicationText'))
            and count(*) filter (where field = 'medicationText' and change_reason = 'misread') = 1 and count(*) = 6
       from (select field, respelled, misread, coalesce(change_reason, '') as change_reason from ocr.reading_corrections
              where validation_id = 'd1749000-0000-4000-8000-000000000008') row));
  perform pg_temp.corrections_check('no note is recorded, for any validation',
    not exists (select 1 from ocr.reading_corrections where item_kind = 'note' or item_id = 'it-0000000000000a03'));
  perform pg_temp.corrections_check('page 2 is not a hard page; a box outside the page is not kept',
    (select page = 2 and hard_page = false and source_handwritten and item_box is null
            and line_boxes = '[{"left":0.333333,"top":0.1,"width":0.2,"height":0.05}]'::jsonb
       from ocr.reading_corrections
      where validation_id = 'd1749000-0000-4000-8000-000000000001' and item_id = 'it-0000000000000a04'));
  perform pg_temp.corrections_check('no row holds a staff or membership id, even one the browser sent',
    not exists (select 1 from ocr.reading_corrections correction
                 where to_jsonb(correction)::text ~ '(d1741000|d1743000)-0000-4000-8000-'));
  perform pg_temp.corrections_check('nothing for the sensitive reading, the sensitive value or refused validations',
    not exists (select 1 from ocr.reading_corrections where validation_id in ('d1749000-0000-4000-8000-000000000002',
      'd1749000-0000-4000-8000-000000000003', 'd1749000-0000-4000-8000-000000000007',
      'd1749000-0000-4000-8000-000000000009')));
  perform pg_temp.corrections_check('V6 recorded at clinic B',
    (select count(*) = 6 and bool_and(facility_id = 'd1740000-0000-4000-8000-00000000000b')
       from ocr.reading_corrections where validation_id = 'd1749000-0000-4000-8000-000000000006'));
end $$;

-- The table itself refuses a note (as its owner's superuser, past the record command).
set local session_replication_role = replica;
select pg_temp.corrections_try('a note row is refused by the table',
  $q$insert into ocr.reading_corrections (facility_id, document_id, job_id, extraction_id, validation_id, item_id,
       item_kind, field, saved_value_checked, created_at)
     values ('d1740000-0000-4000-8000-00000000000a', gen_random_uuid(), gen_random_uuid(), gen_random_uuid(),
       gen_random_uuid(), 'it-0000000000000a03', 'note', 'reading', false, now())$q$, '23514');
set local session_replication_role = origin;

-- 3. Append-only (as the suite's superuser: not the OCR functions' owner where the owner is another role, and
-- the reading content of these rows is kept either way).
select pg_temp.corrections_try('an update is refused',
  $q$update ocr.reading_corrections set value_saved = 'changed'
      where validation_id = 'd1749000-0000-4000-8000-000000000001'$q$, '55000');
select pg_temp.corrections_try('a delete of a row whose reading content is kept is refused',
  $q$delete from ocr.reading_corrections where validation_id = 'd1749000-0000-4000-8000-000000000001'$q$, '55000');
select pg_temp.corrections_try('truncate is refused', $q$truncate ocr.reading_corrections$q$, '55000');
do $$
declare
  owner_role name := (select pg_get_userbyid(relowner) from pg_class where oid = 'ocr.reading_corrections'::regclass);
begin
  execute format('set local role %I', owner_role);
  perform pg_temp.corrections_try('the owner may not delete a row whose reading content is kept',
    $q$delete from ocr.reading_corrections where validation_id = 'd1749000-0000-4000-8000-000000000001'$q$, '55000');
  perform pg_temp.corrections_try('the owner may not update a row',
    $q$update ocr.reading_corrections set page = 2 where validation_id = 'd1749000-0000-4000-8000-000000000001'$q$,
    '55000');
  reset role;
end $$;

-- 4. The 0112 purge deletes a document's rows with its content.
set local role hid_ocr_worker;
select pg_temp.as_worker('workload:corrections-worker');
do $$
declare
  purge record;
begin
  select * into purge from ocr.purge_worker_source_document('d1746000-0000-4000-8000-000000000005', 2,
    'corrections-suite-purge');
  perform pg_temp.corrections_check('the purge of 5 answers as 0112 (deleted, one extraction, one validation)',
    purge.outcome = 'deleted' and purge.extractions = 1 and purge.validations = 1 and purge.confirmations = 0);
  select * into purge from ocr.purge_worker_source_document('d1746000-0000-4000-8000-000000000005', 0,
    'corrections-suite-purge-2');
  perform pg_temp.corrections_check('a second purge of 5 changes nothing',
    purge.outcome = 'already_deleted' and purge.extractions = 0 and purge.validations = 0
    and purge.confirmations = 0);
  perform pg_temp.corrections_check('the legal-hold document 4 is not due, so it is not claimed',
    (select outcome = 'not_due' from ocr.claim_worker_source_deletion('d1746000-0000-4000-8000-000000000004',
       'corrections-suite-claim')));
end $$;
reset role;
do $$
begin
  perform pg_temp.corrections_check('the purge deleted document 5''s rows, and only those',
    not exists (select 1 from ocr.reading_corrections where document_id = 'd1746000-0000-4000-8000-000000000005')
    and (select count(*) from ocr.reading_corrections) = 24);
  perform pg_temp.corrections_check('one audit row, with the count of rows deleted (ids and counts only)',
    (select count(*) = 1 and bool_and(details ->> 'readingCorrectionsDeleted' = '6'
            and details ->> 'extractionsBlanked' = '1' and details ->> 'objectVersionsDeleted' = '2'
            and position('Fictional' in details::text) = 0 and position('mg' in details::text) = 0)
       from audit.events where action = 'ocr.source.deleted_after_7d'
        and resource_id = 'd1746000-0000-4000-8000-000000000005'));
  perform pg_temp.corrections_check('and the marks of its one checked review',
    not exists (select 1 from ocr.learning_checked_reviews where document_id = 'd1746000-0000-4000-8000-000000000005')
    and exists (select 1 from ocr.learning_checked_reviews where document_id = 'd1746000-0000-4000-8000-000000000001'));
  perform pg_temp.corrections_check('document 5''s reading is blanked',
    (select structured_payload = '{}'::jsonb from ocr.extractions where id = 'd1748000-0000-4000-8000-000000000005'));
end $$;

-- 5. The worker's backstop: rows whose reading content is already deleted (8, blanked here as an older purge
-- would have left it), never the others (1, 6, and 4 on legal hold).
set local session_replication_role = replica;
update ocr.extractions set raw_text = null, structured_payload = '{}'::jsonb
 where id = 'd1748000-0000-4000-8000-000000000008';
set local session_replication_role = origin;
set local role hid_ocr_worker;
select pg_temp.as_worker('workload:corrections-worker');
select pg_temp.corrections_check('the backstop honours its limit', ocr.purge_deleted_reading_corrections(2) = 2);
select pg_temp.corrections_check('then deletes the rest of document 8''s rows',
  ocr.purge_deleted_reading_corrections(100) = 4);
select pg_temp.corrections_check('and then finds nothing more', ocr.purge_deleted_reading_corrections(100) = 0);
select pg_temp.corrections_try('a backstop limit of 0', $q$select ocr.purge_deleted_reading_corrections(0)$q$, '22023');
select pg_temp.corrections_try('a NULL backstop limit',
  $q$select ocr.purge_deleted_reading_corrections(null)$q$, '22023');
select pg_temp.as_worker('staff:corrections-doctor');
select pg_temp.corrections_try('a staff subject cannot run the backstop',
  $q$select ocr.purge_deleted_reading_corrections(10)$q$, '42501');
reset role;
select pg_temp.corrections_check('the backstop kept every row whose reading content is kept (legal hold included)',
  not exists (select 1 from ocr.reading_corrections where document_id = 'd1746000-0000-4000-8000-000000000008')
  and (select count(*) from ocr.reading_corrections where document_id = 'd1746000-0000-4000-8000-000000000004') = 6
  and (select count(*) from ocr.reading_corrections where document_id = 'd1746000-0000-4000-8000-000000000001') = 6
  and (select count(*) from ocr.reading_corrections where document_id = 'd1746000-0000-4000-8000-000000000006') = 6);
select pg_temp.corrections_check('the worker''s session facility is restored after the backstop',
  current_setting('app.facility_id', true) = '');

-- 6. 0172's observations with the five content-free keys (0174).
-- Sent for c1, a review of document 1 that kept the medicine's name and corrected its strength and its frequency.
set local session_replication_role = replica;
insert into ocr.validations (id, job_id, facility_id, extraction_id, validation_version, validated_payload,
  corrections, reason, validated_by, validated_by_membership_id, disposition, target_domain, candidate_type,
  accepted_fields, rejected_fields, provenance, idempotency_key, request_sha256)
select 'd1749000-0000-4000-8000-0000000000c1', job_id, facility_id, extraction_id, 9, '{}'::jsonb,
       '[{"itemId":"it-0000000000000a01","field":"strengthText","oldValue":"50mg","newValue":"500mg","changeReason":"misread"},
         {"itemId":"it-0000000000000a01","field":"frequencyText","oldValue":"tds","newValue":"bd","changeReason":"misread"}]'::jsonb,
       reason, validated_by, validated_by_membership_id, 'validated', 'PHARMACY', 'historical_medication_evidence',
       '{"medications":[{"itemId":"it-0000000000000a01","medicationText":"Amoxil","strengthText":"500mg","frequencyText":"bd"}]}'::jsonb,
       '[]'::jsonb, provenance, 'corrections-validation-c1xxxxx', request_sha256
  from ocr.validations where id = 'd1749000-0000-4000-8000-000000000001';
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000001');
select pg_temp.corrections_check('c1 is found ordinary',
  ocr.learning_review_check('d1749000-0000-4000-8000-0000000000c1', true));
select pg_temp.corrections_check('all ten keys are recorded',
  ocr.record_correction_observations('d1749000-0000-4000-8000-0000000000c1',
    '[{"field":"strength","itemId":"it-0000000000000a01","contextDigest":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee","readDigest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","suggestValue":"500mg",
       "sourceHandwritten":true,"readingConfidence":"check_carefully","doseSpecificFlag":true,"readBy":"reread",
       "hardPage":true},
      {"field":"frequency","itemId":"it-0000000000000a01","contextDigest":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee","readDigest":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","suggestValue":null,
       "sourceHandwritten":null,"readingConfidence":null,"doseSpecificFlag":false,"readBy":null,"hardPage":null}]') = 2);
select pg_temp.corrections_check('0172''s own five-key form is still recorded',
  ocr.record_correction_observations('d1749000-0000-4000-8000-0000000000c1',
    '[{"field":"frequency","itemId":"it-0000000000000a01","contextDigest":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"bd"}]') = 1);
select pg_temp.corrections_try('a readBy outside its two codes',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-0000000000c1',
    '[{"field":"name","itemId":"it-0000000000000a01","contextDigest":null,"readDigest":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd","suggestValue":null,
       "sourceHandwritten":true,"readingConfidence":"clear","doseSpecificFlag":true,"readBy":"third_pass","hardPage":true}]')$q$,
  '22023');
select pg_temp.corrections_try('a readingConfidence that is text from a page',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-0000000000c1',
    '[{"field":"name","itemId":"it-0000000000000a01","contextDigest":null,"readDigest":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd","suggestValue":null,
       "sourceHandwritten":true,"readingConfidence":"Amoxil","doseSpecificFlag":true,"readBy":"reread","hardPage":true}]')$q$,
  '22023');
select pg_temp.corrections_try('a hardPage that is not a boolean',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-0000000000c1',
    '[{"field":"name","itemId":"it-0000000000000a01","contextDigest":null,"readDigest":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd","suggestValue":null,
       "sourceHandwritten":true,"readingConfidence":"clear","doseSpecificFlag":true,"readBy":"reread","hardPage":"yes"}]')$q$,
  '22023');
select pg_temp.corrections_try('some of the new keys only',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-0000000000c1',
    '[{"field":"name","itemId":"it-0000000000000a01","contextDigest":null,"readDigest":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd","suggestValue":null,
       "hardPage":true}]')$q$, '22023');
select pg_temp.corrections_try('a strength without its medicine, in the ten-key form',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-0000000000c1',
    '[{"field":"strength","itemId":"it-0000000000000a01","contextDigest":null,"readDigest":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd","suggestValue":null,
       "sourceHandwritten":true,"readingConfidence":"clear","doseSpecificFlag":true,"readBy":"reread","hardPage":true}]')$q$,
  '22023');
select pg_temp.corrections_try('an empty object',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-0000000000c1', '[{}]')$q$, '22023');
reset role;
do $$
declare
  vkey bytea := public.hmac(convert_to('d1749000-0000-4000-8000-0000000000c1', 'UTF8'),
    (select key from ocr.learning_key where id = 1), 'sha256');
begin
  perform pg_temp.corrections_check('the five columns are stored as sent',
    (select count(*) = 1 from ocr.correction_observations
      where validation_key = vkey and field_class = 'strength' and source_handwritten
        and reading_confidence = 'check_carefully' and dose_specific_flag and read_by = 'reread' and hard_page));
  perform pg_temp.corrections_check('nulls and false are stored as sent',
    (select count(*) = 1 from ocr.correction_observations
      where validation_key = vkey and field_class = 'frequency' and source_handwritten is null
        and reading_confidence is null and dose_specific_flag = false and read_by is null and hard_page is null));
  perform pg_temp.corrections_check('a five-key observation leaves the five columns empty',
    (select count(*) = 1 from ocr.correction_observations
      where validation_key = vkey and field_class = 'frequency' and source_handwritten is null
        and reading_confidence is null and dose_specific_flag is null and read_by is null and hard_page is null));
  perform pg_temp.corrections_check('no refused list wrote anything',
    (select count(*) = 3 from ocr.correction_observations where validation_key = vkey));
end $$;

-- 7. The box helper (as the owner's superuser): exact keys and numbers between 0 and 1 only.
select pg_temp.corrections_check('reading_box keeps a well-formed box and refuses others',
  ocr.reading_box('{"left":0.1,"top":0.2,"width":0.3,"height":0.4}') = '{"left":0.1,"top":0.2,"width":0.3,"height":0.4}'
  and ocr.reading_box('{"left":0.1,"top":0.2,"width":0.3}') is null
  and ocr.reading_box('{"left":0.1,"top":0.2,"width":0.3,"height":0.4,"text":"Amoxil"}') is null
  and ocr.reading_box('{"left":"0.1","top":0.2,"width":0.3,"height":0.4}') is null
  and ocr.reading_box('{"left":-0.1,"top":0.2,"width":0.3,"height":0.4}') is null
  and ocr.reading_box('[0.1,0.2,0.3,0.4]') is null
  and ocr.reading_box(null) is null);
select pg_temp.corrections_check('no runtime role may run the helpers or the trigger functions',
  not exists (select 1 from pg_roles role_row cross join unnest(array['ocr.reading_box(jsonb)',
                'ocr.reading_document_sensitive(uuid)', 'ocr.reading_corrections_append_only()',
                'ocr.reading_corrections_delete_check()', 'ocr.learning_forget_document(uuid)', 'ocr.learning_reading_unchecked(uuid,uuid)',
                'ocr.learning_rejudge(uuid,boolean)', 'ocr.learning_review_document(uuid)']) fn
               where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                 and not pg_has_role(role_row.oid, (select relowner from pg_class where oid = 'ocr.jobs'::regclass),
                   'MEMBER')
                 and has_function_privilege(role_row.oid, fn, 'EXECUTE')));

-- 8. The list itself (hid.ocr.sensitive/v8) is checked in ocr-correction-observations.integration.sql, term by term.

-- 9. Whether the session's facility holds fictional records only (sealed demo or QA tenant): asked by the OCR API
-- in its test_facilities mode. Clinic B is made a fictional QA facility here; clinic A stays an ordinary one.
set local session_replication_role = replica;
insert into identity.sealed_qa_members (member_kind, member_id) values ('facility', 'd1740000-0000-4000-8000-00000000000b');
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000001');
select pg_temp.corrections_check('an ordinary facility is not a test facility',
  ocr.correction_capture_test_facility() = false);
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000b',
  'd1743000-0000-4000-8000-000000000004');
select pg_temp.corrections_check('a sealed QA facility is a test facility', ocr.correction_capture_test_facility());
select pg_temp.as_worker('workload:corrections-worker');
select pg_temp.corrections_check('no session facility is not a test facility',
  ocr.correction_capture_test_facility() = false);
reset role;
set local role hid_ocr_worker;
select pg_temp.corrections_try('the worker may not ask',
  $q$select ocr.correction_capture_test_facility()$q$, '42501');
reset role;
set local role hid_ehr_api_runtime;
select pg_temp.corrections_try('the EHR API may not ask',
  $q$select ocr.correction_capture_test_facility()$q$, '42501');
reset role;

-- 10. The value saved, and a document found sensitive later. Validations of document 1's reading (a1: past
-- medicines; a2: past lab results) and of document 2's (b1 an ordinary review, b2 a later one that names an ARV in the
-- fields it accepted and nowhere else, b3 an ordinary one after that; a3 a review of document 1 that ocr-api finds
-- sensitive by looking a name up, which the database cannot see).
create function pg_temp.corrections_review(which text[]) returns void language sql as $$
insert into ocr.validations (id, job_id, facility_id, extraction_id, validation_version, validated_payload,
  corrections, reason, validated_by, validated_by_membership_id, disposition, target_domain, candidate_type,
  accepted_fields, rejected_fields, provenance, idempotency_key, request_sha256)
select ('d1749000-0000-4000-8000-0000000000' || v.id)::uuid, ('d1747000-0000-4000-8000-00000000000' || v.n)::uuid,
       'd1740000-0000-4000-8000-00000000000a', ('d1748000-0000-4000-8000-00000000000' || v.n)::uuid, v.version,
       '{}'::jsonb, v.corrections, 'Reviewer checked the fictional page', 'd1741000-0000-4000-8000-000000000001',
       'd1743000-0000-4000-8000-000000000001', 'validated', v.domain, v.candidate, v.accepted, '[]'::jsonb,
       '{"source":"human_review"}'::jsonb, 'corrections-validation-' || v.id || 'xxxxx', repeat('b', 64)
  from (values
    ('a1', 1, 2, 'PHARMACY', 'historical_medication_evidence',
     '{"medications":[{"itemId":"it-0000000000000a01","medicationText":" AMOXIL","strengthText":"500mg","frequencyText":"tds"}],
       "items":[{"itemId":"it-0000000000000a01","reading":"Amoxil 500mg tds"},
                {"itemId":"it-0000000000000a04","reading":"BP 130/80"}]}'::jsonb,
     '[{"itemId":"it-0000000000000a01","field":"medicationText","oldValue":"Something else","newValue":"Amoxicillin"},
       {"itemId":"it-0000000000000a01","field":"strengthText","oldValue":"50mg","newValue":"5000mg","changeReason":"misread"},
       {"itemId":"it-0000000000000a01","field":"frequencyText","oldValue":"bd","newValue":"tds"},
       {"itemId":"it-0000000000000a01","field":"doseText","oldValue":"","newValue":"1 tab"},
       {"itemId":"it-0000000000000a04","field":"reading","oldValue":"BP 120/80","newValue":"BP 130/80"}]'::jsonb),
    ('a2', 1, 3, 'LAB', 'lab_document',
     '{"observations":[{"itemId":"it-0000000000000a02","testName":"Hb","valueText":"12.2 g/dL"}]}'::jsonb,
     '[{"itemId":"it-0000000000000a02","field":"test","oldValue":"HB1","newValue":"hb "},
       {"itemId":"it-0000000000000a02","field":"result","oldValue":"11.2 g/dl","newValue":"99 g/dL"}]'::jsonb),
    ('a3', 1, 4, 'DOCUMENT_ONLY', 'document_only', '{"items":[]}'::jsonb,
     '[{"itemId":"it-0000000000000a01","field":"strengthText","oldValue":"50mg","newValue":"500mg"}]'::jsonb),
    ('b1', 2, 2, 'DOCUMENT_ONLY', 'document_only', '{"items":[]}'::jsonb,
     '[{"itemId":"it-0000000000000a01","field":"medicationText","oldValue":"Amoxil","newValue":"Amoxicillin","changeReason":"misread"}]'::jsonb),
    ('b2', 2, 3, 'PHARMACY', 'historical_medication_evidence',
     '{"medications":[{"medicationText":"Truvada"}]}'::jsonb, '[]'::jsonb),
    ('b3', 2, 4, 'DOCUMENT_ONLY', 'document_only', '{"items":[]}'::jsonb,
     '[{"itemId":"it-0000000000000a01","field":"strengthText","oldValue":"50mg","newValue":"500mg"}]'::jsonb))
    v(id, n, version, domain, candidate, accepted, corrections)
 where v.id = any (which)
$$;
set local session_replication_role = replica;
select pg_temp.corrections_review(array['a1', 'a2', 'b1']);
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000001');
select pg_temp.corrections_check('a1, a2 and b1, ordinary reviews, are found so; not a1 while a2 was not checked',
  not ocr.learning_review_check('d1749000-0000-4000-8000-0000000000a1', true));
reset role;
-- (That took document 1's rows and marks: a review nobody checked is no ordinary one. The marks are put back here.)
select pg_temp.corrections_check('a document with an unchecked review keeps nothing',
  not exists (select 1 from ocr.reading_corrections where document_id = 'd1746000-0000-4000-8000-000000000001')
  and not exists (select 1 from ocr.learning_checked_reviews where document_id = 'd1746000-0000-4000-8000-000000000001'));
set local session_replication_role = replica;
insert into ocr.learning_checked_reviews (validation_id, facility_id, document_id)
select validation.id, validation.facility_id, job.document_id
  from ocr.validations validation join ocr.jobs job on job.id = validation.job_id
 where job.document_id in ('d1746000-0000-4000-8000-000000000001', 'd1746000-0000-4000-8000-000000000002')
   and validation.id not in ('d1749000-0000-4000-8000-0000000000a1', 'd1749000-0000-4000-8000-0000000000b1');
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.corrections_check('a1 and b1 with every other review of their documents checked',
  ocr.learning_review_check('d1749000-0000-4000-8000-0000000000a1', true)
  and ocr.learning_review_check('d1749000-0000-4000-8000-0000000000a2', true)
  and ocr.learning_review_check('d1749000-0000-4000-8000-0000000000b1', true));
select pg_temp.corrections_check('a1: the name and frequency saved as read are not corrections',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-0000000000a1', '[]') = 3);
select pg_temp.corrections_check('a2: the test saved as read is not a correction',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-0000000000a2', '[]') = 1);
select pg_temp.corrections_check('b1: an ordinary review of document 2 records its field and an observation',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-0000000000b1', '[]') = 1
  and ocr.record_correction_observations('d1749000-0000-4000-8000-0000000000b1', jsonb_build_array(jsonb_build_object(
    'field', 'name', 'itemId', 'it-0000000000000a01', 'contextDigest', null, 'readDigest', repeat('7', 64),
    'suggestValue', 'Amoxicillin'))) = 1);
reset role;
select pg_temp.corrections_check('the value saved is the accepted one, not the one the correction claims; a dose nothing holds is marked unchecked',
  (select array_agg(item_id || ':' || field || ':' || value_saved || ':' || saved_value_checked order by item_id, field)
     from ocr.reading_corrections where validation_id in ('d1749000-0000-4000-8000-0000000000a1',
       'd1749000-0000-4000-8000-0000000000a2'))
  = array['it-0000000000000a01:doseText:1 tab:false', 'it-0000000000000a01:strengthText:500mg:true',
          'it-0000000000000a02:result:12.2 g/dL:true', 'it-0000000000000a04:reading:BP 130/80:true']);
create temporary table corrections_before on commit drop as
  select (select count(*) from ocr.reading_corrections) as rows, (select count(*) from ocr.correction_observations) as seen;
set local session_replication_role = replica;
select pg_temp.corrections_review(array['b2', 'b3']);
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.corrections_check('b2: a later review that names an ARV is not ordinary',
  not ocr.learning_review_check('d1749000-0000-4000-8000-0000000000b2', true));
select pg_temp.corrections_try('and records nothing',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-0000000000b2', '[]')$q$, '55000');
reset role;
select pg_temp.corrections_check('and takes document 2''s earlier row and observation with it, and no others',
  not exists (select 1 from ocr.reading_corrections where document_id = 'd1746000-0000-4000-8000-000000000002')
  and (select count(*) from ocr.reading_corrections) = (select rows - 1 from corrections_before)
  and (select count(*) from ocr.correction_observations) = (select seen - 1 from corrections_before));
set local role hid_ocr_api_runtime;
select pg_temp.corrections_check('b3: an ordinary review after it teaches nothing either',
  not ocr.learning_review_check('d1749000-0000-4000-8000-0000000000b3', true));
reset role;
-- What only ocr-api can see: a3 records nothing and takes every row of document 1 with it.
create temporary table corrections_before_a3 on commit drop as
  select (select count(*) from ocr.reading_corrections) as rows,
         (select count(*) from ocr.reading_corrections where document_id = 'd1746000-0000-4000-8000-000000000001') as own;
set local session_replication_role = replica;
select pg_temp.corrections_review(array['a3']);
set local session_replication_role = origin;
select pg_temp.corrections_check('document 1 has rows, and the database''s own check finds it ordinary',
  (select own from corrections_before_a3) > 0
  and not ocr.reading_document_sensitive('d1746000-0000-4000-8000-000000000001'));
set local role hid_ocr_api_runtime;
select pg_temp.corrections_check('a3: a review ocr-api finds sensitive is not ordinary',
  not ocr.learning_review_check('d1749000-0000-4000-8000-0000000000a3', false));
reset role;
select pg_temp.corrections_check('and takes document 1''s earlier rows with it, and no others',
  not exists (select 1 from ocr.reading_corrections where document_id = 'd1746000-0000-4000-8000-000000000001')
  and (select count(*) from ocr.reading_corrections) = (select rows - own from corrections_before_a3)
  and coalesce(current_setting('app.ocr_sensitive_document', true), '') = '');
set local role hid_ocr_api_runtime;
select pg_temp.corrections_check('no answer about sensitivity counts as sensitive',
  not ocr.learning_review_check('d1749000-0000-4000-8000-0000000000a3', null));
select pg_temp.corrections_check('nor does a later answer bring the document back: its other reviews have no mark now',
  not ocr.learning_review_check('d1749000-0000-4000-8000-0000000000a3', true));
reset role;

-- 11. Rejections, the rules a sensitive document helped, and what the worker finishes. paper(x) is document 1's paper
-- again as document x, read once and reviewed once (review x1) by the doctor at A, who said the name was misread.
create function pg_temp.paper(paper text) returns void language plpgsql as $$
declare
  ids constant jsonb := jsonb_build_object('document', 'd1746000-0000-4000-8000-0000000000' || paper,
    'job', 'd1747000-0000-4000-8000-0000000000' || paper, 'extraction', 'd1748000-0000-4000-8000-0000000000' || paper);
begin
  insert into ehr.documents select (jsonb_populate_record(source, jsonb_build_object('id', ids ->> 'document',
      'storage_key', 'clinical/objects/' || (ids ->> 'document')))).*
    from ehr.documents source where source.id = 'd1746000-0000-4000-8000-000000000001';
  insert into ocr.jobs select (jsonb_populate_record(source, jsonb_build_object('id', ids ->> 'job',
      'document_id', ids ->> 'document', 'idempotency_key', 'corrections-fixture-' || paper))).*
    from ocr.jobs source where source.id = 'd1747000-0000-4000-8000-000000000001';
  insert into ocr.extractions select (jsonb_populate_record(source, jsonb_build_object('id', ids ->> 'extraction',
      'job_id', ids ->> 'job', 'document_id', ids ->> 'document', 'provider_result_key', 'corrections-result-' || paper,
      'created_at', clock_timestamp() - interval '2 days'))).*
    from ocr.extractions source where source.id = 'd1748000-0000-4000-8000-000000000001';
end $$;
create function pg_temp.review_of(paper text, review integer, changes jsonb default '{}') returns uuid
language plpgsql as $$
declare
  review_id uuid := 'd1749000-0000-4000-8000-00000000' || paper || lpad(review::text, 2, '0');
begin
  insert into ocr.validations select (jsonb_populate_record(source, jsonb_build_object('id', review_id,
      'job_id', 'd1747000-0000-4000-8000-0000000000' || paper, 'extraction_id', 'd1748000-0000-4000-8000-0000000000' || paper,
      'validation_version', review, 'idempotency_key', 'corrections-validation-' || paper || review || 'xxxxx',
      'created_at', clock_timestamp(),
      'accepted_fields', '{"medications":[{"itemId":"it-0000000000000a01","medicationText":"Metformin","strengthText":"50mg"}]}'::jsonb,
      'corrections', '[{"itemId":"it-0000000000000a01","field":"medicationText","newValue":"Metformin","changeReason":"misread"}]'::jsonb)
      || changes)).*
    from ocr.validations source where source.id = 'd1749000-0000-4000-8000-0000000000c1';
  return review_id;
end $$;
create function pg_temp.vkey(review uuid) returns bytea language sql as $$
  select public.hmac(convert_to(review::text, 'UTF8'), (select key from ocr.learning_key where id = 1), 'sha256')
$$;
-- The keyed digest of a key the OCR API sends as n repeated.
create function pg_temp.dkey(n text) returns bytea language sql as $$
  select public.hmac(decode(repeat(n, 64), 'hex'), (select key from ocr.learning_key where id = 1), 'sha256')
$$;
create function pg_temp.observation(value text, digit text) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('field', 'name', 'itemId', 'it-0000000000000a01', 'contextDigest', null,
    'readDigest', repeat(digit, 64), 'suggestValue', value))
$$;
-- What a document has: its corrections, observations, showings and marks.
create function pg_temp.held(paper text) returns text language sql as $$
  select format('%s %s %s %s',
    (select count(*) from ocr.reading_corrections where document_id::text like '%0000000000' || paper),
    (select count(*) from ocr.correction_observations where validation_key in (
       select pg_temp.vkey(validation.id) from ocr.validations validation where validation.job_id::text like '%0000000000' || paper)),
    (select count(*) from ocr.learning_rule_showings where validation_key in (
       select pg_temp.vkey(validation.id) from ocr.validations validation where validation.job_id::text like '%0000000000' || paper)),
    (select count(*) from ocr.learning_checked_reviews where document_id::text like '%0000000000' || paper))
$$;
grant execute on all functions in schema pg_temp to public;
set local session_replication_role = replica;
select pg_temp.paper(paper) from unnest(array['e1', 'e2', 'e3', 'e4', 'e5', 'e6', 'e7', 'e8', 'e9']) paper;
select pg_temp.review_of(paper, 1) from unnest(array['e1', 'e2', 'e3', 'e4', 'e5', 'e6', 'e7', 'e8', 'e9']) paper;
-- Earlier corrections of others at A: 4 of key 1 (one more switches a rule on) and 5 of key 2 (enough without).
-- Key 4 has a rule of its own that the document only shows.
insert into ocr.correction_observations (facility_id, field_class, read_digest, suggest_value, staff_key, validation_key)
select 'd1740000-0000-4000-8000-00000000000a', 'name', pg_temp.dkey(other.key), 'Metformin',
       public.digest('fictional staff ' || other.staff, 'sha256'), public.digest(gen_random_uuid()::text, 'sha256')
  from (values ('1', 1), ('1', 2), ('1', 3), ('1', 1), ('2', 1), ('2', 2), ('2', 3), ('2', 1), ('2', 2)) other(key, staff);
insert into ocr.learning_rules (id, scope, facility_id, field_class, read_digest, suggest_value,
  supporting_corrections, supporting_staff, supporting_facilities)
values ('d174a000-0000-4000-8000-000000000004', 'facility', 'd1740000-0000-4000-8000-00000000000a', 'name',
  pg_temp.dkey('4'), 'Metformin', 5, 3, 1);
insert into ocr.learning_rule_showings (rule_id, validation_key, facility_id, outcome, showing_no)
select 'd174a000-0000-4000-8000-000000000004', public.digest(gen_random_uuid()::text, 'sha256'),
       'd1740000-0000-4000-8000-00000000000a', 'rejected', n from generate_series(1, 2) n;
set local session_replication_role = origin;

set local role hid_ocr_api_runtime;
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000001');
select pg_temp.corrections_check('e1: an ordinary review records a correction and two observations, and two rules switch on',
  ocr.learning_review_check('d1749000-0000-4000-8000-00000000e101', true)
  and ocr.record_reading_corrections('d1749000-0000-4000-8000-00000000e101', '[]') = 1
  and ocr.record_correction_observations('d1749000-0000-4000-8000-00000000e101',
    pg_temp.observation('Metformin', '1') || pg_temp.observation('Metformin', '2')) = 2
  and ocr.learning_after_validation('d1749000-0000-4000-8000-00000000e101', jsonb_build_array(jsonb_build_object(
    'ruleId', 'd174a000-0000-4000-8000-000000000004', 'savedValue', 'Metformin',
    'countsIfTaken', true, 'field', 'name', 'readDigest', repeat('4', 64), 'contextDigest', null))) = '{"showings":1,"retired":0,"activated":2}'::jsonb);
reset role;
select pg_temp.corrections_check('e1 has a correction, two observations, a showing and a mark', pg_temp.held('e1') = '1 2 1 1');
-- S3: a rejection of e1 whose reason names a sensitive class; ocr-api missed it.
set local session_replication_role = replica;
select pg_temp.review_of('e1', 2, '{"disposition":"rejected","reason":"Wrong patient, this is the HIV clinic paper",
  "accepted_fields":{},"corrections":[]}');
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.corrections_check('S3: a rejection that shows the document is sensitive is not ordinary',
  not ocr.learning_review_check('d1749000-0000-4000-8000-00000000e102', true));
select pg_temp.corrections_try('and records nothing', $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-00000000e102', '[]')$q$, 'P0002');
reset role;
select pg_temp.corrections_check('S3: everything its earlier review recorded is gone, its showing included',
  pg_temp.held('e1') = '0 0 0 0');
select pg_temp.corrections_check('S1: the rule it helped to switch on is retired: 4 corrections are left',
  (select status = 'retired' and retired_on = (clock_timestamp() at time zone 'UTC')::date
     from ocr.learning_rules where read_digest = pg_temp.dkey('1')));
select pg_temp.corrections_check('S1: the rule that stands without it stays, with the counts as they are now',
  (select status = 'active' and supporting_corrections = 5 and supporting_staff = 3
     from ocr.learning_rules where read_digest = pg_temp.dkey('2')));
select pg_temp.corrections_check('S1: a rule it only showed stays too, with the other showings',
  (select status = 'active' and supporting_corrections = 5 from ocr.learning_rules
    where id = 'd174a000-0000-4000-8000-000000000004')
  and (select count(*) = 2 from ocr.learning_rule_showings where rule_id = 'd174a000-0000-4000-8000-000000000004'));

-- S2: e2-e7 are ordinary and recorded. Then: e2's second review was never checked and is 11 minutes old; e3's is as
-- new; e4's too is 11 minutes old, and its content is deleted since; e5 was read again and the new reading is
-- sensitive; e6 was read again with a reading the database finds ordinary, and nobody looked at it (P2: a name misspelt
-- there is one only ocr-api would know); e7's second review is 11 minutes old and its rows cannot be deleted at first (a
-- trigger made for the test); e8 was read again as e6 and its content is deleted since; of e9 both readings were
-- reviewed and checked.
set local role hid_ocr_api_runtime;
do $$
declare
  review uuid;
begin
  for review in select ('d1749000-0000-4000-8000-00000000e' || n || '01')::uuid from generate_series(2, 9) n loop
    perform pg_temp.corrections_check('recorded before the sweep: ' || review,
      ocr.learning_review_check(review, true) and ocr.record_reading_corrections(review, '[]') = 1
      and ocr.record_correction_observations(review, pg_temp.observation(null, '6')) = 1);
  end loop;
end $$;
reset role;
set local session_replication_role = replica;
select pg_temp.review_of('e2', 2, jsonb_build_object('created_at', clock_timestamp() - interval '11 minutes'));
select pg_temp.review_of('e3', 2);
select pg_temp.review_of('e4', 2, jsonb_build_object('disposition', 'rejected', 'created_at', clock_timestamp() - interval '11 minutes'));
select pg_temp.review_of('e7', 2, jsonb_build_object('created_at', clock_timestamp() - interval '11 minutes'));
insert into ocr.extractions select (jsonb_populate_record(source, jsonb_build_object('id', gen_random_uuid(),
    'extraction_version', 2, 'attempt_no', 2, 'provider_result_key', 'corrections-again-' || source.id,
    'created_at', clock_timestamp(), 'structured_payload', case when source.id = 'd1748000-0000-4000-8000-0000000000e5'
      then jsonb_set(source.structured_payload, '{items,0,asWritten}', '"Tab Truvada od"') else source.structured_payload end))).*
  from ocr.extractions source
 where source.id::text ~ '0000000000e[5689]$';
insert into ocr.validations select (jsonb_populate_record(source, jsonb_build_object('id', 'd1749000-0000-4000-8000-00000000e902',
    'extraction_id', (select id from ocr.extractions where provider_result_key = 'corrections-again-d1748000-0000-4000-8000-0000000000e9'),
    'validation_version', 2, 'idempotency_key', 'corrections-validation-e92xxxxx', 'created_at', clock_timestamp()))).*
  from ocr.validations source where source.id = 'd1749000-0000-4000-8000-00000000e901';
update ehr.documents set status = 'source_deleting' where id in ('d1746000-0000-4000-8000-0000000000e4', 'd1746000-0000-4000-8000-0000000000e8');
update ocr.jobs set completed_at = clock_timestamp() - interval '8 days' where id in ('d1747000-0000-4000-8000-0000000000e4', 'd1747000-0000-4000-8000-0000000000e8');
set local session_replication_role = origin;
create function pg_temp.refuse_e7() returns trigger language plpgsql as $$
begin
  if old.document_id = 'd1746000-0000-4000-8000-0000000000e7' then raise exception 'made to fail for the test'; end if;
  return old;
end $$;
grant execute on function pg_temp.refuse_e7() to public;
create trigger refuse_e7 before delete on ocr.reading_corrections for each row execute function pg_temp.refuse_e7();
set local role hid_ocr_api_runtime;
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000001');
select pg_temp.corrections_check('e9: a review of its new reading, the first reading''s being checked, is ordinary',
  ocr.learning_review_check('d1749000-0000-4000-8000-00000000e902', true));
reset role;
-- The 7-day deletion of e4 first: it takes the content and the corrections, and leaves the mark that shows the rest is due.
set local role hid_ocr_worker;
select pg_temp.as_worker('workload:corrections-worker');
select pg_temp.corrections_check('e4''s content is deleted',
  (select outcome = 'deleted' from ocr.purge_worker_source_document('d1746000-0000-4000-8000-0000000000e4', 2,
    'corrections-suite-e4')));
select pg_temp.corrections_check('e8''s content is deleted',
  (select outcome = 'deleted' from ocr.purge_worker_source_document('d1746000-0000-4000-8000-0000000000e8', 2,
    'corrections-suite-e8')));
reset role;
select pg_temp.corrections_check('P2: with a reading nobody looked at, e8''s mark stays for the sweep, and says so',
  pg_temp.held('e8') = '0 1 0 1' and (select reading_unchecked from ocr.learning_checked_reviews
    where document_id = 'd1746000-0000-4000-8000-0000000000e8'));
select pg_temp.corrections_check('S2: with a review nobody checked, its mark stays for the sweep', pg_temp.held('e4') = '0 1 0 1');
set local role hid_ocr_worker;
create temporary table corrections_sweep (page integer, documents integer, pending integer, last_document uuid) on commit drop;
do $$
declare
  after_document uuid;
  answer record;
begin
  -- As the worker does: a page of two documents at a time, each after the last one's, until none is left.
  for page in 1 .. 50 loop
    select * into answer from ocr.purge_unchecked_learning(2, after_document);
    insert into corrections_sweep values (page, answer.documents, answer.pending, answer.last_document);
    exit when answer.last_document is null;
    perform pg_temp.corrections_check('P3: page ' || page || ' goes on from the one before',
      after_document is null or answer.last_document > after_document);
    after_document := answer.last_document;
  end loop;
end $$;
grant select on corrections_sweep to public;
select pg_temp.corrections_check('the session''s facility is restored after the sweep', current_setting('app.facility_id', true) = '');
select pg_temp.corrections_try('a sweep limit of 0', $q$select * from ocr.purge_unchecked_learning(0, null)$q$, '22023');
select pg_temp.corrections_try('a sweep limit of 1001', $q$select * from ocr.purge_unchecked_learning(1001, null)$q$, '22023');
select pg_temp.corrections_try('a NULL sweep limit', $q$select * from ocr.purge_unchecked_learning(null, null)$q$, '22023');
select pg_temp.as_worker('staff:corrections-doctor');
select pg_temp.corrections_try('a staff subject cannot sweep', $q$select * from ocr.purge_unchecked_learning(10, null)$q$, '42501');
reset role;
select pg_temp.corrections_check('S2: a document with a review nobody checked loses everything (e2)', pg_temp.held('e2') = '0 0 0 0');
select pg_temp.corrections_check('S2: also when its content is already deleted (e4)', pg_temp.held('e4') = '0 0 0 0');
select pg_temp.corrections_check('S2: also when a later reading of it is sensitive (e5)', pg_temp.held('e5') = '0 0 0 0');
select pg_temp.corrections_check('S2: a review of the last 10 minutes is still ocr-api''s to check (e3)', pg_temp.held('e3') = '1 1 0 1');
select pg_temp.corrections_check('P2: so does one read again with a reading nobody looked at (e6)', pg_temp.held('e6') = '0 0 0 0');
select pg_temp.corrections_check('P2: also when its content is deleted since (e8)', pg_temp.held('e8') = '0 0 0 0');
select pg_temp.corrections_check('P2: one whose two readings were both looked at keeps what it has (e9)', pg_temp.held('e9') = '1 1 0 2');
select pg_temp.corrections_check('P3: no page looks at more than its two documents, and every one is reached',
  (select count(*) between 4 and 49 and bool_and(documents + pending <= 2) and sum(documents) = 5
     and count(*) filter (where last_document is null) = 1 from corrections_sweep));
select pg_temp.corrections_check('S2: one that failed is counted, keeps what it has and keeps no other from its turn (e7)',
  pg_temp.held('e7') = '1 1 0 1' and (select sum(pending) = 1 from corrections_sweep));
drop trigger refuse_e7 on ocr.reading_corrections;
set local role hid_ocr_worker;
select pg_temp.as_worker('workload:corrections-worker');
select pg_temp.corrections_check('S2: and goes in the next round',
  (select documents = 1 and pending = 0 from ocr.purge_unchecked_learning(100, null)));
select pg_temp.corrections_check('then nothing is left to do',
  (select documents = 0 and pending = 0 from ocr.purge_unchecked_learning(100, null)));
reset role;
select pg_temp.corrections_check('S2: e7 has nothing left', pg_temp.held('e7') = '0 0 0 0');

-- P2, at the review itself. e9 is read a third time and nobody looks: a review of its first reading teaches nothing.
-- Review 3 of it corrects as review 1 did.
set local session_replication_role = replica;
insert into ocr.extractions select (jsonb_populate_record(source, jsonb_build_object('id', gen_random_uuid(),
    'extraction_version', 3, 'attempt_no', 3, 'provider_result_key', 'corrections-third-e9', 'created_at', clock_timestamp()))).*
  from ocr.extractions source where source.id = 'd1748000-0000-4000-8000-0000000000e9';
select pg_temp.review_of('e9', 3);
-- P5: a value in what the reviewer saved as the whole record, and in no other field, is looked at too.
select pg_temp.paper('ea');
select pg_temp.review_of('ea', 1, '{"validated_payload":{"note":"Fictional: on Truvada"}}');
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000001');
select pg_temp.corrections_check('P2: a review is not ordinary while another reading of its document has not been looked at',
  not ocr.learning_review_check('d1749000-0000-4000-8000-00000000e903', true));
select pg_temp.corrections_check('P5: a sensitive value only in the record saved makes the document sensitive',
  not ocr.learning_review_check('d1749000-0000-4000-8000-00000000ea01', true));
reset role;
select pg_temp.corrections_check('P2: and it takes what the document had', pg_temp.held('e9') = '0 0 0 0');

-- P2: the text of a document nothing looked at before: the name of its file, a patient confirmation, the names of the
-- fields in what was saved, a phrase over two lines of a page, and a laboratory test with its result. db is as ordinary as document 1.
set local session_replication_role = replica;
select pg_temp.paper(paper), pg_temp.review_of(paper, 1, changes)
  from (values ('d1', '{}'::jsonb), ('d2', '{}'), ('d3', '{}'), ('d4', '{"validated_payload":{"hiv_status":"-"}}'),
    ('d5', '{"rejected_fields":[{"HIV status":"-"}]}'), ('d6', '{"accepted_fields":{"a":[{"hivStatus":null}]}}'),
    ('d7', '{}'), ('d8', '{}'), ('d9', '{"accepted_fields":{"observations":[{"testName":"PT","valueText":"Positive"}]}}'),
    ('da', '{"validated_payload":{"items":[{"kind":"lab_result","fields":{"test":"GA","value":32}}]}}'),
    ('db', '{"accepted_fields":{"observations":[{"testName":"Hb","value":11.2,"unit":"g/dl"}]},"validated_payload":{"items":"none"}}'))
    papers(paper, changes);
update ehr.documents set original_file_name = 'Fictional_HIV_clinic_card.pdf' where id = 'd1746000-0000-4000-8000-0000000000d1';
insert into ocr.patient_confirmations (job_id, facility_id, patient_id, confirmation_version, method, reason,
  evidence_reference, confirmed_by, confirmed_by_membership_id, idempotency_key, request_sha256)
select ('d1747000-0000-4000-8000-0000000000' || paper)::uuid, 'd1740000-0000-4000-8000-00000000000a',
       'd1745000-0000-4000-8000-000000000001', 1, 'source_document', reason, reference, 'd1741000-0000-4000-8000-000000000001',
       'd1743000-0000-4000-8000-000000000001', 'corrections-confirmation-' || paper, repeat('c', 64)
  from (values ('d2', 'Fictional: known at the HIV clinic', null), ('d3', 'Name and date of birth agree', 'ART card 12'),
    ('db', 'Name and date of birth agree', 'Folder 12')) confirmed(paper, reason, reference);
update ocr.extractions set structured_payload = jsonb_set(structured_payload, '{pages}',
    '[{"page":1,"lines":[{"id":"p1-l1","text":"Attends family"},{"id":"p1-l2","text":"planning unit"}]}]')
 where id = 'd1748000-0000-4000-8000-0000000000d7';
-- A laboratory test and its result, which say nothing apart: as read (d8), as accepted (d9) and as validated (da).
update ocr.extractions set structured_payload = jsonb_insert(structured_payload, '{items,0}',
    '{"id":"it-0000000000000a0f","kind":"lab_result","fields":{"test":"PT","value":"positive"}}')
 where id = 'd1748000-0000-4000-8000-0000000000d8';
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.corrections_check('P2: ' || seen, ocr.learning_review_check(
    ('d1749000-0000-4000-8000-00000000' || paper || '01')::uuid, true) = (paper = 'db'))
  from (values ('d1', 'a sensitive file name'), ('d2', 'a patient confirmation''s reason'), ('d3', 'its evidence reference'),
    ('d4', 'a field called hiv_status'), ('d5', 'one called HIV status'), ('d6', 'one called hivStatus'),
    ('d7', 'a phrase over two lines'), ('d8', 'a test read with its result'), ('d9', 'one saved with it'),
    ('da', 'one validated with it, a number'), ('db', 'and an ordinary document stays one')) papers(paper, seen);
reset role;

-- O2: a thousand corrections of one field of a long item cost one look, and make one row.
set local session_replication_role = replica;
select pg_temp.paper('dc');
update ocr.extractions set structured_payload = jsonb_set(structured_payload, '{items,0,plain}',
    to_jsonb(repeat('fictional words of an ordinary note ', 11000)))
 where id = 'd1748000-0000-4000-8000-0000000000dc';
select pg_temp.review_of('dc', 1, jsonb_build_object('accepted_fields', '{}'::jsonb, 'corrections',
  (select jsonb_agg('{"itemId":"it-0000000000000a01","field":"reading","newValue":"Amoxil"}'::jsonb) from generate_series(1, 1000))));
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
do $$
declare
  started timestamptz;
  added integer;
begin
  perform pg_temp.corrections_check('O2: the long document is ordinary',
    ocr.learning_review_check('d1749000-0000-4000-8000-00000000dc01', true));
  started := clock_timestamp();
  added := ocr.record_reading_corrections('d1749000-0000-4000-8000-00000000dc01', '[]');
  perform pg_temp.corrections_check('O2: one row, in under 3 seconds', added = 1 and clock_timestamp() < started + interval '3 seconds');
end $$;
reset role;

-- P3: the sweep finds a document's readings by its jobs, through indexes, however many readings there are.
do $$
declare
  line text;
  plan text := '';
begin
  set local enable_seqscan = off;
  for line in execute 'explain (costs off) ' || replace(replace((select prosrc from pg_proc
      where oid = 'ocr.learning_reading_unchecked(uuid,uuid)'::regprocedure),
      'requested_document_id', quote_literal('d1746000-0000-4000-8000-000000000001') || '::uuid'), 'requested_except', 'null::uuid') loop
    plan := plan || line || E'\n';
  end loop;
  reset enable_seqscan;
  perform pg_temp.corrections_check('P3: no sequential scan is needed for one document: ' || plan, plan not like '%Seq Scan%');
end $$;

-- N1: a value saved as it was read but for case, white space and a closing stop is no correction.
set local session_replication_role = replica;
select pg_temp.paper('f1');
select pg_temp.review_of('f1', 1, '{"accepted_fields":{"medications":[{"itemId":"it-0000000000000a01",
    "medicationText":"amoxil.","strengthText":"50 MG","frequencyText":" Tds."}]},
  "corrections":[{"itemId":"it-0000000000000a01","field":"medicationText","newValue":"amoxil.","changeReason":"misread"},
    {"itemId":"it-0000000000000a01","field":"strengthText","newValue":"50 MG"},
    {"itemId":"it-0000000000000a01","field":"frequencyText","newValue":" Tds."}]}');
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000001');
select pg_temp.corrections_check('N1: "50 MG" for "50mg", "Tds." for "tds": nothing was corrected',
  ocr.learning_review_check('d1749000-0000-4000-8000-00000000f101', true)
  and ocr.record_reading_corrections('d1749000-0000-4000-8000-00000000f101', '[]') = 0);
reset role;

-- 12. The website's order: the review is saved, checked and recorded, then the patient is confirmed. f2 is on legal hold
-- and its reason is sensitive; so is f3's evidence reference, saved while the check of its review ran; f4's and f6's
-- are clean; f5's reason is sensitive and the 7-day deletion comes before the sweep.
set local session_replication_role = replica;
select pg_temp.paper(paper), pg_temp.review_of(paper, 1) from unnest(array['f2', 'f3', 'f4', 'f5', 'f6']) paper;
update ehr.documents set legal_hold = true where id = 'd1746000-0000-4000-8000-0000000000f2';
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.corrections_check('12: recorded before the confirmation: ' || paper,
    ocr.learning_review_check(review, true) and ocr.record_reading_corrections(review, '[]') = 1
    and ocr.record_correction_observations(review, pg_temp.observation(null, '7')) = 1)
  from (select paper, ('d1749000-0000-4000-8000-00000000' || paper || '01')::uuid as review
          from unnest(array['f2', 'f3', 'f4', 'f5', 'f6']) paper) saved;
insert into ocr.patient_confirmations (job_id, facility_id, patient_id, confirmation_version, method, reason,
  evidence_reference, confirmed_by, confirmed_by_membership_id, idempotency_key, request_sha256)
select ('d1747000-0000-4000-8000-0000000000' || paper)::uuid, 'd1740000-0000-4000-8000-00000000000a',
       'd1745000-0000-4000-8000-000000000001', 1, 'source_document', reason, reference, 'd1741000-0000-4000-8000-000000000001',
       'd1743000-0000-4000-8000-000000000001', 'corrections-confirmation-' || paper, repeat('c', 64)
  from (values ('f2', 'Fictional: known at the HIV clinic', null), ('f3', 'Name and date of birth agree', 'ART card 12'),
    ('f4', 'Name and date of birth agree', 'Folder 12'), ('f5', 'Fictional: known at the HIV clinic', null),
    ('f6', 'Name and date of birth agree', 'Folder 12')) confirmed(paper, reason, reference);
reset role;
select pg_temp.corrections_check('12: a confirmation alone changes nothing yet: ' || paper, pg_temp.held(paper) = '1 1 0 1')
  from unnest(array['f2', 'f3', 'f4', 'f5', 'f6']) paper;
-- f3's was saved 5 seconds before its mark; f4's and f6's 20 minutes ago, 5 minutes after theirs.
set local session_replication_role = replica;
update ocr.patient_confirmations confirmation set created_at = mark.checked_at - interval '5 seconds'
  from ocr.learning_checked_reviews mark
 where mark.document_id = 'd1746000-0000-4000-8000-0000000000f3' and confirmation.job_id = 'd1747000-0000-4000-8000-0000000000f3';
update ocr.learning_checked_reviews set checked_at = clock_timestamp() - interval '25 minutes' where document_id::text ~ '0000000000f[46]$';
update ocr.patient_confirmations set created_at = clock_timestamp() - interval '20 minutes' where job_id::text ~ '0000000000f[46]$';
update ehr.documents set status = 'source_deleting' where id = 'd1746000-0000-4000-8000-0000000000f5';
update ocr.jobs set completed_at = clock_timestamp() - interval '8 days' where id = 'd1747000-0000-4000-8000-0000000000f5';
set local session_replication_role = origin;
set local role hid_ocr_worker;
select pg_temp.as_worker('workload:corrections-worker');
select pg_temp.corrections_check('12: f5''s content is deleted, its confirmation blanked',
  (select outcome = 'deleted' and confirmations = 1 from ocr.purge_worker_source_document(
    'd1746000-0000-4000-8000-0000000000f5', 2, 'corrections-suite-f5')));
reset role;
select pg_temp.corrections_check('12: its mark stays for the sweep, and says why', pg_temp.held('f5') = '0 1 0 1'
  and (select reading_unchecked from ocr.learning_checked_reviews where document_id = 'd1746000-0000-4000-8000-0000000000f5'));
set local role hid_ocr_worker;
select pg_temp.corrections_check('12: the sweep takes the three, and no other',
  (select documents = 3 and pending = 0 from ocr.purge_unchecked_learning(100, null)));
reset role;
select pg_temp.corrections_check('12: a sensitive reason takes what the review recorded, on legal hold too (f2)', pg_temp.held('f2') = '0 0 0 0');
select pg_temp.corrections_check('12: its reading stays', (select structured_payload <> '{}'::jsonb from ocr.extractions
  where id = 'd1748000-0000-4000-8000-0000000000f2'));
select pg_temp.corrections_check('12: so does a sensitive reference saved while the check ran (f3)', pg_temp.held('f3') = '0 0 0 0');
select pg_temp.corrections_check('12: also when its content is deleted since (f5)', pg_temp.held('f5') = '0 0 0 0');
select pg_temp.corrections_check('12: a clean confirmation loses nothing (' || paper || ')', pg_temp.held(paper) = '1 1 0 1')
  from unnest(array['f4', 'f6']) paper;
create temporary table corrections_marks on commit drop as
  select document_id, checked_at from ocr.learning_checked_reviews where document_id::text ~ '0000000000f[46]$';
select pg_temp.corrections_check('12: their marks take the time of this check',
  (select count(*) = 2 and bool_and(checked_at > clock_timestamp() - interval '5 minutes') from corrections_marks));
set local role hid_ocr_worker;
select pg_temp.corrections_check('12: the next round takes nothing',
  (select documents = 0 and pending = 0 from ocr.purge_unchecked_learning(100, null)));
reset role;
select pg_temp.corrections_check('12: and does not ask about them again', (select count(*) = 2 from corrections_marks
  join ocr.learning_checked_reviews mark using (document_id, checked_at)));
set local session_replication_role = replica;
update ehr.documents set status = 'source_deleting' where id = 'd1746000-0000-4000-8000-0000000000f6';
update ocr.jobs set completed_at = clock_timestamp() - interval '8 days' where id = 'd1747000-0000-4000-8000-0000000000f6';
set local session_replication_role = origin;
set local role hid_ocr_worker;
select pg_temp.corrections_check('12: f6''s content is deleted',
  (select outcome = 'deleted' and confirmations = 1 from ocr.purge_worker_source_document(
    'd1746000-0000-4000-8000-0000000000f6', 2, 'corrections-suite-f6')));
reset role;
select pg_temp.corrections_check('12: a confirmation already asked about leaves no mark, and what was learned stays (f6)',
  pg_temp.held('f6') = '0 1 0 0');

-- 13. The check on a delete asks for the word check only of a document with a reading that still has content: here it
-- fails as soon as it is asked (until the ROLLBACK). Document 4's content is blanked as in 5; document 1's is kept.
set local session_replication_role = replica;
update ocr.extractions set raw_text = null, structured_payload = '{}'::jsonb
 where id = 'd1748000-0000-4000-8000-000000000004';
set local session_replication_role = origin;
create or replace function ocr.reading_document_sensitive(requested_document_id uuid) returns boolean
language plpgsql stable set search_path = pg_catalog, ocr, pg_temp as $$
begin
  raise exception using errcode = 'P0001', message = 'asked for the test';
end $$;
do $$
declare
  owner_role name := (select pg_get_userbyid(relowner) from pg_class where oid = 'ocr.reading_corrections'::regclass);
begin
  perform pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
    'd1743000-0000-4000-8000-000000000001');
  execute format('set local role %I', owner_role);
  perform pg_temp.corrections_try('13: rows whose reading content is deleted go without the word check',
    $q$delete from ocr.reading_corrections where document_id = 'd1746000-0000-4000-8000-000000000004'$q$, 'ok');
  perform pg_temp.corrections_try('13: with rows of a kept reading in the same delete it is asked',
    $q$delete from ocr.reading_corrections$q$, 'P0001');
  reset role;
end $$;

do $$
declare
  failures text;
begin
  select string_agg(format('%s: expected %s, got %s', name, expected, actual), E'\n' order by seq) into failures
    from corrections_cases where expected <> actual;
  if failures is not null then
    raise exception 'OCR reading correction cases failed:%', E'\n' || failures;
  end if;
  raise notice 'OCR reading corrections: % cases passed', (select count(*) from corrections_cases);
end $$;

rollback;
