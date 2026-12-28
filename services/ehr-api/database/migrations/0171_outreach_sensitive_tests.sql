-- 0171 Outreach: sensitive test results on a registration (HIV, hepatitis B,
-- C and A, syphilis, pregnancy, genotype), one row per test, in their own table, with
-- their own permissions. Every test is on for every outreach group and
-- hospital, existing and newly signed up, with no switch-on step; the owner
-- alone may switch a test off at one facility in an emergency (S2). Written on
-- staging-novu-ci-20261005 at f38f5dbc, after 0170.
-- Booked as 0223 above every number an open pull request had booked on 17
-- December 2026, and renumbered 0171 (after 0170) to follow staging's last
-- file (0169): the release contract needs every prefix up to the last, with
-- no gap. The renumber rewrote the number everywhere it appears in this file,
-- as 0155 and 0156 were renumbered: the file name, this header, the refusal
-- and notice texts ("0171: ..."), the dollar-quote tags and the audit labels
-- (correlation_id '0171-outreach-sensitive-tests', source_system 'hid-0171',
-- details.migration '0171'), with the suites and the rehearsal that name
-- them. No function or trigger body here names a migration number, so every
-- md5 stayed; the file's sha256 changed, and with it the ledger entry
-- (scripts/verify-migration-ledger.mjs), release/config/components.json, the
-- staging ledger test and the declaration. The declaration in
-- config/production-schema-compatibility.json is signed separately: its
-- reviewed_by stays empty until the owner signs this file under this number.
--
-- Owner decisions (D-Eminence, 17 December 2026), verbatim:
--   "yes add respiration, HIV, AID and hepatitis A, B, C and others if theres
--    any"; then "ok go ahead"; "give genotype its own protected field";
--   "Switch ON Hepatitis A".
-- The DPO, relayed by the owner verbatim: "Approved recording these sensitive
-- results under those safeguards": a separate consent tick per test (replaced
-- by the owner's decision below: the registration's consent covers them); results
-- visible only to the team that recorded them and to clinicians; never in
-- exports, notes, the AI chat or error reports; a switch set per outreach
-- group or hospital (facility), OFF by default. Later, relayed verbatim ("build
-- these"): "The switch is set per outreach group or hospital ... It can only
-- be turned on once that group or hospital has a named trained HIV testing
-- counsellor and its referral clinics recorded." The DPO then said "add those
-- to outreach", and the owner decided (verbatim, 17 December 2026): "let any
-- outreach groups can now with no tester expilicity requires as we already
-- have system examining all outreachs that will be running on our platfrom".
-- So outreach groups record these results too, with no separate tester role:
-- their organisers and, by the owner's same decision restated on 17
-- December 2026, their volunteers (S4). The owner's latest
-- decision on the switch (verbatim, 17 December 2026, DPO signed): "Auto
-- Switching a test on for all groups signup, no separate switch on should ne
-- required (DPO SIGNED)". It supersedes the per-facility switch-on and its
-- conditions above (the named counsellor, the referral clinics and both
-- approvals before a test goes on): every test is on everywhere from this
-- file, and the referral clinic is typed with each reactive or positive
-- result (referred_to).
-- The clinical lead signed this off on 17 December 2026 (#258): "All seven
-- sensitive tests on by default, recordable by any group member: yes, with
-- one blocking condition": each HIV, syphilis, HBsAg and anti-HCV result
-- other than not_done names who did the test and the counselling, with a tick
-- that they are trained to do it (for HIV, a trained HTS provider). The owner
-- decided against enforcing it the same day (verbatim, 17 December 2026):
-- "Remember "trained tester" rule should not be enforce. Not trained tester
-- required cause they are all with our own verification methods". So
-- trained-tester status is not enforced in the app, because the organisation
-- verifies its testers itself; the clinical lead had asked for it. The two
-- columns stay, optional (counsellor_name and tester_trained, S1), and no
-- check names them.
-- The owner then widened that decision (verbatim, 17 December 2026): "Yeah
-- it's optional but you're not writing "optional" to the front. Just make
-- sure no field is required not to be able to summit. Cause multiple people
-- can be imputing things on the same simultaneously or after the other. They
-- should be able to save at any point". So nothing a person leaves empty
-- stops a save here or in outreach-api: the tester's name, HIV pre-test
-- counselling, a reactive or positive result's follow-up (given in person,
-- post-test counselling, referred to), the consent method and notice version
-- and the guardian's name are all optional; the website still shows those
-- prompts and the advice, and never blocks on them. The owner then decided
-- (verbatim, 17 December 2026): "Remove the consent tick, the age tick box at
-- the registration covers it". So the registration's own consent covers the
-- sensitive tests, replacing the per-test consent tick the DPO had approved
-- (the DPO is being told): consented stays as an optional answer (not null,
-- as the website sends it) and no result needs it, and no check ties the
-- consent method, notice version or guardian's name to it. Kept: each
-- test's results, the lengths and shapes, pre-test counselling with the HIV
-- test only, and the owner's OFF list. A pregnancy test is refused only for a
-- registration recorded as male: a registration's sex defaults to unknown
-- and never changes (0116), so the clinical lead's earlier female-only rule
-- kept a woman registered without a sex from ever having a result.
-- The clinical lead also confirmed the age of consent, 18: under 18 a parent
-- or legal guardian consents (the website's wording; no "mature minor"
-- exception), which the API does not hold. The clinical lead's earlier review
-- of the same day ("approve with changes"): one consent tick per test
-- (replaced, above); a reactive or positive result needs its own ticks (given
-- in person, post-test counselling) and where the person was referred (the
-- website asks for them; by the owner's decision above they never stop a
-- save); a parent or legal guardian consents below the age of consent;
-- switching a test on needs a named, trained HTS provider and the referral
-- sites (superseded by the owner's decision above); results are seen
-- by the tester and the clinicians caring for the person, not the registration
-- desk or the blood pressure station (the owner chose to let outreach groups
-- read and record them too, and the sign-off accepts that: S4).
-- "AIDS" gets no field: it is a clinical stage, not a test result; the HIV
-- rapid test is recorded instead. Hepatitis A IgM is a full test ("Switch ON
-- Hepatitis A"): the clinical lead would leave it out of screening and gave
-- its wording (reactive: see a clinician today). Like every test here it is
-- on everywhere unless the owner switches it off at a facility (S2).
-- Genotype (haemoglobin genotype: AA, AS, AC,
-- SS, SC, CC) is a protected test here too ("give genotype its own protected
-- field"); genotype typed into a screening's "Outcome or advice" text before
-- this release stays there as text.
--
-- WHAT IT ADDS (nothing existing changes, except the rows named in S4)
-- S1 outreach.registration_sensitive_tests: one row per (registration case,
--    test), primary key (registration_case_id, test):
--      test: 'hiv' | 'hbsag' | 'anti_hcv' | 'anti_hav_igm' | 'syphilis' |
--        'pregnancy' | 'genotype'
--      result: 'non_reactive' | 'reactive' | 'invalid' | 'not_done' for the
--        rapid tests; 'positive' | 'negative' | 'invalid' | 'not_done' for
--        pregnancy; 'AA' | 'AS' | 'AC' | 'SS' | 'SC' | 'CC' | 'invalid' |
--        'not_done' for genotype (registration_sensitive_tests_result_ck)
--      consented: an optional answer that the person (or a parent or
--        guardian) agreed to this test (not null; no result needs it: the
--        registration's consent covers the sensitive tests, the owner's
--        decision above); consent_method ('self' | 'guardian'),
--        consent_notice_version (the website's versioned sensitive-test
--        notice) and guardian_name (1-100), each optional
--      hiv_pretest_counselled: HIV only, optional
--        (registration_sensitive_tests_hiv_counselling_ck)
--      repeated_after_invalid: this result is a repeat with a new kit after an
--        invalid one
--      result_given_in_person, posttest_counselled and referred_to (1-200):
--        the follow-up of a reactive or positive result, each optional (the
--        website asks for them)
--      tester_name (1-100), optional
--      counsellor_name (1-100): who did the test and the counselling (may be
--        the tester), optional, and tester_trained (not null, default
--        false): an optional tick that they are trained to test and counsel
--        for this test. Neither is required for any test: the owner decided
--        on 17 December 2026 that trained-tester status is not enforced in
--        the app, because the organisation verifies its testers itself (the
--        clinical lead had asked for it, above)
--      version (per row: 1 on insert, + 1 on each update), set_version (the
--        case's set version at which this row was last written; outreach-api
--        answers the set's version as the highest of its rows and writes every
--        changed row at the next one), recorded/updated at and by (account and
--        membership), the last Idempotency-Key and request digest, as 0118.
--      facility_id: the case's facility (the trigger's rule below), and a
--        real one by its own foreign key to identity.facilities, as the OFF
--        list's (registration_sensitive_tests_facility_fk, on delete restrict)
--    Trigger outreach.validate_registration_sensitive_tests (SECURITY
--    DEFINER, search_path pg_catalog, pg_temp), 0118's rules: the case exists
--    at the session facility and is not redacted (55000
--    OUTREACH_REGISTRATION_REDACTED), its outreach group is not suspended
--    (55000 OUTREACH_ORGANISER_SUSPENDED), the session's own account and
--    membership record it (42501 OUTREACH_SENSITIVE_TESTS_ACTOR_MISMATCH), an
--    insert is version 1 and an update the next version with a higher
--    set_version and the case, test, facility and first recording unchanged
--    (23514 OUTREACH_SENSITIVE_TESTS_VERSION_INVALID); only a retention run
--    deletes (55000 OUTREACH_SENSITIVE_TESTS_IMMUTABLE). Added: a row for a
--    test the owner switched off at the case's facility is refused with 55000
--    OUTREACH_SENSITIVE_TEST_OFF (detail: the test), except an update to
--    not_done (a stored result may be withdrawn after its test is switched
--    off); a pregnancy test for a registration recorded as male is refused
--    with 23514 OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE (female, unknown and
--    other are allowed). The trigger reads the case for share, so a
--    redaction cannot commit between its check and the write.
--    Row-level security, forced: read with outreach.sensitive-test.read,
--    insert and update with outreach.sensitive-test.write, at the case's
--    facility for direct care (outreach.context_allows), and only for a case
--    the session can see (restrictive: its facility and a campaign's members
--    only, 0045). No delete but a retention or support redaction, as the
--    owner. Redaction: when a registration is redacted (0116's sweep, or
--    support), its rows here are deleted in the same transaction
--    (outreach.registration_case_sensitive_tests_redact). No history table: a
--    correction overwrites the row, as screenings do.
-- S2 outreach.sensitive_test_settings: the owner's emergency OFF list, one
--    row per facility (an outreach group's or a hospital's), primary key
--    facility_id. No row: every test on there (the owner's decision above).
--    disabled_tests is a subset of {hiv, hbsag, anti_hcv, anti_hav_igm,
--    syphilis, pregnancy, genotype} (sensitive_test_settings_tests_ck);
--    reason (1-500) is required whenever it is not empty
--    (sensitive_test_settings_reason_ck); changed_at is set on every change.
--    Owner-only: row-level security enabled, nothing granted to any runtime,
--    so only the schema owner switches a test off at a facility:
--      insert into outreach.sensitive_test_settings (facility_id,
--        disabled_tests, reason)
--      values ('<facility>', '{hiv}', '<why>')
--    and on again by emptying the list (or deleting the row). No deploy is
--    needed. outreach.sensitive_tests_enabled(facility uuid) (text[], STABLE,
--    SECURITY DEFINER, search_path pg_catalog) answers the seven tests minus
--    that facility's disabled_tests, in a fixed order; EXECUTE to
--    hid_outreach_runtime only (outreach-api reads it to refuse early and to
--    say what it offers); the trigger reads it as the owner. This file writes
--    no settings row: every test is on everywhere.
-- S3 auth.permissions: outreach.sensitive-test.read and
--    outreach.sensitive-test.write.
-- S4 auth.role_permissions: both codes to clinician and nurse (a hospital's
--    or clinic's) and to outreach_organiser and outreach_volunteer (an
--    outreach group's), eight rows. No new role and no tester role (the
--    owner's decision above, restated on 17 December 2026 for the volunteer,
--    verbatim: "let any outreach groups can now with no tester expilicity
--    requires"). 0115's fence governs which roles may be granted where, not
--    which codes a role holds, so it is unchanged; the only rule on outreach
--    roles' codes (the organiser sign-up suite) is that they are outreach.*
--    codes, which these are. The volunteer already holds
--    outreach.registration.read and .write (0115), which the restrictive case
--    policy needs. Open pull request hid-system#351's 0174 refuses to apply
--    unless outreach_volunteer holds exactly 0115's three codes, and checks
--    that its new role's codes equal the volunteer's: that precondition must
--    accept these two codes too (its author is changing #351; this file does
--    not touch it). Not to receptionist, admin, org_admin,
--    org_admin_awaiting_review, doctor (who lost Outreach in 0136) or any
--    other role (#351's community_health_worker included, unless #351 itself
--    grants them).
-- S5 audit.events: ten rows as the system actor: auth.permission.add for
--    each code and auth.role-permission.add for each role row (ids and codes
--    only).
-- Grants: SELECT, INSERT and UPDATE on the results and EXECUTE on
-- outreach.sensitive_tests_enabled(uuid) to hid_outreach_runtime (here, and
-- the same block appended to runtime-grants.sql); nothing on the settings,
-- the trigger functions or the redaction; no DELETE for any runtime.
-- Not changed: 0115's fence (identity.enforce_outreach_tenant_roles),
-- auth.membership_has_permission and outreach.context_allows (their md5 is
-- checked, not changed), 0118's and 0170's table, triggers and policies,
-- every other role row.
--
-- Locks, taken first, NOWAIT: SHARE ROW EXCLUSIVE on auth.permissions,
-- auth.role_permissions (other writers wait; readers, each request's
-- permission check included, go on), outreach.registration_cases (the
-- foreign key and the redaction trigger; reads and the screening go on,
-- registrations wait) and identity.facilities (the results' and the
-- settings' foreign keys; reads go on); ROW EXCLUSIVE on audit.events; ROW SHARE on auth.roles and on
-- the tables the audit rows' foreign keys check (auth.accounts,
-- identity.staff_facility_memberships, identity.organizations,
-- identity.patients). 50 attempts 100 ms apart (about 5 seconds), else 55P03
-- "...stayed busy for 5 seconds; nothing applied; run the release again at a
-- quieter time"; one attempt and that refusal at once ("...so it does not
-- wait; ...") when the transaction already holds an earlier migration's
-- strong locks (the runner's dry run). Both are the runner's retryable busy
-- refusals.
--
-- Undo (not in the ledger; a migration only if the owner signs it): drop the
-- redaction trigger, the two tables and the four functions; delete the eight
-- role rows and the two codes. Turning a test off at a facility is only the
-- owner's insert or update of its settings row (S2).
--
-- Steps: 0. preconditions; 1. locks; 2. S1; 3. S2; 4. owners, policies and
-- grants; 5. S3-S5; 6. post-checks.

-- 0. Preconditions (55000, nothing applied).
do $pre0171$
declare
  present integer;
  missing text;
begin
  if to_regclass('outreach.registration_screenings') is null
     or not exists (select 1 from pg_attribute where attrelid = 'outreach.registration_screenings'::regclass
                     and attname = 'glucose_meter_limit' and not attisdropped)
     or to_regclass('outreach.registration_redactions') is null
     or to_regprocedure('outreach.organiser_tenant_state(uuid)') is null
     or to_regprocedure('outreach.privileged_run_active(text)') is null then
    raise exception using errcode = '55000', message = '0171: 0115, 0116, 0118 and 0170 must be applied first';
  end if;
  select (to_regclass('outreach.registration_sensitive_tests') is not null)::integer
       + (to_regclass('outreach.sensitive_test_settings') is not null)::integer
       + (to_regprocedure('outreach.sensitive_tests_enabled(uuid)') is not null)::integer
       + (select count(*) from auth.permissions where code in ('outreach.sensitive-test.read', 'outreach.sensitive-test.write'))::integer
       + (select count(*) from auth.role_permissions
           where permission_code in ('outreach.sensitive-test.read', 'outreach.sensitive-test.write'))::integer
       + (select count(*) from audit.events where correlation_id = '0171-outreach-sensitive-tests')::integer
    into present;
  if present > 0 then
    if present = 3 + 2 + 8 + 10
       and (select string_agg(role_code || '/' || permission_code, ',' order by role_code collate "C",
                              permission_code collate "C")
              from auth.role_permissions
             where permission_code in ('outreach.sensitive-test.read', 'outreach.sensitive-test.write'))
           = 'clinician/outreach.sensitive-test.read,clinician/outreach.sensitive-test.write,'
             || 'nurse/outreach.sensitive-test.read,nurse/outreach.sensitive-test.write,'
             || 'outreach_organiser/outreach.sensitive-test.read,outreach_organiser/outreach.sensitive-test.write,'
             || 'outreach_volunteer/outreach.sensitive-test.read,outreach_volunteer/outreach.sensitive-test.write' then
      raise exception using errcode = '55000', message = '0171: already applied';
    end if;
    raise exception using errcode = '55000',
      message = '0171: the schema is not in the reviewed state (some of 0171''s tables, function, codes, role rows '
        || 'or audit rows exist, with other content than 0171 leaves); nothing applied';
  end if;
  select string_agg(code, ', ' order by code) into missing
    from (values ('clinician'), ('nurse'), ('outreach_organiser'), ('outreach_volunteer')) wanted(code)
   where not exists (select 1 from auth.roles role_row where role_row.code = wanted.code and role_row.active);
  if missing is not null then
    raise exception using errcode = '55000', message = '0171: role missing or inactive: ' || missing;
  end if;
  -- The four roles already hold Outreach registrations (0024, 0038, 0115), which the restrictive case policy needs.
  if (select count(*) from auth.role_permissions
       where role_code in ('clinician', 'nurse', 'outreach_organiser', 'outreach_volunteer')
         and permission_code in ('outreach.registration.read', 'outreach.registration.write')) <> 8 then
    raise exception using errcode = '55000',
      message = '0171: clinician, nurse, outreach_organiser and outreach_volunteer do not all hold '
        || 'outreach.registration.read and .write; nothing applied';
  end if;
  -- The permission check and the Outreach context check read the role rows on every request; not changed here.
  if (select md5(proc.prosrc) from pg_proc proc
       where proc.oid = to_regprocedure('auth.membership_has_permission(text,uuid,uuid,text)'))
       is distinct from '65e3eaff93fe729fd5c5b986b80c9dd6'
     or (select md5(proc.prosrc) from pg_proc proc
          where proc.oid = to_regprocedure('outreach.context_allows(uuid,text)'))
       is distinct from '1e0e660ba5fd9288f1c1aeca5a7137ac' then
    raise exception using errcode = '55000',
      message = '0171: auth.membership_has_permission or outreach.context_allows is not as reviewed; nothing applied';
  end if;
end
$pre0171$;

-- 1. Locks, NOWAIT.
do $lock0171$
declare
  attempt integer := 0;
  holding boolean := exists (
    select 1 from pg_locks held
      join pg_class relation on relation.oid = held.relation
      join pg_namespace namespace on namespace.oid = relation.relnamespace
     where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
       and held.database = (select database_row.oid from pg_database database_row
                             where database_row.datname = current_database())
       and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')
       and namespace.nspname <> 'migration');
begin
  loop
    attempt := attempt + 1;
    begin
      lock table auth.permissions, auth.role_permissions, outreach.registration_cases, identity.facilities
        in share row exclusive mode nowait;
      lock table audit.events in row exclusive mode nowait;
      lock table auth.roles, auth.accounts, identity.staff_facility_memberships, identity.organizations,
        identity.patients in row share mode nowait;
      exit;
    exception when lock_not_available then
      if holding then
        raise exception using errcode = '55P03',
          message = '0171: auth.permissions, auth.role_permissions, outreach.registration_cases, identity.facilities, '
            || 'audit.events or a table 0171''s rows check is busy, and this transaction already holds an earlier '
            || 'migration''s locks, so it does not wait; nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0171: auth.permissions, auth.role_permissions, outreach.registration_cases, identity.facilities, '
            || 'audit.events or a table 0171''s rows check stayed busy for 5 seconds; nothing applied; run the '
            || 'release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
end
$lock0171$;

-- 2. S1 The results, one row per test.
create table outreach.registration_sensitive_tests (
  registration_case_id uuid not null,
  test text not null
    check (test in ('hiv', 'hbsag', 'anti_hcv', 'anti_hav_igm', 'syphilis', 'pregnancy', 'genotype')),
  facility_id uuid not null,
  result text not null,
  consented boolean not null,
  consent_method text check (consent_method in ('self', 'guardian')),
  guardian_name text check (length(btrim(guardian_name)) between 1 and 100),
  consent_notice_version text check (consent_notice_version ~ '^[a-z0-9][a-z0-9.-]{2,63}$'),
  hiv_pretest_counselled boolean,
  repeated_after_invalid boolean not null default false,
  result_given_in_person boolean,
  posttest_counselled boolean,
  referred_to text check (length(btrim(referred_to)) between 1 and 200),
  tester_name text check (length(btrim(tester_name)) between 1 and 100),
  counsellor_name text check (length(btrim(counsellor_name)) between 1 and 100),
  tester_trained boolean not null default false,
  version integer not null check (version > 0),
  set_version integer not null check (set_version > 0),
  recorded_at timestamptz not null default clock_timestamp(),
  recorded_by_account_id uuid not null,
  recorded_by_membership_id uuid not null,
  updated_at timestamptz not null default clock_timestamp(),
  updated_by_account_id uuid not null,
  updated_by_membership_id uuid not null,
  idempotency_key text not null check (idempotency_key ~ '^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$'),
  request_sha256 char(64) not null check (request_sha256 ~ '^[0-9a-f]{64}$'),
  constraint registration_sensitive_tests_pkey primary key (registration_case_id, test),
  constraint registration_sensitive_tests_case_fk foreign key (registration_case_id)
    references outreach.registration_cases(id) on delete restrict,
  constraint registration_sensitive_tests_facility_fk foreign key (facility_id)
    references identity.facilities(id) on delete restrict,
  constraint registration_sensitive_tests_result_ck check (
    (test = 'pregnancy' and result in ('positive', 'negative', 'invalid', 'not_done'))
    or (test = 'genotype' and result in ('AA', 'AS', 'AC', 'SS', 'SC', 'CC', 'invalid', 'not_done'))
    or (test not in ('pregnancy', 'genotype') and result in ('non_reactive', 'reactive', 'invalid', 'not_done'))),
  -- Nothing a person leaves empty stops a save (the owner's decisions of 17 December 2026); the consent tick is an
  -- optional answer, as the registration's consent covers the sensitive tests.
  constraint registration_sensitive_tests_hiv_counselling_ck check (test = 'hiv' or hiv_pretest_counselled is null)
);

comment on table outreach.registration_sensitive_tests is
  '0171: sensitive test results of an outreach registration, one row per test (HIV, hepatitis B surface antigen, hepatitis C antibody and hepatitis A IgM rapid tests, syphilis rapid test, urine pregnancy test, haemoglobin genotype), each optionally with its own consent answer (the registration''s consent covers the sensitive tests: the owner''s decision of 17 December 2026), the tester, who did the test and the counselling and a tick that they are trained (never required: the owner decided on 17 December 2026 that trained-tester status is not enforced in the app, because the organisation verifies its testers itself), HIV pre-test counselling and, for a reactive or positive result, the result given in person, post-test counselling and the referral. Read and written only with outreach.sensitive-test.read / .write (clinician, nurse, outreach_organiser, outreach_volunteer), at the case''s facility for a case the session can see; a row for a test the owner switched off at that facility (outreach.sensitive_test_settings) is refused. Deleted when the registration is redacted. Never exported.';

create function outreach.validate_registration_sensitive_tests()
returns trigger language plpgsql security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  actor_account uuid := platform.current_account_id();
  actor_membership uuid := platform.current_membership_id();
  case_facility uuid;
  case_sex text;
begin
  if tg_op = 'DELETE' then
    if not outreach.privileged_run_active('retention') then
      raise exception using errcode = '55000', message = 'OUTREACH_SENSITIVE_TESTS_IMMUTABLE';
    end if;
    return old;
  end if;
  select case_row.facility_id, case_row.sex into case_facility, case_sex
    from outreach.registration_cases case_row where case_row.id = new.registration_case_id for share;
  if case_facility is null or case_facility is distinct from new.facility_id
     or new.facility_id is distinct from platform.current_facility_id() then
    raise exception using errcode = '23514', message = 'OUTREACH_REGISTRATION_NOT_FOUND';
  end if;
  if exists (select 1 from outreach.registration_redactions redaction
              where redaction.registration_case_id = new.registration_case_id) then
    raise exception using errcode = '55000', message = 'OUTREACH_REGISTRATION_REDACTED';
  end if;
  if outreach.organiser_tenant_state(new.facility_id) = 'suspended' then
    raise exception using errcode = '55000', message = 'OUTREACH_ORGANISER_SUSPENDED';
  end if;
  if actor_account is null or actor_membership is null
     or new.updated_by_account_id is distinct from actor_account
     or new.updated_by_membership_id is distinct from actor_membership then
    raise exception using errcode = '42501', message = 'OUTREACH_SENSITIVE_TESTS_ACTOR_MISMATCH';
  end if;
  -- A test the owner switched off at the case's facility (its settings row) is refused. A stored result may be
  -- withdrawn (updated to not_done) after its test is switched off.
  if not (new.test = any (outreach.sensitive_tests_enabled(new.facility_id)))
     and (tg_op = 'INSERT' or new.result <> 'not_done') then
    raise exception using errcode = '55000', message = 'OUTREACH_SENSITIVE_TEST_OFF', detail = new.test;
  end if;
  if new.test = 'pregnancy' and case_sex = 'male' then
    raise exception using errcode = '23514', message = 'OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE';
  end if;
  if tg_op = 'INSERT' then
    if new.version is distinct from 1
       or new.recorded_by_account_id is distinct from actor_account
       or new.recorded_by_membership_id is distinct from actor_membership then
      raise exception using errcode = '23514', message = 'OUTREACH_SENSITIVE_TESTS_VERSION_INVALID';
    end if;
    new.recorded_at := clock_timestamp();
    new.updated_at := new.recorded_at;
    return new;
  end if;
  if new.version is distinct from old.version + 1
     or new.set_version <= old.set_version
     or new.registration_case_id is distinct from old.registration_case_id
     or new.test is distinct from old.test
     or new.facility_id is distinct from old.facility_id
     or new.recorded_at is distinct from old.recorded_at
     or new.recorded_by_account_id is distinct from old.recorded_by_account_id
     or new.recorded_by_membership_id is distinct from old.recorded_by_membership_id then
    raise exception using errcode = '23514', message = 'OUTREACH_SENSITIVE_TESTS_VERSION_INVALID';
  end if;
  new.updated_at := clock_timestamp();
  return new;
end
$$;

create trigger registration_sensitive_tests_validate
  before insert or update or delete on outreach.registration_sensitive_tests
  for each row execute function outreach.validate_registration_sensitive_tests();

alter table outreach.registration_sensitive_tests enable row level security;
alter table outreach.registration_sensitive_tests force row level security;

-- A redacted registration's sensitive results are deleted in the same transaction (the redaction update, in a
-- retention run), as 0118 deletes its screening.
create function outreach.registration_case_sensitive_tests_redact()
returns trigger language plpgsql security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  if outreach.privileged_run_active('retention') and new.full_name = '[redacted]' then
    delete from outreach.registration_sensitive_tests sensitive
     where sensitive.registration_case_id = new.id;
  end if;
  return null;
end
$$;

create trigger outreach_registration_sensitive_tests_redact
  after update of full_name on outreach.registration_cases
  for each row execute function outreach.registration_case_sensitive_tests_redact();

-- 3. S2 The owner's per-facility OFF list; no row = every test on.
create table outreach.sensitive_test_settings (
  facility_id uuid not null,
  disabled_tests text[] not null default '{}'::text[],
  reason text check (length(btrim(reason)) between 1 and 500),
  changed_at timestamptz not null default clock_timestamp(),
  constraint sensitive_test_settings_pkey primary key (facility_id),
  constraint sensitive_test_settings_facility_fk foreign key (facility_id)
    references identity.facilities(id) on delete restrict,
  constraint sensitive_test_settings_tests_ck check (
    disabled_tests <@ array['hiv', 'hbsag', 'anti_hcv', 'anti_hav_igm', 'syphilis', 'pregnancy', 'genotype']::text[]
    and array_position(disabled_tests, null) is null
    and coalesce(array_ndims(disabled_tests), 1) = 1),
  constraint sensitive_test_settings_reason_ck check (cardinality(disabled_tests) = 0 or reason is not null)
);
alter table outreach.sensitive_test_settings enable row level security;
revoke all on outreach.sensitive_test_settings from public;

comment on table outreach.sensitive_test_settings is
  '0171: the owner''s emergency OFF list of outreach sensitive tests at a facility (an outreach group''s or a hospital''s): disabled_tests, a subset of hiv, hbsag, anti_hcv, anti_hav_igm, syphilis, pregnancy, genotype, with the reason. No row: every test on (owner decision of 17 December 2026, DPO signed). Owner-only: no runtime privilege. changed_at is set on every change.';

create function outreach.sensitive_test_settings_stamp()
returns trigger language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  new.changed_at := clock_timestamp();
  return new;
end
$$;

create trigger sensitive_test_settings_stamp
  before insert or update on outreach.sensitive_test_settings
  for each row execute function outreach.sensitive_test_settings_stamp();

create function outreach.sensitive_tests_enabled(requested_facility_id uuid)
returns text[] language sql stable security definer
set search_path = pg_catalog
as $$
  select array(
    select all_tests.test
      from unnest(array['hiv', 'hbsag', 'anti_hcv', 'anti_hav_igm', 'syphilis', 'pregnancy', 'genotype']::text[])
           with ordinality all_tests(test, position)
     where not exists (select 1 from outreach.sensitive_test_settings settings
                        where settings.facility_id = requested_facility_id
                          and all_tests.test = any (settings.disabled_tests))
     order by all_tests.position)
$$;

comment on function outreach.sensitive_tests_enabled(uuid) is
  '0171: the outreach sensitive tests on at a facility: all seven (hiv, hbsag, anti_hcv, anti_hav_igm, syphilis, pregnancy, genotype, in that order) minus those the owner switched off there (outreach.sensitive_test_settings); EXECUTE for the Outreach runtime only.';

-- 4. Owners, policies and grants.
do $own0171$
declare
  outreach_owner name := (select pg_get_userbyid(relowner) from pg_class where oid = 'outreach.campaigns'::regclass);
begin
  if outreach_owner <> current_user then
    execute format('alter table outreach.registration_sensitive_tests owner to %I', outreach_owner);
    execute format('alter table outreach.sensitive_test_settings owner to %I', outreach_owner);
    execute format('alter function outreach.validate_registration_sensitive_tests() owner to %I', outreach_owner);
    execute format('alter function outreach.registration_case_sensitive_tests_redact() owner to %I', outreach_owner);
    execute format('alter function outreach.sensitive_test_settings_stamp() owner to %I', outreach_owner);
    execute format('alter function outreach.sensitive_tests_enabled(uuid) owner to %I', outreach_owner);
  end if;
  -- A redaction (a retention run: the sweep or support) deletes as the owner, and reads the rows it deletes.
  execute format('create policy registration_sensitive_tests_redact on outreach.registration_sensitive_tests '
    || 'for delete to %I using (outreach.privileged_run_active(''retention''))', outreach_owner);
  execute format('create policy registration_sensitive_tests_redact_read on outreach.registration_sensitive_tests '
    || 'for select to %I using (outreach.privileged_run_active(''retention''))', outreach_owner);
end
$own0171$;

create policy registration_sensitive_tests_read on outreach.registration_sensitive_tests for select
  using (outreach.context_allows(facility_id, 'outreach.sensitive-test.read'));
create policy registration_sensitive_tests_insert on outreach.registration_sensitive_tests for insert
  with check (outreach.context_allows(facility_id, 'outreach.sensitive-test.write'));
create policy registration_sensitive_tests_update on outreach.registration_sensitive_tests for update
  using (outreach.context_allows(facility_id, 'outreach.sensitive-test.write'))
  with check (outreach.context_allows(facility_id, 'outreach.sensitive-test.write'));
-- Only for a case the session can see (the case's own policies: its facility, and a campaign's members only).
create policy registration_sensitive_tests_case_visible on outreach.registration_sensitive_tests as restrictive for all
  using (outreach.privileged_run_active('retention')
         or exists (select 1 from outreach.registration_cases case_row
                     where case_row.id = registration_sensitive_tests.registration_case_id))
  with check (exists (select 1 from outreach.registration_cases case_row
                       where case_row.id = registration_sensitive_tests.registration_case_id));

revoke all on outreach.registration_sensitive_tests from public;
revoke all on function outreach.validate_registration_sensitive_tests(),
  outreach.registration_case_sensitive_tests_redact(), outreach.sensitive_test_settings_stamp(),
  outreach.sensitive_tests_enabled(uuid) from public;

-- Grants (here and in runtime-grants.sql).
do $grant0171$
begin
  if exists (select 1 from pg_roles where rolname = 'hid_outreach_runtime') then
    grant select, insert, update on outreach.registration_sensitive_tests to hid_outreach_runtime;
    grant execute on function outreach.sensitive_tests_enabled(uuid) to hid_outreach_runtime;
  end if;
end
$grant0171$;

-- 5. S3-S5 The codes, the role rows and their audit rows.
do $codes0171$
declare
  correlation constant text := '0171-outreach-sensitive-tests';
  reason_text constant text := 'Owner decision (17 December 2026) and the DPO''s approval: outreach sensitive test '
    || 'results, recorded and read by clinicians, nurses, outreach organisers and outreach volunteers';
  rows_before text;
  item record;
begin
  select string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' ' || grant_row.granted_at::text, ','
                    order by grant_row.role_code collate "C", grant_row.permission_code collate "C")
    into rows_before from auth.role_permissions grant_row;
  insert into auth.permissions (code, description) values
    ('outreach.sensitive-test.read', 'Read the sensitive test results of facility-scoped Outreach registrations'),
    ('outreach.sensitive-test.write', 'Record the sensitive test results of facility-scoped Outreach registrations');
  insert into auth.role_permissions (role_code, permission_code) values
    ('clinician', 'outreach.sensitive-test.read'),
    ('clinician', 'outreach.sensitive-test.write'),
    ('nurse', 'outreach.sensitive-test.read'),
    ('nurse', 'outreach.sensitive-test.write'),
    ('outreach_organiser', 'outreach.sensitive-test.read'),
    ('outreach_organiser', 'outreach.sensitive-test.write'),
    ('outreach_volunteer', 'outreach.sensitive-test.read'),
    ('outreach_volunteer', 'outreach.sensitive-test.write');
  for item in select code from (values ('outreach.sensitive-test.read'), ('outreach.sensitive-test.write')) codes(code)
      loop
    insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use,
      reason, provenance, source_system, details)
    values (correlation, 'system', 'auth.permission.add', 'success', 'permission', item.code, 'healthcare-operations',
            reason_text, 'migration', 'hid-0171',
            jsonb_build_object('permissionCode', item.code, 'migration', '0171'));
  end loop;
  insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use,
    reason, provenance, source_system, details)
  select correlation, 'system', 'auth.role-permission.add', 'success', 'role-permission',
         grant_row.role_code || '/' || grant_row.permission_code, 'healthcare-operations', reason_text, 'migration',
         'hid-0171', jsonb_build_object('roleCode', grant_row.role_code, 'permissionCode', grant_row.permission_code,
           'migration', '0171')
    from auth.role_permissions grant_row
   where grant_row.permission_code in ('outreach.sensitive-test.read', 'outreach.sensitive-test.write')
   order by grant_row.role_code collate "C", grant_row.permission_code collate "C";
  -- Every other role row unchanged.
  if (select string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' ' || grant_row.granted_at::text,
                        ',' order by grant_row.role_code collate "C", grant_row.permission_code collate "C")
        from auth.role_permissions grant_row
       where grant_row.permission_code not in ('outreach.sensitive-test.read', 'outreach.sensitive-test.write'))
     is distinct from rows_before then
    raise exception using errcode = '55000', message = '0171: post-check failed: another role row changed';
  end if;
end
$codes0171$;

-- 6. Post-checks.
do $post0171$
declare
  table_owner oid := (select relowner from pg_class where oid = 'outreach.registration_sensitive_tests'::regclass);
begin
  if (select string_agg(role_code || '/' || permission_code, ',' order by role_code collate "C",
                        permission_code collate "C")
        from auth.role_permissions
       where permission_code in ('outreach.sensitive-test.read', 'outreach.sensitive-test.write'))
     is distinct from 'clinician/outreach.sensitive-test.read,clinician/outreach.sensitive-test.write,'
       || 'nurse/outreach.sensitive-test.read,nurse/outreach.sensitive-test.write,'
       || 'outreach_organiser/outreach.sensitive-test.read,outreach_organiser/outreach.sensitive-test.write,'
       || 'outreach_volunteer/outreach.sensitive-test.read,outreach_volunteer/outreach.sensitive-test.write'
     or (select count(*) from auth.permissions
          where code in ('outreach.sensitive-test.read', 'outreach.sensitive-test.write') and active) <> 2
     or (select count(*) from audit.events where correlation_id = '0171-outreach-sensitive-tests') <> 10 then
    raise exception using errcode = '55000', message = '0171: post-check failed: the codes, role rows or audit rows';
  end if;
  if exists (select 1 from outreach.sensitive_test_settings) then
    raise exception using errcode = '55000', message = '0171: post-check failed: a sensitive test is switched off';
  end if;
  if not exists (select 1 from pg_class where oid = 'outreach.registration_sensitive_tests'::regclass
                  and relrowsecurity and relforcerowsecurity)
     or not exists (select 1 from pg_class where oid = 'outreach.sensitive_test_settings'::regclass and relrowsecurity)
     or (select count(*) from pg_proc
          where oid in ('outreach.validate_registration_sensitive_tests()'::regprocedure,
                        'outreach.registration_case_sensitive_tests_redact()'::regprocedure,
                        'outreach.sensitive_tests_enabled(uuid)'::regprocedure)
            and prosecdef and proowner = table_owner) <> 3 then
    raise exception using errcode = '55000',
      message = '0171: post-check failed: row-level security or the functions'' owner and SECURITY DEFINER';
  end if;
  if exists (select 1 from pg_roles role_row
              where role_row.rolname like 'hid\_%' and role_row.oid <> table_owner
                and (has_table_privilege(role_row.oid, 'outreach.registration_sensitive_tests', 'DELETE')
                     or has_table_privilege(role_row.oid, 'outreach.sensitive_test_settings',
                                            'SELECT,INSERT,UPDATE,DELETE')
                     or has_function_privilege(role_row.oid, 'outreach.validate_registration_sensitive_tests()',
                                               'EXECUTE')
                     or has_function_privilege(role_row.oid, 'outreach.registration_case_sensitive_tests_redact()',
                                               'EXECUTE'))) then
    raise exception using errcode = '55000',
      message = '0171: post-check failed: a runtime role may delete results, touch the settings or run a trigger function';
  end if;
  if exists (select 1 from pg_roles where rolname = 'hid_outreach_runtime')
     and (not has_table_privilege('hid_outreach_runtime', 'outreach.registration_sensitive_tests', 'SELECT,INSERT,UPDATE')
          or not has_function_privilege('hid_outreach_runtime', 'outreach.sensitive_tests_enabled(uuid)', 'EXECUTE')) then
    raise exception using errcode = '55000', message = '0171: post-check failed: the Outreach runtime''s grants';
  end if;
  raise notice '0171: outreach sensitive test results (HIV, hepatitis B, C and A, syphilis, pregnancy, genotype), one row per test, for clinicians, nurses, outreach organisers and outreach volunteers; nothing left empty stops a save (trained-tester status not enforced; the registration''s consent covers the tests); every test on at every facility (no OFF row); two codes, eight role rows, ten audit rows.';
end
$post0171$;
