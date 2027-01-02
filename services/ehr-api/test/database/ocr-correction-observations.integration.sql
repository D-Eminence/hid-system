\set ON_ERROR_STOP on
-- 0172: OCR correction observations. Rollback-only. Every person, facility
-- and document here is made up (Test Patient Ngozi Example, Learning Test
-- Clinic A/B).
--
-- Proves, as the exact runtime roles (hid_ocr_api_runtime for the record
-- command, hid_ocr_worker for the purge) with the session settings each
-- service sets:
--   - the security properties, EXECUTE grants, forced row-level security, the
--     absence of any table privilege for a runtime role, one 32-byte key and
--     no column that could hold text from a page beyond the closed-list value;
--     a random row id and the day only, no time of day; policies that follow
--     the tables' owner; no migration number inside a function body;
--   - staff holding ocr.validation.write record the observations of their own
--     accepted validation of the last 10 minutes; a replay adds nothing; the
--     staff key is HMAC-SHA-256 of the account id with the stored key (the
--     same account at another facility gives the same key; another account a
--     different one), never the account id or its plain digest;
--   - refused: a membership without ocr.validation.write (42501), a session
--     without a membership (42501), another facility's or another
--     membership's validation, one older than 10 minutes and a rejected one
--     (P0002), and every malformed observation list (22023, nothing written),
--     a strength, frequency or unit without its medicine or test included;
--   - one strength read beside two medicines is stored as two keys;
--   - what may teach (review of 2026-12-28): nothing from an item whose
--     reviewer gave no reason, said the paper is out of date (also beside
--     another reason) or gave an unknown one; no strength, frequency or unit
--     of an item whose medicine or test name was itself corrected, whether the
--     corrections or only the saved entry show it; nothing for an item the
--     review or the reading does not hold; and nothing at all of a review
--     without a mark in ocr.learning_checked_reviews (55000);
--   - no runtime role reads or writes the tables directly;
--   - rows older than 180 days are purged by the record command (up to 1000)
--     and by the worker's purge; the purge is the worker's only (42501 for
--     anyone else, including the OCR API role, which has no EXECUTE), and a
--     bad limit is refused.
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
      ('ocr.record_correction_observations(uuid,jsonb)'::regprocedure,
       '{"search_path=pg_catalog, ocr, auth, platform, pg_temp"}'::text[]),
      ('ocr.purge_correction_observations(integer)'::regprocedure,
       '{"search_path=pg_catalog, ocr, auth, platform, pg_temp"}'::text[]))
      expected(proc, config) on p.oid = expected.proc
   where not p.prosecdef or p.proconfig is distinct from expected.config or p.proowner <> ocr_owner;
  if mismatch is not null then
    raise exception '0172 command security properties differ: %', mismatch;
  end if;
  select string_agg(format('%s to %s', p.oid::regprocedure, coalesce(grantee.rolname, 'PUBLIC')), '; ')
    into mismatch
    from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) privilege
    left join pg_roles grantee on grantee.oid = privilege.grantee
   where p.pronamespace = 'ocr'::regnamespace
     and p.proname in ('record_correction_observations', 'purge_correction_observations', 'learning_value_sensitive',
       'learning_plain_value', 'learning_item_teaches', 'learning_review_document')
     and privilege.privilege_type = 'EXECUTE' and privilege.grantee <> p.proowner
     and (p.proname, coalesce(grantee.rolname, 'PUBLIC')) not in (
       ('record_correction_observations', 'hid_ocr_runtime'), ('purge_correction_observations', 'hid_ocr_worker'));
  if mismatch is not null then
    raise exception 'unexpected EXECUTE grants on the 0172 commands: %', mismatch;
  end if;
  if (select count(*) from pg_proc p, aclexplode(p.proacl) privilege
       where p.pronamespace = 'ocr'::regnamespace and privilege.privilege_type = 'EXECUTE'
         and (p.proname, privilege.grantee::regrole::text) in (
           ('record_correction_observations', 'hid_ocr_runtime'),
           ('purge_correction_observations', 'hid_ocr_worker'))) <> 2 then
    raise exception 'the 0172 EXECUTE grants are incomplete';
  end if;
  select string_agg(format('%s %s %s', role_row.rolname, privilege, table_name), '; ') into mismatch
    from pg_roles role_row
    cross join unnest(array['ocr.learning_key', 'ocr.correction_observations', 'ocr.learning_checked_reviews']) table_name
    cross join unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER']) privilege
   where role_row.rolname like 'hid\_%' and not role_row.rolsuper
     and not pg_has_role(role_row.oid, (select relowner from pg_class where oid = table_name::regclass), 'MEMBER')
     and has_table_privilege(role_row.oid, table_name, privilege);
  if mismatch is not null then
    raise exception 'a runtime role has a privilege on a 0172 table: %', mismatch;
  end if;
  -- The rows' order and time of day are not kept: a random id, and the day.
  if (select array_agg(column_name || ':' || data_type order by column_name) from information_schema.columns
       where table_schema = 'ocr' and table_name = 'correction_observations'
         and (column_name in ('id', 'observed_on') or data_type like 'timestamp%'))
     is distinct from array['id:uuid', 'observed_on:date']
     or pg_get_serial_sequence('ocr.correction_observations', 'id') is not null then
    raise exception 'ocr.correction_observations must keep a random id and the day only';
  end if;
  -- The policies follow the tables' owner (no role name written in them).
  if (select count(*) from pg_policy p
       where p.polrelid in ('ocr.learning_key'::regclass, 'ocr.correction_observations'::regclass,
                            'ocr.learning_checked_reviews'::regclass)
         and pg_get_expr(p.polqual, p.polrelid) like '%relowner%'
         and pg_get_expr(p.polqual, p.polrelid) = pg_get_expr(p.polwithcheck, p.polrelid)) <> 3 then
    raise exception 'the 0172 policies must compare the running role with the table''s owner';
  end if;
  -- No function body names a migration number, so a renumbering cannot move a
  -- body that a later file pins by md5.
  select string_agg(p.oid::regprocedure::text, ', ') into mismatch from pg_proc p
   where p.pronamespace = 'ocr'::regnamespace and p.prosrc ~ '\m0[0-9]{3}\M'
     and p.proname in ('record_correction_observations', 'purge_correction_observations', 'learning_value_sensitive',
       'learning_plain_value', 'learning_item_teaches', 'learning_review_document');
  if mismatch is not null then
    raise exception 'a function body names a migration number: %', mismatch;
  end if;
  if (select count(*) from pg_class c
       where c.oid in ('ocr.learning_key'::regclass, 'ocr.correction_observations'::regclass,
                       'ocr.learning_checked_reviews'::regclass)
         and c.relrowsecurity and c.relforcerowsecurity
         and not exists (select 1 from aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
                          where a.grantee <> c.relowner)
         and (select count(*) from pg_policy p where p.polrelid = c.oid) = 1) <> 3 then
    raise exception 'the 0172 tables must force row-level security, grant nothing and have one owner policy';
  end if;
  if (select count(*) from ocr.learning_key where id = 1 and octet_length(key) = 32) <> 1 then
    raise exception 'ocr.learning_key must hold exactly one 32-byte key';
  end if;
  -- A mark says that somebody looked, never what was found: ids, a time, and whether a reading was left unlooked at.
  if (select array_agg(column_name || ':' || data_type order by column_name) from information_schema.columns
       where table_schema = 'ocr' and table_name = 'learning_checked_reviews')
     is distinct from array['checked_at:timestamp with time zone', 'document_id:uuid', 'facility_id:uuid',
       'reading_unchecked:boolean', 'validation_id:uuid'] then
    raise exception 'ocr.learning_checked_reviews may hold ids, a time and one flag only';
  end if;
  -- Nothing can hold text from a page: the only text columns are field_class
  -- (six codes) and suggest_value (a closed-list value), both constrained, and
  -- 0174's reading_confidence and read_by (two codes each).
  if exists (select 1 from information_schema.columns
              where table_schema = 'ocr' and table_name = 'correction_observations'
                and data_type in ('text', 'jsonb', 'json', 'character varying')
                and column_name not in ('suggest_value', 'field_class', 'reading_confidence', 'read_by'))
     or (select count(*) from pg_constraint
          where conrelid = 'ocr.correction_observations'::regclass and contype = 'c'
            and pg_get_constraintdef(oid) in (
              'CHECK (((reading_confidence IS NULL) OR (reading_confidence = ANY (ARRAY[''clear''::text, ''check_carefully''::text]))))',
              'CHECK (((read_by IS NULL) OR (read_by = ANY (ARRAY[''first_pass''::text, ''reread''::text]))))')) <> 2
     or exists (select 1 from information_schema.columns
                 where table_schema = 'ocr' and table_name = 'correction_observations'
                   and column_name = 'validation_key' and data_type <> 'bytea') then
    raise exception 'ocr.correction_observations has a free-text column beyond suggest_value';
  end if;
  if exists (select 1 from pg_constraint
              where conrelid = 'ocr.correction_observations'::regclass and contype = 'f'
                and confrelid <> 'identity.facilities'::regclass) then
    raise exception 'ocr.correction_observations may reference only identity.facilities';
  end if;
end $$;

-- Fixtures (triggers and references skipped while they are inserted).
set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  ('d1180000-0000-4000-8000-000000000001', 'Learning Test Organization', 'learning-test-organization');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('d1180000-0000-4000-8000-00000000000a', 'd1180000-0000-4000-8000-000000000001', 'Learning Test Clinic A',
   'LEARNING-A', 'Africa/Lagos', true, 'verified'),
  ('d1180000-0000-4000-8000-00000000000b', 'd1180000-0000-4000-8000-000000000001', 'Learning Test Clinic B',
   'LEARNING-B', 'Africa/Lagos', true, 'verified');
insert into auth.accounts (id, subject, email, display_name, status) values
  ('d1181000-0000-4000-8000-000000000001', 'staff:learning-doctor', 'learning-doctor@example.invalid', 'Learning Doctor', 'active'),
  ('d1181000-0000-4000-8000-000000000002', 'staff:learning-nurse', 'learning-nurse@example.invalid', 'Learning Nurse', 'active'),
  ('d1181000-0000-4000-8000-000000000003', 'staff:learning-pharmacist', 'learning-pharmacist@example.invalid', 'Learning Pharmacist', 'active'),
  ('d1181000-0000-4000-8000-000000000004', 'workload:learning-worker', null, 'Learning Worker', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role) values
  ('d1182000-0000-4000-8000-000000000001', 'd1181000-0000-4000-8000-000000000001', 'Learning Doctor',
   'learning-doctor@example.invalid', 'verified', 'doctor'),
  ('d1182000-0000-4000-8000-000000000002', 'd1181000-0000-4000-8000-000000000002', 'Learning Nurse',
   'learning-nurse@example.invalid', 'verified', 'nurse'),
  ('d1182000-0000-4000-8000-000000000003', 'd1181000-0000-4000-8000-000000000003', 'Learning Pharmacist',
   'learning-pharmacist@example.invalid', 'verified', 'pharmacist');
-- Memberships: doctor at A (1) and B (4); nurse at A (2); pharmacist at A (3).
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, active)
select ('d1183000-0000-4000-8000-00000000000' || m.n)::uuid, ('d1182000-0000-4000-8000-00000000000' || m.staff)::uuid,
       ('d1181000-0000-4000-8000-00000000000' || m.staff)::uuid, 'd1180000-0000-4000-8000-000000000001',
       ('d1180000-0000-4000-8000-00000000000' || m.facility)::uuid, m.role, m.role, true
  from (values (1, 1, 'a', 'doctor'), (2, 2, 'a', 'nurse'), (3, 3, 'a', 'pharmacist'), (4, 1, 'b', 'doctor'))
       m(n, staff, facility, role);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select ('d1184000-0000-4000-8000-00000000000' || m.n)::uuid, ('d1181000-0000-4000-8000-00000000000' || m.staff)::uuid,
       m.role, 'facility', ('d1183000-0000-4000-8000-00000000000' || m.n)::uuid,
       ('d1180000-0000-4000-8000-00000000000' || m.facility)::uuid, 'Synthetic learning test'
  from (values (1, 1, 'a', 'doctor'), (2, 2, 'a', 'nurse'), (3, 3, 'a', 'pharmacist'), (4, 1, 'b', 'doctor'))
       m(n, staff, facility, role);
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason) values
  ('d1184000-0000-4000-8000-000000000009', 'd1181000-0000-4000-8000-000000000004', 'ocr_worker', 'platform',
   'Synthetic learning worker');
insert into identity.patients (id, hid_code, first_name, last_name, full_name, status) values
  ('d1185000-0000-4000-8000-000000000001', 'HID-LRNTST', 'Ngozi', 'Example', 'Test Patient Ngozi Example', 'active');
-- Documents, jobs and extractions 1-8 (6 at clinic B; 7 for what may teach; 8's review was never checked). The reading:
-- it-1 a medicine whose name was read wrongly, it-2 one whose name was read rightly, it-3 and it-4 more of those, it-5
-- and it-6 laboratory results.
insert into ehr.documents (id, patient_id, facility_id, created_by, created_by_membership_id, original_file_name,
  storage_bucket, storage_key, object_version_id, declared_media_type, size_bytes, sha256_hex, status,
  retention_class)
select ('d1186000-0000-4000-8000-00000000000' || n)::uuid, 'd1185000-0000-4000-8000-000000000001',
       case when n = 6 then 'd1180000-0000-4000-8000-00000000000b' else 'd1180000-0000-4000-8000-00000000000a' end::uuid,
       'd1181000-0000-4000-8000-000000000001',
       case when n = 6 then 'd1183000-0000-4000-8000-000000000004' else 'd1183000-0000-4000-8000-000000000001' end::uuid,
       'learning-paper-record-' || n || '.pdf', 'synthetic-bucket', 'synthetic/learning-' || n || '.pdf',
       'learning-v' || n, 'application/pdf', 2048, repeat(n::text, 64), 'uploaded', 'clinical_record'
  from generate_series(1, 8) n;
insert into ocr.jobs (id, facility_id, document_id, patient_id, source_object_version_id, source_sha256_hex,
  idempotency_key, request_sha256, provider, max_attempts, created_by, created_by_membership_id, correlation_id,
  status, attempt_count, completed_at)
select ('d1187000-0000-4000-8000-00000000000' || n)::uuid,
       case when n = 6 then 'd1180000-0000-4000-8000-00000000000b' else 'd1180000-0000-4000-8000-00000000000a' end::uuid,
       ('d1186000-0000-4000-8000-00000000000' || n)::uuid, 'd1185000-0000-4000-8000-000000000001',
       'learning-v' || n, repeat(n::text, 64), 'learning-fixture-000' || n, repeat('e', 64), 'learning-provider', 3,
       'd1181000-0000-4000-8000-000000000001',
       case when n = 6 then 'd1183000-0000-4000-8000-000000000004' else 'd1183000-0000-4000-8000-000000000001' end::uuid,
       'learning-fixture', case when n = 4 then 'rejected' else 'validated' end, 1, clock_timestamp()
  from generate_series(1, 8) n;
insert into ocr.extractions (id, job_id, facility_id, document_id, patient_id, extraction_version, attempt_no,
  provider, provider_model, provider_result_key, content_sha256, source_object_version_id, source_sha256_hex,
  raw_text, structured_payload, confidence, provenance)
select ('d1188000-0000-4000-8000-00000000000' || n)::uuid, ('d1187000-0000-4000-8000-00000000000' || n)::uuid,
       case when n = 6 then 'd1180000-0000-4000-8000-00000000000b' else 'd1180000-0000-4000-8000-00000000000a' end::uuid,
       ('d1186000-0000-4000-8000-00000000000' || n)::uuid, 'd1185000-0000-4000-8000-000000000001', 1, 1,
       'learning-provider', 'synthetic-model', 'learning-result-' || n, repeat('a', 64), 'learning-v' || n,
       repeat(n::text, 64), 'Fictional reading line', jsonb_build_object(
         'contract', 'hid-paper-reading-v2', 'pages', '[]'::jsonb, 'items', (
           select jsonb_agg(jsonb_build_object('id', item.id, 'kind', item.kind, 'fields', item.fields))
             from (values
               ('it-1', 'medicine', '{"name":"Amoxicilin","strength":"50mg","frequency":"tds"}'::jsonb),
               ('it-2', 'medicine', '{"name":"Ciprofloxacin","strength":"50mg","frequency":"bd"}'::jsonb),
               ('it-3', 'medicine', '{"name":"Atenolol","strength":"50mg","frequency":"od"}'::jsonb),
               ('it-4', 'medicine', '{"name":"Lisinopril","strength":"5mg","frequency":"od"}'::jsonb),
               ('it-5', 'lab_result', '{"test":"Urea","value":"4.5","unit":"mmol"}'::jsonb),
               ('it-6', 'lab_result', '{"test":"Urca","value":"4.5","unit":"mmol"}'::jsonb))
               item(id, kind, fields))), 0.9,
       '{"processingContract":"hid-textract-v2"}'::jsonb
  from generate_series(1, 8) n;
-- Validations: V1 the doctor's at A now; V2 the doctor's at A 20 minutes ago;
-- V3 the nurse's at A now; V4 the doctor's rejection at A now; V5 the
-- pharmacist's at A now; V6 the doctor's at B now; V7 and V8 the doctor's at A now. The reviewer said it-1 and it-2
-- were misread; it-1's name is corrected, it-2's kept.
insert into ocr.validations (id, job_id, facility_id, extraction_id, validation_version, validated_payload,
  corrections, reason, validated_by, validated_by_membership_id, disposition, target_domain, candidate_type,
  accepted_fields, rejected_fields, provenance, idempotency_key, request_sha256, created_at)
select ('d1189000-0000-4000-8000-00000000000' || v.n)::uuid, ('d1187000-0000-4000-8000-00000000000' || v.n)::uuid,
       ('d1180000-0000-4000-8000-00000000000' || v.facility)::uuid,
       ('d1188000-0000-4000-8000-00000000000' || v.n)::uuid, 1, '{}'::jsonb,
       '[{"itemId":"it-1","field":"medicationText","oldValue":"Amoxicilin","newValue":"Amoxicillin","fields":["name"],"changeReason":"misread"},
         {"itemId":"it-1","field":"strengthText","oldValue":"50mg","newValue":"500mg","fields":["strength"]},
         {"itemId":"it-2","field":"strengthText","oldValue":"50mg","newValue":"500mg","fields":["strength"],"changeReason":"misread"}]'::jsonb,
       'Reviewer checked the fictional page', ('d1181000-0000-4000-8000-00000000000' || v.staff)::uuid,
       ('d1183000-0000-4000-8000-00000000000' || v.membership)::uuid, v.disposition, 'PHARMACY', 'historical_medication_evidence',
       '{"medications":[{"itemId":"it-1","medicationText":"Amoxicillin","strengthText":"500mg"},
                        {"itemId":"it-2","medicationText":" ciprofloxacin.","strengthText":"500mg"}]}'::jsonb,
       '[]'::jsonb, '{"source":"human_review"}'::jsonb, 'learning-validation-' || v.n || 'xxxxx',
       repeat('b', 64), clock_timestamp() - v.age
  from (values (1, 'a', 1, 1, 'validated', interval '0'), (2, 'a', 1, 1, 'validated', interval '20 minutes'),
               (3, 'a', 2, 2, 'validated', interval '0'), (4, 'a', 1, 1, 'rejected', interval '0'),
               (5, 'a', 3, 3, 'validated', interval '0'), (6, 'b', 1, 4, 'validated', interval '0'),
               (7, 'a', 1, 1, 'validated', interval '0'), (8, 'a', 1, 1, 'validated', interval '0'))
       v(n, facility, staff, membership, disposition, age);
-- Checked and found ordinary (the mark ocr.learning_review_check writes), all but V8.
insert into ocr.learning_checked_reviews (validation_id, facility_id, document_id)
select validation.id, validation.facility_id, job.document_id
  from ocr.validations validation join ocr.jobs job on job.id = validation.job_id
 where validation.id::text like 'd1189000-%' and validation.id <> 'd1189000-0000-4000-8000-000000000008';
-- An old observation (181 days) at A and one of 179 days, for the purges.
insert into ocr.correction_observations (facility_id, field_class, read_digest, suggest_value, staff_key,
  validation_key, observed_on)
select 'd1180000-0000-4000-8000-00000000000a', 'name', decode(repeat(to_hex(n), 64 / length(to_hex(n))), 'hex'),
       'Amoxicillin', decode(repeat('f', 64), 'hex'), public.digest(gen_random_uuid()::text, 'sha256'),
       (clock_timestamp() at time zone 'UTC')::date - age
  from (values (1, 181), (2, 181), (3, 179)) old(n, age);
set local session_replication_role = origin;

create temporary table learning_cases (name text primary key, expected text, actual text) on commit drop;
grant all on learning_cases to public;
-- Runs one statement; records the SQLSTATE it raised (or 'ok').
create function pg_temp.learning_try(case_name text, statement text, expected text) returns void
language plpgsql as $$
declare
  outcome text := 'ok';
begin
  begin
    execute statement;
  exception when others then
    outcome := sqlstate;
  end;
  insert into learning_cases (name, expected, actual) values (case_name, expected, outcome);
end $$;
create function pg_temp.learning_check(case_name text, ok boolean) returns void language plpgsql as $$
begin
  insert into learning_cases (name, expected, actual) values (case_name, 'true', coalesce(ok, false)::text);
end $$;
create function pg_temp.as_staff(subject text, facility text, membership text) returns void language sql as $$
  select set_config('app.actor_subject', subject, true), set_config('app.facility_id', facility, true),
    set_config('app.membership_id', membership, true), set_config('app.correlation_id', 'learning-suite-staff', true),
    set_config('app.purpose_of_use', 'healthcare-operations', true);
$$;
create function pg_temp.as_worker(subject text) returns void language sql as $$
  select set_config('app.actor_subject', subject, true), set_config('app.facility_id', '', true),
    set_config('app.membership_id', '', true), set_config('app.correlation_id', 'learning-suite-worker', true);
$$;
-- The keyed forms 0172 stores (computed as the suite's owner).
create function pg_temp.vkey(validation text) returns bytea language sql as $$
  select public.hmac(convert_to(validation, 'UTF8'), (select key from ocr.learning_key where id = 1), 'sha256')
$$;
create function pg_temp.dkey(digest_hex text) returns bytea language sql as $$
  select public.hmac(decode(digest_hex, 'hex'), (select key from ocr.learning_key where id = 1), 'sha256')
$$;
grant execute on function pg_temp.learning_try(text, text, text), pg_temp.learning_check(text, boolean),
  pg_temp.as_staff(text, text, text), pg_temp.as_worker(text) to public;


-- The OCR API records.
set local role hid_ocr_api_runtime;
select pg_temp.as_staff('staff:learning-doctor', 'd1180000-0000-4000-8000-00000000000a',
  'd1183000-0000-4000-8000-000000000001');
do $$
begin
  perform pg_temp.learning_check('doctor records two observations of V1',
    ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
      '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","suggestValue":"Amoxicillin"},
        {"field":"strength","contextDigest":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee","itemId":"it-2","readDigest":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","suggestValue":null}]') = 2);
  perform pg_temp.learning_check('a replay adds nothing',
    ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
      '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","suggestValue":"Amoxicillin"}]') = 0);
  perform pg_temp.learning_check('an empty list records nothing',
    ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001', '[]') = 0);
end $$;
select pg_temp.learning_try('V2 is older than 10 minutes',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000002', '[]')$q$, 'P0002');
select pg_temp.learning_try('V4 is a rejection',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000004', '[]')$q$, 'P0002');
select pg_temp.learning_try('V3 is the nurse''s validation',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000003', '[]')$q$, 'P0002');
select pg_temp.learning_try('V6 is clinic B''s validation',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000006', '[]')$q$, 'P0002');
select pg_temp.learning_try('an unknown validation',
  $q$select ocr.record_correction_observations(gen_random_uuid(), '[]')$q$, 'P0002');
select pg_temp.learning_try('a NULL validation',
  $q$select ocr.record_correction_observations(null, '[]')$q$, '42501');
-- Malformed lists: nothing is written.
select pg_temp.learning_try('not an array',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001', '{}')$q$, '22023');
select pg_temp.learning_try('NULL list',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001', null)$q$, '22023');
select pg_temp.learning_try('an extra key',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"Amoxicillin","text":"Ngozi"}]')$q$, '22023');
select pg_temp.learning_try('a missing key',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"}]')$q$, '22023');
select pg_temp.learning_try('an observation that names no item',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"Amoxicillin"}]')$q$, '22023');
select pg_temp.learning_try('an item id that is not a text',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"itemId":1,"readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"Amoxicillin"}]')$q$, '22023');
select pg_temp.learning_try('a review nobody checked (V8, no mark)',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000008',
    '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"Amoxicillin"}]')$q$, '55000');
select pg_temp.learning_try('an unknown field class',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"patientName","contextDigest":null,"itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":null}]')$q$, '22023');
select pg_temp.learning_try('a digest that is not 64 lower-case hex digits',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"CCCC","suggestValue":null}]')$q$, '22023');
select pg_temp.learning_try('a suggested value with a line break',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"Amoxicillin\nNgozi"}]')$q$, '22023');
select pg_temp.learning_try('a suggested value of 121 characters',
  format($q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"%s"}]')$q$,
    repeat('a', 121)), '22023');
-- The database's own sensitive-class check (hid.ocr.sensitive/v9), behind ocr-api's.
select pg_temp.learning_try('a sensitive generic as the suggested value',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"Lamivudine"}]')$q$, '22023');
select pg_temp.learning_try('an ARV brand as the suggested value, any case',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"TRUVADA"}]')$q$, '22023');
select pg_temp.learning_try('a sensitive test name as the suggested value',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"test","contextDigest":null,"itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"Hb genotype"}]')$q$, '22023');
select pg_temp.learning_try('PrEP among ordinary values refuses the whole list',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd","suggestValue":"Amoxicillin"},
      {"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"PrEP"}]')$q$, '22023');
select pg_temp.learning_try('a numeric suggested value',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":5}]')$q$, '22023');
select pg_temp.learning_try('201 observations',
  format($q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001', %L)$q$,
    (select jsonb_agg(jsonb_build_object('field', 'name', 'contextDigest', null, 'itemId', 'it-1', 'readDigest', lpad(to_hex(n), 64, '0'), 'suggestValue', null))
       from generate_series(1, 201) n)::text), '22023');
-- A strength, frequency or unit needs its medicine or test; nothing else may name one.
select pg_temp.learning_try('a strength without its medicine',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"strength","contextDigest":null,"itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"500mg"}]')$q$, '22023');
select pg_temp.learning_try('a unit whose context is not a digest',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"unit","contextDigest":"Haemoglobin","itemId":"it-2","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"g/dl"}]')$q$, '22023');
select pg_temp.learning_try('a name with a context',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"name","contextDigest":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee","itemId":"it-2","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"Amoxicillin"}]')$q$, '22023');
select pg_temp.learning_try('the shape without a context',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field" : "name","itemId":"it-1","readDigest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","suggestValue":"Amoxicillin"}]')$q$, '22023');
select pg_temp.learning_check('one strength read beside two medicines is two rows',
  ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001',
    '[{"field":"strength","contextDigest":"1111111111111111111111111111111111111111111111111111111111111111","itemId":"it-2","readDigest":"9999999999999999999999999999999999999999999999999999999999999999","suggestValue":"500mg"},
      {"field":"strength","contextDigest":"2222222222222222222222222222222222222222222222222222222222222222","itemId":"it-2","readDigest":"9999999999999999999999999999999999999999999999999999999999999999","suggestValue":null}]') = 2);
-- No direct table access.
select pg_temp.learning_try('the OCR API reads no observation',
  $q$select count(*) from ocr.correction_observations$q$, '42501');
select pg_temp.learning_try('the OCR API reads no key', $q$select key from ocr.learning_key$q$, '42501');
select pg_temp.learning_try('the OCR API cannot purge',
  $q$select ocr.purge_correction_observations(10)$q$, '42501');
-- The doctor at clinic B records V6 there (same account, same staff key).
select pg_temp.as_staff('staff:learning-doctor', 'd1180000-0000-4000-8000-00000000000b',
  'd1183000-0000-4000-8000-000000000004');
select pg_temp.learning_check('doctor at B records V6',
  ocr.record_correction_observations('d1189000-0000-4000-8000-000000000006',
    '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","suggestValue":"Amoxicillin"}]') = 1);
select pg_temp.learning_try('the doctor at B cannot record clinic A''s V1',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001', '[]')$q$, 'P0002');
-- The nurse records V3.
select pg_temp.as_staff('staff:learning-nurse', 'd1180000-0000-4000-8000-00000000000a',
  'd1183000-0000-4000-8000-000000000002');
select pg_temp.learning_check('nurse records V3',
  ocr.record_correction_observations('d1189000-0000-4000-8000-000000000003',
    '[{"field":"name","contextDigest":null,"itemId":"it-1","readDigest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","suggestValue":"Amoxicillin"}]') = 1);
-- The pharmacist's membership has no ocr.validation.write.
select pg_temp.as_staff('staff:learning-pharmacist', 'd1180000-0000-4000-8000-00000000000a',
  'd1183000-0000-4000-8000-000000000003');
select pg_temp.learning_try('the pharmacist lacks ocr.validation.write',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000005', '[]')$q$, '42501');
-- No membership in the session.
select pg_temp.as_staff('staff:learning-doctor', 'd1180000-0000-4000-8000-00000000000a', '');
select pg_temp.learning_try('a session without a membership',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001', '[]')$q$, '42501');
-- The worker may not record.
reset role;
set local role hid_ocr_worker;
select pg_temp.as_worker('workload:learning-worker');
select pg_temp.learning_try('the worker cannot record',
  $q$select ocr.record_correction_observations('d1189000-0000-4000-8000-000000000001', '[]')$q$, '42501');
reset role;

-- What was stored (as the owner).
do $$
declare
  learning_key bytea := (select key from ocr.learning_key where id = 1);
  doctor_key bytea := public.hmac(convert_to('d1181000-0000-4000-8000-000000000001', 'UTF8'),
    (select key from ocr.learning_key where id = 1), 'sha256');
  nurse_key bytea := public.hmac(convert_to('d1181000-0000-4000-8000-000000000002', 'UTF8'),
    (select key from ocr.learning_key where id = 1), 'sha256');
begin
  perform pg_temp.learning_check('V1 stored once per field, with the facility and values given',
    (select count(*) = 4 and count(*) filter (where field_class = 'name' and suggest_value = 'Amoxicillin') = 1
            and count(*) filter (where field_class = 'strength' and suggest_value is null) = 2
            and bool_and(observed_on = (clock_timestamp() at time zone 'UTC')::date)
            and bool_and(facility_id = 'd1180000-0000-4000-8000-00000000000a')
       from ocr.correction_observations where validation_key = pg_temp.vkey('d1189000-0000-4000-8000-000000000001')));
  perform pg_temp.learning_check('the staff key is the HMAC of the doctor''s account, at A and at B',
    (select bool_and(staff_key = doctor_key) and count(*) = 5 from ocr.correction_observations
      where validation_key in (pg_temp.vkey('d1189000-0000-4000-8000-000000000001'),
                               pg_temp.vkey('d1189000-0000-4000-8000-000000000006'))));
  perform pg_temp.learning_check('the nurse has another staff key',
    (select staff_key = nurse_key and staff_key <> doctor_key from ocr.correction_observations
      where validation_key = pg_temp.vkey('d1189000-0000-4000-8000-000000000003')));
  perform pg_temp.learning_check('the staff key is not the account id''s plain digest',
    doctor_key <> public.digest('d1181000-0000-4000-8000-000000000001', 'sha256')
    and doctor_key <> public.digest(convert_to('d1181000-0000-4000-8000-000000000001', 'UTF8'), 'sha256'));
  perform pg_temp.learning_check('the record command purged the rows older than 180 days only',
    (select count(*) = 1 from ocr.correction_observations where observed_on < (clock_timestamp() at time zone 'UTC')::date - 178));
  perform pg_temp.learning_check('no malformed list wrote anything',
    not exists (select 1 from ocr.correction_observations
                 where read_digest = pg_temp.dkey(repeat('c', 64)) or read_digest = decode(repeat('c', 64), 'hex')));
  perform pg_temp.learning_check('the read digest is stored as its HMAC under the key, never as sent',
    exists (select 1 from ocr.correction_observations where read_digest = pg_temp.dkey(repeat('a', 64)))
    and not exists (select 1 from ocr.correction_observations where read_digest = decode(repeat('a', 64), 'hex')));
  perform pg_temp.learning_check('a strength is stored under the digest of its value and its medicine',
    (select count(*) = 2 from ocr.correction_observations where read_digest in (
      pg_temp.dkey(repeat('9', 64) || repeat('1', 64)), pg_temp.dkey(repeat('9', 64) || repeat('2', 64))))
    and not exists (select 1 from ocr.correction_observations where read_digest = pg_temp.dkey(repeat('9', 64))));
  perform pg_temp.learning_check('no row holds a validation id',
    not exists (select 1 from information_schema.columns where table_schema = 'ocr'
                 and table_name = 'correction_observations' and data_type = 'uuid'
                 and column_name not in ('id', 'facility_id')));
  if learning_key is null then raise exception 'no key'; end if;
end $$;

-- What may teach. V7's review is rewritten for each case; the observation sent is always a well-formed one.
create function pg_temp.teaches(corrections jsonb, accepted jsonb, item text, field text) returns integer
language plpgsql as $$
declare
  recorded integer;
begin
  update ocr.validations set corrections = teaches.corrections, accepted_fields = teaches.accepted
   where id = 'd1189000-0000-4000-8000-000000000007';
  delete from ocr.correction_observations where validation_key = pg_temp.vkey('d1189000-0000-4000-8000-000000000007');
  perform pg_temp.as_staff('staff:learning-doctor', 'd1180000-0000-4000-8000-00000000000a',
    'd1183000-0000-4000-8000-000000000001');
  execute 'set local role hid_ocr_api_runtime';
  recorded := ocr.record_correction_observations('d1189000-0000-4000-8000-000000000007', jsonb_build_array(
    jsonb_build_object('field', field, 'itemId', item, 'readDigest', repeat('4', 64), 'suggestValue', null,
      'contextDigest', case when field in ('strength', 'frequency', 'unit') then repeat('5', 64) end)));
  execute 'reset role';
  return recorded;
end $$;
set local session_replication_role = replica;
do $$
declare
  entry record;
  kept constant jsonb := '{"medications":[{"itemId":"it-3","medicationText":"Atenolol","strengthText":"100mg"},
      {"itemId":"it-4","medicationText":"Lisinopril","strengthText":"10mg"}],
    "observations":[{"itemId":"it-5","testName":"urea","valueText":"4.5 mmol/L"},
      {"itemId":"it-6","testName":"Urea","valueText":"4.5 mmol/L"}]}';
begin
  for entry in select * from (values
    ('misread: a strength teaches', '[{"itemId":"it-3","field":"strengthText","changeReason":"misread"}]', 'it-3', 'strength', 1),
    ('misread on the item''s first correction stands for its other fields',
     '[{"itemId":"it-3","field":"strengthText","changeReason":"misread"},{"itemId":"it-3","field":"frequencyText"}]', 'it-3', 'frequency', 1),
    ('B2: no reason teaches nothing', '[{"itemId":"it-3","field":"strengthText"}]', 'it-3', 'strength', 0),
    ('B2: a null reason teaches nothing', '[{"itemId":"it-3","field":"strengthText","changeReason":null}]', 'it-3', 'strength', 0),
    ('B2: a clinical update teaches nothing', '[{"itemId":"it-3","field":"strengthText","changeReason":"clinical_update"}]', 'it-3', 'strength', 0),
    ('B2: nor does a name changed by one', '[{"itemId":"it-3","field":"medicationText","changeReason":"clinical_update"}]', 'it-3', 'name', 0),
    ('B2: nor both reasons together', '[{"itemId":"it-3","field":"strengthText","changeReason":"misread"},
       {"itemId":"it-3","field":"frequencyText","changeReason":"clinical_update"}]', 'it-3', 'strength', 0),
    ('B2: nor an unknown reason', '[{"itemId":"it-3","field":"strengthText","changeReason":"other"}]', 'it-3', 'strength', 0),
    ('B2: nor another item''s reason', '[{"itemId":"it-4","field":"strengthText","changeReason":"misread"},
       {"itemId":"it-3","field":"strengthText"}]', 'it-3', 'strength', 0),
    ('B1: a corrected name still teaches the name', '[{"itemId":"it-3","field":"medicationText","fields":["name"],"changeReason":"misread"}]', 'it-3', 'name', 1),
    ('B1: but not the strength beside it', '[{"itemId":"it-3","field":"medicationText","changeReason":"misread"},
       {"itemId":"it-3","field":"strengthText"}]', 'it-3', 'strength', 0),
    ('B1: nor the frequency', '[{"itemId":"it-3","field":"strengthText","fields":["name","strength"],"changeReason":"misread"}]', 'it-3', 'frequency', 0),
    ('B1: a unit beside a test kept as read teaches', '[{"itemId":"it-5","field":"result","changeReason":"misread"}]', 'it-5', 'unit', 1),
    ('B1: not beside a test saved under another name, though no correction says so',
     '[{"itemId":"it-6","field":"result","changeReason":"misread"}]', 'it-6', 'unit', 0),
    ('B1: nor one whose test was corrected', '[{"itemId":"it-5","field":"test","changeReason":"misread"}]', 'it-5', 'unit', 0),
    ('D9: a strength that differs, where only the frequency was named', '[{"itemId":"it-3","field":"frequencyText","changeReason":"misread"}]', 'it-3', 'strength', 0),
    ('D9: nor where only the whole reading was', '[{"itemId":"it-3","field":"reading","changeReason":"misread"}]', 'it-3', 'strength', 0),
    ('D9: nor another item''s field', '[{"itemId":"it-3","field":"frequencyText","changeReason":"misread"},
       {"itemId":"it-4","field":"strengthText"}]', 'it-3', 'strength', 0),
    ('D9: a field named by its class teaches', '[{"itemId":"it-3","fields":["dose","strength"],"changeReason":"misread"}]', 'it-3', 'strength', 1),
    ('D9: a test named by its class teaches', '[{"itemId":"it-6","fields":["name"],"changeReason":"misread"}]', 'it-6', 'test', 1),
    ('D9: a test''s name says nothing of a unit', '[{"itemId":"it-5","field":"test","fields":[],"changeReason":"misread"}]', 'it-5', 'unit', 0),
    ('D9: a diagnosis teaches nothing', '[{"itemId":"it-3","field":"reading","fields":["diagnosis"],"changeReason":"misread"}]', 'it-3', 'name', 0),
    ('an item the review saved nothing for', '[{"itemId":"it-2","field":"strengthText","changeReason":"misread"}]', 'it-2', 'strength', 0),
    ('an item the reading does not hold', '[{"itemId":"it-9","field":"strengthText","changeReason":"misread"}]', 'it-9', 'strength', 0)) c(name, corrections, item, field, expected)
  loop
    perform pg_temp.learning_check('teaches: ' || entry.name,
      pg_temp.teaches(entry.corrections::jsonb, kept, entry.item, entry.field) = entry.expected);
  end loop;
  perform pg_temp.learning_check('teaches: a medicine saved under another name, though no correction says so',
    pg_temp.teaches('[{"itemId":"it-3","field":"strengthText","changeReason":"misread"}]',
      '{"medications":[{"itemId":"it-3","medicationText":"Amlodipine","strengthText":"5mg"}]}', 'it-3', 'strength') = 0);
  perform pg_temp.learning_check('teaches: nor where one of two saved entries has another name',
    pg_temp.teaches('[{"itemId":"it-3","field":"strengthText","changeReason":"misread"}]',
      '{"medications":[{"itemId":"it-3","medicationText":"Atenolol"},{"itemId":"it-3","medicationText":"Amlodipine"}]}',
      'it-3', 'strength') = 0);
  perform pg_temp.learning_check('teaches: D9: nor a strength saved beside a dose, which may be the amount read',
    pg_temp.teaches('[{"itemId":"it-3","field":"strengthText","changeReason":"misread"}]',
      '{"medications":[{"itemId":"it-3","medicationText":"Atenolol","strengthText":"100mg","doseText":"50mg"}]}',
      'it-3', 'strength') = 0
    and pg_temp.teaches('[{"itemId":"it-3","field":"strengthText","changeReason":"misread"}]',
      '{"medications":[{"itemId":"it-3","medicationText":"Atenolol","strengthText":"100mg","doseText":" "}]}',
      'it-3', 'strength') = 1
    and pg_temp.teaches('[{"itemId":"it-3","field":"frequencyText","changeReason":"misread"}]',
      '{"medications":[{"itemId":"it-3","medicationText":"Atenolol","frequencyText":"bd","doseText":"50mg"}]}',
      'it-3', 'frequency') = 1);
end $$;
set local session_replication_role = origin;
delete from ocr.correction_observations where validation_key = pg_temp.vkey('d1189000-0000-4000-8000-000000000007');
select pg_temp.learning_check('a value saved as it was read: case, white space and a closing stop do not count, a space between digits does',
  ocr.learning_plain_value(E' 5 MG.\n') = ocr.learning_plain_value('5mg')
  and ocr.learning_plain_value(U&'500\00A0mg') = '500mg'
  and ocr.learning_plain_value('1 1/2 tab') <> ocr.learning_plain_value('11/2 tab')
  and ocr.learning_plain_value('0.5mg') <> ocr.learning_plain_value('5mg')
  and ocr.learning_plain_value(null) = '');
-- P1: the time a long run of commas takes grows with its length, not with its square.
set local statement_timeout = '5s';
select pg_temp.learning_try('a value of 200,000 commas costs no time',
  $q$select ocr.learning_plain_value('x' || repeat(',', 200000) || 'x')$q$, 'ok');
set local statement_timeout = 0;

-- The worker purges (add two more old rows first).
set local session_replication_role = replica;
insert into ocr.correction_observations (facility_id, field_class, read_digest, suggest_value, staff_key,
  validation_key, observed_on)
select 'd1180000-0000-4000-8000-00000000000a', 'unit', decode(lpad(to_hex(n), 64, '0'), 'hex'), null,
       decode(repeat('f', 64), 'hex'), public.digest(gen_random_uuid()::text, 'sha256'),
       (clock_timestamp() at time zone 'UTC')::date - 200
  from generate_series(1, 2) n;
set local session_replication_role = origin;
set local role hid_ocr_worker;
select pg_temp.as_worker('workload:learning-worker');
select pg_temp.learning_check('the worker purges one old row at a time',
  ocr.purge_correction_observations(1) = 1);
select pg_temp.learning_check('then the other, and nothing younger than 180 days',
  ocr.purge_correction_observations(100) = 1);
select pg_temp.learning_try('a purge limit of 0', $q$select ocr.purge_correction_observations(0)$q$, '22023');
select pg_temp.learning_try('a NULL purge limit', $q$select ocr.purge_correction_observations(null)$q$, '22023');
select pg_temp.as_worker('staff:learning-doctor');
select pg_temp.learning_try('a staff subject cannot purge',
  $q$select ocr.purge_correction_observations(10)$q$, '42501');
reset role;
select pg_temp.learning_check('the 179-day row is kept',
  (select count(*) = 1 from ocr.correction_observations where observed_on < (clock_timestamp() at time zone 'UTC')::date - 178));

-- The database's sensitive check (as the owner, who alone may run it), hid.ocr.sensitive/v9. The two lists below are
-- also what ocr-api's copy is run against (services/ocr-api/src/ocr/learning/sensitive-classes-sql.spec.ts reads them
-- from this file, by their two markers), so both dialects answer the same terms. Everything here is made up or an
-- ordinary word.
reset role;
create temporary table sensitive_terms (term text, expected boolean) on commit drop;
insert into sensitive_terms select term, true from unnest(array[ -- sensitive terms
    -- v9, cancer, and what is looked for to find it.
    'Cancer', 'cancers screening', 'cancerous growth', 'Ca breast', 'ca of the cervix', '?Ca prostate',
    'Ca L breast', 'CA cx', 'breast Ca', 'Cervical Ca', 'hepatocellular ca', 'CA 125', 'CA-125 35 U/ml', 'CA15-3',
    'CA 19-9', 'CA 19.9', 'Hepatocellular carcinoma', 'Adenocarcinoma', 'choriocarcinoma',
    'squamous cell carcinoma', 'carcinomatosis', 'carcinoembryonic antigen', 'adeno ca', 'chorio-ca', 'hepatoma',
    'HCC', 'NSCLC', 'SCC of the foot', 'BCC nose', 'DCIS', 'CIN 2', 'CIN III', 'malignant', 'premalignant lesion',
    'no malignancy seen', 'malignancies', 'neoplasm', 'neoplasia', 'neoplastic', 'tumour', 'tumor', 'brain tumours',
    'tumour markers', 'oncology clinic', 'oncologist', 'onco clinic', 'metastasis', 'metastatic', 'metastases',
    'bone mets', 'liver mets', 'lymphoma', 'lymphomas', 'leukaemia', 'leukemia', 'leucaemia', 'leukaemic',
    'osteosarcoma', 'rhabdomyosarcoma', 'soft tissue sarcoma', 'multiple myeloma', 'plasmacytomyeloma', 'melanoma',
    'retinoblastoma', 'nephroblastoma', 'neuroblastoma', 'glioma', 'meningioma', 'seminoma', 'teratoma',
    'phaeochromocytoma', 'Burkitt''s', 'Hodgkin''s disease', 'non-Hodgkin', 'NHL', 'CML on follow up', 'AML', 'CLL',
    'myelodysplasia', 'myelofibrosis', 'polycythaemia vera', 'polycythaemia rubra vera', 'chemo', 'chemotherapy',
    'chemo-therapy', 'chemoradiation', 'chemoport', 'radiotherapy', 'radio-therapy', 'brachytherapy',
    'radiation therapy', 'mastectomy', 'lumpectomy', 'orchidectomy', 'orchiectomy', 'breast lump', 'R breast mass',
    'lump in the left breast', 'mass in her breast', 'peau d''orange', 'mammogram', 'mammography', 'BI-RADS 4',
    'PIRADS 3', 'Gleason 7', 'Pap smear', 'Pap test', 'VIA/VILI', 'VIA negative', 'VIA +ve', 'colposcopy', 'LLETZ',
    'LEEP done', 'cervical screening', 'cervical cytology', 'biopsy', 'Forceps used for biopsy sample', 'biopsied',
    'histology', 'histopathology', 'FNAC', 'FNA of node', 'cytology', 'bone marrow aspirate', 'marrow transplant',
    'PSA 2.1 ng/ml', 'PSA', 'Prostate-specific antigen', 'prostate specific antigen', 'CEA', 'AFP',
    'alpha-fetoprotein', 'alpha fetoprotein', 'Bence-Jones protein', 'palliative care', 'hospice', 'terminally ill',
    '5-FU', '5FU cream', 'MTX 10mg weekly', 'R-CHOP', 'CHOP regimen', 'CHOP x6', 'FOLFOX', 'ABVD', 'CMF', 'T2N1M0',
    'T4b N2 Mx', 'FIGO stage 2b', 'stage IV disease', 'Stage 3b Ca', 'fungating mass', 'suspicious lesion',
    'space occupying lesion', 'ICSOL', 'afatinib', 'abemaciclib', 'niraparib', 'pirarubicin', 'Cisplastin 50mg',
    'aisan jejere', 'ciwon daji', 'cutar sankara', 'sankarar mama', 'ọrịa kansa', 'Ca. breast, seen in clinic',
    'Ca (L) breast post op', 'Ca (R) breast, for review', 'CaCx for review', 'Ca sigmoid colon',
    'Ca head of pancreas', 'Ca bile duct', 'Ca vagina', 'Ca anal canal', 'Ca testis', 'Ca maxilla', 'Ca lip',
    'Ca head & neck', 'Ca ? primary', 'stomach Ca', 'bladder Ca', 'tongue Ca', 'squamous cell ca', 'Prostrate Ca',
    'Papsmear', 'Pap-smear', 'Mamogram', 'anticancer', 'antineoplastic', 'malig. ascites', 'mets to bone',
    'multiple mets', 'Liver secondaries', 'Prostate Bx taken', 'Trucut', 'sent for histo', 'Histo: IDC',
    'Fine needle aspiration', 'FNAB', 'tPSA', 'fPSA', 'HSIL', 'ASCUS', 'MRM R side', 's/p MRM',
    'wide local excision', 'Her2 neu', 'ER/PR positive', 'triple negative breast', 'immunohistochemistry',
    'Cyclophos 1g', 'Carboplat', 'cyproterone acetate 50mg', 'Femara', 'G-CSF', 'onc clinic', 'Rad Onc', 'Haem-Onc',
    'Onco review', 'EBRT', 'LINAC', '50Gy in 25#', 'on radiation', 'lump R breast', 'lump (L) breast',
    'fibroadenoma', 'pituitary adenoma', 'intracranial SOL', 'SOL brain', 'bone marrow', 'BCR-ABL',
    'ALL in remission', 'DLBCL', 'Wilms', 'Ewing''s', 'Marjolin''s ulcer', 'pT3N1', 'kansar mama',
    'cutar kansar nono', 'ciwon dajin nono', 'dajin mama', 'secondary deposits', 'acetowhite area',
    'visual inspection with acetic acid', 'cervical dysplasia', 'cervical intraepithelial lesion',
    'radical hysterectomy', 'modified radical', 'axillary clearance', 'sentinel node', 'her 2 positive', 'TNBC',
    'EMA-CO', 'BEP regimen', 'Anastrazole 1mg', 'Zolendronic acid 4mg', 'Tamoxiphen 20mg', 'Tab Honvan',
    'Androcur 50mg', 'XRT', 'teletherapy', '25 fractions RT', 'RT 30#', 'blast cells seen', '30% blasts',
    'pre-B ALL', 'plasmacytoma', 'paraprotein band', 'Paget''s disease of the nipple', 'prolactinoma', 'phyllodes',
    'nipple retraction', 'retracted nipple',
    -- v9, genetic and family illness.
    'genetic counselling', 'genetics clinic', 'geneticist', 'hereditary', 'hereditary spherocytosis',
    'inherited condition', 'familial hypercholesterolaemia', 'consanguineous marriage', 'consanguinity',
    'congenital heart disease', 'congenital anomaly', 'inborn error of metabolism', 'birth defect', 'Trisomy 21',
    'chromosomal analysis', 'karyotype', 'Down''s syndrome', 'Downs syndrome', 'Down syndrome',
    'Turner''s syndrome', 'Marfan syndrome', 'mongolism', 'Klinefelter', 'Marfan''s', 'Fragile X', 'Prader-Willi',
    'Huntington''s disease', 'Wilson''s disease', 'haemophilia A', 'hemophiliac', 'von Willebrand disease', 'vWD',
    'Factor VIII level', 'factor 9 deficiency', 'G6PD', 'G6PD deficient, avoid dapsone', 'Haemolytic anaemia ?G6PD',
    'G-6-PD assay', 'glucose-6-phosphate dehydrogenase', 'favism', 'spherocytosis', 'cystic fibrosis',
    'phenylketonuria', 'PKU screen', 'galactosaemia', 'galactosemia', 'haemochromatosis', 'porphyria', 'Gaucher''s',
    'Tay-Sachs', 'albino', 'albinism', 'achondroplasia', 'dwarfism', 'osteogenesis imperfecta', 'Ehlers-Danlos',
    'muscular dystrophy', 'Duchenne', 'spinal muscular atrophy', 'neurofibromatosis', 'NF1', 'NF-2',
    'tuberous sclerosis', 'retinitis pigmentosa', 'polycystic kidney disease', 'ADPKD', 'xeroderma pigmentosum',
    'Friedreich''s ataxia', 'Charcot-Marie-Tooth', 'X-linked', 'sex linked', 'autosomal recessive', 'BRCA1', 'BRCA',
    'mutation', 'mutated gene', 'gene therapy', 'gene testing', 'genomic sequencing', 'DNA test', 'DNA analysis',
    'paternity test', 'carrier status', 'carrier testing', 'dysmorphic facies', 'syndromic child',
    'ambiguous genitalia', 'intersex', 'FHx: DM, HTN', 'F/Hx nil', 'FMHx', 'FH: father DM', 'FH - nil', 'FH:HTN',
    'F/H: nil', 'F&SHx', 'FSHx: trader', 'F/S Hx', 'FMSHx', 'Family history', 'family hx of DM',
    'Family and social history', 'Family & social hx', 'family medical history', 'family illness',
    'No family history of DM', 'family member with DM', 'family members have hypertension', 'runs in the family',
    'history in family', 'Mother is a known diabetic', 'father has HTN', 'both parents are hypertensive',
    'sister had similar illness', 'Father died of stroke', 'mother died in 2019 from kidney failure',
    'parents are first cousins', 'cousin marriage', 'àrùn ìdílé', 'ciwon gado', 'Fam Hx: HTN', 'FamHx',
    'Fam. Hx: nil', 'F.Hx: DM', 'F. Hx nil', 'Family/Social Hx: trader', 'Family/Social History', 'FH nil',
    'FH NAD', 'FH of DM', '+ve FH', 'F/H nil of note', 'No F/H of note', 'F.H.: HTN', 'Familiy history',
    'Down''s baby', 'Down Syn', 'polycystic kidneys', 'PKD', 'Wilson''s dx', 'Neurofibroma', '46,XX', '47XXY',
    'Fanconi anaemia', 'Christmas disease', 'Mother: HTN', 'Father: DM, HTN', 'Both parents hypertensive',
    'parents HTN', 'father k/c DM', 'brother asthmatic', 'HTN in family', 'DM in both parents',
    'sister has same complaint', 'pedigree chart', 'aisan idile', 'arun abinibi', 'ciwon na gado', 'DNA paternity',
    'disputed paternity', 'F/H/O: DM', 'genogram', 'vWF', 'G6DP deficiency',
    -- v9, epilepsy, seizures and convulsions.
    'Epilepsy, seizure free 2yrs', 'epileptic', 'antiepileptic', 'status epilepticus', 'epilipsy', 'seizure',
    'seizures', 'siezures', 'seziure', 'seizing on arrival', 'Febrile convulsion', 'convulsing', 'convulsions x2',
    'anticonvulsant', 'post-ictal', 'postictal', 'ictal', 'tonic-clonic', 'GTCS', 'myoclonic', 'grand mal',
    'petit mal', 'absence attacks', 'Todd''s paresis', 'EEG', 'electroencephalogram', 'AEDs', 'on AED', 'had fits',
    'h/o fits', 'recurrent fits', '3 fits today', 'febrile fits', 'no fits', 'fits x2', 'fit disorder',
    'fits since birth', 'fits last night', 'had a fit', 'had another fit', 'fitting episodes', 'fitting child',
    'child fitting', 'still fitting', 'started fitting', 'jerking of limbs', 'jerky movements', 'uprolling of eyes',
    'foaming at the mouth', 'Phenobarb 60mg', 'Phenob 30mg', 'phenobarbitol', 'Leveteracetam 500mg bd', 'Phenitoin',
    'Phenytoyn', 'Luminal 30mg', 'CBZ 200mg', 'VPA', 'warapa', 'farfaɗiya', 'farfadiya', 'aisan giri', 'fits today',
    '?fits', 'fever & fits', 'fits, LOC', 'nil fits', 'Hx: fits', 'fits controlled on treatment',
    'uncontrolled fits', 'on and off fits', 'last fit 2/52 ago', '1 episode of fit', 'no headache, no fit, no LOC',
    'fit free x 6/12', 'fit chart', 'fitted x 2', 'child fitted x3', 'c/o fitting', 'brought in fitting',
    'fitting on arrival', 'SZ x 2', 'Sz disorder', 'Feb conv', 'Febrile conv', 'conv x 3', 'h/o conv',
    'Infantile spasms', 'Lennox-Gastaut', 'Jacksonian', 'drop attacks', 'uprolling of eyeballs',
    'upward rolling of eyes', 'frothing at mouth', 'foams at mouth', 'foam dey mouth', 'tongue biting',
    'Todd''s palsy', 'Phenobab', 'Pheno 30mg', 'PHT 100mg tds', 'Carba 200mg bd', 'Carbamaz', 'Sod Val 200mg',
    'Kepra 500mg', 'Epival', 'Depakote', 'Lamictal', 'omo ni giri', 'Giri x 2', 'GTC seizures', 'h/o GTC',
    'GTC x 2', 'ọrịa akwụkwụ', 'salaam attacks', 'eye rolling', 'bit his tongue', 'Valparin 200mg', 'Zeptol 200mg',
    'farfadiyya',
    -- v9, erectile dysfunction and sexual function.
    'erectile dysfunction', 'weak erection', 'no morning erections', 'impotence', 'impotent', 'sexual dysfunction',
    'sexual weakness', 'poor sexual performance', 'premature ejaculation', 'ejaculate', 'low libido',
    'Peyronie''s disease', 'anorgasmia', 'orgasm', 'weak manhood', 'loss of manhood', 'penile implant',
    'penile doppler', 'PDE5 inhibitor', 'PDE-5', 'IIEF-5', 'hypogonadism', 'andrology clinic', 'Sildenafill',
    'udenafil', 'aphrodisiac', 'c/o ED', 'known ED', 'DM with ED', 'drug for ED', 'ED x 2/12', 'ED secondary to DM',
    'ED drugs', 'manpower drugs', 'man power tablets', 'burantashi', 'rashin ƙarfin maza', 'e no dey stand well',
    'Dx: ED', 'Diagnosis: ED', 'Imp: ED', 'DM/ED', 'HTN, DM, ED', 'DM + ED', 'ED 2° DM', 'loss of sex drive',
    'low sexual urge', 'Weak sexually', 'sexual enhancers', 'premature ejac', 'weak in bed', 'cannot satisfy wife',
    'priapism', 'small penis', 'penile curvature', 'penis enlargement', 'man-power drugs', 'Testoviron depot',
    'Andriol', 'Cenforce', 'Suhagra', 'Silagra', 'Tadalista', 'Vega 100', 'Black cobra', 'Maxman capsules',
    'sildena', 'Rashin karfin gaba', 'Raunin maza', 'Saurin inzali', 'oko mi ko le', 'Buruntashi',
    'lost interest in sex', 'Vigorex', 'e no dey rise',
    'Phenytoin 100mg tds', 'Tab Nolvadex 20mg', 'Epanutin caps', 'Viagra 50mg', 'inj. methotrexate',
    -- The two clinical reviews of 2026-12-28, of v6 and v7 (v8).
    'Virologic failure', 'Viral suppression', 'nPEP given', 'Slim disease', 'Truenat', 'R/H/Z/E',
    'continuation phase', 'mental derangement', 'madness', 'talking alone', 'anhedonia', 'baby blues',
    'bizarre behaviour', 'Bromaz 3mg', 'T. diaz 5mg nocte', 'SS crisis', 'GT: AS', 'GT SS', 'Hb elect: AS',
    'bony crisis', 'surface antigen', 'Aust. antigen', 'buboes', 'inguinal bubo', 'GC culture', 'pus from penis',
    '5 months gone', 'expectant mother', 'stillborn', 'cervical dilatation 4cm', 'cx os closed',
    'cephalopelvic disproportion', 'C/S on account of failed induction', 'delivered by C/S 2019', 'EDC: 10/10/26',
    'yolk sac', 'morning sickness', 'PV bleeding', 'bleeding PV', 'wants TOP', 'preconception care', 'COCs',
    'forced marriage', 'neglected child', 'circumcised female', 'IDUs', 'known IDU', 'withdrawal symptoms',
    'hard drugs', 'polydrug use', 'rat killer', 'OD of paracetamol', 'took many tablets', 'thoughts of death',
    'no wish to live', 'does not want to live', 'known retro pt', 'PCP: pos', '?PCP', 'karya garkuwan jiki',
    'obiri na aja ocha', 'LAM: positive', 'visual halucination', 'Lexo 3mg', 'Swinol', 'Refnol', 'Exol-5',
    'veneral disease', 'booked @ 20wks', 'fundal ht 30', 'desire for conception', 'assisted conception', 'IVF D5 ET',
    'EID already done', 'PID 2019', 'TB 300mg/day', 'evacuation of clots', 'AUDIT 12', 'remove belle',
    'oyun osu mefa', 'hit by husband', 'RapidHIV', 'C-D-4', 'RVI', 'R-V-S', 'RV screening: neg',
    'Sero-status unknown', 'VLs', 'DetermineR', 'Determined NR', 'OraQuick', 'Uni.Gold', 'Double Check Gold',
    'Recency test', 'Premarital screening', 'pict', 'Heart to Heart centre referral', 'Refer to HCT unit',
    'Exposed infant', 'DNA PCR for exposed infant: negative', 'DBS',
    'Hypothyroidism on newborn dried blood spot screen', 'Infant''s PCR negative', 'Early infant diagnosis',
    'WHO stage 4', 'Immunocompromised', 'Index testing done, 2 contacts',
    'Enhanced adherence counselling (EAC) 2nd session', 'copies/ml: 1,200 - EAC sessions commenced', 'CrAg',
    'India ink', 'HIV p24 Ag', 'PCP', 'PJP', 'Pneumocystis', 'AHD', 'Septrin prophylaxis', 'ZDV syrup',
    'switched to 2nd line, DRV/r', 'TDF/3TC/RPV', 'pDTG', 'pALD', 'CAB-LA inj 1st dose', 'NASCP register',
    'PEPFAR supported', 'cuta mai karya garkuwar jiki', 'Oria mminwu', 'Obiri n''aja ocha', 'Ori nchekwa ahu',
    'TBM - on steroids', 'TB LAM', 'LF-LAM positive', 'AlereLAM', 'Lipoarabinomannan test', 'PPD 15mm',
    'IGRA positive', 'QuantiFERON - pos', 'Heaf test grade 3', 'Line probe assay', 'LPA: Rif resistant',
    'BPaLM regimen wk 4', 'Bdq', 'Levofloxacin + Cs + Cfz + Bdq', 'Sputum smear',
    'On DOT, contact tracing of household', 'caseating granuloma on histology', 'Cold abscess',
    'NTBLCP card no 114/26', 'lupus vulgaris', 'yana da tarin fuka', 'cutar fuka', 'tarin tibi', 'iko ife',
    'ukwara nta', 'SCZ, relapse', 'hearing voices x 3/52', 'talking to self, restless, not sleeping',
    'irrational behaviour and aggression', 'Paranoia', 'persecutory ideation, paranoia', 'Hypomania', 'Elated',
    'elated mood, flight of ideas', 'Pt sees things others cannot see', 'Poor insight', 'Insight: poor',
    'disorganised speech, insight poor', 'Sad mood', 'sad mood, loss of interest, tearful', 'Pressured speech',
    'pressured speech, grandiosity', 'PHQ', 'HADS', 'EPDS', 'MMSE 18/30', 'MSE: poor insight, blunted affect',
    'mentally unstable', 'Mental, behavioural or neurodevelopmental disorders (chapter 06)', 'Obsessive',
    'Obsessive compulsive', 'Post traumatic stress', 'hyperactive child, attention deficit', 'Asperger''s',
    'intellectual disability', 'learning disability', 'conduct disorder', 'somatoform disorder', 'somatisation',
    'hysterical fit', 'Alzheimer''s disease', 'nervous breakdown', 'insane', 'lunatic', 'anorexia nervosa', 'bulimia',
    'catatonia', 'Anxiety neurosis', 'Social phobia', 'CBT sessions x 6', 'Cognitive behavioural therapy',
    'Referred to FNPH Yaba', 'on antidepressants', 'on neuroleptics', 'benzodiazepines', 'hypnotics for sleep',
    'Mood stabiliser', 'CPZ 100mg nocte', 'Li level', 'Serum Li', 'P-T-S-D', 'Tab Amitriptylline 25', 'F32.1',
    'ciwon hauka', 'tabin hankali', 'arun opolo', 'isi mgbaka', 'e dey craze', 'his head no correct', 'Gtype AS',
    'Gen. SS', 'Phenotype SS', 'Hb phenotype: AS', 'SS in crisis', 'AS trait', 'carrier - AS', 'Hb AA',
    'solubility test positive', 'cicle cell', 'aplastic crisis', 'Dactylitis', 'Dactylitis, hand-foot syndrome',
    'drepanocytes seen on film', 'HU 500mg daily', 'TCD velocity 210 cm/s', 'steady state PCV 22, SS', 'Known SS',
    'Proguanil 100mg daily, folic acid 5mg', 'cutar sikila', 'amosanin jini', 'foniku fola dide', 'viral hep',
    'Hep-Bc', 'H-B-V', 'HAV', 'viral markers: B pos, C neg', 'HBIG given to newborn', 'Australia antigen: positive',
    'Sof/Vel/Vox', 'PegIFN', 'ciwon hanta', 'jedojedo', 'VDRI: neg', 'Treponemal Ab', 'Treponema pallidum Ab',
    'FTA-ABS', 'TPPA', 'GNID', 'gram neg intracellular diplococci', 'Rx for gono', 'CT/NG', 'NG/CT PCR', 'urethritis',
    'cervicitis', 'Clamydia', 'Clamidia', 'trachomatis', 'T. vaginalis', 'Tricomonas', 'TVAg', 'Wet prep for TV',
    'sexually transmitted disease', 'V.D. screen', 'TV wet mount', 'GUD', 'herpes genitalis', 'condyloma acuminata',
    'Donovanosis', 'Granuloma inguinale', 'Salpingitis', 'Tubo-ovarian abscess', 'discharge PV', 'Urethral swab',
    'warts on the penis', 'partner notification and treatment', 'treat partner', 'multiple sexual partners',
    'unprotected sexual intercourse', 'UPSI 2/7 ago', 'toilet infection', 'Scabies and pubic lice', 'ciwon sanyi',
    'atosi', 'tunjere', 'GIIPI', 'G4P2A1', 'GA by scan 14w3d', 'PT: +ve', 'PT (urine): neg', 'Serum PT', 'SFH 32cm',
    'FHT heard', 'foetus', 'fundal height 30cm', 'Presentation - cephalic', 'Cephalic presentation', 'Breech',
    'quickening at 18wks', 'Unbooked', 'Booking labs', 'Booked at 14 weeks', 'in active labour, cx 6cm',
    'Fully effaced', 'SROM 4hrs', 'liquor clear', 'Polyhydramnios', 'Chorioamnionitis', 'Prenatal panel',
    'Perinatal care', 'Obstetric profile', 'obs scan', 'SLIUP 8wks', 'IUP 7 weeks', 'Intrauterine', 'EFW 2.4kg',
    'BPD 78mm FL 58mm EFW 2.1kg', 'AFI 11cm', 'Amniotic fluid', 'placenta praevia', 'Abruptio placentae',
    'CTG reactive', 'biophysical profile 8/8', 'cord prolapse', 'Nuchal cord', 'Hyperemesis', 'HEG', 'HELLP',
    'MgSO4 loading dose', 'NSVD', 'vacuum delivery', 'Delivered of', 'SVD to live male, wt 3.2kg', '32 wks by dates',
    'APGAR 8/1 9/5', 'EMLSCS done 2/7 ago', 'C/S x2', 'Csection', 'episiotomy wound', '2nd degree perineal tear',
    'VBAC', 'IOL at 41wks', 'partograph', 'puerperal sepsis', 'Lochia', 'PNC visit', 'IUGR', 'MSB', 'Postdates',
    'Rh neg mother, Anti-D given', 'missed AB', '2 previous TOPs', 'TOP at 8wks', 'termination x2', 'D & C x 1',
    'D and C done', 'dilatation and curettage', 'ERPC', 'RPOC on scan', 'Products of conception', 'blighted ovum',
    'anembryonic', 'embryo transfer', 'hydatidiform mole', 'NIPT', 'UrinehCG', 'PAPPA', 'Quad test',
    'Malpresentation', 'missed period x 6/52', 'amenorrhea', 'TTC x 3yrs', 'unable to conceive',
    'seminal fluid analysis', 'Husband''s SFA: normal', 'azoospermia', 'HSG', 'Hysterosalpingogram',
    'bilateral tubal ligation', 'follicular tracking', 'ovulation induction', 'PCOS', 'IUI', 'ICSI cycle 2',
    'Human chorionic gonadotropin', 'Progesterone day 21', 'miso 3 tabs', 'FP: injectable', 'F/P counselling',
    'child spacing', 'DMPA SC', 'Copper T inserted', 'Cu-T 380A', 'IUS insertion', 'coil in situ', 'OCP x 3 cycles',
    'On OCP', 'Combination 3 1 daily', 'emergency pill', 'condoms x 20', 'BTL done', 'for BTL', 'vasectomy',
    'birth control', 'commot belle', 'juna biyu wata 5', 'mai ciki', 'oyun', 'afo ime', 'SARC referral',
    'Referred to Mirabel Centre', 'forced sexual intercourse', 'non consensual sex', 'unlawful carnal knowledge',
    'coerced sex by boyfriend', 'Inappropriate touching', 'touched inappropriately by uncle', 'incest',
    'hymen not intact', 'Forensic swab', 'wife battery', 'husband beats her', 'child neglect', 'NAI suspected',
    'maltreatment by stepmother', 'female circumcision', 'genital mutilation', 'trafficked, returnee',
    'human trafficking victim', 'sodomy', 'anal penetration alleged', 'DV case', 'sexual harassment',
    'harassed sexually at work', 'fyade', 'ifipabanilopo', 'idina n''ike', 'alchoholic', 'heavy drinker',
    'drinks heavily', 'takes 5 bottles of beer/night', 'drunkard', 'takes ogogoro daily', 'paraga',
    'burukutu drinker', 'takes local gin', 'shan giya', 'ALD', 'DTs', 'Wernicke''s', 'Korsakoff syndrome', 'CAGE 3/4',
    'AUDIT-C 9', 'AUD', 'SUD', 'smokes weed', 'smokes igbo', 'Igbo smoker', 'wee-wee', 'shan wiwi', 'skunk',
    'loud and colorado', 'Ganja', 'THC positive', 'meth use', 'mkpuru mmiri', 'dependent on pentazocine',
    'abuses codeine', 'substance-induced', 'drug rehab', 'rehab centre, NDLEA',
    'takes codeine cough syrup to get high', 'detoxification', 'IV drug use', 'UDS', 'Opiate test', 'Urine drugs',
    'Toxicology', 'Intoxicated', 'sniffs glue', 'shaye-shaye', 'SI/HI: nil', 'self injury', 'snipper ingestion',
    'ingested DDVP', 'Dichlorvos', 'took otapiapia', 'Gammalin 20', 'Paraquat', 'organophosphate poisoning',
    'poisoning, intentional', 'drank Izal', 'Swallowed 20 tabs', 'over dose of tablets', 'hanging',
    'tried to hang himself', 'wan kill himself', 'wants to end his life', 'Wishes to die', 'expresses death wish',
    'life not worth living', 'tired of living', 'says she wants to end it all', 'jumped into well', 'cut her wrist',
    'slashed wrists', 'kashe kansa', 'igbu onwe ya', 'elvitegravir', 'lenacapavir', 'islatravir', 'tipranavir',
    'dapivirine', 'midazolam', 'bupropion', 'buspirone', 'dosulepin', 'dothiepin', 'doxepin', 'maprotiline',
    'mianserin', 'vortioxetine', 'memantine', 'rivastigmine', 'galantamine', 'biperiden', 'adefovir', 'telbivudine',
    'voxilaprevir', 'glecaprevir', 'pibrentasvir', 'elbasvir', 'grazoprevir', 'simeprevir', 'ravidasvir', 'oxytocin',
    'letrozole', 'dydrogesterone', 'norethisterone', 'acamprosate', 'naloxone', 'tenolam', 'tenolam-e', 'lazid',
    'lazid-n', 'zidolam', 'zidolam-n', 'nevimune', 'lopimune', 'synthivan', 'abamune', 'zidovir', 'efavir', 'telura',
    'atroiza', 'odimune', 'sunlenca', 'yeztugo', 'q-tib', 'rimactazid', 'r-cinex', 'myrin', 'myrin-p', 'lexotanil',
    'rohypnol', 'dormicum', 'oleanz', 'sizodon', 'nexito', 'prodep', 'qutipin', 'lonazep', 'wellbutrin', 'aricept',
    'exelon', 'ebixa', 'paludrine', 'baraclude', 'zeffix', 'hepsera', 'sovaldi', 'harvoni', 'epclusa', 'maviret',
    'mavyret', 'zepatier', 'vosevi', 'pegasys', 'pregnacare', 'pregnavit', 'elevit', 'syntocinon', 'syntometrine',
    'pitocin', 'misoclear', 'miso-fem', 'mistol', 'mifepack', 'mariprist', 'evabon', 'medabon', 'vanprazol',
    'cyclogest', 'utrogestan', 'duphaston', 'nexplanon', 'levoplant', 'norplant', 'mirena', 'primolut', 'levofem',
    'microlut', 'postpill', 'rhogam', 'gravindex', 'suboxone', 'subutex', 'antabuse', 'campral', 'HlV test',
    'PT+, EGA 8wks', '8/40', '32+4/40', 'partner tested', 'rehab centre', 'rehab for drugs', 'referred to Aro',
    'Aro hospital', 'missed menses', 'attacked by co-wife', 'cut left wrist with razor',
    'injected drugs', 'smear: neg', 'oral candidiasis', 'wanted to die', 'MSM clinic',
    -- Beside a word an exclusion looks for, and still sensitive.
    'PT positive today', 'PT +ve today', 'PT positive on 12/5/24', 'PT pos on dipstick', 'PT positive one week ago',
    'PT positive to be repeated', 'PT positive for 2 weeks', 'PT +ve MP -ve', 'PT + today', 'PT+ at 6 weeks', 'PT ++',
    'PT +ve for scan', 'PT +ve for dating scan', 'PT +ve for booking', 'PT positive for repeat', 'PT +ve for TOP',
    'Smear +ve malaria neg', 'Hanged at home, brought in dead', 'Hanged on a tree', 'Hanged at night with a rope',
    'Found hanging at 6am', 'slit wrist while alone', 'slashed wrists at work', 'cut wrist while husband was away',
    'cut her wrist on purpose with metal', 'HEI 12 weeks old', 'hei 3/12', 'HEI 12m', 'HEI 48 weeks',
    'admitted at Aro ward', 'discharged from Aro ward 2', 'referred to Aro, Abeokuta', 'injects drugs into arm',
    'injects drugs over weekend', 'injected drugs over weekend', 'Seroconverted last year',
    'gets high after tramadol', 'drinks 6 bottles of beer', 'sees things not there',
    'sees things that others don''t see', 'contact tracing done',
    -- Weeks of forty beside a treatment, a plan or a scan; and wording a wider exclusion hid.
    '34/40 MgSO4 given', '34/40 MgS04 given', '16/40 mgt plan', '32/40 mgd as OPD', '10/40', 'at 20+3/40',
    '20/40 wks, FHS heard', '20 / 40 weeks', 'anomaly scan at 20/40', 'growth scan 20/40', 'IPV 2 weeks ago',
    'IPV 1 month ago', 'IPV 2019', 'smokes meth.', 'hit by carer', 'hit by a trainer', 'cut her left wrist',
    'slashed L. wrist', 'candidosis',
    -- Weeks of forty straight after a full stop or a slash; 13 to 42, which is no month, after a number there too.
    'Seen today.32/40, no complaints', 'Wt 70kg.32/40', 'UTI/32/40', 'Malaria/28/40', 'F/U.24/40', 'Review.34+2/40',
    'Seen today.20/40 wks', '.32/40', 'UTI/12/40', 'Seen today.8/40', 'Fever x2/7.32/40', '28/12.32/40', 'P1.32/40',
    'Wt 70.32/40', '1/13/40', '28/12.42/40', '28/12.34+2/40', '28/12.20+1/40', '1/20/40 wks',
    -- A sputum's result, with a sign too.
    'sputum +ve', 'sputum -ve', 'Blood smear neg, sputum +ve', 'MP smear neg, sputum -ve',
    -- A smear with its result, whatever it is of.
    'smear positive', 'AFB smear neg', 'ZN smear pos', 'skin smear neg', 'slit skin smear pos', 'Pap smear neg',
    'cervical smear neg', 'vaginal smear +ve', 'urethral smear neg', 'blood smear neg, sputum smear pos',
    'MP smear neg', 'malaria parasite smear neg', 'thick and thin smear positive', 'Peripheral blood smear: neg',
    'sputum and blood smear pos', 'Sputum: thick smear pos', 'Sputum - thin smear positive', 'Pap: thin smear neg',
    'sputum with blood smear pos', 'skin plus blood smear positive', 'Sputum sample: thick smear pos',
    -- A malaria smear in the same line hides no other result, and is often all that finds one.
    'Pap smear positive malaria smear neg', 'Pap smear positive malaria thick smear neg', 'ZN smear pos MP blood smear neg',
    'skin smear pos malaria blood smear neg', 'PT +ve MP smear neg', 'PT +ve MP blood smear neg',
    'PT positive MP thick smear neg', 'PT +ve RDT blood smear neg', 'PT +ve MP blood smear: nil seen',
    'PT +ve MP thick and thin smear done', 'PT +ve MP blood film: nil seen', 'PT result +ve, MP smear neg',
    'skin smear is positive, blood smear neg', 'sputum: positive, MP smear neg',
    -- 10/40 is ten weeks, but directly before mg: what follows is often the next medicine or complaint.
    '10/40 wks', 'at 10/40', 'at 10/40 daily', 'scan 10/40', '10/40, od review', '10/40 days', '10+3/40 od', '12/40 od',
    '10/40 cap refill 2 secs', '10/40 Tab folic acid 5mg od', '10/40 Tabs folic acid', '10/40 Cap amoxil 500mg tds',
    'Para 3 10/40 Tab folic acid 5mg od', '10/40 daily vomiting', '10/40 OD on paracetamol', 'Vytorin 10/40 nocte', '10/40 tabs',
    'Pap smear positive malaria smear: nil seen', 'skin smear pos MP blood smear: nil seen', 'ZN smear +ve MP blood film: nil seen',
    'smokes meth. Pred 40mg', 'takes meth.', 'meth. dopamine',
    -- The database review of 2026-12-27.
    'Human immunodeficiency virus', 'H.I.V.', 'HIV1/2', 'CD 4', 'antiretroviral', 'T.B.', 'P.T.B', 'MDRTB',
    -- The clinical review of 2026-12-27: other ways of writing the first four classes.
    '2RHZE/4RH', 'Pott''s spine', 'MDR', 'TPT', '3HP', 'MTB', '4FDC', 'Retro +ve', 'seropositive',
    'serodiscordant couple', 'HTS', 'VCT', 'VL', 'CD-4', 'Viral-load', 'TLD1', 'DTG50', 'Determine', 'Unigold',
    'Stat-Pak', 'OCD', 'PTSD', 'ADHD', 'autism', 'dementia', 'benzhexol', 'Artane', 'carbamazepine', 'valproate',
    'HbAS', 'HbAC', 'vaso-occlusive crisis', 'bone pain crisis', 'haemoglobinopathy',
    'Retro+', 'retro -ve', 'Retro-positive', 'retro reactive', 'sero-negative', 'seroconversion', 'HTC', 'Uni-Gold',
    'western blot', 'Kaposi''s sarcoma', 'cryptococcal meningitis', 'EID', 'H I V', 'T. B.', 'Viraload', 'R/V/D',
    'antiretrovirals',
    'XDR-TB', 'DR-TB', 'RRTB', 'LTBI', 'IPT', '1HP', '6HP', 'scrofula', 'miliary shadowing', '4 FDC', 'RHZ',
    '2HRZE/4HR', 'RHE', 'RHZE 3 tabs', 'linezolid',
    'autistic', 'panic attacks', 'low mood', 'hallucinations', 'delusional', 'ECT', 'trihexyphenidyl', 'donepezil',
    'lamotrigine', 'Tegretol', 'sodium valproate', 'Epilim', 'valproic acid',
    'Hb AS', 'Hb-SS', 'HbCC', 'Hb S+C', 'Hb A/S', 'Hb AC', 'hemoglobinopathy', 'VOC', 'bone pains crisis',
    'acute chest syndrome', 'sickling test',
    -- The six new classes.
    'Hepatitis B', 'Hep C', 'hep-b', 'viral hepatitis', 'HBsAg', 'HBs Ag', 'HBeAg', 'HBV', 'HCV', 'anti-HCV',
    'entecavir', 'sofosbuvir', 'daclatasvir', 'velpatasvir', 'ledipasvir',
    'VDRL', 'TPHA', 'RPR', 'syphilis', 'gonorrhoea', 'gonorrhea', 'gonococcal', 'chlamydia', 'trichomoniasis', 'STI',
    'STDs', 'STD', 'genital warts', 'genital herpes', 'genital ulcer', 'genital discharge', 'urethral discharge',
    'vaginal discharge', 'HPV',
    'pregnant', 'pregnancy', 'UPT', 'beta-hCG', 'bHCG', 'β-hCG', 'hCG', 'gravida 3', 'primigravida', 'G2P1', 'G2P1+0',
    'G3 P2', 'abortion', 'miscarriage', 'MVA', 'evacuation', 'misoprostol', 'mifepristone', 'infertility', 'IVF',
    'contraceptive', 'family planning', 'Implanon', 'Jadelle', 'IUCD', 'Depo-Provera', 'Depo Provera', 'Sayana Press',
    'levonorgestrel', 'Postinor-2', 'Postinor2', 'COCP',
    'rape', 'sexual assault', 'sexually abused', 'defilement', 'domestic violence', 'GBV', 'IPV', 'child abuse',
    'FGM',
    'alcoholic', 'alcoholism', 'alcohol use', 'alcohol abuse', 'alcohol dependence', 'alcohol withdrawal', 'cocaine',
    'cannabis', 'heroin', 'opioid use', 'opioid dependence', 'addiction', 'substance abuse', 'substance misuse',
    'drug abuse', 'drug dependence', 'methadone', 'buprenorphine', 'naltrexone', 'disulfiram',
    'suicidal', 'suicide', 'parasuicide', 'para suicide', 'self-harm', 'selfharm', 'overdose',
    -- The second database review, of 2026-12-28 (v5).
    'HIVAb', 'HIV Ag', 'HIVpos', 'HIVneg', 'HIVs', 'antiHIV', 'R.V.D', 'R V D', 'r-v-d', 'HAART regimen', 'cART', 'antiTB',
    'anti-tuberculous', 'antituberculosis', 'tubercular', 'tubercle', 'AAFB', 'SNRI', 'SSRIs', 'depressed',
    'mental health clinic', 'mental disorder', 'mentally disordered', 'H/I/V', 'H-I-V', 'retro: positive', 'retro screening',
    'retro test', 'retro status', 'Retro non-reactive', 'retro neg', 'seropos', 'seroneg', 'EHRZE', 'EHRZ', 'HRZE',
    'Hb: SS', 'Hb. AS', 'Hb:SC', 'Hep. B', 'hep - C', 'anti-HBsAg', 'HBsAb', 'HBcAb', 'anti-HBs', 'HBs', 'anti HBc', 'HBVs',
    'HCV Ab', 'HCVAb', 'anti-HCV', 'penile discharge', 'sexual violence', 'sexually violated', 'SGBV', 'opiate use',
    'opioids use', 'opiate dependence', 'self-poisoning', 'self harmed', 'overdosed', 'overdosage',
    'd4T', 'ddI', 'TAF', 'RTV', 'T/B', 'T B', 'ZN stain', 'ZN staining', 'Ziehl-Neelsen', 'Ziehl Neelsen',
    'Haemoglobin SS', 'hemoglobin: SC', 'Hb type AS', 'Hb type: SS', 'SS disease', 'SC disease', 'venereal disease',
    'HSV', 'HSV-2', 'HSV 1', 'PID', 'ANC', 'antenatal clinic', 'ante-natal', 'postnatal', 'post natal', 'cyesis',
    'preg test', 'preg', 'EGA 32/40', 'LMP 3/11', 'EDD', 'ectopic', 'Para 3', 'para 2+1', 'Depo', 'Depo injection',
    'intimate partner violence', 'gender-based violence', 'gender based violence', 'abused', 'misuse', 'abusive',
    'IVDU', 'IVDUs', 'Indian hemp', 'marijuana', 'marihuana', 'DSH', 'clomiphene', 'Clomifene citrate', 'Clomid',
    'Noristerat', 'Microgynon',
    -- The review of 2026-12-28 of v5 (v6).
    'eMTCT', 'MTCT', 'PLWHIV', 'Retro clinic', 'sero +ve', 'sero-ve', 'Depresion', 'MDD', 'BPAD', 'mood disorder', 'mood disorders',
    'delirium', 'delirious', 'GAD', 'Hgb SS', 'Hgb AS', 'Hb S', 'Haemoglobin AS', 'Haemoglobin S', 'hemoglobin: C', 'SS pt',
    'SS patient', 'SC pts', 'Sickel cell', 'sicle cell', 'sikle cell disease', 'pelvic inflammatory disease', 'Preeclampsia',
    'pre-eclampsia', 'Eclampsia', 'pre eclamptic toxaemia', 'PPH', 'APH', 'PIH', 'GDM', 'PROM', 'PPROM', 'postpartum haemorrhage',
    'antepartum', 'peripartum', 'intra-partum', 'post partum', 'preterm labour', 'preterm delivery',
    'premature rupture of membranes', 'caesarean', 'cesarean', 'Caeserean', 'Caesarian section', 'LSCS', 'SVD', 'booked for C/S',
    'Elective C/S', 'previous C/S', 'stillbirth', 'still birth', 'IUFD', 'gestational age', 'gestation 32 weeks', 'GA 32 weeks',
    'GA: 28', 'GA32/40', 'FHR 140', 'foetal heart', 'fetal movement', 'Primip', 'primipara', 'Multip', 'multiparous', 'P2+0', 'P3 + 1',
    'second trimester', 'labour ward', 'labor pains', 'molested', 'beaten by husband', 'battered by partner', 'assaulted',
    'physical assault', 'alcohol', 'alcohol intake', 'takes alcohol', 'ETOH', 'methamphetamine', 'amphetamines', 'took poison',
    'drank rat poison', 'swallowed some of the bleach', 'ingestion of insecticide', 'drank sniper', 'cytotec', 'Cytotec 200mcg',
    -- The review of 2026-12-28 of v6 (v7). The Hausa and Yoruba words no speaker has checked yet.
    'HlV', 'H1V', 'H|V', 'H.l.V', 'AlDS', 'A1DS', 'exposed infant', 'HIV exposed baby', 'HEI', 'DBS for PCR', 'PITC', 'MSM', 'FSW', 'PWID',
    'sex worker', 'sputum smear +ve', 'smear +ve', 'sputum smear', 'Smear: positive', 'Tarin fuka', 'Hears voices', 'hearing voices',
    'Chancroid', 'LGV', 'candidiasis', 'candida', 'partner to be treated', 'partner notification', 'partners traced', 'PT +ve', 'PT+', 'PT positive', 'PT -ve',
    '12/40', '8 / 40', 'C-section', 'c section', 'EMCS', 'ELCS', 'lochia', 'amenorrhoea', 'missed period', 'missed her period', 'sperm count',
    'semen analysis', 'Juna biyu', 'Oyun', 'Oxytocin', 'ergometrine', 'carbetocin', 'dinoprostone', 'Forced sex', 'NAI',
    'non-accidental injury', 'slapped by husband', 'punched by', 'kicked by', 'strangled by', 'attacked by', 'Injecting drug user', 'drug users', 'injects drugs',
    'crystal meth', 'attempted hanging', 'hanged', 'wants to die', 'wish to die', 'cut wrist', 'cuts wrists', 'slit her wrists', 'self inflicted',
    'self-inflicted wound', 'drank kerosene', 'rat poison', 'organophosphate', 'organo-phosphorus', 'OP poisoning',
    -- Up to v3.
    'HIV', 'AIDS', 'PLHIV', 'PVH', 'retroviral', 'RVS +ve', 'RVD', 'HAART', 'ART clinic', 'ARV', 'ARVs', 'CD4',
    'viral load', 'PrEP', 'PEP', 'pre-exposure', 'post-exposure', 'TDF/3TC/DTG', '3TC', 'EFV', 'NVP', 'AZT', 'LPV',
    'ATV', 'TLD', 'TLE', 'FTC', 'TB', 'PTB', 'EPTB', 'tuberculosis', 'GeneXpert', 'Gene Xpert', 'AFB', 'acid-fast',
    'Mantoux', 'tuberculin', 'INH', 'DOTS', 'INH300', 'TDF300/3TC300/DTG50',
    'psychiatric', 'schizophrenia', 'bipolar', 'depression', 'mania', 'manic', 'anxiety', 'SSRI', 'antipsychotics',
    'sickle cell', 'SCD', 'SCA', 'HbSS', 'Hb SS', 'Hb genotype', 'electrophoresis', 'Truvada', 'DuovirN',
    'Tab lamivudine', 'Haldol 5mg', 'Niprisan',
    'PLWHA', 'PLWH', 'PMTCT', 'Pulmonary Koch''s', 'Kochs', 'Koch', 'anti-Koch''s', 'AntiKochs', 'AKT', 'AKT4',
    'on AKT-4', 'HbSC', 'Hb SC', 'HbS beta thal', 'HbS β-thalassaemia', 'Mental illness', 'mentally ill',
    'Neuropsychiatric review',
    -- The same words as a scan, a phone or another language writes them.
    'ＨＩＶ', 'CD₄', 'CD4⁺', 'viral  load', 'CD‑4', 'CD–4', 'Koch’s', 'Koch´s', 'Pott’s', 'Hépatite B',
    'hépatitis', 'PRÉGNANCY', 'Β-HCG', 'kanjamau', 'ƙanjamau', 'Kọ̀gbọ́ọ̀gùn', 'kogboogun', 'Plan:TB',
    '(HIV)', 'TB/HIV', '_HIV_'
  ]::text[]) term;
insert into sensitive_terms select term, false from unnest(array[ -- ordinary terms
    -- v9: beside the words of cancer, family illness, epilepsy and sexual function.
    'General Hospital, Akwukwu-Igbo', 'Akwukwu Igbo Primary Health Center, Delta', 'Mr Kamara', 'Kamara Street',
    'Mr Hodgkinson', 'Leep Primary Health Center Dogo, Oyo', 'GTC Ikorodu', 'Behind GTC, Garki',
    'Government Technical College (GTC)', 'Dooshima Clinic and Paternity, Benue', 'Paternity leave', 'CIN 1234567',
    'cin 2021/045', 'Family members are around', 'Family members have been informed to buy drugs',
    'Brought in by family members who claimed he fell', 'does not stand well on R leg', 'Child does not stand well',
    'SCBU Inborn/Outborn', 'Place of birth: Inborn Outborn', 'Discussed with ED consultant',
    'seen in ED secondary to RTA', 'Referred from ED due to chest pain', 'In ED x2 days', 'DM, ED review',
    'HTN/Edema', 'AFP surveillance, polio', 'AFP case investigation form', 'Adult Emergency Department (AED)',
    'AED battery checked', 'Na K Cl HCO3 Ca Liver function tests', 'Ca Renal function', 'Ca Skin snip',
    'Cap. Amoxil 500mg', 'blood Ca 2.2', 'her 2 children', '20mg ac x 4/52', 'Cong. heart failure', 'POP fitted',
    'He fits the criteria', 'e no fit sleep', 'Tada, Kwara', 'Bx of 10 tabs',
    'Malignant hypertension', 'Malignant otitis externa', 'malignant tertian malaria', 'Tumour necrosis factor',
    'Ca 2.3 mmol/L', 'Serum Ca: 9.1 mg/dl', 'Ca, PO4, Mg', 'Renal Ca 2.1', 'Ca gluconate 10ml iv',
    'chemosis of both eyes', 'Seasonal malaria chemoprevention', 'SP chemoprophylaxis', 'exercise 4 METs', 'mets 5',
    'Onchocerciasis', 'Haemophilus influenzae b', 'Hib vaccine given', 'Ejection fraction 55%',
    'ejection systolic murmur', 'generic brand given', 'familiar with inhaler technique', 'knee jerk normal',
    'brisk reflexes, ankle jerk absent', 'CXR erect', 'erect posture', 'Denture fits well',
    'splint is fitting well', 'Medically fit', 'fit for surgery', 'fit and well', 'fitness to drive',
    'Seen in ED last night', 'ED physician informed', 'for ED review', 'admitted with ED team',
    'Accompanied by family member', 'Family doctor: Dr Bello', 'Family of 4', 'family meeting held',
    'Family Support Clinic, Kano', 'Mother says fever since Monday', 'mother counselled on feeding',
    'Father signed consent', 'mother has gone home', 'Father is waiting outside', 'Dr F. H. Bello',
    'F.H. Musa Clinic', 'Phenergan 25mg nocte', 'phenylephrine drops', 'Phenol 5%', 'Chop injury to hand',
    'e no fit chop food', 'Takes pap and akara', 'pap and milk', 'given via NG tube', 'via mouth', 'Fibroids',
    'Simple goitre', 'Lipoma on back', 'Benign prostatic hyperplasia', 'BPH on tamsulosin', 'Finasteride 5mg daily',
    'Gabapentin 300mg nocte', 'Turner ward', 'Edward Memorial Clinic', 'Wilson Okoro', 'Downstairs ward',
    'Manpower office, Ikeja', 'absence from work', 'rising well', 'stands well', 'risk factor control',
    'factor in diet', 'Stage 2 hypertension', 'stage 3 CKD', 'Growth chart plotted', 'growth on skin of toe',
    'mass in the groin', 'nodular scabies', 'lump on the scalp', 'Review in 5/52 F/U', 'F/U x 15', 'Dr Hodge',
    'vials', 'Campaign flyer', 'carrier bag', 'Platform shoes', 'gelatin', 'Dilated cardiomyopathy',
    'Diltiazem 60mg', 'Keflex 500mg', 'Frusemide 40mg', 'Levofloxacin 500mg', 'Levocetirizine 5mg',
    'Topical steroid', 'Tamsulosin 0.4mg', 'test strips', 'Testis normal', 'Akwukwo form filled', 'giri giri',
    'bush burning smoke, dajin', 'sister in charge', 'Sister Mary, nurse in charge', 'parents informed',
    'Brother brought him in', 'uncle paid deposit', 'late for appointment', 'Mother late for appointment of today',
    'Cystitis', 'fibrosis of lung apex',
    -- The two clinical reviews of 2026-12-28, of v6 and v7 (v8).
    'NIPRD, Idu Industrial Area, Abuja', 'Idu Primary Health Clinic', 'Dr Ngu, Senior Registrar',
    'The Venerable J. Okafor', 'Hospital of Immaculate Conception', 'Bubo Memorial Clinic',
    'Ganja Primary Health Care', 'Zion Ogogoro Basic Health Center', 'Ijagbo, Oyun, Kwara State',
    'N/S 1L hanging, 20 dpm', 'Drip hanging in situ', 'BP 132/40 mmHg', 'Clinical audit 2026', 'AFI 3/7, MP pending',
    'PCP: Dr Bello', 'Pt neg on RDT', 'Blood group: A Rh. Positive', 'Rh: D+', 'Rh "D" Pos', 'Rh typing: positive',
    'O Rh D', 'hit by a heavy object', 'hit by articulated vehicle', 'beaten by rain', 'Eid-el-Kabir',
    'PID: 2023/00123', 'ANC 2.1 10^9/L', 'Blood group: O Rh +ve', 'O Rh+', 'Blood group AB Rh neg',
    'Rh factor: Positive', 'Rh (D) positive', 'Rh D: pos', 'Group B, Rh D Positive', 'Rh type: pos',
    'Blood grouping: A Rhesus D positive', 'Salbutamol inh 100mcg 2 puffs qds', 'Ventolin inh prn',
    'Symbicort inh 160/4.5 mcg bd', 'Beclomethasone inh: 2 puffs bd', 'IVF N/S 500ml 6hrly', 'IVF 5% D/S 1L 8hrly',
    'IVF: Ringer''s lactate 500ml', 'IVF normal saline', 'IVF D5W 500ml', 'IVF 1L over 4hrs', 'IVF 0.9% saline',
    'Hit by a car on Ikorodu road', 'Hit by a speeding okada', 'Hit by motorcycle, L tibia fracture',
    'Pedestrian hit by a moving vehicle', 'Hit by a commercial bus', 'IPV 1 given at 14 wks', 'IPV/OPV campaign',
    'IPV2', 'Appt moved to after Eid al-Adha', 'PID: 00234517', 'PID 1184', 'ANC 3.4 x 10^9/L', 'ANC: 2100 cells/ul',
    'TB 14.2 umol/L DB 4.1 umol/L', 'TB: 0.8 mg/dl', 'Skin prep with chlorhexidine', 'Syr PCM 10ml tds, 1 btl',
    'Mist KCl 1 btl', 'Senile cataract R eye', 'PICC line in situ', 'Stool for OCP', 'Cerebral sulci effaced on CT',
    'Mirabel Okafor, 23yrs F', 'Dept of Obstetrics & Gynaecology, Surgery, Paediatrics',
    'Royal Hospital & Maternity, Enugu', 'Mental state: alert, oriented', 'Hei 1.65m',
    'Blurred vision, seeing things double', 'TB 14 µmol/L', 'Alh. Musa Giya', 'Cut R wrist on broken glass, sutured',
    'NNS: neonatal sepsis', 'Sepsis of fetus or newborn', 'Retro-orbital headache with fever',
    'Retro orbital cellulitis R eye', 'Retrosternal chest pain', 'Retroauricular lymph node', 'Hives after peanuts',
    'RV function normal on echo', 'RV strain pattern', 'P24 pain score improving', 'P 24 beats/min',
    'Haematocrit (HCT) 36%', 'Hct 0.41', 'Crag of the hip not involved', 'Dog bite cat III, wound care',
    'Sputum culture: no growth', 'Smear layer removed, root canal', 'PPM leads in situ', 'Voice hoarse x 3/52',
    'Irritable, feverish child', 'Compulsory medical fitness', 'Mental foramen block, dental',
    'Patient alert, normal mental function', 'Altered mental status, ?cerebral malaria',
    'Photophobia and neck stiffness', 'Hydrophobia after dog bite', 'Post traumatic arthritis R knee',
    'Hysterectomy 2019 for fibroids', 'CBC: normal', 'F 32 yrs, trader', 'F45, hypertensive', 'Temp F 98.6',
    'General condition: fair', 'Generally unwell', 'Gen. exam: not pale, anicteric', 'Type and crossmatch 2 units',
    'Blood group type O', 'Phenoxymethylpenicillin 500mg', 'Hand and foot dermatitis', 'Hand, foot and mouth disease',
    'Foot drop R', 'Hypertensive crisis',
    'Hepatic encephalopathy', 'Hepatomegaly 4cm BCM', 'Hepatosplenomegaly', 
    'Hep-Lock flushed', 'Heparin lock flushed', 'Have breakfast before drugs', 'Having fever since Monday',
    'Haven Clinic, Ikeja', 'Avoid spicy food', 'Rash on trunk', 'Plantar warts, cryotherapy',
    'Common warts on fingers', 'Viral warts R hand', 'Ear discharge, purulent', 'Eye discharge x 2/7',
    'Wound discharge, swab taken', 'Nasal discharge', 'Discharge home tomorrow', 'Mouth ulcers', 'Aphthous ulcer',
    'Leg ulcer dressed', 'TV viewing distance advised', 'Uses CT scan report from UCH', 'Contact dermatitis',
    'Pregabalin 75mg nocte', 'GA planned, NPO from midnight', 'G5W 500ml', 'D5W 1L', 'P 78 R 20', 'P1 G1 bed space',
    'Grade 2 effort tolerance', 'BP 110/40 mmHg', 'BP 90/40, given bolus', 'Widal O 1/40 H 1/80', 'Titre 1/40',
    'VA 20/40 OD', 'Amlodipine/Valsartan 5/160', 'Olmesartan 40/12.5', 'Pt negative for malaria',
    'Pt positive for malaria parasite', 'PT +ve for mp', 'PT 14.1 (control 12)', 'Urine output 40ml/hr',
    'Pt, urine sample taken for m/c/s', 'Cephalic vein cannulated', 'Booked for hernia repair 14/1',
    'Booked for eye clinic', 'Laboratory request form', 'Laboured breathing, SpO2 88%', 'Cx spine X-ray normal',
    'Cervical spondylosis C5/6', 'Osteophytes at C5', 'Dilated pupils', 'Tympanic membranes intact',
    'Rupture of Achilles tendon', 'Liquid paraffin 15ml nocte', 'Hydrocele repair', 'Hernia of the cord',
    'Umbilical cord care, chlorhexidine gel', 'Abrupt onset of chest pain', 'Urine c/s requested',
    'Blood c/s: no growth x 5/7', 'Post op day 2, wound clean', 'Post-op C/S of wound swab', 'Urine C/S x 2 samples',
    'Previous culture report attached', 'MgSO4 2g iv for asthma', 'Normal delivery of drugs to ward',
    'Delivered by courier', 'Top up 2 units blood', 'Top of the foot swollen', 'Vit A, D & E',
    'Vitamin D and calcium', 'Vit D and C daily', 'Spermatic cord thickened', 'Varicocele grade 2',
    'Undescended testis', 'Perineal hygiene', 'Perianal abscess I&D', 'Implant removal R tibia (plate and screws)',
    'Dental implant review', 'IOL implanted R eye, cataract surgery', 'Oral pills preferred to injection',
    'FP 2 of 3 forms filled', 'Coil embolisation', 'Belle dey pain am', 'Ciwon ciki x 2/7', 'Ciwon kai da zazzabi',
    'Oyun LGA, Kwara State', 'Dr. Oyunlola', 'Copper sulphate test', 'Combination therapy',
    'Forced expiratory volume 2.1L', 'Pacemaker battery check',
    'Hearing aid battery changed', 'Brought in by husband', 'Accompanied by wife', 'Husband present at review',
    'History given by husband', 'Slipped and hit head on floor', 'Hit by okada, L leg injury', 'Kicked by a cow',
    'Human bite on finger', 'Road traffic accident', 'Air trafficking control officer', 'Penetrating eye injury',
    'Abusua Clinic', 'Drinks 3L of water daily', 'Encourage oral fluids, drink plenty water', 'Avoid soft drinks',
    'Hot drinks allowed', 'Tramadol 50mg prn for pain', 'Pentazocine 30mg im stat', 'Codeine linctus 5ml nocte',
    'Pethidine 50mg im post-op', 'Morphine 5mg iv', 'DF118 1 tab prn', 'Insulin dependent diabetic',
    'Oxygen dependent', 'Steroid dependent asthma', 'Igbo speaking, interpreter used', 'Tribe: Igbo',
    'Home address: Colorado Close, Abuja', 'Methylprednisolone 1g iv', 'Meth. blue drops',
    'Physiotherapy and rehabilitation of R knee', 'Stroke rehabilitation', 'Audit form completed',
    'Drug chart reviewed', 'Drug allergy: nil', 'IV drug given slowly', 'Lead poisoning',
    'Carbon monoxide exposure from generator', 'Took 2 tabs PCM this morning', 'Took folic acid daily',
    '1 tab OD x 30/7', 'Paracetamol 1g OD prn', 'Opp. First Bank, Aba Road', 'Hanging drop preparation',
    'Cut himself with kitchen knife, sutured', 'Fell from ladder', 'Wrist fracture, POP applied',
    'Cut on L forearm sutured', 'Hurt ankle at football', 'Life style modification', 'End of life care leaflet',
    'Tired easily on exertion', 'Fatigue x 2/52', 'Hiccups', 'Domestic staff medical exam', 'Physical exam: normal',
    'Chronic cough, smoker', 'Non-smoker', 'Harmattan dryness, emollient', 'Prothrombin time normal',
    'Sulphadoxine/pyrimethamine', 'Atovaquone/proguanil 250/100mg', 'Malarone 1 daily', 'PET-CT not available',
    'Dosage form: tabs', 'Hu CRP 3mg/L', 'Hounsfield 40 HU', 'SFH 36 bed ward', 'Thyroid function',
    'Antacid susp 10ml', 'Gestid 1 tab tds', 'Mist. Kaolin 15ml', 'Sick note 2 days', 'Single cell count',
    'Size 7 gloves', 'Cycle ergometer', 'Cancelled appointment', 'Embolism ruled out', 'Forensic unit phone ext 204',
    'Hct Ltd staff clinic', 'Sarcoidosis', 'Sarcopenia', 'Diabetes counselling given',
    'Dietary adherence counselling', 'Dysphagia', 
    'Cerebral palsy',
    'Parkinson''s disease', 'Ketamine 100mg iv for I&D', 'Propofol induction', 'Ondansetron 4mg',
    'Promethazine 25mg nocte', 'Atarax 25mg nocte', 'Stemetil 5mg tds', 'Aro', 'Aro Health Center', 'Oke Aro PHC',
    'referred to Aro Health Center', 'rehab', 'Mental Rehab Health Center', 'Stroke rehabilitation centre',
    'Candidate for surgery', 'candidates', 'BP 112/40', 'BP 130/40', 'BP 96/40', 'VA 20/40', 'Smear +ve for mp',
    'smear pos for malaria', 'Pt + relatives counselled', 'attacked by bees', 'attacked by a stray dog',
    'cut wrist on glass', 'cut wrist at work', 'Inject drug slowly over 5 min', 'injected drug over 5 min',
    'N/S 1L hanged at 20 dpm', 'MSM 500mg caps', 'Seretide inh 25/250', 'GA 10% lotion', 'Ega Health Clinic',
    'Heart To Heart Health Center', 'Labour Party', 'Workers day, 1 May', 'Potts Johnson PHC',
    'College of Art and Science', 'T B S Dental Clinic', 'Hearing aid fitted',
    -- What the exclusions are for.
    'Pt +ve for H pylori', 'Pt positive to Widal', 'Pt positive for occult blood',
    'Pt +ve on mRDT', 'Pt positive to malaria', 'Pt negative to all tests', 'PT + INR', 'Pt + 2 relatives',
    'N/S hanged at 5pm', 'N/S hanged on drip stand', 'Blood hanging at 2pm', 'cut wrist while cooking',
    'cut wrist while at work', 'Hei 120cm', 'Hei 98', 'injecting drug over 10 mins', '5 Lantoro Road, Aro, Abeokuta',
    'referred to Aro ward 3 PHC', 'Oyun Road, Ilorin', 'Offa/Oyun federal constituency', 'getting high BP readings',
    'gets high fever at night', 'sugar gets high after meals', 'drinks 2 bottles of water daily',
    'drinks 3 cans of malt', 'sees things that are far', 'seeing things normally', 'contact tracing for Lassa fever',
    'Amlodipine 5mg od', 'Malaria', 'Hb 11.2 g/dL', 'Hb 11.2', 'HbA1c', 'Hb1Ac', 'Paracetamol 1g qds',
    'Amoxicillin 500mg tds', 'Amoxil', 'Augmentin 625mg bd', 'Coartem', 'Lonart', 'Flagyl', 'Panadol',
    'Emzor paracetamol', 'Metformin 500mg bd', 'Lisinopril 10mg', 'Artesunate', 'Artemether + lumefantrine',
    'Atenolol 50mg', 'Vitamin B12', 'Vitamin C', 'Folic acid 5mg daily', 'Ferrous sulfate', 'Omeprazole 20mg nocte',
    'Ibuprofen 400mg prn', 'Azithromycin', 'Acyclovir 200mg',
    'FBC', 'Full blood count', 'PCV 33%', 'WBC 6.4', 'Platelets 250', 'ESR 20 mm/hr', 'E/U/Cr', 'Urea 4.5 mmol/L',
    'LFT', 'ALT 32 u/l', 'Fasting blood sugar', 'RBS 5.6', 'Widal test', 'MP +', 'Malaria parasite ++', 'Urinalysis',
    'Urine m/c/s', 'Lipid profile', 'TSH', 'INR 1.1', 'H. pylori', 'Pack cell volume',
    'T3', 'T4', 'C-reactive protein', 'Hepatic function',
    'Hypertension', 'HTN', 'Type 2 diabetes mellitus', 'URTI', 'Typhoid fever', 'Peptic ulcer disease', 'Pneumonia',
    'Asthma', 'Osteoarthritis', 'Cataract', 'Gastroenteritis', 'BP 130/80', 'Pulse 78/min', 'Temp 36.8', 'SpO2 98%',
    'Weight 70 kg', 'Allergic to penicillin', 'Alcohol swab', 'Alcohol wipe', 'Retro-orbital pain',
    'retrosternal pain', 'Grape juice', 'Addison''s disease', 'Mental status alert', 'uptake', 'started', 'party',
    'heart', 'part 2', 'chart', 'warts and all', 'Stable', 'Startup', 'Pepsi', 'Preparation H', 'Truvadaxin', 'Kochia',
    'Haktan', 'Para 500mg tds', 'Para 2 tabs tds', 'para 1 g qds', 'Paracetamol 2 tabs', '1 tbs nocte', 'hives', 'Hives rash',
    'Depo-Medrol 80mg im', 'Depo Medrol 40mg', 'Hb: 11.2 g/dL', 'Hb. 9.8', 'Hb - 10', 'Haemoglobin 12.1',
    'retroperitoneal', 'retrospective', 'retroverted uterus', '1 t bd', 'Vit B', 'Vit B complex', 'Vit C', 'hepatic',
    'heparin', 'ectoparasite', 'ectopy', 'Benadryl', 'anterior', 'anchor', 'paraffin', 'parasite', 'parenteral',
    'additional', 'middle', 'prednisolone', 'preference', 'tender', 'Rapid pulse', 'compress', 'Impression', 'suppress',
    'SOB on exertion', 'sclera', 'serology', 'serum', 'hemp seed', 'mentholated', 'metal', 'use as directed', 'reuse',
    'bruised', 'causes', 'because', 'dose', 'dosage', 'doses', 'Diclofenac 75mg im', 'smart', 'Cartia',
    'tubeless', 'tube', 'tab', 'tabs', 'stab wound', 'dish', 'taffeta', 'epidural', 'rapid', 'stupid',
    'Haktan ', '4 hourly', '24 hr', 'every 4hr', 'b.d.', 'o.d.', 'p.o. b.d.', 'i.v. fluids', 'P.R.N.',
    '1 tab tds x 5/7', '1-0-1', 'A.M.', 'vit. D3', 'O.D. 5mg', 'Kogi State', 'as directed',
    'Urine C/S', 'Wound swab C/S', 'Blood C/S 48 hrs', 'Alcohol pad', 'alcohol-free gel', 'expression', 'Food poisoning', 'seroma',
    'seropurulent', 'simple', 'SC injection', 'S/C', 'Hb 9', 'Hgb 10.1', 'sick leave', 'moody', 'multiple', 'multipurpose',
    'gait normal', 'gas', 'GA done', 'P2', 'party', 'maternal aunt', 'Caesium', 'hit his head', 'took tablets', 'depot',
    'BP 90/40', 'BP 90/60', 'Co-trimoxazole 800/160', '1/4 tab', '80/400mg', 'PT 12 seconds', 'PT/INR', 'pt seen', 'pt stable', 'Aromatic', 'cut on finger',
    '10/40 mg', '10/40 mgs', '36/40 mmHg', 'VA 20/40', 'VA at 20/400', '1/12/40', 'IPV 2 given', 'IPV 1 & 2', 'Meth. 250mg',
    'hit by cars', 'hit by a motorcycle', 'hit by a motorcyclist', 'hit by a biker',
    '10/12/40', '12/12/40', 'DOB 1/12/40', '1.5/40', '112/40', '132/40', '2.12/40', '1/20/40', 'PT +ve MP', 'blood smear pos for mp',
    '10/40mg', '20/40 tabs', '20/40 od',
    'IV Meth. pred 40mg', 'Meth. prednisolone 1g', 'Tab Meth. dopa 250', 'Meth.dopa 250mg tds',
    'wrist pain', 'hanger', 'candid', 'took folic acid', 'rehabilitation', 'exposed skin', 'section', 'Juniper', 'smears', 'poor hearing',
    'it-00000000000afb12', 'it-0cd4000000000000', 'it-0000000000000a01-2', '1afb2cd4-0cd4-4afb-8cd4-1cd41afb1cd4',
    'p1-l1', 'afb1cd4afb1cd4afb1cd4afb1cd4afb11'
  ]::text[]) term;
do $$
declare
  wrong text;
begin
  select string_agg(format('%s (expected %s)', term, case when expected then 'sensitive' else 'ordinary' end), '; ')
    into wrong
    from sensitive_terms where ocr.learning_value_sensitive(term) is distinct from expected;
  if wrong is not null then
    raise exception 'the sensitive check answers wrongly for: %', wrong;
  end if;
end $$;
select pg_temp.learning_check('every term of both reviews is sensitive, in the middle of a line and in capitals too',
  (select bool_and(ocr.learning_value_sensitive('Plan: ' || term || ', review') and
     ocr.learning_value_sensitive(upper(term))) from sensitive_terms where expected));
select pg_temp.learning_check('no ordinary term is sensitive, in the middle of a line too',
  (select count(*) >= 29 and not bool_or(ocr.learning_value_sensitive('Plan: ' || term || ', review'))
     from sensitive_terms where not expected and term !~ '[0-9a-f]{16}|-0cd4-'));
select pg_temp.learning_check('invisible characters and typographic spaces hide nothing',
  ocr.learning_value_sensitive(U&'H\200BIV') and ocr.learning_value_sensitive(U&'T\00ADB')
  and ocr.learning_value_sensitive(U&'viral\00A0load') and ocr.learning_value_sensitive(E'viral\n\tload'));
select pg_temp.learning_check('nothing, an empty value and white space are not sensitive',
  not ocr.learning_value_sensitive(null) and not ocr.learning_value_sensitive('')
  and not ocr.learning_value_sensitive(E' \n\t'));
select pg_temp.learning_check('no runtime role may run the sensitive check',
  not exists (select 1 from pg_roles role_row where role_row.rolname like 'hid\_%' and not role_row.rolsuper
               and role_row.oid <> (select proowner from pg_proc
                                     where oid = 'ocr.learning_value_sensitive(text)'::regprocedure)
               and has_function_privilege(role_row.oid, 'ocr.learning_value_sensitive(text)', 'EXECUTE')));

do $$
declare
  failures text;
begin
  select string_agg(format('%s: expected %s, got %s', name, expected, actual), E'\n') into failures
    from learning_cases where expected <> actual;
  if failures is not null then
    raise exception 'OCR correction observation cases failed:%', E'\n' || failures;
  end if;
  raise notice 'OCR correction observations: % cases passed', (select count(*) from learning_cases);
end $$;

rollback;
