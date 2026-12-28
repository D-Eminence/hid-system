\set ON_ERROR_STOP on
-- 0173: OCR learning rules. Rollback-only. Every person, facility and
-- document here is made up (Rules Test Clinic A/B, fictional staff).
--
-- Proves, as the exact runtime roles (hid_ocr_api_runtime for the OCR API,
-- hid_identity_api_runtime for the admin console) with the session settings
-- each service sets:
--   - the security properties, EXECUTE grants, forced row-level security and
--     the absence of any table privilege for a runtime role;
--   - switch-on: a facility rule after 5 identical corrections from 3 staff at
--     that facility with no conflict; none with a conflicting (NULL) row, with
--     two different values, with 2 staff only, or with evidence older than
--     180 days; a platform rule from 5 corrections, 3 staff and 2 facilities
--     combined (and no facility rule from the part at one facility); a
--     replay switches nothing on twice;
--   - the seal: made-up corrections at sealed QA or demo facilities neither
--     make a platform rule nor stand in its way, a sealed facility is shown
--     no platform rule and may not report one, its own rules work, and its
--     showings do not retire a platform rule;
--   - a strength rule learnt on one medicine is shown for that medicine only;
--   - suggestions: the facility's rule first, else the platform's; another
--     facility sees only the platform's; a rule set switched off is left
--     out (a facility switched off shows nothing, the platform's rules
--     included); malformed keys, a session without a membership and a membership
--     without ocr.job.read are refused;
--   - showings: recorded once per rule and validation; a rule retires when 3
--     of its last 10 showings were not taken; it re-arms only from evidence
--     of a day after its retirement; showings of an unknown rule, another facility's
--     rule, a rule shown on an item whose key (field, read digest) is not the
--     rule's own, a bad outcome or shape are refused with nothing written;
--   - a review without a mark in ocr.learning_checked_reviews neither records
--     a showing nor switches a rule on (55000);
--   - an active rule judged again after a sensitive document's rows went: it
--     stays, with its counts as they are now, while its own corrections still
--     reach the switch-on terms, and is retired when they do not, when one
--     disagrees, or with 3 of its last 10 showings not taken;
--   - the kill switch: only a platform super admin in a platform session
--     with healthcare-operations sets it, with a platform audit row; others,
--     bad input and an unknown facility are refused; the overview gives
--     counts to platform administrators only;
--   - the platform summary: item and review rows per ISO week, facility and
--     prompt version, groups under 20 suppressed, codes outside the code
--     pattern counted as other, an audit row with counts; refused without
--     platform.operations.read, from a facility session, and for a bad range.
begin;

-- Security properties.
do $$
declare
  mismatch text;
  ocr_owner oid := (select relowner from pg_class where oid = 'ocr.jobs'::regclass);
begin
  select string_agg(format('%s: definer=%s owner=%s', p.oid::regprocedure, p.prosecdef, p.proowner::regrole), '; ')
    into mismatch
    from pg_proc p
    join (values
      ('ocr.learning_after_validation(uuid,jsonb)'::regprocedure, true),
      ('ocr.reading_suggestions(jsonb)'::regprocedure, true),
      ('ocr.set_learning_switch(text,uuid,boolean,text)'::regprocedure, true),
      ('ocr.learning_overview()'::regprocedure, true),
      ('ocr.review_outcome_summary(date,date)'::regprocedure, true),
      ('ocr.purge_learning_showings(integer)'::regprocedure, true),
      ('ocr.learning_evaluate(text,bytea)'::regprocedure, false),
      ('ocr.learning_rejudge(uuid,boolean)'::regprocedure, false),
      ('ocr.learning_sealed_facility(uuid)'::regprocedure, false))
      expected(proc, definer) on p.oid = expected.proc
   where p.prosecdef <> expected.definer or p.proowner <> ocr_owner
      or p.proconfig is null or p.proconfig[1] not like 'search_path=pg_catalog, %';
  if mismatch is not null then
    raise exception '0173 command security properties differ: %', mismatch;
  end if;
  select string_agg(format('%s to %s', p.oid::regprocedure, coalesce(grantee.rolname, 'PUBLIC')), '; ')
    into mismatch
    from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) privilege
    left join pg_roles grantee on grantee.oid = privilege.grantee
   where p.pronamespace = 'ocr'::regnamespace
     and p.proname in ('learning_sealed_facility', 'learning_evaluate', 'learning_rejudge', 'learning_after_validation',
       'reading_suggestions', 'set_learning_switch', 'learning_overview', 'review_outcome_summary', 'purge_learning_showings')
     and privilege.privilege_type = 'EXECUTE' and privilege.grantee <> p.proowner
     and (p.proname, coalesce(grantee.rolname, 'PUBLIC')) not in (
       ('learning_after_validation', 'hid_ocr_runtime'), ('reading_suggestions', 'hid_ocr_runtime'),
       ('set_learning_switch', 'hid_identity_runtime'), ('learning_overview', 'hid_identity_runtime'),
       ('review_outcome_summary', 'hid_identity_runtime'), ('purge_learning_showings', 'hid_ocr_worker'));
  if mismatch is not null then
    raise exception 'unexpected EXECUTE grants on the 0173 commands: %', mismatch;
  end if;
  if (select count(*) from pg_proc p, aclexplode(p.proacl) privilege
       where p.pronamespace = 'ocr'::regnamespace and privilege.privilege_type = 'EXECUTE'
         and (p.proname, privilege.grantee::regrole::text) in (
           ('learning_after_validation', 'hid_ocr_runtime'), ('reading_suggestions', 'hid_ocr_runtime'),
           ('set_learning_switch', 'hid_identity_runtime'), ('learning_overview', 'hid_identity_runtime'),
           ('review_outcome_summary', 'hid_identity_runtime'), ('purge_learning_showings', 'hid_ocr_worker'))) <> 6 then
    raise exception 'the 0173 EXECUTE grants are incomplete';
  end if;
  select string_agg(format('%s %s %s', role_row.rolname, privilege, table_name), '; ') into mismatch
    from pg_roles role_row
    cross join unnest(array['ocr.learning_rules', 'ocr.learning_rule_showings', 'ocr.learning_switches']) table_name
    cross join unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER']) privilege
   where role_row.rolname like 'hid\_%' and not role_row.rolsuper
     and not pg_has_role(role_row.oid, (select relowner from pg_class where oid = table_name::regclass), 'MEMBER')
     and has_table_privilege(role_row.oid, table_name, privilege);
  if mismatch is not null then
    raise exception 'a runtime role has a privilege on a 0173 table: %', mismatch;
  end if;
  -- Days only: no table of rules or showings keeps a time of day.
  if exists (select 1 from information_schema.columns
              where table_schema = 'ocr' and table_name in ('learning_rules', 'learning_rule_showings')
                and data_type like 'time%')
     or (select count(*) from information_schema.columns
          where table_schema = 'ocr' and table_name in ('learning_rules', 'learning_rule_showings')
            and data_type = 'date') <> 3 then
    raise exception 'the 0173 rules and showings must keep days only';
  end if;
  -- The policies follow the tables' owner, but for the two the summary uses (named in 0173's header).
  if (select count(*) from pg_policy p
       where p.polrelid in ('ocr.learning_rules'::regclass, 'ocr.learning_rule_showings'::regclass,
                            'ocr.learning_switches'::regclass)
         and pg_get_expr(p.polqual, p.polrelid) like '%relowner%'
         and pg_get_expr(p.polqual, p.polrelid) = pg_get_expr(p.polwithcheck, p.polrelid)) <> 3 then
    raise exception 'the 0173 policies must compare the running role with the table''s owner';
  end if;
  select string_agg(p.oid::regprocedure::text, ', ') into mismatch from pg_proc p
   where p.pronamespace = 'ocr'::regnamespace and p.prosrc ~ '\m0[0-9]{3}\M'
     and p.proname in ('learning_sealed_facility', 'learning_evaluate', 'learning_rejudge', 'learning_after_validation',
       'reading_suggestions', 'set_learning_switch', 'learning_overview', 'review_outcome_summary',
       'purge_learning_showings');
  if mismatch is not null then
    raise exception 'a function body names a migration number: %', mismatch;
  end if;
  if (select count(*) from pg_class c
       where c.oid in ('ocr.learning_rules'::regclass, 'ocr.learning_rule_showings'::regclass,
                       'ocr.learning_switches'::regclass)
         and c.relrowsecurity and c.relforcerowsecurity
         and not exists (select 1 from aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
                          where a.grantee <> c.relowner)
         and (select count(*) from pg_policy p where p.polrelid = c.oid) = 1) <> 3 then
    raise exception 'the 0173 tables must force row-level security, grant nothing and have one owner policy';
  end if;
end $$;

-- Fixtures (triggers and references skipped while they are inserted).
set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  ('d1190000-0000-4000-8000-000000000001', 'Rules Test Organization', 'rules-test-organization');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('d1190000-0000-4000-8000-00000000000a', 'd1190000-0000-4000-8000-000000000001', 'Rules Test Clinic A',
   'RULES-A', 'Africa/Lagos', true, 'verified'),
  ('d1190000-0000-4000-8000-00000000000b', 'd1190000-0000-4000-8000-000000000001', 'Rules Test Clinic B',
   'RULES-B', 'Africa/Lagos', true, 'verified');
-- Staff 1-6 (1 doctor A, 2 nurse A, 3 lab A, 4 clinician A, 5 doctor B, 6
-- nurse B, 7 pharmacist A); platform accounts 8 super admin, 9 platform
-- admin, 10 support admin (no platform.operations.read).
insert into auth.accounts (id, subject, email, display_name, status)
select ('d1191000-0000-4000-8000-0000000000' || lpad(a.n::text, 2, '0'))::uuid, 'staff:rules-' || a.name,
       'rules-' || a.name || '@example.invalid', 'Rules ' || a.name, 'active'
  from (values (1, 'doctor-a'), (2, 'nurse-a'), (3, 'lab-a'), (4, 'clinician-a'), (5, 'doctor-b'), (6, 'nurse-b'),
               (7, 'pharmacist-a'), (8, 'super'), (9, 'platform-admin'), (10, 'support'), (11, 'worker'))
       a(n, name);
update auth.accounts set subject = 'workload:rules-worker' where id = 'd1191000-0000-4000-8000-000000000011';
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select ('d1192000-0000-4000-8000-0000000000' || lpad(m.n::text, 2, '0'))::uuid,
       ('d1191000-0000-4000-8000-0000000000' || lpad(m.n::text, 2, '0'))::uuid, 'Rules staff ' || m.n,
       'rules-staff-' || m.n || '@example.invalid', 'verified', m.role
  from (values (1, 'doctor'), (2, 'nurse'), (3, 'lab'), (4, 'clinician'), (5, 'doctor'), (6, 'nurse'),
               (7, 'pharmacist')) m(n, role);
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, active)
select ('d1193000-0000-4000-8000-0000000000' || lpad(m.n::text, 2, '0'))::uuid,
       ('d1192000-0000-4000-8000-0000000000' || lpad(m.n::text, 2, '0'))::uuid,
       ('d1191000-0000-4000-8000-0000000000' || lpad(m.n::text, 2, '0'))::uuid, 'd1190000-0000-4000-8000-000000000001',
       ('d1190000-0000-4000-8000-00000000000' || m.facility)::uuid, m.role, m.role, true
  from (values (1, 'a', 'doctor'), (2, 'a', 'nurse'), (3, 'a', 'lab'), (4, 'a', 'clinician'), (5, 'b', 'doctor'),
               (6, 'b', 'nurse'), (7, 'a', 'pharmacist')) m(n, facility, role);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select ('d1194000-0000-4000-8000-0000000000' || lpad(m.n::text, 2, '0'))::uuid,
       ('d1191000-0000-4000-8000-0000000000' || lpad(m.n::text, 2, '0'))::uuid, m.role, 'facility',
       ('d1193000-0000-4000-8000-0000000000' || lpad(m.n::text, 2, '0'))::uuid,
       ('d1190000-0000-4000-8000-00000000000' || m.facility)::uuid, 'Synthetic rules test'
  from (values (1, 'a', 'doctor'), (2, 'a', 'nurse'), (3, 'a', 'lab'), (4, 'a', 'clinician'), (5, 'b', 'doctor'),
               (6, 'b', 'nurse'), (7, 'a', 'pharmacist')) m(n, facility, role);
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason) values
  ('d1194000-0000-4000-8000-000000000008', 'd1191000-0000-4000-8000-000000000008', 'platform_super_admin', 'platform', 'Synthetic rules test'),
  ('d1194000-0000-4000-8000-000000000009', 'd1191000-0000-4000-8000-000000000009', 'platform_admin', 'platform', 'Synthetic rules test'),
  ('d1194000-0000-4000-8000-000000000010', 'd1191000-0000-4000-8000-000000000010', 'support_admin', 'platform', 'Synthetic rules test'),
  ('d1194000-0000-4000-8000-000000000011', 'd1191000-0000-4000-8000-000000000011', 'ocr_worker', 'platform', 'Synthetic rules worker');
-- A document, job and reading for each validation d1195000-...-<id>, and the mark of a review checked and found
-- ordinary. The reading holds it-1, a medicine read as "Amoxicilin", and it-2, one whose name was read rightly.
create function pg_temp.checked_reviews() returns void language sql as $$
  insert into ocr.jobs (id, facility_id, document_id, patient_id, source_object_version_id, source_sha256_hex,
    idempotency_key, request_sha256, provider, max_attempts, created_by, created_by_membership_id, correlation_id,
    status, attempt_count, completed_at)
  select v.job_id, v.facility_id, overlay(v.id::text placing 'd1196000' from 1 for 8)::uuid, gen_random_uuid(), 'rules-v1',
         repeat('1', 64), 'rules-job-' || v.id, repeat('e', 64), 'rules-provider', 3, v.validated_by,
         v.validated_by_membership_id, 'rules-fixture', 'validated', 1, clock_timestamp()
    from ocr.validations v where v.id::text like 'd1195000-%'
     and not exists (select 1 from ocr.jobs job where job.id = v.job_id);
  insert into ocr.extractions (id, job_id, facility_id, document_id, patient_id, extraction_version, attempt_no,
    provider, provider_model, provider_result_key, content_sha256, source_object_version_id, source_sha256_hex,
    raw_text, structured_payload, confidence, provenance)
  select v.extraction_id, v.job_id, v.facility_id, job.document_id, job.patient_id, 1, 1, 'rules-provider',
         'synthetic-model', 'rules-result-' || v.id, repeat('a', 64), 'rules-v1', repeat('1', 64), 'Fictional reading line',
         '{"contract":"hid-paper-reading-v2","pages":[],"items":[
           {"id":"it-1","kind":"medicine","fields":{"name":"Amoxicilin","strength":"50mg"}},
           {"id":"it-2","kind":"medicine","fields":{"name":"Ciprofloxacin","strength":"50mg"}}]}'::jsonb, 0.9, '{}'::jsonb
    from ocr.validations v join ocr.jobs job on job.id = v.job_id
   where v.id::text like 'd1195000-%'
     and not exists (select 1 from ocr.extractions extraction where extraction.id = v.extraction_id);
  insert into ocr.learning_checked_reviews (validation_id, facility_id, document_id)
  select v.id, v.facility_id, job.document_id from ocr.validations v join ocr.jobs job on job.id = v.job_id
   where v.id::text like 'd1195000-%'
  on conflict (validation_id) do nothing;
$$;
-- Validations 1-8 by the doctor at A and 9 by the doctor at B, all accepted
-- now, each saying that it-1 and it-2 were misread (references skipped).
insert into ocr.validations (id, job_id, facility_id, extraction_id, validation_version, validated_payload,
  corrections, reason, validated_by, validated_by_membership_id, disposition, target_domain, candidate_type,
  accepted_fields, rejected_fields, provenance, idempotency_key, request_sha256)
select ('d1195000-0000-4000-8000-00000000000' || n)::uuid, gen_random_uuid(),
       case when n = 9 then 'd1190000-0000-4000-8000-00000000000b' else 'd1190000-0000-4000-8000-00000000000a' end::uuid,
       gen_random_uuid(), 1, '{}'::jsonb,
       '[{"itemId":"it-1","field":"medicationText","newValue":"Amoxicillin","fields":["name"],"changeReason":"misread"},
         {"itemId":"it-2","field":"strengthText","newValue":"500mg","fields":["strength"],"changeReason":"misread"}]'::jsonb, 'Reviewer checked the fictional page',
       case when n = 9 then 'd1191000-0000-4000-8000-000000000005' else 'd1191000-0000-4000-8000-000000000001' end::uuid,
       case when n = 9 then 'd1193000-0000-4000-8000-000000000005' else 'd1193000-0000-4000-8000-000000000001' end::uuid,
       'validated', 'PHARMACY', 'historical_medication_evidence',
       '{"medications":[{"itemId":"it-1","medicationText":"Amoxicillin"},{"itemId":"it-2","medicationText":"Ciprofloxacin","strengthText":"500mg"}]}'::jsonb, '[]'::jsonb,
       '{"source":"human_review"}'::jsonb, 'rules-validation-' || n || 'xxxxxx', repeat('b', 64)
  from generate_series(1, 9) n;
select pg_temp.checked_reviews();
-- Earlier evidence (keys K1-K6 are the digests 11..11 to 66..66).
create function pg_temp.staff_key(account text) returns bytea language sql as $$
  select public.hmac(convert_to(account, 'UTF8'), (select key from ocr.learning_key where id = 1), 'sha256')
$$;
-- The keyed digest 0172 stores for the key the OCR API sends as repeat(n, 64).
create function pg_temp.k(n integer) returns bytea language sql as $$
  select public.hmac(decode(repeat(n::text, 64), 'hex'), (select key from ocr.learning_key where id = 1), 'sha256')
$$;
create function pg_temp.vkey(validation text) returns bytea language sql as $$
  select public.hmac(convert_to(validation, 'UTF8'), (select key from ocr.learning_key where id = 1), 'sha256')
$$;
insert into ocr.correction_observations (facility_id, field_class, read_digest, suggest_value, staff_key,
  validation_key, observed_on)
select ('d1190000-0000-4000-8000-00000000000' || e.facility)::uuid, 'name', pg_temp.k(e.k), e.value,
       pg_temp.staff_key('d1191000-0000-4000-8000-00000000000' || e.staff),
       public.digest(gen_random_uuid()::text, 'sha256'),
       (clock_timestamp() at time zone 'UTC')::date - e.age
  from (values
    -- K1: 4 at A from nurse (2), lab, clinician: with the doctor's, a facility rule.
    (1, 'a', 2, 'Amoxicillin', 1), (1, 'a', 2, 'Amoxicillin', 2),
    (1, 'a', 3, 'Amoxicillin', 1), (1, 'a', 4, 'Amoxicillin', 1),
    -- K2: enough, but one conflicting correction.
    (2, 'a', 2, 'Amoxicillin', 1), (2, 'a', 3, 'Amoxicillin', 1),
    (2, 'a', 4, 'Amoxicillin', 1), (2, 'a', 2, 'Amoxicillin', 2),
    (2, 'a', 3, null, 1),
    -- K3: two different values.
    (3, 'a', 2, 'Amoxicillin', 1), (3, 'a', 3, 'Amoxicillin', 1),
    (3, 'a', 4, 'Ampicillin', 1), (3, 'a', 2, 'Ampicillin', 2),
    -- K4: 5 from the nurse alone (2 staff with the doctor's).
    (4, 'a', 2, 'Amoxicillin', 1), (4, 'a', 2, 'Amoxicillin', 2),
    (4, 'a', 2, 'Amoxicillin', 3), (4, 'a', 2, 'Amoxicillin', 4),
    (4, 'a', 2, 'Amoxicillin', 5),
    -- K5: enough, but older than 180 days.
    (5, 'a', 2, 'Amoxicillin', 181), (5, 'a', 3, 'Amoxicillin', 181),
    (5, 'a', 4, 'Amoxicillin', 181), (5, 'a', 2, 'Amoxicillin', 182),
    -- K6: 2 at A and 2 at B: with the doctor's, a platform rule only.
    (6, 'a', 2, 'Paracetamol', 1), (6, 'a', 3, 'Paracetamol', 1),
    (6, 'b', 6, 'Paracetamol', 1), (6, 'b', 6, 'Paracetamol', 2))
    e(k, facility, staff, value, age);
set local session_replication_role = origin;

create temporary table rules_cases (name text primary key, expected text, actual text) on commit drop;
grant all on rules_cases to public;
create function pg_temp.rules_try(case_name text, statement text, expected text) returns void
language plpgsql as $$
declare
  outcome text := 'ok';
begin
  begin
    execute statement;
  exception when others then
    outcome := sqlstate;
  end;
  insert into rules_cases (name, expected, actual) values (case_name, expected, outcome);
end $$;
create function pg_temp.rules_check(case_name text, ok boolean) returns void language plpgsql as $$
begin
  insert into rules_cases (name, expected, actual) values (case_name, 'true', coalesce(ok, false)::text);
end $$;
create function pg_temp.as_staff(n integer, facility text) returns void language sql as $$
  select set_config('app.actor_subject', 'staff:rules-' || (array['doctor-a', 'nurse-a', 'lab-a', 'clinician-a', 'doctor-b', 'nurse-b',
           'pharmacist-a', 'super', 'platform-admin', 'support'])[n], true),
    set_config('app.facility_id', 'd1190000-0000-4000-8000-00000000000' || facility, true),
    set_config('app.membership_id', 'd1193000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'), true),
    set_config('app.correlation_id', 'rules-suite-staff', true),
    set_config('app.purpose_of_use', 'healthcare-operations', true);
$$;
create function pg_temp.as_platform(n integer, purpose text default 'healthcare-operations') returns void
language sql as $$
  select set_config('app.actor_subject', 'staff:rules-' || (array['doctor-a', 'nurse-a', 'lab-a', 'clinician-a', 'doctor-b', 'nurse-b',
           'pharmacist-a', 'super', 'platform-admin', 'support'])[n], true),
    set_config('app.facility_id', '', true), set_config('app.membership_id', '', true),
    set_config('app.correlation_id', 'rules-suite-platform', true), set_config('app.purpose_of_use', purpose, true);
$$;
-- The key list of a reading, as the OCR API sends it.
create function pg_temp.keys(variadic ks integer[]) returns jsonb language sql as $$
  select coalesce(jsonb_agg(jsonb_build_object('field', 'name', 'readDigest', repeat(k::text, 64),
           'contextDigest', null)), '[]'::jsonb)
    from unnest(ks) k
$$;
create function pg_temp.observations(value text, variadic ks integer[]) returns jsonb language sql as $$
  select jsonb_agg(jsonb_build_object('field', 'name', 'itemId', 'it-1', 'readDigest', repeat(k::text, 64),
           'contextDigest', null, 'suggestValue', value))
    from unnest(ks) k
$$;
-- (SECURITY DEFINER: the suite's owner looks the rule up for the runtime-role sections.)
create function pg_temp.rule_of(scope text, k integer, facility text default null) returns uuid language sql
security definer as $$
  select id from ocr.learning_rules
   where learning_rules.scope = rule_of.scope and read_digest = pg_temp.k(k) and status = 'active'
     and facility_id is not distinct from ('d1190000-0000-4000-8000-00000000000' || facility)::uuid
$$;
-- One showing as ocr-api sends it: the rule, what was saved (the rule's own value for "taken"; none of a list for "not
-- taken"), and the rule's own key (field, the raw read digest of the item it was shown on; key k's digest is k repeated 64 times, as pg_temp.keys sends it). SECURITY DEFINER, as rule_of.
create function pg_temp.shown(rule uuid, outcome text, k integer, field text default 'name') returns jsonb
language sql security definer as $$
  select jsonb_build_object('ruleId', rule, 'countsIfTaken', true, 'field', field, 'readDigest', repeat(k::text, 64),
    'savedValue', case outcome when 'accepted' then coalesce((select suggest_value from ocr.learning_rules where id = rule),
      'Amoxicillin') when 'rejected' then null else E'not a\nlist value' end,
    'contextDigest', case when field in ('strength', 'unit') then repeat('e', 64) end)
$$;
grant execute on all functions in schema pg_temp to public;

-- A. Switch-on: the doctor at A saves V1 with K1-K6.
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_check('V1 observations recorded',
  ocr.record_correction_observations('d1195000-0000-4000-8000-000000000001',
    pg_temp.observations('Amoxicillin', 1, 2, 3, 4, 5) || pg_temp.observations('Paracetamol', 6)) = 6);
select pg_temp.rules_check('two rules switch on',
  ocr.learning_after_validation('d1195000-0000-4000-8000-000000000001', '[]') =
    '{"showings":0,"retired":0,"activated":2}'::jsonb);
select pg_temp.rules_check('a replay switches nothing on twice',
  ocr.learning_after_validation('d1195000-0000-4000-8000-000000000001', '[]') ->> 'activated' = '0');
reset role;
select pg_temp.rules_check('K1: a facility rule at A, from 5 corrections and 4 staff',
  (select count(*) = 1 and bool_and(suggest_value = 'Amoxicillin' and supporting_corrections = 5
            and supporting_staff = 4 and supporting_facilities = 1)
     from ocr.learning_rules where read_digest = pg_temp.k(1) and scope = 'facility'
      and facility_id = 'd1190000-0000-4000-8000-00000000000a'));
select pg_temp.rules_check('K2 (a conflict), K3 (two values), K4 (2 staff), K5 (old evidence): no rule',
  not exists (select 1 from ocr.learning_rules where read_digest in (pg_temp.k(2), pg_temp.k(3), pg_temp.k(4),
    pg_temp.k(5))));
select pg_temp.rules_check('K6: a platform rule from 2 facilities, and no facility rule',
  (select count(*) = 1 and bool_and(scope = 'platform' and facility_id is null and suggest_value = 'Paracetamol'
            and supporting_facilities = 2 and supporting_staff = 4)
     from ocr.learning_rules where read_digest = pg_temp.k(6)));

-- B. Suggestions. A platform rule for K1 too (another value), to show the
-- facility's rule goes first.
set local session_replication_role = replica;
insert into ocr.learning_rules (scope, facility_id, field_class, read_digest, suggest_value,
  supporting_corrections, supporting_staff, supporting_facilities)
values ('platform', null, 'name', pg_temp.k(1), 'Ampicillin', 5, 3, 2);
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_check('at A: K1 the facility rule, K6 the platform rule, K2 none',
  (select count(*) = 2
          and count(*) filter (where read_digest = repeat('1', 64) and scope = 'facility'
                                 and suggest_value = 'Amoxicillin') = 1
          and count(*) filter (where read_digest = repeat('6', 64) and scope = 'platform'
                                 and suggest_value = 'Paracetamol') = 1
     from ocr.reading_suggestions(pg_temp.keys(1, 6, 2))));
select pg_temp.rules_check('no key, no suggestion', not exists (select 1 from ocr.reading_suggestions('[]')));
select pg_temp.rules_try('keys not an array', $q$select * from ocr.reading_suggestions('{}')$q$, '22023');
select pg_temp.rules_try('a key with an extra member',
  $q$select * from ocr.reading_suggestions('[{"field":"name","contextDigest":null,"readDigest":"1111111111111111111111111111111111111111111111111111111111111111","text":"x"}]')$q$,
  '22023');
select pg_temp.rules_try('501 keys',
  $q$select * from ocr.reading_suggestions((select jsonb_agg(jsonb_build_object('field','name','contextDigest',null,'readDigest',lpad(to_hex(n),64,'0'))) from generate_series(1,501) n))$q$,
  '22023');
select pg_temp.as_staff(5, 'b');
select pg_temp.rules_check('at B: K1 the platform rule only, K6 the platform rule',
  (select count(*) = 2 and bool_and(scope = 'platform')
          and count(*) filter (where read_digest = repeat('1', 64) and suggest_value = 'Ampicillin') = 1
     from ocr.reading_suggestions(pg_temp.keys(1, 6))));
select pg_temp.as_staff(7, 'a');
select pg_temp.rules_try('a pharmacist without ocr.job.read',
  $q$select * from ocr.reading_suggestions('[]')$q$, '42501');
select set_config('app.membership_id', '', true);
select pg_temp.rules_try('a session without a membership', $q$select * from ocr.reading_suggestions('[]')$q$, '42501');
select pg_temp.rules_try('the OCR API reads no rule table', $q$select count(*) from ocr.learning_rules$q$, '42501');
select pg_temp.rules_try('the OCR API sets no switch',
  $q$select ocr.set_learning_switch('platform', null, false, 'x')$q$, '42501');
reset role;

-- The kill switches (Identity API, platform sessions).
set local role hid_identity_api_runtime;
select pg_temp.as_platform(8);
select pg_temp.rules_try('the super admin turns clinic A''s rules off',
  $q$select ocr.set_learning_switch('facility', 'd1190000-0000-4000-8000-00000000000a', false, 'Fictional pause at A')$q$,
  'ok');
reset role;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_check('A off: nothing at A, the platform''s rules included',
  not exists (select 1 from ocr.reading_suggestions(pg_temp.keys(1, 6))));
select pg_temp.as_staff(5, 'b');
select pg_temp.rules_check('A off: B still sees the platform''s rules',
  (select count(*) = 2 and bool_and(scope = 'platform') from ocr.reading_suggestions(pg_temp.keys(1, 6))));
reset role;
set local role hid_identity_api_runtime;
select pg_temp.as_platform(8);
select pg_temp.rules_try('the super admin turns the platform''s rules off',
  $q$select ocr.set_learning_switch('platform', null, false, 'Fictional platform pause')$q$, 'ok');
reset role;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_check('A and platform off: nothing at A',
  not exists (select 1 from ocr.reading_suggestions(pg_temp.keys(1, 6))));
select pg_temp.as_staff(5, 'b');
select pg_temp.rules_check('platform off: nothing at B', not exists (select 1 from ocr.reading_suggestions(pg_temp.keys(1, 6))));
reset role;
set local role hid_identity_api_runtime;
select pg_temp.as_platform(8);
select pg_temp.rules_try('both on again (1)',
  $q$select ocr.set_learning_switch('platform', null, true, 'Fictional resume')$q$, 'ok');
select pg_temp.rules_try('both on again (2)',
  $q$select ocr.set_learning_switch('facility', 'd1190000-0000-4000-8000-00000000000a', true, 'Fictional resume')$q$,
  'ok');
select pg_temp.rules_try('scope facility without a facility',
  $q$select ocr.set_learning_switch('facility', null, false, 'x')$q$, '22023');
select pg_temp.rules_try('scope platform with a facility',
  $q$select ocr.set_learning_switch('platform', 'd1190000-0000-4000-8000-00000000000a', false, 'x')$q$, '22023');
select pg_temp.rules_try('an empty reason', $q$select ocr.set_learning_switch('platform', null, false, ' ')$q$, '22023');
select pg_temp.rules_try('an unknown facility',
  $q$select ocr.set_learning_switch('facility', gen_random_uuid(), false, 'x')$q$, 'P0002');
select pg_temp.as_platform(8, 'direct-care');
select pg_temp.rules_try('another purpose', $q$select ocr.set_learning_switch('platform', null, false, 'x')$q$, '42501');
select pg_temp.as_platform(9);
select pg_temp.rules_try('a platform admin may not set it',
  $q$select ocr.set_learning_switch('platform', null, false, 'x')$q$, '42501');
select pg_temp.rules_check('the platform admin reads the overview (platform and A)',
  (select count(*) filter (where scope = 'platform' and enabled and active_rules = 2) = 1
          and count(*) filter (where scope = 'facility' and facility_id = 'd1190000-0000-4000-8000-00000000000a'
                                 and enabled and active_rules = 1) = 1
     from ocr.learning_overview()));
select pg_temp.as_platform(10);
select pg_temp.rules_check('a support admin reads the overview', (select count(*) >= 2 from ocr.learning_overview()));
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_try('a facility session reads no overview', $q$select * from ocr.learning_overview()$q$, '42501');
select pg_temp.rules_try('a facility session sets no switch',
  $q$select ocr.set_learning_switch('platform', null, false, 'x')$q$, '42501');
reset role;
select pg_temp.rules_check('four switch audit rows, platform-scoped, no text but the reason',
  (select count(*) = 4 and bool_and(actor_type = 'platform' and facility_id is null and actor_membership_id is null
            and details ?& array['scope', 'enabled', 'previousEnabled'])
     from audit.events where action = 'admin.ocr.learning-switch.set' and correlation_id = 'rules-suite-platform'));

-- C. Showings and retirement of the K1 facility rule (R1): 9 earlier
-- showings, 2 of them not taken.
set local session_replication_role = replica;
insert into ocr.learning_rule_showings (rule_id, validation_key, facility_id, outcome, showing_no)
select pg_temp.rule_of('facility', 1, 'a'), public.digest(gen_random_uuid()::text, 'sha256'),
       'd1190000-0000-4000-8000-00000000000a',
       case when n in (2, 5) then 'rejected' else 'accepted' end, n
  from generate_series(1, 9) n;
set local session_replication_role = origin;
create temporary table rules_r1 on commit drop as select pg_temp.rule_of('facility', 1, 'a') as id;
grant select on rules_r1 to public;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_check('taken: recorded, not retired',
  ocr.learning_after_validation('d1195000-0000-4000-8000-000000000002',
    jsonb_build_array(pg_temp.shown((select id from rules_r1), 'accepted', 1)))
  = '{"showings":1,"retired":0,"activated":0}'::jsonb);
select pg_temp.rules_check('a platform rule shown at A is recorded too',
  ocr.learning_after_validation('d1195000-0000-4000-8000-000000000002',
    jsonb_build_array(pg_temp.shown(pg_temp.rule_of('platform', 6), 'accepted', 6)))
  ->> 'showings' = '1');
select pg_temp.rules_check('not taken a third time in the last 10: retired',
  ocr.learning_after_validation('d1195000-0000-4000-8000-000000000003',
    jsonb_build_array(pg_temp.shown((select id from rules_r1), 'rejected', 1)))
  = '{"showings":1,"retired":1,"activated":0}'::jsonb);
select pg_temp.rules_check('a replay records nothing',
  ocr.learning_after_validation('d1195000-0000-4000-8000-000000000003',
    jsonb_build_array(pg_temp.shown((select id from rules_r1), 'rejected', 1)))
  ->> 'showings' = '0');
select pg_temp.rules_check('at A K1 is now the platform rule',
  (select scope = 'platform' from ocr.reading_suggestions(pg_temp.keys(1))));
-- Re-arm only from evidence of a day after the retirement: not the same day's.
select pg_temp.rules_check('V4 records K1 again',
  ocr.record_correction_observations('d1195000-0000-4000-8000-000000000004', pg_temp.observations('Amoxicillin', 1)) = 1);
select pg_temp.rules_check('old evidence does not re-arm it',
  ocr.learning_after_validation('d1195000-0000-4000-8000-000000000004', '[]') ->> 'activated' = '0');
reset role;
set local session_replication_role = replica;
-- (A day later: the retirement and every correction so far are yesterday's.)
update ocr.learning_rules set retired_on = (clock_timestamp() at time zone 'UTC')::date - 1 where id = (select id from rules_r1);
update ocr.correction_observations set observed_on = (clock_timestamp() at time zone 'UTC')::date - 1
 where read_digest = pg_temp.k(1) and observed_on = (clock_timestamp() at time zone 'UTC')::date;
insert into ocr.correction_observations (facility_id, field_class, read_digest, suggest_value, staff_key,
  validation_key)
select 'd1190000-0000-4000-8000-00000000000a', 'name', pg_temp.k(1), 'Amoxicillin',
       pg_temp.staff_key('d1191000-0000-4000-8000-00000000000' || staff), public.digest(gen_random_uuid()::text, 'sha256')
  from unnest(array[2, 3, 4, 2]) staff;
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_check('V5 records K1',
  ocr.record_correction_observations('d1195000-0000-4000-8000-000000000005', pg_temp.observations('Amoxicillin', 1)) = 1);
select pg_temp.rules_check('5 new corrections from 4 staff after the retirement re-arm it',
  ocr.learning_after_validation('d1195000-0000-4000-8000-000000000005', '[]') ->> 'activated' = '1');
-- Refused showings: nothing written.
select pg_temp.rules_try('an unknown rule',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-000000000006', %L)$q$,
    jsonb_build_array(pg_temp.shown(gen_random_uuid(), 'accepted', 1))::text), '22023');
select pg_temp.rules_try('a saved value that is of no list',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-000000000006', %L)$q$,
    jsonb_build_array(pg_temp.shown((select id from rules_r1), 'maybe', 1))::text), '22023');
select pg_temp.rules_try('a rule shown on an item whose key is not the rule''s (another read digest)',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-000000000006', %L)$q$,
    jsonb_build_array(pg_temp.shown((select id from rules_r1), 'rejected', 2))::text), '22023');
select pg_temp.rules_try('a rule shown on another field than its own',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-000000000006', %L)$q$,
    jsonb_build_array(pg_temp.shown((select id from rules_r1), 'rejected', 1, 'strength'))::text), '22023');
select pg_temp.rules_try('D6: an outcome of the caller''s own (the shape before the review of 2026-12-28)',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-000000000006', %L)$q$,
    jsonb_build_array((pg_temp.shown((select id from rules_r1), 'accepted', 1) - 'savedValue' - 'countsIfTaken')
      || '{"outcome":"accepted"}')::text), '22023');
select pg_temp.rules_try('D6: a saved value that is a number',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-000000000006', %L)$q$,
    jsonb_build_array(pg_temp.shown((select id from rules_r1), 'accepted', 1) || '{"savedValue":5}')::text), '22023');
select pg_temp.rules_try('D6: countsIfTaken a text',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-000000000006', %L)$q$,
    jsonb_build_array(pg_temp.shown((select id from rules_r1), 'accepted', 1) || '{"countsIfTaken":"true"}')::text), '22023');
select pg_temp.rules_try('a showing without its key (the old shape)',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-000000000006', '[{"ruleId":"%s","outcome":"rejected"}]')$q$,
    (select id from rules_r1)), '22023');
select pg_temp.rules_try('an extra member',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-000000000006', %L)$q$,
    jsonb_build_array(pg_temp.shown((select id from rules_r1), 'accepted', 1) || '{"value":"x"}')::text), '22023');
select pg_temp.rules_try('201 showings',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-000000000006', %L)$q$,
    (select jsonb_agg(pg_temp.shown((select id from rules_r1), 'accepted', 1))
       from generate_series(1, 201))::text), '22023');
select pg_temp.rules_try('another facility''s validation',
  $q$select ocr.learning_after_validation('d1195000-0000-4000-8000-000000000009', '[]')$q$, 'P0002');
reset role;
set local session_replication_role = replica;
insert into ocr.learning_rules (scope, facility_id, field_class, read_digest, suggest_value,
  supporting_corrections, supporting_staff, supporting_facilities)
values ('facility', 'd1190000-0000-4000-8000-00000000000b', 'name', pg_temp.k(7), 'Ibuprofen', 5, 3, 1);
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_try('clinic B''s rule shown at A',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-000000000006', %L)$q$,
    jsonb_build_array(pg_temp.shown(pg_temp.rule_of('facility', 7, 'b'), 'accepted', 7))::text), '22023');
reset role;
select pg_temp.rules_check('V6 wrote no showing',
  not exists (select 1 from ocr.learning_rule_showings
               where validation_key = pg_temp.vkey('d1195000-0000-4000-8000-000000000006')));

-- C2. The seal (review of 2026-12-27, must-fix 1). QA clinic C and demo clinic D are sealed: they hold made-up
-- records. K8: 4 made-up corrections there from 4 staff, none anywhere else. K9: 4 real ones at A and B, and a
-- made-up conflict at C. The doctor at A then corrects both.
set local session_replication_role = replica;
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('d1190000-0000-4000-8000-00000000000c', 'd1190000-0000-4000-8000-000000000001', 'Rules Sealed QA Clinic C',
   'RULES-C', 'Africa/Lagos', true, 'verified'),
  ('d1190000-0000-4000-8000-00000000000d', 'd1190000-0000-4000-8000-000000000001', 'Rules Sealed Demo Clinic D',
   'RULES-D', 'Africa/Lagos', true, 'verified');
insert into identity.sealed_qa_members (member_kind, member_id) values ('facility', 'd1190000-0000-4000-8000-00000000000c');
insert into identity.sealed_demo_members (member_kind, member_id) values ('facility', 'd1190000-0000-4000-8000-00000000000d');
-- The doctor of clinic B works at C too.
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, active) values
  ('d1193000-0000-4000-8000-000000000055', 'd1192000-0000-4000-8000-000000000005', 'd1191000-0000-4000-8000-000000000005',
   'd1190000-0000-4000-8000-000000000001', 'd1190000-0000-4000-8000-00000000000c', 'doctor', 'doctor', true);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason) values
  ('d1194000-0000-4000-8000-000000000055', 'd1191000-0000-4000-8000-000000000005', 'doctor', 'facility',
   'd1193000-0000-4000-8000-000000000055', 'd1190000-0000-4000-8000-00000000000c', 'Synthetic rules test');
insert into ocr.validations (id, job_id, facility_id, extraction_id, validation_version, validated_payload,
  corrections, reason, validated_by, validated_by_membership_id, disposition, target_domain, candidate_type,
  accepted_fields, rejected_fields, provenance, idempotency_key, request_sha256)
select ('d1195000-0000-4000-8000-0000000000' || v.id)::uuid, gen_random_uuid(),
       ('d1190000-0000-4000-8000-00000000000' || v.facility)::uuid, gen_random_uuid(), 1, '{}'::jsonb,
       '[{"itemId":"it-1","field":"medicationText","newValue":"Amoxicillin","fields":["name"],"changeReason":"misread"},
         {"itemId":"it-2","field":"strengthText","newValue":"500mg","fields":["strength"],"changeReason":"misread"}]'::jsonb,
       'Reviewer checked the fictional page', ('d1191000-0000-4000-8000-0000000000' || v.staff)::uuid,
       ('d1193000-0000-4000-8000-0000000000' || v.membership)::uuid, 'validated', 'PHARMACY',
       'historical_medication_evidence',
       '{"medications":[{"itemId":"it-1","medicationText":"Amoxicillin"},{"itemId":"it-2","medicationText":"Ciprofloxacin","strengthText":"500mg"}]}'::jsonb, '[]'::jsonb, '{"source":"human_review"}'::jsonb,
       'rules-validation-' || v.id || 'xxxxxx', repeat('b', 64)
  from (values ('c1', 'c', '05', '55'), ('c2', 'c', '05', '55'), ('a1', 'a', '01', '01'),
               ('a2', 'a', '01', '01')) v(id, facility, staff, membership);
select pg_temp.checked_reviews();
delete from ocr.learning_checked_reviews where validation_id = 'd1195000-0000-4000-8000-0000000000a2';
insert into ocr.correction_observations (facility_id, field_class, read_digest, suggest_value, staff_key, validation_key)
select ('d1190000-0000-4000-8000-00000000000' || e.facility)::uuid, 'name', pg_temp.k(e.k), e.value,
       pg_temp.staff_key('d1191000-0000-4000-8000-00000000000' || e.staff), public.digest(gen_random_uuid()::text, 'sha256')
  from (values (8, 'c', 5, 'Ibuprofen'), (8, 'c', 6, 'Ibuprofen'), (8, 'd', 2, 'Ibuprofen'), (8, 'd', 3, 'Ibuprofen'),
               (9, 'a', 2, 'Metformin'), (9, 'a', 3, 'Metformin'), (9, 'b', 5, 'Metformin'), (9, 'b', 6, 'Metformin'),
               (9, 'c', 5, null)) e(k, facility, staff, value);
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_check('V7 records K8 and K9',
  ocr.record_correction_observations('d1195000-0000-4000-8000-000000000007',
    pg_temp.observations('Ibuprofen', 8) || pg_temp.observations('Metformin', 9)) = 2);
select pg_temp.rules_check('one rule switches on, not two',
  ocr.learning_after_validation('d1195000-0000-4000-8000-000000000007', '[]') ->> 'activated' = '1');
select pg_temp.as_staff(5, 'b');
select pg_temp.rules_check('made-up corrections at sealed facilities make no platform rule (K8), nor block one (K9)',
  (select count(*) = 1 and bool_and(read_digest = repeat('9', 64) and scope = 'platform' and suggest_value = 'Metformin')
     from ocr.reading_suggestions(pg_temp.keys(8, 9))));
select set_config('app.facility_id', 'd1190000-0000-4000-8000-00000000000c', true),
  set_config('app.membership_id', 'd1193000-0000-4000-8000-000000000055', true);
select pg_temp.rules_check('a sealed facility is shown no platform rule',
  not exists (select 1 from ocr.reading_suggestions(pg_temp.keys(1, 6, 9))));
select pg_temp.rules_try('nor may it say one was shown',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-0000000000c1', %L)$q$,
    jsonb_build_array(pg_temp.shown(pg_temp.rule_of('platform', 9), 'rejected', 9))::text), '22023');
reset role;
select pg_temp.rules_check('K9''s evidence is the 5 real corrections of 5 staff at 2 facilities',
  (select supporting_corrections = 5 and supporting_staff = 5 and supporting_facilities = 2
     from ocr.learning_rules where id = pg_temp.rule_of('platform', 9)));
-- A sealed facility's own rule: 2 more made-up corrections at C and the doctor's there.
set local session_replication_role = replica;
insert into ocr.correction_observations (facility_id, field_class, read_digest, suggest_value, staff_key, validation_key)
select 'd1190000-0000-4000-8000-00000000000c', 'name', pg_temp.k(8), 'Ibuprofen',
       pg_temp.staff_key('d1191000-0000-4000-8000-00000000000' || staff), public.digest(gen_random_uuid()::text, 'sha256')
  from unnest(array[2, 3]) staff;
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.rules_check('the doctor at C records K8',
  ocr.record_correction_observations('d1195000-0000-4000-8000-0000000000c1', pg_temp.observations('Ibuprofen', 8)) = 1);
select pg_temp.rules_check('C''s own rule switches on, and no platform rule',
  ocr.learning_after_validation('d1195000-0000-4000-8000-0000000000c1', '[]') ->> 'activated' = '1');
select pg_temp.rules_check('C sees its own rule',
  (select count(*) = 1 and bool_and(scope = 'facility' and suggest_value = 'Ibuprofen')
     from ocr.reading_suggestions(pg_temp.keys(8, 9))));
select pg_temp.rules_check('and may say it was shown',
  ocr.learning_after_validation('d1195000-0000-4000-8000-0000000000c2',
    jsonb_build_array(pg_temp.shown(pg_temp.rule_of('facility', 8, 'c'), 'accepted', 8))) ->> 'showings' = '1');
reset role;
-- Showings a facility recorded before it was sealed do not retire a platform rule.
set local session_replication_role = replica;
insert into ocr.learning_rule_showings (rule_id, validation_key, facility_id, outcome, showing_no)
select pg_temp.rule_of('platform', 9), public.digest(gen_random_uuid()::text, 'sha256'),
       'd1190000-0000-4000-8000-00000000000c', 'rejected', n from generate_series(1, 5) n;
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_check('a sealed facility''s old refusals do not retire a platform rule',
  ocr.learning_after_validation('d1195000-0000-4000-8000-000000000007',
    jsonb_build_array(pg_temp.shown(pg_temp.rule_of('platform', 9), 'rejected', 9)))
  = '{"showings":1,"retired":0,"activated":0}'::jsonb);
reset role;
select pg_temp.rules_check('a rule''s showings are numbered on',
  (select showing_no = 6 from ocr.learning_rule_showings where rule_id = pg_temp.rule_of('platform', 9)
      and validation_key = pg_temp.vkey('d1195000-0000-4000-8000-000000000007')));

-- C3. A strength belongs to its medicine (should-fix 7). Medicine M1 (digest 1..1) read "50mg" (digest 5..5) was
-- corrected to 500mg four times; the doctor at A does so again. Medicine M2 (digest 2..2) is another. The rule is
-- counted, and never shown (review of 2026-12-28, D3): the same "50mg" may be right on the next paper.
create function pg_temp.strength_keys(variadic medicines integer[]) returns jsonb language sql as $$
  select jsonb_agg(jsonb_build_object('field', 'strength', 'readDigest', repeat('5', 64),
           'contextDigest', repeat(m::text, 64))) from unnest(medicines) m
$$;
create function pg_temp.unit_rule() returns setof uuid language sql security definer as $$
  select id from ocr.learning_rules where field_class = 'unit'
$$;
grant execute on function pg_temp.strength_keys(integer[]), pg_temp.unit_rule() to public;
set local session_replication_role = replica;
insert into ocr.correction_observations (facility_id, field_class, read_digest, suggest_value, staff_key, validation_key)
select 'd1190000-0000-4000-8000-00000000000a', 'strength',
       public.hmac(decode(repeat('5', 64) || repeat('1', 64), 'hex'), (select key from ocr.learning_key where id = 1), 'sha256'),
       '500mg', pg_temp.staff_key('d1191000-0000-4000-8000-00000000000' || staff),
       public.digest(gen_random_uuid()::text, 'sha256')
  from unnest(array[2, 2, 3, 4]) staff;
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_check('the doctor corrects medicine 1''s strength',
  ocr.record_correction_observations('d1195000-0000-4000-8000-0000000000a1', jsonb_build_array(
    jsonb_build_object('field', 'strength', 'itemId', 'it-2', 'readDigest', repeat('5', 64),
      'contextDigest', repeat('1', 64), 'suggestValue', '500mg'))) = 1);
select pg_temp.rules_check('its rule switches on',
  ocr.learning_after_validation('d1195000-0000-4000-8000-0000000000a1', '[]') ->> 'activated' = '1');
select pg_temp.rules_check('D3: "50mg" is questioned on no medicine, whatever rule there is',
  not exists (select 1 from ocr.reading_suggestions(pg_temp.strength_keys(1, 2))));
select pg_temp.rules_try('a strength key without its medicine',
  $q$select * from ocr.reading_suggestions(jsonb_build_array(jsonb_build_object('field', 'strength', 'readDigest',
    repeat('5', 64), 'contextDigest', null)))$q$, '22023');
select pg_temp.rules_try('a name key with a medicine',
  $q$select * from ocr.reading_suggestions(jsonb_build_array(jsonb_build_object('field', 'name', 'readDigest',
    repeat('5', 64), 'contextDigest', repeat('1', 64))))$q$, '22023');
select pg_temp.rules_try('D3: nor can it be said to have been shown',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-0000000000a1', %L)$q$,
    jsonb_build_array(jsonb_build_object('ruleId', gen_random_uuid(), 'savedValue', '500mg', 'countsIfTaken', true,
      'field', 'strength', 'readDigest', repeat('5', 64), 'contextDigest', repeat('1', 64)))::text), '22023');
reset role;
select pg_temp.rules_check('the strength rule belongs to medicine 1 alone, and is counted',
  (select count(*) = 1 and bool_and(suggest_value = '500mg' and status = 'active' and supporting_corrections = 5
            and read_digest = public.hmac(decode(repeat('5', 64) || repeat('1', 64), 'hex'),
              (select key from ocr.learning_key where id = 1), 'sha256'))
     from ocr.learning_rules where field_class = 'strength'));
set local session_replication_role = replica;
insert into ocr.learning_rules (scope, facility_id, field_class, read_digest, suggest_value,
  supporting_corrections, supporting_staff, supporting_facilities)
select 'platform', null, other.field, public.hmac(decode(repeat('5', 64) || repeat('1', 64), 'hex'), key, 'sha256'), other.value, 5, 3, 2
  from ocr.learning_key cross join (values ('frequency', 'bd'), ('unit', 'mmol/l')) other(field, value) where id = 1;
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.rules_check('D3: nor is a frequency or a unit questioned',
  not exists (select 1 from ocr.reading_suggestions(jsonb_build_array(jsonb_build_object('field', 'frequency',
    'readDigest', repeat('5', 64), 'contextDigest', repeat('1', 64)), jsonb_build_object('field', 'unit',
    'readDigest', repeat('5', 64), 'contextDigest', repeat('1', 64))))));
select pg_temp.rules_try('nor can a unit be said to have been shown',
  format($q$select ocr.learning_after_validation('d1195000-0000-4000-8000-0000000000a1', %L)$q$,
    (select jsonb_agg(jsonb_build_object('ruleId', found.rule_id, 'savedValue', 'mmol/l', 'countsIfTaken', true,
      'field', 'unit', 'readDigest', repeat('5', 64), 'contextDigest', repeat('1', 64)))
       from pg_temp.unit_rule() found(rule_id))::text), '22023');
-- No amount and no how often through a name, whoever writes it.
select pg_temp.rules_try('S2: a name with an amount is no correction to learn: ' || value,
  format($q$select ocr.record_correction_observations('d1195000-0000-4000-8000-0000000000a1', %L)$q$, jsonb_build_array(
    jsonb_build_object('field', 'name', 'itemId', 'it-1', 'readDigest', repeat('9', 64), 'contextDigest', null,
      'suggestValue', value))::text), '23514')
  from unnest(array['Amlodipine 10mg twice daily', '500mg', 'Amlodipine BD', 'Amlodipine twice daily', 'Dextran 70']) value;
reset role;
select pg_temp.rules_try('S2: nor a rule to show: ' || field || ' ' || value,
  format($q$insert into ocr.learning_rules (scope, field_class, read_digest, suggest_value, supporting_corrections,
    supporting_staff, supporting_facilities) values ('platform', %L, pg_temp.k(99), %L, 5, 3, 2)$q$, field, value), expected)
  from (values ('name', 'Amlodipine 10mg', '23514'), ('test', 'Urea 4.5', '23514'), ('diagnosis', 'Malaria tds', '23514'),
               ('test', 'Hba1c', 'ok'), ('strength', '500mg', 'ok')) tried(field, value, expected);
delete from ocr.learning_rules where read_digest = pg_temp.k(99);

-- C4. A review nobody checked (a2, no mark), and rules judged again (0174 does it after it deletes a sensitive
-- document's rows). K10 stands on 6 corrections of 3 staff at A.
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_try('S1: a review without a mark reaches no rule',
  $q$select ocr.learning_after_validation('d1195000-0000-4000-8000-0000000000a2', '[]')$q$, '55000');
select pg_temp.rules_try('S1: nor records an observation',
  $q$select ocr.record_correction_observations('d1195000-0000-4000-8000-0000000000a2', '[]')$q$, '55000');
reset role;
create function pg_temp.rejudged_rule(evidence jsonb, evidence_removed boolean, rejected integer default 0) returns text
language plpgsql as $$
declare
  rule uuid;
  retired boolean;
begin
  delete from ocr.correction_observations where read_digest = pg_temp.k(10);
  delete from ocr.learning_rule_showings showing using ocr.learning_rules earlier
   where earlier.id = showing.rule_id and earlier.read_digest = pg_temp.k(10);
  delete from ocr.learning_rules where read_digest = pg_temp.k(10);
  insert into ocr.learning_rules (scope, facility_id, field_class, read_digest, suggest_value,
    supporting_corrections, supporting_staff, supporting_facilities)
  values ('facility', 'd1190000-0000-4000-8000-00000000000a', 'name', pg_temp.k(10), 'Metformin', 9, 9, 1) returning id into rule;
  insert into ocr.correction_observations (facility_id, field_class, read_digest, suggest_value, staff_key, validation_key,
    observed_on)
  select ('d1190000-0000-4000-8000-00000000000' || (entry ->> 0))::uuid, 'name', pg_temp.k(10), entry ->> 2,
         pg_temp.staff_key('d1191000-0000-4000-8000-00000000000' || (entry ->> 1)), public.digest(gen_random_uuid()::text, 'sha256'),
         (clock_timestamp() at time zone 'UTC')::date - coalesce((entry ->> 3)::integer, 0)
    from jsonb_array_elements(evidence) entry;
  insert into ocr.learning_rule_showings (rule_id, validation_key, facility_id, outcome, showing_no)
  select rule, public.digest(gen_random_uuid()::text, 'sha256'), 'd1190000-0000-4000-8000-00000000000a', 'rejected', n
    from generate_series(1, rejected) n;
  retired := ocr.learning_rejudge(rule, evidence_removed);
  return (select format('%s %s %s/%s', retired, status, supporting_corrections, supporting_staff)
            from ocr.learning_rules where id = rule);
end $$;
set local session_replication_role = replica;
do $$
declare
  five constant jsonb := '[["a",1,"Metformin"],["a",2,"Metformin"],["a",3,"Metformin"],["a",2,"Metformin"],["a",1,"Metformin"]]';
begin
  perform pg_temp.rules_check('judged again: 5 corrections of 3 staff keep it, with the counts as they are now',
    pg_temp.rejudged_rule(five, true) = 'f active 5/3');
  perform pg_temp.rules_check('4 corrections do not', pg_temp.rejudged_rule(five - 4, true) like 't retired %');
  perform pg_temp.rules_check('nor 5 of two staff', pg_temp.rejudged_rule(jsonb_set(five, '{2,1}', '2'), true) like 't retired %');
  perform pg_temp.rules_check('nor with one that disagrees',
    pg_temp.rejudged_rule(five || '[["a",3,"Methyldopa"]]'::jsonb, true) like 't retired %');
  perform pg_temp.rules_check('nor with one that gives no value',
    pg_temp.rejudged_rule(five || '[["a",3,null]]'::jsonb, true) like 't retired %');
  perform pg_temp.rules_check('nor with another facility''s to make 5',
    pg_temp.rejudged_rule(jsonb_set(five, '{4,0}', '"b"'), true) like 't retired %');
  perform pg_temp.rules_check('nor with one older than 180 days to make 5',
    pg_temp.rejudged_rule(jsonb_set(five, '{4}', '["a",1,"Metformin",181]'), true) like 't retired %');
  perform pg_temp.rules_check('with no correction taken away, only its showings are asked: 2 not taken keep it',
    pg_temp.rejudged_rule('[]', false, 2) = 'f active 9/9');
  perform pg_temp.rules_check('and 3 of the last 10 not taken retire it',
    pg_temp.rejudged_rule(five, false, 3) like 't retired %' and pg_temp.rejudged_rule(five, true, 3) like 't retired %');
  perform pg_temp.rules_check('a retired rule is left as it is',
    not ocr.learning_rejudge((select id from ocr.learning_rules where read_digest = pg_temp.k(10)), true));
end $$;
delete from ocr.learning_rule_showings showing using ocr.learning_rules earlier
 where earlier.id = showing.rule_id and earlier.read_digest = pg_temp.k(10);
delete from ocr.learning_rules where read_digest = pg_temp.k(10);

-- C5. Evidence against a rule, and what a refusal means (review of 2026-12-28: D2, D5 and D6). Each key here is one hex
-- letter. Clinic A's rule for key a switched on from 5 corrections of 5 days ago and retired 3 days ago.
create function pg_temp.kl(letter text) returns bytea language sql as $$
  select public.hmac(decode(repeat(letter, 64), 'hex'), (select key from ocr.learning_key where id = 1), 'sha256')
$$;
create function pg_temp.key_of(letter text) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('field', 'name', 'readDigest', repeat(letter, 64), 'contextDigest', null))
$$;
-- A review's correction of one key, saved as a value (NULL: one of no list), and what the rules make of it.
create function pg_temp.corrects(validation text, letter text, saved text, showings jsonb default '[]') returns jsonb
language plpgsql as $$
begin
  perform ocr.record_correction_observations(validation::uuid, jsonb_build_array(jsonb_build_object('field', 'name',
    'itemId', 'it-1', 'readDigest', repeat(letter, 64), 'contextDigest', null, 'suggestValue', saved)));
  return ocr.learning_after_validation(validation::uuid, showings);
end $$;
grant execute on all functions in schema pg_temp to public;
set local session_replication_role = replica;
insert into ocr.correction_observations (facility_id, field_class, read_digest, suggest_value, staff_key, validation_key,
  observed_on)
select ('d1190000-0000-4000-8000-00000000000' || e.facility)::uuid, 'name', pg_temp.kl(e.letter), e.value,
       pg_temp.staff_key('d1191000-0000-4000-8000-00000000000' || e.staff), public.digest(gen_random_uuid()::text, 'sha256'),
       (clock_timestamp() at time zone 'UTC')::date - e.age
  from (values
    -- a: A's rule retired since; nothing against it was saved. b: after A's rule retired, 4 more there.
    ('a', 'a', 2, 'Amlodipine', 5), ('a', 'a', 3, 'Amlodipine', 5), ('a', 'a', 4, 'Amlodipine', 5),
    ('a', 'a', 2, 'Amlodipine', 4), ('a', 'a', 3, 'Amlodipine', 4),
    ('b', 'a', 2, 'Amlodipine', 5), ('b', 'a', 3, 'Amlodipine', 2), ('b', 'a', 4, 'Amlodipine', 2),
    ('b', 'a', 2, 'Amlodipine', 1), ('b', 'a', 3, 'Amlodipine', 1),
    -- c: as b, but one of the old ones at A saved another value.
    ('c', 'a', 2, 'Nifedipine', 5), ('c', 'a', 3, 'Amlodipine', 2), ('c', 'a', 4, 'Amlodipine', 2),
    ('c', 'a', 2, 'Amlodipine', 1), ('c', 'a', 3, 'Amlodipine', 1),
    -- d: what A's active rule and the platform's stand on; one of the sealed clinic C speaks against it.
    ('d', 'a', 2, 'Amlodipine', 5), ('d', 'a', 3, 'Amlodipine', 5), ('d', 'a', 4, 'Amlodipine', 5),
    ('d', 'b', 5, 'Amlodipine', 5), ('d', 'b', 6, 'Amlodipine', 5), ('d', 'c', 5, 'Nifedipine', 1)) e(letter, facility, staff, value, age);
insert into ocr.learning_rules (scope, facility_id, field_class, read_digest, suggest_value, status, activated_on, retired_on,
  supporting_corrections, supporting_staff, supporting_facilities)
select r.scope, ('d1190000-0000-4000-8000-00000000000' || r.facility)::uuid, 'name', pg_temp.kl(r.letter), 'Amlodipine',
       case when r.retired is null then 'active' else 'retired' end, (clock_timestamp() at time zone 'UTC')::date - 5,
       (clock_timestamp() at time zone 'UTC')::date - r.retired, 5, 3, case r.scope when 'platform' then 2 else 1 end
  from (values ('facility', 'a', 'a', 3), ('facility', 'a', 'b', 3), ('facility', 'a', 'c', 3),
               ('facility', 'a', 'd', null), ('platform', null, 'd', null),
               ('facility', 'a', 'e', 3), ('platform', null, 'e', null)) r(scope, facility, letter, retired);
set local session_replication_role = origin;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(5, 'b');
select pg_temp.rules_check('D2: what clinic A''s staff refused does not switch on a platform rule with one correction at B',
  pg_temp.corrects('d1195000-0000-4000-8000-000000000009', 'a', 'Amlodipine') = '{"showings":0,"retired":0,"activated":0}'::jsonb);
select pg_temp.rules_check('D2: what they saved after it retired counts',
  pg_temp.corrects('d1195000-0000-4000-8000-000000000009', 'b', 'Amlodipine') ->> 'activated' = '1');
select pg_temp.rules_check('D2: but another value they saved before still stands against it',
  pg_temp.corrects('d1195000-0000-4000-8000-000000000009', 'c', 'Amlodipine') ->> 'activated' = '0');
select pg_temp.rules_check('D2: a platform rule is shown at B',
  (select count(*) = 1 and bool_and(scope = 'platform') from ocr.reading_suggestions(pg_temp.key_of('e'))));
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_check('D2: and not at A, whose own rule with the same value retired',
  not exists (select 1 from ocr.reading_suggestions(pg_temp.key_of('e'))));
reset role;
select pg_temp.rules_check('D2: the platform rule''s counts leave out what came before the refusal',
  (select supporting_corrections = 5 and supporting_staff = 4 and supporting_facilities = 2
     from ocr.learning_rules where scope = 'platform' and read_digest = pg_temp.kl('b')));
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_check('D5: one more correction that agrees retires nothing, nor does a sealed clinic''s that does not',
  pg_temp.corrects('d1195000-0000-4000-8000-0000000000a1', 'd', 'Amlodipine') = '{"showings":0,"retired":0,"activated":0}'::jsonb
  and (select count(*) = 1 and bool_and(scope = 'facility') from ocr.reading_suggestions(pg_temp.key_of('d'))));
select pg_temp.rules_check('D5: one that saves another value retires A''s rule and the platform''s',
  pg_temp.corrects('d1195000-0000-4000-8000-000000000008', 'd', 'Nifedipine') = '{"showings":0,"retired":2,"activated":0}'::jsonb);
select pg_temp.rules_check('D5: and key d is shown at A no more',
  not exists (select 1 from ocr.reading_suggestions(pg_temp.key_of('d'))));
select pg_temp.as_staff(5, 'b');
select pg_temp.rules_check('D5: so does one that saves a value of no list',
  pg_temp.corrects('d1195000-0000-4000-8000-000000000009', 'e', null) ->> 'retired' = '1');
select pg_temp.rules_check('D5: and key e is shown at B no more',
  not exists (select 1 from ocr.reading_suggestions(pg_temp.key_of('e'))));
reset role;
-- S3: a rule never feeds itself, whatever the request says was shown: ocr-api sends the correction either way, and one
-- that saved the shown rule's own value is a showing alone.
set local session_replication_role = replica;
insert into ocr.learning_rules (scope, facility_id, field_class, read_digest, suggest_value, activated_on, supporting_corrections,
  supporting_staff, supporting_facilities)
values ('facility', 'd1190000-0000-4000-8000-00000000000a', 'name', pg_temp.kl('f'), 'Amlodipine',
  (clock_timestamp() at time zone 'UTC')::date - 5, 5, 3, 1);
set local session_replication_role = origin;
create function pg_temp.shown_f(saved text) returns jsonb language sql security definer as $$
  select jsonb_build_array(jsonb_build_object('ruleId', id, 'savedValue', saved, 'countsIfTaken', true, 'field', 'name',
    'readDigest', repeat('f', 64), 'contextDigest', null)) from ocr.learning_rules where read_digest = pg_temp.kl('f')
$$;
grant execute on function pg_temp.shown_f(text) to public;
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_check('S3: the suggestion was taken: one showing',
  pg_temp.corrects('d1195000-0000-4000-8000-000000000007', 'f', 'Amlodipine', pg_temp.shown_f('Amlodipine'))
    = '{"showings":1,"retired":0,"activated":0}'::jsonb);
reset role;
select pg_temp.rules_check('S3: and no new evidence',
  not exists (select 1 from ocr.correction_observations where read_digest = pg_temp.kl('f'))
  and (select count(*) = 1 and bool_and(showing.outcome = 'accepted') from ocr.learning_rule_showings showing
         join ocr.learning_rules rule on rule.id = showing.rule_id where rule.read_digest = pg_temp.kl('f')));
set local role hid_ocr_api_runtime;
select pg_temp.rules_check('S3: refused for another value it is evidence against the rule',
  pg_temp.corrects('d1195000-0000-4000-8000-000000000006', 'f', 'Nifedipine', pg_temp.shown_f('Nifedipine'))
    = '{"showings":1,"retired":1,"activated":0}'::jsonb);
reset role;
select pg_temp.rules_check('S3: and kept',
  (select count(*) = 1 and bool_and(suggest_value = 'Nifedipine') from ocr.correction_observations where read_digest = pg_temp.kl('f')));
-- D6: the platform rule of key b, shown at B. What was saved decides, not what the request says was shown.
create function pg_temp.showing_of(letter text, saved text, counts boolean) returns jsonb language sql security definer as $$
  select jsonb_build_object('ruleId', (select id from ocr.learning_rules where scope = 'platform' and status = 'active'
      and read_digest = pg_temp.kl(letter)), 'savedValue', saved, 'countsIfTaken', counts, 'field', 'name',
    'readDigest', repeat(letter, 64), 'contextDigest', null)
$$;
grant execute on function pg_temp.showing_of(text, text, boolean) to public;
create function pg_temp.outcome_of(showings jsonb) returns text language plpgsql as $$
begin
  delete from ocr.learning_rule_showings where validation_key = pg_temp.vkey('d1195000-0000-4000-8000-000000000009');
  execute 'set local role hid_ocr_api_runtime';
  perform pg_temp.as_staff(5, 'b');
  perform ocr.learning_after_validation('d1195000-0000-4000-8000-000000000009', showings);
  execute 'reset role';
  return (select string_agg(outcome, ',') from ocr.learning_rule_showings
           where validation_key = pg_temp.vkey('d1195000-0000-4000-8000-000000000009'));
end $$;
do $$
begin
  perform pg_temp.rules_check('D6: the rule''s own value saved: taken',
    pg_temp.outcome_of(jsonb_build_array(pg_temp.showing_of('b', 'Amlodipine', true))) = 'accepted');
  perform pg_temp.rules_check('D6: another list value, or none, saved: not taken',
    pg_temp.outcome_of(jsonb_build_array(pg_temp.showing_of('b', 'Nifedipine', true))) = 'rejected'
    and pg_temp.outcome_of(jsonb_build_array(pg_temp.showing_of('b', null, true))) = 'rejected');
  perform pg_temp.rules_check('D6: taken where the paper is out of date: no word for the rule; not taken there: one against it',
    pg_temp.outcome_of(jsonb_build_array(pg_temp.showing_of('b', 'Amlodipine', false))) is null
    and pg_temp.outcome_of(jsonb_build_array(pg_temp.showing_of('b', 'Nifedipine', false))) = 'rejected');
  perform pg_temp.rules_check('D6: of two showings of one rule, the refusal counts',
    pg_temp.outcome_of(jsonb_build_array(pg_temp.showing_of('b', 'Amlodipine', true), pg_temp.showing_of('b', null, false)))
      = 'rejected');
end $$;
delete from ocr.learning_rule_showings showing using ocr.learning_rules earlier
 where earlier.id = showing.rule_id and earlier.read_digest in (pg_temp.kl('b'), pg_temp.kl('d'), pg_temp.kl('e'));
delete from ocr.learning_rules where read_digest in (pg_temp.kl('a'), pg_temp.kl('b'), pg_temp.kl('c'), pg_temp.kl('d'), pg_temp.kl('e'));
delete from ocr.correction_observations where read_digest = pg_temp.k(10);
set local session_replication_role = origin;

-- D. The worker purges showings older than 180 days (and only those).
set local session_replication_role = replica;
insert into ocr.learning_rule_showings (rule_id, validation_key, facility_id, outcome, shown_on, showing_no)
select pg_temp.rule_of('platform', 6), public.digest(gen_random_uuid()::text, 'sha256'),
       'd1190000-0000-4000-8000-00000000000a', 'accepted', (clock_timestamp() at time zone 'UTC')::date - 181, 100 + n
  from generate_series(1, 2) n;
set local session_replication_role = origin;
create temporary table rules_showings_before on commit drop as select count(*) as n from ocr.learning_rule_showings;
grant select on rules_showings_before to public;
select set_config('app.actor_subject', 'workload:rules-worker', true), set_config('app.facility_id', '', true),
  set_config('app.membership_id', '', true);
set local role hid_ocr_worker;
select pg_temp.rules_check('the worker purges the 2 showings older than 180 days',
  ocr.purge_learning_showings(100) = 2);
select pg_temp.rules_try('a purge limit of 0', $q$select ocr.purge_learning_showings(0)$q$, '22023');
reset role;
select pg_temp.rules_check('younger showings are kept',
  (select count(*) from ocr.learning_rule_showings) = (select n - 2 from rules_showings_before));
select set_config('app.actor_subject', 'staff:rules-doctor-a', true);
set local role hid_ocr_api_runtime;
select pg_temp.rules_try('the OCR API cannot purge showings', $q$select ocr.purge_learning_showings(10)$q$, '42501');
reset role;

-- E. The platform summary: 25 outcomes at A (one bucket each, one with a
-- kind that is not a code; each also with a changed medicine, 7 of those
-- because the paper was out of date, one of them claiming more than its
-- items), 3 at B.
set local session_replication_role = replica;
insert into ocr.validations (id, job_id, facility_id, extraction_id, validation_version, validated_payload,
  corrections, reason, validated_by, validated_by_membership_id, disposition, target_domain, candidate_type,
  accepted_fields, rejected_fields, provenance, idempotency_key, request_sha256)
select gen_random_uuid(), gen_random_uuid(),
       case when n > 25 then 'd1190000-0000-4000-8000-00000000000b' else 'd1190000-0000-4000-8000-00000000000a' end::uuid,
       gen_random_uuid(), 1, '{}'::jsonb, '[]'::jsonb, 'Reviewer checked the fictional page',
       'd1191000-0000-4000-8000-000000000001', 'd1193000-0000-4000-8000-000000000001', 'validated', 'PHARMACY',
       'historical_medication_evidence', '{}'::jsonb, '[]'::jsonb,
       jsonb_build_object('source', 'human_review', 'reviewOutcome', jsonb_build_object(
         'schema', 'hid.ocr.review-outcome/v1', 'disposition', 'validated', 'estimated', n % 5 = 0,
         'promptVersion', 'hid-paper-reading-prompt-13',
         'buckets', jsonb_build_array(jsonb_build_object('kind', case when n = 1 then 'Ngozi Name' else 'medicine' end,
           'decision', 'kept_unchanged', 'items', 1),
           jsonb_build_object('kind', 'medicine', 'decision', 'kept_changed', 'items', 1, 'changeReasons',
             case when n = 2 then '{"clinical_update":50}' when n <= 8 and n > 1 then '{"clinical_update":1}'
               when n = 9 then '{"clinical_update":"1"}' when n = 10 then '7' else '{"misread":1}' end::jsonb)))),
       'rules-summary-' || n || 'xxxxxxxxx', repeat('b', 64)
  from generate_series(1, 28) n;
set local session_replication_role = origin;
-- The summary runs as an owner that is neither superuser nor BYPASSRLS, as in
-- production, where ocr.validations' staff policy admits no row to a platform
-- session and only 0173's summary-run policy lets the read through (review of
-- 2026-11-12). Where the OCR owner bypasses row-level security (CI and the
-- acceptance runner migrate as a superuser) the function is lent, until the
-- ROLLBACK, to a role made here with the privileges the owner uses in it, and
-- 0173's two policies name that role too (their expressions unchanged).
do $$
declare
  owner_role oid := (select proowner from pg_proc where oid = 'ocr.review_outcome_summary(date,date)'::regprocedure);
begin
  if (select rolsuper or rolbypassrls from pg_roles where oid = owner_role) then
    create role ocr_0173_suite_owner nologin nosuperuser nobypassrls noinherit;
    grant usage on schema ocr, audit, auth, platform, identity to ocr_0173_suite_owner;
    grant select on ocr.validations to ocr_0173_suite_owner;
    grant select, insert, delete on ocr.quality_summary_runs to ocr_0173_suite_owner;
    grant insert on audit.events to ocr_0173_suite_owner;
    grant execute on all functions in schema platform, auth to ocr_0173_suite_owner;
    execute format('alter policy ocr_validations_quality_summary on ocr.validations to %I, ocr_0173_suite_owner',
      owner_role::regrole);
    execute format('alter policy quality_summary_runs_owner on ocr.quality_summary_runs to %I, ocr_0173_suite_owner',
      owner_role::regrole);
    alter function ocr.review_outcome_summary(date,date) owner to ocr_0173_suite_owner;
    raise notice 'ocr-learning-rules: the summary is lent to ocr_0173_suite_owner (owner % bypasses RLS)',
      owner_role::regrole;
  else
    raise notice 'ocr-learning-rules: the summary runs as its owner %', owner_role::regrole;
  end if;
  if (select rolsuper or rolbypassrls from pg_roles
       where oid = (select proowner from pg_proc where oid = 'ocr.review_outcome_summary(date,date)'::regprocedure)) then
    raise exception 'the summary must run under an owner that does not bypass RLS';
  end if;
end $$;
set local role hid_identity_api_runtime;
select pg_temp.as_platform(9);
create temporary table rules_summary on commit drop as
  select * from ocr.review_outcome_summary(current_date - 7, current_date);
reset role;
select pg_temp.rules_check('A: 24 medicine items kept unchanged, 25 reviews (5 estimated)',
  (select count(*) filter (where group_type = 'item' and kind = 'medicine' and measure = 'kept_unchanged'
                             and value = 24) = 1
          and count(*) filter (where group_type = 'review' and measure = 'reviews' and value = 25) = 1
          and count(*) filter (where group_type = 'review' and measure = 'estimated' and value = 5) = 1
     from rules_summary where facility_id = 'd1190000-0000-4000-8000-00000000000a'));
select pg_temp.rules_check('B2: 25 changed, 7 of them because the paper was out of date, counted apart',
  (select count(*) filter (where measure = 'kept_changed' and value = 25) = 1
          and count(*) filter (where measure = 'changed_clinical_update' and value = 7) = 1
          and count(*) filter (where measure = 'changed_clinical_update') = 1
     from rules_summary where facility_id = 'd1190000-0000-4000-8000-00000000000a' and kind = 'medicine'));
select pg_temp.rules_check('a kind that is not a code is other, and its group of 1 is suppressed',
  (select count(*) = 1 and bool_and(measure = 'suppressed' and value = 0) from rules_summary
    where facility_id = 'd1190000-0000-4000-8000-00000000000a' and kind = 'other'));
select pg_temp.rules_check('B (3 reviews) is suppressed, item and review',
  (select count(*) = 2 and bool_and(measure = 'suppressed') from rules_summary
    where facility_id = 'd1190000-0000-4000-8000-00000000000b'));
select pg_temp.rules_check('no row names text from a page', not exists (select 1 from rules_summary
  where kind like '%Ngozi%' or measure like '%Ngozi%'));
select pg_temp.rules_check('the read is audited with counts',
  (select count(*) = 1 and bool_and(actor_type = 'platform' and facility_id is null
            and (details ->> 'reviews')::integer >= 28 and details ? 'suppressedGroups')
     from audit.events where action = 'admin.ocr.quality-summary.read' and correlation_id = 'rules-suite-platform'));
set local role hid_identity_api_runtime;
select pg_temp.as_platform(10);
select pg_temp.rules_try('a support admin (no platform.operations.read)',
  $q$select * from ocr.review_outcome_summary(current_date - 7, current_date)$q$, '42501');
select pg_temp.as_platform(9);
select pg_temp.rules_try('105 days', $q$select * from ocr.review_outcome_summary(current_date - 104, current_date)$q$,
  '22023');
select pg_temp.rules_try('to before from', $q$select * from ocr.review_outcome_summary(current_date, current_date - 1)$q$,
  '22023');
select pg_temp.rules_try('a second read in the same transaction',
  $q$select * from ocr.review_outcome_summary(current_date - 7, current_date)$q$, 'ok');
select pg_temp.as_staff(1, 'a');
select pg_temp.rules_try('a facility session', $q$select * from ocr.review_outcome_summary(current_date - 7, current_date)$q$,
  '42501');
reset role;

-- The summary run: no row outlives the read; outside a run the summary's owner
-- reads no validation from a platform session; a run row admits that owner
-- only, never a runtime role, which still reads its own facility's rows only.
select pg_temp.rules_check('no summary run row outlives the read',
  not exists (select 1 from ocr.quality_summary_runs));
select pg_temp.rules_check('no runtime role may touch the summary runs',
  not exists (select 1 from pg_roles role_row cross join (values ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE')) p(privilege)
               where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                 and role_row.oid <> (select relowner from pg_class where oid = 'ocr.quality_summary_runs'::regclass)
                 and has_table_privilege(role_row.oid, 'ocr.quality_summary_runs', p.privilege)));
select set_config('hid.test.summary_owner',
  (select proowner::regrole::text from pg_proc where oid = 'ocr.review_outcome_summary(date,date)'::regprocedure), true);
do $$
declare
  outside_run bigint;
  inside_run bigint;
begin
  execute format('set local role %s', current_setting('hid.test.summary_owner'));
  perform set_config('app.facility_id', '', true);
  perform set_config('app.membership_id', '', true);
  select count(*) into outside_run from ocr.validations where idempotency_key like 'rules-summary-%';
  insert into ocr.quality_summary_runs (transaction_id) values (pg_current_xact_id());
  select count(*) into inside_run from ocr.validations where idempotency_key like 'rules-summary-%';
  delete from ocr.quality_summary_runs where transaction_id = pg_current_xact_id();
  reset role;
  perform pg_temp.rules_check('the summary''s owner reads nothing outside a run, all 28 inside one',
    outside_run = 0 and inside_run = 28);
end $$;
insert into ocr.quality_summary_runs (transaction_id) values (pg_current_xact_id());
set local role hid_ocr_api_runtime;
select pg_temp.as_staff(1, 'a');
create temporary table rules_runtime_read on commit drop as
  select facility_id from ocr.validations where idempotency_key like 'rules-summary-%';
reset role;
delete from ocr.quality_summary_runs where transaction_id = pg_current_xact_id();
select pg_temp.rules_check('a runtime role in a run still reads its own facility''s rows only',
  (select count(*) = 25 and bool_and(facility_id = 'd1190000-0000-4000-8000-00000000000a') from rules_runtime_read));

do $$
declare
  failures text;
begin
  select string_agg(format('%s: expected %s, got %s', name, expected, actual), E'\n') into failures
    from rules_cases where expected <> actual;
  if failures is not null then
    raise exception 'OCR learning rule cases failed:%', E'\n' || failures;
  end if;
  raise notice 'OCR learning rules: % cases passed', (select count(*) from rules_cases);
end $$;

rollback;
