-- 0181 One-person lab check (owner decision 33.3: "two-person lab check
-- default; a single-person facility may release with a typed, logged
-- reason"; and owner decision of 3 Nov 2026 13:00: "switch One-person lab
-- ON at Demo Laboratory only"; unsigned until the owner signs). A port of
-- #387's 0111 (ed20bc9f; #387 replaced #154 on 3 December 2026, the same
-- commit on a new branch name), changed as the clinical owner's design
-- note on hid-system#258 says (27 November 2026, 7214807340), after the
-- backend reviews (7168032363, 7168041037 and 7223557280) and with the
-- note's addendum (7311399070). Written on staging 75fbc62a (Release G:
-- 0001-0154), booked as 0178, and measured again on 0001-0179 (below).
--
-- The number: booked as 0178, renumbered 0179 on 28 December 2026 for
-- release 6 (hid-system#258) and 0181 on 30 December 2026, after the
-- outreach volunteers' 0178 and 0179. 0180 is a registration fix's and goes
-- before this file; the release contract makes no allowance for a gap, so it
-- reads "missing migration prefix" on a tree without 0180. The number is
-- fixed before the owner signs: it is in
-- every message and comment below, in both busy refusals ("0181: "), the
-- temporary table and the demo's correlation id, which Amazon RDS writes
-- into audit.events for good (section 4). The renumber changed no function
-- body but identity.demo_one_person_lab_install()'s (its refusal and its
-- correlation id carry the number). This file needs nothing after 0173 (the
-- name a record shows, 2e) and asks for no later file's marker: its 14 md5
-- pins (section 0 c) prove every object it uses. So a missing table is
-- refused "0001-0153 must be applied first", and a pin that does not hold
-- "differs from the migrations before it" (measured on 0001-0179, below).
--
-- What 0155-0179 change of what this file reads, pins or locks (measured
-- with both appliers): none of the 14 bodies, the governance function's
-- attributes or triggers, or lab.result_verifications' columns, constraints
-- or policies. In turn:
-- - 0157 gives the lab role four billing codes (billing.catalogue.read,
--   billing.bill.read, billing.payment.record, billing.shift.own), not
--   organization.manage; this file counts no role's codes, it only asks that
--   the lab role does not hold organization.manage (1b). 0172, 0176 and 0177 add
--   no code to it.
-- - 0162's hooks are on lab.work_items (AFTER INSERT,
--   zz_billing_lab_work_item) and lab.specimens (BEFORE UPDATE OF status,
--   zz_billing_collect_gate): a test's bill line and its pay-before gate are
--   met before a result is entered.
-- - 0168's zz_order_notice triggers are AFTER INSERT on lab.result_releases
--   and lab.result_invalidations, not on lab.result_verifications: a check, a
--   self-check included, queues no notice, and a release after a self-check
--   queues the one it always does.
-- - 0173 (rename B, the owner's decision of 7 December 2026: records name
--   staff by the registered name) adds identity.staff_record_name; the state
--   (2e) names who switched through it, as 0173's eight readers do.
-- - 0175 (a merge links two records) replaces the own-work tests that the
--   policies on lab.result_verifications call, and adds a policy on
--   lab.work_items. The policies on lab.result_verifications themselves are
--   the same, and the lock list (Locks) is unchanged. A facility's own lab
--   goes on checking a merged record's items (0175's Q10 A), a self-check
--   included: this file asks who entered the version and what the facility's
--   switch says, never which patient.
-- - 0177 (a second approver for a registration under review) replaces the
--   trigger function of identity.registration_cases and one insert policy
--   each on identity.patients, identity.patient_identifiers and
--   identity.registration_case_candidates. This file pins, reads and replaces
--   none of them; its one lock on identity.patients (ROW SHARE, on Amazon RDS
--   only, for the audit row's foreign key) is the same.
-- - 0178 and 0179 (an outreach group's volunteers join its campaigns, and an
--   organiser ends a volunteer's access) make or replace functions and one
--   trigger and one policy of the outreach tables, none of which this file
--   pins, reads or replaces. 0179's command writes
--   identity.staff_facility_memberships when it is called, so it waits for
--   section 1's lock like any other write there. 0178 also adds campaign
--   places with their audit rows once; this file reads neither.
-- So a check and a self-check take the same path as before and the refusal
-- table (6) holds. The new tables of 0155-0179 that reference
-- identity.facilities or identity.staff_facility_memberships take ROW SHARE
-- for their key checks, which section 1's SHARE ROW EXCLUSIVE does not block.
--
-- The rule: 0077 asks a second person to check a result.
-- lab.validate_result_governance() (0021, rewritten by 0077) answers a
-- verification whose verifier entered the version (rev.entered_by =
-- verified_by) with 23514 'Result verifier must be independent and result
-- must be eligible' (0077:648), and the Lab API with 409
-- LAB_RESULT_VERIFIER_NOT_INDEPENDENT (lab-executions.service.ts:41, :50-54).
-- 0181 lets a facility's administrator allow the person who entered a result
-- to check it, with a typed reason that is kept. It lasts as long as the
-- switch is on, for the release too: once it is off, a version its own author
-- checked and nobody has released yet is released by someone else (the
-- clinical owner's decision).
--
-- The change (additive; no existing row is touched):
-- 1. identity.facility_lab_check_settings (new, append-only): each switch of
--    "One-person lab" by a facility administrator, with who (account and
--    membership), when, which way, the typed reason (10-500 characters) and
--    the correlation id. Without a row a facility is two-person (off). The
--    account is covered by the member key (membership, facility, account) to
--    identity.staff_facility_memberships; there is no foreign key to
--    auth.accounts (so this file takes no lock on the sign-in table but on
--    Amazon RDS, section 4's audit row).
-- 2. identity.facility_lab_check_current (new): one row per facility that
--    ever switched, naming its newest setting row. The setter updates it;
--    a self-check, and a release by the person who made that self-check (6),
--    read it FOR SHARE. That row lock (not an advisory lock) is what makes a
--    switch-off and either of the two exclusive even under the Lab API's
--    SERIALIZABLE transactions: a switch-off waits for an open self-check or
--    such a release to commit, and one whose snapshot predates a committed
--    switch-off fails 40001 on the lock (the Lab API retries it and the retry
--    sees "off"). An advisory lock alone would not do: a SERIALIZABLE
--    self-check reads its old snapshot after the lock.
-- 3. lab.result_verifications: self_check boolean not null default false and
--    one_person_setting_id uuid null (FK (one_person_setting_id, facility_id)
--    to the setting row), with result_verifications_self_check_ck: a
--    self-check names a setting row and has a reason of 10-500 characters;
--    any other check names none. Every existing row is false/null and passes.
-- 4. identity.set_facility_one_person_lab(enabled, reason) and
--    identity.facility_one_person_lab_state() for the Identity API (an
--    organization.manage member at the session facility, a correlation id,
--    purpose healthcare-operations; else 42501
--    FACILITY_SETTING_PERMISSION_DENIED); the setter takes the target state,
--    serializes per facility (an advisory lock on the facility, then the
--    current row FOR UPDATE), writes the setting row and one audit.events row
--    (identity.facility.one-person-lab.on/.off) and answers P0001
--    FACILITY_SETTING_UNCHANGED, writing nothing, when the facility is
--    already that way (the Identity API answers 409; no Idempotency-Key; an
--    If-Match on row_version can come later with no migration); a reason
--    outside 10-500 characters after trimming is 22023
--    FACILITY_SETTING_REASON_INVALID.
--    "Trimming" here and below removes every whitespace character that
--    JavaScript's String.prototype.trim removes (spaces, tabs, line breaks,
--    form feeds, no-break and other Unicode spaces, U+FEFF), not only the
--    spaces of one-argument btrim(), so a reason of only whitespace is
--    refused by the database itself, not only by the services.
-- 5. lab.one_person_lab_enabled() for the Lab API: the caller's own
--    facility's switch (false without an active membership there).
-- 6. lab.validate_result_governance(): a new body. The binding checks, the
--    actor checks, the release branch's own refusals and the invalidation
--    branch are byte for byte 0077's. In the verification branch, when the
--    person checking entered the version:
--      switch  self_check  the database answers
--      off     false       23514, 0077's message
--      on      false       23514, 0077's message, DETAIL
--                          LAB_RESULT_SELF_CHECK_REASON_REQUIRED
--      off     true        23514 LAB_RESULT_SECOND_CHECK_REQUIRED
--      on      true        accepted, one_person_setting_id set to the
--                          facility's newest setting row (never the
--                          client's value); a reason outside 10-500
--                          characters after trimming is 22023
--                          LAB_RESULT_SELF_CHECK_REASON_INVALID
--    0077's message is 'Result verifier must be independent and result must
--    be eligible', byte for byte. Today's Lab API never sends self_check (it
--    inserts the column's default, false) and maps a refusal only when the
--    code is 23514, the message is exactly that and the reader entered the
--    version (lab-executions.service.ts:41, :50-54); it reads no DETAIL. So
--    every path today's image can reach answers as today, 409
--    LAB_RESULT_VERIFIER_NOT_INDEPENDENT, with the switch on or off. The
--    DETAIL is used as 0119 (:293-310) and 0144 (:817-818) use one; the new
--    Lab API reads it and answers 409 LAB_RESULT_SELF_CHECK_REASON_REQUIRED.
--    A check's new codes are raised only when self_check is true, which only
--    the new Lab API sends: someone other than the person who entered the
--    version asking for a self-check is 23514 LAB_RESULT_SELF_CHECK_NOT_YOURS.
--    A version marked entered in error keeps 0077's message, whoever checks
--    it and whatever is asked. A different person's ordinary check is as
--    before.
--    In the release branch, after 0077's refusals (the actor, the exact valid
--    check), one rule is added, for a version its own author checked
--    (self_check true), by who releases it:
--      switch  released by          the database answers
--      on      who checked it       accepted, as 0077 does
--      off     who checked it       23514
--                                   LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED
--      on/off  anyone else who may  accepted, as 0077 does
--    A version is checked once (unique (result_id, result_version)), so a
--    second person cannot check it again; refusing them the release too would
--    leave the result stuck. A version a second person checked is released as
--    before, by its author too, and reads no setting. The setting is the
--    facility's now, not the one the self-check was recorded under: switched
--    on again, the same person may release again. A version already released
--    keeps the refusal of its unique key (23505), whoever sends it again. A
--    refusal an AFTER trigger raises (a closed order route's 23514
--    ORDER_ROUTE_CLOSED) is answered to a release that passes this rule.
--    Messages are bare codes or 0077's words; the typed reason is never in
--    an error, notice or log.
-- 7. The sealed demo (owner decision of 3 Nov 2026 13:00): One-person lab is
--    ON at Demo Laboratory (0098's facility 98d00002-...-000000000002) and
--    at no other facility, demo or real. identity.demo_one_person_lab_install()
--    (owner-only, SECURITY DEFINER, granted to no role) writes the one
--    setting row the setter would write (fixed id
--    98d0000b-0000-4000-8000-000000000001, one_person true, the reason
--    'Demo Laboratory works as a one-person lab for the demo (owner
--    decision, 3 Nov 2026).', correlation id
--    0181-sealed-demo-one-person-lab), its current row, and one audit row of
--    the migration's own (actor system, provenance migration, source system
--    hid-sealed-demo, action identity.facility.one-person-lab.on, resource
--    the facility, details settingId, onePersonLab true, previous false;
--    never a person as actor). The setting names the demo login's Demo
--    Laboratory membership as set_by (the columns are not null and must name
--    a member of the facility), as 0102 D4 names the patient's account; the
--    audit row says the migration wrote it. Every id it touches must be the
--    sealed demo's as 0098 left it (the facility, its organization, the demo
--    staff account and its lab membership there, each in
--    identity.sealed_demo_members where 0098 marks it); else 55000
--    0181: SEALED_DEMO_LAB_CHECK_NOT_DEMO and nothing is written. Once: when
--    Demo Laboratory already has any setting row (a tester or the owner
--    switched it since), it writes nothing and answers {"settings": 0}. As
--    0098 D3 and 0102 D1, it runs only on Amazon RDS (the role rds_superuser
--    exists), where 0098 seeded the demo; CI, acceptance, the rehearsals and
--    throwaway clusters get the function only, and the suite
--    lab-one-person-demo calls 0098's install and this one itself. It adds no
--    member to the demo and changes no seal trigger or policy, so the seal
--    is unchanged; the demo login can still switch it off at Demo Laboratory
--    (org_admin there), as any facility administrator can. QA Hospital
--    (0134's one QA Lab Scientist) is not switched on here: the QA Facility
--    Admin switches it with the setter, as any facility administrator (the
--    clinical owner's pick for the owner's question 1).
--    Before signing (the owner's question 2: decision 33.3 and "on at Demo
--    Laboratory only" stand), the owner runs on production, as the owner of
--    schema identity, the install's own refusal test; it must answer true
--    (false: 0181 stops with SEALED_DEMO_LAB_CHECK_NOT_DEMO and holds back
--    the release). The suite lab-one-person-demo runs this text and expects
--    false without the demo, true after 0098's install and false with
--    another Demo Laboratory code:
--      select identity.sealed_demo_facility('98d00002-0000-4000-8000-000000000002')
--         and identity.sealed_demo_account('98d00003-0000-4000-8000-000000000001')
--         and exists (select 1 from identity.sealed_demo_members m
--                      where m.member_kind = 'organization'
--                        and m.member_id = '98d00001-0000-4000-8000-000000000002')
--         and exists (select 1 from identity.facilities f
--                      where f.id = '98d00002-0000-4000-8000-000000000002'
--                        and f.organization_id = '98d00001-0000-4000-8000-000000000002'
--                        and upper(f.code) = 'DEMO-LABORATORY')
--         and exists (select 1 from identity.staff_facility_memberships s
--                      where s.id = '98d00005-0000-4000-8000-000000000002'
--                        and s.account_id = '98d00003-0000-4000-8000-000000000001'
--                        and s.facility_id = '98d00002-0000-4000-8000-000000000002'
--                        and s.organization_id = '98d00001-0000-4000-8000-000000000002')
--             as demo_laboratory_ready;
--
-- Services. Today's images need nothing and give the same answers: a
-- same-person check stays 409 LAB_RESULT_VERIFIER_NOT_INDEPENDENT in today's
-- Lab API for good, with the switch on or off (6), so no later migration is
-- needed and old images keep their 409. Today's Lab API records no
-- self-check, so it can meet the release rule only after a rollback (Undo).
-- The new Lab API (today's service and DTO) sends selfCheck, maps the new
-- codes and the DETAIL (the release rule's as 409
-- LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED), reads the switch
-- (onePersonLab) and shows checkedBySamePerson and, to lab staff, the
-- self-check's reason; released views keep enteredByYou, add
-- checkedBySamePerson and never show the reason. The same image calls 0182's
-- functions too, so 0182 is applied before it (0182's header). The new
-- Identity API adds GET /api/v1/identity/facility-settings and
-- POST /api/v1/identity/facility-settings/one-person-lab (4).
--
-- Release: release 6, after 0178 and 0179 (applied on 30 December 2026) and
-- 0180: this file and 0182 are one release with one declaration and one
-- runtime-grants.sql. 0181 and 0182 first, then the Lab API, then the EHR API
-- and the Identity API.
-- The health website's side is already on health main: the switch, the
-- self-check step and the same-scientist mark (health#147) with website
-- batch 4 (health#149, 4 November 2026), and the released-results line
-- (health#157) with bdaf4f5b (website release D, health#322); both PRs were
-- closed on 2 December 2026. After release only its copy and registry
-- updates and the 0111 -> 0181 renames follow. There is no 500 window: until
-- the new Lab API is live, a same-person check at Demo Laboratory gets
-- today's 409. The release plan quotes the dry run's hold (Locks).
--
-- Partial state. The file is run only inside one transaction (the runner's, or
-- psql --single-transaction with ON_ERROR_STOP), so a refusal or an error
-- anywhere applies nothing (no table, column, function, grant or row). The
-- last step of section 0 sets a mark for its transaction alone
-- (hid.m0181_section0); where each statement is a transaction of its own
-- (psql -f without --single-transaction) section 1 finds it gone and refuses
-- (55000) before any lock or change. That stops psql only with
-- ON_ERROR_STOP. Without it psql goes on after the refusal and commits what
-- follows, statement by statement: the tables, the columns, the functions and
-- the new governance body are in, no ledger row is written, psql still ends
-- with exit code 0, and the runner's next run stops on section 0's "already
-- applied". On Amazon RDS it would also switch One-person lab on at Demo
-- Laboratory and write that switch's audit row, which can't be removed
-- (audit.events is append-only). So the file is never run with plain psql -f.
-- Applied, with either service not yet released (or rolled back): the
-- Lab API answers as Services says; Demo Laboratory reads on (on Amazon RDS)
-- but nobody can switch until the new Identity API is live.
--
-- Known limits. A check by the person who entered the version, made while
-- a switch-on is still in progress, can read the switch as off: it gets
-- 0077's message without the DETAIL, or 23514
-- LAB_RESULT_SECOND_CHECK_REQUIRED for a self-check, as in a two-person
-- lab; sent again after the switch-on commits, it sees the switch on. This
-- is the safe side (a second person is asked for; nothing is checked that
-- should not be), accepted by the clinical owner's call of 1 December 2026
-- on this build. At a facility's first switch-on the setter inserts the
-- facility's current row, so there is nothing to wait on: any check made
-- while it is open, READ COMMITTED or SERIALIZABLE (the Lab API's), reads
-- off at once (lab-one-person-race-checks.mjs case 6). At a facility
-- switched before, the check waits on the current row (the setter holds it
-- FOR UPDATE, the check asks FOR SHARE): a READ COMMITTED check's snapshot
-- does not see the new setting row when the switch-on commits (case 4),
-- while the Lab API's SERIALIZABLE check (today's image and the new one)
-- fails 40001 then, and its retry sees the switch on (case 5). A release by
-- the person who made the self-check always finds a current row, so it waits
-- on a switch-on the same two ways: a READ COMMITTED one is refused as with
-- the switch off, and the Lab API's is retried and accepted (case 9).
--
-- Undo. Switch One-person lab off with the setter (a facility administrator,
-- through the new Identity API). The tables, rows and columns stay, and every
-- image still reads self-checked versions (the columns are only added). What
-- was released stays released, a value whose correction still waits
-- included. A version its author checked and nobody has released stays
-- checked and unreleased, and from then on only someone else at the facility
-- may release it (6). A first version that waits is in no released view. A
-- correction that waits leaves the earlier value, known to be wrong, in the
-- released views clinicians read (marked correctionPending) until someone
-- else releases the correction, so waiting corrections are released first of
-- all, before switching off. Where there is no one else, release everything
-- that is ready before switching off, or switch on again and then release.
-- With 6, a Lab API rollback with the switch on answers a same-person check
-- with today's 409, never a 500. The one refusal today's image has no words
-- for is the release rule's (a self-check the new image recorded, the switch
-- off, the same person releasing): it answers 500 and releases nothing, and
-- someone else's release goes through.
-- The setter has no route until the new Identity API's image is live; in
-- that window today's Lab API answers 409 with the switch on, so no undo is
-- needed. If one is, it is an owner-signed call (by hand, not in the
-- ledger). Every migration before this one is immutable.
--
-- Grants files. runtime-grants.sql is the file of the release before this one
-- (0179's, 9c5baac3..., with 0180's lines if it brings any) followed by
-- 0181's block and then 0182's; only that union may run after this release. The role bootstrap revokes every
-- runtime grant before it applies the file, so that file (or any earlier one)
-- alone, run after 0181, drops the setter's and the state's EXECUTE from
-- hid_identity_runtime and lab.one_person_lab_enabled()'s from
-- hid_lab_runtime. Nothing in that run says so: an older release's bootstrap
-- runs its own runtime-roles suite, which does not know 0181, and reports
-- "provisioned and verified"; lab-api stays ready, while entering, checking
-- and releasing a result fail (42501). So after 0181 or 0182 the role
-- bootstrap of an older release is never run. This release's own shows the
-- loss with --verify-only and repairs it. Both files are applied before any
-- bootstrap with this release's file: between the two it stops at 0182's
-- first function and leaves the grants as they were.
--
-- 0. Preconditions (catalog reads only; each failure raises 55000 or 42501
--    and nothing is applied): checked first, the applier is the owner of
--    schema identity or a member that inherits it and may SET ROLE to it
--    (else 42501); a. the tables it reads and references exist; b. not
--    applied yet (neither new table, no self_check column, no demo seed
--    function); c. the bodies replaced or relied on are byte for byte as the
--    migrations before this one leave them (md5 of pg_proc.prosrc; 0098's sealed_demo_facility and
--    sealed_demo_account and 0173's staff_record_name among them); the governance function's attributes
--    and its three triggers in full (each printed only when it has no WHEN
--    clause, so no table is opened); lab.result_verifications has exactly
--    0021's columns; d. one owner for the governance function, the tables
--    read or referenced and schemas identity and lab. No table is read here.
-- 1. Locks (below), NOWAIT, at most 5 s.
-- 1b. Under section 1's locks, the preconditions that open a table (in
--    section 0 each could wait behind DDL on it, as 0148's section 1b says):
--    organization.manage exists and is active and the lab role does not hold
--    it (a read of auth.permissions and auth.role_permissions);
--    lab.result_verifications' constraints exactly as 0021 left them, by name
--    and the md5 of their printed definitions (pg_get_constraintdef opens the
--    table it prints for); then the state before, for the post-checks.
-- 2. The two tables, the column change, the four functions and the new
--    body. New objects are given to that owner. The grants runtime-grants.sql
--    makes are repeated here (only when the role exists).
-- 3. Post-checks: the new body, the governance function's attributes, owner
--    and ACL, its triggers; lab.result_verifications' columns and
--    constraints; the two new triggers in 0152's form (tgtype 27 and 11,
--    platform.reject_mutation(), no WHEN, no column list, no arguments,
--    enabled 'O'); the eight new policies by name, command, roles, permissive
--    flag and both expressions (the form of ORD-11's 0168, written out in
--    full); the new objects' owners and ACLs; and no row-level security,
--    FORCE or policy change on any existing table.
-- 4. The demo seed (7), on Amazon RDS only. A refusal raises 55000 and the
--    release stops with nothing applied.
--
-- Locks. Section 1, one DO block, each attempt in its own subtransaction
-- (0148's form, 0148:551-614): ACCESS SHARE NOWAIT on auth.permissions and
-- auth.role_permissions (section 1b reads them), on lab.test_executions,
-- lab.accessions and lab.work_items, and on lab.results and
-- lab.result_revisions; then each of their indexes, by planning a query on
-- each table under a 10 ms lock_timeout and with JIT off (the runner's
-- settings restored after: the tables' row policies are in those plans, whose
-- estimated cost passes jit_above_cost at one or two thousand results, by
-- the tables' statistics, and compiling them on every attempt took a busy
-- refusal from 5 seconds to more than 10); then
-- SHARE ROW EXCLUSIVE NOWAIT on identity.facilities and
-- identity.staff_facility_memberships (the new tables' foreign keys: no row
-- of them is read, and their writers wait only for the commit); on Amazon
-- RDS only (the role rds_superuser exists, where section 4 runs the demo
-- seed) also ROW EXCLUSIVE NOWAIT on audit.events (the seed's audit row),
-- ROW SHARE NOWAIT on identity.organizations, identity.patients and
-- auth.accounts (that row's foreign key checks open every table it
-- references at ROW SHARE, even for a null key, as 0150:153-155) and ACCESS
-- SHARE NOWAIT on identity.sealed_demo_members (the seed reads it) and its
-- indexes; then, last, ACCESS EXCLUSIVE NOWAIT on lab.result_verifications,
-- held to commit, so an attempt that fails never holds it. A busy table or
-- index fails the attempt at once and its subtransaction releases what it
-- took; the attempt is made again every 100 ms for at most 5 seconds (50
-- attempts), then 55P03 "0181: ... stayed busy for 5 seconds; nothing
-- applied; ...". When this transaction already holds an earlier migration's
-- locks that stop other sessions' reads or writes (the runner's dry run of
-- every pending file; its own ledger table aside), one attempt and no
-- sleep: 55P03 "0181: ... so it does not wait; nothing applied; ..." at
-- once. Both are the runner's busy refusals (dry-run-attempts.mjs), so the
-- dry run rolls back and tries again; the apply does not, so run the
-- release again.
-- Why each table. lab.result_verifications: ADD COLUMN with a constant
-- default (PostgreSQL 16 adds it as metadata only) and the two constraints.
-- The CHECK result_verifications_self_check_ck is validated by a heap scan
-- that sees every row, and that is what proves every existing row false and
-- null. The foreign key's check is a query on the table, and under FORCE
-- row-level security it does not see every row: it opens
-- lab.test_executions, lab.accessions and lab.work_items through 0133's
-- own-work policies on lab.result_verifications (0133:1693-1695), so they
-- are in the step and not taken mid-file behind another session's DDL.
-- lab.results and lab.result_revisions: CREATE OR REPLACE of the governance
-- function compiles its body (the runner leaves check_function_bodies on),
-- and its %ROWTYPE declarations open both for a moment; measured on this
-- branch, behind ACCESS EXCLUSIVE on lab.results the compile waits for the
-- lock_timeout ("compilation of PL/pgSQL function ... near line 2"), which is
-- not a busy refusal; so both are in the step, as 0152 and 0154 lock what a
-- body check opens. The setter's %ROWTYPE opens identity.facilities, already
-- held. The new tables are made in this transaction (ACCESS EXCLUSIVE, and
-- on Amazon RDS the seed's ROW EXCLUSIVE; no other session can want them).
-- pg_locks before commit (lab-one-person-check A3 compares them; on Amazon
-- RDS measured once in a rolled-back run with rds_superuser and the sealed
-- demo, see the build note): ACCESS EXCLUSIVE on lab.result_verifications;
-- SHARE ROW EXCLUSIVE on identity.facilities and
-- identity.staff_facility_memberships; ACCESS SHARE on auth.permissions,
-- auth.role_permissions, lab.test_executions, lab.accessions,
-- lab.work_items, lab.results and lab.result_revisions; on Amazon RDS also
-- ROW EXCLUSIVE on audit.events, ROW SHARE on identity.organizations,
-- identity.patients and auth.accounts and ACCESS SHARE on
-- identity.sealed_demo_members; and no other application table, identical
-- with a superuser applier and with a NOSUPERUSER NOBYPASSRLS applier.
-- Besides tables it locks indexes (ACCESS SHARE, and those of
-- lab.result_verifications), the pg_proc rows replaced, the schemas and the
-- language; the post-checks compare policies by their stored form except
-- the eight new ones, which they print on the new tables.
-- What waits, from section 1 to commit: every statement on
-- lab.result_verifications (ACCESS EXCLUSIVE conflicts with every lock), so
-- checks and releases, execution reads and history
-- (lab-executions.service.ts:228), released results for an order, both
-- chats' Lab queries (patient-results.service.ts:23, :92), and routed
-- orders' wrong-patient report, correction and cannot-complete (0088:825,
-- 0090:1443, 0091:1045); every write of identity.facilities and
-- identity.staff_facility_memberships (SHARE ROW EXCLUSIVE); on Amazon RDS
-- also DDL and SHARE locks on audit.events and the three ROW SHARE tables
-- (their reads and writes go on). The ACCESS SHARE locks stop no reader or
-- writer, only DDL. They wait; none fails unless its own lock_timeout or
-- statement_timeout is shorter than the hold. In the dry run the locks last
-- until the dry run ends. Behind an open reader or writer of
-- lab.result_verifications, a writer of identity.facilities or
-- identity.staff_facility_memberships, or DDL on any table of the step, the
-- file stops after 5 seconds, nothing applied, and never blocks them.
-- Other waits are not NOWAIT, and the runner's lock_timeout ends each after
-- 5 seconds (not a busy refusal, so not retried; nothing applied): an index
-- or catalog that maintenance holds, a row of identity.facilities or
-- identity.staff_facility_memberships another session holds FOR UPDATE (on
-- Amazon RDS, the seed's foreign key checks), and on Amazon RDS DDL in
-- flight on audit.events' identity sequence.
-- The hold (section 1 to commit), measured on throwaway PostgreSQL 16 on
-- 0001-0154 with 20,000 rows in lab.result_verifications (fictional data),
-- while 8 sessions each read a row of it by id every 20 ms: 20 runs with a
-- NOSUPERUSER NOBYPASSRLS applier, 35-48 ms (p95 42 ms), and 20 with a
-- superuser applier, 36-43 ms (p95 40 ms), each to the end of the file and
-- rolled back; five committed runs of each, without the readers, 38-40 ms
-- and 35-48 ms. A reader's round (its 20 ms pause included) took at most
-- 70 ms. Measured again on 0001-0164 (f1c068f9) with the same 20,000 rows:
-- 20 committed runs of the runner with each applier, while those 8 readers,
-- two Lab API readers, two readers of the ACCESS SHARE tables and a writer
-- of identity.facilities ran: NOSUPERUSER NOBYPASSRLS 32-56 ms (p95 48 ms),
-- superuser 31-45 ms (p95 43 ms); a reader's round took at most 88 ms, and
-- no reader or writer failed. The bound is 500 ms at p95 (the
-- backend review's condition on decision 5). Before JIT was turned off for 2c's statement,
-- the NOSUPERUSER applier's hold was 850-910 ms: the JIT compile of the
-- foreign key's check (see 2c). The busy refusals, measured the same way:
-- behind a writer of lab.result_verifications the runner's apply refused
-- with the 5-second text after 5.2 s, nothing recorded; with
-- an earlier file's lock held, the one-attempt text after 30 ms; behind DDL
-- on lab.results, the 5-second text after 5.0 s, holding no lock on
-- lab.result_verifications meanwhile (without lab.results in the step, the
-- same DDL made the compile wait the 5 s lock_timeout with the ACCESS
-- EXCLUSIVE held, then fail with the server's message).
-- A request already running finishes with the old body; one that starts
-- after commit runs the new one.

-- 0. Preconditions.
do $$
declare
  mismatch text;
  applier oid := (select oid from pg_roles where rolname = current_user);
  schema_owner oid := (select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'identity');
begin
  -- The applier first, from catalogs any role may read: the owner of schema
  -- identity, or a member that inherits it and may SET ROLE to it (never a
  -- superuser's bypass alone). Section d checks that one owner holds
  -- everything this file changes or references.
  if schema_owner is null then
    raise exception using errcode = '55000', message = '0181: 0001-0153 must be applied first';
  end if;
  if applier <> schema_owner
     and not (pg_has_role(applier, schema_owner, 'USAGE') and pg_has_role(applier, schema_owner, 'SET')) then
    raise exception using errcode = '42501',
      message = format('0181: %s is not %s and may not act as it (INHERIT and SET)', current_user,
        pg_get_userbyid(schema_owner));
  end if;
  -- a. The tables this file reads and references (no later file's marker:
  -- section c's pins prove every object it uses).
  if to_regclass('lab.result_verifications') is null
     or to_regclass('lab.result_revisions') is null
     or to_regclass('lab.results') is null
     or to_regclass('identity.facilities') is null
     or to_regclass('identity.staff_facility_memberships') is null
     or to_regclass('identity.staff') is null
     or to_regclass('auth.accounts') is null
     or to_regclass('auth.permissions') is null
     or to_regclass('auth.role_permissions') is null
     or to_regclass('audit.events') is null
     or to_regclass('identity.sealed_demo_members') is null then
    raise exception using errcode = '55000', message = '0181: 0001-0153 must be applied first';
  end if;
  -- b. Not applied yet.
  if to_regclass('identity.facility_lab_check_settings') is not null
     or to_regclass('identity.facility_lab_check_current') is not null
     or to_regprocedure('identity.demo_one_person_lab_install()') is not null
     or exists (select 1 from pg_attribute attribute
                 where attribute.attrelid = 'lab.result_verifications'::regclass
                   and attribute.attname in ('self_check', 'one_person_setting_id') and not attribute.attisdropped) then
    raise exception using errcode = '55000', message = '0181: already applied';
  end if;
  -- c. The bodies replaced and relied on, as the migrations before this one leave them.
  select string_agg(format('%s md5 %s', expected.proc, coalesce(md5(proc.prosrc), 'none (missing)')), '; ')
    into mismatch
    from (values
      ('lab.validate_result_governance()', '6bf52a22ce45e834d4f2a194a06babad'),
      ('platform.current_account_id()', 'b715ffe72856836d13ab16656fa6e94a'),
      ('platform.current_actor_subject()', 'cf14c2d4a16d44a79ea9dbef9dc79c2b'),
      ('platform.current_facility_id()', 'c4a7c2989e83d9cedbf1f7b785a5aaed'),
      ('platform.current_membership_id()', '641989704fea95f885fbc38c6feb5aa5'),
      ('platform.current_correlation_id()', '48d3bf187101d33bfda51dac829aa223'),
      ('platform.current_purpose_of_use()', '74f7f2ea17dbbe825f7cfe543ad3e83f'),
      ('auth.account_id_for_subject(text)', '4678770cf6a210034740f09422fdfbaa'),
      ('identity.has_active_membership(text,uuid,uuid)', 'bb52953ef1cd08527db61230a671859e'),
      ('auth.membership_has_permission(text,uuid,uuid,text)', '65e3eaff93fe729fd5c5b986b80c9dd6'),
      ('platform.reject_mutation()', '398738f39f6eebed2c54da5009495def'),
      ('identity.sealed_demo_facility(uuid)', 'd91d91c1d3e1a455e49c5960f313a6e7'),
      ('identity.sealed_demo_account(uuid)', '16eae1d6c33b3bef793796cf66f1cdf6'),
      ('identity.staff_record_name(text,text)', 'ee0a9e188b103bb997443aee51ac1d29'))
         expected(proc, digest)
    left join pg_proc proc on proc.oid = to_regprocedure(expected.proc)
   where md5(proc.prosrc) is distinct from expected.digest;
  -- The governance function's attributes (plpgsql, SECURITY DEFINER, not
  -- STRICT, VOLATILE, its search_path) and its three triggers, enabled.
  if mismatch is null and not exists (
       select 1 from pg_proc proc join pg_language language_row on language_row.oid = proc.prolang
        where proc.oid = 'lab.validate_result_governance()'::regprocedure
          and language_row.lanname = 'plpgsql' and proc.prosecdef and not proc.proisstrict
          and proc.provolatile = 'v' and proc.prorettype = 'trigger'::regtype
          and proc.proconfig = '{"search_path=lab, platform, pg_temp"}'::text[]) then
    mismatch := 'attributes of lab.validate_result_governance()';
  end if;
  -- The three triggers in full. Only triggers with no WHEN clause are
  -- printed (the subquery, kept apart by OFFSET 0, picks them first):
  -- pg_get_triggerdef opens the table of a trigger that has one, and this
  -- section holds no lock (0148's 1b, 2).
  if mismatch is null
     and (select count(*) from (select trigger_row.oid from pg_trigger trigger_row
                                 where trigger_row.tgfoid = 'lab.validate_result_governance()'::regprocedure
                                   and trigger_row.tgenabled = 'O' and not trigger_row.tgisinternal
                                   and trigger_row.tgqual is null
                                offset 0) trigger_row
           where pg_get_triggerdef(trigger_row.oid) in (
               'CREATE TRIGGER lab_verification_validate BEFORE INSERT ON lab.result_verifications '
                 || 'FOR EACH ROW EXECUTE FUNCTION lab.validate_result_governance()',
               'CREATE TRIGGER lab_release_validate BEFORE INSERT ON lab.result_releases '
                 || 'FOR EACH ROW EXECUTE FUNCTION lab.validate_result_governance()',
               'CREATE TRIGGER lab_invalidation_validate BEFORE INSERT ON lab.result_invalidations '
                 || 'FOR EACH ROW EXECUTE FUNCTION lab.validate_result_governance()')) <> 3
     or (select count(*) from pg_trigger trigger_row
          where trigger_row.tgfoid = 'lab.validate_result_governance()'::regprocedure) <> 3 then
    mismatch := coalesce(mismatch, 'the three triggers of lab.validate_result_governance()');
  end if;
  -- lab.result_verifications' columns as 0021 left them (its constraints are
  -- printed, and organization.manage read, under the locks, section 1b).
  if mismatch is null
     and (select string_agg(attribute.attname || ':' || format_type(attribute.atttypid, attribute.atttypmod)
                            || ':' || attribute.attnotnull, ',' order by attribute.attnum)
            from pg_attribute attribute
           where attribute.attrelid = 'lab.result_verifications'::regclass
             and attribute.attnum > 0 and not attribute.attisdropped)
         is distinct from 'id:uuid:true,result_id:uuid:true,execution_id:uuid:true,patient_id:uuid:true,'
           || 'facility_id:uuid:true,result_version:bigint:true,method:text:true,verified_by:uuid:true,'
           || 'verified_by_membership_id:uuid:true,verified_at:timestamp with time zone:true,reason:text:true,'
           || 'idempotency_key:text:true,request_sha256:character(64):true,correlation_id:text:true' then
    mismatch := 'the columns of lab.result_verifications';
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = format('0181: an object this migration relies on differs from the migrations before it: %s', mismatch);
  end if;
  -- d. One owner for the function replaced, 0173's staff_record_name (which no
  -- role but its owner may execute, and the state runs), the tables altered,
  -- read or referenced, and the two schemas the new objects go into (the
  -- applier was checked against it first).
  select string_agg(distinct pg_get_userbyid(owner_row.owner), ', ') into mismatch
    from (select proc.proowner as owner from pg_proc proc
           where proc.oid in ('lab.validate_result_governance()'::regprocedure,
                              'identity.staff_record_name(text,text)'::regprocedure)
          union all
          select namespace.nspowner from pg_namespace namespace where namespace.nspname in ('identity', 'lab')
          union all
          select class_row.relowner from pg_class class_row
           where class_row.oid in ('lab.result_verifications'::regclass, 'lab.result_revisions'::regclass,
             'lab.results'::regclass, 'identity.facilities'::regclass,
             'identity.staff_facility_memberships'::regclass, 'identity.staff'::regclass, 'auth.accounts'::regclass,
             'audit.events'::regclass)) owner_row;
  if mismatch is distinct from pg_get_userbyid(schema_owner) then
    raise exception using errcode = '55000',
      message = format('0181: the objects this migration changes or references must share one owner (found %s)', mismatch);
  end if;
  -- e. The mark for section 1: set for this transaction only, it is gone in a later statement that runs in a
  -- transaction of its own (plain psql -f), which section 1 then refuses; only ON_ERROR_STOP makes psql stop there
  -- (see Partial state).
  perform set_config('hid.m0181_section0', 'checked', true);
  raise notice '0181: owners checked: identity=%, applier=%', pg_get_userbyid(schema_owner), current_user;
end;
$$;

-- 1. Locks (see Locks), NOWAIT, at most 5 s. A failed attempt's
-- subtransaction releases what it took. The tables only read first, then
-- their indexes (each may wait 10 ms), then the SHARE ROW EXCLUSIVE locks,
-- on Amazon RDS the seed's, and the ACCESS EXCLUSIVE on
-- lab.result_verifications last, so an attempt that waits never holds it.
-- When this transaction already holds a lock that stops other sessions'
-- reads or writes of a table (an earlier migration in the same transaction,
-- as in the runner's dry run of every pending file; the runner's own ledger
-- table aside), one attempt only and no sleep, so no request queues behind
-- those locks while this file waits. JIT is off for the attempts and the
-- runner's setting is back after them; a refusal takes the change with it
-- (the setting is the transaction's own).
do $$
declare
  attempt integer := 0;
  runner_lock_timeout text := current_setting('lock_timeout');
  runner_jit text := current_setting('jit');
  on_rds boolean := exists (select 1 from pg_catalog.pg_roles where rolname = 'rds_superuser');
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
  -- One transaction only: section 0's mark is set for its transaction alone. Refused here, before any lock.
  if coalesce(current_setting('hid.m0181_section0', true), '') = '' then
    raise exception using errcode = '55000',
      message = '0181: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  -- Compiling the index step's plans would cost more than the 5 seconds the attempts may take (see Locks).
  perform set_config('jit', 'off', true);
  loop
    attempt := attempt + 1;
    begin
      lock table auth.permissions, auth.role_permissions, lab.test_executions, lab.accessions, lab.work_items,
        lab.results, lab.result_revisions
        in access share mode nowait;
      perform set_config('lock_timeout', '10ms', true);
      execute 'select 1 from auth.permissions where false';
      execute 'select 1 from auth.role_permissions where false';
      execute 'select 1 from lab.test_executions where false';
      execute 'select 1 from lab.accessions where false';
      execute 'select 1 from lab.work_items where false';
      execute 'select 1 from lab.results where false';
      execute 'select 1 from lab.result_revisions where false';
      perform set_config('lock_timeout', runner_lock_timeout, true);
      lock table identity.facilities, identity.staff_facility_memberships in share row exclusive mode nowait;
      if on_rds then
        lock table audit.events in row exclusive mode nowait;
        lock table identity.organizations, identity.patients, auth.accounts in row share mode nowait;
        lock table identity.sealed_demo_members in access share mode nowait;
        perform set_config('lock_timeout', '10ms', true);
        execute 'select 1 from identity.sealed_demo_members where false';
        perform set_config('lock_timeout', runner_lock_timeout, true);
      end if;
      lock table lab.result_verifications in access exclusive mode nowait;
      exit;
    exception when lock_not_available then
      if holding then
        raise exception using errcode = '55P03',
          message = '0181: lab.result_verifications or a table 0181 reads or references (the Lab executions, '
            || 'accessions, work items, results and result versions, the permission tables, the facilities and '
            || 'staff memberships, on Amazon RDS the audit events, organizations, patients, accounts and sealed '
            || 'demo members, or their indexes) is busy, and this transaction already holds an earlier '
            || 'migration''s locks, so it does not wait; nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0181: lab.result_verifications or a table 0181 reads or references (the Lab executions, '
            || 'accessions, work items, results and result versions, the permission tables, the facilities and '
            || 'staff memberships, on Amazon RDS the audit events, organizations, patients, accounts and sealed '
            || 'demo members, or their indexes) stayed busy for 5 seconds; nothing applied; run the release again '
            || 'at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
  perform set_config('jit', runner_jit, true);
end
$$;

-- 1b. Under section 1's locks, the preconditions that open a table:
-- organization.manage exists and is active and the lab role does not hold it
-- (auth.permissions and auth.role_permissions, held ACCESS SHARE since
-- section 1); lab.result_verifications' constraints as 0021 left them (by
-- name and the md5 of each printed definition). Each failure raises 55000
-- and nothing is applied.
do $$
begin
  if not exists (select 1 from auth.permissions permission_row
                  where permission_row.code = 'organization.manage' and permission_row.active)
     or exists (select 1 from auth.role_permissions role_permission
                 where role_permission.role_code = 'lab'
                   and role_permission.permission_code = 'organization.manage') then
    raise exception using errcode = '55000',
      message = '0181: an object this migration relies on differs from the migrations before it: organization.manage (missing, '
        || 'inactive, or held by the lab role)';
  end if;
  if (select string_agg(constraint_row.conname || ':' || md5(pg_get_constraintdef(constraint_row.oid)), ','
                        order by constraint_row.conname)
        from pg_constraint constraint_row
       where constraint_row.conrelid = 'lab.result_verifications'::regclass)
     is distinct from 'result_verifications_facility_id_verified_by_idempotency_ke_key:a145a786c04d42a06ea46c59d786b722,'
       || 'result_verifications_id_result_id_result_version_patient_id_key:56764dd9766e1f7f6668086d55526fd8,'
       || 'result_verifications_method_check:86d00ba21d6dc855f50a1dc83bb8d87c,'
       || 'result_verifications_pkey:4c6419b3704337bbfe50f018842a9ad3,'
       || 'result_verifications_reason_check:d7a1564d4b6c5337e9ec34f86c3cb560,'
       || 'result_verifications_request_sha256_check:eff6e2f4f45ba4b3a68bc0bdb9927a6a,'
       || 'result_verifications_result_id_execution_id_patient_id_fac_fkey:f797d292f738214c7556524f8e5dd536,'
       || 'result_verifications_result_id_result_version_key:4c430513ea39a58cfa5355fa78742aba,'
       || 'result_verifications_result_version_check:c2b2ccfdc6631e490605b7f5b45015e6,'
       || 'result_verifications_verified_by_membership_id_facility_id_fkey:28abb36e2a0ed34de01a8e9032f98172' then
    raise exception using errcode = '55000',
      message = '0181: an object this migration relies on differs from the migrations before it: the constraints of '
        || 'lab.result_verifications';
  end if;
end
$$;

-- The state before, for the post-checks, under the locks: the governance
-- function's owner and ACL, and every existing table's row-level security,
-- FORCE and policies (their stored form; nothing is printed, so no table is
-- opened). The object id is kept beside the name: the post-check finds each
-- object by it, since a lookup by name needs USAGE on the object's schema,
-- which the applier may lack on a schema of another owner's.
create temporary table lab_one_person_0181_before on commit drop as
  select 'function'::text as kind, proc.oid as id, proc.oid::regprocedure::text as name,
         proc.proowner::text || ' ' || coalesce(proc.proacl::text, '') as state
    from pg_proc proc where proc.oid = 'lab.validate_result_governance()'::regprocedure
  union all
  select 'table', class_row.oid, class_row.oid::regclass::text,
         class_row.relrowsecurity::text || ' ' || class_row.relforcerowsecurity::text || ' '
         || coalesce((select md5(string_agg(policy_row.polname || ':' || policy_row.polcmd::text || ':'
                                   || policy_row.polpermissive::text || ':' || policy_row.polroles::text || ':'
                                   || coalesce(policy_row.polqual::text, '') || ':'
                                   || coalesce(policy_row.polwithcheck::text, ''),
                                   ',' order by policy_row.polname))
                        from pg_policy policy_row where policy_row.polrelid = class_row.oid), '')
    from pg_class class_row join pg_namespace namespace on namespace.oid = class_row.relnamespace
   where class_row.relkind in ('r', 'p')
     and namespace.nspname not in ('pg_catalog', 'information_schema', 'pg_toast')
     and namespace.nspname not like 'pg_temp%';

-- 2a. Every switch of One-person lab (append-only; the newest row of a
-- facility decides, through identity.facility_lab_check_current). The
-- account is checked by the member key (no foreign key to auth.accounts).
create table identity.facility_lab_check_settings (
  id uuid primary key default gen_random_uuid(),
  facility_id uuid not null,
  organization_id uuid not null,
  one_person boolean not null,
  reason text not null check (reason = btrim(reason, U&' \0009\000A\000B\000C\000D\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000\FEFF')
    and length(reason) between 10 and 500),
  set_by_account_id uuid not null,
  set_by_membership_id uuid not null,
  set_at timestamptz not null default clock_timestamp(),
  correlation_id text not null check (length(correlation_id) between 8 and 128),
  constraint facility_lab_check_settings_facility_fk foreign key (facility_id, organization_id)
    references identity.facilities(id, organization_id) on delete restrict,
  constraint facility_lab_check_settings_member_fk foreign key (set_by_membership_id, facility_id, set_by_account_id)
    references identity.staff_facility_memberships(id, facility_id, account_id),
  constraint facility_lab_check_settings_id_facility_key unique (id, facility_id)
);
create index facility_lab_check_settings_facility_idx
  on identity.facility_lab_check_settings (facility_id, set_at desc, id desc);
alter table identity.facility_lab_check_settings enable row level security;
alter table identity.facility_lab_check_settings force row level security;
create policy facility_lab_check_settings_command_read on identity.facility_lab_check_settings
  for select using (true);
create policy facility_lab_check_settings_command_insert on identity.facility_lab_check_settings
  for insert with check (true);
create policy facility_lab_check_settings_command_update on identity.facility_lab_check_settings
  for update using (true) with check (true);
create policy facility_lab_check_settings_command_delete on identity.facility_lab_check_settings
  for delete using (true);
revoke all on identity.facility_lab_check_settings from public;
create trigger facility_lab_check_settings_no_mutation
  before update or delete on identity.facility_lab_check_settings
  for each row execute function platform.reject_mutation();
comment on table identity.facility_lab_check_settings is
  'Owner decision 33.3: each switch of One-person lab by a facility administrator (append-only). Only owner functions read or write it.';

-- 2b. The newest setting of each facility that ever switched. Updated by the
-- setter only; a self-check, and a release by the person who made it, hold it
-- FOR SHARE (see the header). Never deleted.
create table identity.facility_lab_check_current (
  facility_id uuid primary key,
  setting_id uuid not null,
  row_version bigint not null default 1 check (row_version > 0),
  updated_at timestamptz not null default clock_timestamp(),
  constraint facility_lab_check_current_setting_fk foreign key (setting_id, facility_id)
    references identity.facility_lab_check_settings(id, facility_id)
);
alter table identity.facility_lab_check_current enable row level security;
alter table identity.facility_lab_check_current force row level security;
create policy facility_lab_check_current_command_read on identity.facility_lab_check_current
  for select using (true);
create policy facility_lab_check_current_command_insert on identity.facility_lab_check_current
  for insert with check (true);
create policy facility_lab_check_current_command_update on identity.facility_lab_check_current
  for update using (true) with check (true);
create policy facility_lab_check_current_command_delete on identity.facility_lab_check_current
  for delete using (true);
revoke all on identity.facility_lab_check_current from public;
create trigger facility_lab_check_current_no_delete
  before delete on identity.facility_lab_check_current
  for each row execute function platform.reject_mutation();
comment on table identity.facility_lab_check_current is
  'Owner decision 33.3: the newest One-person lab setting of a facility. Only owner functions read or write it.';

-- The tables belong to the owner of schema identity (a no-op when the applier
-- is that owner).
do $$
declare
  owner_name text := (select pg_get_userbyid(namespace.nspowner) from pg_namespace namespace
                       where namespace.nspname = 'identity');
begin
  if (select pg_get_userbyid(class_row.relowner) from pg_class class_row
       where class_row.oid = 'identity.facility_lab_check_settings'::regclass) <> owner_name then
    execute format('alter table identity.facility_lab_check_settings owner to %I', owner_name);
    execute format('alter table identity.facility_lab_check_current owner to %I', owner_name);
  end if;
end
$$;

-- 2c. lab.result_verifications: the explicit self-check and the setting in
-- force. Existing rows are false/null (the CHECK's heap scan proves it).
-- The foreign key's check is one query on the table, planned with its
-- policies under FORCE row-level security (a superuser applier's plan has
-- none). Their estimated cost passes jit_above_cost (100,000) from about
-- 1,700 rows, and the JIT compile then took about 0.85 s of the hold with
-- 20,000 rows and a NOSUPERUSER NOBYPASSRLS owner (the query itself 2 ms).
-- So JIT is off for this one statement, and the runner's setting is
-- restored after it.
do $$
begin
  perform set_config('lab_one_person_0181.jit', current_setting('jit'), true);
  perform set_config('jit', 'off', true);
end
$$;
alter table lab.result_verifications
  add column self_check boolean not null default false,
  add column one_person_setting_id uuid,
  add constraint result_verifications_one_person_setting_fk foreign key (one_person_setting_id, facility_id)
    references identity.facility_lab_check_settings(id, facility_id),
  add constraint result_verifications_self_check_ck check (
    self_check = (one_person_setting_id is not null)
    and (not self_check or length(btrim(reason, U&' \0009\000A\000B\000C\000D\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000\FEFF')) between 10 and 500));
do $$
begin
  perform set_config('jit', current_setting('lab_one_person_0181.jit'), true);
end
$$;
comment on column lab.result_verifications.self_check is
  'Owner decision 33.3: the person who entered this version checked it themselves, in a One-person lab, with the typed reason in reason.';
comment on column lab.result_verifications.one_person_setting_id is
  'Owner decision 33.3: the One-person lab setting in force for a self-check (set by the database, never by the client).';

-- 2d. The facility administrator switches One-person lab for the session
-- facility: the target state; one setter at a time per facility; a repeat
-- writes nothing (FACILITY_SETTING_UNCHANGED).
create function identity.set_facility_one_person_lab(requested_enabled boolean, requested_reason text)
returns table (enabled boolean, changed_at timestamptz, setting_id uuid)
language plpgsql volatile security definer
set search_path = pg_catalog, identity, auth, audit, platform, pg_temp
as $$
declare
  actor_subject text := platform.current_actor_subject();
  actor_account uuid := auth.account_id_for_subject(platform.current_actor_subject());
  actor_membership uuid := platform.current_membership_id();
  actor_facility uuid := platform.current_facility_id();
  reason text := btrim(coalesce(requested_reason, ''), U&' \0009\000A\000B\000C\000D\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000\FEFF');
  facility_row identity.facilities%rowtype;
  current_row identity.facility_lab_check_current%rowtype;
  previous boolean := false;
  inserted identity.facility_lab_check_settings%rowtype;
begin
  if actor_account is null
     or actor_membership is null
     or actor_facility is null
     or platform.current_correlation_id() is null
     or platform.current_purpose_of_use() is distinct from 'healthcare-operations'
     or not identity.has_active_membership(actor_subject, actor_membership, actor_facility)
     or not auth.membership_has_permission(actor_subject, actor_membership, actor_facility, 'organization.manage') then
    raise exception using errcode = '42501', message = 'FACILITY_SETTING_PERMISSION_DENIED';
  end if;
  if requested_enabled is null then
    raise exception using errcode = '22023', message = 'FACILITY_SETTING_INVALID';
  end if;
  if length(reason) not between 10 and 500 then
    raise exception using errcode = '22023', message = 'FACILITY_SETTING_REASON_INVALID';
  end if;
  select facility.* into facility_row from identity.facilities facility where facility.id = actor_facility;
  -- One setter at a time per facility (the first switch inserts the current
  -- row); under READ COMMITTED the reads below see the previous setter.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('one-person-lab:' || actor_facility::text, 0));
  -- Waits for any open self-check of this facility, and any open release by
  -- the person who made one (each holds the row FOR SHARE).
  select current_state.* into current_row from identity.facility_lab_check_current current_state
   where current_state.facility_id = actor_facility
   for update;
  if current_row.facility_id is not null then
    select setting.one_person into previous from identity.facility_lab_check_settings setting
     where setting.id = current_row.setting_id and setting.facility_id = actor_facility;
  end if;
  if previous = requested_enabled then
    raise exception using errcode = 'P0001', message = 'FACILITY_SETTING_UNCHANGED';
  end if;
  insert into identity.facility_lab_check_settings as setting (facility_id, organization_id, one_person, reason,
    set_by_account_id, set_by_membership_id, correlation_id)
  values (facility_row.id, facility_row.organization_id, requested_enabled, reason, actor_account, actor_membership,
    platform.current_correlation_id())
  returning setting.* into inserted;
  if current_row.facility_id is null then
    insert into identity.facility_lab_check_current (facility_id, setting_id) values (facility_row.id, inserted.id);
  else
    update identity.facility_lab_check_current current_state
       set setting_id = inserted.id, row_version = current_state.row_version + 1, updated_at = inserted.set_at
     where current_state.facility_id = facility_row.id;
  end if;
  insert into audit.events (
    correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
    organization_id, facility_id, action, outcome, resource_type, resource_id,
    purpose_of_use, reason, provenance, source_system, details
  ) values (
    platform.current_correlation_id(), 'staff', actor_subject, actor_account, actor_membership,
    facility_row.organization_id, facility_row.id,
    case when requested_enabled then 'identity.facility.one-person-lab.on' else 'identity.facility.one-person-lab.off' end,
    'success', 'facility', facility_row.id::text, 'healthcare-operations', reason, 'application', 'identity-api',
    jsonb_build_object('settingId', inserted.id, 'onePersonLab', requested_enabled, 'previous', previous)
  );
  return query select inserted.one_person, inserted.set_at, inserted.id;
end;
$$;

-- 2e. The facility administrator reads the switch of the session facility.
-- Who switched it is named as records name staff (0173, rename B): the
-- registered name, or "<display name> (registered as <registered name>)".
create function identity.facility_one_person_lab_state()
returns table (enabled boolean, changed_at timestamptz, changed_by_name text, reason text)
language plpgsql stable security definer
set search_path = pg_catalog, identity, auth, audit, platform, pg_temp
as $$
declare
  actor_subject text := platform.current_actor_subject();
  actor_membership uuid := platform.current_membership_id();
  actor_facility uuid := platform.current_facility_id();
begin
  if auth.account_id_for_subject(platform.current_actor_subject()) is null
     or actor_membership is null
     or actor_facility is null
     or platform.current_correlation_id() is null
     or platform.current_purpose_of_use() is distinct from 'healthcare-operations'
     or not identity.has_active_membership(actor_subject, actor_membership, actor_facility)
     or not auth.membership_has_permission(actor_subject, actor_membership, actor_facility, 'organization.manage') then
    raise exception using errcode = '42501', message = 'FACILITY_SETTING_PERMISSION_DENIED';
  end if;
  return query
    select coalesce(setting.one_person, false), setting.set_at,
           case when setting.id is null then null
                else identity.staff_record_name(account.display_name, staff.full_name) end,
           setting.reason
      from (select 1) single_row
      left join identity.facility_lab_check_current current_state on current_state.facility_id = actor_facility
      left join identity.facility_lab_check_settings setting
        on setting.id = current_state.setting_id and setting.facility_id = current_state.facility_id
      left join identity.staff_facility_memberships membership on membership.id = setting.set_by_membership_id
      left join identity.staff staff on staff.id = membership.staff_id
      left join auth.accounts account on account.id = setting.set_by_account_id;
end;
$$;

-- 2f. The Lab API reads its own facility's switch. One boolean about the
-- caller's own facility; false without an active membership there.
create function lab.one_person_lab_enabled()
returns boolean
language sql stable security definer
set search_path = pg_catalog, identity, platform, pg_temp
as $$
  select coalesce((
    select setting.one_person
      from identity.facility_lab_check_current current_state
      join identity.facility_lab_check_settings setting
        on setting.id = current_state.setting_id and setting.facility_id = current_state.facility_id
     where current_state.facility_id = platform.current_facility_id()
       and platform.current_actor_subject() is not null
       and platform.current_membership_id() is not null
       and identity.has_active_membership(platform.current_actor_subject(), platform.current_membership_id(),
         platform.current_facility_id())), false)
$$;

do $$
declare
  owner_name text := (select pg_get_userbyid(namespace.nspowner) from pg_namespace namespace
                       where namespace.nspname = 'identity');
begin
  if (select pg_get_userbyid(proc.proowner) from pg_proc proc
       where proc.oid = 'identity.set_facility_one_person_lab(boolean,text)'::regprocedure) <> owner_name then
    execute format('alter function identity.set_facility_one_person_lab(boolean,text) owner to %I', owner_name);
    execute format('alter function identity.facility_one_person_lab_state() owner to %I', owner_name);
    execute format('alter function lab.one_person_lab_enabled() owner to %I', owner_name);
  end if;
end
$$;

-- 2g. Result governance. Two parts change (see the header, 6): the
-- verification branch after the actor check, and the end of the release
-- branch, after 0077's own refusals; everything else is 0077's text.
create or replace function lab.validate_result_governance()
returns trigger language plpgsql security definer
set search_path = lab, platform, pg_temp as $$
declare head lab.results%rowtype; rev lab.result_revisions%rowtype; verifier uuid;
  session_facility uuid := platform.current_facility_id();
  actor_account uuid := platform.current_account_id();
  actor_membership uuid := platform.current_membership_id();
  one_person_setting uuid;
  one_person_on boolean;
  verifier_self_check boolean;
begin
  select * into head from lab.results where id=new.result_id;
  select * into rev from lab.result_revisions where result_id=new.result_id and version=new.result_version;
  if head.id is null or rev.id is null or session_facility is null
     or head.execution_id is distinct from new.execution_id
     or head.patient_id is distinct from new.patient_id
     or head.facility_id is distinct from new.facility_id
     or head.current_version is distinct from new.result_version
     or new.facility_id is distinct from session_facility then
    raise exception using errcode='23514',message='Governance command must bind the exact current result version';
  end if;
  if tg_table_name='result_verifications' then
    if actor_account is null or actor_membership is null
       or new.verified_by is distinct from actor_account
       or new.verified_by_membership_id is distinct from actor_membership then
      raise exception using errcode='42501',message='Verifier must match authenticated database context';
    end if;
    if exists(select 1 from lab.result_invalidations i where i.result_id=new.result_id and i.result_version=new.result_version) then
      raise exception using errcode='23514',message='Result verifier must be independent and result must be eligible';
    end if;
    if rev.entered_by is not distinct from new.verified_by then
      -- The same person (owner decision 33.3): only an explicit self-check in
      -- a One-person lab. The facility's current setting is held FOR SHARE
      -- until commit, so a switch-off waits for this check, and a snapshot
      -- older than a committed switch-off fails 40001 here.
      select current_state.setting_id, setting.one_person into one_person_setting, one_person_on
        from identity.facility_lab_check_current current_state
        join identity.facility_lab_check_settings setting
          on setting.id = current_state.setting_id and setting.facility_id = current_state.facility_id
       where current_state.facility_id = new.facility_id
         for share of current_state;
      if not coalesce(new.self_check, false) then
        -- No self-check asked (a Lab API that does not know it never asks):
        -- the independence refusal, word for word, and with the switch on
        -- the code a Lab API that knows it answers in its DETAIL.
        if coalesce(one_person_on, false) then
          raise exception using errcode='23514',message='Result verifier must be independent and result must be eligible',
            detail='LAB_RESULT_SELF_CHECK_REASON_REQUIRED';
        end if;
        raise exception using errcode='23514',message='Result verifier must be independent and result must be eligible';
      end if;
      if not coalesce(one_person_on, false) then
        raise exception using errcode='23514',message='LAB_RESULT_SECOND_CHECK_REQUIRED';
      end if;
      if new.reason is null
         or pg_catalog.length(pg_catalog.btrim(new.reason, U&' \0009\000A\000B\000C\000D\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000\FEFF')) not between 10 and 500 then
        raise exception using errcode='22023',message='LAB_RESULT_SELF_CHECK_REASON_INVALID';
      end if;
      new.one_person_setting_id := one_person_setting;
    else
      if coalesce(new.self_check, false) then
        raise exception using errcode='23514',message='LAB_RESULT_SELF_CHECK_NOT_YOURS';
      end if;
      new.one_person_setting_id := null;
    end if;
  elsif tg_table_name='result_releases' then
    if actor_account is null or actor_membership is null
       or new.released_by is distinct from actor_account
       or new.released_by_membership_id is distinct from actor_membership then
      raise exception using errcode='42501',message='Release actor must match authenticated database context';
    end if;
    select verified_by, self_check into verifier, verifier_self_check from lab.result_verifications
     where id=new.verification_id and result_id=new.result_id and result_version=new.result_version;
    if verifier is null
       or exists(select 1 from lab.result_invalidations i where i.result_id=new.result_id and i.result_version=new.result_version) then
      raise exception using errcode='23514',message='Release requires exact valid verification';
    end if;
    if verifier_self_check and new.released_by is not distinct from verifier
       and not exists(select 1 from lab.result_releases r where r.result_id=new.result_id and r.result_version=new.result_version) then
      -- The person who entered and checked this version releases it only while
      -- the facility is a One-person lab; with the switch off anyone else who
      -- may release does (a version is checked once, so refusing them too
      -- would leave the result stuck). The setting is held FOR SHARE until
      -- commit, as above: a switch-off waits for this release, and a snapshot
      -- older than a committed switch-off fails 40001 here. A version already
      -- released keeps the refusal of its unique key.
      select setting.one_person into one_person_on
        from identity.facility_lab_check_current current_state
        join identity.facility_lab_check_settings setting
          on setting.id = current_state.setting_id and setting.facility_id = current_state.facility_id
       where current_state.facility_id = new.facility_id
         for share of current_state;
      if not coalesce(one_person_on, false) then
        raise exception using errcode='23514',message='LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED';
      end if;
    end if;
  else
    if actor_account is null or actor_membership is null
       or new.actor_id is distinct from actor_account
       or new.actor_membership_id is distinct from actor_membership then
      raise exception using errcode='42501',message='Invalidation actor must match authenticated database context';
    end if;
  end if;
  return new;
end
$$;

-- 2h. Grants (here and in runtime-grants.sql). The tables: no runtime role.
revoke all on function identity.set_facility_one_person_lab(boolean,text),
  identity.facility_one_person_lab_state(), lab.one_person_lab_enabled() from public;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'hid_identity_runtime') then
    grant execute on function identity.set_facility_one_person_lab(boolean,text),
      identity.facility_one_person_lab_state() to hid_identity_runtime;
  end if;
  if exists (select 1 from pg_roles where rolname = 'hid_lab_runtime') then
    grant execute on function lab.one_person_lab_enabled() to hid_lab_runtime;
  end if;
end
$$;

-- 2i. The sealed demo's switch (header 7): One-person lab ON at Demo
-- Laboratory only. Owner-only, granted to no role; called below on Amazon RDS
-- and by the suite lab-one-person-demo.
create function identity.demo_one_person_lab_install()
returns jsonb
language plpgsql volatile security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  laboratory constant uuid := '98d00002-0000-4000-8000-000000000002';
  laboratory_organization constant uuid := '98d00001-0000-4000-8000-000000000002';
  staff_account constant uuid := '98d00003-0000-4000-8000-000000000001';
  lab_membership constant uuid := '98d00005-0000-4000-8000-000000000002';
  setting constant uuid := '98d0000b-0000-4000-8000-000000000001';
  demo_reason constant text := 'Demo Laboratory works as a one-person lab for the demo (owner decision, 3 Nov 2026).';
  demo_correlation constant text := '0181-sealed-demo-one-person-lab';
begin
  -- The setter's lock family: one switch of this facility at a time.
  perform pg_advisory_xact_lock(hashtextextended('one-person-lab:' || laboratory::text, 0));
  -- Every id is the sealed demo's as 0098 left it; else nothing is written.
  if not identity.sealed_demo_facility(laboratory)
     or not identity.sealed_demo_account(staff_account)
     or not exists (select 1 from identity.sealed_demo_members member
                     where member.member_kind = 'organization' and member.member_id = laboratory_organization)
     or not exists (select 1 from identity.facilities facility
                     where facility.id = laboratory and facility.organization_id = laboratory_organization
                       and upper(facility.code) = 'DEMO-LABORATORY')
     or not exists (select 1 from identity.staff_facility_memberships membership
                     where membership.id = lab_membership and membership.account_id = staff_account
                       and membership.facility_id = laboratory
                       and membership.organization_id = laboratory_organization) then
    raise exception using errcode = '55000', message = '0181: SEALED_DEMO_LAB_CHECK_NOT_DEMO';
  end if;
  -- Once: any setting of Demo Laboratory (this one, or a later switch by a
  -- tester or the owner) is kept.
  if exists (select 1 from identity.facility_lab_check_settings existing where existing.facility_id = laboratory)
     or exists (select 1 from identity.facility_lab_check_current existing where existing.facility_id = laboratory) then
    return jsonb_build_object('settings', 0);
  end if;
  insert into identity.facility_lab_check_settings (id, facility_id, organization_id, one_person, reason,
    set_by_account_id, set_by_membership_id, correlation_id)
  values (setting, laboratory, laboratory_organization, true, demo_reason, staff_account, lab_membership,
    demo_correlation);
  insert into identity.facility_lab_check_current (facility_id, setting_id) values (laboratory, setting);
  insert into audit.events (correlation_id, actor_type, organization_id, facility_id, action, outcome,
    resource_type, resource_id, reason, provenance, source_system, details)
  values (demo_correlation, 'system', laboratory_organization, laboratory, 'identity.facility.one-person-lab.on',
    'success', 'facility', laboratory::text, demo_reason, 'migration', 'hid-sealed-demo',
    jsonb_build_object('settingId', setting, 'onePersonLab', true, 'previous', false));
  return jsonb_build_object('settings', 1);
end;
$$;
do $$
declare
  owner_name text := (select pg_get_userbyid(namespace.nspowner) from pg_namespace namespace
                       where namespace.nspname = 'identity');
begin
  if (select pg_get_userbyid(proc.proowner) from pg_proc proc
       where proc.oid = 'identity.demo_one_person_lab_install()'::regprocedure) <> owner_name then
    execute format('alter function identity.demo_one_person_lab_install() owner to %I', owner_name);
  end if;
end
$$;
revoke all on function identity.demo_one_person_lab_install() from public;
comment on function identity.demo_one_person_lab_install() is
  '0181: switches One-person lab ON at the sealed demo''s Demo Laboratory only (owner decision, 3 Nov 2026): one setting row, its current row and one migration audit row (actor system, provenance migration, hid-sealed-demo, 0181-sealed-demo-one-person-lab). Demo ids only (55000 otherwise); a second call, or any existing setting of Demo Laboratory, writes nothing.';

-- 3. Post-checks (still under the locks; catalog reads, and the new tables'
-- policies printed, which opens only the new tables).
do $$
declare
  mismatch text;
  owner_oid oid := (select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'identity');
begin
  if (select md5(proc.prosrc) from pg_proc proc where proc.oid = 'lab.validate_result_governance()'::regprocedure)
       is distinct from '8fb4f23d623d06677f25b1904d90696c' then
    mismatch := 'the body of lab.validate_result_governance()';
  end if;
  if mismatch is null and not exists (
       select 1 from pg_proc proc join pg_language language_row on language_row.oid = proc.prolang
        where proc.oid = 'lab.validate_result_governance()'::regprocedure
          and language_row.lanname = 'plpgsql' and proc.prosecdef and not proc.proisstrict
          and proc.provolatile = 'v' and proc.proconfig = '{"search_path=lab, platform, pg_temp"}'::text[]) then
    mismatch := 'the attributes of lab.validate_result_governance()';
  end if;
  if mismatch is null and (select count(*) from pg_trigger trigger_row
       where trigger_row.tgfoid = 'lab.validate_result_governance()'::regprocedure
         and trigger_row.tgenabled = 'O' and not trigger_row.tgisinternal) <> 3 then
    mismatch := 'the three governance triggers';
  end if;
  -- lab.result_verifications: 0021's columns and the two new ones, and
  -- 0021's constraints and the two new ones (each printed definition by
  -- md5; the table is held since section 1).
  if mismatch is null
     and ((select string_agg(attribute.attname || ':' || format_type(attribute.atttypid, attribute.atttypmod)
                             || ':' || attribute.attnotnull || ':'
                             || coalesce(pg_get_expr(default_row.adbin, default_row.adrelid), '-'), ','
                             order by attribute.attnum)
             from pg_attribute attribute
             left join pg_attrdef default_row
               on default_row.adrelid = attribute.attrelid and default_row.adnum = attribute.attnum
            where attribute.attrelid = 'lab.result_verifications'::regclass
              and attribute.attnum > 0 and not attribute.attisdropped)
          is distinct from 'id:uuid:true:gen_random_uuid(),result_id:uuid:true:-,execution_id:uuid:true:-,'
            || 'patient_id:uuid:true:-,facility_id:uuid:true:-,result_version:bigint:true:-,'
            || 'method:text:true:''manual''::text,verified_by:uuid:true:-,verified_by_membership_id:uuid:true:-,'
            || 'verified_at:timestamp with time zone:true:-,reason:text:true:-,idempotency_key:text:true:-,'
            || 'request_sha256:character(64):true:-,correlation_id:text:true:-,self_check:boolean:true:false,'
            || 'one_person_setting_id:uuid:false:-'
          or (select string_agg(constraint_row.conname || ':' || constraint_row.convalidated || ':'
                                || md5(pg_get_constraintdef(constraint_row.oid)), ',' order by constraint_row.conname)
                from pg_constraint constraint_row
               where constraint_row.conrelid = 'lab.result_verifications'::regclass)
             is distinct from 'result_verifications_facility_id_verified_by_idempotency_ke_key:true:a145a786c04d42a06ea46c59d786b722,'
             || 'result_verifications_id_result_id_result_version_patient_id_key:true:56764dd9766e1f7f6668086d55526fd8,'
             || 'result_verifications_method_check:true:86d00ba21d6dc855f50a1dc83bb8d87c,'
             || 'result_verifications_one_person_setting_fk:true:e0d401628f04c63bf3e71d15105c2556,'
             || 'result_verifications_pkey:true:4c6419b3704337bbfe50f018842a9ad3,'
             || 'result_verifications_reason_check:true:d7a1564d4b6c5337e9ec34f86c3cb560,'
             || 'result_verifications_request_sha256_check:true:eff6e2f4f45ba4b3a68bc0bdb9927a6a,'
             || 'result_verifications_result_id_execution_id_patient_id_fac_fkey:true:f797d292f738214c7556524f8e5dd536,'
             || 'result_verifications_result_id_result_version_key:true:4c430513ea39a58cfa5355fa78742aba,'
             || 'result_verifications_result_version_check:true:c2b2ccfdc6631e490605b7f5b45015e6,'
             || 'result_verifications_self_check_ck:true:cd60aafe26ccd603ed8454342716ac88,'
             || 'result_verifications_verified_by_membership_id_facility_id_fkey:true:28abb36e2a0ed34de01a8e9032f98172') then
    mismatch := 'the columns or constraints of lab.result_verifications';
  end if;
  -- The two new triggers in 0152's form (pg_trigger.tgtype: 1 for each row,
  -- 2 before, 4 insert, 8 delete, 16 update): 27 before update or delete for
  -- each row, 11 before delete for each row; platform.reject_mutation(), no
  -- WHEN condition (tgqual), no column list (UPDATE OF: tgattr) and no
  -- arguments, which leave tgtype as it is; enabled 'O'; and no other
  -- trigger on either table.
  if mismatch is null
     and ((select count(*) from pg_trigger trigger_row
            where not trigger_row.tgisinternal and trigger_row.tgenabled = 'O'
              and trigger_row.tgfoid = 'platform.reject_mutation()'::regprocedure
              and trigger_row.tgqual is null and trigger_row.tgattr = ''::int2vector and trigger_row.tgnargs = 0
              and ((trigger_row.tgrelid = 'identity.facility_lab_check_settings'::regclass
                    and trigger_row.tgname = 'facility_lab_check_settings_no_mutation' and trigger_row.tgtype = 27)
                   or (trigger_row.tgrelid = 'identity.facility_lab_check_current'::regclass
                       and trigger_row.tgname = 'facility_lab_check_current_no_delete' and trigger_row.tgtype = 11))) <> 2
          or (select count(*) from pg_trigger trigger_row
               where not trigger_row.tgisinternal
                 and trigger_row.tgrelid in ('identity.facility_lab_check_settings'::regclass,
                                             'identity.facility_lab_check_current'::regclass)) <> 2) then
    mismatch := 'the triggers of the new tables';
  end if;
  -- The eight new policies in the form of ORD-11's 0168, each by name,
  -- command, permissive flag, roles (PUBLIC) and both printed expressions,
  -- written out in full; none restrictive and no other on either table.
  if mismatch is null then
    with expected(relation_name, policy_name, definition) as (values
           ('identity.facility_lab_check_current', 'facility_lab_check_current_command_delete', 'd:true:public:true:-'),
           ('identity.facility_lab_check_current', 'facility_lab_check_current_command_insert', 'a:true:public:-:true'),
           ('identity.facility_lab_check_current', 'facility_lab_check_current_command_read', 'r:true:public:true:-'),
           ('identity.facility_lab_check_current', 'facility_lab_check_current_command_update',
             'w:true:public:true:true'),
           ('identity.facility_lab_check_settings', 'facility_lab_check_settings_command_delete',
             'd:true:public:true:-'),
           ('identity.facility_lab_check_settings', 'facility_lab_check_settings_command_insert',
             'a:true:public:-:true'),
           ('identity.facility_lab_check_settings', 'facility_lab_check_settings_command_read', 'r:true:public:true:-'),
           ('identity.facility_lab_check_settings', 'facility_lab_check_settings_command_update',
             'w:true:public:true:true')),
         present as (
           select case policy_row.polrelid when 'identity.facility_lab_check_current'::regclass
                    then 'identity.facility_lab_check_current' else 'identity.facility_lab_check_settings' end
                    as relation_name,
                  policy_row.polname::text as policy_name,
                  policy_row.polcmd::text || ':' || policy_row.polpermissive::text || ':'
                  || case when policy_row.polroles = array[0::oid] then 'public'
                          when policy_row.polroles = array[owner_oid] then 'owner'
                          else policy_row.polroles::text end || ':'
                  || coalesce(pg_get_expr(policy_row.polqual, policy_row.polrelid), '-') || ':'
                  || coalesce(pg_get_expr(policy_row.polwithcheck, policy_row.polrelid), '-') as definition
             from pg_policy policy_row
            where policy_row.polrelid in ('identity.facility_lab_check_settings'::regclass,
                    'identity.facility_lab_check_current'::regclass)),
         differing as (
           select coalesce(expected.relation_name, present.relation_name) || '.'
                  || coalesce(expected.policy_name, present.policy_name) as what
             from expected full join present
               on present.relation_name = expected.relation_name and present.policy_name = expected.policy_name
            where expected.definition is distinct from present.definition)
    select 'the policies of the new tables: ' || string_agg(differing.what, ', ' order by differing.what)
      into mismatch from differing;
  end if;
  -- The governance function's owner and ACL, and every table that existed
  -- before: row-level security, FORCE and policies unchanged.
  if mismatch is null then
    select string_agg(before_row.kind || ' ' || before_row.name, ', ') into mismatch
      from lab_one_person_0181_before before_row
     where before_row.state is distinct from (
       case before_row.kind
         when 'function' then (select proc.proowner::text || ' ' || coalesce(proc.proacl::text, '') from pg_proc proc
                                where proc.oid = before_row.id)
         else (select class_row.relrowsecurity::text || ' ' || class_row.relforcerowsecurity::text || ' '
                 || coalesce((select md5(string_agg(policy_row.polname || ':' || policy_row.polcmd::text || ':'
                                   || policy_row.polpermissive::text || ':' || policy_row.polroles::text || ':'
                                   || coalesce(policy_row.polqual::text, '') || ':'
                                   || coalesce(policy_row.polwithcheck::text, ''),
                                   ',' order by policy_row.polname))
                                from pg_policy policy_row where policy_row.polrelid = class_row.oid), '')
                 from pg_class class_row where class_row.oid = before_row.id)
       end);
    if mismatch is not null then mismatch := 'changed: ' || mismatch; end if;
  end if;
  -- The new objects: the identity owner's; tables granted to no one;
  -- functions SECURITY DEFINER with their search paths and EXECUTE only for
  -- their runtime (and the owner). A function's NULL ACL is the default one
  -- (PUBLIC EXECUTE), so it is read as acldefault and fails.
  if mismatch is null and exists (
       select 1 from pg_class class_row
        where class_row.oid in ('identity.facility_lab_check_settings'::regclass,
                                'identity.facility_lab_check_current'::regclass)
          and (class_row.relowner <> owner_oid or not class_row.relrowsecurity or not class_row.relforcerowsecurity
               or exists (select 1 from aclexplode(class_row.relacl) acl where acl.grantee <> class_row.relowner))) then
    mismatch := 'the owner, row-level security or privileges of a new table';
  end if;
  if mismatch is null and (select count(*) from pg_proc proc
       where proc.proowner = owner_oid and proc.prosecdef and not proc.proisstrict
         and ((proc.oid = 'identity.set_facility_one_person_lab(boolean,text)'::regprocedure and proc.provolatile = 'v'
               and proc.proconfig = '{"search_path=pg_catalog, identity, auth, audit, platform, pg_temp"}'::text[])
           or (proc.oid = 'identity.facility_one_person_lab_state()'::regprocedure and proc.provolatile = 's'
               and proc.proconfig = '{"search_path=pg_catalog, identity, auth, audit, platform, pg_temp"}'::text[])
           or (proc.oid = 'lab.one_person_lab_enabled()'::regprocedure and proc.provolatile = 's'
               and proc.proconfig = '{"search_path=pg_catalog, identity, platform, pg_temp"}'::text[]))
         and not exists (select 1 from aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                          where acl.grantee <> proc.proowner
                            and acl.grantee not in (select role_row.oid from pg_roles role_row
                              where role_row.rolname = case when proc.proname = 'one_person_lab_enabled'
                                then 'hid_lab_runtime' else 'hid_identity_runtime' end))) <> 3 then
    mismatch := 'the owner, attributes or EXECUTE of a new function';
  end if;
  if mismatch is null and not exists (
       select 1 from pg_proc proc
        where proc.oid = 'identity.demo_one_person_lab_install()'::regprocedure
          and proc.proowner = owner_oid and proc.prosecdef and proc.provolatile = 'v'
          and proc.proconfig = '{"search_path=pg_catalog, pg_temp"}'::text[]
          and not exists (select 1 from aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                           where acl.grantee <> proc.proowner)) then
    mismatch := 'the owner, attributes or EXECUTE of identity.demo_one_person_lab_install()';
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000', message = format('0181: post-check failed: %s', mismatch);
  end if;
end;
$$;

-- 4. The demo seed (header 7), on Amazon RDS only, where 0098 seeded the
-- sealed demo. A refusal raises 55000 and the release stops with nothing
-- applied.
do $$
declare summary jsonb;
begin
  if exists (select 1 from pg_catalog.pg_roles where rolname = 'rds_superuser') then
    summary := identity.demo_one_person_lab_install();
    raise notice '0181: One-person lab at Demo Laboratory: %', summary::text;
  else
    raise notice '0181: not an Amazon RDS database; One-person lab is not switched on at Demo Laboratory (the function is installed)';
  end if;
end
$$;
