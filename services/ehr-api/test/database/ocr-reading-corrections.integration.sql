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
--   - nothing is recorded for a sensitive reading or a sensitive value saved;
--     when a later review shows a document is sensitive, by the database's
--     check or because ocr-api says so, its earlier rows and its observations
--     go in the same call; a sensitive answer left out counts as sensitive;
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
--     content is kept are refused (55000);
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
      ('ocr.record_reading_corrections(uuid,boolean)'::regprocedure,
       '{"search_path=pg_catalog, ocr, auth, platform, pg_temp"}'::text[], true),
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
       'correction_capture_test_facility')
     and privilege.privilege_type = 'EXECUTE' and privilege.grantee <> p.proowner
     and (p.proname, coalesce(grantee.rolname, 'PUBLIC')) not in (
       ('record_reading_corrections', 'hid_ocr_runtime'),
       ('correction_capture_test_facility', 'hid_ocr_runtime'),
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
           ('purge_deleted_reading_corrections', 'hid_ocr_worker'),
           ('record_correction_observations', 'hid_ocr_runtime'),
           ('purge_worker_source_document', 'hid_ocr_worker'))) <> 5 then
    raise exception 'the 0174 EXECUTE grants are incomplete';
  end if;
  -- Of the runtime roles, only the OCR API (through hid_ocr_runtime) may record.
  select string_agg(role_row.rolname, ', ') into mismatch
    from pg_roles role_row
   where role_row.rolname like 'hid\_%' and not role_row.rolsuper
     and not pg_has_role(role_row.oid, ocr_owner, 'MEMBER')
     and has_function_privilege(role_row.oid, 'ocr.record_reading_corrections(uuid,boolean)', 'EXECUTE')
     and role_row.rolname not in ('hid_ocr_runtime', 'hid_ocr_api_runtime');
  if mismatch is not null then
    raise exception 'a runtime role other than the OCR API may record reading corrections: %', mismatch;
  end if;
  if not has_function_privilege('hid_ocr_api_runtime', 'ocr.record_reading_corrections(uuid,boolean)', 'EXECUTE') then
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
       'record_correction_observations', 'purge_worker_source_document', 'correction_capture_test_facility');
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
      grant select, update on ocr.jobs, ocr.validations, ocr.extractions, ehr.documents to ocr_0174_suite_owner;
      alter table ocr.reading_corrections owner to ocr_0174_suite_owner;
      alter function ocr.record_reading_corrections(uuid,boolean) owner to ocr_0174_suite_owner;
      alter function ocr.purge_deleted_reading_corrections(integer) owner to ocr_0174_suite_owner;
      alter function ocr.purge_worker_source_document(uuid,integer,text) owner to ocr_0174_suite_owner;
      raise notice 'ocr-reading-corrections: lent to ocr_0174_suite_owner for the owner cases (owner % bypasses RLS)', owner_role;
    else
      raise notice 'ocr-reading-corrections: the owner cases run under the owner % itself', owner_role;
    end if;
    set local role hid_ocr_api_runtime;
    perform pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
      'd1743000-0000-4000-8000-000000000001');
    begin
      perform ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', false);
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
select pg_temp.corrections_check('V1: six corrected fields recorded, the note and the rest ignored',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', false) = 6);
select pg_temp.corrections_check('a replay of V1 adds nothing',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', false) = 0);
select pg_temp.corrections_check('a sensitive reading (V3) records nothing',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000003', false) = 0);
select pg_temp.corrections_check('a sensitive value saved (V9) records nothing',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000009', false) = 0);
select pg_temp.corrections_check('V4 (legal hold) records its six',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000004', false) = 6);
select pg_temp.corrections_check('V5 (claimed for deletion) records its six',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000005', false) = 6);
select pg_temp.corrections_check('V8 records its six',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000008', false) = 6);
select pg_temp.corrections_try('V2 is older than 10 minutes',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000002', false)$q$, 'P0002');
select pg_temp.corrections_try('V7 is a rejection',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000007', false)$q$, 'P0002');
select pg_temp.corrections_try('V6 is clinic B''s validation',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000006', false)$q$, 'P0002');
select pg_temp.corrections_try('an unknown validation',
  $q$select ocr.record_reading_corrections(gen_random_uuid(), false)$q$, 'P0002');
select pg_temp.corrections_try('a NULL validation',
  $q$select ocr.record_reading_corrections(null, false)$q$, '42501');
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
  ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000006', false) = 6);
select pg_temp.corrections_try('the doctor at B cannot record clinic A''s V1',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', false)$q$, 'P0002');
-- The pharmacist's membership has no ocr.validation.write.
select pg_temp.as_staff('staff:corrections-pharmacist', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000003');
select pg_temp.corrections_try('the pharmacist lacks ocr.validation.write',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', false)$q$, '42501');
reset role;
-- The worker and the other runtimes may not record.
set local role hid_ocr_worker;
select pg_temp.as_worker('workload:corrections-worker');
select pg_temp.corrections_try('the worker cannot record',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', false)$q$, '42501');
select pg_temp.corrections_try('the worker reads no row', $q$select count(*) from ocr.reading_corrections$q$, '42501');
reset role;
set local role hid_ehr_api_runtime;
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000001');
select pg_temp.corrections_try('the EHR API cannot record',
  $q$select ocr.record_reading_corrections('d1749000-0000-4000-8000-000000000001', false)$q$, '42501');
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
set local role hid_ocr_api_runtime;
select pg_temp.as_staff('staff:corrections-doctor', 'd1740000-0000-4000-8000-00000000000a',
  'd1743000-0000-4000-8000-000000000001');
select pg_temp.corrections_check('nine keys are recorded',
  ocr.record_correction_observations('d1749000-0000-4000-8000-000000000001',
    '[{"field":"strength","contextDigest":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee","readDigest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","suggestValue":"500mg",
       "sourceHandwritten":true,"readingConfidence":"check_carefully","doseSpecificFlag":true,"readBy":"reread",
       "hardPage":true},
      {"field":"name","contextDigest":null,"readDigest":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","suggestValue":null,
       "sourceHandwritten":null,"readingConfidence":null,"doseSpecificFlag":false,"readBy":null,"hardPage":null}]') = 2);
select pg_temp.corrections_check('0172''s own four-key form is still recorded',
  ocr.record_correction_observations('d1749000-0000-4000-8000-000000000001',
    '[{"field":"frequency","contextDigest":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"bd"}]') = 1);
select pg_temp.corrections_try('a readBy outside its two codes',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"readDigest":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd","suggestValue":null,
       "sourceHandwritten":true,"readingConfidence":"clear","doseSpecificFlag":true,"readBy":"third_pass","hardPage":true}]')$q$,
  '22023');
select pg_temp.corrections_try('a readingConfidence that is text from a page',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"readDigest":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd","suggestValue":null,
       "sourceHandwritten":true,"readingConfidence":"Amoxil","doseSpecificFlag":true,"readBy":"reread","hardPage":true}]')$q$,
  '22023');
select pg_temp.corrections_try('a hardPage that is not a boolean',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"readDigest":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd","suggestValue":null,
       "sourceHandwritten":true,"readingConfidence":"clear","doseSpecificFlag":true,"readBy":"reread","hardPage":"yes"}]')$q$,
  '22023');
select pg_temp.corrections_try('some of the new keys only',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"readDigest":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd","suggestValue":null,
       "hardPage":true}]')$q$, '22023');
select pg_temp.corrections_try('a strength without its medicine, in the nine-key form',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-000000000001',
    '[{"field":"strength","contextDigest":null,"readDigest":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd","suggestValue":null,
       "sourceHandwritten":true,"readingConfidence":"clear","doseSpecificFlag":true,"readBy":"reread","hardPage":true}]')$q$,
  '22023');
select pg_temp.corrections_try('an empty object',
  $q$select ocr.record_correction_observations('d1749000-0000-4000-8000-000000000001', '[{}]')$q$, '22023');
reset role;
do $$
declare
  vkey bytea := public.hmac(convert_to('d1749000-0000-4000-8000-000000000001', 'UTF8'),
    (select key from ocr.learning_key where id = 1), 'sha256');
begin
  perform pg_temp.corrections_check('the five columns are stored as sent',
    (select count(*) = 1 from ocr.correction_observations
      where validation_key = vkey and field_class = 'strength' and source_handwritten
        and reading_confidence = 'check_carefully' and dose_specific_flag and read_by = 'reread' and hard_page));
  perform pg_temp.corrections_check('nulls and false are stored as sent',
    (select count(*) = 1 from ocr.correction_observations
      where validation_key = vkey and field_class = 'name' and source_handwritten is null
        and reading_confidence is null and dose_specific_flag = false and read_by is null and hard_page is null));
  perform pg_temp.corrections_check('a four-key observation leaves the five columns empty',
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
                'ocr.reading_corrections_delete_check()']) fn
               where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                 and not pg_has_role(role_row.oid, (select relowner from pg_class where oid = 'ocr.jobs'::regclass),
                   'MEMBER')
                 and has_function_privilege(role_row.oid, fn, 'EXECUTE')));

-- 8. The list itself (hid.ocr.sensitive/v4) is checked in ocr-correction-observations.integration.sql, term by term.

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
     '[{"itemId":"it-0000000000000a01","field":"strengthText","oldValue":"50mg","newValue":"500mg"}]'::jsonb),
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
select pg_temp.corrections_check('a1: the name and frequency saved as read are not corrections',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-0000000000a1', false) = 3);
select pg_temp.corrections_check('a2: the test saved as read is not a correction',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-0000000000a2', false) = 1);
select pg_temp.corrections_check('b1: an ordinary review of document 2 records its field and an observation',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-0000000000b1', false) = 1
  and ocr.record_correction_observations('d1749000-0000-4000-8000-0000000000b1', jsonb_build_array(jsonb_build_object(
    'field', 'name', 'contextDigest', null, 'readDigest', repeat('7', 64), 'suggestValue', 'Amoxicillin'))) = 1);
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
select pg_temp.corrections_check('b2: a later review that names an ARV records nothing',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-0000000000b2', false) = 0);
reset role;
select pg_temp.corrections_check('and takes document 2''s earlier row and observation with it, and no others',
  not exists (select 1 from ocr.reading_corrections where document_id = 'd1746000-0000-4000-8000-000000000002')
  and (select count(*) from ocr.reading_corrections) = (select rows - 1 from corrections_before)
  and (select count(*) from ocr.correction_observations) = (select seen - 1 from corrections_before));
set local role hid_ocr_api_runtime;
select pg_temp.corrections_check('b3: an ordinary review after it records nothing either',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-0000000000b3', false) = 0);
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
select pg_temp.corrections_check('a3: a review ocr-api finds sensitive records nothing',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-0000000000a3', true) = 0);
reset role;
select pg_temp.corrections_check('and takes document 1''s earlier rows with it, and no others',
  not exists (select 1 from ocr.reading_corrections where document_id = 'd1746000-0000-4000-8000-000000000001')
  and (select count(*) from ocr.reading_corrections) = (select rows - own from corrections_before_a3)
  and coalesce(current_setting('app.ocr_sensitive_document', true), '') = '');
set local role hid_ocr_api_runtime;
select pg_temp.corrections_check('no answer about sensitivity records nothing',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-0000000000a3', null) = 0);
select pg_temp.corrections_check('the same review found ordinary would be recorded',
  ocr.record_reading_corrections('d1749000-0000-4000-8000-0000000000a3', false) = 1);
reset role;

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
