\set ON_ERROR_STOP on
-- Correcting the age on an outreach registration (0180): the correction is one
-- append-only row, which changes the age; every other change of a saved
-- registration, a bare change of its age included, is still refused.
-- Rollback-only. Fictional people, groups and places only.
--
-- Fixtures are inserted with session_replication_role = replica. Every case
-- then runs, with every trigger and RLS policy, as the production runtime role
-- under the session its service sets. Run it with a superuser as the tables'
-- owner and with an ordinary one, whom the forced row rules bind too: a refusal
-- that comes from another check under each is noted as 'refused'. Two sessions
-- at the same moment are in scripts/rehearse-outreach-ended-campaign.mjs, step 9.
-- Each case records its outcome and the suite fails at the end listing every
-- case whose outcome differs.
begin;

do $$
begin
  if to_regclass('outreach.registration_age_corrections') is null then
    raise exception 'a saved age cannot be corrected: 0180 is not applied';
  end if;
  if not has_table_privilege('hid_outreach_api_runtime', 'outreach.registration_age_corrections', 'SELECT')
     or not has_table_privilege('hid_outreach_api_runtime', 'outreach.registration_age_corrections', 'INSERT')
     or has_table_privilege('hid_outreach_api_runtime', 'outreach.registration_age_corrections', 'UPDATE')
     or has_any_column_privilege('hid_outreach_api_runtime', 'outreach.registration_age_corrections', 'UPDATE')
     or has_table_privilege('hid_outreach_api_runtime', 'outreach.registration_age_corrections', 'DELETE')
     or has_table_privilege('hid_identity_api_runtime', 'outreach.registration_age_corrections', 'SELECT')
     or has_table_privilege('hid_ehr_api_runtime', 'outreach.registration_age_corrections', 'SELECT')
     or not exists (select 1 from pg_class where oid = 'outreach.registration_age_corrections'::regclass
                     and relrowsecurity and relforcerowsecurity)
     or exists (select 1 from pg_roles role_row
                 cross join unnest(array['outreach.validate_registration_age_correction()',
                   'outreach.apply_registration_age_correction()', 'outreach.registration_case_age_corrections_redact()']) signature
                 where role_row.rolname like 'hid\_%\_runtime' and has_function_privilege(role_row.oid, signature, 'EXECUTE')) then
    raise exception 'the age correction objects are not as 0180 makes them';
  end if;
end $$;

create temporary table ac_cases (seq serial, name text primary key, expected text not null, actual text) on commit drop;
grant select, insert on ac_cases to public;
grant usage on sequence ac_cases_seq_seq to public;
create temporary table ac_ids (label text primary key, id uuid) on commit drop;
grant select on ac_ids to public;
create function pg_temp.id(wanted text) returns uuid language sql stable as $$
  select id from pg_temp.ac_ids where label = wanted $$;
grant execute on function pg_temp.id(text) to public;

-- 1. Fixtures. Groups G (organiser go, volunteers gv and gw), G2 (g2v) and the
-- suspended S (sv); a hospital H (nurse hn, community health worker hc, doctor
-- hd, who may not register anyone). gw is not in the campaign 'main'.
create temporary table ac_people (label text primary key, facility text, role_code text) on commit drop;
insert into ac_people values ('go', 'g', 'outreach_organiser'), ('gv', 'g', 'outreach_volunteer'),
  ('gw', 'g', 'outreach_volunteer'), ('g2v', 'g2', 'outreach_volunteer'), ('sv', 's', 'outreach_volunteer'),
  ('hn', 'h', 'nurse'), ('hc', 'h', 'community_health_worker'), ('hd', 'h', 'doctor');
insert into ac_ids select kind || ':' || label, gen_random_uuid() from ac_people cross join unnest(array['acct', 'staff', 'mem']) kind;
insert into ac_ids select kind || ':' || f, gen_random_uuid()
  from unnest(array['g', 'g2', 's', 'h']) f cross join unnest(array['org', 'fac', 'camp']) kind;
insert into ac_ids values ('acct:support', gen_random_uuid()), ('patient', gen_random_uuid());

set local session_replication_role = replica;
insert into identity.organizations (id, name, slug)
select pg_temp.id('org:' || f), 'Age Suite ' || f, 'age-suite-' || f from unnest(array['g', 'g2', 's', 'h']) f;
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select pg_temp.id('fac:' || f), pg_temp.id('org:' || f), 'Age Suite ' || f, 'AGE-SUITE-' || upper(f), 'Africa/Lagos', true, 'verified'
  from unnest(array['g', 'g2', 's', 'h']) f;
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.id('acct:' || label), 'synthetic:ac-' || label, 'ac-' || label || '@example.invalid', 'Person ' || label, 'active'
  from (select label from ac_people union all select 'support') person;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
select pg_temp.id('staff:' || label), pg_temp.id('acct:' || label), 'Person ' || label, 'ac-' || label || '@example.invalid',
       'verified', 'nurse', true from ac_people;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id, membership_role,
  app_role, is_primary, active)
select pg_temp.id('mem:' || label), pg_temp.id('staff:' || label), pg_temp.id('acct:' || label), pg_temp.id('org:' || facility),
       pg_temp.id('fac:' || facility), role_code, role_code, true, true from ac_people;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), pg_temp.id('acct:' || label), role_code, 'facility', pg_temp.id('mem:' || label),
       pg_temp.id('fac:' || facility), 'Synthetic age suite role' from ac_people
union all select gen_random_uuid(), pg_temp.id('acct:support'), 'platform_admin', 'platform', null, null, 'Synthetic age suite support role';
insert into identity.outreach_organisations (organization_id, facility_id, kind, display_name, organiser_account_id,
  contact_phone_lookup_hmac, contact_phone_ciphertext, contact_key_version, origin, terms_version, terms_accepted_at,
  status, suspended_by_account_id, suspended_at, suspension_reason)
select pg_temp.id('org:' || f), pg_temp.id('fac:' || f), 'group', 'Age Suite ' || f, pg_temp.id('acct:go'),
       encode(sha256(convert_to('phone-' || f, 'UTF8')), 'hex'), decode(repeat('ab', 32), 'hex'), 'k1', 'existing_account',
       '2026-11-01', clock_timestamp(), case when f = 's' then 'suspended' else 'active' end,
       case when f = 's' then pg_temp.id('acct:support') end, case when f = 's' then clock_timestamp() end,
       case when f = 's' then 'Synthetic suspension' end
  from unnest(array['g', 'g2', 's']) f;
insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services, status, starts_at)
select pg_temp.id('camp:' || f), pg_temp.id('fac:' || f), pg_temp.id('acct:' || creator), pg_temp.id('mem:' || creator),
       'Campaign ' || f, array['registration']::text[], 'active', clock_timestamp() - interval '9 days'
  from (values ('g', 'go'), ('g2', 'g2v'), ('s', 'sv')) campaign(f, creator);
insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id)
select pg_temp.id('camp:' || facility), pg_temp.id('fac:' || facility), pg_temp.id('mem:' || label),
       case label when 'go' then 'admin' else 'enumerator' end, pg_temp.id('acct:' || label), pg_temp.id('mem:' || label)
  from ac_people where label not in ('gw', 'hn', 'hc', 'hd');
-- Registrations: at G 'adult' (saved 20), 'child' (17), 'made' (30, a Health ID was made from it), 'gone' (already
-- redacted) and 'going' (redacted below); one at G2 and one at S; at H, without a campaign: 'ward' (no consent record),
-- 'field' (a community health worker's, with one) and 'linked' (linked to an existing patient).
create temporary table ac_registrations (label text primary key, facility text, by_whom text, age integer) on commit drop;
insert into ac_registrations values ('adult', 'g', 'gv', 20), ('child', 'g', 'gv', 17), ('made', 'g', 'gv', 30), ('gone', 'g', 'gv', 33),
  ('going', 'g', 'gv', 44), ('g2', 'g2', 'g2v', 20), ('s', 's', 'sv', 20), ('ward', 'h', 'hn', 20), ('field', 'h', 'hc', 20),
  ('linked', 'h', 'hn', 20);
insert into ac_ids select 'case:' || label, gen_random_uuid() from ac_registrations;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, source_system, status)
values (pg_temp.id('patient'), 'HID-AGESUXTE2', 'Funke', 'Example', 'Funke Example', 'hid-public-signup', 'active');
insert into outreach.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, local_command_id,
  temporary_patient_id, full_name, sex, age_years, phone, campaign_id, area, status, resolved_patient_id, resolution_kind,
  resolved_by_account_id, resolved_by_membership_id, resolution_reason, resolved_at, row_version)
select pg_temp.id('case:' || label), pg_temp.id('fac:' || facility), pg_temp.id('acct:' || by_whom), pg_temp.id('mem:' || by_whom),
       gen_random_uuid(), 'tmp_' || pg_temp.id('case:' || label), case label when 'gone' then '[redacted]' else 'Bola Example ' || label end,
       'female', age, case when label <> 'gone' then '+2348000000001' end,
       case when facility <> 'h' then pg_temp.id('camp:' || facility) end, 'Ikeja',
       case label when 'linked' then 'identity_resolved' else 'identity_resolution_pending' end,
       case label when 'linked' then pg_temp.id('patient') end, case label when 'linked' then 'linked_existing' end,
       case label when 'linked' then pg_temp.id('acct:hn') end, case label when 'linked' then pg_temp.id('mem:hn') end,
       case label when 'linked' then 'Synthetic link of a person' end, case label when 'linked' then clock_timestamp() end,
       case when label in ('linked', 'gone') then 2 else 1 end
  from ac_registrations;
insert into outreach.patient_mappings (registration_case_id, facility_id, temporary_patient_id, canonical_patient_id,
  resolution_kind, resolved_by_account_id, resolved_by_membership_id, reason)
select id, facility_id, temporary_patient_id, resolved_patient_id, 'linked_existing', resolved_by_account_id,
       resolved_by_membership_id, resolution_reason from outreach.registration_cases where id = pg_temp.id('case:linked');
insert into outreach.registration_consents (registration_case_id, facility_id, consent_text_version, language, method, guardian_name,
  captured_by_account_id, captured_by_membership_id)
select pg_temp.id('case:' || label), pg_temp.id('fac:' || facility), 'notice-2026-11-01', 'yo', 'verbal_read_aloud',
       case when age < 18 then 'Ngozi Example' end, pg_temp.id('acct:' || by_whom), pg_temp.id('mem:' || by_whom)
  from ac_registrations where label not in ('ward', 'linked');
insert into outreach.registration_redactions (registration_case_id, facility_id, campaign_id, kind, reason,
  requested_by_account_id, correlation_id)
values (pg_temp.id('case:gone'), pg_temp.id('fac:g'), pg_temp.id('camp:g'), 'request', 'Synthetic redaction',
  pg_temp.id('acct:support'), 'age-suite');
insert into identity.outreach_registration_health_ids (registration_case_id, facility_id, patient_id, hid_code, created_via,
  created_by_account_id, created_by_membership_id)
values (pg_temp.id('case:made'), pg_temp.id('fac:g'), pg_temp.id('patient'), 'HID-AGESUXTE2', 'unclaimed',
  pg_temp.id('acct:gv'), pg_temp.id('mem:gv'));
set local session_replication_role = origin;

-- Runs a statement as run_role with the session a service sets; kept only when asked.
create function pg_temp.ac_try(run_role text, who text, statement text, keep boolean, kind text) returns text language plpgsql as $$
declare outcome text; affected bigint;
begin
  perform set_config('app.actor_subject', 'synthetic:ac-' || who, true),
          set_config('app.facility_id', coalesce(pg_temp.id('fac:' || (select facility from pg_temp.ac_people where label = who))::text, ''), true),
          set_config('app.membership_id', coalesce(pg_temp.id('mem:' || who)::text, ''), true),
          set_config('app.correlation_id', 'age-suite', true),
          set_config('app.purpose_of_use', case who when 'support' then 'healthcare-operations' else 'direct-care' end, true);
  execute format('set local role %I', run_role);
  begin
    if kind = 'query' then
      execute format('select coalesce(string_agg(row_text::text, %L), %L) from (%s) answered(row_text)', ' | ', 'none', statement)
        into outcome;
    else
      execute statement;
      get diagnostics affected = row_count;
      set constraints all immediate;
      set constraints all deferred;
      outcome := 'rows ' || affected;
    end if;
    if not keep then raise exception using errcode = 'P0001', message = 'age-suite: undo'; end if;
  exception when others then
    if sqlerrm <> 'age-suite: undo' then outcome := sqlstate || ': ' || sqlerrm; end if;
  end;
  reset role;
  return outcome;
end $$;
create function pg_temp.note(case_name text, expected text, actual text) returns void language sql as $$
  insert into pg_temp.ac_cases (name, expected, actual) values (case_name, expected, actual) $$;
create function pg_temp.ac_case(case_name text, expected text, who text, statement text, keep boolean default false,
  kind text default 'count') returns void language sql as $$
  select pg_temp.note(case_name, expected, case when expected = 'refused' and outcome ~ '^(42501|23514):' then 'refused' else outcome end)
    from pg_temp.ac_try('hid_outreach_api_runtime', who, statement, keep, kind) outcome $$;
-- The one statement outreach-api sends for a correction.
create function pg_temp.correct(registration text, was integer, becomes integer, who text, guardian text default null,
  key text default 'age-suite-key-0000001') returns text language sql stable as $$
  select format('insert into outreach.registration_age_corrections (registration_case_id, facility_id, previous_age_years, '
    || 'new_age_years, guardian_name, corrected_by_account_id, corrected_by_membership_id, idempotency_key, request_sha256) '
    || 'values (%L, %L, %s, %s, %L, %L, %L, %L, %L)', pg_temp.id('case:' || registration),
    pg_temp.id('fac:' || (select facility from pg_temp.ac_people where label = who)), was, becomes, guardian,
    pg_temp.id('acct:' || who), pg_temp.id('mem:' || who), key, repeat('a', 64)) $$;
create function pg_temp.set_case(registration text, changes text) returns text language sql stable as $$
  select format('update outreach.registration_cases set %s where id = %L', changes, pg_temp.id('case:' || registration)) $$;
-- Everything of a registration that a correction must leave alone.
create function pg_temp.rest(registration text) returns text language sql stable as $$
  select md5((to_jsonb(case_row) - array['age_years', 'row_version', 'updated_at'])::text)
    from outreach.registration_cases case_row where case_row.id = pg_temp.id('case:' || registration) $$;
create function pg_temp.age_of(registration text) returns text language sql stable as $$
  select age_years || ' v' || row_version from outreach.registration_cases where id = pg_temp.id('case:' || registration) $$;
create temporary table ac_before as select label, pg_temp.rest(label) as rest from ac_registrations;

-- 2. A correction, by a volunteer of the campaign.
select pg_temp.ac_case('1a a volunteer corrects 20 to 63', 'rows 1', 'gv', pg_temp.correct('adult', 20, 63, 'gv'), true);
select pg_temp.note('1b the age and the version changed', '63 v2', pg_temp.age_of('adult'));
select pg_temp.note('1c nothing else of the registration did', 'true', (rest = pg_temp.rest('adult'))::text) from ac_before where label = 'adult';
select pg_temp.note('1d the row says what, who and when', '2 20>63 - true true true', (select registration_version || ' ' || previous_age_years || '>'
    || new_age_years || ' ' || coalesce(guardian_name, '-') || ' ' || (corrected_by_account_id = pg_temp.id('acct:gv')) || ' '
    || (corrected_by_membership_id = pg_temp.id('mem:gv')) || ' ' || (corrected_at between now() and clock_timestamp())
  from outreach.registration_age_corrections where registration_case_id = pg_temp.id('case:adult')));
select pg_temp.ac_case('1e the organiser corrects it again, naming a version and a time', 'rows 1', 'go',
  replace(replace(pg_temp.correct('adult', 63, 64, 'go', null, 'age-suite-key-0000002'), 'request_sha256)',
    'request_sha256, registration_version, corrected_at)'), repeat('a', 64) || ''')', repeat('a', 64) || ''', 99, ''2020-01-01'')'), true);
select pg_temp.note('1f both corrections are kept, with the version and the time as they are', '2 20>63 true / 3 63>64 true', (select string_agg(registration_version
    || ' ' || previous_age_years || '>' || new_age_years || ' ' || (corrected_at >= now()), ' / ' order by registration_version)
  from outreach.registration_age_corrections where registration_case_id = pg_temp.id('case:adult')));
select pg_temp.ac_case('1g a volunteer of the campaign reads them', '2', 'gv', 'select count(*) from outreach.registration_age_corrections', kind => 'query');
select pg_temp.ac_case('1h the same key again', '23505: duplicate key value violates unique constraint "registration_age_corrections_key_uq"', 'gv',
  pg_temp.correct('adult', 64, 65, 'gv'));

-- 3. Every other overwrite is refused as before.
select pg_temp.ac_case('2a a bare change of the age', '55000: Outreach registration history cannot be overwritten', 'gv',
  pg_temp.set_case('adult', 'age_years = 65, row_version = row_version + 1'));
select pg_temp.ac_case('2b also without the version', '55000: Outreach registration history cannot be overwritten', 'gv',
  pg_temp.set_case('adult', 'age_years = 65'));
select pg_temp.ac_case('2c nor back to an age an earlier correction names', '55000: Outreach registration history cannot be overwritten', 'gv',
  pg_temp.set_case('adult', 'age_years = 63, row_version = 2'));
select pg_temp.ac_case('2d the name', '55000: Outreach registration history cannot be overwritten', 'gv',
  pg_temp.set_case('adult', 'full_name = ''Another Example'', row_version = row_version + 1'));
select pg_temp.ac_case('2e the phone', '55000: Outreach registration history cannot be overwritten', 'gv',
  pg_temp.set_case('adult', 'phone = null, row_version = row_version + 1'));
select pg_temp.ac_case('2f the sex', '55000: Outreach registration history cannot be overwritten', 'gv',
  pg_temp.set_case('adult', 'sex = ''male'', row_version = row_version + 1'));
select pg_temp.ac_case('2g the same age is no correction', '23514: new row for relation "registration_age_corrections" violates check constraint "registration_age_corrections_change_ck"',
  'gv', pg_temp.correct('adult', 64, 64, 'gv', null, 'age-suite-key-0000004'));
select pg_temp.ac_case('2h an age over 130', '23514: new row for relation "registration_age_corrections" violates check constraint "registration_age_corrections_new_age_years_check"',
  'gv', pg_temp.correct('adult', 64, 131, 'gv', null, 'age-suite-key-0000004'));
select pg_temp.ac_case('2i a saved age that is not the one named', '23514: OUTREACH_AGE_CHANGED', 'gv',
  pg_temp.correct('adult', 20, 65, 'gv', null, 'age-suite-key-0000004'));
-- With rows that are there but made no correction, the registration's own check still compares every part of them.
set local session_replication_role = replica;
insert into outreach.registration_age_corrections (registration_case_id, registration_version, facility_id, previous_age_years,
  new_age_years, corrected_by_account_id, corrected_by_membership_id, idempotency_key, request_sha256)
values
  (pg_temp.id('case:child'), 2, pg_temp.id('fac:g'), 17, 71, pg_temp.id('acct:gv'), pg_temp.id('mem:gv'), 'age-suite-key-planted1', repeat('b', 64)),
  (pg_temp.id('case:child'), 5, pg_temp.id('fac:g'), 17, 80, pg_temp.id('acct:gv'), pg_temp.id('mem:gv'), 'age-suite-key-planted2', repeat('b', 64));
set local session_replication_role = origin;
select pg_temp.ac_case('2j with such a row: exactly that change passes', 'rows 1', 'gv', pg_temp.set_case('child', 'age_years = 71, row_version = 2'));
select pg_temp.ac_case('2k another age does not', '55000: Outreach registration history cannot be overwritten', 'gv',
  pg_temp.set_case('child', 'age_years = 72, row_version = 2'));
select pg_temp.ac_case('2l nor the name along with it', '55000: Outreach registration history cannot be overwritten', 'gv',
  pg_temp.set_case('child', 'age_years = 71, row_version = 2, full_name = ''Another Example'''));
select pg_temp.ac_case('2m nor the same change by someone else', '55000: Outreach registration history cannot be overwritten', 'go',
  pg_temp.set_case('child', 'age_years = 71, row_version = 2'));
select pg_temp.ac_case('2n nor a change whose row is for another version', '55000: Outreach registration history cannot be overwritten', 'gv',
  pg_temp.set_case('child', 'age_years = 80, row_version = 2'));
set local session_replication_role = replica;
delete from outreach.registration_age_corrections where registration_case_id = pg_temp.id('case:child');
set local session_replication_role = origin;

-- 4. Under 18.
select pg_temp.ac_case('3a from 18 or over to under 18 without a parent''s name', '23514: OUTREACH_GUARDIAN_REQUIRED', 'gv',
  pg_temp.correct('adult', 64, 6, 'gv', null, 'age-suite-key-0000005'));
select pg_temp.ac_case('3b with one', 'rows 1', 'gv', pg_temp.correct('adult', 64, 6, 'gv', 'Ngozi Example', 'age-suite-key-0000005'));
select pg_temp.ac_case('3c to exactly 18 needs none', 'rows 1', 'gv', pg_temp.correct('adult', 64, 18, 'gv', null, 'age-suite-key-0000005'));
select pg_temp.ac_case('3d a child''s age, whose parent agreed at registration', 'rows 1', 'gv', pg_temp.correct('child', 17, 7, 'gv', null, 'age-suite-key-0000005'));
select pg_temp.ac_case('3e a child''s age to an adult''s', 'rows 1', 'gv', pg_temp.correct('child', 17, 71, 'gv', null, 'age-suite-key-0000005'));
select pg_temp.ac_case('3f a hospital''s registration without a consent record needs none', 'rows 1', 'hn', pg_temp.correct('ward', 20, 6, 'hn'));
select pg_temp.ac_case('3g a community health worker''s does', '23514: OUTREACH_GUARDIAN_REQUIRED', 'hc', pg_temp.correct('field', 20, 6, 'hc'));
select pg_temp.ac_case('3h and is corrected with it', 'rows 1', 'hc', pg_temp.correct('field', 20, 6, 'hc', 'Ngozi Example'));
select pg_temp.ac_case('3i also when a Health ID was made without an email (the others: outreach-health-id-under-18)', 'rows 1', 'gv',
  pg_temp.correct('made', 30, 13, 'gv', 'Ngozi Example', 'age-suite-key-0000005'));
select pg_temp.ac_case('3j to 18 or over it is corrected', 'rows 1', 'gv', pg_temp.correct('made', 30, 31, 'gv', null, 'age-suite-key-0000005'));

-- 5. Who: as the health checks.
select pg_temp.ac_case('4a a volunteer outside the campaign', 'refused', 'gw', pg_temp.correct('child', 17, 16, 'gw'));
select pg_temp.ac_case('4b and reads no correction', '0', 'gw', 'select count(*) from outreach.registration_age_corrections', kind => 'query');
select pg_temp.ac_case('4c another group''s volunteer', '23514: OUTREACH_REGISTRATION_NOT_FOUND', 'g2v', pg_temp.correct('child', 17, 16, 'g2v'));
select pg_temp.ac_case('4d naming the first group''s facility', '23514: OUTREACH_REGISTRATION_NOT_FOUND', 'g2v',
  replace(pg_temp.correct('child', 17, 16, 'g2v'), pg_temp.id('fac:g2')::text, pg_temp.id('fac:g')::text));
select pg_temp.ac_case('4e a doctor, who registers nobody', 'refused', 'hd', pg_temp.correct('ward', 20, 21, 'hd'));
select pg_temp.ac_case('4f in another person''s name', '42501: OUTREACH_AGE_ACTOR_MISMATCH', 'gv',
  replace(pg_temp.correct('child', 17, 16, 'gv'), pg_temp.id('acct:gv')::text, pg_temp.id('acct:go')::text));
select pg_temp.ac_case('4g a suspended group', '55000: OUTREACH_ORGANISER_SUSPENDED', 'sv', pg_temp.correct('s', 20, 63, 'sv'));
select pg_temp.ac_case('4h a redacted registration', '55000: OUTREACH_REGISTRATION_REDACTED', 'gv', pg_temp.correct('gone', 33, 34, 'gv'));
select pg_temp.ac_case('4i a registration linked to a patient is corrected', 'rows 1', 'hn', pg_temp.correct('linked', 20, 63, 'hn'));
select pg_temp.note('4j none of that changed an age', '64 v3 / 17 v1 / 30 v1 / 33 v2 / 20 v1 / 20 v1 / 20 v1 / 20 v1 / 20 v2',
  (select string_agg(pg_temp.age_of(label), ' / ' order by n)
     from unnest(array['adult', 'child', 'made', 'gone', 'g2', 's', 'ward', 'field', 'linked']) with ordinality wanted(label, n)));

-- 6. Append-only, for the runtime and for the tables' owner.
select pg_temp.ac_case('5a the service cannot change a correction', '42501: permission denied for table registration_age_corrections', 'gv',
  'update outreach.registration_age_corrections set new_age_years = 1');
select pg_temp.ac_case('5b nor delete one', '42501: permission denied for table registration_age_corrections', 'gv', 'delete from outreach.registration_age_corrections');
select pg_temp.note('5c nor can the owner (the trigger, or no row for an owner the row rules bind)', 'true true',
  (select string_agg((pg_temp.ac_try(owner_name, 'gv', statement, false, 'count') in ('55000: OUTREACH_AGE_CORRECTION_IMMUTABLE', 'rows 0'))::text, ' ')
     from (select pg_get_userbyid(relowner)::text from pg_class where oid = 'outreach.registration_age_corrections'::regclass) owned(owner_name)
     cross join unnest(array['update outreach.registration_age_corrections set new_age_years = 1', 'delete from outreach.registration_age_corrections']) statement));

-- 7. Support redacts a registration: the guardian's name and the request hash go, the ages stay.
select pg_temp.ac_case('6a a correction with a parent''s name', 'rows 1', 'gv', pg_temp.correct('going', 44, 4, 'gv', 'Ngozi Example', 'age-suite-key-0000006'), true);
select pg_temp.ac_case('6b and one after it without', 'rows 1', 'gv', pg_temp.correct('going', 4, 14, 'gv', null, 'age-suite-key-0000007'), true);
select pg_temp.note('6c support redacts it', 'redacted', pg_temp.ac_try('hid_identity_api_runtime', 'support',
  format('select identity.admin_redact_outreach_registration(%L, %L)', pg_temp.id('case:going'), 'The person asked for it'), true, 'query'));
select pg_temp.note('6d the name is gone from both records', '[redacted] - / 2 zeroed / 44>4 4>14', (select string_agg(coalesce(guardian_name, '-'), ' ' order by registration_version)
    || ' / ' || count(*) filter (where request_sha256 = repeat('0', 64)) || ' zeroed / ' || string_agg(previous_age_years || '>' || new_age_years, ' ' order by registration_version)
  from outreach.registration_age_corrections where registration_case_id = pg_temp.id('case:going')));
select pg_temp.note('6e only that registration''s', '0', (select count(*)::text from outreach.registration_age_corrections
  where registration_case_id <> pg_temp.id('case:going') and request_sha256 = repeat('0', 64)));
select pg_temp.ac_case('6f and it is corrected no more', '55000: OUTREACH_REGISTRATION_REDACTED', 'gv', pg_temp.correct('going', 14, 15, 'gv', null, 'age-suite-key-0000008'));

-- 8. Result.
do $$
declare failed text;
begin
  select string_agg(format('%s: expected [%s] got [%s]', name, expected, coalesce(actual, 'null')), E'\n' order by seq)
    into failed from pg_temp.ac_cases where actual is distinct from expected;
  if failed is not null then
    raise exception E'Outreach age correction suite failed:\n%', failed;
  end if;
  raise notice 'Outreach age correction suite: % cases passed', (select count(*) from pg_temp.ac_cases);
end $$;

rollback;
