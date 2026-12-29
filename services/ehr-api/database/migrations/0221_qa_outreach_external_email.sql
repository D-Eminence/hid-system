-- QA class B item B3 (provisional 0221): a QA outreach group creates Health
-- IDs as a real group does, to any email address once a new platform control
-- is on (seeded off: until then, to the owner's test addresses only), and
-- everything it creates is sealed QA. The sealed demo stays refused. Applies
-- after 0177 (the live release of 29 December 2026) and QA items 16-18's
-- 0218. The number is provisional. No migration number appears inside a
-- function body this file writes, so renumbering keeps every md5; its
-- messages start with the number (the runner's dry run reads a busy refusal
-- by it). The declaration in config/production-schema-compatibility.json is
-- not part of this file.
--
-- Pins: every function this file replaces, calls or whose behaviour it relies
-- on has one md5, measured on a database at 0001-0177 with 0218; B1's 0219
-- may be there or not (it replaces none of them).
--
-- Why: the owner, through the coordinator on 7 December 2026 (hid-system
-- #258): "QA outreach allow external mail". The coordinator's item 3: refuse
-- at Demo only; new outreach Health IDs at a QA group are sealed into
-- identity.sealed_qa_members, and identity.outreach_health_id_counts leaves
-- QA out; the email code may go to any address; the other QA email limits
-- (share invitations, sign-in email change, emergency-contact email) are
-- unchanged. Until this file, every step of a QA group's Health ID is refused
-- by 0119's registration read (0123's forward hook). The coordinator's review
-- of 29 December 2026 (hid-system #435) added that both mails and the
-- invitation page say first that it is a test (O9), and an off switch for
-- mail outside the owner's addresses (O10).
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
--    outreach group invites any address 0115 accepts, while O10's control is
--    on; only the sealed demo invites no one (22023
--    OUTREACH_INVITATION_INVALID, the same code). No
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
-- O8 PHONE_TAKEN per side (option B of Q4, the question for the owner on a
--    phone held on both sides). Another answer changes the bodies of the
--    code start, the no-contact path and identity.outreach_phone_taken in
--    this file; that function and its grant stay, so runtime-grants.sql does
--    not change with it. The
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
-- O9 "This is a test": whoever goes on with either mail gets a sealed test
--    login on that address for good. identity-api decides it from
--    identity.sealed_qa_facility of the group's facility, never from the
--    group's name, and sends nothing when it can't. For the page an
--    invitation's link opens, new identity.outreach_invitation_test_group
--    (invitation, link) answers whether the invitation is a QA group's: null
--    when the link is not this invitation's, the system actor only
--    (identity.outreach_signup_context), EXECUTE for the Identity runtime
--    only.
-- O10 The off switch, 0115's way: the platform control
--    qa_external_mail_enabled, seeded OFF (the control_settings key CHECK and
--    platform.control_enabled carry the 12 existing keys plus this one).
--    While it is off, a QA outreach group mails only the owner's test
--    addresses (identity.sealed_qa_recipient), by one owner-only rule, new
--    identity.sealed_qa_mail_off(facility, address), read in four places:
--      G9q: an invitation written for, or moved to, another address: 55000
--        SEALED_QA_EXTERNAL_MAIL_OFF, nothing written;
--      identity.outreach_health_id_start: the same, no code and no audit row
--        (a new code is another start, so this covers sending again);
--      identity.outreach_health_id_confirm: the same (below);
--      identity.outreach_invitation_for_link (0115's body; the preview and
--        both acceptances read it): the answer qa_external_mail_off (below).
--    A control that cannot be read counts as off. A real group is never
--    refused by it, whatever the address, and the no-contact path sends no
--    mail, so it is not touched.
--    What was sent before it was switched off is stopped, not undone: an
--    invitation already sent to an outside address can't be opened or
--    accepted, and a code already sent there can't be confirmed; no login or
--    Health ID is created from either. Nothing is cancelled or counted as an
--    attempt, so both work again if the control is switched on before they
--    expire (7 days; the code's minutes). Logins and Health IDs already
--    created stay, sealed QA. A confirmation that had already created the
--    Health ID is still answered on a retry.
--    Switch it on only when the identity-api and notification-api of this
--    pull request run and the website says on the invitation page, and to the
--    volunteer before a code is sent, that this is a test.
-- The ten bodies are CREATE OR REPLACE from their live definitions with text
-- replacements, each anchor found exactly once, so owner, ACL, SECURITY
-- DEFINER, volatility, language and search_path stay as they are. G11q's
-- function is plpgsql, volatile, SECURITY DEFINER, search_path pg_catalog,
-- pg_temp, owned by the owner of identity.sealed_qa_members, with EXECUTE
-- revoked from PUBLIC and granted to no role (it runs only as a trigger).
-- identity.outreach_phone_taken (O8), identity.sealed_qa_mail_off (O10) and
-- identity.outreach_invitation_test_group (O9) are plpgsql, stable, SECURITY
-- DEFINER, search_path pg_catalog, pg_temp, the same owner's, EXECUTE revoked
-- from PUBLIC; the first and the last are granted to hid_identity_runtime
-- (when that role exists: a fresh build may apply this file before the
-- runtime roles are made), as runtime-grants.sql grants them. Fourteen
-- comments say what changed. One row is written, the control's; no audit row
-- (as 0115: it is seeded off; switching it is audited). No table, column,
-- index or policy changes, no constraint but the control's key CHECK, and no
-- grant but those two.
--
-- Locks: SHARE ROW EXCLUSIVE on identity.outreach_health_id_claims (CREATE
-- TRIGGER takes it anyway; taken first so it is never upgraded): its writers
-- (the no-contact path, the scrubs, the redaction trigger) wait until this
-- transaction commits (milliseconds); its readers do not. ACCESS EXCLUSIVE on
-- platform.control_settings (the CHECK, the new row, and FORCE lifted for it
-- when it is on, as the policies admit only platform administrators; put back
-- in the same transaction): whatever reads a platform control waits as long.
-- ACCESS SHARE on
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
-- What waits: the website's words (the invitation page and the volunteer's
-- screen, docs/INTERFACE_CONTRACT.md section 52); the final number; the
-- declaration; the owner's answers on an outside address staying with the
-- test side (Q1: only words depend on it) and on the phone rule (Q4, O8).
--
-- Old services on this schema, and deploy order: today's identity-api works
-- with this file unchanged (a QA group's Health ID steps start to work, to
-- the owner's test addresses; its Platform controls list the new control but
-- it refuses to switch it, so on the way forward outside mail stays off until
-- the identity-api of this pull request runs; on the way back, see below).
-- That identity-api sends a test group's mail
-- with a field an older notification-api refuses (400), so nothing goes out
-- unmarked. But this file must not be applied before the identity-api of QA items 17 and 18
-- (0218's pull request) is deployed: that identity-api asks 0218's
-- identity.desk_health_id_issued for a desk's "No such patient" answer; an
-- older one reads a Health ID's side from its shape, so a real desk typing a
-- QA outreach Health ID (an ordinary 6-character one) would learn that it
-- exists. The database can check only that 0218 is applied (step 0); the
-- release note states the identity-api condition. With O8, the identity-api
-- of this pull request asks identity.outreach_phone_taken for its phone
-- preflight and, while that function is missing (42883: before this file is
-- live, or after an undo), reads 0058's global preflight instead, as an older
-- identity-api does; that only refuses more, so either deploy order works;
-- likewise, while identity.outreach_invitation_test_group is missing because
-- this file is not live yet, no QA group's invitation can have gone outside,
-- and the page is told so.
--
-- To stop test groups' invitations and codes going outside: switch the control
-- off (above); nothing is undone. Notices to a QA login already made at an
-- outside address (its records opened, an appointment, a forgotten password)
-- still go to it: they read neither the seal nor the control.
-- To roll back a release with this file: FIRST switch the control off, while
-- this pull request's identity-api still runs (an older one mails outside
-- without saying that it is a test, and refuses to switch the control; if it
-- already runs, suspend the QA groups from support's list); then roll back
-- images only, never the grants file. This file stays applied, today's images
-- work on it, and an older runtime-grants.sql knows nothing of the functions it
-- adds: run again, it takes their grants away and invitation links stop opening.
--
-- Undo (not in the ledger; by hand, only if the owner signs it), in one
-- transaction: LOCK TABLE identity.outreach_health_id_claims,
-- platform.control_settings IN ACCESS EXCLUSIVE MODE NOWAIT; DROP TRIGGER
-- outreach_health_id_claims_sealed_qa ON
-- identity.outreach_health_id_claims; drop its function; cancel the QA groups'
-- pending invitations to outside addresses (without the control's check their
-- pages would open again, and say nothing of a test); put O1-O3, O5, O6,
-- G8q and the invitation's link read back from their definitions with the
-- replacements reversed (the post-check's reverse replacement gives exactly
-- the pinned before md5s) and their comments back as 0119 and 0120 wrote them
-- (O5, O6, G8q and the link read had none); put O8's code start back the same
-- way, and drop identity.outreach_phone_taken,
-- identity.outreach_invitation_test_group and identity.sealed_qa_mail_off
-- (this pull request's identity-api then reads 0058's global preflight
-- again); the control may stay, off and read by nothing (its switches are in
-- platform.control_events, which refer to it); keep
-- O4 (reverting it would count the QA Health IDs made meanwhile). Accounts
-- and patients sealed meanwhile stay sealed QA (membership is permanent);
-- QA groups are refused again, and a new helper at a QA group again fails at
-- G2q. Take this file's lines out of runtime-grants.sql too: they name functions
-- that are then gone, so the next role bootstrap would fail (applying nothing).
--
-- The whole file is one statement (do $qaoutreach$), so whatever raises in
-- it, however the file is run, applies nothing:
-- 0. The applier is the owner of identity.outreach_health_id_confirm, or
--    inherits from it and may SET ROLE to it (42501); markers of the files whose objects it uses
--    (55000 "0221: 0001-0177 and 0218 must be applied first"):
--    the link, challenge, claim, control and both members tables, every body
--    it replaces or pins, and 0218's identity.desk_health_id_issued; one
--    owner for the ten bodies, identity.sealed_qa_members,
--    identity.outreach_health_id_claims and platform.control_settings
--    (42501; so every member insert runs
--    as the table's owner, outside its policy); that owner may run every
--    helper each new body and new function calls (42501 "0221: <function> (owner
--    <role>) cannot run <helper>": the helpers are revoked from PUBLIC and a
--    plpgsql body is not checked when it is created); then the locks.
-- 1. Preconditions (55000; nothing applied):
--    a. not applied yet: "0221: already applied" when the ten bodies are at
--       their after-md5s with their settings and comments, and G11q's
--       function and trigger, the three other new functions and the
--       control's key CHECK are exactly this file's; "0221: the schema is
--       not in the reviewed state" when any body is at its after-md5 or
--       holds this file's text, or a new function, the trigger or the
--       control's key exists, otherwise;
--    b. the ten bodies at their before-md5s, each anchor once; each
--       plpgsql, SECURITY DEFINER (the link read is not), with its
--       search_path and volatility, and
--       EXECUTE for the runtime roles runtime-grants.sql
--       grants it to (granted by the owner, no grant option, no PUBLIC but
--       on platform.control_enabled, 0040's), or
--       for no role at all: a fresh build applies every file before
--       runtime-grants.sql, while the runtime roles may already exist in the
--       cluster; the unchanged functions they call or rely on at
--       their md5s (the eligibility check and the open challenge, G2q on
--       memberships, the five seal helpers, the members'
--       not-demo trigger, the signed-in acceptance, the volunteer's
--       attachment, the invitation's preview and its caller check, and the
--       owner's-domain recipient check);
--    c. identity.sealed_qa_members as 0123 made it;
--    e. identity.outreach_health_id_claims with its uuid columns patient_id
--       (not null) and claimed_account_id;
--    f. the control's key CHECK as 0156 left it, and (as the owner) exactly
--       the 12 controls;
--    d. (as the owner) no outreach Health ID link, code or claim at a sealed
--       QA or demo facility ("0221: ... the seal was bypassed ...; ask the
--       owner"), and no QA group's invitation outside the owner's domain
--       ("0221: ... G9q was bypassed ...").
-- 2. As the owner of identity.sealed_qa_members (set back after): the ten
--    bodies with their comments; G11q, its comment and its trigger; the three
--    other new functions, their grants and comments; the control's key CHECK
--    and its row, off.
-- 3. Post-checks: each body at its after-md5, exactly the old body with the
--    replacements (forward and reversed), each inserted text once, no number
--    added; owner, ACL, SECURITY DEFINER, volatility, language and settings
--    unchanged; the helper privileges again; G11q exactly as written (owner
--    only, no runtime role, settings, comment, no number) and its trigger
--    exactly as written, enabled, the claims table's other triggers
--    unchanged; the three other new functions exactly as written (owner,
--    grants, settings, comment, no number); the control seeded off, 13
--    controls, its key CHECK exactly as written, FORCE as it was;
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
     'c1ef5448c5b74d8d0e99468e8c9729cd', '2411b200caf850fd6f206e381323a919',
     'plpgsql|v|true|search_path=pg_catalog, pg_temp|', 'hid_identity_runtime,hid_schema_test_runtime', 'qa_group'],
    ['unclaimed', 'identity.outreach_health_id_create_unclaimed(uuid,text,bytea,character,text,character,text,text)',
     '6d0fa1f46802e5a89bad8c259fd89323', '072a5e461582f4ca4c9508cff2be193d',
     'plpgsql|v|true|search_path=pg_catalog, pg_temp|', 'hid_identity_runtime,hid_schema_test_runtime', 'qa_group'],
    ['counts', 'identity.outreach_health_id_counts()',
     '6286747f6d5ddefe8724d0620b446d4e', 'aa571938bf3f23b8cad991fb77182660',
     'plpgsql|s|true|search_path=pg_catalog, pg_temp|', 'hid_identity_runtime,hid_schema_test_runtime',
     'sealed_qa_ids'],
    ['invitations', 'identity.outreach_invitations_sealed_qa()',
     'e97e97d131e1f9f1258f66bc9229dcb9', '6c45af220c5974fb16ba497652b5f1c7',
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
     '5fb183edf3556acbbdf153a48d85e38a', 'd4214f1bbb20ab17634f7e0fa406631b',
     'plpgsql|v|true|search_path=pg_catalog, pg_temp|', 'hid_identity_runtime,hid_schema_test_runtime',
     'identity.sealed_qa_facility(registration.facility_id)'],
    ['link', 'identity.outreach_invitation_for_link(uuid,character)',
     '9d1a5bfca37466e8c44a58d7e43ada6c', 'f830b9a970d99a72b66c4423d3f19a2e',
     'plpgsql|v|false|search_path=pg_catalog, identity, pg_temp|', '', 'qa_external_mail_off'],
    ['controls', 'platform.control_enabled(text)',
     '3fe37993cd36970f2d957d29b8bc39f3', '4cd929c6639ed3a076decb0a9333772a',
     'plpgsql|s|true|search_path=platform, pg_catalog, pg_temp|PUBLIC:EXECUTE/owner', '',
     'qa_external_mail_enabled']];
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
    ['identity.preview_outreach_invitation(uuid,character)', '80743b27ed5a6c7f5120883cf9c4a6f6'],
    ['identity.outreach_signup_context()', 'c7cec72c0c470eecc2d42072cbea55c7'],
    ['identity.sealed_qa_recipient(text)', '7bb9434e607271d72c1e02f0961bce13']];
  -- The helpers each new body (by key), G11q and the other new functions (by theirs) call; their owner must be able to
  -- run each. identity.sealed_qa_mail_off, which four bodies call, is that owner's own.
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
    ['mail', 'identity.sealed_qa_facility(uuid)'],
    ['mail', 'identity.sealed_qa_recipient(text)'],
    ['mail', 'platform.control_enabled(text)'],
    ['test_group', 'identity.outreach_signup_context()'],
    ['test_group', 'identity.sealed_qa_facility(uuid)'],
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
    -- O5 G9q, and O10's switch.
    ['invitations',
     E'  if identity.sealed_qa_facility(new.facility_id) and not identity.sealed_qa_recipient(new.invitee_email) then\n',
     E'  -- While mail to outside addresses is switched off, a QA outreach group invites the owner''s test addresses only;\n'
     || E'  -- otherwise any address.\n'
     || E'  if identity.sealed_qa_mail_off(new.facility_id, new.invitee_email) then\n'
     || E'    raise exception using errcode = ''55000'', message = ''SEALED_QA_EXTERNAL_MAIL_OFF'';\n'
     || E'  end if;\n'
     || E'  -- The sealed demo invites no one: no demo outreach group can exist\n'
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
     || E'                 and identity.sealed_qa_patient(patient.id) = qa_group) then\n'],
    -- O10 the off switch: the code start, the confirmation, the invitation's link and the control's key.
    ['start',
     E'  -- A request id already used (a retried request whose code then failed or\n',
     E'  -- While mail to outside addresses is switched off, a QA group''s code goes to the owner''s test addresses only.\n'
     || E'  if identity.sealed_qa_mail_off(registration.facility_id, normalized_email) then\n'
     || E'    raise exception using errcode = ''55000'', message = ''SEALED_QA_EXTERNAL_MAIL_OFF'';\n'
     || E'  end if;\n'
     || E'  -- A request id already used (a retried request whose code then failed or\n'],
    ['confirm',
     E'  perform identity.outreach_health_id_eligible(requested_case_id);\n',
     E'  perform identity.outreach_health_id_eligible(requested_case_id);\n'
     || E'  -- A code sent to an outside address before that mail was switched off: nothing is created and no attempt is\n'
     || E'  -- counted, so it works again if it is switched on before the code expires.\n'
     || E'  if identity.sealed_qa_mail_off(registration.facility_id, normalized_email) then\n'
     || E'    raise exception using errcode = ''55000'', message = ''SEALED_QA_EXTERNAL_MAIL_OFF'';\n'
     || E'  end if;\n'],
    ['link',
     E'    answer := ''group_unavailable'';\n  else\n',
     E'    answer := ''group_unavailable'';\n'
     || E'  -- A QA group''s invitation sent to an outside address before that mail was switched off: it stays pending and\n'
     || E'  -- works again if it is switched on before the invitation expires.\n'
     || E'  elsif identity.sealed_qa_mail_off(invitation.facility_id, invitation.invitee_email) then\n'
     || E'    answer := ''qa_external_mail_off'';\n'
     || E'  else\n'],
    ['controls',
     E'    ''outreach_organiser_signup_enabled'',''appointment_sms_reminders_enabled''\n  ) then\n',
     E'    ''outreach_organiser_signup_enabled'',''appointment_sms_reminders_enabled'',\n'
     || E'    ''qa_external_mail_enabled''\n  ) then\n']];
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
    || '_UNDER_18 / _NAME_INVALID (a name with nothing printable), 55000 SEALED_QA_EXTERNAL_MAIL_OFF (a QA group''s '
    || 'code to an outside address while qa_external_mail_enabled is off; no attempt counted). The registration''s phone, never proven, is not '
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
    || 'group invites any address while the platform control qa_external_mail_enabled is on, and only the owner''s '
    || 'test addresses while it is off (55000 SEALED_QA_EXTERNAL_MAIL_OFF); the sealed demo invites no one (22023 '
    || 'OUTREACH_INVITATION_INVALID; no demo outreach group can exist today, so that clause is never reached).';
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
    || '(detail cooldown:<seconds>), a request id already used (55000 OUTREACH_HEALTH_ID_REQUEST_USED), a QA group''s '
    || 'code to an address other than the owner''s test addresses while the platform control qa_external_mail_enabled '
    || 'is off (55000 SEALED_QA_EXTERNAL_MAIL_OFF), and every refusal of identity.outreach_health_id_registration. One audit row (counts only).';
  link_comment constant text := '0115, with QA item B3''s off switch (29 December 2026): an outreach invitation found '
    || 'by its link, and whether it can be used: invalid (a wrong link counts), used, expired, group_unavailable, '
    || 'qa_external_mail_off (a QA group''s invitation to an address other than the owner''s test addresses while the '
    || 'platform control qa_external_mail_enabled is off; it stays pending) or ready. Its callers (the preview and '
    || 'both acceptances) go on only when ready.';
  controls_comment constant text := '0040, with every control added since: whether a platform control is on. '
    || 'qa_external_mail_enabled (QA item B3, 29 December 2026; seeded off): a QA outreach group''s mail to addresses '
    || 'other than the owner''s test addresses. 22023 PLATFORM_CONTROL_INVALID for a key not listed, 55000 '
    || 'PLATFORM_CONTROL_UNAVAILABLE when the control cannot be read.';
  comments text[];
  -- O8: identity.outreach_phone_taken.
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
  -- O10: identity.sealed_qa_mail_off.
  mail_body constant text := $fn$
begin
  -- Whether an outreach group's mail to this address is switched off: a QA group's, to any address but the owner's
  -- test addresses, while the platform control is off. Never a real group's. A control that cannot be read counts as
  -- off.
  if not identity.sealed_qa_facility(requested_facility_id) or identity.sealed_qa_recipient(requested_address) then
    return false;
  end if;
  begin
    return not platform.control_enabled('qa_external_mail_enabled');
  exception when object_not_in_prerequisite_state then
    return true;
  end;
end
$fn$;
  mail_comment constant text := 'QA item B3''s off switch (29 December 2026): whether an outreach group''s mail to an '
    || 'address is switched off: true only for a sealed QA group, an address other than the owner''s test addresses '
    || '(identity.sealed_qa_recipient) and the platform control qa_external_mail_enabled off or unreadable. Read when '
    || 'an outreach invitation is written or its link used, and when a Health ID code is started or confirmed. EXECUTE '
    || 'for no role.';
  -- O9: identity.outreach_invitation_test_group.
  test_group_body constant text := $fn$
begin
  -- Whether the outreach invitation this link opens is a QA group's, so that the page says first that it is a test.
  -- Null when the link is not this invitation's. The system actor only, as the preview.
  perform identity.outreach_signup_context();
  return (select identity.sealed_qa_facility(invitation.facility_id) from identity.outreach_invitations invitation
           where invitation.id = requested_invitation_id and invitation.link_token_hmac = requested_link_token_hmac);
end
$fn$;
  test_group_comment constant text := 'QA item B3 (29 December 2026): whether the outreach invitation a link opens is '
    || 'a sealed QA group''s, so that Identity can say first that it is a test (who accepts gets a test login on that '
    || 'address for good); null when the link is not this invitation''s. The system actor only (42501 '
    || 'OUTREACH_ORGANISER_SIGNUP_DENIED otherwise, as identity.preview_outreach_invitation); EXECUTE for the Identity '
    || 'runtime only.';
  -- The three: key, signature, md5 of the body, the runtime role granted EXECUTE ('' none), the declared signature,
  -- body and comment. Each is plpgsql, stable, SECURITY DEFINER and answers boolean.
  added constant text[][] := array[
    ['reader', 'identity.outreach_phone_taken(uuid,character[])', '42e2f9d722a802b48f3fa3f4524c19c2',
     'hid_identity_runtime',
     'identity.outreach_phone_taken(requested_facility_id uuid, requested_lookups char(64)[])',
     reader_body, reader_comment],
    ['mail', 'identity.sealed_qa_mail_off(uuid,text)', '879951ffee7be84a784b528e653f5cfe', '',
     'identity.sealed_qa_mail_off(requested_facility_id uuid, requested_address text)', mail_body, mail_comment],
    ['test_group', 'identity.outreach_invitation_test_group(uuid,character)', 'fb71c3903cac067536df52639de07962',
     'hid_identity_runtime',
     'identity.outreach_invitation_test_group(requested_invitation_id uuid, requested_link_token_hmac char(64))',
     test_group_body, test_group_comment]];
  added_settings constant text := 'plpgsql|s|true|search_path=pg_catalog, pg_temp|';
  -- O10: the control, its key CHECK before and after, as PostgreSQL prints it, and the controls' keys before.
  control_key_added constant text := 'qa_external_mail_enabled';
  control_reason constant text := 'Test groups'' mail to outside addresses ships off; on only when the website says '
    || 'first that it is a test';
  control_keys_before constant text[] := array['patient_portal_enabled', 'provider_portal_enabled',
    'outreach_portal_enabled', 'maintenance_mode', 'uploads_enabled', 'break_glass_enabled',
    'provider_self_service_enabled', 'staff_invitations_enabled', 'cross_facility_orders_enabled',
    'cross_facility_route_access_enabled', 'outreach_organiser_signup_enabled', 'appointment_sms_reminders_enabled'];
  control_check_before text;
  control_check_after text;
  controls_forced boolean;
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
                     accept_comment, organisations_comment, start_comment, link_comment, controls_comment];
  control_check_before := (select 'CHECK ((control_key = ANY (ARRAY['
                             || string_agg(quote_literal(listed.key) || '::text', ', ' order by listed.n) || '])))'
                             from unnest(control_keys_before) with ordinality listed(key, n));
  control_check_after := replace(control_check_before, '])))', ', ' || quote_literal(control_key_added) || '::text])))');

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
     or to_regclass('platform.control_settings') is null
     or to_regprocedure('identity.desk_health_id_issued(uuid,text)') is null
     or exists (select 1 from generate_series(1, array_length(targets, 1)) n where to_regprocedure(targets[n][2]) is null)
     or exists (select 1 from generate_series(1, array_length(helpers, 1)) n where to_regprocedure(helpers[n][1]) is null)
  then
    raise exception using errcode = '55000', message = '0221: 0001-0177 and 0218 must be applied first';
  end if;
  with foreign_owned as (
         select relation_name as what
           from unnest(array['identity.sealed_qa_members', 'identity.outreach_health_id_claims',
                             'platform.control_settings']) relation_name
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
  -- The new bodies and functions run as that owner and call helpers revoked from PUBLIC; plpgsql checks no privilege
  -- when a body is created, so a gap would show only at runtime.
  select string_agg(format('%s (owner %s) cannot run %s',
                      coalesce(case when called[n][1] = 'guard' then guard_signature end,
                               (select added[a][2] from generate_series(1, array_length(added, 1)) a
                                 where added[a][1] = called[n][1]),
                               (select targets[t2][2] from generate_series(1, array_length(targets, 1)) t2
                                 where targets[t2][1] = called[n][1])),
                      pg_get_userbyid(owner_oid), called[n][2]), ', ' order by n)
    into missing
    from generate_series(1, array_length(called, 1)) n
   where not has_function_privilege(owner_oid, to_regprocedure(called[n][2]), 'EXECUTE');
  if missing is not null then
    raise exception using errcode = '42501', message = '0221: ' || missing;
  end if;

  loop
  attempt := attempt + 1;
  begin
  lock table identity.outreach_health_id_claims in share row exclusive mode nowait;
  lock table platform.control_settings in access exclusive mode nowait;
  lock table identity.sealed_qa_members, identity.sealed_demo_members, identity.outreach_registration_health_ids,
    identity.outreach_health_id_challenges, identity.outreach_invitations in access share mode nowait;
  exit;

  exception when lock_not_available then
    if holding then
      raise exception using errcode = '55P03',
        message = '0221: a table this file changes or reads (identity.outreach_health_id_claims, '
          || 'platform.control_settings, identity.sealed_qa_members, identity.sealed_demo_members, identity.outreach_registration_health_ids, '
          || 'identity.outreach_health_id_challenges, identity.outreach_invitations) is busy, and this transaction '
          || 'already holds an earlier '
          || 'migration''s locks, so it does not wait; nothing applied; run the release again at a quieter time';
    end if;
    if attempt >= 50 then
      raise exception using errcode = '55P03',
        message = '0221: a table this file changes or reads (identity.outreach_health_id_claims, '
          || 'platform.control_settings, identity.sealed_qa_members, identity.sealed_demo_members, identity.outreach_registration_health_ids, '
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
  -- function and trigger, the other new functions and the control's key CHECK exactly as this file writes them.
  touched := exists (select 1 from generate_series(1, array_length(targets, 1)) n
                       join pg_proc proc on proc.oid = to_regprocedure(targets[n][2])
                      where md5(proc.prosrc) = targets[n][4] or strpos(proc.prosrc, targets[n][7]) > 0)
    or to_regprocedure(guard_signature) is not null
    or exists (select 1 from pg_trigger trigger_row where trigger_row.tgname = 'outreach_health_id_claims_sealed_qa')
    or exists (select 1 from generate_series(1, array_length(added, 1)) n where to_regprocedure(added[n][2]) is not null)
    or exists (select 1 from pg_constraint constraint_row
                where constraint_row.conrelid = 'platform.control_settings'::regclass
                  and strpos(pg_get_constraintdef(constraint_row.oid), control_key_added) > 0);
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
      and not exists (select 1 from generate_series(1, array_length(added, 1)) n
                       where not exists (
                         select 1 from pg_proc proc
                           join pg_language language_row on language_row.oid = proc.prolang
                          where proc.oid = to_regprocedure(added[n][2]) and proc.proowner = owner_oid
                            and proc.proacl = array[makeaclitem(owner_oid, owner_oid, 'EXECUTE', false)]
                                || coalesce((select array[makeaclitem(role_row.oid, owner_oid, 'EXECUTE', false)]
                                               from pg_roles role_row where role_row.rolname = added[n][4]),
                                            array[]::aclitem[])
                            and language_row.lanname || '|' || proc.provolatile::text || '|' || proc.prosecdef::text
                                || '|' || coalesce(array_to_string(proc.proconfig, ';'), '') || '|' = added_settings
                            and proc.prosrc = added[n][6] and md5(proc.prosrc) = added[n][3]
                            and obj_description(proc.oid, 'pg_proc') = added[n][7]))
      and (select string_agg(pg_get_constraintdef(constraint_row.oid), '; ') from pg_constraint constraint_row
            where constraint_row.conrelid = 'platform.control_settings'::regclass
              and constraint_row.conname = 'control_settings_control_key_check')
          = control_check_after;
    if exact then
      raise exception using errcode = '55000', message = '0221: already applied';
    end if;
    raise exception using errcode = '55000',
      message = '0221: the schema is not in the reviewed state (a body this file replaces holds its text or is at '
        || 'its after-md5, or a function or trigger this file creates exists, or the controls'' CHECK lists its key, '
        || 'with other content than this file leaves); nothing applied';
  end if;

  -- b. The bodies as 0001-0177 (and 0218) leave them, each anchor once, with their settings and grants; the pinned functions.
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

  -- c. identity.sealed_qa_members as 0123 made it.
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

  -- f. The control's key CHECK as 0156 left it (its rows are read below, as the owner).
  if (select string_agg(pg_get_constraintdef(constraint_row.oid), '; ') from pg_constraint constraint_row
       where constraint_row.conrelid = 'platform.control_settings'::regclass
         and constraint_row.conname = 'control_settings_control_key_check')
     is distinct from control_check_before then
    raise exception using errcode = '55000',
      message = '0221: platform.control_settings does not list exactly the 12 controls 0156 left; nothing applied';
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
  -- f. Exactly the 12 controls. FORCE is lifted, only if it is on, until the control is written (the policies admit
  -- only platform administrators); this transaction holds the table alone.
  select relation.relforcerowsecurity into controls_forced
    from pg_class relation where relation.oid = 'platform.control_settings'::regclass;
  if controls_forced then
    execute 'alter table platform.control_settings no force row level security';
  end if;
  if (select array_agg(control.control_key order by control.control_key collate "C") from platform.control_settings control)
     is distinct from (select array_agg(listed.key order by listed.key collate "C") from unnest(control_keys_before) listed(key))
  then
    raise exception using errcode = '55000',
      message = '0221: platform.control_settings does not hold exactly the 12 controls 0156 left; nothing applied';
  end if;

  -- 2. The bodies: each body from its live definition with its replacements, in order.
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

  -- O8, O10 and O9: the other new functions, EXECUTE for their owner and, where listed, the Identity runtime only.
  for t in 1 .. array_length(added, 1) loop
    execute format('create function %s returns boolean language plpgsql stable security definer '
      || 'set search_path = pg_catalog, pg_temp as %L', added[t][5], added[t][6]);
    execute format('revoke all on function %s from public', added[t][2]);
    if exists (select 1 from pg_roles role_row where role_row.rolname = added[t][4]) then
      execute format('grant execute on function %s to %I', added[t][2], added[t][4]);
    end if;
    execute format('comment on function %s is %L', added[t][2], added[t][7]);
  end loop;

  -- O10: the control's key and its row, off; then FORCE as it was.
  alter table platform.control_settings drop constraint control_settings_control_key_check;
  execute 'alter table platform.control_settings add constraint control_settings_control_key_check '
    || control_check_after;
  insert into platform.control_settings (control_key, enabled, reason, updated_by)
  values (control_key_added, false, control_reason, null);
  if (select count(*) from platform.control_settings) <> array_length(control_keys_before, 1) + 1
     or not exists (select 1 from platform.control_settings control
                     where control.control_key = control_key_added and not control.enabled)
     or platform.control_enabled(control_key_added) then
    raise exception using errcode = '55000', message = '0221: post-check failed: the control is not seeded off';
  end if;
  if controls_forced then
    execute 'alter table platform.control_settings force row level security';
  end if;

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
  -- The helper privileges again, on the owners of the replaced bodies and the new functions.
  if exists (select 1 from generate_series(1, array_length(called, 1)) n
              where not has_function_privilege(
                      (select proc.proowner from pg_proc proc
                        where proc.oid = to_regprocedure(coalesce(
                                case when called[n][1] = 'guard' then guard_signature end,
                                (select added[a][2] from generate_series(1, array_length(added, 1)) a
                                  where added[a][1] = called[n][1]),
                                (select targets[t2][2] from generate_series(1, array_length(targets, 1)) t2
                                  where targets[t2][1] = called[n][1])))),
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
  -- The other new functions exactly as written: owner, grants, settings, comment, no number; no runtime role but the
  -- one listed may run them.
  if exists (select 1 from generate_series(1, array_length(added, 1)) n
              where not (exists (
                         select 1 from pg_proc proc
                           join pg_language language_row on language_row.oid = proc.prolang
                          where proc.oid = to_regprocedure(added[n][2]) and proc.proowner = owner_oid
                            and proc.proacl = array[makeaclitem(owner_oid, owner_oid, 'EXECUTE', false)]
                                || coalesce((select array[makeaclitem(role_row.oid, owner_oid, 'EXECUTE', false)]
                                               from pg_roles role_row where role_row.rolname = added[n][4]),
                                            array[]::aclitem[])
                            and language_row.lanname || '|' || proc.provolatile::text || '|' || proc.prosecdef::text
                                || '|' || coalesce(array_to_string(proc.proconfig, ';'), '') || '|' = added_settings
                            and proc.prosrc = added[n][6] and md5(proc.prosrc) = added[n][3]
                            and proc.prosrc !~ '\m[0-9]{4}\M'
                            and obj_description(proc.oid, 'pg_proc') = added[n][7]))) then
    raise exception using errcode = '55000', message = '0221: post-check failed: the new functions';
  end if;
  -- The control's key CHECK exactly as written, and FORCE as it was.
  if (select string_agg(pg_get_constraintdef(constraint_row.oid), '; ') from pg_constraint constraint_row
       where constraint_row.conrelid = 'platform.control_settings'::regclass
         and constraint_row.conname = 'control_settings_control_key_check')
     is distinct from control_check_after
     or (select relation.relforcerowsecurity from pg_class relation
          where relation.oid = 'platform.control_settings'::regclass) is distinct from controls_forced then
    raise exception using errcode = '55000', message = '0221: post-check failed: platform.control_settings';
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

  raise notice '0221: a QA outreach group creates Health IDs as a real group does, to any email; the account and patient it creates are sealed QA in the same transaction, its duplicate flags read its own side, and the outreach counts leave QA out; PHONE_TAKEN reads the group''s own side (identity.outreach_phone_taken for Identity); a QA group invites any address and its new helpers are sealed QA logins, who start no QA group; while the new platform control qa_external_mail_enabled is off, as it is now, its mail goes to the owner''s test addresses only; a claim binds a patient and an account on one side only (G11q); the sealed demo is refused.';
end
$qaoutreach$;
