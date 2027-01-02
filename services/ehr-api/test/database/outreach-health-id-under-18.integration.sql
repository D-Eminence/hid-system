\set ON_ERROR_STOP on
-- A Health ID made at an outreach for a person under 18 (0181): without an email
-- and without a claim code, with the parent's or guardian's name on the
-- registration; the recorded age and the day of registration, which a correction
-- of the age (0180) changes with it; what a correction may do once a Health ID is
-- there; a redaction, the yearly sweep and the counts.
-- Rollback-only. Fictional people, groups and places only.
--
-- Fixtures are inserted with session_replication_role = replica. Every case then
-- runs, with every trigger and RLS policy, as the production runtime role under
-- the session its service sets. Run it with a superuser as the tables' owner and
-- with an ordinary one, whom the forced row rules bind too. Two sessions at the
-- same moment are in scripts/rehearse-outreach-ended-campaign.mjs, step 10.
-- Each case records its outcome and the suite fails at the end listing every case
-- whose outcome differs.
begin;

do $$
begin
  if to_regclass('identity.outreach_health_id_ages') is null then
    raise exception 'a Health ID cannot be made under 18: 0181 is not applied';
  end if;
  if not has_function_privilege('hid_identity_api_runtime', 'identity.outreach_health_id_create_under_18(uuid,text)', 'EXECUTE')
     or not has_function_privilege('hid_identity_api_runtime', 'identity.outreach_recorded_age(uuid)', 'EXECUTE')
     or not exists (select 1 from pg_class where oid = 'identity.outreach_health_id_ages'::regclass
                     and relrowsecurity and relforcerowsecurity)
     or exists (select 1 from pg_roles role_row
                 where role_row.rolname like 'hid\_%\_runtime' and not role_row.rolsuper
                   and has_table_privilege(role_row.oid, 'identity.outreach_health_id_ages', 'SELECT,INSERT,UPDATE,DELETE'))
     or exists (select 1 from unnest(array['hid_outreach_api_runtime', 'hid_ehr_api_runtime', 'hid_lab_api_runtime', 'hid_pharmacy_api_runtime']) other
                 cross join unnest(array['identity.outreach_health_id_create_under_18(uuid,text)', 'identity.outreach_recorded_age(uuid)']) signature
                 where has_function_privilege(other, signature, 'EXECUTE'))
     or exists (select 1 from pg_roles role_row
                 cross join unnest(array['identity.outreach_health_id_age_corrected()', 'identity.outreach_health_id_age_redacted_case()']) signature
                 where role_row.rolname like 'hid\_%\_runtime' and has_function_privilege(role_row.oid, signature, 'EXECUTE')) then
    raise exception 'the objects of a Health ID under 18 are not as 0181 makes them';
  end if;
end $$;

create temporary table uc_cases (seq serial, name text primary key, expected text not null, actual text) on commit drop;
grant select, insert on uc_cases to public;
grant usage on sequence uc_cases_seq_seq to public;
create temporary table uc_ids (label text primary key, id uuid) on commit drop;
grant select on uc_ids to public;
create function pg_temp.id(wanted text) returns uuid language sql stable as $$
  select id from pg_temp.uc_ids where label = wanted $$;
grant execute on function pg_temp.id(text) to public;

-- 1. Fixtures. Group G (organiser go, volunteers gv and gw; gw is in no campaign), group G2 (g2v), the suspended S
-- (sv) and a hospital H (doctor hd, nurse hn). 'main' of G runs; 'old' closed 400 days ago.
create temporary table uc_people (label text primary key, facility text, role_code text) on commit drop;
insert into uc_people values ('go', 'g', 'outreach_organiser'), ('gv', 'g', 'outreach_volunteer'), ('gw', 'g', 'outreach_volunteer'),
  ('g2v', 'g2', 'outreach_volunteer'), ('sv', 's', 'outreach_volunteer'), ('hd', 'h', 'doctor'), ('hn', 'h', 'nurse');
insert into uc_ids select kind || ':' || label, gen_random_uuid() from uc_people cross join unnest(array['acct', 'staff', 'mem']) kind;
insert into uc_ids select kind || ':' || f, gen_random_uuid()
  from unnest(array['g', 'g2', 's', 'h']) f cross join unnest(array['org', 'fac', 'camp']) kind;
insert into uc_ids values ('acct:support', gen_random_uuid()), ('camp:old', gen_random_uuid()), ('patient:parent', gen_random_uuid()),
  ('patient:emailed', gen_random_uuid()), ('acct:emailed', gen_random_uuid()), ('challenge:emailed', gen_random_uuid()),
  ('patient:dob', gen_random_uuid());

set local session_replication_role = replica;
insert into identity.organizations (id, name, slug)
select pg_temp.id('org:' || f), 'Under 18 Suite ' || f, 'under18-suite-' || f from unnest(array['g', 'g2', 's', 'h']) f;
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select pg_temp.id('fac:' || f), pg_temp.id('org:' || f), 'Under 18 Suite ' || f, 'U18-SUITE-' || upper(f), 'Africa/Lagos', true, 'verified'
  from unnest(array['g', 'g2', 's', 'h']) f;
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.id('acct:' || label), 'synthetic:uc-' || label, 'uc-' || label || '@example.invalid', 'Person ' || label, 'active'
  from (select label from uc_people union all select 'support') person;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
select pg_temp.id('staff:' || label), pg_temp.id('acct:' || label), 'Person ' || label, 'uc-' || label || '@example.invalid',
       'verified', 'nurse', true from uc_people;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id, membership_role,
  app_role, is_primary, active)
select pg_temp.id('mem:' || label), pg_temp.id('staff:' || label), pg_temp.id('acct:' || label), pg_temp.id('org:' || facility),
       pg_temp.id('fac:' || facility), role_code, role_code, true, true from uc_people;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), pg_temp.id('acct:' || label), role_code, 'facility', pg_temp.id('mem:' || label),
       pg_temp.id('fac:' || facility), 'Synthetic under-18 suite role' from uc_people
union all select gen_random_uuid(), pg_temp.id('acct:support'), 'platform_admin', 'platform', null, null, 'Synthetic under-18 suite support role';
insert into identity.outreach_organisations (organization_id, facility_id, kind, display_name, organiser_account_id,
  contact_phone_lookup_hmac, contact_phone_ciphertext, contact_key_version, origin, terms_version, terms_accepted_at,
  status, suspended_by_account_id, suspended_at, suspension_reason)
select pg_temp.id('org:' || f), pg_temp.id('fac:' || f), 'group', 'Under 18 Suite ' || f, pg_temp.id('acct:go'),
       encode(sha256(convert_to('u18-phone-' || f, 'UTF8')), 'hex'), decode(repeat('ab', 32), 'hex'), 'k1', 'existing_account',
       '2026-11-01', clock_timestamp(), case when f = 's' then 'suspended' else 'active' end,
       case when f = 's' then pg_temp.id('acct:support') end, case when f = 's' then clock_timestamp() end,
       case when f = 's' then 'Synthetic suspension' end
  from unnest(array['g', 'g2', 's']) f;
insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services, status,
  starts_at, updated_at, closed_at)
select pg_temp.id('camp:' || campaign), pg_temp.id('fac:' || f), pg_temp.id('acct:' || creator), pg_temp.id('mem:' || creator),
       'Campaign ' || campaign, array['registration']::text[], case campaign when 'old' then 'closed' else 'active' end,
       clock_timestamp() - case campaign when 'old' then interval '500 days' else interval '9 days' end, clock_timestamp(),
       case campaign when 'old' then clock_timestamp() - interval '400 days' end
  from (values ('g', 'g', 'go'), ('old', 'g', 'go'), ('g2', 'g2', 'g2v'), ('s', 's', 'sv')) made(campaign, f, creator);
insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id)
select pg_temp.id('camp:' || campaign), pg_temp.id('fac:' || facility), pg_temp.id('mem:' || label),
       case label when 'go' then 'admin' else 'enumerator' end, pg_temp.id('acct:' || label), pg_temp.id('mem:' || label)
  from (select facility as campaign, facility, label from uc_people where label not in ('gw', 'hd', 'hn')
        union all select 'old', 'g', 'go') places;
-- Registrations, all by the parent's phone but 'nophone'. The parent 'Ngozi Example' already has a Health ID with it.
create temporary table uc_registrations (label text primary key, facility text, by_whom text, campaign text, full_name text, sex text,
  age integer, phone text, guardian text) on commit drop;
insert into uc_registrations values
  ('child', 'g', 'gv', 'g', 'Ada Example', 'female', 6, '+2348000000001', 'Ngozi Example'),
  ('brother', 'g', 'gv', 'g', 'Bayo Example', 'male', 9, '+2348000000001', 'Ngozi Example'),
  ('sister', 'g', 'gv', 'g', 'Sade Example', 'female', 17, '+2348000000001', 'Ngozi Example'),
  ('again', 'g', 'gv', 'g', '  ada   EXAMPLE ', 'female', 6, '+2348000000009', 'Ngozi Example'),
  ('nophone', 'g', 'gv', 'g', 'Ada Example', 'male', 0, null, 'Ngozi Example'),
  ('unnamed', 'g', 'gv', 'g', 'Uche Example', 'male', 15, '+2348000000001', null),
  ('blank', 'g', 'gv', 'g', E'\x01', 'male', 4, null, 'Ngozi Example'),
  ('typed', 'g', 'gv', 'g', 'Tola Example', 'female', 30, '+2348000000001', null),
  ('adult', 'g', 'gv', 'g', 'Femi Example', 'male', 30, null, null),
  ('emailed', 'g', 'gv', 'g', 'Emeka Example', 'male', 30, null, null),
  ('coded', 'g', 'gv', 'g', 'Chidi Example', 'male', 30, null, null),
  ('gone', 'g', 'gv', 'g', '[redacted]', 'male', 5, null, 'Ngozi Example'),
  ('going', 'g', 'gv', 'g', 'Goke Example', 'male', 5, '+2348000000001', 'Ngozi Example'),
  ('old', 'g', 'go', 'old', 'Olu Example', 'male', 7, '+2348000000001', 'Ngozi Example'),
  ('old2', 'g', 'go', 'old', 'Ore Example', 'male', 7, '+2348000000001', 'Ngozi Example'),
  ('g2', 'g2', 'g2v', 'g2', 'Gbemi Example', 'female', 8, null, 'Ngozi Example'),
  ('s', 's', 'sv', 's', 'Simi Example', 'female', 8, null, 'Ngozi Example'),
  ('ward', 'h', 'hn', null, 'Wale Example', 'male', 8, null, 'Ngozi Example');
insert into uc_ids select 'case:' || label, gen_random_uuid() from uc_registrations;
-- Registered at 23:30 UTC on 1 November, which is 2 November in Lagos.
insert into outreach.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, local_command_id,
  temporary_patient_id, full_name, sex, age_years, phone, campaign_id, area, status, row_version, created_at)
select pg_temp.id('case:' || label), pg_temp.id('fac:' || facility), pg_temp.id('acct:' || by_whom), pg_temp.id('mem:' || by_whom),
       gen_random_uuid(), 'tmp_' || pg_temp.id('case:' || label), full_name, sex, age, phone, pg_temp.id('camp:' || campaign), 'Ikeja',
       'identity_resolution_pending', case label when 'gone' then 2 else 1 end, '2026-11-01 23:30:00+00'
  from uc_registrations;
insert into outreach.registration_consents (registration_case_id, facility_id, consent_text_version, language, method, guardian_name,
  captured_by_account_id, captured_by_membership_id)
select pg_temp.id('case:' || label), pg_temp.id('fac:' || facility), 'notice-2026-11-01', 'yo',
       case when guardian is null then 'verbal_read_aloud' else 'guardian' end, guardian, pg_temp.id('acct:' || by_whom), pg_temp.id('mem:' || by_whom)
  from uc_registrations;
insert into outreach.registration_redactions (registration_case_id, facility_id, campaign_id, kind, reason,
  requested_by_account_id, correlation_id)
values (pg_temp.id('case:gone'), pg_temp.id('fac:g'), pg_temp.id('camp:g'), 'request', 'Synthetic redaction',
  pg_temp.id('acct:support'), 'under-18-suite');
-- The parent, who signs in with that phone; and a Health ID made by email.
insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, phone_e164_ciphertext, phone_lookup_hmac,
  contact_key_version, source_system, status, dob)
values (pg_temp.id('patient:parent'), 'HID-PARENT23', 'Ngozi', 'Example', 'Ngozi Example', 'female', decode(repeat('ef', 40), 'hex'),
  repeat('1', 64), 'contact-v1', 'hid-public-signup', 'active', null),
  (pg_temp.id('patient:emailed'), 'HID-EMAXLED2', 'Emeka', 'Example', 'Emeka Example', 'male', null, null, null,
   'hid-outreach-health-id', 'active', null),
  (pg_temp.id('patient:dob'), 'HID-WXTHDXB2', 'Dele', 'Example', 'Dele Example', 'male', null, null, null,
   'hid-public-signup', 'active', '1990-01-01');
insert into identity.outreach_registration_health_ids (registration_case_id, facility_id, patient_id, account_id, hid_code, challenge_id,
  created_via, created_by_account_id, created_by_membership_id)
values (pg_temp.id('case:emailed'), pg_temp.id('fac:g'), pg_temp.id('patient:emailed'), pg_temp.id('acct:emailed'), 'HID-EMAXLED2',
  pg_temp.id('challenge:emailed'), 'email', pg_temp.id('acct:gv'), pg_temp.id('mem:gv'));
set local session_replication_role = origin;

-- Runs a statement as run_role with the session a service sets; kept only when asked.
create function pg_temp.uc_try(run_role text, who text, statement text, keep boolean, kind text) returns text language plpgsql as $$
declare outcome text; affected bigint;
begin
  perform set_config('app.actor_subject', case who when 'sweeper' then 'system:auth' when 'nobody' then '' else 'synthetic:uc-' || who end, true),
          set_config('app.facility_id', coalesce(pg_temp.id('fac:' || (select facility from pg_temp.uc_people where label = who))::text, ''), true),
          set_config('app.membership_id', coalesce(pg_temp.id('mem:' || who)::text, ''), true),
          set_config('app.correlation_id', 'under-18-suite', true),
          set_config('app.purpose_of_use', case when who in ('support', 'sweeper') then 'healthcare-operations' else 'direct-care' end, true);
  execute format('set local role %I', run_role);
  begin
    if kind = 'query' then
      execute format('select coalesce(string_agg(row_text::text, %L), %L) from (%s) answered(row_text)', ' | ', 'none', statement)
        into outcome;
    else
      execute statement;
      get diagnostics affected = row_count;
      outcome := 'rows ' || affected;
    end if;
    set constraints all immediate;
    set constraints all deferred;
    if not keep then raise exception using errcode = 'P0001', message = 'under-18-suite: undo'; end if;
  exception when others then
    if sqlerrm <> 'under-18-suite: undo' then outcome := sqlstate || ': ' || sqlerrm; end if;
  end;
  reset role;
  return outcome;
end $$;
create function pg_temp.note(case_name text, expected text, actual text) returns void language sql as $$
  insert into pg_temp.uc_cases (name, expected, actual) values (case_name, expected, actual) $$;
-- As Identity's runtime (makes Health IDs) and as Outreach's (corrects ages, reads registrations).
create function pg_temp.identity_case(case_name text, expected text, who text, statement text, keep boolean default false)
returns void language sql as $$
  select pg_temp.note(case_name, expected, pg_temp.uc_try('hid_identity_api_runtime', who, statement, keep, 'query')) $$;
create function pg_temp.outreach_case(case_name text, expected text, who text, statement text, keep boolean default false,
  kind text default 'count') returns void language sql as $$
  select pg_temp.note(case_name, expected, pg_temp.uc_try('hid_outreach_api_runtime', who, statement, keep, kind)) $$;
create function pg_temp.make(registration text, hid text) returns text language sql stable as $$
  select format('select hid_code from identity.outreach_health_id_create_under_18(%L, %L)', pg_temp.id('case:' || registration), hid) $$;
-- 0120's command, for a person without a phone.
create function pg_temp.make_adult(registration text, hid text) returns text language sql stable as $$
  select format('select hid_code from identity.outreach_health_id_create_unclaimed(%L, %L, null, null, null, %L, ''claim-v1'', ''otp-v1'')',
    pg_temp.id('case:' || registration), hid, encode(sha256(convert_to(hid, 'UTF8')), 'hex')) $$;
create function pg_temp.start_email(registration text) returns text language sql stable as $$
  select format('select count(*) from identity.outreach_health_id_start(%L, %L, %L, %L, decode(repeat(''ab'', 40), ''hex''), %L, ''contact-v1'', repeat(''e'', 64), ''otp-v1'', 600, 5)',
    pg_temp.id('case:' || registration), md5('challenge-' || registration)::uuid, registration || '@example.invalid',
    encode(sha256(convert_to(registration || '@example.invalid', 'UTF8')), 'hex'),
    case when phone is not null then repeat('7', 64) end) from pg_temp.uc_registrations where label = registration $$;
create function pg_temp.correct(registration text, was integer, becomes integer, who text, guardian text default null)
returns text language sql stable as $$
  select format('insert into outreach.registration_age_corrections (registration_case_id, facility_id, previous_age_years, '
    || 'new_age_years, guardian_name, corrected_by_account_id, corrected_by_membership_id, idempotency_key, request_sha256) '
    || 'values (%L, %L, %s, %s, %L, %L, %L, %L, %L)', pg_temp.id('case:' || registration),
    pg_temp.id('fac:' || (select facility from pg_temp.uc_people where label = who)), was, becomes, guardian,
    pg_temp.id('acct:' || who), pg_temp.id('mem:' || who), format('under-18-key-%s-%s-%s', registration, was, becomes), repeat('a', 64)) $$;
-- The recorded age of a registration's Health ID, and the registration's own age (read as the superuser).
create function pg_temp.recorded(registration text) returns text language sql stable as $$
  select coalesce((select recorded.age_years || ' on ' || recorded.registered_on from identity.outreach_health_id_ages recorded
                    where recorded.registration_case_id = pg_temp.id('case:' || registration)), 'none')
      || ' / ' || (select age_years from outreach.registration_cases where id = pg_temp.id('case:' || registration)) $$;
create function pg_temp.health_id(registration text) returns text language sql stable as $$
  select coalesce((select link.hid_code || case when link.possible_duplicate then ' duplicate?' else '' end
      || case when exists (select 1 from identity.outreach_health_id_claims claim where claim.registration_case_id = link.registration_case_id)
              then ' with a code' else '' end
    from identity.outreach_registration_health_ids link where link.registration_case_id = pg_temp.id('case:' || registration)), 'none') $$;
create function pg_temp.patient_of(registration text) returns uuid language sql stable as $$
  select patient_id from identity.outreach_registration_health_ids where registration_case_id = pg_temp.id('case:' || registration) $$;
create function pg_temp.seen(registration text) returns text language sql stable as $$
  select format('select age_years || '' on '' || registered_on from identity.outreach_recorded_age(%L)', pg_temp.patient_of(registration)) $$;
create function pg_temp.statuses(registrations text[]) returns text language sql stable as $$
  select format('select string_agg(created_via, '','' order by array_position(%L::uuid[], registration_case_id)) '
      || 'from identity.outreach_registration_health_ids_for(%L::uuid[])', ids, ids)
    from (select array_agg(pg_temp.id('case:' || label) order by position)::text as ids
            from unnest(registrations) with ordinality listed(label, position)) wanted $$;

-- 2. Making it.
select pg_temp.identity_case('1a a child whose registration has a parent''s phone that is on the parent''s Health ID', 'HID-CHXLDA22', 'gv',
  pg_temp.make('child', 'HID-CHXLDA22'), true);
select pg_temp.note('1b the patient: name and sex; no account, contact or date of birth', 'Ada|Example|female|active|true', (select concat_ws('|', first_name, last_name,
    gender, status, (account_id is null and dob is null and phone_lookup_hmac is null and phone_e164_ciphertext is null
      and email_lookup_hmac is null and email_ciphertext is null and contact_key_version is null)::text)
  from identity.patients where hid_code = 'HID-CHXLDA22'));
select pg_temp.note('1c its Health ID identifier, and no assurance', '1/0', (select count(*)::text from identity.patient_identifiers
    where public_value = 'HID-CHXLDA22' and identifier_type = 'hid_code' and verified) || '/' || (select count(*)
  from identity.patient_assurance_states where patient_id = pg_temp.patient_of('child')));
select pg_temp.note('1d no claim row and no duplicate mark', 'HID-CHXLDA22', pg_temp.health_id('child'));
select pg_temp.note('1e the age, and the day in Lagos', '6 on 2026-11-02 / 6', pg_temp.recorded('child'));
select pg_temp.note('1f one audit row, with flags only', '{"channel": "none", "under18": true}', (select string_agg(details::text, ' ') from audit.events
  where resource_id = pg_temp.id('case:child')::text and action like 'outreach.health-id.%'));
select pg_temp.identity_case('1g once more: already created', '23505: OUTREACH_HEALTH_ID_ALREADY_CREATED', 'gv', pg_temp.make('child', 'HID-CHXLDA33'));
select pg_temp.identity_case('1h the registration read names it', 'HID-CHXLDA22', 'gv',
  format('select existing_hid_code from identity.outreach_health_id_registration(%L)', pg_temp.id('case:child')));
select pg_temp.identity_case('1i the brother on the same phone', 'HID-BRXTHER2', 'gv', pg_temp.make('brother', 'HID-BRXTHER2'), true);
select pg_temp.identity_case('1j and the sister', 'HID-SXSTER22', 'gv', pg_temp.make('sister', 'HID-SXSTER22'), true);
select pg_temp.note('1k neither is marked as a possible duplicate', 'HID-BRXTHER2 / HID-SXSTER22', pg_temp.health_id('brother') || ' / ' || pg_temp.health_id('sister'));
select pg_temp.identity_case('1l the same name and sex on another phone is made too', 'HID-AGAXN222', 'gv', pg_temp.make('again', 'HID-AGAXN222'), true);
select pg_temp.identity_case('1m the same name with another sex, no phone, less than a year old', 'HID-NXPHXNE2', 'gv', pg_temp.make('nophone', 'HID-NXPHXNE2'), true);
select pg_temp.note('1n the first of them is marked, the other not', 'HID-AGAXN222 duplicate? / HID-NXPHXNE2 / 0 on 2026-11-02 / 0', pg_temp.health_id('again') || ' / '
  || pg_temp.health_id('nophone') || ' / ' || pg_temp.recorded('nophone'));
select pg_temp.note('1o nothing of the parent changed, and the phone is stored nowhere new', '1/0', (select count(*)::text from identity.patients
    where phone_lookup_hmac = repeat('1', 64)) || '/' || (select count(*) from identity.outreach_health_id_claims
  where registration_case_id in (select id from pg_temp.uc_ids where label like 'case:%')));
select pg_temp.identity_case('1p the organiser may too', 'HID-GXTNG222', 'go', pg_temp.make('going', 'HID-GXTNG222'), true);

-- 3. Refused, with nothing written.
create temporary table uc_before as select (select count(*) from identity.patients) || '/' || (select count(*) from identity.patient_identifiers)
  || '/' || (select count(*) from identity.outreach_registration_health_ids) || '/' || (select count(*) from identity.outreach_health_id_ages) as counts;
select pg_temp.identity_case('2a no parent''s or guardian''s name', '23514: OUTREACH_GUARDIAN_REQUIRED', 'gv', pg_temp.make('unnamed', 'HID-XXXXXX22'), true);
select pg_temp.identity_case('2b 18 or over', '23514: OUTREACH_HEALTH_ID_NOT_UNDER_18', 'gv', pg_temp.make('adult', 'HID-XXXXXX22'), true);
select pg_temp.identity_case('2c 0120''s command refuses a child', '23514: OUTREACH_HEALTH_ID_UNDER_18', 'g2v', pg_temp.make_adult('g2', 'HID-XXXXXX22'), true);
select pg_temp.identity_case('2d the way by email: no code for a child', '23514: OUTREACH_HEALTH_ID_UNDER_18', 'gv', pg_temp.start_email('unnamed'), true);
select pg_temp.identity_case('2e a redacted registration', '55000: OUTREACH_REGISTRATION_REDACTED', 'gv', pg_temp.make('gone', 'HID-XXXXXX22'), true);
select pg_temp.identity_case('2f a paused group', '55000: OUTREACH_ORGANISER_SUSPENDED', 'sv', pg_temp.make('s', 'HID-XXXXXX22'), true);
select pg_temp.identity_case('2g a hospital''s registration', '42501: OUTREACH_HEALTH_ID_NOT_AVAILABLE', 'hn', pg_temp.make('ward', 'HID-XXXXXX22'), true);
select pg_temp.identity_case('2h a volunteer outside the campaign', '42501: OUTREACH_REGISTRATION_NOT_FOUND', 'gw', pg_temp.make('unnamed', 'HID-XXXXXX22'), true);
select pg_temp.identity_case('2i another group''s volunteer', '42501: OUTREACH_REGISTRATION_NOT_FOUND', 'g2v', pg_temp.make('unnamed', 'HID-XXXXXX22'), true);
select pg_temp.identity_case('2j a doctor, who registers nobody', '42501: OUTREACH_REGISTRATION_NOT_FOUND', 'hd', pg_temp.make('ward', 'HID-XXXXXX22'), true);
select pg_temp.identity_case('2k a name with nothing printable', '23514: OUTREACH_HEALTH_ID_NAME_INVALID', 'gv', pg_temp.make('blank', 'HID-XXXXXX22'), true);
select pg_temp.identity_case('2l not a Health ID', '22023: OUTREACH_HEALTH_ID_REQUEST_INVALID', 'gv', pg_temp.make('blank', 'hid-1'), true);
select pg_temp.outreach_case('2m the Outreach service itself cannot make one', '42501: permission denied for function outreach_health_id_create_under_18', 'gv',
  pg_temp.make('unnamed', 'HID-XXXXXX22'), true, 'query');
select pg_temp.identity_case('2n nor may Identity''s read the recorded ages past the function', '42501: permission denied for table outreach_health_id_ages', 'gv',
  'select age_years from identity.outreach_health_id_ages');
select pg_temp.note('2o nothing was written', (select counts from uc_before), (select count(*) from identity.patients) || '/' || (select count(*)
    from identity.patient_identifiers) || '/' || (select count(*) from identity.outreach_registration_health_ids) || '/' || (select count(*) from identity.outreach_health_id_ages));

-- 4. Corrections of the age, without and with a Health ID.
select pg_temp.outreach_case('3a an adult without a Health ID to 8 needs the name', '23514: OUTREACH_GUARDIAN_REQUIRED', 'gv', pg_temp.correct('typed', 30, 8, 'gv'));
select pg_temp.outreach_case('3b with it', 'rows 1', 'gv', pg_temp.correct('typed', 30, 8, 'gv', 'Ngozi Example'), true);
select pg_temp.note('3c no Health ID, so no recorded age', 'none / 8', pg_temp.recorded('typed'));
select pg_temp.outreach_case('3d and on to 9, without a name', 'rows 1', 'gv', pg_temp.correct('typed', 8, 9, 'gv'), true);
select pg_temp.identity_case('3e the name of the first correction is enough for a Health ID', 'HID-TYPED222', 'gv', pg_temp.make('typed', 'HID-TYPED222'), true);
select pg_temp.note('3f with the corrected age', '9 on 2026-11-02 / 9', pg_temp.recorded('typed'));
select pg_temp.outreach_case('3g under 18 to under 18 with a Health ID', 'rows 1', 'gv', pg_temp.correct('child', 6, 7, 'gv'), true);
select pg_temp.note('3h the recorded age follows; the day and the Health ID stay', '7 on 2026-11-02 / 7 / HID-CHXLDA22', pg_temp.recorded('child') || ' / ' || pg_temp.health_id('child'));
select pg_temp.outreach_case('3i under 18 to 80', 'rows 1', 'gv', pg_temp.correct('child', 7, 80, 'gv'), true);
select pg_temp.note('3j the same Health ID, still without a code', '80 on 2026-11-02 / 80 / HID-CHXLDA22', pg_temp.recorded('child') || ' / ' || pg_temp.health_id('child'));
select pg_temp.outreach_case('3k and back to under 18, with the name', 'rows 1', 'gv', pg_temp.correct('child', 80, 8, 'gv', 'Ngozi Example'), true);
select pg_temp.note('3l recorded', '8 on 2026-11-02 / 8', pg_temp.recorded('child'));
select pg_temp.identity_case('3m an adult''s Health ID without an email, with a claim code', 'HID-ADXLT222', 'gv', pg_temp.make_adult('adult', 'HID-ADXLT222'), true);
select pg_temp.note('3n no age is recorded for an adult', 'none / 30', pg_temp.recorded('adult'));
select pg_temp.outreach_case('3o to another adult age', 'rows 1', 'gv', pg_temp.correct('adult', 30, 31, 'gv'), true);
select pg_temp.note('3p still none', 'none / 31', pg_temp.recorded('adult'));
select pg_temp.outreach_case('3q to under 18 needs the name', '23514: OUTREACH_GUARDIAN_REQUIRED', 'gv', pg_temp.correct('adult', 31, 13, 'gv'));
select pg_temp.outreach_case('3r with it, allowed', 'rows 1', 'gv', pg_temp.correct('adult', 31, 13, 'gv', 'Ngozi Example'), true);
select pg_temp.note('3s the age is recorded and the code is not cancelled', '13 on 2026-11-02 / 13 / HID-ADXLT222 with a code / true', pg_temp.recorded('adult') || ' / '
  || pg_temp.health_id('adult') || ' / ' || (select (invalidated_at is null and claimed_at is null and expires_at > now())::text
  from identity.outreach_health_id_claims where registration_case_id = pg_temp.id('case:adult')));
select pg_temp.outreach_case('3t and from there to 30 again', 'rows 1', 'gv', pg_temp.correct('adult', 13, 30, 'gv'), true);
select pg_temp.outreach_case('3u a Health ID made by email: not to under 18', '55000: OUTREACH_AGE_HEALTH_ID_EXISTS', 'gv',
  pg_temp.correct('emailed', 30, 13, 'gv', 'Ngozi Example'));
select pg_temp.outreach_case('3v but to another adult age', 'rows 1', 'gv', pg_temp.correct('emailed', 30, 31, 'gv'));
set local session_replication_role = replica;
update identity.outreach_health_id_claims set claimed_at = clock_timestamp(), claimed_account_id = pg_temp.id('acct:emailed')
 where registration_case_id = pg_temp.id('case:adult');
set local session_replication_role = origin;
select pg_temp.outreach_case('3w nor once it was claimed', '55000: OUTREACH_AGE_HEALTH_ID_EXISTS', 'gv', pg_temp.correct('adult', 30, 13, 'gv', 'Ngozi Example'));
set local session_replication_role = replica;
update identity.outreach_health_id_claims set claimed_at = null, claimed_account_id = null where registration_case_id = pg_temp.id('case:adult');
set local session_replication_role = origin;
-- A code sent to an adult's email, who then turns out to be under 18: it makes nothing (0119's confirmation).
select pg_temp.identity_case('3x an adult asks for a code by email', '1', 'gv', pg_temp.start_email('coded'), true);
select pg_temp.outreach_case('3y the age is corrected to under 18', 'rows 1', 'gv', pg_temp.correct('coded', 30, 12, 'gv', 'Ngozi Example'), true);
select pg_temp.identity_case('3z the code then makes no Health ID', '23514: OUTREACH_HEALTH_ID_UNDER_18', 'gv',
  format('select outcome from identity.outreach_health_id_confirm(%L, %L, repeat(''e'', 64), ''coded@example.invalid'', ''HID-CXDED222'')',
    pg_temp.id('case:coded'), md5('challenge-coded')::uuid));

-- 5. What the registration reads answer.
select pg_temp.outreach_case('4a made, made after the age was corrected, unclaimed, email', 'made,made,unclaimed,email', 'gv',
  pg_temp.statuses(array['child', 'typed', 'adult', 'emailed']), false, 'query');
select pg_temp.outreach_case('4b nobody outside the campaign', 'none', 'gw', pg_temp.statuses(array['child', 'adult']) || ' having count(*) > 0', false, 'query');

-- 6. The recorded age in a hospital doctor's session.
select pg_temp.identity_case('5a a doctor at the hospital reads the age and the day', '8 on 2026-11-02', 'hd', pg_temp.seen('child'));
select pg_temp.identity_case('5b none for an adult who was never under 18 or was made by email', 'none', 'hd', pg_temp.seen('emailed'));
select pg_temp.identity_case('5c none for a patient who signed up', 'none', 'hd',
  format('select age_years from identity.outreach_recorded_age(%L)', pg_temp.id('patient:parent')));
select pg_temp.identity_case('5d none without a signed-in account', 'none', 'nobody', pg_temp.seen('child'));
select pg_temp.note('5e the other services cannot ask', '42501: permission denied for function outreach_recorded_age',
  pg_temp.uc_try('hid_ehr_api_runtime', 'hd', pg_temp.seen('child'), false, 'query'));
update identity.patients set dob = '2020-05-05' where hid_code = 'HID-BRXTHER2';
select pg_temp.identity_case('5f none once a date of birth is known', 'none', 'hd', pg_temp.seen('brother'));

-- 7. Support redacts a registration that has a Health ID: the recorded age goes with it, the Health ID stays.
select pg_temp.note('6a before it', '5 on 2026-11-02 / 5', pg_temp.recorded('going'));
select pg_temp.identity_case('6b support redacts it', 'redacted', 'support',
  format('select identity.admin_redact_outreach_registration(%L, %L)', pg_temp.id('case:going'), 'The guardian asked for it'), true);
select pg_temp.note('6c the recorded age is gone, the Health ID and the registration''s own age stay', 'none / 5 / HID-GXTNG222', pg_temp.recorded('going') || ' / ' || pg_temp.health_id('going'));
select pg_temp.identity_case('6d a doctor reads no age', 'none', 'hd', pg_temp.seen('going'));
select pg_temp.outreach_case('6e it is corrected no more', '55000: OUTREACH_REGISTRATION_REDACTED', 'gv', pg_temp.correct('going', 5, 6, 'gv'));
select pg_temp.note('6f the other recorded ages are there', '8 on 2026-11-02 / 8', pg_temp.recorded('child'));

-- 8. The yearly sweep, a year after the campaign closed.
select pg_temp.identity_case('7a a child of the old campaign has a Health ID, another one not', 'HID-XLDXNE22', 'go', pg_temp.make('old', 'HID-XLDXNE22'), true);
select pg_temp.identity_case('7b the sweep redacts one registration', '1', 'sweeper', 'select identity.sweep_expired_outreach_registrations(5000)', true);
select pg_temp.note('7c the one with the Health ID is left alone, with its age', 'Olu Example / [redacted] / 7 on 2026-11-02 / 7', (select full_name from outreach.registration_cases
    where id = pg_temp.id('case:old')) || ' / ' || (select full_name from outreach.registration_cases where id = pg_temp.id('case:old2')) || ' / ' || pg_temp.recorded('old'));

-- 9. The counts (on a database with no other Health IDs made at outreach): only the adult's has a code to claim with.
select pg_temp.identity_case('8a one not yet claimed among ten', format('%s/%s/%s/1', links, links_email, links - links_email), 'support',
    'select concat_ws(''/'', created_at_outreach, created_with_email, created_unclaimed, unclaimed_not_yet_claimed) from identity.outreach_health_id_counts()')
  from (select count(*) as links, count(*) filter (where created_via = 'email') as links_email from identity.outreach_registration_health_ids) now_there;
select pg_temp.note('8b made for the ten registrations of this suite', '10', (select count(*)::text from identity.outreach_registration_health_ids
  where registration_case_id in (select id from pg_temp.uc_ids where label like 'case:%')));

-- 10. Result.
do $$
declare failed text;
begin
  select string_agg(format('%s: expected [%s] got [%s]', name, expected, coalesce(actual, 'null')), E'\n' order by seq)
    into failed from pg_temp.uc_cases where actual is distinct from expected;
  if failed is not null then
    raise exception E'Outreach Health ID under 18 suite failed:\n%', failed;
  end if;
  raise notice 'Outreach Health ID under 18 suite: % cases passed', (select count(*) from pg_temp.uc_cases);
end $$;

rollback;
