-- QA class B item B3 (provisional 0221): a QA outreach group creates Health
-- IDs as a real group does, to any email address, and everything it creates
-- is sealed QA. The sealed demo stays refused. Written on staging dc90a888
-- with QA items 16-18 (0218); it applies after release J's 0170-0174, QA
-- class A's 0215-0218 and B1's 0219, none of which replaces a body this file
-- replaces or reads, or adds a trigger to the table it adds one to (measured
-- on copies at 0218 and at 0219: every md5 pinned below is the same). The
-- number is provisional. No migration number appears inside a function body
-- this file writes, so renumbering keeps every md5; its messages start with
-- the number (the runner's dry run reads a busy refusal by it), as 0174's and
-- 0215's do. The declaration in config/production-schema-compatibility.json
-- is not part of this file.
--
-- Why: the owner, through the coordinator on 7 December 2026 (hid-system
-- #258): "QA outreach allow external mail". The coordinator's item 3: refuse
-- at Demo only; new outreach Health IDs at a QA group are sealed into
-- identity.sealed_qa_members, and identity.outreach_health_id_counts leaves
-- QA out; the email code may go to any address; the other QA email limits
-- (share invitations, sign-in email change, emergency-contact email) are
-- unchanged. Until this file, every step of a QA group's Health ID is refused
-- by 0119's registration read (0123's forward hook).
--
-- WHAT IT DOES (nothing else)
-- O1 identity.outreach_health_id_registration (0119's body): refused (42501
--    OUTREACH_HEALTH_ID_NOT_AVAILABLE, the same code) at a facility that is
--    not an outreach group and at the sealed demo only; a QA group's
--    registration is answered as a real group's is (the dynamic call of
--    identity.sealed_qa_facility and its flag are removed). Every step of the
--    path reads it (eligible, start, open challenge, confirm, the no-contact
--    path), so they all work at a QA group, on its own side.
-- O2 identity.outreach_health_id_confirm (0119's body): at a QA group
--    (identity.sealed_qa_facility of the registration's facility, read once
--    into qa_group) the account and the patient it creates are inserted into
--    identity.sealed_qa_members right after the patient's row, in the same
--    transaction and before its identifier, assurance, link and audit row
--    (0145 D10's step); the audit row adds sealedQa: true; a real group's
--    keeps exactly its keys. EMAIL_TAKEN stays global (the unique indexes
--    are).
-- O3 identity.outreach_health_id_create_unclaimed (0120's body): at a QA
--    group the patient it creates is inserted into identity.sealed_qa_members
--    right after its row (it has no account until the claim); the duplicate
--    flags read the group's own side only (a phone on another live claim: a
--    claim of a QA patient at a QA group, of any other patient at a real one;
--    no phone, the same name and sex: QA patients at a QA group, every patient
--    but a QA one at a real group, a demo patient counting as before); the
--    audit row adds sealedQa: true. PHONE_TAKEN reads the group's own side
--    (O8).
-- O4 identity.outreach_health_id_counts (0120's body): links at a sealed QA
--    facility are not counted (as the platform overview leaves QA out), every
--    column included.
-- O5 G9q, identity.outreach_invitations_sealed_qa() (0123's body): a QA
--    outreach group invites any address 0115 accepts; only the sealed demo
--    invites no one (22023 OUTREACH_INVITATION_INVALID, the same code). No
--    demo outreach group can exist today (0115's activation refuses demo
--    logins, G8q seals QA groups only), so that clause is never reached; it
--    is kept so that the demo still emails no outsider if a later file makes
--    one, and that file must give it words of its own.
-- O6 identity.accept_outreach_invitation_with_password (0115's body): at a
--    QA outreach group the new account it has just made is inserted into
--    identity.sealed_qa_members right after the account's row, in the same
--    transaction and before its staff record and membership refer to it, so
--    the seal on memberships (G2q) admits the new helper there. An existing
--    login never reaches this (0115 answers sign_in_required); a QA login at
--    a real group, or a real one at a QA group, stays refused by G2q
--    (accept_outreach_invitation_for_account, unchanged). Coordinator's Q2:
--    any outside address invited by a QA group becomes a sealed QA staff
--    login.
-- G8q, identity.outreach_organisations_sealed_qa() (0123's body; the
--    coordinator's Q2, option (b)): a QA login may start a new QA outreach
--    group only when its account's email is at the owner's domain
--    (identity.sealed_qa_recipient), otherwise 42501
--    SEALED_QA_ORGANISER_REFUSED and nothing is written; so new QA groups are
--    started from the owner's addresses only, while outside helpers still
--    help in them. The name rule ("QA ...") and the seal are unchanged; a real
--    login's group is not affected.
-- O8 (Q4 option B; Q4 follows the owner's ruling on B2's Q3, still open):
--    PHONE_TAKEN per side. The
--    code start (0119's identity.outreach_health_id_start) and the no-contact
--    path (O3) refuse 23505 OUTREACH_HEALTH_ID_PHONE_TAKEN only when a patient
--    on the group's own side of the seals holds the phone: a QA patient at a
--    QA group, any other patient (a demo one as before) at a real group. New
--    identity.outreach_phone_taken(facility, lookups) answers the same for
--    identity-api's preflight (each stored form of the phone), as the system
--    actor only (0058's guard), EXECUTE for the Identity runtime only; public
--    sign-up keeps 0058's global read. The unique index on patients' phones
--    stays global, so the future claim still moves a claim's phone onto its
--    patient only if no patient of any side holds it.
-- O7 G11q, identity.outreach_health_id_claims_sealed_qa() and its trigger
--    outreach_health_id_claims_sealed_qa, BEFORE INSERT OR UPDATE OF
--    patient_id, claimed_account_id ON identity.outreach_health_id_claims FOR
--    EACH ROW WHEN (new.claimed_account_id IS NOT NULL): a claim binds a
--    patient and an account both sealed QA or neither, otherwise 42501
--    SEALED_QA_BOUNDARY. It refuses and never seals: the claim (not built
--    yet) must seal a QA patient's new account before it sets
--    claimed_account_id, and must keep identity.patients.account_id on the
--    patient's side, which no trigger guards.
-- The eight bodies are CREATE OR REPLACE from their live definitions with text
-- replacements, each anchor found exactly once, so owner, ACL, SECURITY
-- DEFINER, volatility, language and search_path stay as they are. G11q's
-- function is plpgsql, volatile, SECURITY DEFINER, search_path pg_catalog,
-- pg_temp, owned by the owner of identity.sealed_qa_members, with EXECUTE
-- revoked from PUBLIC and granted to no role (it runs only as a trigger).
-- identity.outreach_phone_taken (O8) is plpgsql, stable, SECURITY DEFINER,
-- search_path pg_catalog, pg_temp, the same owner's, EXECUTE revoked from
-- PUBLIC and granted to hid_identity_runtime (when that role exists: a fresh
-- build may apply this file before the runtime roles are made), as
-- runtime-grants.sql grants it. Ten comments say what changed. No table,
-- column, index or policy changes, no grant but that one, and no audit row is
-- written (no data changes).
--
-- Locks: SHARE ROW EXCLUSIVE on identity.outreach_health_id_claims (CREATE
-- TRIGGER takes it anyway; taken first so it is never upgraded): its writers
-- (the no-contact path, the scrubs, the redaction trigger) wait until this
-- transaction commits (milliseconds); its readers do not. ACCESS SHARE on
-- identity.sealed_qa_members (its precondition prints the table's default,
-- check and policy, which opens it), identity.sealed_demo_members,
-- identity.outreach_registration_health_ids,
-- identity.outreach_health_id_challenges and identity.outreach_invitations
-- (the step 1d reads); ACCESS SHARE
-- waits only for ACCESS EXCLUSIVE. All are taken first, NOWAIT, in one
-- attempt made up to 50 times 100 ms apart (about 5 seconds), then 55P03
-- "0221: ... stayed busy for 5 seconds; nothing applied; run the release
-- again at a quieter time"; when this transaction already holds an earlier
-- migration's locks that stop other sessions (the runner's dry run applies
-- every pending file in one transaction), one attempt, no sleep ("... so it
-- does not wait; nothing applied; ..."). Both are the busy refusals the
-- runner's dry run retries. The rest reads the catalogs and replaces plpgsql
-- bodies (their pg_proc rows); a plpgsql body is not analysed when it is
-- created, so no other table is opened, and a call already running finishes
-- on the old body. A concurrent replacement of one of these functions is not
-- NOWAIT: the runner's lock_timeout (5 s) ends it (55P03 lock timeout;
-- nothing applied). Measured with pg_locks before commit
-- (qa-outreach-external-email-migration.integration.sql).
--
-- Before this file no outreach Health ID, code or claim can exist at a QA or
-- demo group (the registration read refused every step), and no QA group's
-- invitation outside the owner's domain (G9q refused it); step 1d checks it,
-- so nothing already written needs a change.
--
-- What waits: identity-api in the same pull request (the outreach invitation
-- accept routes answer 409 SEALED_QA_MEMBERSHIP_REFUSED in words, not a
-- wrong 403); the website's words and the QA notice (Lekan); the final
-- number; the declaration. The coordinator's answer on the acceptance seal
-- (Q2: this is option (b)) and the owner's on the phone rule (Q4).
--
-- Old services on this schema, and deploy order: today's identity-api works
-- with this file unchanged (a QA group's Health ID steps start to work). But
-- this file must not be applied before the identity-api of QA items 17 and 18
-- (0218's pull request) is deployed: that identity-api asks 0218's
-- identity.desk_health_id_issued for a desk's "No such patient" answer; an
-- older one reads a Health ID's side from its shape, so a real desk typing a
-- QA outreach Health ID (an ordinary 6-character one) would learn that it
-- exists. The database can check only that 0218 is applied (step 0); the
-- release note states the identity-api condition. With O8, the identity-api
-- of this pull request asks identity.outreach_phone_taken for its phone
-- preflight and, while that function is missing (42883: before this file is
-- live, or after an undo), reads 0058's global preflight instead, as an older
-- identity-api does; that only refuses more, so either deploy order works.
--
-- Undo (not in the ledger; by hand, only if the owner signs it), in one
-- transaction: LOCK TABLE identity.outreach_health_id_claims IN ACCESS
-- EXCLUSIVE MODE NOWAIT; DROP TRIGGER outreach_health_id_claims_sealed_qa ON
-- identity.outreach_health_id_claims; drop its function; put O1-O3, O5, O6
-- and G8q back from their definitions with the replacements reversed (the
-- post-check's reverse replacement gives exactly the pinned before md5s) and
-- their comments back as 0119 and 0120 wrote them (O5, O6 and G8q had none);
-- put O8's code start back the same way, and drop
-- identity.outreach_phone_taken (this pull request's identity-api then reads
-- 0058's global preflight again); keep
-- O4 (reverting it would count the QA Health IDs made meanwhile). Accounts
-- and patients sealed meanwhile stay sealed QA (membership is permanent);
-- QA groups are refused again, and a new helper at a QA group again fails at
-- G2q.
--
-- The whole file is one statement (do $qaoutreach$), so whatever raises in
-- it, however the file is run, applies nothing:
-- 0. The applier is the owner of identity.outreach_health_id_confirm, or
--    inherits from it and may SET ROLE to it (42501); markers of the files whose objects it uses
--    (55000 "0221: 0115, 0119, 0120, 0123 and 0218 must be applied first"):
--    the link, challenge, claim and both members tables, every body it
--    replaces or pins, and 0218's identity.desk_health_id_issued; one owner
--    for the eight bodies, identity.sealed_qa_members and
--    identity.outreach_health_id_claims (42501; so every member insert runs
--    as the table's owner, outside its policy); that owner may run every
--    helper each new body and G11q call (42501 "0221: <function> (owner
--    <role>) cannot run <helper>": the helpers are revoked from PUBLIC and a
--    plpgsql body is not checked when it is created); then the locks.
-- 1. Preconditions (55000; nothing applied):
--    a. not applied yet: "0221: already applied" when the eight bodies are at
--       their after-md5s with their settings and comments and G11q's
--       function and trigger are exactly this file's; "0221: the schema is
--       not in the reviewed state" when any body is at its after-md5 or
--       holds this file's text, or G11q's function or trigger exists,
--       otherwise;
--    b. the eight bodies at their before-md5s, each anchor once; each
--       plpgsql, SECURITY DEFINER, with its search_path and volatility, and
--       EXECUTE for the runtime roles runtime-grants.sql
--       grants it to (granted by the owner, no grant option, no PUBLIC), or
--       for no role at all: a fresh build applies every file before
--       runtime-grants.sql, while the runtime roles may already exist in the
--       cluster; the eleven unchanged functions they call or rely on at
--       their md5s (the eligibility check and the open challenge, G2q on
--       memberships, the five seal helpers, the members'
--       not-demo trigger, the signed-in acceptance, the volunteer's
--       attachment, the invitation's link read and the owner's-domain
--       recipient check);
--    c. identity.sealed_qa_members as 0123 made it (0215's check);
--    e. identity.outreach_health_id_claims with its uuid columns patient_id
--       (not null) and claimed_account_id;
--    d. (as the owner) no outreach Health ID link, code or claim at a sealed
--       QA or demo facility ("0221: ... the seal was bypassed ...; ask the
--       owner"), and no QA group's invitation outside the owner's domain
--       ("0221: ... G9q was bypassed ...").
-- 2. As the owner of identity.sealed_qa_members (set back after): O1-O6, G8q
--    and O8's code start with their comments; G11q, its comment and its
--    trigger; identity.outreach_phone_taken, its grant and its comment.
-- 3. Post-checks: each body at its after-md5, exactly the old body with the
--    replacements (forward and reversed), each inserted text once, no number
--    added; owner, ACL, SECURITY DEFINER, volatility, language and settings
--    unchanged; the helper privileges again; G11q exactly as written (owner
--    only, no runtime role, settings, comment, no number) and its trigger
--    exactly as written, enabled, the claims table's other triggers
--    unchanged; identity.outreach_phone_taken exactly as written (owner,
--    EXECUTE for the Identity runtime only, settings, comment, no number);
--    the pinned functions and the members table unchanged.

do $qaoutreach$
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
  -- The bodies: key, signature, md5 of pg_proc.prosrc before and after this file, their language, volatility,
  -- SECURITY DEFINER and settings ("language|volatility|definer|settings|"), the runtime roles runtime-grants.sql
  -- grants EXECUTE (granted by the owner, no grant option; only those that exist), and text only this file's body
  -- holds.
  targets constant text[][] := array[
    ['registration', 'identity.outreach_health_id_registration(uuid)',
     '772f6654bde3f94dae34dc97b7fd6ae6', '6d7a700575f4e17185ca045f018c04c7',
     'plpgsql|s|true|search_path=pg_catalog, pg_temp|', 'hid_identity_runtime,hid_schema_test_runtime',
     'A QA group does, on its own side'],
    ['confirm', 'identity.outreach_health_id_confirm(uuid,uuid,character,text,text)',
     'c1ef5448c5b74d8d0e99468e8c9729cd', '08a35ca49c0fa61f347727590d0a1bb6',
     'plpgsql|v|true|search_path=pg_catalog, pg_temp|', 'hid_identity_runtime,hid_schema_test_runtime', 'qa_group'],
    ['unclaimed', 'identity.outreach_health_id_create_unclaimed(uuid,text,bytea,character,text,character,text,text)',
     '6d0fa1f46802e5a89bad8c259fd89323', '072a5e461582f4ca4c9508cff2be193d',
     'plpgsql|v|true|search_path=pg_catalog, pg_temp|', 'hid_identity_runtime,hid_schema_test_runtime', 'qa_group'],
    ['counts', 'identity.outreach_health_id_counts()',
     '6286747f6d5ddefe8724d0620b446d4e', 'aa571938bf3f23b8cad991fb77182660',
     'plpgsql|s|true|search_path=pg_catalog, pg_temp|', 'hid_identity_runtime,hid_schema_test_runtime',
     'sealed_qa_ids'],
    ['invitations', 'identity.outreach_invitations_sealed_qa()',
     'e97e97d131e1f9f1258f66bc9229dcb9', '0a71edf2b8af13409b72617c69c2236f',
     'plpgsql|v|true|search_path=pg_catalog, pg_temp|', '',
     'if identity.sealed_demo_facility(new.facility_id) then'],
    ['accept', 'identity.accept_outreach_invitation_with_password(uuid,character,text)',
     '6f0954edf65482c8e36d66016ec9ac10', 'e108eb3ad54c0c085f74ea60fe53484f',
     'plpgsql|v|true|search_path=pg_catalog, identity, auth, audit, platform, pg_temp|', 'hid_identity_runtime',
     'sealed_qa_members'],
    ['organisations', 'identity.outreach_organisations_sealed_qa()',
     'aada36d064ca721cbc6eddb0b6ee2497', 'd565431fee8ab275e1ca78af926cb24c',
     'plpgsql|v|true|search_path=pg_catalog, pg_temp|', '', 'SEALED_QA_ORGANISER_REFUSED'],
    ['start', 'identity.outreach_health_id_start(uuid,uuid,text,character,bytea,character,text,character,text,integer,integer)',
     '5fb183edf3556acbbdf153a48d85e38a', 'b5f0284781713ec61e81e446f179ebd8',
     'plpgsql|v|true|search_path=pg_catalog, pg_temp|', 'hid_identity_runtime,hid_schema_test_runtime',
     'identity.sealed_qa_facility(registration.facility_id)']];
  -- The unchanged functions the bodies call or rely on: md5 of pg_proc.prosrc.
  helpers constant text[][] := array[
    ['identity.outreach_health_id_eligible(uuid)', '2d793eccdec36caff24954a2d0813144'],
    ['identity.outreach_health_id_open_challenge(uuid)', 'ae2ee6dfe8a5985b261ba4257c52c695'],
    ['identity.staff_memberships_sealed_qa()', '4c00d810e3be5d047b55c6d90573527f'],
    ['identity.sealed_qa_facility(uuid)', 'fe9846d94cd744bf37c3f72053d9931f'],
    ['identity.sealed_qa_patient(uuid)', '1728c2ed495d2255accfba6260571a97'],
    ['identity.sealed_qa_account(uuid)', '2c19c76bff02b394097724f99e09fc9d'],
    ['identity.sealed_qa_ids(text)', '9c981f879f71bd5c21768a49d5eeb8c0'],
    ['identity.sealed_demo_facility(uuid)', 'd91d91c1d3e1a455e49c5960f313a6e7'],
    ['identity.sealed_qa_members_not_demo()', 'b306df4f70f9d207467cedbf75a5c7aa'],
    ['identity.accept_outreach_invitation_for_account(uuid,character)', '1104816053a475343136fb4242400eb5'],
    ['identity.attach_outreach_volunteer(identity.outreach_invitations,uuid,uuid,text)',
     'b223fad0507deafcd74a9c9c64bf058d'],
    ['identity.outreach_invitation_for_link(uuid,character)', '9d1a5bfca37466e8c44a58d7e43ada6c'],
    ['identity.sealed_qa_recipient(text)', '7bb9434e607271d72c1e02f0961bce13']];
  -- The helpers each new body (by key) and G11q call; their owner must be able to run each.
  called constant text[][] := array[
    ['registration', 'identity.sealed_demo_facility(uuid)'],
    ['confirm', 'identity.sealed_qa_facility(uuid)'],
    ['unclaimed', 'identity.sealed_qa_facility(uuid)'],
    ['unclaimed', 'identity.sealed_qa_patient(uuid)'],
    ['counts', 'identity.sealed_qa_ids(text)'],
    ['invitations', 'identity.sealed_demo_facility(uuid)'],
    ['accept', 'identity.sealed_qa_facility(uuid)'],
    ['organisations', 'identity.sealed_qa_account(uuid)'],
    ['organisations', 'identity.sealed_qa_recipient(text)'],
    ['start', 'identity.sealed_qa_patient(uuid)'],
    ['start', 'identity.sealed_qa_facility(uuid)'],
    ['reader', 'identity.sealed_qa_patient(uuid)'],
    ['reader', 'identity.sealed_qa_facility(uuid)'],
    ['guard', 'identity.sealed_qa_patient(uuid)'],
    ['guard', 'identity.sealed_qa_account(uuid)']];
  -- The replacements, in order: the body's key, the text found exactly once, the text put in its place.
  edits constant text[][] := array[
    -- O1 the registration read.
    ['registration',
     E'  tenant_state text;\n  qa boolean := false;\nbegin\n',
     E'  tenant_state text;\nbegin\n'],
    ['registration',
     E'  if to_regprocedure(''identity.sealed_qa_facility(uuid)'') is not null then\n'
     || E'    execute ''select identity.sealed_qa_facility($1)'' into qa using registration.facility_id;\n'
     || E'  end if;\n'
     || E'  if tenant_state is null or identity.sealed_demo_facility(registration.facility_id) or coalesce(qa, false) then\n',
     E'  -- The sealed demo makes no Health ID at outreach. A QA group does, on its own side: what it creates is sealed\n'
     || E'  -- QA, and its duplicate checks read QA records only.\n'
     || E'  if tenant_state is null or identity.sealed_demo_facility(registration.facility_id) then\n'],
    -- O2 the confirmation.
    ['confirm',
     E'  clean_name text;\nbegin\n'
     || E'  select * into registration from identity.outreach_health_id_registration(requested_case_id);\n',
     E'  clean_name text;\n'
     || E'  qa_group boolean; -- a QA group: the account and patient it creates are sealed QA members\n'
     || E'begin\n'
     || E'  select * into registration from identity.outreach_health_id_registration(requested_case_id);\n'
     || E'  qa_group := identity.sealed_qa_facility(registration.facility_id);\n'],
    ['confirm',
     E'    ''hid-outreach-health-id'', ''active'');\n  insert into identity.patient_identifiers',
     E'    ''hid-outreach-health-id'', ''active'');\n'
     || E'  -- At a QA group the new account and patient are sealed QA members, in this transaction and before anything\n'
     || E'  -- else refers to them, as an unknown record made at a QA facility is.\n'
     || E'  if qa_group then\n'
     || E'    insert into identity.sealed_qa_members (member_kind, member_id)\n'
     || E'    values (''account'', new_account), (''patient'', new_patient);\n'
     || E'  end if;\n'
     || E'  insert into identity.patient_identifiers'],
    ['confirm',
     E'    jsonb_build_object(''channel'', ''email'', ''contactVerified'', true));\n',
     E'    jsonb_build_object(''channel'', ''email'', ''contactVerified'', true)\n'
     || E'    -- A QA group''s Health ID says so; a real group''s keeps exactly its keys.\n'
     || E'    || case when qa_group then jsonb_build_object(''sealedQa'', true) else ''{}''::jsonb end);\n'],
    -- O3 the no-contact path.
    ['unclaimed',
     E'  claim_expiry timestamptz := clock_timestamp() + interval ''180 days'';\nbegin\n'
     || E'  select * into registration from identity.outreach_health_id_registration(requested_case_id);\n',
     E'  claim_expiry timestamptz := clock_timestamp() + interval ''180 days'';\n'
     || E'  qa_group boolean; -- a QA group: the patient it creates is a sealed QA member, its duplicates QA records only\n'
     || E'begin\n'
     || E'  select * into registration from identity.outreach_health_id_registration(requested_case_id);\n'
     || E'  qa_group := identity.sealed_qa_facility(registration.facility_id);\n'],
    ['unclaimed',
     E'        and claim.failed_attempts < claim.max_attempts);\n',
     E'        and claim.failed_attempts < claim.max_attempts\n'
     || E'        -- Only a claim on this group''s side: a QA patient''s at a QA group, any other at a real group.\n'
     || E'        and identity.sealed_qa_patient(claim.patient_id) = qa_group);\n'],
    ['unclaimed',
     E'        and patient.gender is not distinct from registration.sex and patient.status = ''active'');\n',
     E'        and patient.gender is not distinct from registration.sex and patient.status = ''active''\n'
     || E'        -- Only a patient on this group''s side: QA patients at a QA group; at a real group every patient but a\n'
     || E'        -- QA one (a demo patient counts, as before).\n'
     || E'        and identity.sealed_qa_patient(patient.id) = qa_group);\n'],
    ['unclaimed',
     E'    registration.sex, null, ''hid-outreach-health-id'', ''active'');\n',
     E'    registration.sex, null, ''hid-outreach-health-id'', ''active'');\n'
     || E'  -- At a QA group the new patient is a sealed QA member, in this transaction and before anything refers to it.\n'
     || E'  -- It has no account until it is claimed; the claim must seal that account first (G11q refuses otherwise).\n'
     || E'  if qa_group then\n'
     || E'    insert into identity.sealed_qa_members (member_kind, member_id) values (''patient'', new_patient);\n'
     || E'  end if;\n'],
    ['unclaimed',
     E'    jsonb_build_object(''channel'', ''none'', ''phoneOnRecord'', requested_phone_lookup_hmac is not null));\n',
     E'    jsonb_build_object(''channel'', ''none'', ''phoneOnRecord'', requested_phone_lookup_hmac is not null)\n'
     || E'    -- A QA group''s Health ID says so; a real group''s keeps exactly its keys.\n'
     || E'    || case when qa_group then jsonb_build_object(''sealedQa'', true) else ''{}''::jsonb end);\n'],
    -- O4 the counts.
    ['counts',
     E'    from identity.outreach_registration_health_ids link;\n',
     E'    from identity.outreach_registration_health_ids link\n'
     || E'   -- The sealed QA tenant''s groups are test groups: not counted, as the platform overview leaves QA out.\n'
     || E'   where (link.facility_id = any ((select identity.sealed_qa_ids(''facility''))::uuid[])) is not true;\n'],
    -- O5 G9q.
    ['invitations',
     E'  if identity.sealed_qa_facility(new.facility_id) and not identity.sealed_qa_recipient(new.invitee_email) then\n',
     E'  -- A QA outreach group invites any address. The sealed demo invites no one: no demo outreach group can exist\n'
     || E'  -- today, so this is never reached; a file that makes one gives this refusal words of its own.\n'
     || E'  if identity.sealed_demo_facility(new.facility_id) then\n'],
    -- O6 the acceptance with a password (a new account).
    ['accept',
     E'    ''active'', ''hid'');\n  insert into identity.staff (',
     E'    ''active'', ''hid'');\n'
     || E'  -- A QA outreach group''s new helper is a sealed QA account, in this transaction and before its staff record and\n'
     || E'  -- membership refer to it; the seal on memberships then admits it at the QA group.\n'
     || E'  if identity.sealed_qa_facility((found_link.invitation).facility_id) then\n'
     || E'    insert into identity.sealed_qa_members (member_kind, member_id) values (''account'', new_account);\n'
     || E'  end if;\n'
     || E'  insert into identity.staff ('],
    -- G8q (Q2 option (b)): who may start a QA group.
    ['organisations',
     E'  if identity.sealed_qa_account(new.organiser_account_id) then\n',
     E'  if identity.sealed_qa_account(new.organiser_account_id) then\n'
     || E'    -- A new QA group is started from an owner''s-domain login only: an outside helper, made a QA login by a QA\n'
     || E'    -- group''s invitation, helps there and starts none.\n'
     || E'    if not coalesce(identity.sealed_qa_recipient((select account.email from auth.accounts account\n'
     || E'                                                   where account.id = new.organiser_account_id)), false) then\n'
     || E'      raise exception using errcode = ''42501'', message = ''SEALED_QA_ORGANISER_REFUSED'';\n'
     || E'    end if;\n'],
    -- O8 (Q4 option B): PHONE_TAKEN on the group's own side, at the code start and on the no-contact path.
    ['start',
     E'  if exists (select 1 from identity.patients patient where patient.phone_lookup_hmac = requested_phone_lookup_hmac) then\n',
     E'  -- Only a patient on the group''s side of the seals: a QA patient at a QA group, any other at a real group.\n'
     || E'  if exists (select 1 from identity.patients patient where patient.phone_lookup_hmac = requested_phone_lookup_hmac\n'
     || E'               and identity.sealed_qa_patient(patient.id) = identity.sealed_qa_facility(registration.facility_id)) then\n'],
    ['unclaimed',
     E'    if exists (select 1 from identity.patients patient where patient.phone_lookup_hmac = requested_phone_lookup_hmac) then\n',
     E'    -- Only a patient on this group''s side of the seals: a QA patient at a QA group, any other at a real group.\n'
     || E'    if exists (select 1 from identity.patients patient where patient.phone_lookup_hmac = requested_phone_lookup_hmac\n'
     || E'                 and identity.sealed_qa_patient(patient.id) = qa_group) then\n']];
  -- The comments, as this file writes them.
  registration_comment constant text := '0119, with QA item B3 (owner, 7 December 2026): the outreach registration a '
    || 'volunteer may create a Health ID from (name, sex, age, phone, the group''s name, or the Health ID already '
    || 'created), at the volunteer''s facility and in a campaign they are a member of (checked here and by row-level '
    || 'security). Refuses 42501 OUTREACH_REGISTRATION_NOT_FOUND (not visible, or no outreach.registration.write), '
    || '55000 OUTREACH_REGISTRATION_REDACTED, 42501 OUTREACH_HEALTH_ID_NOT_AVAILABLE (not an outreach group, or the '
    || 'sealed demo), 55000 OUTREACH_ORGANISER_SUSPENDED. A QA group is answered: what it creates is sealed QA, and '
    || 'its duplicate checks read its own side.';
  confirm_comment constant text := '0119, with QA item B3 (owner, 7 December 2026): checks an outreach Health ID code '
    || 'and, when right, creates the account (no password, pending_reset, email verified), the patient (the '
    || 'registration''s name and sex; the verified email; no phone, no date of birth), its Health ID identifier and '
    || 'CONTACT_VERIFIED assurance, the registration''s Health ID record and one audit row (ids only). At a QA group '
    || 'the account and the patient are sealed QA members, written in the same transaction right after the patient, '
    || 'and the audit row adds sealedQa. Answers an outcome (created, replayed, invalid, expired, too_many_tries) so '
    || 'that a failed attempt is counted; raises the refusals of identity.outreach_health_id_registration, 23505 '
    || 'OUTREACH_HEALTH_ID_ALREADY_CREATED / _EMAIL_TAKEN (an email on any account or patient, any side), 23514 '
    || '_UNDER_18 / _NAME_INVALID (a name with nothing printable). The registration''s phone, never proven, is not '
    || 'stored on the Health ID, so it never blocks the number''s real owner; the person adds a phone later in the app.';
  unclaimed_comment constant text := '0120, with QA item B3 (owner, 7 December 2026): creates a Health ID from an '
    || 'outreach registration for a person with no email (and possibly no phone): the patient (name and sex; no '
    || 'contact, no date of birth), its Health ID identifier, the registration''s Health ID record (created_via '
    || 'unclaimed; possible_duplicate when the phone is on another live unclaimed Health ID''s claim or, with no phone, '
    || 'an active patient has the same name and sex, each on the group''s own side: QA records at a QA group, every '
    || 'other at a real group) and the claim: the code''s keyed HMAC (180 days, 5 attempts) and the registration''s '
    || 'unproven phone, kept off the patient so it never blocks the number''s real owner. No account and no '
    || 'contact-verified assurance: nobody can sign in until it is claimed. At a QA group the patient is a sealed QA '
    || 'member, written in the same transaction right after it, and the audit row adds sealedQa. One audit row (ids '
    || 'and the phoneOnRecord flag only; never the duplicate flag, which facility audit readers would see). Refuses as '
    || 'identity.outreach_health_id_eligible does (incl. 23505 OUTREACH_HEALTH_ID_ALREADY_CREATED with the Health ID '
    || 'in detail, never the claim code), 23505 OUTREACH_HEALTH_ID_PHONE_TAKEN (the phone is on a patient of the '
    || 'group''s own side: a QA patient at a QA group, any other at a real group), 22023 '
    || 'OUTREACH_HEALTH_ID_REQUEST_INVALID.';
  counts_comment constant text := '0120, with QA item B3 (owner, 7 December 2026): counts of Health IDs created at '
    || 'outreach (with a verified email; with no contact; of those, not yet claimed, including expired or '
    || 'attempt-exhausted claims; flagged as a possible duplicate), leaving out the sealed QA tenant''s groups (test '
    || 'groups, as the platform overview leaves QA out). Counts only. Identity runtime; refuses 42501 '
    || 'PLATFORM_ADMIN_REQUIRED unless the session account holds platform.admin.access (the route checks it too).';
  invitations_comment constant text := '0123 G9q, changed by QA item B3 (owner, 7 December 2026): a QA outreach '
    || 'group invites any address; the sealed demo invites no one (22023 OUTREACH_INVITATION_INVALID; no demo outreach '
    || 'group can exist today, so that clause is never reached).';
  accept_comment constant text := '0115, with QA item B3 (owner, 7 December 2026): accepts an outreach invitation by '
    || 'its link for an address with no account yet: creates the account (the hashed password, email verified), the '
    || 'staff record and the outreach_volunteer membership (result ready), or answers patient_login or '
    || 'sign_in_required. At a QA outreach group the new account is a sealed QA member, written in the same '
    || 'transaction right after it, before its staff record and membership.';
  organisations_comment constant text := '0123 G8q, with QA item B3 (owner, 7 December 2026; the coordinator''s Q2, '
    || 'option (b)): a QA login''s new outreach group (organisation and facility) is sealed QA before the organiser''s '
    || 'membership is written, and must be named "QA ..." (22023 OUTREACH_ORGANISER_SIGNUP_INVALID); only a QA login '
    || 'whose email is at the owner''s domain may start one (42501 SEALED_QA_ORGANISER_REFUSED), so an outside helper '
    || 'made a QA login by a QA group''s invitation starts none. A real login''s group is not affected.';
  start_comment constant text := '0119, with QA item B3 (owner, 7 December 2026) and its phone rule, Q4 option B: a '
    || 'new email code for creating a Health ID from an outreach registration (the volunteer''s session). Answers the '
    || 'same for any email (an email already in use is refused only at confirmation, after the proof); refuses the '
    || 'registration''s phone already on a Health ID of the group''s own side (a QA patient''s at a QA group, any '
    || 'other''s at a real group; 23505 OUTREACH_HEALTH_ID_PHONE_TAKEN, never whose), more than 3 codes for the '
    || 'registration in 24 hours (P0001 OUTREACH_HEALTH_ID_TOO_MANY_CODES, detail daily) or one within 60 seconds '
    || '(detail cooldown:<seconds>), a request id already used (55000 OUTREACH_HEALTH_ID_REQUEST_USED), and every '
    || 'refusal of identity.outreach_health_id_registration. One audit row (counts only).';
  comments text[];
  -- O8: identity.outreach_phone_taken (signature, md5 of its body, body, comment, settings).
  reader_signature constant text := 'identity.outreach_phone_taken(uuid,character[])';
  reader_md5 constant text := '42e2f9d722a802b48f3fa3f4524c19c2';
  reader_body constant text := $fn$
begin
  -- Identity's outreach phone check: whether a patient on the facility's side of the seals holds any of the phone's
  -- stored forms (a QA patient at a QA facility, any other patient elsewhere). The system actor only, as public
  -- sign-up's contact read.
  if platform.current_actor_subject() is distinct from 'system:auth'
     or requested_facility_id is null or requested_lookups is null
     or coalesce(cardinality(requested_lookups), 0) not between 1 and 4
     or exists (select 1 from unnest(requested_lookups) lookup where lookup is null or lookup !~ '^[0-9a-f]{64}$') then
    raise exception using errcode = '42501', message = 'PATIENT_ENROLLMENT_DENIED';
  end if;
  return exists (select 1 from identity.patients patient
                  where patient.phone_lookup_hmac = any (requested_lookups)
                    and identity.sealed_qa_patient(patient.id) = identity.sealed_qa_facility(requested_facility_id));
end
$fn$;
  reader_comment constant text := 'QA item B3 (owner, 7 December 2026), its phone rule, Q4 option B: whether a '
    || 'patient on the given facility''s side of the seals (a QA patient at a QA facility, any other patient '
    || 'elsewhere) holds any of the given phone lookups (each stored form). Identity''s outreach phone preflight, as the '
    || 'system actor only (42501 PATIENT_ENROLLMENT_DENIED otherwise, as identity.public_patient_contact_already_bound); '
    || 'EXECUTE for the Identity runtime only. Public sign-up keeps the global read.';
  reader_settings constant text := 'plpgsql|s|true|search_path=pg_catalog, pg_temp|';
  reader_acl aclitem[];
  -- G11q: the function (signature, md5 of its body, body, comment), its table and its trigger as PostgreSQL prints it.
  guard_signature constant text := 'identity.outreach_health_id_claims_sealed_qa()';
  guard_md5 constant text := 'bb93b38eccffa9325e32f1492ce98f45';
  guard_body constant text := $fn$
begin
  -- A claim binds a patient and an account both sealed QA or neither: the claim of a QA group's Health ID must seal
  -- its new account first. This refuses; it never seals.
  if identity.sealed_qa_patient(new.patient_id) <> identity.sealed_qa_account(new.claimed_account_id) then
    raise exception using errcode = '42501', message = 'SEALED_QA_BOUNDARY';
  end if;
  return new;
end
$fn$;
  guard_comment constant text := '0123 G11q, added by QA item B3 (owner, 7 December 2026): an outreach Health ID '
    || 'claim binds a patient and an account both sealed QA or neither (42501 SEALED_QA_BOUNDARY), checked when a '
    || 'claim with an account is written and when its patient or account changes. It refuses and never seals: the '
    || 'claim (not built yet) must seal a QA patient''s new account first, and must keep identity.patients.account_id '
    || 'on the patient''s side itself. Trigger outreach_health_id_claims_sealed_qa; runs as its owner, EXECUTE for no '
    || 'role.';
  guard_trigger constant text := 'CREATE TRIGGER outreach_health_id_claims_sealed_qa BEFORE INSERT OR UPDATE OF '
    || 'patient_id, claimed_account_id ON identity.outreach_health_id_claims FOR EACH ROW WHEN '
    || '((new.claimed_account_id IS NOT NULL)) EXECUTE FUNCTION identity.outreach_health_id_claims_sealed_qa()';
  new_settings constant text := 'plpgsql|v|true|search_path=pg_catalog, pg_temp|';
  settings_expected text[];
  settings_now text[];
  members_before text;
  claim_triggers_before text;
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
  comments := array[registration_comment, confirm_comment, unclaimed_comment, counts_comment, invitations_comment,
                     accept_comment, organisations_comment, start_comment];

  -- 0. The applier: the owner of the confirmation (read from the catalogs by name, so an applier without access to
  -- these schemas is refused in these words), or a role that inherits from it and may SET ROLE to it (step 2 does).
  -- Then the markers of the files whose
  -- objects this file uses (1b pins every body it reads or replaces), one owner, the helper privileges and the locks.
  owner_oid := (select proc.proowner from pg_proc proc
                 where proc.pronamespace = (select namespace.oid from pg_namespace namespace
                                             where namespace.nspname = 'identity')
                   and proc.proname = 'outreach_health_id_confirm'
                   and array_to_string(proc.proargtypes::oid[]::regtype[], ',') = 'uuid,uuid,character,text,text');
  if owner_oid is not null
     and not (applier = owner_oid
              or (pg_has_role(applier, owner_oid, 'USAGE') and pg_has_role(applier, owner_oid, 'SET'))) then
    raise exception using errcode = '42501',
      message = format('0221: %s must own, or inherit from and be able to SET ROLE to, %s', current_user,
        pg_get_userbyid(owner_oid));
  end if;
  if owner_oid is null or to_regclass('identity.outreach_registration_health_ids') is null
     or to_regclass('identity.outreach_health_id_challenges') is null
     or to_regclass('identity.outreach_health_id_claims') is null
     or to_regclass('identity.sealed_qa_members') is null or to_regclass('identity.sealed_demo_members') is null
     or to_regprocedure('identity.desk_health_id_issued(uuid,text)') is null
     or exists (select 1 from generate_series(1, array_length(targets, 1)) n where to_regprocedure(targets[n][2]) is null)
     or exists (select 1 from generate_series(1, array_length(helpers, 1)) n where to_regprocedure(helpers[n][1]) is null)
  then
    raise exception using errcode = '55000', message = '0221: 0115, 0119, 0120, 0123 and 0218 must be applied first';
  end if;
  with foreign_owned as (
         select relation_name as what
           from unnest(array['identity.sealed_qa_members', 'identity.outreach_health_id_claims']) relation_name
          where (select relation.relowner from pg_class relation where relation.oid = relation_name::regclass)
                <> owner_oid
         union all
         select targets[n][2] from generate_series(1, array_length(targets, 1)) n
          where (select proc.proowner from pg_proc proc where proc.oid = to_regprocedure(targets[n][2])) <> owner_oid)
  select exists (select 1 from foreign_owned), (select string_agg(foreign_owned.what, ', ') from foreign_owned)
    into found_absent, missing;
  if found_absent then
    raise exception using errcode = '42501',
      message = format('0221: these are not owned by %s, the owner of identity.outreach_health_id_confirm: %s',
        pg_get_userbyid(owner_oid), missing);
  end if;
  -- The new bodies and G11q run as that owner and call helpers revoked from PUBLIC; plpgsql checks no privilege
  -- when a body is created, so a gap would show only at runtime.
  select string_agg(format('%s (owner %s) cannot run %s',
                      case when called[n][1] = 'guard' then guard_signature
                           when called[n][1] = 'reader' then reader_signature
                           else (select targets[t2][2] from generate_series(1, array_length(targets, 1)) t2
                                  where targets[t2][1] = called[n][1]) end,
                      pg_get_userbyid(owner_oid), called[n][2]), ', ' order by n)
    into missing
    from generate_series(1, array_length(called, 1)) n
   where not has_function_privilege(owner_oid, to_regprocedure(called[n][2]), 'EXECUTE');
  if missing is not null then
    raise exception using errcode = '42501', message = '0221: ' || missing;
  end if;
  -- O8's reader: EXECUTE for its owner and the Identity runtime (only when that role exists), as aclitems (their text
  -- form quotes some role names).
  reader_acl := array[makeaclitem(owner_oid, owner_oid, 'EXECUTE', false)]
    || case when to_regrole('hid_identity_runtime') is not null
            then array[makeaclitem(to_regrole('hid_identity_runtime'), owner_oid, 'EXECUTE', false)]
            else array[]::aclitem[] end;

  loop
  attempt := attempt + 1;
  begin
  lock table identity.outreach_health_id_claims in share row exclusive mode nowait;
  lock table identity.sealed_qa_members, identity.sealed_demo_members, identity.outreach_registration_health_ids,
    identity.outreach_health_id_challenges, identity.outreach_invitations in access share mode nowait;
  exit;

  exception when lock_not_available then
    if holding then
      raise exception using errcode = '55P03',
        message = '0221: a table this file adds a trigger to or reads (identity.outreach_health_id_claims, '
          || 'identity.sealed_qa_members, identity.sealed_demo_members, identity.outreach_registration_health_ids, '
          || 'identity.outreach_health_id_challenges, identity.outreach_invitations) is busy, and this transaction '
          || 'already holds an earlier '
          || 'migration''s locks, so it does not wait; nothing applied; run the release again at a quieter time';
    end if;
    if attempt >= 50 then
      raise exception using errcode = '55P03',
        message = '0221: a table this file adds a trigger to or reads (identity.outreach_health_id_claims, '
          || 'identity.sealed_qa_members, identity.sealed_demo_members, identity.outreach_registration_health_ids, '
          || 'identity.outreach_health_id_challenges, identity.outreach_invitations) stayed busy for 5 seconds; '
          || 'nothing applied; run the release again at a quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  -- 1. Preconditions.
  -- The bodies' language, volatility, SECURITY DEFINER, settings and grants, in the form above, and what they must
  -- be: the grants runtime-grants.sql gives (to the runtime roles that exist), or none at all. A fresh build applies
  -- every file before runtime-grants.sql, while the runtime roles may already exist in the cluster. Any other grant
  -- (PUBLIC's included) is refused.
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

  -- a. Not applied yet. Applied exactly: the bodies at their after-md5s with their settings and comments, and G11q's
  -- function and trigger exactly as this file writes them.
  touched := exists (select 1 from generate_series(1, array_length(targets, 1)) n
                       join pg_proc proc on proc.oid = to_regprocedure(targets[n][2])
                      where md5(proc.prosrc) = targets[n][4] or strpos(proc.prosrc, targets[n][7]) > 0)
    or to_regprocedure(guard_signature) is not null
    or exists (select 1 from pg_trigger trigger_row where trigger_row.tgname = 'outreach_health_id_claims_sealed_qa')
    or to_regprocedure(reader_signature) is not null;
  if touched then
    exact := not exists (select 1 from generate_series(1, array_length(targets, 1)) n
                          left join pg_proc proc on proc.oid = to_regprocedure(targets[n][2])
                         where md5(proc.prosrc) is distinct from targets[n][4]
                            or (settings_now[n] is distinct from settings_expected[n]
                                and settings_now[n] is distinct from targets[n][5])
                            or obj_description(proc.oid, 'pg_proc') is distinct from comments[n])
      and exists (select 1 from pg_proc proc
                    join pg_language language_row on language_row.oid = proc.prolang
                   where proc.oid = to_regprocedure(guard_signature)
                     and proc.proowner = owner_oid
                     and proc.proacl = array[makeaclitem(owner_oid, owner_oid, 'EXECUTE', false)]
                     and language_row.lanname || '|' || proc.provolatile::text || '|' || proc.prosecdef::text || '|'
                         || coalesce(array_to_string(proc.proconfig, ';'), '') || '|' = new_settings
                     and proc.prosrc = guard_body and md5(proc.prosrc) = guard_md5
                     and obj_description(proc.oid, 'pg_proc') = guard_comment)
      and (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; ')
             from pg_trigger trigger_row where trigger_row.tgname = 'outreach_health_id_claims_sealed_qa')
          = 'O ' || guard_trigger
      and exists (select 1 from pg_proc proc
                    join pg_language language_row on language_row.oid = proc.prolang
                   where proc.oid = to_regprocedure(reader_signature)
                     and proc.proowner = owner_oid and proc.proacl = reader_acl
                     and language_row.lanname || '|' || proc.provolatile::text || '|' || proc.prosecdef::text || '|'
                         || coalesce(array_to_string(proc.proconfig, ';'), '') || '|' = reader_settings
                     and proc.prosrc = reader_body and md5(proc.prosrc) = reader_md5
                     and obj_description(proc.oid, 'pg_proc') = reader_comment);
    if exact then
      raise exception using errcode = '55000', message = '0221: already applied';
    end if;
    raise exception using errcode = '55000',
      message = '0221: the schema is not in the reviewed state (a body this file replaces holds its text or is at '
        || 'its after-md5, or a function or trigger this file creates exists, with other content than this file '
        || 'leaves); nothing applied';
  end if;

  -- b. The bodies as 0001-0220 leave them, each anchor once, with their settings and grants; the pinned functions.
  select string_agg(listed.signature, ', ' order by listed.n) into missing
    from (select n, targets[n][2] as signature
            from generate_series(1, array_length(targets, 1)) n
            left join pg_proc proc on proc.oid = to_regprocedure(targets[n][2])
           where md5(proc.prosrc) is distinct from targets[n][3]
              or (settings_now[n] is distinct from settings_expected[n]
                  and settings_now[n] is distinct from targets[n][5])
              or exists (select 1 from generate_series(1, array_length(edits, 1)) edit
                          where edits[edit][1] = targets[n][1]
                            and (length(proc.prosrc) - length(replace(proc.prosrc, edits[edit][2], '')))
                                / length(edits[edit][2]) is distinct from 1)
          union all
          select 100 + n, helpers[n][1]
            from generate_series(1, array_length(helpers, 1)) n
            left join pg_proc proc on proc.oid = to_regprocedure(helpers[n][1])
           where md5(proc.prosrc) is distinct from helpers[n][2]) listed;
  if missing is not null then
    raise exception using errcode = '55000',
      message = '0221: these functions are not as this file reads or replaces them: ' || missing
        || '; nothing applied';
  end if;

  -- c. identity.sealed_qa_members as 0123 made it (0215's check).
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
      message = '0221: identity.sealed_qa_members is not as 0123 made it (its columns, keys, row-level security, '
        || 'owner-only policy, triggers or privileges); nothing applied';
  end if;

  -- e. The claims table's two columns G11q reads.
  if (select string_agg(attribute.attname || ' ' || format_type(attribute.atttypid, attribute.atttypmod)
                        || case when attribute.attnotnull then ' not null' else '' end, ', ' order by attribute.attname)
        from pg_attribute attribute
       where attribute.attrelid = 'identity.outreach_health_id_claims'::regclass
         and attribute.attname in ('patient_id', 'claimed_account_id') and not attribute.attisdropped)
     is distinct from 'claimed_account_id uuid, patient_id uuid not null' then
    raise exception using errcode = '55000',
      message = '0221: identity.outreach_health_id_claims does not have 0120''s patient_id and claimed_account_id; '
        || 'nothing applied';
  end if;

  -- Each body's source, owner, ACL, SECURITY DEFINER, volatility, language and settings before (the post-check
  -- compares), and the claims table's triggers.
  select jsonb_object_agg(targets[n][1], jsonb_build_object('src', proc.prosrc, 'owner', proc.proowner::text,
           'acl', coalesce(proc.proacl::text, ''), 'definer', proc.prosecdef, 'volatile', proc.provolatile,
           'language', proc.prolang::text, 'config', coalesce(proc.proconfig::text, '')))
    into before_state
    from generate_series(1, array_length(targets, 1)) n
    join pg_proc proc on proc.oid = to_regprocedure(targets[n][2]);
  claim_triggers_before := coalesce(
    (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                       order by trigger_row.tgname collate "C")
       from pg_trigger trigger_row
      where trigger_row.tgrelid = 'identity.outreach_health_id_claims'::regclass and not trigger_row.tgisinternal), '');

  -- From here as the owner of identity.sealed_qa_members (it reads the forced tables through their owner policies,
  -- the new function is its, and the member inserts are written under its owner-only policy); set back below.
  saved_role := current_setting('role');
  if applier <> owner_oid then
    execute format('set local role %I', pg_get_userbyid(owner_oid));
  end if;

  -- d. No outreach Health ID, code or claim at a sealed QA or demo facility: the registration read refused every
  -- step there, so one would mean the seal was bypassed.
  select string_agg(found_row.what, ', ' order by found_row.n) into missing
    from (select 1 as n, 'a Health ID link' as what
           where exists (select 1 from identity.outreach_registration_health_ids link
                          where identity.sealed_qa_facility(link.facility_id)
                             or identity.sealed_demo_facility(link.facility_id))
          union all
          select 2, 'a Health ID code'
           where exists (select 1 from identity.outreach_health_id_challenges challenge
                          where identity.sealed_qa_facility(challenge.facility_id)
                             or identity.sealed_demo_facility(challenge.facility_id))
          union all
          select 3, 'a claim'
           where exists (select 1 from identity.outreach_health_id_claims claim
                           join identity.outreach_registration_health_ids link
                             on link.registration_case_id = claim.registration_case_id
                          where identity.sealed_qa_facility(link.facility_id)
                             or identity.sealed_demo_facility(link.facility_id))) found_row;
  if missing is not null then
    raise exception using errcode = '55000',
      message = '0221: an outreach Health ID was made at a sealed QA or demo group (' || missing
        || '), so the seal was bypassed; nothing applied; ask the owner';
  end if;
  -- And no QA group's invitation outside the owner's domain: G9q refused every one until this file.
  if exists (select 1 from identity.outreach_invitations invitation
              where identity.sealed_qa_facility(invitation.facility_id)
                and not coalesce(identity.sealed_qa_recipient(invitation.invitee_email), false)) then
    raise exception using errcode = '55000',
      message = '0221: a QA outreach group has an invitation outside the owner''s domain, so G9q was bypassed; '
        || 'nothing applied; ask the owner';
  end if;

  -- 2. O1-O6 and G8q: each body from its live definition with its replacements, in order.
  for t in 1 .. array_length(targets, 1) loop
    source := pg_get_functiondef(to_regprocedure(targets[t][2]));
    for e in 1 .. array_length(edits, 1) loop
      continue when edits[e][1] <> targets[t][1];
      if (length(source) - length(replace(source, edits[e][2], ''))) / length(edits[e][2]) <> 1 then
        raise exception using errcode = '55000',
          message = '0221: ' || targets[t][2] || ' does not read as this file replaces it; nothing applied';
      end if;
      source := replace(source, edits[e][2], edits[e][3]);
    end loop;
    execute source;
    execute format('comment on function %s is %L', targets[t][2], comments[t]);
    applied_functions := applied_functions + 1;
  end loop;

  -- O7 G11q: the function, EXECUTE for its owner only, and its trigger.
  execute format('create function %s returns trigger language plpgsql security definer '
    || 'set search_path = pg_catalog, pg_temp as %L', guard_signature, guard_body);
  execute format('revoke all on function %s from public', guard_signature);
  execute format('comment on function %s is %L', guard_signature, guard_comment);
  execute guard_trigger;

  -- O8: identity.outreach_phone_taken, EXECUTE for its owner and the Identity runtime only.
  execute format('create function identity.outreach_phone_taken(requested_facility_id uuid, requested_lookups char(64)[]) '
    || 'returns boolean language plpgsql stable security definer set search_path = pg_catalog, pg_temp as %L',
    reader_body);
  execute format('revoke all on function %s from public', reader_signature);
  if exists (select 1 from pg_roles role_row where role_row.rolname = 'hid_identity_runtime') then
    execute format('grant execute on function %s to hid_identity_runtime', reader_signature);
  end if;
  execute format('comment on function %s is %L', reader_signature, reader_comment);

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
       or strpos(source, '0221') > 0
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
    raise exception using errcode = '55000', message = '0221: post-check failed: ' || coalesce(missing, 'the bodies');
  end if;
  -- The helper privileges again, on the replaced bodies' owners and G11q's.
  if exists (select 1 from generate_series(1, array_length(called, 1)) n
              where not has_function_privilege(
                      (select proc.proowner from pg_proc proc
                        where proc.oid = to_regprocedure(case when called[n][1] = 'guard' then guard_signature
                                                              when called[n][1] = 'reader' then reader_signature
                                                              else (select targets[t2][2]
                                                                      from generate_series(1, array_length(targets, 1)) t2
                                                                     where targets[t2][1] = called[n][1]) end)),
                      to_regprocedure(called[n][2]), 'EXECUTE')) then
    raise exception using errcode = '55000', message = '0221: post-check failed: the helper privileges';
  end if;
  -- G11q and its trigger exactly as written, no runtime role may run it; the claims table's other triggers unchanged.
  if not exists (select 1 from pg_proc proc
                   join pg_language language_row on language_row.oid = proc.prolang
                  where proc.oid = to_regprocedure(guard_signature)
                    and proc.proowner = owner_oid
                    and proc.proacl = array[makeaclitem(owner_oid, owner_oid, 'EXECUTE', false)]
                    and language_row.lanname || '|' || proc.provolatile::text || '|' || proc.prosecdef::text || '|'
                        || coalesce(array_to_string(proc.proconfig, ';'), '') || '|' = new_settings
                    and proc.prosrc = guard_body and md5(proc.prosrc) = guard_md5
                    and proc.prosrc !~ '\m[0-9]{4}\M'
                    and obj_description(proc.oid, 'pg_proc') = guard_comment
                    and not exists (select 1 from pg_roles role_row
                                     where role_row.rolname like 'hid\_%runtime'
                                       and has_function_privilege(role_row.oid, proc.oid, 'EXECUTE')))
     or (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; ')
           from pg_trigger trigger_row
          where trigger_row.tgrelid = 'identity.outreach_health_id_claims'::regclass
            and trigger_row.tgname = 'outreach_health_id_claims_sealed_qa') is distinct from 'O ' || guard_trigger
     or coalesce((select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                                    order by trigger_row.tgname collate "C")
                    from pg_trigger trigger_row
                   where trigger_row.tgrelid = 'identity.outreach_health_id_claims'::regclass
                     and not trigger_row.tgisinternal and trigger_row.tgname <> 'outreach_health_id_claims_sealed_qa'),
                 '') is distinct from claim_triggers_before then
    raise exception using errcode = '55000', message = '0221: post-check failed: G11q or its trigger';
  end if;
  -- O8's reader exactly as written: owner, EXECUTE for the Identity runtime only, settings, comment, no number.
  if not exists (select 1 from pg_proc proc
                   join pg_language language_row on language_row.oid = proc.prolang
                  where proc.oid = to_regprocedure(reader_signature)
                    and proc.proowner = owner_oid and proc.proacl = reader_acl
                    and language_row.lanname || '|' || proc.provolatile::text || '|' || proc.prosecdef::text || '|'
                        || coalesce(array_to_string(proc.proconfig, ';'), '') || '|' = reader_settings
                    and proc.prosrc = reader_body and md5(proc.prosrc) = reader_md5
                    and proc.prosrc !~ '\m[0-9]{4}\M'
                    and obj_description(proc.oid, 'pg_proc') = reader_comment) then
    raise exception using errcode = '55000', message = '0221: post-check failed: identity.outreach_phone_taken';
  end if;
  -- The pinned functions and the members table unchanged.
  if exists (select 1 from generate_series(1, array_length(helpers, 1)) n
              left join pg_proc proc on proc.oid = to_regprocedure(helpers[n][1])
             where md5(proc.prosrc) is distinct from helpers[n][2])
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
      message = '0221: post-check failed: the pinned functions or identity.sealed_qa_members';
  end if;

  raise notice '0221: a QA outreach group creates Health IDs as a real group does, to any email; the account and patient it creates are sealed QA in the same transaction, its duplicate flags read its own side, and the outreach counts leave QA out; PHONE_TAKEN reads the group''s own side (identity.outreach_phone_taken for Identity); a QA group invites any address and its new helpers are sealed QA logins, who start no QA group; a claim binds a patient and an account on one side only (G11q); the sealed demo is refused.';
end
$qaoutreach$;
