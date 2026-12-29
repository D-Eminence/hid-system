-- QA class B item B1 (provisional 0219): NIN at QA through the real QoreID.
-- A QA facility's desk checks a NIN with QoreID as a real desk does, a QA
-- account's own CAC check is a paid QoreID check, and every NIN answer,
-- holder and link stays on its own side: a NIN checked at QA never answers a
-- real desk and a real record never answers QA. The sealed demo facility
-- stays refused. Written on staging dc90a888 with QA item 1 (0215); it
-- applies after release J's 0170-0174 and QA class A's 0215-0218, none of
-- which replaces a body this file replaces or reads, or adds a trigger to a
-- table it adds one to. The number is provisional. No migration number
-- appears inside a function body this file writes, so renumbering keeps
-- every md5; its messages start with the number (the runner's dry run reads
-- a busy refusal by it), as 0174's and 0215's do. The declaration in
-- config/production-schema-compatibility.json is not part of this file.
--
-- Why: the owner, through the coordinator on 7 December 2026 (hid-system
-- #258): "QA NIN B" (option B, real QoreID), with the safeguards the
-- coordinator set inside that decision: each patient a QA desk creates is a
-- sealed QA patient in the same transaction (as an unknown record made there
-- is); the stored NIN answers (0137's guard and the desk's holder read) stay
-- per side; QA pays per check and the lookups are real, which the owner
-- accepted. 0123 G6q is lifted for a QA account's own NIN and CAC checks
-- only; 0098 G6 (demo) is kept.
--
-- HOW THE SIDES ARE KEPT APART: Identity keys a QA NIN's lookup HMAC with a
-- sub-key derived (HKDF) from the NIN lookup key, so every store keyed by the
-- lookup (both unique indexes, 0137's checks, leases and holds, 0138's "on
-- another record" read, the patient's own eligibility, the legacy crosswalk,
-- the sign-up reads, the advisory locks) is per side with no table, column
-- or index change. The database cannot compute an HMAC, so it checks the
-- side Identity declares in each transaction that charges a patient NIN
-- check or stores a lookup (hid.nin_lookup_side, set local: 'sealed_qa', or
-- nothing for the real side) against the account, patient or facility. Any
-- session can set the setting, so these checks catch a mismatch, not a
-- forger: the lookup key itself is Identity's.
--
-- WHAT IT DOES (nothing else)
-- N1 identity.qoreid_quota_counters_sealed_qa (0123's G6q body): a sealed QA
--    account's quota row is admitted for existing_cac and patient_nin only
--    (application_cac and connection_test stay refused, 42501
--    QOREID_QUOTA_PERMISSION_DENIED), and patient_nin only for a seeded QA
--    login (assurance source hid-sealed-qa), so that a login a QA outreach
--    group makes for a person outside (QA item B3) starts nothing that is
--    paid; a patient_nin row is admitted only when the declared side is the
--    account's side: a QA account with 'sealed_qa',
--    a real account with anything else, otherwise 42501
--    QOREID_QUOTA_SIDE_MISMATCH before QoreID is asked. So an Identity that
--    declares nothing (today's) never reaches QoreID for a QA patient. Its
--    trigger and its WHEN clause are unchanged; G6 is pinned unchanged.
-- N2 identity.patient_self_nin_eligibility (0092's body): a sealed QA login
--    (contact verified, assurance source hid-sealed-qa, a sealed QA patient:
--    the seeded QA logins) may bind a NIN as a sign-up patient does; a real
--    patient with that source, a QA patient with the sign-up's (a QA outreach
--    group's Health ID), and a demo login, stay denied. Its reads by
--    lookup (the identifiers, the legacy crosswalk) are per side already: a
--    QA login's lookup is the QA side's. bind_my_verified_nin calls it and is
--    not replaced.
-- N3 identity.enroll_registered_patient (0032's body): refused at a sealed QA
--    facility (right after the permission check) and for a sealed QA patient
--    at any desk (right after the patient is read), 42501
--    PATIENT_ENROLLMENT_SEALED_FACILITY: the new account would be a real
--    login on a sealed QA record. Real facilities and patients unchanged.
-- N4 identity.patients_sealed_qa_nin_registration() and its trigger
--    patients_sealed_qa_nin_registration, AFTER INSERT ON identity.patients
--    FOR EACH ROW WHEN (new.source_system = 'hid-nin-registration'): at the
--    sealed demo facility the insert statement fails (42501
--    NIN_REGISTRATION_SEALED_FACILITY); at a QA facility the patient just
--    written is added to identity.sealed_qa_members before the statement
--    ends. AFTER, not BEFORE: a row skipped by ON CONFLICT DO NOTHING (an
--    existing patient's id) fires no AFTER row trigger, so no real patient
--    can be sealed through it. The WHEN clause keeps it off every other
--    writer (unknown records, 0215's desk registration, which seals its own,
--    the QA seed, outreach Health IDs).
-- N5 identity.patient_identifiers_nin_lookup_side() and its trigger
--    patient_identifiers_nin_lookup_side, BEFORE INSERT ON
--    identity.patient_identifiers FOR EACH ROW WHEN (new.identifier_type =
--    'nin'): the declared side must be the patient's side (42501
--    NIN_LOOKUP_SIDE_MISMATCH, nothing written). No declaration is the real
--    side, so the public sign-up, the legacy paths and an old Identity are
--    unchanged. No command updates an identifier's patient, type or lookup.
-- N6 identity.registration_cases_nin_lookup_side() and its trigger
--    registration_cases_nin_lookup_side, BEFORE INSERT ON
--    identity.registration_cases FOR EACH ROW WHEN (new.nin_lookup_hmac IS NOT
--    NULL): the same, against the case's facility. A case without a NIN never
--    fires it; a case's facility and lookup cannot change (0011).
-- The three bodies are CREATE OR REPLACE from their live definitions with text
-- replacements, each anchor found exactly once, so owner, ACL, SECURITY
-- DEFINER, volatility, language and search_path stay as they are. The three
-- new functions are plpgsql, volatile, SECURITY DEFINER, search_path
-- pg_catalog, pg_temp, owned by the owner of identity.sealed_qa_members, with
-- EXECUTE revoked from PUBLIC and granted to no role (they run only as
-- triggers). Six comments say what changed. No table, column, index, policy,
-- grant or row changes, and no audit row is written.
--
-- Locks: SHARE ROW EXCLUSIVE on identity.patients, identity.patient_identifiers
-- and identity.registration_cases, in that order (CREATE TRIGGER takes it
-- anyway): their writers wait until this transaction commits (milliseconds);
-- their readers do not. ACCESS SHARE on identity.sealed_qa_members,
-- identity.patient_nin_links, identity.verification_evidence (the step 1d
-- reads) and platform.qoreid_quota_counters (its triggers are printed).
-- identity.patient_enrollments is not read (step 1d says why). All are taken
-- first, NOWAIT, in one attempt made up to 50 times 100 ms apart (about 5
-- seconds), then 55P03 "0219: ... stayed busy for 5 seconds; nothing applied;
-- run the release again at a quieter time"; when this transaction already
-- holds an earlier migration's locks that stop other sessions (the runner's
-- dry run applies every pending file in one transaction), one attempt, no
-- sleep ("... so it does not wait; nothing applied; ..."). Both are the busy
-- refusals the runner's dry run retries. An approval at a desk (its case row
-- locked, then a patient and an identifier written) cannot deadlock with this
-- file: one of the two waits for the other's commit, or this file gives up.
-- A concurrent replacement of one of the three bodies is not NOWAIT: the
-- runner's lock_timeout (5 s) ends it (55P03 lock timeout; nothing applied).
-- Measured with pg_locks before commit (qa-nin-qoreid-migration.integration.sql).
--
-- Before this file no QA patient, case, link or evidence holds a NIN: the
-- QA seeds write none, 0145 and 0215 register without one, the desk refuses
-- QA while QoreID is the provider, and a QA login's own check stops before
-- 0137's guard. Step 1d checks it, so nothing already written needs a change.
--
-- What waits: identity-api in the same pull request (the QA desk's NIN path,
-- the declarations, the per-side lookups; deploy it after this file is live);
-- the website's words (Lekan); the final number; the declaration.
--
-- Old services on this schema: today's identity-api still refuses a QA
-- desk's NIN check itself, so N4 and N6 never fire at QA; real desks and the
-- sign-up declare nothing, which N5 and N6 read as the real side; a QA
-- login's own NIN check passes its eligibility (N2) and, with nothing
-- declared, is refused at the quota (QOREID_QUOTA_SIDE_MISMATCH, 403)
-- before QoreID is called; the QA administrator's CAC check works (a CAC
-- has no side). This branch's identity-api on a schema without this file
-- reads the three triggers before it opens the QA desk, and finds them
-- missing. So either deploy order is safe; the house order is this file
-- first.
--
-- Undo (not in the ledger; by hand, only if the owner signs it), in one
-- transaction and in this order: LOCK TABLE identity.patients,
-- identity.patient_identifiers, identity.registration_cases IN ACCESS
-- EXCLUSIVE MODE NOWAIT (DROP TRIGGER's lock, so a busy table refuses at once
-- rather than queueing); DROP TRIGGER patients_sealed_qa_nin_registration ON
-- identity.patients, DROP TRIGGER patient_identifiers_nin_lookup_side ON
-- identity.patient_identifiers and DROP TRIGGER
-- registration_cases_nin_lookup_side ON identity.registration_cases, then drop
-- the three functions; then put the three bodies back from their definitions
-- with the replacements reversed (the post-check's reverse replacement gives
-- exactly the pinned before md5s) and their comments back as they were
-- (none); commit; redeploy the previous identity-api. The triggers go first
-- because identity-api opens the QA desk only while all three are in place
-- and fire: undone in separate transactions with the bodies first, the QA
-- desk would still read ready while N3 (no app login at QA) is already gone.
-- QA patients created meanwhile stay sealed QA patients
-- (membership is permanent), with their NIN rows and cases keyed on the QA
-- side, which no real lookup matches; stored QA answers expire within 91
-- days (0137's prune); the QA desk is refused again.
--
-- The whole file is one statement (do $qanin$), so whatever raises in it,
-- however the file is run, applies nothing:
-- 0. The applier is the owner of identity.patients or inherits from it
--    (42501); markers of the files whose objects it uses (55000): 0123
--    (identity.sealed_qa_members, G6q), 0137 (identity.qoreid_nin_checks),
--    0138 (identity.patient_nin_links) and 0215 (identity.register_patient_
--    without_nin holds qa_desk; not an md5, since a later QA item may
--    replace that body); one owner for the three bodies, the members table and
--    the three tables that get a trigger (42501); then the locks (above).
-- 1. Preconditions (55000; nothing applied):
--    a. not applied yet: "0219: already applied" when the three bodies are at
--       their after-md5s with their settings and comments and the three
--       functions and triggers are exactly this file's; "0219: the schema is
--       not in the reviewed state" when any body is at its after-md5 or
--       holds this file's text (QOREID_QUOTA_SIDE_MISMATCH,
--       PATIENT_ENROLLMENT_SEALED_FACILITY, assurance_source =
--       'hid-sealed-qa'), or any of the three functions or
--       triggers exists, otherwise;
--    b. the three bodies at their before-md5s, each anchor once, with their
--       language, volatility, SECURITY DEFINER, search_path and grants; the
--       eight unchanged functions they call or read at their md5s (the seal
--       helpers, platform.current_facility_id, G6 and
--       platform.consume_qoreid_quota, which writes the rows G6q reads);
--    c. identity.sealed_qa_members as 0123 made it (0215's check); G6 and
--       G6q on platform.qoreid_quota_counters as 0098 and 0123 made them,
--       enabled;
--    d. no QA row keyed on the real side: no NIN identifier of a sealed QA
--       patient, no NIN-verified case (or case with a lookup) at a QA
--       facility, no NIN link of a QA patient or at a QA facility, no
--       verified NIN evidence of a QA patient ("0219: the QA tenant already
--       holds NIN data keyed on the real side (...); nothing applied; ask the
--       owner"). Each read sees every row as the applier: patient_identifiers
--       and patient_nin_links are not forced, verification_evidence has no
--       row-level security, and registration_cases is read through 0130's
--       owner read. identity.patient_enrollments is not read: it forces
--       row-level security and its one policy needs a facility context and a
--       membership, so as the owner it shows nothing; an enrolment needs a
--       resolved NIN case at its facility and a verified NIN identifier on its
--       patient, which the first two reads rule out at QA. 0137's store has no
--       side to read, and no QA path has ever reached it.
-- 2. As the owner of identity.sealed_qa_members (set back after): N1-N3
--    with their comments; N4-N6, their comments and their triggers.
-- 3. Post-checks: each body at its after-md5, exactly the old body with the
--    replacements (forward and reversed), each inserted text once, no number
--    added; owner, ACL, SECURITY DEFINER, volatility, language and settings
--    unchanged; the three functions exactly as written (owner, no grant,
--    settings, comment, no number) and their triggers exactly as written
--    (timing, row, WHEN, enabled), each table's other triggers unchanged;
--    the helpers, the members table and both quota triggers unchanged.

do $qanin$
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
  applier oid := (select role_row.oid from pg_roles role_row where role_row.rolname = current_user);
  owner_oid oid;
  saved_role text;
  -- The three bodies: key, signature, md5 of pg_proc.prosrc before and after this file, their language, volatility,
  -- SECURITY DEFINER and settings ("language|volatility|definer|settings|"), the roles that hold EXECUTE (granted
  -- by the owner, no grant option; only those that exist: a fresh build creates the runtime roles after the
  -- migrations), and text only this file's body holds.
  targets constant text[][] := array[
    ['quota', 'identity.qoreid_quota_counters_sealed_qa()',
     'a7b7ea103bc3228cf932f4c8538c9f17', '8f36c65dec9bd9eb41fc314ba6cc1999',
     'plpgsql|v|true|search_path=pg_catalog, pg_temp|', '', 'QOREID_QUOTA_SIDE_MISMATCH'],
    ['enrol', 'identity.enroll_registered_patient(uuid,bigint,text,text,text,character)',
     'a5e4ad2f5ee81f554eea59c8ba1ee117', '9e7092d1dd87bad18c3349d0310e7971',
     'plpgsql|v|true|search_path=pg_catalog, identity, auth, platform, audit, pg_temp|', 'hid_identity_runtime',
     'PATIENT_ENROLLMENT_SEALED_FACILITY'],
    ['eligibility', 'identity.patient_self_nin_eligibility(text,uuid,character)',
     '2d454e5cf6a0a8dd1305148b24ff446d', 'b55b3acc34da3df0a7808fce575657db',
     'plpgsql|s|true|search_path=pg_catalog, identity, migration, platform, pg_temp|',
     'hid_identity_runtime,hid_schema_test_runtime', 'assurance_source = ''hid-sealed-qa''']];
  -- The unchanged functions the bodies call or read, and the rows G6q reads: md5 of pg_proc.prosrc.
  helpers constant text[][] := array[
    ['identity.sealed_qa_facility(uuid)', 'fe9846d94cd744bf37c3f72053d9931f'],
    ['identity.sealed_qa_patient(uuid)', '1728c2ed495d2255accfba6260571a97'],
    ['identity.sealed_qa_account(uuid)', '2c19c76bff02b394097724f99e09fc9d'],
    ['identity.sealed_demo_facility(uuid)', 'd91d91c1d3e1a455e49c5960f313a6e7'],
    ['identity.sealed_qa_members_not_demo()', 'b306df4f70f9d207467cedbf75a5c7aa'],
    ['platform.current_facility_id()', 'c4a7c2989e83d9cedbf1f7b785a5aaed'],
    ['identity.qoreid_quota_counters_sealed_demo()', 'c36f6bf340c57501397fa844045df5f8'],
    ['platform.consume_qoreid_quota(text,uuid,uuid,character,character)', '5e2aee48fb68322660e4938d15e85c58']];
  -- The replacements, in order: the body's key, the text found exactly once, the text put in its place.
  edits constant text[][] := array[
    -- N1 G6q.
    ['quota',
     E'  if identity.sealed_qa_account(new.scope_id) then\n'
     || E'    raise exception using errcode = ''42501'', message = ''QOREID_QUOTA_PERMISSION_DENIED'';\n'
     || E'  end if;\n',
     E'  -- A patient NIN check reaches QoreID only on the side Identity declares, and that side must be the account''s:\n'
     || E'  -- an Identity that keys a QA patient''s NIN on the real side (or a real patient''s on the QA side) is refused here,\n'
     || E'  -- before QoreID is asked. Any session can set the setting, so it guards against a mismatch, not a forger: the\n'
     || E'  -- lookup key itself is Identity''s.\n'
     || E'  if new.operation = ''patient_nin''\n'
     || E'     and (current_setting(''hid.nin_lookup_side'', true) is not distinct from ''sealed_qa'')\n'
     || E'         is distinct from identity.sealed_qa_account(new.scope_id) then\n'
     || E'    raise exception using errcode = ''42501'', message = ''QOREID_QUOTA_SIDE_MISMATCH'';\n'
     || E'  end if;\n'
     || E'  -- A QA account''s own NIN and CAC checks are paid QoreID checks, as a real account''s; nothing else. The NIN\n'
     || E'  -- check is for a seeded QA login only: a login a QA group made for a person outside starts nothing that is paid.\n'
     || E'  if identity.sealed_qa_account(new.scope_id)\n'
     || E'     and (new.operation not in (''patient_nin'', ''existing_cac'')\n'
     || E'          or (new.operation = ''patient_nin''\n'
     || E'              and not exists (select 1 from identity.patient_assurance_states assurance\n'
     || E'                               where assurance.account_id = new.scope_id\n'
     || E'                                 and assurance.source_system = ''hid-sealed-qa''))) then\n'
     || E'    raise exception using errcode = ''42501'', message = ''QOREID_QUOTA_PERMISSION_DENIED'';\n'
     || E'  end if;\n'],
    -- N3 the enrolment.
    ['enrol',
     E'    raise exception using errcode = ''42501'', message = ''PATIENT_ENROLLMENT_DENIED'';\n'
     || E'  end if;\n'
     || E'  if requested_email is null',
     E'    raise exception using errcode = ''42501'', message = ''PATIENT_ENROLLMENT_DENIED'';\n'
     || E'  end if;\n'
     || E'  -- A QA facility''s desk makes no app login: the new account would be a real account for a sealed QA patient.\n'
     || E'  if identity.sealed_qa_facility(actor_facility) then\n'
     || E'    raise exception using errcode = ''42501'', message = ''PATIENT_ENROLLMENT_SEALED_FACILITY'';\n'
     || E'  end if;\n'
     || E'  if requested_email is null'],
    ['enrol',
     E'  if not found or patient.status <> ''active'' or patient.account_id is not null then\n'
     || E'    raise exception using errcode = ''23505'', message = ''PATIENT_ENROLLMENT_CONFLICT'';\n'
     || E'  end if;\n',
     E'  if not found or patient.status <> ''active'' or patient.account_id is not null then\n'
     || E'    raise exception using errcode = ''23505'', message = ''PATIENT_ENROLLMENT_CONFLICT'';\n'
     || E'  end if;\n'
     || E'  -- Nor for a sealed QA patient at any desk (a case that resolved across the seals is a fault, not a login).\n'
     || E'  if identity.sealed_qa_patient(patient.id) then\n'
     || E'    raise exception using errcode = ''42501'', message = ''PATIENT_ENROLLMENT_SEALED_FACILITY'';\n'
     || E'  end if;\n'],
    -- N2 a seeded QA login's eligibility.
    ['eligibility',
     E'  if assurance_state = ''CONTACT_VERIFIED'' and assurance_source = ''hid-public-signup''\n',
     E'  -- A seeded sealed QA login (''hid-sealed-qa'') binds a NIN as a sign-up does. A QA patient whose login was made\n'
     || E'  -- any other way (a QA outreach group''s Health ID has the sign-up''s source) does not: the check is paid. Nor does\n'
     || E'  -- a demo login.\n'
     || E'  if assurance_state = ''CONTACT_VERIFIED''\n'
     || E'    and (assurance_source = case when identity.sealed_qa_patient(patient_id_value)\n'
     || E'                                 then ''hid-sealed-qa'' else ''hid-public-signup'' end)\n']];
  -- The comments the three bodies get (before this file they have none).
  quota_comment constant text := '0123 G6q, lifted by QA item B1 (owner, 7 December 2026) for a QA account''s own '
    || 'NIN and CAC checks: a sealed QA account''s QoreID quota row is refused (42501 QOREID_QUOTA_PERMISSION_DENIED) '
    || 'unless it is existing_cac or patient_nin, which are paid QoreID checks as a real account''s; patient_nin only '
    || 'for a seeded QA login (assurance source hid-sealed-qa). A patient_nin row is admitted only when the side '
    || 'Identity declares in its transaction (hid.nin_lookup_side: ''sealed_qa'', or nothing for the real side) is the '
    || 'account''s side; otherwise 42501 QOREID_QUOTA_SIDE_MISMATCH, before QoreID '
    || 'is asked. A setting any session can set: it catches a mismatch, not a forger. Trigger '
    || 'qoreid_quota_counters_sealed_qa, before an insert of an account row; 0098 G6 still refuses every demo account.';
  enrol_comment constant text := '0032 (governed patient enrollment), with QA item B1 (owner, 7 December 2026): an '
    || 'approver gives a patient an app login (pending_reset, the given email) from a resolved NIN registration case '
    || 'at this facility, on the patient''s verified NIN as the case proved it; a replay answers the first. Refused '
    || 'at a sealed QA facility, and for a sealed QA patient at any desk (42501 PATIENT_ENROLLMENT_SEALED_FACILITY): '
    || 'the new account would be a real login on a sealed QA record.';
  eligibility_comment constant text := '0058 and 0092 (a patient''s own NIN check: may this login bind this NIN '
    || 'lookup), with QA item B1 (owner, 7 December 2026): a sealed QA login (contact verified, assurance source '
    || 'hid-sealed-qa, a sealed QA patient: the seeded QA logins) binds a NIN as a sign-up patient does, on the QA '
    || 'side''s lookup; a real patient with that source, a QA patient with the sign-up''s, and a demo login, stay '
    || 'denied. Its reads by lookup are per side.';
  comments text[];
  -- N4-N6: the function (signature, md5 of its body, body, comment), its table and its trigger as PostgreSQL prints
  -- it.
  registration_body constant text := $fn$
declare
  desk_facility uuid := platform.current_facility_id();
begin
  -- The sealed demo facility makes no patient from a NIN check (an error here aborts the insert statement).
  if identity.sealed_demo_facility(desk_facility) then
    raise exception using errcode = '42501', message = 'NIN_REGISTRATION_SEALED_FACILITY';
  end if;
  -- A QA facility's desk: the patient this statement has just written is a sealed QA patient before the statement
  -- ends, as an unknown record made there is. An AFTER row trigger fires only for a row actually written, so a row
  -- skipped by ON CONFLICT DO NOTHING (an existing patient's id) is never sealed.
  if identity.sealed_qa_facility(desk_facility) then
    insert into identity.sealed_qa_members (member_kind, member_id) values ('patient', new.id);
  end if;
  return null;
end
$fn$;
  identifier_body constant text := $fn$
begin
  -- A NIN's lookup is keyed on its patient's side: Identity declares in this transaction the side it keyed the
  -- lookup on (hid.nin_lookup_side, set local). No declaration is the real side, so the public sign-up, the legacy
  -- paths and an older Identity are unchanged. Any session can set the setting, so it catches a mismatch, not a
  -- forger: the key is Identity's.
  if (current_setting('hid.nin_lookup_side', true) is not distinct from 'sealed_qa')
     is distinct from identity.sealed_qa_patient(new.patient_id) then
    raise exception using errcode = '42501', message = 'NIN_LOOKUP_SIDE_MISMATCH';
  end if;
  return new;
end
$fn$;
  case_body constant text := $fn$
begin
  -- A case's NIN lookup is keyed on its facility's side: Identity declares in this transaction the side it keyed
  -- the lookup on (hid.nin_lookup_side, set local). No declaration is the real side, so an older Identity's real
  -- desks are unchanged. Any session can set the setting, so it catches a mismatch, not a forger: the key is
  -- Identity's.
  if (current_setting('hid.nin_lookup_side', true) is not distinct from 'sealed_qa')
     is distinct from identity.sealed_qa_facility(new.facility_id) then
    raise exception using errcode = '42501', message = 'NIN_LOOKUP_SIDE_MISMATCH';
  end if;
  return new;
end
$fn$;
  registration_comment constant text := 'QA item B1 (owner, 7 December 2026): after a patient made by the NIN '
    || 'registration path (source hid-nin-registration) is written, the sealed demo facility''s desk is refused (42501 '
    || 'NIN_REGISTRATION_SEALED_FACILITY; the insert fails) and a sealed QA facility''s desk adds the patient to '
    || 'identity.sealed_qa_members in the same statement, so a QA desk never makes a real patient. Only a row actually '
    || 'written is sealed: a row skipped by ON CONFLICT DO NOTHING fires no AFTER row trigger. Trigger '
    || 'patients_sealed_qa_nin_registration, after an insert; runs as its owner, EXECUTE for no role.';
  identifier_comment constant text := 'QA item B1 (owner, 7 December 2026): a NIN identifier is written only under '
    || 'the side Identity declares in its transaction (hid.nin_lookup_side: ''sealed_qa'' for a sealed QA patient; '
    || 'nothing, or anything else, for a real one), which must be its patient''s side; otherwise 42501 '
    || 'NIN_LOOKUP_SIDE_MISMATCH and nothing is written. It catches a mismatch, not a forger: the lookup key is '
    || 'Identity''s. Trigger patient_identifiers_nin_lookup_side, before an insert of a nin identifier; runs as its '
    || 'owner, EXECUTE for no role.';
  case_comment constant text := 'QA item B1 (owner, 7 December 2026): a registration case with a NIN lookup is '
    || 'written only under the side Identity declares in its transaction (hid.nin_lookup_side: ''sealed_qa'' at a '
    || 'sealed QA facility; nothing, or anything else, at a real one), which must be its facility''s side; otherwise '
    || '42501 NIN_LOOKUP_SIDE_MISMATCH and nothing is written. It catches a mismatch, not a forger: the lookup key is '
    || 'Identity''s. Trigger registration_cases_nin_lookup_side, before an insert of a case with a lookup; runs as its '
    || 'owner, EXECUTE for no role.';
  functions text[][];
  new_settings constant text := 'plpgsql|v|true|search_path=pg_catalog, pg_temp|';
  -- The two quota triggers (0098 G6, 0123 G6q) as PostgreSQL prints them, enabled.
  quota_triggers constant text := 'O CREATE TRIGGER qoreid_quota_counters_sealed_demo BEFORE INSERT ON '
    || 'platform.qoreid_quota_counters FOR EACH ROW WHEN ((new.scope_type = ''account''::text)) EXECUTE FUNCTION '
    || 'identity.qoreid_quota_counters_sealed_demo(); O CREATE TRIGGER qoreid_quota_counters_sealed_qa BEFORE INSERT '
    || 'ON platform.qoreid_quota_counters FOR EACH ROW WHEN ((new.scope_type = ''account''::text)) EXECUTE FUNCTION '
    || 'identity.qoreid_quota_counters_sealed_qa()';
  settings_expected text[];
  settings_now text[];
  members_before text;
  triggers_before jsonb;
  missing text;
  found_absent boolean;
  touched boolean;
  exact boolean;
  before_state jsonb := '{}';
  source text;
  replaced text;
  reversed text;
  applied_functions integer := 0;
  t integer;
  e integer;
begin
  comments := array[quota_comment, enrol_comment, eligibility_comment];
  functions := array[
    ['identity.patients_sealed_qa_nin_registration()', '881c177cde8fdac90250859440ff149b', registration_body,
     registration_comment, 'identity.patients',
     'CREATE TRIGGER patients_sealed_qa_nin_registration AFTER INSERT ON identity.patients FOR EACH ROW WHEN '
     || '((new.source_system = ''hid-nin-registration''::text)) EXECUTE FUNCTION '
     || 'identity.patients_sealed_qa_nin_registration()', 'patients_sealed_qa_nin_registration'],
    ['identity.patient_identifiers_nin_lookup_side()', 'ce6733df3316d33b3ed9fad63484252e', identifier_body,
     identifier_comment, 'identity.patient_identifiers',
     'CREATE TRIGGER patient_identifiers_nin_lookup_side BEFORE INSERT ON identity.patient_identifiers FOR EACH ROW '
     || 'WHEN ((new.identifier_type = ''nin''::text)) EXECUTE FUNCTION identity.patient_identifiers_nin_lookup_side()',
     'patient_identifiers_nin_lookup_side'],
    ['identity.registration_cases_nin_lookup_side()', '9c488befc4227b03da2da0b7c6de1b37', case_body, case_comment,
     'identity.registration_cases',
     'CREATE TRIGGER registration_cases_nin_lookup_side BEFORE INSERT ON identity.registration_cases FOR EACH ROW '
     || 'WHEN ((new.nin_lookup_hmac IS NOT NULL)) EXECUTE FUNCTION identity.registration_cases_nin_lookup_side()',
     'registration_cases_nin_lookup_side']];

  -- 0. The applier: the owner of identity.patients (read from the catalogs by name, so an applier without access to
  -- these schemas is refused in these words), or a role that inherits from it. Then the markers of the files whose
  -- objects this file uses (1b pins every body it reads or replaces), one owner, and the locks.
  owner_oid := (select relation.relowner from pg_class relation
                 where relation.relnamespace = (select namespace.oid from pg_namespace namespace
                                                 where namespace.nspname = 'identity')
                   and relation.relname = 'patients' and relation.relkind in ('r', 'p'));
  if owner_oid is not null and not (applier = owner_oid or pg_has_role(applier, owner_oid, 'USAGE')) then
    raise exception using errcode = '42501',
      message = format('0219: %s must own, or inherit from, %s', current_user, pg_get_userbyid(owner_oid));
  end if;
  if owner_oid is null or to_regclass('identity.sealed_qa_members') is null
     or to_regclass('identity.qoreid_nin_checks') is null or to_regclass('identity.patient_nin_links') is null
     or to_regclass('identity.patient_identifiers') is null or to_regclass('identity.registration_cases') is null
     or to_regclass('identity.verification_evidence') is null or to_regclass('platform.qoreid_quota_counters') is null
     or exists (select 1 from generate_series(1, array_length(targets, 1)) n where to_regprocedure(targets[n][2]) is null)
     or not coalesce((select strpos(proc.prosrc, 'qa_desk') > 0 from pg_proc proc
                       where proc.oid = to_regprocedure('identity.register_patient_without_nin(uuid,text,text,date,'
                                                        || 'text,text,text,bytea,bytea,text,text,text,text,text)')),
                     false) then
    raise exception using errcode = '55000', message = '0219: 0123, 0137, 0138 and 0215 must be applied first';
  end if;
  with foreign_owned as (
         select relation_name as what
           from unnest(array['identity.sealed_qa_members', 'identity.patient_identifiers',
                             'identity.registration_cases']) relation_name
          where (select relation.relowner from pg_class relation where relation.oid = relation_name::regclass)
                <> owner_oid
         union all
         select targets[n][2] from generate_series(1, array_length(targets, 1)) n
          where (select proc.proowner from pg_proc proc where proc.oid = to_regprocedure(targets[n][2])) <> owner_oid)
  select exists (select 1 from foreign_owned), (select string_agg(foreign_owned.what, ', ') from foreign_owned)
    into found_absent, missing;
  if found_absent then
    raise exception using errcode = '42501',
      message = format('0219: these are not owned by %s, the owner of identity.patients: %s',
        pg_get_userbyid(owner_oid), missing);
  end if;

  loop
  attempt := attempt + 1;
  begin
  lock table identity.patients, identity.patient_identifiers, identity.registration_cases
    in share row exclusive mode nowait;
  lock table identity.sealed_qa_members, identity.patient_nin_links, identity.verification_evidence,
    platform.qoreid_quota_counters in access share mode nowait;
  exit;

  exception when lock_not_available then
    if holding then
      raise exception using errcode = '55P03',
        message = '0219: a table this file adds a trigger to or reads (identity.patients, identity.patient_identifiers, '
          || 'identity.registration_cases, identity.sealed_qa_members, identity.patient_nin_links, '
          || 'identity.verification_evidence, platform.qoreid_quota_counters) is busy, and this transaction already '
          || 'holds an earlier migration''s locks, so it does not wait; nothing applied; run the release again at a '
          || 'quieter time';
    end if;
    if attempt >= 50 then
      raise exception using errcode = '55P03',
        message = '0219: a table this file adds a trigger to or reads (identity.patients, identity.patient_identifiers, '
          || 'identity.registration_cases, identity.sealed_qa_members, identity.patient_nin_links, '
          || 'identity.verification_evidence, platform.qoreid_quota_counters) stayed busy for 5 seconds; nothing '
          || 'applied; run the release again at a quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  -- 1. Preconditions.
  -- The three bodies' language, volatility, SECURITY DEFINER, settings and grants, in the form above, and what they
  -- must be: the grants runtime-grants.sql gives (to the runtime roles that exist), or none at all. A fresh build
  -- applies every file before runtime-grants.sql, while the runtime roles may already exist in the cluster, so the
  -- two bodies whose grant comes only from runtime-grants.sql (the enrolment and the eligibility) have none there.
  -- Any other grant (PUBLIC's included) is refused.
  select array_agg(targets[n][5]
           || coalesce((select string_agg(grantee || ':EXECUTE/owner', ',' order by grantee collate "C")
                          from unnest(string_to_array(nullif(targets[n][6], ''), ',')) grantee
                         where exists (select 1 from pg_roles role_row where role_row.rolname = grantee)), '')
           order by n)
    into settings_expected
    from generate_series(1, array_length(targets, 1)) n;
  select array_agg(coalesce(described.settings, 'missing') order by target_number) into settings_now
    from generate_series(1, array_length(targets, 1)) target_number
    left join lateral (
      select language_row.lanname || '|' || proc.provolatile::text || '|' || proc.prosecdef::text || '|'
             || coalesce(array_to_string(proc.proconfig, ';'), '') || '|'
             || coalesce((select string_agg(granted.entry, ',' order by granted.entry collate "C")
                            from (select case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                                           || ':' || acl.privilege_type
                                           || case when acl.is_grantable then '*' else '' end || '/'
                                           || case when acl.grantor = proc.proowner then 'owner'
                                                   else pg_get_userbyid(acl.grantor) end as entry
                                    from aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                                   where acl.grantee <> proc.proowner) granted), '') as settings
        from pg_proc proc
        join pg_language language_row on language_row.oid = proc.prolang
       where proc.oid = to_regprocedure(targets[target_number][2])) described on true;

  -- a. Not applied yet. Applied exactly: the bodies at their after-md5s with their settings and comments, and the
  -- three functions and their triggers exactly as this file writes them.
  touched := exists (select 1 from generate_series(1, array_length(targets, 1)) n
                       join pg_proc proc on proc.oid = to_regprocedure(targets[n][2])
                      where md5(proc.prosrc) = targets[n][4] or strpos(proc.prosrc, targets[n][7]) > 0)
    or exists (select 1 from generate_series(1, array_length(functions, 1)) n
                where to_regprocedure(functions[n][1]) is not null
                   or exists (select 1 from pg_trigger trigger_row where trigger_row.tgname = functions[n][7]));
  if touched then
    exact := not exists (select 1 from generate_series(1, array_length(targets, 1)) n
                          left join pg_proc proc on proc.oid = to_regprocedure(targets[n][2])
                         where md5(proc.prosrc) is distinct from targets[n][4]
                            or (settings_now[n] is distinct from settings_expected[n] and settings_now[n] is distinct from targets[n][5])
                            or obj_description(proc.oid, 'pg_proc') is distinct from comments[n])
      and (select count(*) from generate_series(1, array_length(functions, 1)) n
             join pg_proc proc on proc.oid = to_regprocedure(functions[n][1])
             join pg_language language_row on language_row.oid = proc.prolang
            where proc.proowner = owner_oid and proc.proacl::text = format('{%s=X/%1$s}', pg_get_userbyid(owner_oid))
              and language_row.lanname || '|' || proc.provolatile::text || '|' || proc.prosecdef::text || '|'
                  || coalesce(array_to_string(proc.proconfig, ';'), '') || '|' = new_settings
              and proc.prosrc = functions[n][3] and md5(proc.prosrc) = functions[n][2]
              and obj_description(proc.oid, 'pg_proc') = functions[n][4]
              and (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; ')
                     from pg_trigger trigger_row where trigger_row.tgname = functions[n][7])
                  = 'O ' || functions[n][6]) = array_length(functions, 1);
    if exact then
      raise exception using errcode = '55000', message = '0219: already applied';
    end if;
    raise exception using errcode = '55000',
      message = '0219: the schema is not in the reviewed state (a body this file replaces holds its text or is at '
        || 'its after-md5, or a function or trigger this file creates exists, with other content than this file '
        || 'leaves); nothing applied';
  end if;

  -- b. The three bodies as 0001-0218 leave them, each anchor once, with their settings and grants; the helpers.
  select string_agg(listed.signature, ', ' order by listed.n) into missing
    from (select n, targets[n][2] as signature
            from generate_series(1, array_length(targets, 1)) n
            left join pg_proc proc on proc.oid = to_regprocedure(targets[n][2])
           where md5(proc.prosrc) is distinct from targets[n][3]
              or (settings_now[n] is distinct from settings_expected[n] and settings_now[n] is distinct from targets[n][5])
              or exists (select 1 from generate_series(1, array_length(edits, 1)) edit
                          where edits[edit][1] = targets[n][1]
                            and (length(proc.prosrc) - length(replace(proc.prosrc, edits[edit][2], '')))
                                / length(edits[edit][2]) is distinct from 1)
          union all
          select 10 + n, helpers[n][1]
            from generate_series(1, array_length(helpers, 1)) n
            left join pg_proc proc on proc.oid = to_regprocedure(helpers[n][1])
           where md5(proc.prosrc) is distinct from helpers[n][2]) listed;
  if missing is not null then
    raise exception using errcode = '55000',
      message = '0219: these functions are not as this file reads or replaces them: ' || missing
        || '; nothing applied';
  end if;

  -- c. identity.sealed_qa_members as 0123 made it (0215's check); G6 and G6q as 0098 and 0123 made them, enabled.
  select concat_ws(' | ',
           (select string_agg(attribute.attname || ' ' || format_type(attribute.atttypid, attribute.atttypmod)
                              || case when attribute.attnotnull then ' not null' else '' end
                              || coalesce(' default ' || pg_get_expr(column_default.adbin, column_default.adrelid), '')
                              || coalesce(' acl ' || attribute.attacl::text, ''), ', ' order by attribute.attnum)
              from pg_attribute attribute
              left join pg_attrdef column_default on column_default.adrelid = attribute.attrelid
                                                 and column_default.adnum = attribute.attnum
             where attribute.attrelid = relation.oid and attribute.attnum > 0 and not attribute.attisdropped),
           (select string_agg(constraint_row.conname || ' ' || pg_get_constraintdef(constraint_row.oid), ', '
                              order by constraint_row.conname)
              from pg_constraint constraint_row where constraint_row.conrelid = relation.oid),
           'rls ' || relation.relrowsecurity::text || ', forced ' || relation.relforcerowsecurity::text,
           (select string_agg(policy.polname || ' ' || policy.polcmd::text || ' ' || policy.polpermissive::text || ' '
                              || policy.polroles::text || ' ' || coalesce(pg_get_expr(policy.polqual, policy.polrelid), '-')
                              || ' ' || coalesce(pg_get_expr(policy.polwithcheck, policy.polrelid), '-'), ', '
                              order by policy.polname)
              from pg_policy policy where policy.polrelid = relation.oid),
           (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), ', '
                              order by trigger_row.tgname)
              from pg_trigger trigger_row where trigger_row.tgrelid = relation.oid and not trigger_row.tgisinternal),
           (select string_agg(case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end || ':'
                              || acl.privilege_type, ',' order by acl.grantee, acl.privilege_type)
              from aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
             where acl.grantee <> relation.relowner))
    into members_before
    from pg_class relation where relation.oid = 'identity.sealed_qa_members'::regclass;
  if members_before is distinct from concat_ws(' | ',
       'member_kind text not null, member_id uuid not null, recorded_at timestamp with time zone not null default '
         || 'clock_timestamp()',
       'sealed_qa_members_member_kind_check CHECK ((member_kind = ANY (ARRAY[''organization''::text, '
         || '''facility''::text, ''account''::text, ''patient''::text]))), sealed_qa_members_pkey PRIMARY KEY '
         || '(member_kind, member_id)',
       'rls true, forced false',
       format('sealed_qa_members_owner * true {0} (CURRENT_USER = %1$L::name) (CURRENT_USER = %1$L::name)',
         pg_get_userbyid(owner_oid)),
       'O CREATE TRIGGER sealed_qa_members_immutable BEFORE DELETE OR UPDATE ON identity.sealed_qa_members FOR EACH '
         || 'ROW EXECUTE FUNCTION platform.reject_mutation(), O CREATE TRIGGER sealed_qa_members_no_truncate BEFORE '
         || 'TRUNCATE ON identity.sealed_qa_members FOR EACH STATEMENT EXECUTE FUNCTION platform.reject_mutation(), '
         || 'O CREATE TRIGGER sealed_qa_members_not_demo BEFORE INSERT ON identity.sealed_qa_members FOR EACH ROW '
         || 'EXECUTE FUNCTION identity.sealed_qa_members_not_demo()',
       null) then
    raise exception using errcode = '55000',
      message = '0219: identity.sealed_qa_members is not as 0123 made it (its columns, keys, row-level security, '
        || 'owner-only policy, triggers or privileges); nothing applied';
  end if;
  if (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                        order by trigger_row.tgname collate "C")
        from pg_trigger trigger_row
       where trigger_row.tgrelid = 'platform.qoreid_quota_counters'::regclass
         and trigger_row.tgname in ('qoreid_quota_counters_sealed_demo', 'qoreid_quota_counters_sealed_qa'))
     is distinct from quota_triggers then
    raise exception using errcode = '55000',
      message = '0219: the quota triggers qoreid_quota_counters_sealed_demo and qoreid_quota_counters_sealed_qa are '
        || 'not 0098''s and 0123''s, enabled; nothing applied';
  end if;

  -- d. No QA row keyed on the real side. Each read is driven from the members table through an index and sees
  -- every row as the applier (see the header).
  select string_agg(found_row.what, ', ' order by found_row.n) into missing
    from (select 1 as n, 'a NIN identifier of a sealed QA patient' as what
           where exists (select 1 from identity.sealed_qa_members member
                           join identity.patient_identifiers identifier
                             on identifier.patient_id = member.member_id and identifier.identifier_type = 'nin'
                          where member.member_kind = 'patient')
          union all
          select 2, 'a NIN registration case at a QA facility'
           where exists (select 1 from identity.sealed_qa_members member
                           join identity.registration_cases registration on registration.facility_id = member.member_id
                          where member.member_kind = 'facility'
                            and (registration.identity_evidence = 'nin_verified'
                                 or registration.nin_lookup_hmac is not null))
          union all
          select 3, 'a NIN link of a QA patient or at a QA facility'
           where exists (select 1 from identity.sealed_qa_members member
                           join identity.patient_nin_links link on link.patient_id = member.member_id
                          where member.member_kind = 'patient')
              or exists (select 1 from identity.patient_nin_links link
                          where link.facility_id in (select member.member_id from identity.sealed_qa_members member
                                                      where member.member_kind = 'facility'))
          union all
          select 4, 'verified NIN evidence of a QA patient'
           where exists (select 1 from identity.sealed_qa_members member
                           join identity.verification_evidence evidence on evidence.patient_id = member.member_id
                          where member.member_kind = 'patient' and evidence.verification_type = 'nin'
                            and evidence.result = 'verified')) found_row;
  if missing is not null then
    raise exception using errcode = '55000',
      message = '0219: the QA tenant already holds NIN data keyed on the real side (' || missing
        || '); nothing applied; ask the owner';
  end if;

  -- Each body's source, owner, ACL, SECURITY DEFINER, volatility, language and settings before (the post-check
  -- compares), and each table's triggers.
  select jsonb_object_agg(targets[n][1], jsonb_build_object('src', proc.prosrc, 'owner', proc.proowner::text,
           'acl', coalesce(proc.proacl::text, ''), 'definer', proc.prosecdef, 'volatile', proc.provolatile,
           'language', proc.prolang::text, 'config', coalesce(proc.proconfig::text, '')))
    into before_state
    from generate_series(1, array_length(targets, 1)) n
    join pg_proc proc on proc.oid = to_regprocedure(targets[n][2]);
  select jsonb_object_agg(relation_name, coalesce(
           (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                              order by trigger_row.tgname collate "C")
              from pg_trigger trigger_row
             where trigger_row.tgrelid = relation_name::regclass and not trigger_row.tgisinternal), ''))
    into triggers_before
    from unnest(array['identity.patients', 'identity.patient_identifiers', 'identity.registration_cases'])
         relation_name;

  -- 2. As the owner of identity.sealed_qa_members (the new functions are its, and N4 writes to it under its
  -- owner-only policy); the applier's role is set back below.
  saved_role := current_setting('role');
  if applier <> owner_oid then
    execute format('set local role %I', pg_get_userbyid(owner_oid));
  end if;

  -- N1-N3: each body from its live definition with its replacements, in order.
  for t in 1 .. array_length(targets, 1) loop
    source := pg_get_functiondef(to_regprocedure(targets[t][2]));
    for e in 1 .. array_length(edits, 1) loop
      continue when edits[e][1] <> targets[t][1];
      if (length(source) - length(replace(source, edits[e][2], ''))) / length(edits[e][2]) <> 1 then
        raise exception using errcode = '55000',
          message = '0219: ' || targets[t][2] || ' does not read as this file replaces it; nothing applied';
      end if;
      source := replace(source, edits[e][2], edits[e][3]);
    end loop;
    execute source;
    execute format('comment on function %s is %L', targets[t][2], comments[t]);
    applied_functions := applied_functions + 1;
  end loop;

  -- N4-N6: the three functions, EXECUTE for their owner only, and their triggers.
  for t in 1 .. array_length(functions, 1) loop
    execute format('create function %s returns trigger language plpgsql security definer '
      || 'set search_path = pg_catalog, pg_temp as %L', functions[t][1], functions[t][3]);
    execute format('revoke all on function %s from public', functions[t][1]);
    execute format('comment on function %s is %L', functions[t][1], functions[t][4]);
    execute functions[t][6];
  end loop;

  perform set_config('role', saved_role, true);

  -- 3. Post-checks.
  -- Each body: at its after-md5; exactly the old body with the replacements, forward and reversed; each inserted
  -- text once; no number added; owner, ACL, SECURITY DEFINER, volatility, language and settings unchanged.
  missing := null;
  for t in 1 .. array_length(targets, 1) loop
    replaced := before_state->targets[t][1]->>'src';
    for e in 1 .. array_length(edits, 1) loop
      continue when edits[e][1] <> targets[t][1];
      replaced := replace(replaced, edits[e][2], edits[e][3]);
    end loop;
    select proc.prosrc into source from pg_proc proc where proc.oid = to_regprocedure(targets[t][2]);
    reversed := source;
    for e in reverse array_length(edits, 1) .. 1 loop
      continue when edits[e][1] <> targets[t][1];
      if (length(reversed) - length(replace(reversed, edits[e][3], ''))) / length(edits[e][3]) <> 1 then
        missing := coalesce(missing || ', ', '') || targets[t][2] || ' (an inserted text not once)';
      end if;
      reversed := replace(reversed, edits[e][3], edits[e][2]);
    end loop;
    if md5(source) is distinct from targets[t][4]
       or source is distinct from replaced
       or reversed is distinct from before_state->targets[t][1]->>'src'
       or md5(reversed) is distinct from targets[t][3]
       or strpos(source, '0219') > 0
       or (select count(*) from regexp_matches(source, '\m[0-9]{4}\M', 'g'))
          <> (select count(*) from regexp_matches(before_state->targets[t][1]->>'src', '\m[0-9]{4}\M', 'g'))
       or exists (select 1 from pg_proc proc
                   where proc.oid = to_regprocedure(targets[t][2])
                     and (proc.proowner::text is distinct from before_state->targets[t][1]->>'owner'
                       or coalesce(proc.proacl::text, '') is distinct from before_state->targets[t][1]->>'acl'
                       or proc.prosecdef is distinct from (before_state->targets[t][1]->>'definer')::boolean
                       or proc.provolatile::text is distinct from before_state->targets[t][1]->>'volatile'
                       or proc.prolang::text is distinct from before_state->targets[t][1]->>'language'
                       or coalesce(proc.proconfig::text, '') is distinct from before_state->targets[t][1]->>'config'))
       or obj_description(to_regprocedure(targets[t][2]), 'pg_proc') is distinct from comments[t] then
      missing := coalesce(missing || ', ', '') || targets[t][2];
    end if;
  end loop;
  if missing is not null or applied_functions <> array_length(targets, 1) then
    raise exception using errcode = '55000', message = '0219: post-check failed: ' || coalesce(missing, 'the bodies');
  end if;
  -- The three functions and their triggers exactly as written; each table's other triggers unchanged.
  if (select count(*) from generate_series(1, array_length(functions, 1)) n
        join pg_proc proc on proc.oid = to_regprocedure(functions[n][1])
        join pg_language language_row on language_row.oid = proc.prolang
       where proc.proowner = owner_oid and proc.proacl::text = format('{%s=X/%1$s}', pg_get_userbyid(owner_oid))
         and language_row.lanname || '|' || proc.provolatile::text || '|' || proc.prosecdef::text || '|'
             || coalesce(array_to_string(proc.proconfig, ';'), '') || '|' = new_settings
         and proc.prosrc = functions[n][3] and md5(proc.prosrc) = functions[n][2]
         and proc.prosrc !~ '\m[0-9]{4}\M'
         and obj_description(proc.oid, 'pg_proc') = functions[n][4]
         and (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; ')
                from pg_trigger trigger_row
               where trigger_row.tgrelid = functions[n][5]::regclass and trigger_row.tgname = functions[n][7])
             = 'O ' || functions[n][6]
         and (select coalesce(string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                                         order by trigger_row.tgname collate "C"), '')
                from pg_trigger trigger_row
               where trigger_row.tgrelid = functions[n][5]::regclass and not trigger_row.tgisinternal
                 and trigger_row.tgname <> functions[n][7])
             = triggers_before->>functions[n][5]) <> array_length(functions, 1) then
    raise exception using errcode = '55000', message = '0219: post-check failed: the three functions or triggers';
  end if;
  -- The helpers, the members table and the two quota triggers unchanged.
  if exists (select 1 from generate_series(1, array_length(helpers, 1)) n
              left join pg_proc proc on proc.oid = to_regprocedure(helpers[n][1])
             where md5(proc.prosrc) is distinct from helpers[n][2])
     or (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                           order by trigger_row.tgname collate "C")
           from pg_trigger trigger_row
          where trigger_row.tgrelid = 'platform.qoreid_quota_counters'::regclass
            and trigger_row.tgname in ('qoreid_quota_counters_sealed_demo', 'qoreid_quota_counters_sealed_qa'))
        is distinct from quota_triggers
     or (select concat_ws(' | ',
           (select string_agg(attribute.attname || ' ' || format_type(attribute.atttypid, attribute.atttypmod)
                              || case when attribute.attnotnull then ' not null' else '' end
                              || coalesce(' default ' || pg_get_expr(column_default.adbin, column_default.adrelid), '')
                              || coalesce(' acl ' || attribute.attacl::text, ''), ', ' order by attribute.attnum)
              from pg_attribute attribute
              left join pg_attrdef column_default on column_default.adrelid = attribute.attrelid
                                                 and column_default.adnum = attribute.attnum
             where attribute.attrelid = relation.oid and attribute.attnum > 0 and not attribute.attisdropped),
           (select string_agg(constraint_row.conname || ' ' || pg_get_constraintdef(constraint_row.oid), ', '
                              order by constraint_row.conname)
              from pg_constraint constraint_row where constraint_row.conrelid = relation.oid),
           'rls ' || relation.relrowsecurity::text || ', forced ' || relation.relforcerowsecurity::text,
           (select string_agg(policy.polname || ' ' || policy.polcmd::text || ' ' || policy.polpermissive::text || ' '
                              || policy.polroles::text || ' ' || coalesce(pg_get_expr(policy.polqual, policy.polrelid), '-')
                              || ' ' || coalesce(pg_get_expr(policy.polwithcheck, policy.polrelid), '-'), ', '
                              order by policy.polname)
              from pg_policy policy where policy.polrelid = relation.oid),
           (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), ', '
                              order by trigger_row.tgname)
              from pg_trigger trigger_row where trigger_row.tgrelid = relation.oid and not trigger_row.tgisinternal),
           (select string_agg(case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end || ':'
                              || acl.privilege_type, ',' order by acl.grantee, acl.privilege_type)
              from aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
             where acl.grantee <> relation.relowner))
           || ' | owner ' || relation.relowner::text
           from pg_class relation where relation.oid = 'identity.sealed_qa_members'::regclass)
        is distinct from members_before || ' | owner ' || owner_oid::text then
    raise exception using errcode = '55000',
      message = '0219: post-check failed: the helpers, the quota triggers or identity.sealed_qa_members';
  end if;

  raise notice '0219: a QA facility''s desk and a QA account''s own checks reach QoreID on the QA side (G6q lifted for patient_nin with the declared side and existing_cac); a seeded QA login may bind its own NIN; a patient the QA desk makes is sealed in the same statement; NIN lookups are stored only under the declared side; no app login for a QA patient at the desk; the sealed demo facility is refused.';
end
$qanin$;
