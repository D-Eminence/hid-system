-- QA item 5 (provisional 0216): QA Hospital, QA Laboratory and QA Pharmacy
-- become self-service facilities in the reviewed state, so the QA facility
-- administrator uses the Staff page, edits the facility profile and invites
-- logins as a real self-service facility's administrator does; a QA facility
-- may invite only the owner's own addresses, and the account its acceptance
-- creates is a sealed QA account before its membership is written. The
-- sealed demo facility stays refused. Written on staging-novu-ci-20261005 at
-- dc90a888 (0001-0169). It applies there (its own branch) and after 0170
-- (j-int), release J's 0171-0174 and QA item 1's 0215. The number is
-- provisional. No migration number appears inside a function body this file
-- writes, so renumbering keeps every md5; its messages start with the number
-- (the runner's dry run reads a busy refusal by it), as 0174's do. The
-- declaration in config/production-schema-compatibility.json is not part of
-- this file.
--
-- Pins that accept two bodies: release J changes four bodies this file reads.
-- 0171 replaces identity.open_staff_invitation and
-- identity.signed_in_staff_invitation (the inviter's name), and 0174 replaces
-- identity.attach_invited_member and identity.staff_invitable_roles (it adds
-- community_health_worker). This file does not rely on the lines that differ.
-- So each of these four pins accepts exactly two md5s: the body on dc90a888
-- and the body after 0174 and 0215. Both were measured on databases, not
-- worked out by hand. Any third body is refused. Every other pin holds one
-- md5: 0170-0174 and 0215 leave those bodies as they are on dc90a888.
--
-- Why: the owner, through the coordinator on 5 December 2026 (hid-system
-- #258, comment 7427961297; assignment 7427965685 and 7480712086): "make
-- everything work on QAs. accross all apps", with the Demo tenant kept
-- sealed. 0123 D9 ("a QA facility admin cannot invite a new login (the new
-- account is real, and G2q refuses it at a QA facility)") is lifted for
-- invitations at QA facilities only: the account an acceptance there creates
-- is added to identity.sealed_qa_members in the same transaction, before
-- anything refers to it, as 0123's G8q does for an outreach group. A real
-- facility's invitations, and G2q, are unchanged.
--
-- WHAT IT DOES (nothing else)
-- S1 Where the QA tenant is installed (QA Hospital, c0a00002-...0001, is a
--    QA facility of organisation c0a00001-...0001, 0151's test), one new
--    identity.organization_applications row per QA organisation, inserted in
--    its final state; nothing existing is updated:
--      c0a00007-...0011 QA Hospital, hospital, ehr, RC00000000000000123011;
--      c0a00007-...0012 QA Laboratory, laboratory, laboratory,
--        RC00000000000000123012;
--      c0a00007-...0013 QA Pharmacy, pharmacy, pharmacy,
--        RC00000000000000123013;
--    each approval_mode self_service, approved and verified, first
--    administrator and administrator email the QA Facility Admin (account
--    c0a00003-...0006), no platform reviewer (reviewed_by_account_id NULL, as
--    every activated self-service row), reviewed (self_service_reviewed_*:
--    the QA admin, method other, granted role none) and its probation ended
--    (self_service_probation_ended_*: the QA admin), all at one time. So
--    organization_self_service_state answers (reviewed, its type, its
--    product), self_service_on_probation is false (no first-30-days limits,
--    no "new on Health ID" flag), and the session's organisation type is the
--    real one (the ehr site stops showing QA Laboratory and QA Pharmacy as
--    hospitals). The CAC numbers are fictional (a real one has 6 or 7 digits)
--    and differ from the governed rows' RC...123002 and RC...123003, which
--    keep their products and order routes. No product, CAC binding, role,
--    membership, attestation or account is written. One audit row per
--    application, as the system actor at its facility:
--    identity.sealed-qa.self-service-add, resource organization-application,
--    correlation qa-self-service-organisations, source hid-sealed-qa,
--    provenance migration; details the application id, type, product, review
--    state, probation ended and the decision; no name or address.
--    Elsewhere (CI, acceptance, rehearsals, throwaway clusters) no row and no
--    audit row; a NOTICE says so.
-- S2 G10q, the invitation rule: trigger staff_invitations_sealed_qa on
--    identity.staff_invitations, BEFORE INSERT OR UPDATE OF invitee_email,
--    facility_id, FOR EACH ROW, function
--    identity.staff_invitations_sealed_qa(): at a QA facility
--    (identity.sealed_qa_facility) an address that is not the owner's
--    (identity.sealed_qa_recipient) is refused, 22023
--    STAFF_INVITATION_EMAIL_NOT_ALLOWED; nothing is written. A real
--    facility's invitation passes untouched. (0086's
--    staff_invitations_immutable already refuses changing either column; it
--    fires first, by name.)
-- S3 G10q, the acceptance seal: trigger staff_memberships_invited_sealed_qa on
--    identity.staff_facility_memberships, BEFORE INSERT, FOR EACH ROW,
--    function identity.staff_memberships_invited_sealed_qa(). It fires
--    before 0098's staff_memberships_sealed_demo and 0123's
--    staff_memberships_sealed_qa (G2q): PostgreSQL fires a table's triggers
--    of one event in name order. At a QA facility, for an account that is not
--    a QA account yet, it inserts ('account', the account) into
--    identity.sealed_qa_members (as the members table's owner, so its
--    owner-only policy admits it; its not-demo trigger still runs) only when
--    all of these hold: the account was made by a staff invitation's
--    acceptance (subject staff-invitation:<its id>) and is active; its staff
--    record is the new membership's, with the same email; a pending
--    invitation for that email and the membership's role, at this facility
--    and organisation, has an acceptance under way for a new account
--    (session_account_case new, a session that had not lapsed when the
--    statement began, no accepted account) and its address is the owner's;
--    and the account has no membership, patient record or role yet.
--    Memberships are never deleted and an acceptance writes the account and
--    its membership in one transaction, so this is the account that
--    acceptance has just created. G2q then sees a QA account at a QA
--    facility and passes. A dormant or existing account is never sealed
--    here: a real one is refused by G2q (42501 SEALED_QA_MEMBERSHIP_REFUSED),
--    a QA one (outreach@, ehr@) joins because it is already sealed. A QA login
--    accepting a real facility's invitation is refused by G2q as before.
--    Both functions are plpgsql, SECURITY DEFINER, search_path pg_catalog,
--    pg_temp (every name schema-qualified), owned by the members table's
--    owner, with EXECUTE revoked from PUBLIC and granted to no role (a
--    trigger calls its function whoever runs the statement).
-- S4 Support's self-service list, identity.admin_list_self_service_facilities
--    (0086's body): one clause after "and app.reviewed_by_account_id is null"
--    leaves out the sealed QA tenant's facilities in every state, in R8's
--    form (identity.sealed_qa_ids, read once per call). CREATE OR REPLACE
--    from its live definition, the anchor found exactly once, so owner, ACL,
--    SECURITY DEFINER, volatility and search_path stay as they are.
-- Every other queue and count already leaves QA out or never lists these
-- rows: support's open applications list pending and ready rows only; the
-- governed review queue lists ready rows only; the platform overview (R8) and
-- 0170's activity counts leave QA facilities, memberships and accounts out
-- (an invited account is sealed in its acceptance's transaction, so it never
-- counts). The governed applications list (a history, not a queue) lists the
-- new rows as it lists the two governed QA rows and the demo's; item 16 adds
-- its QA label.
--
-- Locks, taken first, NOWAIT, in one attempt made up to 50 times 100 ms apart
-- (about 5 seconds), so the file never waits for one of its locks while
-- holding the others; then 55P03 "0216: ... stayed busy for 5 seconds;
-- nothing applied; run the release again at a quieter time". When this
-- transaction already holds an earlier migration's locks that stop other
-- sessions (the runner's dry run applies every pending file in one
-- transaction), one attempt, no sleep ("... so it does not wait; nothing
-- applied; run the release again at a quieter time"). The same locks are
-- taken where the QA tenant is not installed. Measured with pg_locks before
-- commit (qa-self-service-organisations-migration.integration.sql compares
-- them):
--   SHARE ROW EXCLUSIVE: identity.staff_invitations,
--     identity.staff_facility_memberships (CREATE TRIGGER; every reader,
--     FOR SHARE and FOR UPDATE readers included, goes on; writers wait for
--     milliseconds);
--   ROW EXCLUSIVE: identity.organization_applications, audit.events (the new
--     rows);
--   ROW SHARE: identity.organizations, identity.facilities, auth.accounts,
--     identity.patients (the new rows' foreign key checks open every table
--     they reference);
--   ACCESS SHARE: identity.sealed_qa_members (its definition is printed),
--     auth.account_roles (the QA admin's role rows are read);
--   and 0123's install lock (the transaction advisory lock
--   hid-sealed-qa-install), tried, not waited for.
-- Besides tables it locks only indexes, audit.events' identity sequence and
-- the catalog rows of the functions and triggers it makes or replaces. Those
-- waits are not NOWAIT: the runner's lock_timeout (5 s) ends each (55P03 lock
-- timeout: not a busy refusal; nothing applied).
--
-- What waits: identity-api in the same pull request (words for
-- STAFF_INVITATION_EMAIL_NOT_ALLOWED and SEALED_QA_MEMBERSHIP_REFUSED); the
-- website's words for the two codes and QA Hospital's Staff page text
-- (Lekan); item 16's QA label in support's governed list; the platform
-- control staff_invitations_enabled must be on, as for any facility; the QA
-- admin's own password is set through Forgot password (0123), and an invited
-- QA login inherits 0171's refusal of its own password and name change
-- (Forgot password still works); the final number; the declaration.
--
-- Old services on this schema: an identity-api without the words answers a
-- refused address with 400 STAFF_INVITATION_INVALID ("The invitation is
-- invalid"), and SEALED_QA_MEMBERSHIP_REFUSED with 503
-- STAFF_INVITATION_UNAVAILABLE on the accountless accept and 403
-- PERMISSION_DENIED on the signed-in accept. Nothing else changes for it:
-- its fast check (requireSelfService) passes once the session carries the
-- reviewed state.
--
-- Residual: support's commands that take an application id (review, release,
-- administrator role, end probation) are not refused for QA. Review and
-- probation end answer "already done"; release would close a QA facility,
-- but only by a deliberate support action on an id the self-service list no
-- longer shows.
--
-- Undo (not in the ledger; by hand, only if the owner signs it): drop the two
-- triggers and their functions; put the list's body back from its definition
-- with the clause taken out (the post-check's reverse replacement gives
-- exactly the pinned before md5); revoke any pending invitation at a QA
-- facility; delete the three application rows (nothing references them: no
-- product, binding, attestation, challenge or invitation points at them).
-- The audit rows stay. Accounts sealed meanwhile stay QA members with their
-- QA memberships (membership is permanent).
--
-- The whole file is one statement (do $qaorgs$), so whatever raises in it,
-- however the file is run, applies nothing:
-- 0. The applier is the owner of identity.sealed_qa_members, or inherits it
--    and may SET ROLE to it (42501; the functions are made and the rows
--    written as that owner, under SET LOCAL ROLE, as 0151 writes); markers of
--    the files whose objects it uses (55000 "0216: 0001-0169 must be applied
--    first"): 0086, 0114, 0123 and 0126 (none of 0171, 0174 or 0215: the
--    two-md5 pins accept the bodies with or without them); one owner for the
--    members table, the list, identity.staff_invitations,
--    identity.staff_facility_memberships, identity.organization_applications
--    and audit.events (42501); then the locks (above). Nothing applied.
-- 1. Preconditions (55000; nothing applied):
--    a. not applied yet: "0216: already applied" when both functions (body,
--       owner, ACL, SECURITY DEFINER, volatility, settings, comment) and both
--       triggers are exactly this file's, the list is at its after-md5 with
--       its settings and, where the QA tenant is installed, the three rows and
--       three audit rows are exactly as written (elsewhere none); "0216: the
--       schema is not in the reviewed state" when any of these exists
--       otherwise, or a QA organisation already holds a self-service
--       application, or a QA facility has any staff invitation;
--    b. the list at its before-md5, its anchor once, with its settings and
--       grants; every other function this file calls, or whose behaviour it
--       relies on, at its pinned md5 (pins below: one md5, or for
--       open_staff_invitation, signed_in_staff_invitation and
--       attach_invited_member one of the two above); the membership and
--       invitation tables' triggers exactly 0086's, 0098's and 0123's,
--       enabled; the columns written, by name and type; the application
--       checks and the open CAC and product index it relies on;
--    c. identity.sealed_qa_members as 0123 made it: its columns, primary key
--       and kind check, row-level security enabled and not forced, its one
--       policy (the owner only, for every command), its three triggers
--       enabled, no privilege for any role but its owner;
--    d. where the QA tenant is installed, its shape (the three organisations
--       and facilities QA members, with their names; the QA Facility Admin a
--       QA account, not deleted, with its active org_admin membership and
--       role row at each facility): "0216: the QA tenant is not as 0123 made
--       it"; the three application ids free ("0216:
--       QA_SELF_SERVICE_ID_TAKEN"); the three CAC and product pairs free
--       among applications that are not rejected ("0216:
--       QA_SELF_SERVICE_KEY_TAKEN").
-- 2. S2, S3 and S4; then, where installed, S1. A NOTICE says which.
-- 3. Post-checks: each function and trigger exactly as written, owned by the
--    members table's owner, its ACL the owner's only, the new membership
--    trigger first of the table's triggers by name; the list exactly the old
--    body with the clause (forward and reversed, no number added), its owner,
--    ACL, SECURITY DEFINER, volatility, language and settings unchanged; the
--    members table and the pins unchanged; identity.staff_invitable_roles at
--    one of its two md5s (dc90a888's or 0174's), answering a role list for
--    each QA organisation's type; where installed, each row's state through
--    organization_self_service_state and facility_self_service_state
--    (reviewed, its type and product), not on probation, the rows and audit
--    rows exactly as written; elsewhere no row and no audit row.

do $qaorgs$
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
  -- The QA tenant (0123's fixed ids).
  qa_hospital_organization constant uuid := 'c0a00001-0000-4000-8000-000000000001';
  qa_hospital constant uuid := 'c0a00002-0000-4000-8000-000000000001';
  qa_admin constant uuid := 'c0a00003-0000-4000-8000-000000000006';
  qa_admin_email constant text := 'admin@healthidentitydirectory.com';
  -- One row per QA organisation: its facility, the QA admin's membership there (0123), and the application this
  -- file writes.
  organisations constant jsonb := '[
    {"organization": "c0a00001-0000-4000-8000-000000000001", "facility": "c0a00002-0000-4000-8000-000000000001",
     "membership": "c0a00005-0000-4000-8000-000000000061", "application": "c0a00007-0000-4000-8000-000000000011",
     "name": "QA Hospital", "type": "hospital", "product": "ehr", "cac": "RC00000000000000123011"},
    {"organization": "c0a00001-0000-4000-8000-000000000002", "facility": "c0a00002-0000-4000-8000-000000000002",
     "membership": "c0a00005-0000-4000-8000-000000000062", "application": "c0a00007-0000-4000-8000-000000000012",
     "name": "QA Laboratory", "type": "laboratory", "product": "laboratory", "cac": "RC00000000000000123012"},
    {"organization": "c0a00001-0000-4000-8000-000000000003", "facility": "c0a00002-0000-4000-8000-000000000003",
     "membership": "c0a00005-0000-4000-8000-000000000063", "application": "c0a00007-0000-4000-8000-000000000013",
     "name": "QA Pharmacy", "type": "pharmacy", "product": "pharmacy", "cac": "RC00000000000000123013"}]';
  correlation constant text := 'qa-self-service-organisations';
  decision constant text := 'QA item 5 (owner through the coordinator, 5 December 2026)';
  audit_reason constant text := 'QA item 5: the sealed QA tenant''s organisations are self-service facilities in the '
    || 'reviewed state, for the owner''s testing';
  review_reason constant text := 'Sealed QA tenant: a self-service facility for the owner''s testing';
  review_note constant text := 'Sealed QA tenant: reviewed at install by its own administrator; no platform review';
  probation_reason constant text := 'Sealed QA tenant: no probation for the owner''s test facility';
  -- S2 and S3: the two functions (name, md5 of the body, the body, the comment) and their triggers.
  invitation_function constant text := 'identity.staff_invitations_sealed_qa()';
  invitation_md5 constant text := 'ef2956ae80c3d54a530b20f01049c557';
  invitation_body constant text := $fn$
begin
  -- A QA facility invites only the owner's own addresses, so no invitation email leaves the owner's domain and
  -- no real person is ever invited to a QA facility. A real facility's invitation is read and left as it is.
  if identity.sealed_qa_facility(new.facility_id) and not identity.sealed_qa_recipient(new.invitee_email) then
    raise exception using errcode = '22023', message = 'STAFF_INVITATION_EMAIL_NOT_ALLOWED';
  end if;
  return new;
end
$fn$;
  invitation_comment constant text := 'G10q (QA item 5, 5 December 2026): a sealed QA facility invites only the '
    || 'owner''s addresses (identity.sealed_qa_recipient); any other address is refused, 22023 '
    || 'STAFF_INVITATION_EMAIL_NOT_ALLOWED, and nothing is written. A real facility''s invitation is not changed. '
    || 'Trigger staff_invitations_sealed_qa, before an insert or an update of invitee_email or facility_id.';
  invitation_trigger constant text := 'CREATE TRIGGER staff_invitations_sealed_qa BEFORE INSERT OR UPDATE OF '
    || 'invitee_email, facility_id ON identity.staff_invitations FOR EACH ROW EXECUTE FUNCTION '
    || 'identity.staff_invitations_sealed_qa()';
  membership_function constant text := 'identity.staff_memberships_invited_sealed_qa()';
  membership_md5 constant text := '7c964666ccb20e805fef860993fa93a3';
  membership_body constant text := $fn$
begin
  -- The account a QA facility's invitation acceptance has just created becomes a QA account before
  -- staff_memberships_sealed_qa reads it (this trigger fires first, by name). Only that account: made by an
  -- invitation's acceptance, active, its staff record this membership's with the same email, an acceptance for a
  -- new account under way on a pending invitation for that email and this role at this facility, the address the
  -- owner's, and no membership, patient record or role yet. Any other account, dormant or existing, is left to
  -- staff_memberships_sealed_qa, which refuses a real account at a QA facility.
  if identity.sealed_qa_facility(new.facility_id)
     and not identity.sealed_qa_account(new.account_id)
     and exists (select 1
                   from auth.accounts account
                   join identity.staff staff_row
                     on staff_row.id = new.staff_id and staff_row.account_id = account.id
                    and staff_row.email = account.email
                   join identity.staff_invitations invitation
                     on invitation.facility_id = new.facility_id and invitation.organization_id = new.organization_id
                    and invitation.invitee_email = account.email and invitation.role_code = new.membership_role
                  where account.id = new.account_id
                    and account.subject = 'staff-invitation:' || account.id::text
                    and account.status = 'active'
                    and invitation.status = 'pending'
                    and invitation.session_account_case = 'new'
                    and invitation.session_hmac is not null
                    and invitation.session_expires_at > pg_catalog.statement_timestamp()
                    and invitation.accepted_account_id is null
                    and identity.sealed_qa_recipient(invitation.invitee_email))
     and not exists (select 1 from identity.staff_facility_memberships membership
                      where membership.account_id = new.account_id)
     and not exists (select 1 from identity.patients patient where patient.account_id = new.account_id)
     and not exists (select 1 from auth.account_roles assignment where assignment.account_id = new.account_id) then
    insert into identity.sealed_qa_members (member_kind, member_id) values ('account', new.account_id);
  end if;
  return new;
end
$fn$;
  membership_comment constant text := 'G10q (QA item 5, 5 December 2026): the account a sealed QA facility''s '
    || 'staff invitation acceptance has just created is added to identity.sealed_qa_members before its first '
    || 'membership is written, so staff_memberships_sealed_qa (G2q), which fires after this trigger by name, admits '
    || 'it. A dormant or existing account is never sealed here: G2q still refuses a real login at a QA facility and '
    || 'a QA login at a real one. Trigger staff_memberships_invited_sealed_qa, before an insert.';
  membership_trigger constant text := 'CREATE TRIGGER staff_memberships_invited_sealed_qa BEFORE INSERT ON '
    || 'identity.staff_facility_memberships FOR EACH ROW EXECUTE FUNCTION '
    || 'identity.staff_memberships_invited_sealed_qa()';
  new_settings constant text := 'plpgsql|v|true|search_path=pg_catalog, pg_temp|';
  -- S4: support's self-service list, md5 of pg_proc.prosrc before and after, its settings and grants
  -- ("language|volatility|definer|settings|grantee:privilege[*]/grantor", * marking WITH GRANT OPTION, the grantor
  -- written 'owner' when it is the function's owner; no grant where hid_identity_runtime does not exist yet, as in
  -- a fresh build), the anchor and the clause.
  list_function constant text := 'identity.admin_list_self_service_facilities(text)';
  list_before_md5 constant text := '27073246bcd377acf82c19174b0ae761';
  list_after_md5 constant text := 'cbc08a994bfce51b278732160b38b22a';
  list_settings constant text :=
    'plpgsql|s|true|search_path=pg_catalog, identity, auth, platform, pg_temp|hid_identity_runtime:EXECUTE/owner';
  list_anchor constant text := E'        and app.reviewed_by_account_id is null\n';
  list_clause constant text :=
    E'        -- Never a facility of the sealed QA tenant: the owner''s test facilities are not support''s to\n'
    || E'        -- review or watch on probation (read once per call, as the platform overview leaves QA out).\n'
    || E'        and (app.facility_id = any ((select identity.sealed_qa_ids(''facility''))::uuid[])) is not true\n';
  -- The functions this file calls, or whose behaviour it relies on: md5 of pg_proc.prosrc, the same on dc90a888
  -- (0001-0169) and after 0215. The three that 0171 and 0174 replace accept two md5s, separated by a blank: the
  -- body after 0174 and 0215, then the body on dc90a888. This file does not rely on the lines that differ.
  pins constant text[][] := array[
    -- Called by the new code and the list.
    ['identity.sealed_qa_facility(uuid)', 'fe9846d94cd744bf37c3f72053d9931f'],
    ['identity.sealed_qa_account(uuid)', '2c19c76bff02b394097724f99e09fc9d'],
    ['identity.sealed_qa_recipient(text)', '7bb9434e607271d72c1e02f0961bce13'],
    ['identity.sealed_qa_ids(text)', '9c981f879f71bd5c21768a49d5eeb8c0'],
    ['identity.sealed_qa_members_not_demo()', 'b306df4f70f9d207467cedbf75a5c7aa'],
    -- The seal's order: G2q, the demo's rule beside it, and the acceptance that writes the account and membership.
    ['identity.staff_memberships_sealed_qa()', '4c00d810e3be5d047b55c6d90573527f'],
    ['identity.staff_memberships_sealed_demo()', 'cf5745fe353d90ce79b095983085266c'],
    ['identity.accept_staff_invitation_with_password(character,text)', 'de8e3593dc895d0ae3d726d38ce373ca'],
    ['identity.prepare_staff_invitation_acceptance(character)', '4463df586bac35c27601d2f49556895a'],
    ['identity.staff_invitation_account_case(text,uuid)', '6d91afe6c838fad6c656637808e90ed7'],
    ['identity.create_staff_invitation(uuid,uuid,text,text,text,text,text,text,text,character,character,character,text)',
     'e0e321784f8c23a850055928e2332eec'],
    ['identity.guard_staff_invitation_mutation()', 'a7d6196c8175a941c7ede8b02ed5b102'],
    ['identity.open_staff_invitation(uuid,character,text,character,character)',
     '9f6dbc514110914a7366d3f5310e7da8 8a39a4a40ad3bd81a5a4b74c348df04f'],
    ['identity.signed_in_staff_invitation(uuid,text,uuid,character,character,boolean)',
     'ff158664d28d58bd8fdef520e713b54d 39df85ee6659f2bc08cf5733ff060fa2'],
    ['identity.attach_invited_member(identity.staff_invitations,uuid,uuid,boolean)',
     'd292f4069703a4ebfab5d1df1bdf6caf 692051178a30671c722b4cc7e99de451'],
    -- The reviewed state the new rows give, and who reads it.
    ['identity.organization_self_service_state(uuid)', 'c67aa5224b2aa3d95e4415e26787d470'],
    ['identity.facility_self_service_state(uuid)', '3cfd1518c546c621c64589da4b3bd3a9'],
    ['identity.lock_self_service_application(uuid)', '4eeb309085494a7652c19e7d6365e131'],
    ['identity.self_service_review_state(identity.organization_applications)', '6b5c377a874cad6d9b5700cac024b194'],
    ['identity.self_service_on_probation(uuid)', 'aadd6c3062207fbceb0667401bde8b89'],
    ['identity.staff_management_actor(boolean)', '677d7d0d0d5e5ebaef13940b1d1ce395'],
    ['identity.staff_invitation_still_valid(identity.staff_invitations)', '2a91d316ce51fb39db03e890dfadacde'],
    ['identity.enforce_review_before_facility_role()', '990d708e6655adaa0d5dca16be7054bb'],
    ['identity.organization_staff_kinds(uuid)', '2efbf3a5beb8577a60987c378d98f691'],
    ['identity.order_route_destination_eligible(uuid,text)', '6b274d9be9056cefc831a9fd92040bc6'],
    -- R8 leaves QA out of the platform counts; 0123's install holds the tenant's ids.
    ['identity.admin_platform_overview()', 'c38a354bb38bd4e60f293dd69165506c'],
    ['identity.sealed_qa_install()', 'd449f784707328d9faa3608f3642a0c8']];
  -- Post-check only: the roles the QA admin may invite. Two md5s, as above: 0174's body, then dc90a888's (0157's).
  invitable_function constant text := 'identity.staff_invitable_roles(text,text)';
  invitable_md5 constant text := '8595866fb40b2538aab0864e64104593 d43c8b94981d500263462d0ae2664b8a';
  -- The tables' triggers before and after this file, by name in firing order, each "enabled definition".
  membership_triggers_before constant text :=
    'O CREATE TRIGGER staff_memberships_sealed_demo BEFORE INSERT OR UPDATE OF account_id, facility_id ON '
    || 'identity.staff_facility_memberships FOR EACH ROW EXECUTE FUNCTION identity.staff_memberships_sealed_demo(); '
    || 'O CREATE TRIGGER staff_memberships_sealed_qa BEFORE INSERT OR UPDATE OF account_id, facility_id ON '
    || 'identity.staff_facility_memberships FOR EACH ROW EXECUTE FUNCTION identity.staff_memberships_sealed_qa()';
  invitation_triggers_before constant text :=
    'O CREATE TRIGGER staff_invitations_immutable BEFORE DELETE OR UPDATE ON identity.staff_invitations FOR EACH ROW '
    || 'EXECUTE FUNCTION identity.guard_staff_invitation_mutation()';
  -- The application checks the new rows rely on, and the open CAC and product index: md5 of their definitions.
  application_checks constant text[] := array['organization_applications_approval_mode_check',
    'organization_applications_check', 'organization_applications_check1',
    'organization_applications_profile_provenance_ck', 'organization_applications_review_check_self_service',
    'organization_applications_self_service_probation_ck', 'organization_applications_self_service_release_ck',
    'organization_applications_self_service_review_ck', 'organization_applications_verified_legal_name_ck'];
  application_checks_md5 constant text := 'c649cc68a994d3e744c897b208770654';
  installed boolean;
  touched boolean;
  exact boolean;
  found_absent boolean;
  missing text;
  members_before text;
  list_state jsonb;
  source text;
  reversed text;
  observed timestamptz;
  step bigint;
  written integer := 0;
  -- The three rows and their audit rows as this file writes them, read the same way before and after.
  rows_sql constant text := $q$
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', app.id, 'product_code', app.product_code, 'organization_name', app.organization_name,
             'organization_type', app.organization_type, 'cac_registration_number', app.cac_registration_number,
             'administrator_name', app.administrator_name, 'administrator_email', app.administrator_email,
             'status', app.status, 'verification_result', app.verification_result,
             'organization_id', app.organization_id, 'facility_id', app.facility_id,
             'first_admin_account_id', app.first_admin_account_id, 'reviewed_by_account_id', app.reviewed_by_account_id,
             'review_reason', app.review_reason, 'verified_organization_name', app.verified_organization_name,
             'approval_mode', app.approval_mode,
             'self_service_reviewed_by_account_id', app.self_service_reviewed_by_account_id,
             'self_service_review_note', app.self_service_review_note,
             'self_service_granted_role', app.self_service_granted_role,
             'self_service_verification_method', app.self_service_verification_method,
             'self_service_probation_ended_by_account_id', app.self_service_probation_ended_by_account_id,
             'self_service_probation_end_reason', app.self_service_probation_end_reason,
             'row_version', app.row_version, 'self_service_without_hold', app.self_service_without_hold,
             -- Every other column empty, and the six times one time.
             'empty', num_nulls(app.verification_failure_category, app.provider_reference, app.verified_entity_type,
               app.verified_registration_date, app.verified_address, app.verified_registry_status, app.profile_state,
               app.provider_verified_registration_number, app.qoreid_organization_name, app.qoreid_entity_type,
               app.qoreid_registration_date, app.qoreid_address, app.qoreid_registry_status,
               app.organization_name_source, app.entity_type_source, app.registration_date_source, app.address_source,
               app.registry_status_source, app.self_service_released_at, app.self_service_released_by_account_id,
               app.self_service_release_reason, app.submitter_network_digest, app.self_service_refusal_ends_at,
               app.self_service_admin_licence_body, app.self_service_admin_licence_number,
               app.self_service_admin_licence_recorded_at) = 26,
             'one_time', app.verified_at is not null and app.verified_at = app.reviewed_at
               and app.verified_at = app.self_service_reviewed_at and app.verified_at = app.self_service_probation_ended_at
               and app.verified_at = app.created_at and app.verified_at = app.updated_at)
           order by app.id), '[]'::jsonb)
      from identity.organization_applications app
     where app.id = any ($1) $q$;
  audit_sql constant text := $q$
    select coalesce(jsonb_agg(jsonb_build_object(
             'actor_type', event_row.actor_type, 'actor_subject', event_row.actor_subject,
             'actor_account_id', event_row.actor_account_id, 'actor_membership_id', event_row.actor_membership_id,
             'organization_id', event_row.organization_id, 'facility_id', event_row.facility_id,
             'patient_id', event_row.patient_id, 'action', event_row.action, 'outcome', event_row.outcome,
             'resource_type', event_row.resource_type, 'resource_id', event_row.resource_id,
             'purpose_of_use', event_row.purpose_of_use, 'reason', event_row.reason,
             'provenance', event_row.provenance, 'source_system', event_row.source_system,
             'details', event_row.details) order by event_row.resource_id), '[]'::jsonb)
      from audit.events event_row
     where event_row.correlation_id = $1 $q$;
  application_ids uuid[];
  expected_rows jsonb;
  expected_audit jsonb;
  rows_now jsonb;
  audit_now jsonb;
begin
  application_ids := array(select (item->>'application')::uuid from jsonb_array_elements(organisations) item
                            order by item->>'application');
  select jsonb_agg(jsonb_build_object(
           'id', item->>'application', 'product_code', item->>'product', 'organization_name', item->>'name',
           'organization_type', item->>'type', 'cac_registration_number', item->>'cac',
           'administrator_name', 'QA Facility Admin', 'administrator_email', qa_admin_email,
           'status', 'approved', 'verification_result', 'verified',
           'organization_id', item->>'organization', 'facility_id', item->>'facility',
           'first_admin_account_id', qa_admin, 'reviewed_by_account_id', null,
           'review_reason', review_reason, 'verified_organization_name', item->>'name',
           'approval_mode', 'self_service',
           'self_service_reviewed_by_account_id', qa_admin, 'self_service_review_note', review_note,
           'self_service_granted_role', 'none', 'self_service_verification_method', 'other',
           'self_service_probation_ended_by_account_id', qa_admin,
           'self_service_probation_end_reason', probation_reason,
           'row_version', 1, 'self_service_without_hold', false, 'empty', true, 'one_time', true)
           order by item->>'application'),
         jsonb_agg(jsonb_build_object(
           'actor_type', 'system', 'actor_subject', null, 'actor_account_id', null, 'actor_membership_id', null,
           'organization_id', null, 'facility_id', item->>'facility', 'patient_id', null,
           'action', 'identity.sealed-qa.self-service-add', 'outcome', 'success',
           'resource_type', 'organization-application', 'resource_id', item->>'application',
           'purpose_of_use', 'healthcare-operations', 'reason', audit_reason,
           'provenance', 'migration', 'source_system', 'hid-sealed-qa',
           'details', jsonb_build_object('applicationId', item->>'application', 'organizationType', item->>'type',
             'productCode', item->>'product', 'reviewState', 'reviewed', 'probationEnded', true,
             'decision', decision))
           order by item->>'application')
    into expected_rows, expected_audit
    from jsonb_array_elements(organisations) item;

  -- 0. The applier: the owner of identity.sealed_qa_members (read from the catalogs by name), or a role that
  -- inherits it and may SET ROLE to it. Then the markers of the files whose objects this file uses (1b pins every
  -- body it reads or replaces), one owner, and the locks.
  owner_oid := (select relation.relowner from pg_class relation
                 where relation.oid = to_regclass('identity.sealed_qa_members'));
  if owner_oid is not null
     and not (applier = owner_oid
              or (pg_has_role(applier, owner_oid, 'USAGE') and pg_has_role(applier, owner_oid, 'SET'))) then
    raise exception using errcode = '42501',
      message = format('0216: %s must own, or inherit from and be able to SET ROLE to, %s, the owner of '
        || 'identity.sealed_qa_members', current_user, pg_get_userbyid(owner_oid));
  end if;
  if to_regclass('identity.staff_invitations') is null or to_regprocedure(list_function) is null
     or to_regprocedure('identity.staff_management_actor(boolean)') is null
     or to_regprocedure('identity.read_facility_profile()') is null
     or owner_oid is null or to_regprocedure('identity.sealed_qa_install()') is null
     or to_regprocedure('identity.organization_staff_kinds(uuid)') is null then
    raise exception using errcode = '55000', message = '0216: 0001-0169 must be applied first';
  end if;
  with foreign_owned as (
         select expected.table_name as what
           from (values ('identity.staff_invitations'), ('identity.staff_facility_memberships'),
                        ('identity.organization_applications'), ('audit.events')) expected(table_name)
          where not exists (select 1 from pg_class relation
                             where relation.oid = to_regclass(expected.table_name) and relation.relowner = owner_oid)
         union all
         select list_function
          where (select proc.proowner from pg_proc proc where proc.oid = to_regprocedure(list_function)) <> owner_oid)
  select exists (select 1 from foreign_owned), (select string_agg(foreign_owned.what, ', ') from foreign_owned)
    into found_absent, missing;
  if found_absent then
    raise exception using errcode = '42501',
      message = format('0216: these are not owned by %s, the owner of identity.sealed_qa_members: %s',
        pg_get_userbyid(owner_oid), missing);
  end if;

  loop
  attempt := attempt + 1;
  begin
  lock table identity.staff_invitations, identity.staff_facility_memberships
    in share row exclusive mode nowait;
  lock table identity.organization_applications, audit.events
    in row exclusive mode nowait;
  lock table identity.organizations, identity.facilities, auth.accounts, identity.patients
    in row share mode nowait;
  lock table identity.sealed_qa_members, auth.account_roles
    in access share mode nowait;
  if not pg_try_advisory_xact_lock(hashtextextended('hid-sealed-qa-install', 0)) then
    raise exception using errcode = '55P03', message = '0216: the sealed QA install lock is held';
  end if;
  exit;

  exception when lock_not_available then
    if holding then
      raise exception using errcode = '55P03',
        message = '0216: a table 0216 writes or checks (staff invitations, staff memberships, organisation '
          || 'applications, audit events, the sealed QA members, account roles and the tables their keys reference) '
          || 'or the sealed QA install lock is busy, and this transaction already holds an earlier migration''s '
          || 'locks, so it does not wait; nothing applied; run the release again at a quieter time';
    end if;
    if attempt >= 50 then
      raise exception using errcode = '55P03',
        message = '0216: a table 0216 writes or checks (staff invitations, staff memberships, organisation '
          || 'applications, audit events, the sealed QA members, account roles and the tables their keys reference) '
          || 'or the sealed QA install lock stayed busy for 5 seconds; nothing applied; run the release again at a '
          || 'quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  installed := exists (select 1 from identity.facilities facility
                        where facility.id = qa_hospital and facility.organization_id = qa_hospital_organization)
               and identity.sealed_qa_facility(qa_hospital);

  -- The list's language, volatility, SECURITY DEFINER, settings and grants, in the form above.
  select jsonb_build_object('md5', md5(proc.prosrc), 'src', proc.prosrc, 'owner', proc.proowner::text,
           'acl', coalesce(proc.proacl::text, ''), 'definer', proc.prosecdef, 'volatile', proc.provolatile,
           'language', proc.prolang::text, 'config', coalesce(proc.proconfig::text, ''),
           'anchors', (length(proc.prosrc) - length(replace(proc.prosrc, list_anchor, ''))) / length(list_anchor),
           'settings', language_row.lanname || '|' || proc.provolatile::text || '|' || proc.prosecdef::text || '|'
             || coalesce(array_to_string(proc.proconfig, ';'), '') || '|'
             || coalesce((select string_agg(granted.entry, ',' order by granted.entry collate "C")
                            from (select case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                                           || ':' || acl.privilege_type
                                           || case when acl.is_grantable then '*' else '' end || '/'
                                           || case when acl.grantor = proc.proowner then 'owner'
                                                   else pg_get_userbyid(acl.grantor) end as entry
                                    from aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                                   where acl.grantee <> proc.proowner) granted), ''))
    into list_state
    from pg_proc proc
    join pg_language language_row on language_row.oid = proc.prolang
   where proc.oid = to_regprocedure(list_function);

  -- 1. Preconditions.
  -- a. Not applied yet. Anything of this file's present, or a QA organisation already self-service, or an
  -- invitation at a QA facility: "already applied" when everything is exactly as this file leaves it, else not in
  -- the reviewed state.
  touched := to_regprocedure(invitation_function) is not null
    or to_regprocedure(membership_function) is not null
    or exists (select 1 from pg_trigger trigger_row
                where trigger_row.tgname in ('staff_invitations_sealed_qa', 'staff_memberships_invited_sealed_qa'))
    or list_state->>'md5' = list_after_md5
    or strpos(list_state->>'src', 'sealed_qa_ids') > 0
    or exists (select 1 from audit.events event_row where event_row.correlation_id = correlation)
    or exists (select 1 from identity.organization_applications app
                where app.approval_mode = 'self_service'
                  and (app.organization_id in (select (item->>'organization')::uuid
                                                 from jsonb_array_elements(organisations) item)
                    or app.organization_id = any (identity.sealed_qa_ids('organization'))
                    or app.facility_id = any (identity.sealed_qa_ids('facility'))))
    or exists (select 1 from identity.staff_invitations invitation
                where invitation.facility_id in (select (item->>'facility')::uuid
                                                   from jsonb_array_elements(organisations) item)
                   or invitation.facility_id = any (identity.sealed_qa_ids('facility')));
  if touched then
    execute rows_sql into rows_now using application_ids;
    execute audit_sql into audit_now using correlation;
    exact := (select count(*) from pg_proc proc
                join pg_language language_row on language_row.oid = proc.prolang
               where proc.oid in (to_regprocedure(invitation_function), to_regprocedure(membership_function))
                 and proc.proowner = owner_oid and proc.proacl::text = format('{%s=X/%1$s}', pg_get_userbyid(owner_oid))
                 and language_row.lanname || '|' || proc.provolatile::text || '|' || proc.prosecdef::text || '|'
                     || coalesce(array_to_string(proc.proconfig, ';'), '') || '|' = new_settings
                 and ((proc.oid = to_regprocedure(invitation_function) and md5(proc.prosrc) = invitation_md5
                       and obj_description(proc.oid, 'pg_proc') = invitation_comment)
                   or (proc.oid = to_regprocedure(membership_function) and md5(proc.prosrc) = membership_md5
                       and obj_description(proc.oid, 'pg_proc') = membership_comment))) = 2
      and (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                             order by trigger_row.tgname collate "C")
             from pg_trigger trigger_row
            where trigger_row.tgrelid = 'identity.staff_invitations'::regclass and not trigger_row.tgisinternal)
          = invitation_triggers_before || '; O ' || invitation_trigger
      and (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                             order by trigger_row.tgname collate "C")
             from pg_trigger trigger_row
            where trigger_row.tgrelid = 'identity.staff_facility_memberships'::regclass and not trigger_row.tgisinternal)
          = 'O ' || membership_trigger || '; ' || membership_triggers_before
      and list_state->>'md5' = list_after_md5
      and list_state->>'settings' = case when exists (select 1 from pg_roles where rolname = 'hid_identity_runtime')
                                          then list_settings
                                          else regexp_replace(list_settings, 'hid_identity_runtime:EXECUTE/owner$', '')
                                     end
      and case when installed
               then rows_now = expected_rows and audit_now = expected_audit
                    and (select count(*) from identity.organization_applications app
                          where app.approval_mode = 'self_service'
                            and (app.organization_id in (select (item->>'organization')::uuid
                                                           from jsonb_array_elements(organisations) item)
                              or app.organization_id = any (identity.sealed_qa_ids('organization'))
                              or app.facility_id = any (identity.sealed_qa_ids('facility')))) = 3
               else audit_now = '[]'::jsonb
                    and not exists (select 1 from identity.organization_applications app
                                     where app.approval_mode = 'self_service'
                                       and (app.organization_id in (select (item->>'organization')::uuid
                                                                      from jsonb_array_elements(organisations) item)
                                         or app.organization_id = any (identity.sealed_qa_ids('organization'))
                                         or app.facility_id = any (identity.sealed_qa_ids('facility'))))
          end;
    if exact then
      raise exception using errcode = '55000', message = '0216: already applied';
    end if;
    raise exception using errcode = '55000',
      message = '0216: the schema is not in the reviewed state (a function, trigger, list clause, application or '
        || 'audit row of this file, a self-service application of a QA organisation or an invitation at a QA '
        || 'facility exists, with other content than this file leaves); nothing applied';
  end if;

  -- b. The list as 0086 made it, its anchor once, with its settings and grants; the pinned functions; the two
  -- tables' triggers; the columns written; the application checks.
  select string_agg(listed.signature, ', ' order by listed.n) into missing
    from (select 0 as n, list_function as signature
           where list_state is null
              or list_state->>'md5' is distinct from list_before_md5
              or (list_state->>'anchors')::integer is distinct from 1
              or list_state->>'settings' is distinct from
                 case when exists (select 1 from pg_roles where rolname = 'hid_identity_runtime')
                      then list_settings
                      else regexp_replace(list_settings, 'hid_identity_runtime:EXECUTE/owner$', '') end
          union all
          select n, pins[n][1]
            from generate_series(1, array_length(pins, 1)) n
            left join pg_proc proc on proc.oid = to_regprocedure(pins[n][1])
           where not coalesce(md5(proc.prosrc) = any (string_to_array(pins[n][2], ' ')), false)) listed;
  if missing is not null then
    raise exception using errcode = '55000',
      message = '0216: these functions are not as this file reads or replaces them: ' || missing || '; nothing applied';
  end if;
  if (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                        order by trigger_row.tgname collate "C")
        from pg_trigger trigger_row
       where trigger_row.tgrelid = 'identity.staff_facility_memberships'::regclass and not trigger_row.tgisinternal)
     is distinct from membership_triggers_before
     or (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                           order by trigger_row.tgname collate "C")
           from pg_trigger trigger_row
          where trigger_row.tgrelid = 'identity.staff_invitations'::regclass and not trigger_row.tgisinternal)
        is distinct from invitation_triggers_before then
    raise exception using errcode = '55000',
      message = '0216: the triggers of identity.staff_facility_memberships or identity.staff_invitations are not '
        || '0086''s, 0098''s and 0123''s, enabled; nothing applied';
  end if;
  with expected(schema_name, relation_name, column_names) as (values
         ('identity', 'organization_applications', array['id uuid', 'product_code text', 'organization_name text',
           'organization_type text', 'cac_registration_number text', 'administrator_name text',
           'administrator_email text', 'status text', 'verification_result text',
           'verified_at timestamp with time zone', 'organization_id uuid', 'facility_id uuid',
           'first_admin_account_id uuid', 'reviewed_by_account_id uuid', 'review_reason text',
           'reviewed_at timestamp with time zone', 'verified_organization_name text', 'approval_mode text',
           'self_service_reviewed_at timestamp with time zone', 'self_service_reviewed_by_account_id uuid',
           'self_service_review_note text', 'self_service_granted_role text',
           'self_service_verification_method text', 'self_service_probation_ended_at timestamp with time zone',
           'self_service_probation_ended_by_account_id uuid', 'self_service_probation_end_reason text',
           'created_at timestamp with time zone', 'updated_at timestamp with time zone']),
         ('audit', 'events', array['correlation_id text', 'actor_type text', 'facility_id uuid', 'action text',
           'outcome text', 'resource_type text', 'resource_id text', 'purpose_of_use text', 'reason text',
           'provenance text', 'source_system text', 'details jsonb']),
         ('identity', 'staff_invitations', array['facility_id uuid', 'organization_id uuid', 'invitee_email text',
           'role_code text', 'status text', 'session_account_case text', 'session_hmac character(64)',
           'session_expires_at timestamp with time zone', 'accepted_account_id uuid']),
         ('identity', 'staff_facility_memberships', array['account_id uuid', 'staff_id uuid', 'facility_id uuid',
           'organization_id uuid', 'membership_role text']),
         ('auth', 'accounts', array['id uuid', 'subject text', 'email text', 'status text']),
         ('identity', 'staff', array['id uuid', 'account_id uuid', 'email text']),
         ('identity', 'patients', array['account_id uuid']),
         ('auth', 'account_roles', array['account_id uuid'])),
       absent as (
         select expected.schema_name, expected.relation_name, wanted.column_name
           from expected cross join unnest(expected.column_names) wanted(column_name)
          where not exists (
            select 1 from pg_attribute attribute_row
              join pg_class relation on relation.oid = attribute_row.attrelid
              join pg_namespace namespace on namespace.oid = relation.relnamespace
             where namespace.nspname = expected.schema_name and relation.relname = expected.relation_name
               and relation.relkind in ('r', 'p') and attribute_row.attnum > 0 and not attribute_row.attisdropped
               and attribute_row.attname || ' ' || format_type(attribute_row.atttypid, attribute_row.atttypmod)
                   = wanted.column_name))
  select exists (select 1 from absent),
         (select string_agg(format('%s.%s.%s', absent.schema_name, absent.relation_name, absent.column_name), '; ')
            from absent)
    into found_absent, missing;
  if found_absent then
    raise exception using errcode = '55000',
      message = format('0216: a column this file writes or reads is missing or of another type: %s; nothing applied',
        missing);
  end if;
  if (select md5(string_agg(constraint_row.conname || ' ' || pg_get_constraintdef(constraint_row.oid), '; '
                            order by constraint_row.conname collate "C"))
        from pg_constraint constraint_row
       where constraint_row.conrelid = 'identity.organization_applications'::regclass
         and constraint_row.conname = any (application_checks))
     || ' ' || (select count(*) from pg_constraint constraint_row
                 where constraint_row.conrelid = 'identity.organization_applications'::regclass
                   and constraint_row.conname = any (application_checks) and constraint_row.convalidated)
     is distinct from application_checks_md5 || ' ' || array_length(application_checks, 1)
     or (select pg_get_indexdef(index_row.indexrelid) from pg_index index_row
          where index_row.indexrelid = to_regclass('identity.organization_applications_open_cac_product_uq'))
        is distinct from 'CREATE UNIQUE INDEX organization_applications_open_cac_product_uq ON '
          || 'identity.organization_applications USING btree (cac_registration_number, product_code) WHERE '
          || '(status <> ''rejected''::text)' then
    raise exception using errcode = '55000',
      message = '0216: the checks of identity.organization_applications the new rows rely on are not as this file '
        || 'reads them; nothing applied';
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
      message = '0216: identity.sealed_qa_members is not as 0123 made it (its columns, keys, row-level security, '
        || 'owner-only policy, triggers or privileges); nothing applied';
  end if;

  -- d. Where the QA tenant is installed: its shape, then the three ids and the three CAC and product pairs free.
  if installed then
    if (select count(*) from jsonb_array_elements(organisations) item
          join identity.organizations organization on organization.id = (item->>'organization')::uuid
           and organization.name = item->>'name'
          join identity.facilities facility on facility.id = (item->>'facility')::uuid
           and facility.organization_id = organization.id
          join identity.staff_facility_memberships membership on membership.id = (item->>'membership')::uuid
           and membership.account_id = qa_admin and membership.organization_id = organization.id
           and membership.facility_id = facility.id and membership.membership_role = 'org_admin' and membership.active
           and membership.migration_hold_reason is null
          join auth.account_roles assignment on assignment.id = membership.id and assignment.account_id = qa_admin
           and assignment.membership_id = membership.id and assignment.facility_id = facility.id
           and assignment.scope_type = 'facility' and assignment.role_code = 'org_admin'
           and assignment.revoked_at is null
         where (organization.id = any (identity.sealed_qa_ids('organization')))
           and identity.sealed_qa_facility(facility.id)) <> 3
       or not exists (select 1 from auth.accounts account
                       where account.id = qa_admin and account.status <> 'deleted'
                         and lower(account.email) = qa_admin_email and identity.sealed_qa_account(account.id)) then
      raise exception using errcode = '55000', message = '0216: the QA tenant is not as 0123 made it; nothing applied';
    end if;
    if exists (select 1 from identity.organization_applications app where app.id = any (application_ids)) then
      raise exception using errcode = '55000', message = '0216: QA_SELF_SERVICE_ID_TAKEN';
    end if;
    if exists (select 1 from identity.organization_applications app
                 join jsonb_array_elements(organisations) item
                   on app.cac_registration_number = item->>'cac' and app.product_code = item->>'product'
                where app.status <> 'rejected') then
      raise exception using errcode = '55000', message = '0216: QA_SELF_SERVICE_KEY_TAKEN';
    end if;
  end if;

  -- 2. As the owner of identity.sealed_qa_members (the functions are its, and the membership trigger writes to
  -- it under its owner-only policy); the applier's role is set back below.
  saved_role := current_setting('role');
  if applier <> owner_oid then
    execute format('set local role %I', pg_get_userbyid(owner_oid));
  end if;

  -- S2 and S3: the two functions, EXECUTE for their owner only, and their triggers.
  execute format('create function identity.staff_invitations_sealed_qa() returns trigger language plpgsql '
    || 'security definer set search_path = pg_catalog, pg_temp as %L', invitation_body);
  execute format('create function identity.staff_memberships_invited_sealed_qa() returns trigger language plpgsql '
    || 'security definer set search_path = pg_catalog, pg_temp as %L', membership_body);
  revoke all on function identity.staff_invitations_sealed_qa() from public;
  revoke all on function identity.staff_memberships_invited_sealed_qa() from public;
  execute format('comment on function %s is %L', invitation_function, invitation_comment);
  execute format('comment on function %s is %L', membership_function, membership_comment);
  execute invitation_trigger;
  execute membership_trigger;

  -- S4: the list from its live definition with the clause after its anchor.
  source := pg_get_functiondef(to_regprocedure(list_function));
  if (length(source) - length(replace(source, list_anchor, ''))) / length(list_anchor) <> 1 then
    raise exception using errcode = '55000',
      message = '0216: ' || list_function || ' does not read as this file replaces it; nothing applied';
  end if;
  execute replace(source, list_anchor, list_anchor || list_clause);

  -- S1: the three applications and their audit rows, where the QA tenant is installed.
  if installed then
    observed := clock_timestamp();
    insert into identity.organization_applications (id, product_code, organization_name, organization_type,
      cac_registration_number, administrator_name, administrator_email, status, verification_result, verified_at,
      organization_id, facility_id, first_admin_account_id, reviewed_by_account_id, review_reason, reviewed_at,
      verified_organization_name, approval_mode, self_service_reviewed_at, self_service_reviewed_by_account_id,
      self_service_review_note, self_service_granted_role, self_service_verification_method,
      self_service_probation_ended_at, self_service_probation_ended_by_account_id, self_service_probation_end_reason,
      created_at, updated_at)
    select (item->>'application')::uuid, item->>'product', item->>'name', item->>'type', item->>'cac',
           'QA Facility Admin', qa_admin_email, 'approved', 'verified', observed,
           (item->>'organization')::uuid, (item->>'facility')::uuid, qa_admin, null, review_reason, observed,
           item->>'name', 'self_service', observed, qa_admin,
           review_note, 'none', 'other',
           observed, qa_admin, probation_reason,
           observed, observed
      from jsonb_array_elements(organisations) item
     order by item->>'application';
    get diagnostics step = row_count; written := written + step;
    insert into audit.events (correlation_id, actor_type, facility_id, action, outcome, resource_type, resource_id,
      purpose_of_use, reason, provenance, source_system, details)
    select correlation, 'system', (item->>'facility')::uuid, 'identity.sealed-qa.self-service-add', 'success',
           'organization-application', item->>'application', 'healthcare-operations', audit_reason, 'migration',
           'hid-sealed-qa', jsonb_build_object('applicationId', item->>'application', 'organizationType', item->>'type',
             'productCode', item->>'product', 'reviewState', 'reviewed', 'probationEnded', true, 'decision', decision)
      from jsonb_array_elements(organisations) item
     order by item->>'application';
    get diagnostics step = row_count; written := written + step;
  end if;

  perform set_config('role', saved_role, true);

  -- 3. Post-checks.
  -- The two functions and their triggers exactly as written; the membership trigger first by name.
  if (select count(*) from pg_proc proc
        join pg_language language_row on language_row.oid = proc.prolang
       where proc.oid in (to_regprocedure(invitation_function), to_regprocedure(membership_function))
         and proc.proowner = owner_oid and proc.proacl::text = format('{%s=X/%1$s}', pg_get_userbyid(owner_oid))
         and language_row.lanname || '|' || proc.provolatile::text || '|' || proc.prosecdef::text || '|'
             || coalesce(array_to_string(proc.proconfig, ';'), '') || '|' = new_settings
         and ((proc.oid = to_regprocedure(invitation_function) and proc.prosrc = invitation_body
               and md5(proc.prosrc) = invitation_md5 and obj_description(proc.oid, 'pg_proc') = invitation_comment)
           or (proc.oid = to_regprocedure(membership_function) and proc.prosrc = membership_body
               and md5(proc.prosrc) = membership_md5 and obj_description(proc.oid, 'pg_proc') = membership_comment))
         and proc.prosrc !~ '\m[0-9]{4}\M') <> 2
     or (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                           order by trigger_row.tgname collate "C")
           from pg_trigger trigger_row
          where trigger_row.tgrelid = 'identity.staff_invitations'::regclass and not trigger_row.tgisinternal)
        is distinct from invitation_triggers_before || '; O ' || invitation_trigger
     or (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                           order by trigger_row.tgname collate "C")
           from pg_trigger trigger_row
          where trigger_row.tgrelid = 'identity.staff_facility_memberships'::regclass and not trigger_row.tgisinternal)
        is distinct from 'O ' || membership_trigger || '; ' || membership_triggers_before
     or (select array_agg(trigger_row.tgname::text order by trigger_row.tgname collate "C")
           from pg_trigger trigger_row
          where trigger_row.tgrelid = 'identity.staff_facility_memberships'::regclass and not trigger_row.tgisinternal)
        is distinct from array['staff_memberships_invited_sealed_qa', 'staff_memberships_sealed_demo',
                               'staff_memberships_sealed_qa'] then
    raise exception using errcode = '55000', message = '0216: post-check failed: the two G10q functions or triggers';
  end if;
  -- The list: at its after-md5; exactly the old body with the clause, forward and reversed; the clause once; no
  -- number added; owner, ACL, SECURITY DEFINER, volatility, language and settings unchanged.
  select proc.prosrc into source from pg_proc proc where proc.oid = to_regprocedure(list_function);
  reversed := replace(source, list_anchor || list_clause, list_anchor);
  if md5(source) is distinct from list_after_md5
     or source is distinct from replace(list_state->>'src', list_anchor, list_anchor || list_clause)
     or reversed is distinct from list_state->>'src'
     or md5(reversed) is distinct from list_before_md5
     or (length(source) - length(replace(source, list_clause, ''))) / length(list_clause) <> 1
     or (select count(*) from regexp_matches(source, '[0-9]', 'g'))
        <> (select count(*) from regexp_matches(list_state->>'src', '[0-9]', 'g'))
     or exists (select 1 from pg_proc proc
                 where proc.oid = to_regprocedure(list_function)
                   and (proc.proowner::text is distinct from list_state->>'owner'
                     or coalesce(proc.proacl::text, '') is distinct from list_state->>'acl'
                     or proc.prosecdef is distinct from (list_state->>'definer')::boolean
                     or proc.provolatile::text is distinct from list_state->>'volatile'
                     or proc.prolang::text is distinct from list_state->>'language'
                     or coalesce(proc.proconfig::text, '') is distinct from list_state->>'config')) then
    raise exception using errcode = '55000', message = '0216: post-check failed: ' || list_function;
  end if;
  -- The pins, the members table and the roles the QA admin may invite.
  if exists (select 1 from generate_series(1, array_length(pins, 1)) n
              left join pg_proc proc on proc.oid = to_regprocedure(pins[n][1])
             where not coalesce(md5(proc.prosrc) = any (string_to_array(pins[n][2], ' ')), false))
     or not coalesce((select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(invitable_function))
                     = any (string_to_array(invitable_md5, ' ')), false)
     or exists (select 1 from jsonb_array_elements(organisations) item
                 where coalesce(cardinality(identity.staff_invitable_roles(item->>'type', item->>'product')), 0) = 0)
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
      message = '0216: post-check failed: a pinned function, identity.staff_invitable_roles or '
        || 'identity.sealed_qa_members';
  end if;
  -- The rows: where installed, each QA organisation reviewed through the readers, not on probation, exactly the
  -- three rows and three audit rows written; elsewhere none. The applier's role is back.
  execute rows_sql into rows_now using application_ids;
  execute audit_sql into audit_now using correlation;
  if installed then
    if written <> 6 or rows_now is distinct from expected_rows or audit_now is distinct from expected_audit
       or (select count(*) from jsonb_array_elements(organisations) item
             cross join lateral identity.organization_self_service_state((item->>'organization')::uuid) state
            where state.review_state = 'reviewed' and state.organization_type = item->>'type'
              and state.product_code = item->>'product'
              and identity.facility_self_service_state((item->>'facility')::uuid) = 'reviewed'
              and not identity.self_service_on_probation((item->>'facility')::uuid)) <> 3 then
      raise exception using errcode = '55000',
        message = '0216: post-check failed: the three self-service applications are not as written';
    end if;
  elsif written <> 0 or rows_now <> '[]'::jsonb or audit_now <> '[]'::jsonb then
    raise exception using errcode = '55000', message = '0216: post-check failed: rows written without the QA tenant';
  end if;
  if current_user <> (select role_row.rolname from pg_roles role_row where role_row.oid = applier) then
    raise exception using errcode = '55000', message = '0216: post-check failed: the applier''s role is not back';
  end if;

  if installed then
    raise notice '0216: QA Hospital, QA Laboratory and QA Pharmacy are self-service facilities in the reviewed state (three applications, three audit rows); a QA facility invites only the owner''s addresses, and the account its acceptance creates is a sealed QA account; support''s self-service list leaves QA out.';
  else
    raise notice '0216: the sealed QA tenant is not installed here (QA Hospital is not a QA facility): no application or audit row written; the G10q triggers and the list''s QA clause are installed.';
  end if;
end
$qaorgs$;
