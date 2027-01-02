\set ON_ERROR_STOP on
-- Recorded allergies and allergy-warning acknowledgements (0117).
-- Rollback-only. The EHR's statements run as hid_ehr_api_runtime in the
-- context ClinicalRepository sets (app.actor_subject, facility, membership,
-- purpose, correlation). Synthetic values only; uuid prefix a124.
--   1. privileges: the EHR runtime may SELECT, INSERT and UPDATE recorded
--      allergies and SELECT and INSERT acknowledgements; never DELETE;
--      PUBLIC nothing;
--   2. a doctor with write access at facility F1 records an allergy; it is
--      versioned in ehr.record_versions; attribution to another account,
--      an invalid severity, a control character, a status other than active
--      and a facility where the nurse has only read access are refused;
--   3. reads: the doctor (write access at F2) and the nurse (read access at
--      F2) see F1's allergy; no access, another patient or another purpose
--      sees nothing;
--   4. marking entered in error: only at F1 (not from F2, with read or with
--      write access), with a change reason, by the acting account; once;
--      nothing else may change; nothing is deleted; the allergy check's read
--      no longer returns it;
--   5. acknowledgements: written at the prescription's facility with a
--      match, a stage (create, activate, resume, send or handoff; any
--      other is refused) and a reason of 10 to 500 characters; one or more
--      per prescription, each with its stage, and the patient's own terms
--      that matched; append-only; a row with nothing matched is refused;
--   7. the emergency (break-glass) read: with a reasoned break-glass grant
--      for P at F2 and purpose emergency, an emergency doctor E (membership
--      at F2, no direct-care grant) reads the recorded
--      allergies (every facility's) and the patient's own text, through
--      the same read policies as direct care; without the grant nothing;
--      the grant writes nothing (no allergy, no marking, no acknowledgement)
--      and reads no acknowledgement; E under direct care reads nothing;
--   8. the patient's own allergies, with the exact read ehr-api sends
--      (allergy-reader.ts, PATIENT_OWN_ALLERGIES_SQL; allergies.service.spec.ts
--      fails if the two ever differ): until the patient's first save, what
--      their old Health ID kept (0062), text or list, whole; from then on
--      only what they saved, also with no allergies in it; another patient's
--      never; nothing without access; an error, never nothing, when the old
--      table can't be read. (The first save at the same moment as a read:
--      verify-patient-merge-runtime.mjs, over the services themselves.)
--   9. the staff record chat's read, with the exact statement ehr-api sends
--      (allergy-reader.ts, CHAT_ALLERGIES_SQL; the same spec holds the two
--      together): every facility's active allergies, the most serious first
--      and then the newest, with how many there are; one entered in error
--      never; 200 at most, and the count still says how many; nothing
--      without access, for another purpose or of another patient. (A record
--      linked by a merge: patient-merge-link.integration.sql, 6e.)
begin;

create function pg_temp.as_staff(subject text, membership text, facility text, purpose text, correlation text)
returns void language sql as $$
  select set_config('app.actor_subject', subject, true), set_config('app.facility_id', facility, true),
    set_config('app.membership_id', membership, true), set_config('app.purpose_of_use', purpose, true),
    set_config('app.correlation_id', correlation, true), set_config('app.patient_id', '', true),
    set_config('app.change_reason', '', true);
$$;
create function pg_temp.sqlstate_of(statement text) returns text language plpgsql as $$
begin
  execute statement;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
-- The patient's own allergies, exactly as ehr-api reads them. A plain SQL function (not SECURITY DEFINER), so it
-- runs as the caller: hid_ehr_api_runtime under forced row-level security.
create function pg_temp.patient_own_allergies(uuid)
returns table (own_allergies text, own_updated_at timestamptz, own_old_health_id boolean, own_readable boolean)
language sql as $$
  select own.allergies, own.updated_at, own.old_health_id,
      ehr.imported_record_read_context($1) as readable
    from (select 1) one left join (
      select allergies, updated_at, false as old_health_id
        from ehr.patient_reported_health_profiles where patient_id = $1
      union all
      select case jsonb_typeof(clinical_payload -> 'allergies')
          when 'array' then (select string_agg(item.value, ', ' order by item.place)
            from jsonb_array_elements_text(clinical_payload -> 'allergies') with ordinality item(value, place))
          else clinical_payload ->> 'allergies' end, source_updated_at, true
        from ehr.imported_patient_health_profiles where patient_id = $1
         and not exists (select 1 from ehr.patient_reported_health_profiles where patient_id = $1)
    ) own on true
$$;
-- What that read answers: 'old: text', 'saved: text', 'nothing kept' (readable, neither text) or 'not readable'.
create function pg_temp.own_words(patient uuid) returns text language sql as $$
  select coalesce(string_agg(case when own_readable is not true then 'not readable'
        when own_old_health_id is null then 'nothing kept' when own_old_health_id then 'old: ' else 'saved: ' end
    || case when own_old_health_id is null then '' else coalesce(own_allergies, '(none)') end, ' + '), 'no row')
    from pg_temp.patient_own_allergies(patient);
$$;
-- The staff record chat's read of the allergies saved in the chart, exactly as ehr-api sends it, as its caller.
create function pg_temp.chat_allergies(uuid)
returns table (chat_id uuid, chat_patient_id uuid, chat_substance text, chat_reaction text, chat_severity text,
  chat_facility_id uuid, chat_created_at timestamptz, chat_row_version text, chat_total integer)
language sql as $$
  select id, patient_id, substance, reaction, severity, facility_id, created_at,
       row_version::text as row_version, (count(*) over ())::int as total
       from ehr.recorded_allergies where patient_id = any((select identity.patient_record_ids($1::uuid))::uuid[]) and status = 'active'
      order by array_position(array['severe', 'unknown', 'moderate', 'mild'], severity), created_at desc, id desc
      limit 200
$$;
grant execute on function pg_temp.as_staff(text, text, text, text, text), pg_temp.sqlstate_of(text),
  pg_temp.patient_own_allergies(uuid), pg_temp.own_words(uuid), pg_temp.chat_allergies(uuid) to public;

-- 1. Privileges.
do $$
begin
  if not has_table_privilege('hid_ehr_api_runtime', 'ehr.recorded_allergies', 'SELECT')
     or not has_table_privilege('hid_ehr_api_runtime', 'ehr.recorded_allergies', 'INSERT')
     or not has_table_privilege('hid_ehr_api_runtime', 'ehr.recorded_allergies', 'UPDATE')
     or has_table_privilege('hid_ehr_api_runtime', 'ehr.recorded_allergies', 'DELETE')
     or not has_table_privilege('hid_ehr_api_runtime', 'ehr.prescription_allergy_acknowledgements', 'SELECT')
     or not has_table_privilege('hid_ehr_api_runtime', 'ehr.prescription_allergy_acknowledgements', 'INSERT')
     or has_table_privilege('hid_ehr_api_runtime', 'ehr.prescription_allergy_acknowledgements', 'UPDATE')
     or has_table_privilege('hid_ehr_api_runtime', 'ehr.prescription_allergy_acknowledgements', 'DELETE') then
    raise exception '1a: the EHR runtime''s privileges on the 0117 tables are not as granted';
  end if;
  if exists (select 1 from information_schema.role_table_grants
              where table_schema = 'ehr' and table_name in ('recorded_allergies', 'prescription_allergy_acknowledgements')
                and grantee = 'PUBLIC') then
    raise exception '1b: PUBLIC holds a privilege on a 0117 table';
  end if;
  if not (select relrowsecurity and relforcerowsecurity from pg_class where oid = 'ehr.recorded_allergies'::regclass)
     or not (select relrowsecurity and relforcerowsecurity from pg_class
              where oid = 'ehr.prescription_allergy_acknowledgements'::regclass) then
    raise exception '1c: row-level security is not forced on a 0117 table';
  end if;
  if has_table_privilege('hid_lab_api_runtime', 'ehr.recorded_allergies', 'SELECT')
     or has_table_privilege('hid_pharmacy_api_runtime', 'ehr.recorded_allergies', 'SELECT') then
    raise exception '1d: another service reads recorded allergies';
  end if;
end $$;

-- Fixtures: doctor D (account a124a...01) with memberships at F1 and F2
-- (write access to patient P at both); nurse N with memberships at F1
-- (write access) and F2 (read access only); patient P and patient Q (no
-- access); an encounter and a prescription for P at F1.
insert into identity.purpose_of_use_codes (code, display, source_system) values
  ('direct-care', 'Direct patient care', 'allergy-test') on conflict (code) do update set active = true;
insert into auth.accounts (id, subject, email, display_name, status, source_system) values
  ('a124a000-0000-4000-8000-000000000001', 'staff:a124-doctor', 'a124-doctor@example.invalid', 'Allergy Doctor', 'active', 'hid'),
  ('a124a000-0000-4000-8000-000000000002', 'synthetic:a124:p', 'a124-p@example.invalid', 'Pat Allergy', 'active', 'hid'),
  ('a124a000-0000-4000-8000-000000000003', 'synthetic:a124:q', 'a124-q@example.invalid', 'Quin Other', 'active', 'hid'),
  ('a124a000-0000-4000-8000-000000000004', 'staff:a124-nurse', 'a124-nurse@example.invalid', 'Allergy Nurse', 'active', 'hid');
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, status, source_system) values
  ('a124b000-0000-4000-8000-000000000001', 'a124a000-0000-4000-8000-000000000002', 'HID-ALRPAT', 'Pat', 'Allergy',
   'Pat Allergy', 'active', 'hid'),
  ('a124b000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000003', 'HID-ALRQUN', 'Quin', 'Other',
   'Quin Other', 'active', 'hid');
insert into identity.organizations (id, name, slug) values
  ('a124d000-0000-4000-8000-000000000001', 'Allergy Test Org', 'a124-allergy-test-org');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('a124d000-0000-4000-8000-000000000002', 'a124d000-0000-4000-8000-000000000001', 'Allergy Test Hospital', 'A124-H',
   'Africa/Lagos', true, 'verified'),
  ('a124d000-0000-4000-8000-000000000003', 'a124d000-0000-4000-8000-000000000001', 'Allergy Other Clinic', 'A124-C',
   'Africa/Lagos', true, 'verified');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role) values
  ('a124e000-0000-4000-8000-000000000001', 'a124a000-0000-4000-8000-000000000001', 'Allergy Doctor',
   'a124-doctor@example.invalid', 'verified', 'doctor'),
  ('a124e000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000004', 'Allergy Nurse',
   'a124-nurse@example.invalid', 'verified', 'nurse');
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active) values
  ('a124f000-0000-4000-8000-000000000001', 'a124e000-0000-4000-8000-000000000001', 'a124a000-0000-4000-8000-000000000001',
   'a124d000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000002', 'doctor', 'doctor', true, true),
  ('a124f000-0000-4000-8000-000000000002', 'a124e000-0000-4000-8000-000000000001', 'a124a000-0000-4000-8000-000000000001',
   'a124d000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000003', 'doctor', 'doctor', false, true),
  ('a124f000-0000-4000-8000-000000000003', 'a124e000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000004',
   'a124d000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000002', 'nurse', 'nurse', true, true),
  ('a124f000-0000-4000-8000-000000000004', 'a124e000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000004',
   'a124d000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000003', 'nurse', 'nurse', false, true);
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope,
  purpose_of_use, status, reason, starts_at, expires_at, break_glass, correlation_id, source_system) values
  ('a124c000-0000-4000-8000-000000000001', 'a124b000-0000-4000-8000-000000000001', 'a124e000-0000-4000-8000-000000000001',
   'a124a000-0000-4000-8000-000000000001', 'a124f000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000002',
   'write_records', 'direct-care', 'active', 'Allergy test grant', clock_timestamp() - interval '1 minute',
   clock_timestamp() + interval '1 hour', false, 'a124-grant-0001', 'hid'),
  ('a124c000-0000-4000-8000-000000000002', 'a124b000-0000-4000-8000-000000000001', 'a124e000-0000-4000-8000-000000000001',
   'a124a000-0000-4000-8000-000000000001', 'a124f000-0000-4000-8000-000000000002', 'a124d000-0000-4000-8000-000000000003',
   'write_records', 'direct-care', 'active', 'Allergy test grant', clock_timestamp() - interval '1 minute',
   clock_timestamp() + interval '1 hour', false, 'a124-grant-0002', 'hid'),
  ('a124c000-0000-4000-8000-000000000003', 'a124b000-0000-4000-8000-000000000001', 'a124e000-0000-4000-8000-000000000002',
   'a124a000-0000-4000-8000-000000000004', 'a124f000-0000-4000-8000-000000000003', 'a124d000-0000-4000-8000-000000000002',
   'write_records', 'direct-care', 'active', 'Allergy test grant', clock_timestamp() - interval '1 minute',
   clock_timestamp() + interval '1 hour', false, 'a124-grant-0003', 'hid'),
  ('a124c000-0000-4000-8000-000000000004', 'a124b000-0000-4000-8000-000000000001', 'a124e000-0000-4000-8000-000000000002',
   'a124a000-0000-4000-8000-000000000004', 'a124f000-0000-4000-8000-000000000004', 'a124d000-0000-4000-8000-000000000003',
   'read_records', 'direct-care', 'active', 'Allergy test grant', clock_timestamp() - interval '1 minute',
   clock_timestamp() + interval '1 hour', false, 'a124-grant-0004', 'hid');
-- An encounter and a prescription for P at F1, without triggers (fixture only).
set local session_replication_role = replica;
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at, chief_complaint)
values ('a1240000-0000-4000-8000-0000000000e1', 'a124b000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000002',
  'a124a000-0000-4000-8000-000000000001', 'a124f000-0000-4000-8000-000000000001', 'ambulatory', 'in_progress',
  clock_timestamp(), 'Allergy fixture');
insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  medication_display, frequency, instructions, status)
values ('a1240000-0000-4000-8000-0000000000a1', 'a1240000-0000-4000-8000-0000000000e1', 'a124b000-0000-4000-8000-000000000001',
  'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001', 'a124f000-0000-4000-8000-000000000001',
  'Amoxicillin 500 mg', 'Three times daily', 'After food', 'active');
set local session_replication_role = origin;

-- 2. Recording.
set local role hid_ehr_api_runtime;
do $$
declare
  answer text;
  row_count integer;
begin
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'direct-care', 'a124-record-0001');
  insert into ehr.recorded_allergies (id, patient_id, facility_id, created_by, created_by_membership_id, substance,
    reaction, severity)
  values ('a1241000-0000-4000-8000-000000000001', 'a124b000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
    'a124f000-0000-4000-8000-000000000001', 'Penicillin', 'Hives', 'severe');
  if (select row_version from ehr.recorded_allergies where id = 'a1241000-0000-4000-8000-000000000001') <> 1 then
    raise exception '2a: a new allergy is not at version 1';
  end if;
  -- 2b. Attribution to another account (the nurse) is refused.
  answer := pg_temp.sqlstate_of($q$insert into ehr.recorded_allergies (patient_id, facility_id, created_by,
      created_by_membership_id, substance, severity) values ('a124b000-0000-4000-8000-000000000001',
      'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000004',
      'a124f000-0000-4000-8000-000000000003', 'Latex', 'mild')$q$);
  if answer not like '42501%' then raise exception '2b: attribution to another account: %', answer; end if;
  -- 2c. Values the table refuses.
  foreach answer in array array[
      pg_temp.sqlstate_of($q$insert into ehr.recorded_allergies (patient_id, facility_id, created_by,
        created_by_membership_id, substance, severity) values ('a124b000-0000-4000-8000-000000000001',
        'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
        'a124f000-0000-4000-8000-000000000001', 'Latex', 'deadly')$q$),
      pg_temp.sqlstate_of($q$insert into ehr.recorded_allergies (patient_id, facility_id, created_by,
        created_by_membership_id, substance, severity) values ('a124b000-0000-4000-8000-000000000001',
        'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
        'a124f000-0000-4000-8000-000000000001', 'Lat' || chr(9) || 'ex', 'mild')$q$),
      pg_temp.sqlstate_of($q$insert into ehr.recorded_allergies (patient_id, facility_id, created_by,
        created_by_membership_id, substance, severity) values ('a124b000-0000-4000-8000-000000000001',
        'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
        'a124f000-0000-4000-8000-000000000001', ' Latex', 'mild')$q$),
      pg_temp.sqlstate_of($q$insert into ehr.recorded_allergies (patient_id, facility_id, created_by,
        created_by_membership_id, substance, severity) values ('a124b000-0000-4000-8000-000000000001',
        'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
        'a124f000-0000-4000-8000-000000000001', repeat('a', 201), 'mild')$q$)] loop
    if answer not like '23514%' then raise exception '2c: an invalid value was stored: %', answer; end if;
  end loop;
  answer := pg_temp.sqlstate_of($q$insert into ehr.recorded_allergies (patient_id, facility_id, created_by,
      created_by_membership_id, substance, severity, status, entered_in_error_by, entered_in_error_at,
      entered_in_error_reason) values ('a124b000-0000-4000-8000-000000000001',
      'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
      'a124f000-0000-4000-8000-000000000001', 'Latex', 'mild', 'entered_in_error',
      'a124a000-0000-4000-8000-000000000001', clock_timestamp(), 'Born in error')$q$);
  if answer not like '42501%' then raise exception '2d: an allergy was recorded already in error: %', answer; end if;
  -- 2e. Patient Q (no access) and, below, the nurse at F2 (read access only) are refused.
  answer := pg_temp.sqlstate_of($q$insert into ehr.recorded_allergies (patient_id, facility_id, created_by,
      created_by_membership_id, substance, severity) values ('a124b000-0000-4000-8000-000000000002',
      'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
      'a124f000-0000-4000-8000-000000000001', 'Latex', 'mild')$q$);
  if answer not like '42501%' then raise exception '2e: recorded for a patient without access: %', answer; end if;
  perform pg_temp.as_staff('staff:a124-nurse', 'a124f000-0000-4000-8000-000000000004',
    'a124d000-0000-4000-8000-000000000003', 'direct-care', 'a124-record-0002');
  answer := pg_temp.sqlstate_of($q$insert into ehr.recorded_allergies (patient_id, facility_id, created_by,
      created_by_membership_id, substance, severity) values ('a124b000-0000-4000-8000-000000000001',
      'a124d000-0000-4000-8000-000000000003', 'a124a000-0000-4000-8000-000000000004',
      'a124f000-0000-4000-8000-000000000004', 'Latex', 'mild')$q$);
  if answer not like '42501%' then raise exception '2f: recorded with read access only: %', answer; end if;

  -- 3. Reads. Another facility sees F1's allergy: allergies follow the patient.
  if (select count(*) from ehr.recorded_allergies where patient_id = 'a124b000-0000-4000-8000-000000000001') <> 1 then
    raise exception '3a: the nurse at another facility with read access does not see the allergy';
  end if;
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000002',
    'a124d000-0000-4000-8000-000000000003', 'direct-care', 'a124-read-0003');
  if (select count(*) from ehr.recorded_allergies where patient_id = 'a124b000-0000-4000-8000-000000000001') <> 1 then
    raise exception '3a: the doctor at another facility with write access does not see the allergy';
  end if;
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'healthcare-operations', 'a124-read-0001');
  if exists (select 1 from ehr.recorded_allergies) then raise exception '3b: read for another purpose'; end if;
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000003', 'direct-care', 'a124-read-0002');
  if exists (select 1 from ehr.recorded_allergies) then
    raise exception '3c: read with a membership that is not the facility''s';
  end if;

  -- 4. Marking entered in error.
  -- 4a. At F2 the row is not updatable: not by the nurse (read access) ...
  perform pg_temp.as_staff('staff:a124-nurse', 'a124f000-0000-4000-8000-000000000004',
    'a124d000-0000-4000-8000-000000000003', 'direct-care', 'a124-error-0001');
  perform set_config('app.change_reason', 'Recorded on the wrong patient', true);
  update ehr.recorded_allergies set status = 'entered_in_error',
      entered_in_error_by = 'a124a000-0000-4000-8000-000000000004', entered_in_error_reason = 'Wrong patient'
   where id = 'a1241000-0000-4000-8000-000000000001';
  get diagnostics row_count = row_count;
  if row_count <> 0 then raise exception '4a: marked from a facility with read access only'; end if;
  -- ... and not by the doctor, who holds write access there: the update policy binds the
  -- row to its own facility, so only the recording facility may mark it.
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000002',
    'a124d000-0000-4000-8000-000000000003', 'direct-care', 'a124-error-0003');
  perform set_config('app.change_reason', 'Recorded on the wrong patient', true);
  update ehr.recorded_allergies set status = 'entered_in_error',
      entered_in_error_by = 'a124a000-0000-4000-8000-000000000001', entered_in_error_reason = 'Wrong patient'
   where id = 'a1241000-0000-4000-8000-000000000001';
  get diagnostics row_count = row_count;
  if row_count <> 0 then raise exception '4a1: marked from another facility with write access'; end if;
  -- 4a2. At F2 a plain read sees the row but a locking read (FOR UPDATE, which applies the
  -- update policy) does not. The EHR therefore reads first and answers "recorded elsewhere"
  -- (409) from the plain read, and locks only at the recording facility.
  if (select facility_id from ehr.recorded_allergies where id = 'a1241000-0000-4000-8000-000000000001')
       is distinct from 'a124d000-0000-4000-8000-000000000002'::uuid then
    raise exception '4a2: the plain read at F2 does not show F1''s allergy';
  end if;
  if exists (select 1 from ehr.recorded_allergies where id = 'a1241000-0000-4000-8000-000000000001' for update) then
    raise exception '4a2: a locking read at F2 returned F1''s allergy; the service''s read-then-lock order is unneeded';
  end if;
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'direct-care', 'a124-error-0002');
  -- 4b. Without a change reason.
  answer := pg_temp.sqlstate_of($q$update ehr.recorded_allergies set status = 'entered_in_error',
      entered_in_error_by = 'a124a000-0000-4000-8000-000000000001', entered_in_error_reason = 'Wrong patient'
    where id = 'a1241000-0000-4000-8000-000000000001'$q$);
  if answer not like '22023%' then raise exception '4b: marked without a change reason: %', answer; end if;
  perform set_config('app.change_reason', 'Recorded on the wrong patient', true);
  -- 4c. Changing the substance, or keeping it active, is refused.
  answer := pg_temp.sqlstate_of($q$update ehr.recorded_allergies set substance = 'Sulfa'
    where id = 'a1241000-0000-4000-8000-000000000001'$q$);
  if answer not like '55000%' then raise exception '4c: the substance changed: %', answer; end if;
  answer := pg_temp.sqlstate_of($q$update ehr.recorded_allergies set status = 'entered_in_error', severity = 'mild',
      entered_in_error_by = 'a124a000-0000-4000-8000-000000000001', entered_in_error_reason = 'Wrong patient'
    where id = 'a1241000-0000-4000-8000-000000000001'$q$);
  if answer not like '55000%' then raise exception '4d: the severity changed with the marking: %', answer; end if;
  -- 4e. In another account's name.
  answer := pg_temp.sqlstate_of($q$update ehr.recorded_allergies set status = 'entered_in_error',
      entered_in_error_by = 'a124a000-0000-4000-8000-000000000004', entered_in_error_reason = 'Wrong patient'
    where id = 'a1241000-0000-4000-8000-000000000001'$q$);
  if answer not like '42501%' then raise exception '4e: marked in another account''s name: %', answer; end if;
  -- 4f. The marking.
  update ehr.recorded_allergies set status = 'entered_in_error',
      entered_in_error_by = 'a124a000-0000-4000-8000-000000000001', entered_in_error_reason = 'Recorded on the wrong patient',
      entered_in_error_at = '2000-01-01'
   where id = 'a1241000-0000-4000-8000-000000000001';
  if (select format('%s|%s|%s', status, row_version, entered_in_error_at > clock_timestamp() - interval '1 minute')
        from ehr.recorded_allergies where id = 'a1241000-0000-4000-8000-000000000001')
     <> 'entered_in_error|2|t' then
    raise exception '4f: the marking is not stored as entered in error at version 2, now';
  end if;
  answer := pg_temp.sqlstate_of($q$update ehr.recorded_allergies set entered_in_error_reason = 'Another reason'
    where id = 'a1241000-0000-4000-8000-000000000001'$q$);
  if answer not like '55000%' then raise exception '4g: an allergy in error changed again: %', answer; end if;
  answer := pg_temp.sqlstate_of($q$delete from ehr.recorded_allergies$q$);
  if answer not like '42501%' then raise exception '4h: the runtime deleted an allergy: %', answer; end if;
  -- 4i. The allergy check's read (allergy-reader.ts) no longer returns it, so it stops warning.
  if exists (select id, substance, reaction, severity, facility_id, created_at from ehr.recorded_allergies
              where patient_id = 'a124b000-0000-4000-8000-000000000001' and status = 'active') then
    raise exception '4i: the allergy check still reads an allergy marked entered in error';
  end if;

  -- 5. Acknowledgements.
  insert into ehr.prescription_allergy_acknowledgements (prescription_id, patient_id, facility_id, created_by,
    created_by_membership_id, reason, matched_recorded_allergy_ids, patient_reported_matched, stage)
  values ('a1240000-0000-4000-8000-0000000000a1', 'a124b000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
    'a124f000-0000-4000-8000-000000000001', 'Tolerated before; monitoring for 30 minutes',
    array['a1241000-0000-4000-8000-000000000001']::uuid[], false, 'create');
  answer := pg_temp.sqlstate_of($q$update ehr.prescription_allergy_acknowledgements set reason = 'Changed'$q$);
  if answer not like '42501%' then raise exception '5a: an acknowledgement changed: %', answer; end if;
  answer := pg_temp.sqlstate_of($q$delete from ehr.prescription_allergy_acknowledgements$q$);
  if answer not like '42501%' then raise exception '5b: an acknowledgement was deleted: %', answer; end if;
end $$;
reset role;

-- 5c-5g: a second prescription for P at F1.
set local session_replication_role = replica;
insert into ehr.prescriptions (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  medication_display, frequency, instructions, status)
values ('a1240000-0000-4000-8000-0000000000a2', 'a1240000-0000-4000-8000-0000000000e1', 'a124b000-0000-4000-8000-000000000001',
  'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001', 'a124f000-0000-4000-8000-000000000001',
  'Ceftriaxone 1 g', 'Once daily', 'Intravenous', 'active');
set local session_replication_role = origin;
set local role hid_ehr_api_runtime;
do $$
declare answer text;
begin
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'direct-care', 'a124-ack-0001');
  answer := pg_temp.sqlstate_of($q$insert into ehr.prescription_allergy_acknowledgements (prescription_id, patient_id,
      facility_id, created_by, created_by_membership_id, reason, matched_recorded_allergy_ids, patient_reported_matched,
      stage)
    values ('a1240000-0000-4000-8000-0000000000a2', 'a124b000-0000-4000-8000-000000000001',
      'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
      'a124f000-0000-4000-8000-000000000001', 'Nothing matched', '{}', false, 'create')$q$);
  if answer not like '23514%' then raise exception '5c: an acknowledgement without a match: %', answer; end if;
  -- 5d. A reason under 10 characters once trimmed, a stage that is not one of the five ('later', or 'hand-off'
  -- for 'handoff'), or a null term is refused.
  foreach answer in array array[
      pg_temp.sqlstate_of($q$insert into ehr.prescription_allergy_acknowledgements (prescription_id, patient_id,
        facility_id, created_by, created_by_membership_id, reason, matched_recorded_allergy_ids, patient_reported_matched,
        stage)
      values ('a1240000-0000-4000-8000-0000000000a2', 'a124b000-0000-4000-8000-000000000001',
        'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
        'a124f000-0000-4000-8000-000000000001', '  a ', '{}', true, 'create')$q$),
      pg_temp.sqlstate_of($q$insert into ehr.prescription_allergy_acknowledgements (prescription_id, patient_id,
        facility_id, created_by, created_by_membership_id, reason, matched_recorded_allergy_ids, patient_reported_matched,
        stage)
      values ('a1240000-0000-4000-8000-0000000000a2', 'a124b000-0000-4000-8000-000000000001',
        'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
        'a124f000-0000-4000-8000-000000000001', '   ok ok   ', '{}', true, 'create')$q$),
      pg_temp.sqlstate_of($q$insert into ehr.prescription_allergy_acknowledgements (prescription_id, patient_id,
        facility_id, created_by, created_by_membership_id, reason, matched_recorded_allergy_ids, patient_reported_matched,
        stage)
      values ('a1240000-0000-4000-8000-0000000000a2', 'a124b000-0000-4000-8000-000000000001',
        'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
        'a124f000-0000-4000-8000-000000000001', 'Tolerated before', '{}', true, 'later')$q$),
      pg_temp.sqlstate_of($q$insert into ehr.prescription_allergy_acknowledgements (prescription_id, patient_id,
        facility_id, created_by, created_by_membership_id, reason, matched_recorded_allergy_ids, patient_reported_matched,
        stage)
      values ('a1240000-0000-4000-8000-0000000000a2', 'a124b000-0000-4000-8000-000000000001',
        'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
        'a124f000-0000-4000-8000-000000000001', 'Tolerated before', '{}', true, 'hand-off')$q$),
      pg_temp.sqlstate_of($q$insert into ehr.prescription_allergy_acknowledgements (prescription_id, patient_id,
        facility_id, created_by, created_by_membership_id, reason, matched_recorded_allergy_ids, patient_reported_matched,
        stage, patient_reported_terms)
      values ('a1240000-0000-4000-8000-0000000000a2', 'a124b000-0000-4000-8000-000000000001',
        'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
        'a124f000-0000-4000-8000-000000000001', 'Tolerated before', '{}', true, 'create', array['penicillin', null])$q$)] loop
    if answer not like '23514%' then raise exception '5d: an invalid acknowledgement was stored: %', answer; end if;
  end loop;
  -- 5g. A prescription may carry one or more reasons, each with its stage: at create, on Activate and,
  -- the prescription being active, at the hand-off to this facility's pharmacy (the 'handoff' stage).
  insert into ehr.prescription_allergy_acknowledgements (prescription_id, patient_id, facility_id, created_by,
    created_by_membership_id, reason, matched_recorded_allergy_ids, patient_reported_matched, stage,
    patient_reported_terms)
  values ('a1240000-0000-4000-8000-0000000000a2', 'a124b000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
    'a124f000-0000-4000-8000-000000000001', 'Patient-reported only; tolerated before', '{}', true, 'create',
    array['penicillin']),
    ('a1240000-0000-4000-8000-0000000000a2', 'a124b000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
    'a124f000-0000-4000-8000-000000000001', 'New allergy reviewed with the patient before activating',
    array['a1241000-0000-4000-8000-000000000001']::uuid[], false, 'activate', default);
  answer := pg_temp.sqlstate_of($q$insert into ehr.prescription_allergy_acknowledgements (prescription_id, patient_id,
      facility_id, created_by, created_by_membership_id, reason, matched_recorded_allergy_ids, patient_reported_matched,
      stage)
    values ('a1240000-0000-4000-8000-0000000000a2', 'a124b000-0000-4000-8000-000000000001',
      'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
      'a124f000-0000-4000-8000-000000000001', 'Allergy recorded since; checked again before the hand-off',
      array['a1241000-0000-4000-8000-000000000001']::uuid[], false, 'handoff')$q$);
  if answer <> 'ok' then raise exception '5g: a reason at the hand-off was refused: %', answer; end if;
  if (select string_agg(stage, ',' order by stage) from ehr.prescription_allergy_acknowledgements
       where prescription_id = 'a1240000-0000-4000-8000-0000000000a2') <> 'activate,create,handoff' then
    raise exception '5g: the reasons per stage are not stored';
  end if;
  if (select string_agg(format('%s:%s', stage, patient_reported_terms), ',' order by stage)
        from ehr.prescription_allergy_acknowledgements
       where prescription_id = 'a1240000-0000-4000-8000-0000000000a2') <> 'activate:{},create:{penicillin},handoff:{}' then
    raise exception '5g: the patient''s acknowledged terms are not stored';
  end if;
  -- 5e. From F2, even with write access there, no acknowledgement for F1's prescription.
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000002',
    'a124d000-0000-4000-8000-000000000003', 'direct-care', 'a124-ack-0002');
  answer := pg_temp.sqlstate_of($q$insert into ehr.prescription_allergy_acknowledgements (prescription_id, patient_id,
      facility_id, created_by, created_by_membership_id, reason, matched_recorded_allergy_ids, patient_reported_matched,
      stage)
    values ('a1240000-0000-4000-8000-0000000000a2', 'a124b000-0000-4000-8000-000000000001',
      'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
      'a124f000-0000-4000-8000-000000000001', 'From the other facility', '{}', true, 'create')$q$);
  if answer not like '42501%' then raise exception '5e: acknowledged from another facility: %', answer; end if;
  if exists (select 1 from ehr.prescription_allergy_acknowledgements) then
    raise exception '5f: another facility reads the acknowledgement';
  end if;
end $$;
reset role;

-- Versions: the recording and the marking, each with its change reason.
do $$
begin
  if (select string_agg(format('%s:%s:%s', version_no, operation, change_reason), ',' order by version_no)
        from ehr.record_versions where resource_type = 'recorded_allergies'
          and resource_id = 'a1241000-0000-4000-8000-000000000001')
     <> '1:create:create,2:update:Recorded on the wrong patient' then
    raise exception '6: the allergy''s versions are not the recording and the marking';
  end if;
end $$;

-- 7. The emergency (break-glass) read. A second active allergy for P at F1, the patient's own text,
-- and the emergency purpose (0085 seeds it; other suites may have changed it).
insert into identity.purpose_of_use_codes (code, display, source_system) values
  ('emergency', 'Emergency treatment', 'allergy-test') on conflict (code) do update set active = true;
insert into auth.accounts (id, subject, email, display_name, status, source_system) values
  ('a124a000-0000-4000-8000-000000000005', 'staff:a124-er', 'a124-er@example.invalid', 'Emergency Doctor', 'active', 'hid');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role) values
  ('a124e000-0000-4000-8000-000000000003', 'a124a000-0000-4000-8000-000000000005', 'Emergency Doctor',
   'a124-er@example.invalid', 'verified', 'doctor');
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active) values
  ('a124f000-0000-4000-8000-000000000005', 'a124e000-0000-4000-8000-000000000003', 'a124a000-0000-4000-8000-000000000005',
   'a124d000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000003', 'doctor', 'doctor', true, true);
insert into ehr.patient_reported_health_profiles (patient_id, allergies, updated_by_account_id)
values ('a124b000-0000-4000-8000-000000000001', 'sulfa drugs', 'a124a000-0000-4000-8000-000000000002');
set local role hid_ehr_api_runtime;
do $$
begin
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'direct-care', 'a124-emergency-0001');
  insert into ehr.recorded_allergies (id, patient_id, facility_id, created_by, created_by_membership_id, substance,
    reaction, severity)
  values ('a1241000-0000-4000-8000-000000000002', 'a124b000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
    'a124f000-0000-4000-8000-000000000001', 'Latex', null, 'unknown');
  -- 7a. Before any break-glass grant, the emergency purpose at F2 reads nothing.
  perform pg_temp.as_staff('staff:a124-er', 'a124f000-0000-4000-8000-000000000005',
    'a124d000-0000-4000-8000-000000000003', 'emergency', 'a124-emergency-0002');
  if exists (select 1 from ehr.recorded_allergies) or exists (select 1 from ehr.patient_reported_health_profiles) then
    raise exception '7a: the emergency purpose reads allergies without a break-glass grant';
  end if;
end $$;
reset role;
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope,
  purpose_of_use, status, reason, starts_at, expires_at, break_glass, correlation_id, source_system) values
  ('a124c000-0000-4000-8000-000000000005', 'a124b000-0000-4000-8000-000000000001', 'a124e000-0000-4000-8000-000000000003',
   'a124a000-0000-4000-8000-000000000005', 'a124f000-0000-4000-8000-000000000005', 'a124d000-0000-4000-8000-000000000003',
   'break_glass', 'emergency', 'active', 'Unconscious on arrival; allergy test', clock_timestamp() - interval '1 minute',
   clock_timestamp() + interval '1 hour', true, 'a124-grant-0005', 'hid');
set local role hid_ehr_api_runtime;
do $$
declare answer text;
begin
  perform pg_temp.as_staff('staff:a124-er', 'a124f000-0000-4000-8000-000000000005',
    'a124d000-0000-4000-8000-000000000003', 'emergency', 'a124-emergency-0003');
  -- 7b. The emergency read's queries (allergy-reader.ts emergencyAllergies): the active recorded allergies
  -- of every facility, most serious first, and the patient's own text.
  if (select string_agg(format('%s:%s:%s', substance, severity, facility_id = platform.current_facility_id()), ','
        order by array_position(array['severe', 'unknown', 'moderate', 'mild'], severity), created_at desc, id desc)
        from ehr.recorded_allergies where patient_id = 'a124b000-0000-4000-8000-000000000001' and status = 'active')
     is distinct from 'Latex:unknown:f' then
    raise exception '7b: the break-glass read does not see F1''s active allergy: %',
      (select string_agg(format('%s:%s', substance, status), ',') from ehr.recorded_allergies);
  end if;
  if (select count(*) from ehr.recorded_allergies where patient_id = 'a124b000-0000-4000-8000-000000000001') <> 2 then
    raise exception '7b: the break-glass read does not see every recorded allergy';
  end if;
  if (select allergies from ehr.patient_reported_health_profiles
       where patient_id = 'a124b000-0000-4000-8000-000000000001') is distinct from 'sulfa drugs' then
    raise exception '7c: the break-glass read does not see the patient''s own allergy text';
  end if;
  -- 7d. Another patient: nothing.
  if exists (select 1 from ehr.recorded_allergies where patient_id <> 'a124b000-0000-4000-8000-000000000001') then
    raise exception '7d: the break-glass read sees another patient';
  end if;
  -- 7e. Read-only: no allergy, no marking, no acknowledgement; no acknowledgement read.
  answer := pg_temp.sqlstate_of($q$insert into ehr.recorded_allergies (patient_id, facility_id, created_by,
      created_by_membership_id, substance, severity) values ('a124b000-0000-4000-8000-000000000001',
      'a124d000-0000-4000-8000-000000000003', 'a124a000-0000-4000-8000-000000000005',
      'a124f000-0000-4000-8000-000000000005', 'Iodine', 'mild')$q$);
  if answer not like '42501%' then raise exception '7e: recorded an allergy under break-glass: %', answer; end if;
  perform set_config('app.change_reason', 'Wrong patient', true);
  update ehr.recorded_allergies set status = 'entered_in_error',
      entered_in_error_by = 'a124a000-0000-4000-8000-000000000005', entered_in_error_reason = 'Wrong patient'
   where id = 'a1241000-0000-4000-8000-000000000002';
  if found then raise exception '7e: marked an allergy under break-glass'; end if;
  if exists (select 1 from ehr.prescription_allergy_acknowledgements) then
    raise exception '7e: read an acknowledgement under break-glass';
  end if;
  -- 7f. E under direct care (no direct-care grant) reads nothing.
  perform pg_temp.as_staff('staff:a124-er', 'a124f000-0000-4000-8000-000000000005',
    'a124d000-0000-4000-8000-000000000003', 'direct-care', 'a124-emergency-0004');
  if exists (select 1 from ehr.recorded_allergies) or exists (select 1 from ehr.patient_reported_health_profiles) then
    raise exception '7f: the break-glass grant was used for direct care';
  end if;
end $$;
reset role;

-- 8. The patient's own allergies. O had an old Health ID (0062) and has saved nothing here yet; the doctor has direct
-- care for O at F1 and E a break-glass grant at F2. P, who saved 'sulfa drugs' in 7, has old details too, and so has
-- Q, to whom nobody here has access.
insert into auth.accounts (id, subject, email, display_name, status, source_system) values
  ('a124a000-0000-4000-8000-000000000006', 'synthetic:a124:o', 'a124-o@example.invalid', 'Pemi Oldrecord', 'active', 'hid');
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, status, source_system) values
  ('a124b000-0000-4000-8000-000000000003', 'a124a000-0000-4000-8000-000000000006', 'HID-ALRPRV', 'Pemi', 'Oldrecord',
   'Pemi Oldrecord', 'active', 'hid');
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope,
  purpose_of_use, status, reason, starts_at, expires_at, break_glass, correlation_id, source_system) values
  ('a124c000-0000-4000-8000-000000000006', 'a124b000-0000-4000-8000-000000000003', 'a124e000-0000-4000-8000-000000000001',
   'a124a000-0000-4000-8000-000000000001', 'a124f000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000002',
   'write_records', 'direct-care', 'active', 'Allergy test grant', clock_timestamp() - interval '1 minute',
   clock_timestamp() + interval '1 hour', false, 'a124-grant-0006', 'hid'),
  ('a124c000-0000-4000-8000-000000000007', 'a124b000-0000-4000-8000-000000000003', 'a124e000-0000-4000-8000-000000000003',
   'a124a000-0000-4000-8000-000000000005', 'a124f000-0000-4000-8000-000000000005', 'a124d000-0000-4000-8000-000000000003',
   'break_glass', 'emergency', 'active', 'Unconscious on arrival; allergy test', clock_timestamp() - interval '1 minute',
   clock_timestamp() + interval '1 hour', true, 'a124-grant-0007', 'hid');
insert into migration.runs (id, source_system, source_snapshot, mode, status, started_by, completed_at) values
  ('a1247000-0000-4000-8000-000000000001', 'allergy-test', 'allergy-suite-snapshot', 'cutover', 'completed',
   'allergy-suite', clock_timestamp());
insert into ehr.imported_patient_health_profiles (patient_id, source_run_id, clinical_payload, source_sha256,
  source_updated_at) values
  ('a124b000-0000-4000-8000-000000000001', 'a1247000-0000-4000-8000-000000000001', '{"allergies": "Old P text"}',
   repeat('1', 64), '2025-03-02 10:00:00+00'),
  ('a124b000-0000-4000-8000-000000000002', 'a1247000-0000-4000-8000-000000000001', '{"allergies": "Old Q text"}',
   repeat('2', 64), '2025-03-02 10:00:00+00'),
  ('a124b000-0000-4000-8000-000000000003', 'a1247000-0000-4000-8000-000000000001',
   '{"allergies": "Groundnuts (lips swell); Septrin", "blood_group": "O+"}', repeat('3', 64), '2025-03-02 10:00:00+00');
set local role hid_ehr_api_runtime;
do $$
declare answer text;
begin
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'direct-care', 'a124-own-0001');
  answer := pg_temp.own_words('a124b000-0000-4000-8000-000000000003');
  if answer <> 'old: Groundnuts (lips swell); Septrin' then
    raise exception '8a: before the first save the old text is not read whole: %', answer;
  end if;
  if (select own_updated_at from pg_temp.patient_own_allergies('a124b000-0000-4000-8000-000000000003'))
       is distinct from '2025-03-02 10:00:00+00'::timestamptz then
    raise exception '8a: the old text does not carry its own date';
  end if;
  answer := pg_temp.own_words('a124b000-0000-4000-8000-000000000001');
  if answer <> 'saved: sulfa drugs' then raise exception '8b: a saved answer is not read alone: %', answer; end if;
  answer := pg_temp.own_words('a124b000-0000-4000-8000-000000000002');
  if answer <> 'not readable' then raise exception '8c: a patient without access is not said to be unreadable: %', answer; end if;
  perform pg_temp.as_staff('staff:a124-er', 'a124f000-0000-4000-8000-000000000005',
    'a124d000-0000-4000-8000-000000000003', 'emergency', 'a124-own-0002');
  answer := pg_temp.own_words('a124b000-0000-4000-8000-000000000003');
  if answer <> 'old: Groundnuts (lips swell); Septrin' then
    raise exception '8d: the break-glass read does not see the old text: %', answer;
  end if;
  perform pg_temp.as_staff('staff:a124-er', 'a124f000-0000-4000-8000-000000000005',
    'a124d000-0000-4000-8000-000000000003', 'direct-care', 'a124-own-0003');
  answer := pg_temp.own_words('a124b000-0000-4000-8000-000000000003');
  if answer <> 'not readable' then raise exception '8e: the break-glass grant was used for direct care: %', answer; end if;
end $$;
reset role;

-- 8i. The patient ends the doctor's access while a request is on its way: said to be unreadable, not "nothing kept".
-- 8j. A patient with access and neither text: nothing kept.
savepoint access_ended;
update identity.consent_grants set status = 'revoked', revoked_at = clock_timestamp()
 where id = 'a124c000-0000-4000-8000-000000000006';
set local role hid_ehr_api_runtime;
do $$
declare answer text;
begin
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'direct-care', 'a124-own-0007');
  answer := pg_temp.own_words('a124b000-0000-4000-8000-000000000003');
  if answer <> 'not readable' then raise exception '8i: after the access ended: %', answer; end if;
end $$;
reset role;
rollback to savepoint access_ended;
savepoint nothing_kept;
set local session_replication_role = replica;
delete from ehr.imported_patient_health_profiles where patient_id = 'a124b000-0000-4000-8000-000000000003';
set local session_replication_role = origin;
set local role hid_ehr_api_runtime;
do $$
declare answer text;
begin
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'direct-care', 'a124-own-0008');
  answer := pg_temp.own_words('a124b000-0000-4000-8000-000000000003');
  if answer <> 'nothing kept' then raise exception '8j: with neither text: %', answer; end if;
end $$;
reset role;
rollback to savepoint nothing_kept;

-- 8f. The old table can't be read (its privilege, which comes with the group role, taken away): an error, never
-- "nothing kept".
savepoint unreadable;
revoke select on ehr.imported_patient_health_profiles from hid_ehr_runtime, hid_ehr_api_runtime;
set local role hid_ehr_api_runtime;
do $$
declare answer text;
begin
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'direct-care', 'a124-own-0004');
  answer := pg_temp.sqlstate_of($q$select * from pg_temp.patient_own_allergies('a124b000-0000-4000-8000-000000000003')$q$);
  if answer not like '42501%' then raise exception '8f: an old table that can''t be read answers %', answer; end if;
end $$;
reset role;
rollback to savepoint unreadable;

-- 8g. The other forms an old answer may have: a list as its items in order; null, or no such field, no text; anything
-- else as it is written. The rows are changed with the table's own trigger off (an imported row never changes).
create function pg_temp.old_form(payload jsonb) returns text language plpgsql as $$
declare answer text;
begin
  set local session_replication_role = replica;
  update ehr.imported_patient_health_profiles set clinical_payload = payload
   where patient_id = 'a124b000-0000-4000-8000-000000000003';
  set local session_replication_role = origin;
  set local role hid_ehr_api_runtime;
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'direct-care', 'a124-own-0005');
  answer := pg_temp.own_words('a124b000-0000-4000-8000-000000000003');
  reset role;
  return answer;
end $$;
do $$
declare answer text;
begin
  answer := concat_ws(' | ', pg_temp.old_form('{"allergies": ["Septrin", null, "Groundnuts"]}'),
    pg_temp.old_form('{"allergies": []}'), pg_temp.old_form('{"allergies": null}'), pg_temp.old_form('{}'),
    pg_temp.old_form('{"allergies": {"drug": "Septrin"}}'), pg_temp.old_form('{"allergies": "Septrin"}'));
  if answer <> 'old: Septrin, Groundnuts | old: (none) | old: (none) | old: (none) | old: {"drug": "Septrin"} | old: Septrin' then
    raise exception '8g: %', answer;
  end if;
end $$;

-- 8h. The first save, with no allergies in it: the patient's own answer, and the old text is no longer read.
insert into ehr.patient_reported_health_profiles (patient_id, blood_group, updated_by_account_id)
values ('a124b000-0000-4000-8000-000000000003', 'O+', 'a124a000-0000-4000-8000-000000000006');
set local role hid_ehr_api_runtime;
do $$
declare answer text;
begin
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'direct-care', 'a124-own-0006');
  answer := pg_temp.own_words('a124b000-0000-4000-8000-000000000003');
  if answer <> 'saved: (none)' then raise exception '8h: after the first save: %', answer; end if;
end $$;
reset role;

-- 9. The staff record chat's read. Patient P starts anew here with allergies of every seriousness from both facilities, one
-- of them entered in error, and Q has one; the rows are written with the table's own triggers off, to give them their dates.
set local session_replication_role = replica;
delete from ehr.recorded_allergies where patient_id in ('a124b000-0000-4000-8000-000000000001', 'a124b000-0000-4000-8000-000000000002');
insert into ehr.recorded_allergies (patient_id, facility_id, created_by, created_by_membership_id, substance, reaction,
  severity, created_at, status, entered_in_error_by, entered_in_error_at, entered_in_error_reason)
select row.patient::uuid, row.facility::uuid, 'a124a000-0000-4000-8000-000000000001', row.membership::uuid, row.substance, row.reaction,
       row.severity, row.created_at::timestamptz, row.status,
       case row.status when 'active' then null else 'a124a000-0000-4000-8000-000000000001'::uuid end,
       case row.status when 'active' then null else clock_timestamp() end,
       case row.status when 'active' then null else 'Wrong patient' end
  from (values
    ('a124b000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000002', 'a124f000-0000-4000-8000-000000000001', 'Dust', null, 'mild', '2026-11-05 09:00+00', 'active'),
    ('a124b000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000002', 'a124f000-0000-4000-8000-000000000001', 'Penicillin', 'Throat closed', 'severe', '2026-11-01 09:00+00', 'active'),
    ('a124b000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000003', 'a124f000-0000-4000-8000-000000000002', 'Latex', null, 'severe', '2026-11-03 09:00+00', 'active'),
    ('a124b000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000003', 'a124f000-0000-4000-8000-000000000002', 'Eggs', null, 'moderate', '2026-11-06 09:00+00', 'active'),
    ('a124b000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000002', 'a124f000-0000-4000-8000-000000000001', 'Iodine', null, 'unknown', '2026-10-01 09:00+00', 'active'),
    ('a124b000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000002', 'a124f000-0000-4000-8000-000000000001', 'Aspirin', null, 'severe', '2026-11-07 09:00+00', 'entered_in_error'),
    ('a124b000-0000-4000-8000-000000000002', 'a124d000-0000-4000-8000-000000000002', 'a124f000-0000-4000-8000-000000000001', 'Quinine', null, 'severe', '2026-11-07 09:00+00', 'active')
  ) as row(patient, facility, membership, substance, reaction, severity, created_at, status);
set local session_replication_role = origin;
create function pg_temp.chat_list(patient uuid) returns text language sql as $$
  select coalesce(string_agg(format('%s %s %s', chat_substance, chat_severity, right(chat_facility_id::text, 1)), ', ' order by place)
    || ' of ' || max(chat_total), 'none')
    from (select *, row_number() over () as place from pg_temp.chat_allergies(patient)) listed;
$$;
set local role hid_ehr_api_runtime;
do $$
declare answer text;
begin
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'direct-care', 'a124-chat-0001');
  answer := pg_temp.chat_list('a124b000-0000-4000-8000-000000000001');
  if answer <> 'Latex severe 3, Penicillin severe 2, Iodine unknown 2, Eggs moderate 3, Dust mild 2 of 5' then
    raise exception '9a: the chart''s allergies, the most serious first, then the newest: %', answer;
  end if;
  if (select chat_reaction || ' ' || chat_row_version || ' ' || (chat_created_at at time zone 'UTC')::date
        from pg_temp.chat_allergies('a124b000-0000-4000-8000-000000000001') where chat_substance = 'Penicillin')
       is distinct from 'Throat closed 1 2026-11-01' then
    raise exception '9a: an allergy does not come with its reaction, version and date';
  end if;
  answer := pg_temp.chat_list('a124b000-0000-4000-8000-000000000002');
  if answer <> 'none' then raise exception '9b: a patient without access: %', answer; end if;
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'healthcare-operations', 'a124-chat-0002');
  answer := pg_temp.chat_list('a124b000-0000-4000-8000-000000000001');
  if answer <> 'none' then raise exception '9c: for another purpose: %', answer; end if;
  perform pg_temp.as_staff('staff:a124-nurse', 'a124f000-0000-4000-8000-000000000004',
    'a124d000-0000-4000-8000-000000000003', 'direct-care', 'a124-chat-0003');
  answer := pg_temp.chat_list('a124b000-0000-4000-8000-000000000001');
  if answer not like 'Latex severe 3, % of 5' then raise exception '9d: a nurse with read access at the other facility: %', answer; end if;
end $$;
reset role;
-- 9e. More than the read takes: 200 come, the severe ones among them though they are the oldest, and the count says 206.
set local session_replication_role = replica;
insert into ehr.recorded_allergies (patient_id, facility_id, created_by, created_by_membership_id, substance, severity, created_at)
select 'a124b000-0000-4000-8000-000000000001', 'a124d000-0000-4000-8000-000000000002', 'a124a000-0000-4000-8000-000000000001',
       'a124f000-0000-4000-8000-000000000001', 'Mild ' || n, 'mild', timestamptz '2026-11-10 09:00+00' + n * interval '1 minute'
  from generate_series(1, 201) n;
set local session_replication_role = origin;
set local role hid_ehr_api_runtime;
do $$
declare answer text;
begin
  perform pg_temp.as_staff('staff:a124-doctor', 'a124f000-0000-4000-8000-000000000001',
    'a124d000-0000-4000-8000-000000000002', 'direct-care', 'a124-chat-0004');
  select count(*) || ' ' || min(chat_total) || ' ' || max(chat_total) || ' ' || count(*) filter (where chat_severity <> 'mild') || ' '
      || bool_or(chat_substance = 'Mild 201') || ' ' || bool_or(chat_substance = 'Dust')
    into answer from pg_temp.chat_allergies('a124b000-0000-4000-8000-000000000001');
  if answer <> '200 206 206 4 true false' then raise exception '9e: a list longer than the read: %', answer; end if;
end $$;
reset role;

rollback;
