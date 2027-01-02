-- 0181: a Health ID can be made at an outreach for a person under 18.
-- Written on 0180 (a saved age can be corrected). The owner signs in
-- config/production-schema-compatibility.json (reviewed_by).
--
-- Why. The team documents the health of children too, and the parent or guardian
-- agrees when the child is registered (0115 keeps the name). So far 0119 and 0120
-- make a Health ID only for a person of 18 or over.
--
-- WHAT IT ADDS
-- A. identity.outreach_health_id_create_under_18(registration, Health ID): 0120's
--    way without an email, for a person under 18. The patient has a name and a sex;
--    no account, no contact, no date of birth. There is NO claim code and no row in
--    identity.outreach_health_id_claims. The registration's phone is usually the
--    parent's: it is neither compared nor stored. An active patient of the same
--    name and sex marks a possible duplicate and refuses nothing.
--    The shared check of 0119 and 0120 is untouched, so the way by email (start and
--    confirm) and 0120's command go on refusing a person under 18.
-- B. identity.outreach_health_id_ages, owner-only: for a Health ID made from an
--    outreach registration, the person's age in years and the day of registration.
--    A creates the row. A correction of the age (0180) changes it in the same
--    transaction, or creates it when somebody with a Health ID becomes under 18.
-- C. identity.outreach_recorded_age(patient): the one way to read B, for a view of
--    the record at a hospital that is still to come. No service calls it yet. A
--    doctor's session cannot read the registration itself (row-level security, which
--    binds the tables' owner too), which is why the age is kept in B.
-- D. outreach.validate_registration_age_correction (0180's body), once a Health ID
--    was made from the registration:
--      under 18 to under 18, and under 18 to 18 or over: allowed, the same Health ID;
--      18 or over to under 18: allowed when it was made without an email and nobody
--      has claimed it, with the parent's or guardian's name that 0180 asks for;
--      made by email, or claimed: refused as before, OUTREACH_AGE_HEALTH_ID_EXISTS.
--    A claim code is not cancelled by a correction. Nothing accepts one yet: the
--    claim step, when it is built, must refuse while the registration's age is under
--    18, under the lock 'outreach-health-id:<registration>'.
-- E. identity.outreach_registration_health_ids_for (0121's body) answers created_via
--    'made' for a Health ID made without an email that has no claim row, and
--    identity.outreach_health_id_counts (0120's body) leaves those out of the ones
--    not yet claimed.
--
-- REFUSALS of A (SQLSTATE, message), besides those of
-- identity.outreach_health_id_registration (0119):
--   23505 OUTREACH_HEALTH_ID_ALREADY_CREATED   the Health ID in detail
--   23514 OUTREACH_HEALTH_ID_NOT_UNDER_18      18 or over: 0120's command makes it
--   23514 OUTREACH_GUARDIAN_REQUIRED           neither the consent record nor a
--         correction of the age names a parent or guardian
--   23514 OUTREACH_HEALTH_ID_NAME_INVALID      nothing printable in the name
--   22023 OUTREACH_HEALTH_ID_REQUEST_INVALID   not a Health ID
--
-- WHEN THE REGISTRATION IS REDACTED (0116) its row in B is deleted at once, in the
-- same transaction, as 0120 removes the claim's phone. The Health ID stays (the
-- written rule), and the registration keeps its age, as before. 0116's yearly sweep
-- goes on leaving a registration with a Health ID alone (0119).
--
-- AT THE SAME MOMENT. Making a Health ID takes the lock 0119 takes and then locks
-- the registration FOR KEY SHARE, and only then reads the registration again: a
-- redaction before it is seen, and one after it waits and then deletes B's row. A
-- correction holds the registration FOR NO KEY UPDATE, which goes with KEY SHARE, and
-- takes 0119's lock second, now for every correction and not only for one to under
-- 18: the age in B is then always the registration's. The two cannot wait for each
-- other.
--
-- PRECONDITIONS (55000 or 42501, nothing applied): 0180 applied; not applied yet;
-- the three replaced functions as 0180, 0121 and 0120 wrote them (md5
-- 14a8b7297b19964d1561019314693096, e7df2fbf1f685847e7263c307f71dbd1 and
-- 6286747f6d5ddefe8724d0620b446d4e); one owner of the tables the new functions read,
-- whom the applier may SET ROLE to.
--
-- LOCKS: SHARE ROW EXCLUSIVE on identity.outreach_registration_health_ids (the foreign
-- key), outreach.registration_redactions and outreach.registration_age_corrections (one
-- trigger each); reading goes on, making a Health ID, a redaction and a correction
-- wait. NOWAIT, tried for 5 seconds. No existing row is read, checked or changed. No
-- audit row is written.
--
-- OLD SERVICES ON THIS SCHEMA work unchanged: they make no Health ID under 18, so B
-- stays empty but for a correction to under 18. The new way of identity-api needs this
-- file and its lines in runtime-grants.sql first.
--
-- RENUMBERING: no function's body names a migration number.
--
-- UNDO: revoke execute on identity.outreach_health_id_create_under_18(uuid,text) from
-- hid_identity_runtime. Keep the rest: Health IDs already made need it.

do $$
declare
  table_owner oid;
  mismatch text;
  attempt integer := 0;
  -- An earlier migration of the same transaction (the dry run) holds locks: do not wait for more.
  holding constant boolean := exists (
    select 1 from pg_locks held
      join pg_class relation on relation.oid = held.relation
      join pg_namespace namespace on namespace.oid = relation.relnamespace
     where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
       and held.database = (select database_row.oid from pg_database database_row
                             where database_row.datname = current_database())
       and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')
       and namespace.nspname <> 'migration');
begin
  -- a. Not applied yet.
  if to_regclass('identity.outreach_health_id_ages') is not null then
    raise exception using errcode = '55000', message = '0181: already applied';
  end if;
  -- b. Prerequisites, and the replaced bodies as their files left them.
  if to_regclass('outreach.registration_age_corrections') is null
     or to_regclass('identity.outreach_health_id_claims') is null
     or to_regprocedure('identity.outreach_health_id_registration(uuid)') is null then
    raise exception using errcode = '55000', message = '0181: 0001-0180 must be applied first';
  end if;
  select string_agg(expected.signature, ', ' order by expected.signature) into mismatch
    from (values
      ('outreach.validate_registration_age_correction()', '14a8b7297b19964d1561019314693096'),
      ('identity.outreach_registration_health_ids_for(uuid[])', 'e7df2fbf1f685847e7263c307f71dbd1'),
      ('identity.outreach_health_id_counts()', '6286747f6d5ddefe8724d0620b446d4e')) expected(signature, body_md5)
   where (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(expected.signature))
         is distinct from expected.body_md5;
  if mismatch is not null then
    raise exception using errcode = '55000', message = '0181: these bodies are not as expected, nothing applied: ' || mismatch;
  end if;
  -- c. One owner of everything the functions read and write.
  table_owner := (select relation.relowner from pg_class relation where relation.oid = 'identity.patients'::regclass);
  if exists (select 1 from pg_class relation
              where relation.oid in ('identity.patient_identifiers'::regclass, 'identity.outreach_registration_health_ids'::regclass,
                      'identity.outreach_health_id_claims'::regclass, 'outreach.registration_cases'::regclass,
                      'outreach.registration_consents'::regclass, 'outreach.registration_redactions'::regclass,
                      'outreach.registration_age_corrections'::regclass)
                and relation.relowner <> table_owner)
     or not pg_has_role(current_user, table_owner, 'SET') then
    raise exception using errcode = '42501', message = format(
      '0181: the outreach tables, identity.patients and the outreach Health ID tables must have one owner (%s), whom the applier (%s) can SET ROLE to',
      pg_get_userbyid(table_owner), current_user);
  end if;
  -- d. Lock (see LOCKS): all three or none.
  loop
    attempt := attempt + 1;
    begin
      lock table identity.outreach_registration_health_ids, outreach.registration_redactions,
        outreach.registration_age_corrections in share row exclusive mode nowait;
      exit;
    exception when lock_not_available then
      if holding then
        raise exception using errcode = '55P03',
          message = '0181: an outreach Health ID, redaction or age correction table is busy, and this transaction already holds an earlier migration''s locks, so it does not wait; '
            || 'nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0181: an outreach Health ID, redaction or age correction table stayed busy for 5 seconds; nothing applied; run the release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
end
$$;

-- B. The recorded ages.
create table identity.outreach_health_id_ages (
  registration_case_id uuid primary key
    references identity.outreach_registration_health_ids(registration_case_id) on delete restrict,
  age_years smallint not null check (age_years between 0 and 130),
  -- The day the person was registered, in Lagos: the age was given on it.
  registered_on date not null,
  updated_at timestamptz not null default clock_timestamp()
);

comment on table identity.outreach_health_id_ages is
  'The age in years and the day of registration of a person whose Health ID was made at an outreach when under 18, or who became under 18 by a correction afterwards. A correction of the registration''s age changes it in the same transaction; deleted when the registration is redacted. Owner-only: read through identity.outreach_recorded_age.';

-- A correction of the age, after it was made: the recorded age follows.
create function identity.outreach_health_id_age_corrected()
returns trigger language plpgsql security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  update identity.outreach_health_id_ages recorded
     set age_years = new.new_age_years, updated_at = clock_timestamp()
   where recorded.registration_case_id = new.registration_case_id;
  if not found and new.new_age_years < 18 then
    insert into identity.outreach_health_id_ages (registration_case_id, age_years, registered_on)
    select link.registration_case_id, new.new_age_years, (case_row.created_at at time zone 'Africa/Lagos')::date
      from identity.outreach_registration_health_ids link
      join outreach.registration_cases case_row on case_row.id = link.registration_case_id
     where link.registration_case_id = new.registration_case_id;
  end if;
  return null;
end
$$;

create function identity.outreach_health_id_age_redacted_case()
returns trigger language plpgsql security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  delete from identity.outreach_health_id_ages recorded where recorded.registration_case_id = new.registration_case_id;
  return null;
end
$$;

create trigger registration_age_corrections_recorded_age
  after insert on outreach.registration_age_corrections
  for each row execute function identity.outreach_health_id_age_corrected();
create trigger outreach_registration_redactions_health_id_age
  after insert on outreach.registration_redactions
  for each row execute function identity.outreach_health_id_age_redacted_case();

-- A. A Health ID for a person under 18.
create function identity.outreach_health_id_create_under_18(requested_case_id uuid, requested_hid text)
returns table (hid_code text, patient_id uuid)
language plpgsql volatile security definer
set search_path = pg_catalog, pg_temp
as $$
#variable_conflict use_column
declare
  registration record;
  registered_at timestamptz;
  new_patient uuid := gen_random_uuid();
  clean_name text;
  first_name_value text;
  last_name_value text;
begin
  perform identity.outreach_health_id_registration(requested_case_id);
  perform pg_advisory_xact_lock(hashtextextended('outreach-health-id:' || requested_case_id::text, 0));
  select case_row.created_at into registered_at from outreach.registration_cases case_row
   where case_row.id = requested_case_id for key share;
  if registered_at is null then
    raise exception using errcode = '42501', message = 'OUTREACH_REGISTRATION_NOT_FOUND';
  end if;
  -- Read again under both locks: not redacted, the age as last corrected, no Health ID made meanwhile.
  select * into registration from identity.outreach_health_id_registration(requested_case_id);
  if registration.existing_hid_code is not null then
    raise exception using errcode = '23505', message = 'OUTREACH_HEALTH_ID_ALREADY_CREATED',
      detail = registration.existing_hid_code;
  end if;
  if registration.age_years >= 18 then
    raise exception using errcode = '23514', message = 'OUTREACH_HEALTH_ID_NOT_UNDER_18';
  end if;
  if not exists (select 1 from outreach.registration_consents consent
                  where consent.registration_case_id = requested_case_id and consent.guardian_name is not null)
     and not exists (select 1 from outreach.registration_age_corrections correction
                      where correction.registration_case_id = requested_case_id and correction.guardian_name is not null) then
    raise exception using errcode = '23514', message = 'OUTREACH_GUARDIAN_REQUIRED';
  end if;
  if requested_hid is null or requested_hid !~ '^HID-[A-HJ-NP-Z2-9]{6,32}$' then
    raise exception using errcode = '22023', message = 'OUTREACH_HEALTH_ID_REQUEST_INVALID';
  end if;
  -- Names as patient sign-up allows them, as for an adult.
  clean_name := left(btrim(regexp_replace(regexp_replace(registration.full_name, '[[:cntrl:]]', ' ', 'g'),
    '[[:space:]]+', ' ', 'g')), 200);
  if clean_name = '' then
    raise exception using errcode = '23514', message = 'OUTREACH_HEALTH_ID_NAME_INVALID';
  end if;
  first_name_value := left(split_part(clean_name, ' ', 1), 80);
  last_name_value := left(coalesce(nullif(btrim(substr(clean_name, length(split_part(clean_name, ' ', 1)) + 1)), ''),
    first_name_value), 80);
  insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob,
    source_system, status)
  values (new_patient, null, requested_hid, first_name_value, last_name_value, clean_name,
    registration.sex, null, 'hid-outreach-health-id', 'active');
  insert into identity.patient_identifiers (id, patient_id, identifier_type, public_value, verified, source_system)
  values (gen_random_uuid(), new_patient, 'hid_code', requested_hid, true, 'hid-outreach-health-id');
  insert into identity.outreach_registration_health_ids (registration_case_id, facility_id, patient_id, account_id,
    hid_code, challenge_id, created_via, possible_duplicate, created_by_account_id, created_by_membership_id)
  values (requested_case_id, registration.facility_id, new_patient, null, requested_hid, null, 'unclaimed',
    exists (select 1 from identity.patients patient
             where lower(patient.full_name) = lower(clean_name) and patient.gender is not distinct from registration.sex
               and patient.status = 'active' and patient.id <> new_patient),
    platform.current_account_id(), platform.current_membership_id());
  insert into identity.outreach_health_id_ages (registration_case_id, age_years, registered_on)
  values (requested_case_id, registration.age_years, (registered_at at time zone 'Africa/Lagos')::date);
  insert into audit.events (correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
    facility_id, patient_id, action, outcome, resource_type, resource_id, purpose_of_use, provenance, source_system,
    details)
  values (platform.current_correlation_id(), 'staff', platform.current_actor_subject(), platform.current_account_id(),
    platform.current_membership_id(), registration.facility_id, new_patient, 'outreach.health-id.created-unclaimed',
    'success', 'outreach-registration-case', requested_case_id::text, 'direct-care', 'application', 'identity-api',
    -- Not the duplicate mark, as for an adult.
    jsonb_build_object('channel', 'none', 'under18', true));
  return query select requested_hid, new_patient;
end
$$;

comment on function identity.outreach_health_id_create_under_18(uuid,text) is
  'Creates a Health ID from an outreach registration for a person under 18 whose registration names a parent or guardian (the consent record, or a correction of the age): the patient (name and sex; no account, contact or date of birth), its Health ID identifier, the registration''s Health ID record (created_via unclaimed; possible_duplicate when another active patient has the same name and sex) and the recorded age. No claim row and no claim code. The registration''s phone is neither compared nor stored. One audit row (ids and flags only; never the duplicate mark). Refuses as identity.outreach_health_id_registration does, 23505 OUTREACH_HEALTH_ID_ALREADY_CREATED with the Health ID in detail, 23514 OUTREACH_HEALTH_ID_NOT_UNDER_18, OUTREACH_GUARDIAN_REQUIRED or OUTREACH_HEALTH_ID_NAME_INVALID, 22023 OUTREACH_HEALTH_ID_REQUEST_INVALID.';

-- C. The recorded age, for whoever Identity lets see the patient.
create function identity.outreach_recorded_age(requested_patient_id uuid)
returns table (age_years smallint, registered_on date)
language sql stable security definer
set search_path = pg_catalog, pg_temp
as $$
  select recorded.age_years, recorded.registered_on
    from identity.outreach_registration_health_ids link
    join identity.outreach_health_id_ages recorded on recorded.registration_case_id = link.registration_case_id
    join identity.patients patient on patient.id = link.patient_id
   where link.patient_id = requested_patient_id
     and patient.dob is null
     and platform.current_account_id() is not null
$$;

comment on function identity.outreach_recorded_age(uuid) is
  'The age in years recorded for a patient whose Health ID was made at an outreach (identity.outreach_health_id_ages), and the day of registration it was given on. No row for anybody else, once a date of birth is known, after the registration was redacted, or without a signed-in account. It does not decide who may see the patient: the caller does, before it asks.';

-- D. 0180's body: the Health ID lock for every correction, and the refusal only for a Health ID somebody signs in to.
create or replace function outreach.validate_registration_age_correction()
returns trigger language plpgsql security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  registration outreach.registration_cases%rowtype;
begin
  if tg_op <> 'INSERT' then
    -- A redaction (a retention run) removes the guardian's name and the request hash, and nothing else.
    if tg_op = 'UPDATE' and outreach.privileged_run_active('retention')
       and new.guardian_name is not distinct from (case when old.guardian_name is not null then '[redacted]' end)
       and new.request_sha256 = repeat('0', 64)
       and to_jsonb(new) - array['guardian_name', 'request_sha256'] = to_jsonb(old) - array['guardian_name', 'request_sha256'] then
      return new;
    end if;
    raise exception using errcode = '55000', message = 'OUTREACH_AGE_CORRECTION_IMMUTABLE';
  end if;

  select case_row.* into registration from outreach.registration_cases case_row
   where case_row.id = new.registration_case_id for no key update;
  if registration.id is null or registration.facility_id is distinct from new.facility_id
     or new.facility_id is distinct from platform.current_facility_id() then
    raise exception using errcode = '23514', message = 'OUTREACH_REGISTRATION_NOT_FOUND';
  end if;
  if exists (select 1 from outreach.registration_redactions redaction
              where redaction.registration_case_id = new.registration_case_id) then
    raise exception using errcode = '55000', message = 'OUTREACH_REGISTRATION_REDACTED';
  end if;
  if platform.current_account_id() is null or platform.current_membership_id() is null
     or new.corrected_by_account_id is distinct from platform.current_account_id()
     or new.corrected_by_membership_id is distinct from platform.current_membership_id() then
    raise exception using errcode = '42501', message = 'OUTREACH_AGE_ACTOR_MISMATCH';
  end if;
  if new.previous_age_years is distinct from registration.age_years then
    raise exception using errcode = '23514', message = 'OUTREACH_AGE_CHANGED';
  end if;
  -- The lock a Health ID is made under: from here on one exists already, or will read the corrected age.
  perform pg_advisory_xact_lock(hashtextextended('outreach-health-id:' || new.registration_case_id::text, 0));
  if new.previous_age_years >= 18 and new.new_age_years < 18 then
    -- Made by email, or claimed: a person of 18 or over signs in to it.
    if exists (select 1 from identity.outreach_registration_health_ids link
                where link.registration_case_id = new.registration_case_id
                  and (link.created_via <> 'unclaimed'
                       or exists (select 1 from identity.outreach_health_id_claims claim
                                   where claim.registration_case_id = link.registration_case_id
                                     and claim.claimed_at is not null))) then
      raise exception using errcode = '55000', message = 'OUTREACH_AGE_HEALTH_ID_EXISTS';
    end if;
    if new.guardian_name is null
       and (outreach.organiser_tenant_state(new.facility_id) is not null
            or exists (select 1 from outreach.registration_consents consent
                        where consent.registration_case_id = new.registration_case_id)) then
      raise exception using errcode = '23514', message = 'OUTREACH_GUARDIAN_REQUIRED';
    end if;
  end if;
  new.registration_version := registration.row_version + 1;
  new.corrected_at := clock_timestamp();
  return new;
end
$$;

-- E. 0121's body, and 'made' for a Health ID that has no claim row.
create or replace function identity.outreach_registration_health_ids_for(requested_case_ids uuid[])
returns table (registration_case_id uuid, hid_code text, created_via text)
language sql stable security definer
set search_path = pg_catalog, pg_temp
as $$
  select link.registration_case_id, link.hid_code,
         case when link.created_via = 'unclaimed'
                   and not exists (select 1 from identity.outreach_health_id_claims claim
                                    where claim.registration_case_id = link.registration_case_id)
              then 'made' else link.created_via end
    from identity.outreach_registration_health_ids link
   where link.registration_case_id = any(requested_case_ids)
     and cardinality(requested_case_ids) <= 500
     and link.facility_id = (select platform.current_facility_id())
     and (select outreach.context_allows(platform.current_facility_id(), 'outreach.registration.read'))
     and not exists (select 1 from outreach.registration_redactions redaction
                      where redaction.registration_case_id = link.registration_case_id)
     and exists (select 1 from outreach.registration_cases case_row where case_row.id = link.registration_case_id
                  and case_row.facility_id = link.facility_id
                  and (case_row.campaign_id is null
                       or (case_row.campaign_id, case_row.facility_id) in
                          (select pair.campaign_id, pair.facility_id from outreach.session_campaign_pairs() pair)))
$$;

comment on function identity.outreach_registration_health_ids_for(uuid[]) is
  '0119, 0120, 0121: for the Outreach runtime, the Health IDs created at outreach, how (created_via email, unclaimed, or made: without an email and without a claim code, for a person under 18), for up to 500 registrations at the session facility that the session can see: the facility, outreach.registration.read for direct care (outreach.context_allows) and campaign membership (outreach.session_campaign_pairs), each checked once per query, and by the registration''s row-level security; never a redacted registration.';

-- 0120's body: not yet claimed only where there is a code to claim with.
create or replace function identity.outreach_health_id_counts()
returns table (created_at_outreach bigint, created_with_email bigint, created_unclaimed bigint,
  unclaimed_not_yet_claimed bigint, possible_duplicates bigint)
language plpgsql stable security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  -- A platform administrator only, checked here as 0098's admin overview does.
  if platform.current_account_id() is null
     or not auth.account_has_platform_permission(platform.current_account_id(), 'platform.admin.access') then
    raise exception using errcode = '42501', message = 'PLATFORM_ADMIN_REQUIRED';
  end if;
  return query
  select count(*), count(*) filter (where link.created_via = 'email'), count(*) filter (where link.created_via = 'unclaimed'),
    count(*) filter (where link.created_via = 'unclaimed' and exists (select 1 from identity.outreach_health_id_claims claim
      where claim.registration_case_id = link.registration_case_id and claim.claimed_at is null)),
    count(*) filter (where link.possible_duplicate)
    from identity.outreach_registration_health_ids link;
end
$$;

comment on function identity.outreach_health_id_counts() is
  '0120: counts of Health IDs created at outreach (with a verified email; with no contact; of those, with a claim code not yet claimed, including expired or attempt-exhausted claims; flagged as a possible duplicate). One made for a person under 18 has no claim code and is not counted as not yet claimed. Counts only. Identity runtime; refuses 42501 PLATFORM_ADMIN_REQUIRED unless the session account holds platform.admin.access (the route checks it too).';
comment on column identity.outreach_registration_health_ids.possible_duplicate is
  '0120: unclaimed, and either its phone is on another live (unexpired, not out of attempts) unclaimed Health ID''s claim or (with no phone, or made for a person under 18, whose phone is not compared) an active patient had the same name and sex: for review later; never refused.';

-- Owners, policies, ACLs.
alter table identity.outreach_health_id_ages enable row level security;
alter table identity.outreach_health_id_ages force row level security;

do $$
declare
  owner_name name := (select pg_get_userbyid(relowner) from pg_class where oid = 'identity.patients'::regclass);
begin
  if owner_name <> current_user then
    execute format('alter table identity.outreach_health_id_ages owner to %I', owner_name);
    execute format('alter function identity.outreach_health_id_age_corrected() owner to %I', owner_name);
    execute format('alter function identity.outreach_health_id_age_redacted_case() owner to %I', owner_name);
    execute format('alter function identity.outreach_health_id_create_under_18(uuid,text) owner to %I', owner_name);
    execute format('alter function identity.outreach_recorded_age(uuid) owner to %I', owner_name);
  end if;
  execute format('create policy outreach_health_id_ages_owner on identity.outreach_health_id_ages '
    || 'for all to %I using (true) with check (true)', owner_name);
end
$$;

revoke all on identity.outreach_health_id_ages from public;
revoke all on function identity.outreach_health_id_age_corrected(), identity.outreach_health_id_age_redacted_case(),
  identity.outreach_health_id_create_under_18(uuid,text), identity.outreach_recorded_age(uuid) from public;

-- Grants (here and in runtime-grants.sql).
do $$
declare
  role_name text;
begin
  foreach role_name in array array['hid_identity_runtime', 'hid_schema_test_runtime'] loop
    if exists (select 1 from pg_roles where rolname = role_name) then
      execute format('grant execute on function identity.outreach_health_id_create_under_18(uuid,text), '
        || 'identity.outreach_recorded_age(uuid) to %I', role_name);
    end if;
  end loop;
end
$$;

-- Post-checks.
do $$
declare
  table_owner constant oid := (select relowner from pg_class where oid = 'identity.patients'::regclass);
begin
  if exists (select 1 from pg_roles role_row
              where role_row.rolname like 'hid\_%' and not role_row.rolsuper and role_row.oid <> table_owner
                and has_table_privilege(role_row.oid, 'identity.outreach_health_id_ages', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')) then
    raise exception using errcode = '55000', message = '0181: a runtime role holds a privilege on the recorded ages';
  end if;
  if (select relowner from pg_class where oid = 'identity.outreach_health_id_ages'::regclass) <> table_owner
     or (select count(*) from pg_proc proc
          where proc.oid in ('identity.outreach_health_id_age_corrected()'::regprocedure,
                             'identity.outreach_health_id_age_redacted_case()'::regprocedure,
                             'identity.outreach_health_id_create_under_18(uuid,text)'::regprocedure,
                             'identity.outreach_recorded_age(uuid)'::regprocedure,
                             'identity.outreach_registration_health_ids_for(uuid[])'::regprocedure,
                             'identity.outreach_health_id_counts()'::regprocedure,
                             'outreach.validate_registration_age_correction()'::regprocedure)
            and proc.prosecdef and proc.proowner = table_owner) <> 7 then
    raise exception using errcode = '55000', message = '0181: a new or replaced object is not as written';
  end if;
end
$$;
