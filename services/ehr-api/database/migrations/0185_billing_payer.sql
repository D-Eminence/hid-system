-- 0185 Billing 2c, the payer: a bill names who pays it, the patient (as
-- every bill does today), the referring facility or an HMO (lane D, Ola).
-- Built on the owner's answers of 4 December 2026 (#258 7425928204, answer
-- 1: "Yes cause its mostly likely to be bill separate, we must make room for
-- both": the performing lab bills the patient separately, and the payer can
-- also be the referring hospital or an HMO; answer 2: "Per test"; answer 6,
-- the referral-open rule, is 0186's), the coordinator's notes there ("New
-- for 2c: a payer (the patient, or the referring facility or an HMO).
-- Propose the smallest model change"), Ola's re-sizing (7426134847, item 4,
-- "0188, the payer") and the coordinator's go of 7 December 2026
-- (7480712086: "Billing 0186-0192: go, in your order"). Written on
-- staging-novu-ci-20261005 at d4879bb9 (0001-0169 live after release J-3's
-- deploy); 0183 and 0184 (#419, #420) come before it in Ola's order. 0183
-- touches nothing 0185 reads or replaces. 0184 must be applied first: it pins
-- commercial.bill_create at 0159's body and refuses any other function that
-- names billing.bill.create, and 0185 replaces bill_create and adds a payer
-- command that names the code, so 0184 run after 0185 refuses, nothing
-- applied. 0184's suite, which runs 0184 as written, therefore puts 0185's
-- two bodies back as 0159 made them and drops its two functions first (this
-- branch carries #419 and #420 merged, so its build is the release order,
-- 0183, 0184, 0185, as staging's will be once both land). It was booked
-- as 0188 (#258); in the one billing release 0186-0189 became 0183-0186
-- (quotes keep the old numbers). No body this file makes, replaces or pins
-- names a migration number, so renumbering leaves every md5. The declaration
-- is signed separately.
--
-- THE MODEL (the smallest change, as asked). BILL-1 already models HMOs: each
-- facility keeps its own list in commercial.facility_hmos (0158: Payment
-- setup's "HMOs", id, name, active), HMO prices hang on it
-- (commercial.catalogue_item_prices.hmo_id) and so does HMO cover
-- (commercial.hmo_covers.hmo_id, 0159). So the HMO payer is that entity, not
-- free text: payer_hmo_id names one of the bill's own facility's HMOs (a
-- foreign key on (payer_hmo_id, facility_id), so it can never be another
-- facility's), and its name is read from the list, never copied. Only the
-- member's reference with that HMO (the enrolment or authorisation number
-- the patient brings) is text, short and bounded. Ola's sizing proposed
-- payer_hmo_name and payer_hmo_reference as text "with no HMO registry";
-- the registry exists per facility, so the name column is not needed and
-- an HMO is named the same way on the price list, the cover and the payer.
--
-- WHAT IT DOES (nothing else)
-- P1 commercial.bills, one ALTER TABLE (step 2):
--    payer_kind text not null default 'patient': 'patient',
--      'referring_facility' or 'hmo'. The default is a constant, so
--      PostgreSQL stores it once in the catalogue (pg_attribute.attmissingval)
--      and rewrites no row: every existing bill reads 'patient', and the
--      table keeps its file (step 5 checks pg_relation_filenode);
--    payer_facility_id uuid, a foreign key to identity.facilities (id), on
--      delete restrict (bills_payer_facility_fk);
--    payer_hmo_id uuid, a foreign key with the bill's facility_id to
--      commercial.facility_hmos (id, facility_id), on delete restrict
--      (bills_payer_hmo_fk);
--    payer_hmo_reference text;
--    bills_payer_ck, the CHECK that ties the columns to the kind: patient has
--      none of the three; referring_facility has a facility, never the bill's
--      own, and no HMO; hmo has an HMO and a reference (trimmed, 3-60
--      characters) and no facility. Any other kind fails it.
--    No index: the two keys are never deleted from (facilities and HMOs are
--    deactivated, not deleted), and nothing searches bills by payer yet.
-- P2 commercial.bill_payer_put(requested_bill uuid, requested_payer jsonb,
--    member_value uuid, merging boolean) returns void, the owner's helper
--    (no runtime may execute it, as 0159's bill_defer_put): sets the payer
--    of a bill its caller holds locked. The payer as the request names it:
--    {"kind": "patient"}; {"kind": "referring_facility"}, with an optional
--    "facilityId" that must match; {"kind": "hmo", "hmoId": ..., "reference":
--    ...}; any other key or shape is HB400 VALIDATION_FAILED (field payer).
--    The referring facility is never chosen from a list: it is the ordering
--    facility of the route (ehr.order_routes, 0086) of the bill's live lab
--    lines, the route that sent the test here (its receiving facility is the
--    bill's). A bill with no such line, or lines from two referrers, is
--    refused HB409 PAYER_NOT_REFERRED. Until 0186 bills referred tests
--    (hook_lab_work_item returns early on order_route_id, 0162), no bill has
--    such a line, so the referring facility is refused everywhere; it opens
--    with 0186, which needs no change here. The HMO must be one of the bill's
--    facility's active HMOs, else HB404 HMO_NOT_FOUND. A reference with
--    fewer than three letters or digits (white space, tabs, line breaks and
--    characters nobody sees do not count) is HB400 VALIDATION_FAILED as well.
--    A void bill (voided, or with every line taken off): HB409
--    BILL_VOID. The same payer again writes nothing. Called with merging
--    (bill_create adding lines to a visit's open bill), any other payer is
--    HB409 PAYER_DIFFERS: that bill keeps its payer, which only P3 changes.
--    Otherwise, once any payment (any method, a waiver too, any status, a
--    voided one too) is on the bill: HB409 PAYER_LOCKED ("can change only
--    while nothing is paid";
--    every payment prints a receipt, which names the payer, and a voided
--    one's was printed). An HMO cover, live or cancelled, does not lock it:
--    a cover is the HMO's approval, not money paid, and prints no receipt, so
--    a cashier may record the HMO's approval first and then name that HMO as
--    payer. Every payment is written by a function that updates the bill's
--    row in its transaction (its totals, under FOR UPDATE: 0159 T1), and the
--    caller holds that row locked, so none can be in flight. It writes the
--    four columns, row_version + 1 and updated_at, and one audit row,
--    commercial.bill.payer-set, resource bill (from and to kinds, the payer
--    facility's and HMO's ids; never the reference), through 0158's
--    commercial.audit. No bill event: commercial.bill_events.kind has no
--    payer kind, and widening its CHECK is a second table change this file
--    does not make (a question for Ola).
--    plpgsql, VOLATILE, not SECURITY DEFINER (it runs inside the two
--    definers below, as the owner of schema commercial), search_path
--    pg_catalog, pg_temp, owned by that owner.
-- P3 commercial.bill_payer_set(requested_bill uuid, requested jsonb,
--    expected_version bigint, requested_key text, requested_sha256 text)
--    returns jsonb, for POST /commercial/bills/:billId/payer: the caller
--    holds billing.bill.create at the session facility (commercial.caller,
--    as for making a bill: the front desk, cashiers, pharmacists, billing
--    officers, and the lab after 0184), the idempotency key replays
--    (command bill.payer-set), the bill is this facility's and locked
--    (commercial.bill_lock: HB404 BILL_NOT_FOUND, HB412 VERSION_CONFLICT),
--    then P2; it answers the bill (commercial.bill_json). SECURITY DEFINER,
--    EXECUTE for hid_ehr_runtime and hid_schema_test_runtime (each where it
--    exists, as 0159 grants; and in runtime-grants.sql), revoked from PUBLIC.
-- P4 commercial.bill_json(uuid) (0159) answers "payer": {"kind": ...,
--    "facility": {"id", "name"} or null, "hmo": {"id", "name", "reference"}
--    or null}, before "handedOverAt". Every bill answer is bill_json: the
--    bill read and list, every bill command, a counter sale (0161) and the
--    receipt (0160's commercial.receipt answers "bill": bill_json), so the
--    receipt names the payer with no change to it. The payer facility's name
--    is staff data at the billing facility (Ola's privacy call); it is read
--    from identity.facilities, which has no row security.
-- P5 commercial.bill_create(jsonb, text, text) (0159) takes an optional
--    "payer" in the same shape: after its lines, P2 sets it on a new bill
--    (so a payer that is refused refuses the whole request, nothing made).
--    With no payer, or null, the bill's payer is the patient (the default),
--    as today. Lines that join a visit's open bill (merged: true) never
--    change its payer: P2 runs with merging, so the same payer goes on and
--    any other is HB409 PAYER_DIFFERS, nothing added (the whole request
--    fails); POST .../payer is the one way to change it.
-- P4 and P5 are made as 0157 makes its role functions and 0183 its two
-- bodies: each body is recreated from its current definition
-- (pg_get_functiondef) with one insertion and nothing else, each md5 pinned
-- before and after. CREATE OR REPLACE keeps each function's owner and ACL
-- (bill_create's EXECUTE for hid_ehr_runtime and hid_schema_test_runtime;
-- bill_json the owner's alone), and the definition restates its language,
-- volatility, SECURITY DEFINER (bill_create only) and search_path.
-- Payments, receipts (their numbers and shape, but for the bill's payer),
-- totals, hooks, pay-before and every other function, table, row, policy,
-- trigger, role and code are unchanged; step 5 compares the whole of schema
-- commercial but for P1-P5 before and after. No row is written: no audit
-- row at apply (0136's form writes them for role and code changes), and no
-- bill (step 5 reads pg_stat_xact_user_tables).
--
-- Locks, taken first (step 0), NOWAIT, in one attempt: ACCESS EXCLUSIVE on
-- commercial.bills (ALTER TABLE ADD COLUMN takes it); SHARE ROW EXCLUSIVE on
-- identity.facilities and commercial.facility_hmos (adding a foreign key
-- takes it on the referenced table); ACCESS SHARE on commercial.bill_lines,
-- commercial.payments, commercial.hmo_covers, identity.patients and
-- ehr.visit_queue, the other tables bill_json (language sql, so making it
-- parses its body) and bill_create (it declares ehr.visit_queue%ROWTYPE)
-- open when they are made. P2 and P3 declare no %ROWTYPE, %TYPE or
-- table-typed variable, so making them opens no table. A missing table is
-- refused before the attempt ("0185: 0158 and 0159 must be applied first").
-- A busy table fails the attempt at once and its subtransaction gives back
-- what it took. The attempt is made 50 times, 100 ms apart (about 5
-- seconds), then 55P03 "0185: ... stayed busy for 5 seconds; nothing
-- applied; run the release again at a quieter time". When this transaction
-- already holds an earlier migration's locks that stop other sessions (the
-- runner's dry run of every pending file), one attempt and no sleep: 55P03
-- "0185: ... so it does not wait; nothing applied; ...". Both are the
-- runner's busy refusal, so a dry run rolls back and tries again
-- (dry-run-attempts.mjs). ACCESS EXCLUSIVE conflicts with every lock, so
-- commercial.bills is busy while any other transaction that has read or
-- written a bill is still open: an open transaction that read one bill
-- holds the file off until it ends, and then the file holds every billing
-- command off for its own few milliseconds.
-- What waits while 0185 holds its locks: everything that reads or writes
-- commercial.bills: every billing route (bills, payments, receipts, the
-- outstanding and HMO lists, end of day where it reads bills), pharmacy-api's
-- counter sales and its work list's bill badges, and 0162's hooks, which
-- write bills from check-in, triage 1-2, a pharmacy acceptance, a lab work
-- item, a dispensing or reversal and a specimen at a facility with payment
-- settings (so those clinical writes wait for the hold, milliseconds, and
-- never fail for it); writes to identity.facilities and
-- commercial.facility_hmos (facility changes, Payment setup's save); and DDL
-- on the five tables read. Every other read and write goes on.
-- Measured on throwaway PostgreSQL 16 with 0001-0169, 0183 and 0184 applied
-- (the state it ships on; fictional data), ten runs with a superuser applier
-- and ten with a NOSUPERUSER NOBYPASSRLS applier, each on a fresh copy: the
-- whole file, from its first statement to commit (the hold is that less the
-- moment before the lock attempt), took 29.1-31.0 ms and 29.2-33.5 ms. On
-- copies with 5,000 bills (fictional; ten and five runs), 30.4-38.8 ms (one
-- run over 32 ms) and 30.4-36.0 ms (the CHECK and the two keys are validated
-- by one read of the table), and the table kept its file every time. Behind another
-- session's open transaction that had read a bill, the file stopped with the
-- 5-second refusal after 4.96-4.97 s (both kinds), and with an earlier lock
-- held in its own transaction at once (2 ms), nothing applied. With
-- 0185's transaction open, a read of commercial.bills, a write of
-- identity.facilities or commercial.facility_hmos and ACCESS EXCLUSIVE on
-- commercial.bill_lines waited (55P03 under a 200 ms lock_timeout); reads of
-- identity.facilities and commercial.facility_hmos, ROW EXCLUSIVE on the
-- five tables read, and ACCESS EXCLUSIVE on auth.account_roles,
-- identity.organizations, commercial.till_days and
-- commercial.payment_settings were granted at once. pg_locks before commit
-- (both applier kinds alike), on tables: ACCESS EXCLUSIVE on commercial.bills
-- (with ACCESS SHARE and SHARE ROW EXCLUSIVE on it too, inside that lock, and
-- its indexes at ACCESS SHARE); SHARE ROW EXCLUSIVE on identity.facilities
-- and commercial.facility_hmos (with ROW SHARE and ACCESS SHARE, and their
-- indexes at ACCESS SHARE, from validating the keys); ACCESS SHARE on
-- commercial.bill_lines, commercial.payments, commercial.hmo_covers,
-- identity.patients and ehr.visit_queue; nothing else outside the system
-- catalogue (pg_proc's TOAST table, for the long bodies, at ROW EXCLUSIVE).
-- On other objects: ACCESS SHARE on schema commercial, on plpgsql, on the two
-- runtime roles granted (where they exist) and, with a NOSUPERUSER applier,
-- on the applier's own role (the grantor), SHARE UPDATE EXCLUSIVE on the two
-- new functions (their comments), ACCESS SHARE on the two new foreign keys,
-- ACCESS EXCLUSIVE on the two comparison helpers (dropped at the end) and a
-- lock on this session's own temporary schema; none on bill_json or
-- bill_create, so their calls in flight finish with the bodies they started
-- with.
--
-- Old services on this schema: every service calls the same functions with
-- the same signatures. Bill answers gain "payer" (every bill reads
-- {"kind": "patient", "facility": null, "hmo": null} until someone names
-- another payer); ehr-api passes bill_json through, pharmacy-api passes the
-- counter sale's bill through (and its work list's badges are
-- commercial.work_item_bills, unchanged), and lab-api does not call
-- billing. An old ehr-api image has no payer route (404), but its POST
-- /commercial/bills passes a "payer" on, so a new bill can name one through it
-- too; it answers 503 to the refusals it does not know (PAYER_NOT_REFERRED,
-- PAYER_LOCKED, PAYER_DIFFERS, and 0186's REFERRAL_CLOSED and
-- WORK_ITEM_ALREADY_BILLED). The new image's POST .../payer on a schema
-- without 0185 answers 503 BILLING_UNAVAILABLE (the function is missing), and
-- its POST /commercial/bills with a payer is refused 503 before the bill is
-- made (the image checks for commercial.bill_payer_set in the same
-- transaction), so a payer is never silently dropped by an old body. The
-- website shows the payer when it reads one; Lekan's screens choose it.
--
-- Undo (owner-signed, one transaction, as the owner of schema commercial).
-- Every lock first, NOWAIT, as step 0 takes them, but ACCESS EXCLUSIVE on
-- identity.facilities and commercial.facility_hmos too: dropping the two keys
-- needs it. So the undo refuses at once (55P03) while any open transaction has
-- read one of them, and nobody waits behind it; run it again at a quieter time.
-- While it runs, every read of a facility waits for its few milliseconds:
--   begin;
--   lock table commercial.bills in access exclusive mode nowait;
--   lock table identity.facilities, commercial.facility_hmos in access exclusive mode nowait;
--   lock table commercial.bill_lines, commercial.payments, commercial.hmo_covers, identity.patients, ehr.visit_queue
--     in access share mode nowait;
--   do $undo0185$
--   declare
--     json_fragment constant text := $fragment$'payer', jsonb_build_object('kind', bill.payer_kind,
--         'facility', (select jsonb_build_object('id', payer_facility.id, 'name', payer_facility.name)
--                        from identity.facilities payer_facility where payer_facility.id = bill.payer_facility_id),
--         'hmo', (select jsonb_build_object('id', payer_hmo.id, 'name', payer_hmo.name, 'reference', bill.payer_hmo_reference)
--                   from commercial.facility_hmos payer_hmo where payer_hmo.id = bill.payer_hmo_id)),
--       $fragment$;
--     create_fragment constant text := $fragment$  -- The payer, when the request names one: a new bill takes it (else the patient, the column's default);
--     -- a visit's open bill keeps its own, and another payer is refused (PAYER_DIFFERS), nothing added.
--     if coalesce(requested->'payer', 'null'::jsonb) <> 'null'::jsonb then
--       perform commercial.bill_payer_put(bill_id, requested->'payer', actor.membership_id, merged);
--     end if;
--   $fragment$;
--   begin
--     -- The payers that are not the patient, kept so that the runbook ("Before 0185") can put them back: no other table holds
--     -- the HMO's reference. The bills' forced row security would hide them from their owner here.
--     alter table commercial.bills no force row level security;
--     create table commercial.bill_payers_before_undo_0185 as
--       select bill.id as bill_id, bill.facility_id, bill.payer_kind, bill.payer_facility_id, bill.payer_hmo_id,
--              bill.payer_hmo_reference, clock_timestamp() as copied_at
--         from commercial.bills bill where bill.payer_kind <> 'patient';
--     alter table commercial.bills force row level security;
--     execute replace(pg_get_functiondef('commercial.bill_json(uuid)'::regprocedure), json_fragment, '');
--     execute replace(pg_get_functiondef('commercial.bill_create(jsonb,text,text)'::regprocedure), create_fragment, '');
--     if (select md5(prosrc) from pg_proc where oid = 'commercial.bill_json(uuid)'::regprocedure)
--          is distinct from '46b9c6cb4f4bb67c4cfdae60ac6b0786'
--        or (select md5(prosrc) from pg_proc where oid = 'commercial.bill_create(jsonb,text,text)'::regprocedure)
--          is distinct from '665dc20070909425d73c65a2825e46b2' then
--       raise exception using errcode = '55000', message = 'undo 0185: a body is not as 0159 made it; nothing changed';
--     end if;
--     drop function commercial.bill_payer_set(uuid, jsonb, bigint, text, text);
--     drop function commercial.bill_payer_put(uuid, jsonb, uuid, boolean);
--     alter table commercial.bills drop column payer_kind, drop column payer_facility_id, drop column payer_hmo_id,
--       drop column payer_hmo_reference;
--   end
--   $undo0185$;
--   commit;
-- Dropping a column drops its constraints and keys with it and rewrites no
-- row. Both bodies are then 0159's byte for byte (owner and grants kept),
-- and every bill answers as before 0185. The payers named since go with the
-- columns, so the undo first keeps them in
-- commercial.bill_payers_before_undo_0185 (the schema owner's, no grant to
-- anyone; it holds HMO references). The audit rows (commercial.bill.payer-set)
-- stay too, but never name the reference, so a payer that is an HMO could not
-- be put back from them. After a re-apply the runbook's "Before 0185" puts the
-- payers back from the copy and then drops it. The undo does not write over an
-- earlier copy: while one is there it stops (42P07, the table already exists),
-- nothing changed. A
-- new ehr-api image's payer route then answers 503 BILLING_UNAVAILABLE. Take
-- 0185's block out of runtime-grants.sql in the same change, before the next
-- role bootstrap: with the two functions dropped, its grant stops the
-- bootstrap with 42883 (as for 0169's line). The ledger row stays; to apply 0185 again, remove the ledger row in the same
-- transaction (delete from migration.schema_migrations where version =
-- '0185_billing_payer.sql'), and the runner lists it pending. If a later
-- file replaced either body after 0185 (0186 replaces bill_create), its undo
-- runs first: this undo then refuses, nothing changed. Going back in ehr-api:
-- the website stops offering another payer and "Take payment" on a referred
-- test first, then the image goes back (to one with hid-system#478), then the
-- undo, if it is needed at all: an older image works on this schema.
--
-- Release: 0185 after 0183 and 0184 (Ola's order), on its own or with 0186
-- (the referred-test functions, which make the referring facility usable).
-- Run it at a quiet time: ACCESS EXCLUSIVE on commercial.bills holds every
-- billing command for its few milliseconds, and an open transaction on bills
-- (a long report) makes it refuse after 5 seconds (run it again). ehr-api's
-- image with the payer route rides with it or after it; the website's payer
-- choice after both. runtime-grants.sql's 0185 block (the same grant and
-- revokes as step 3) is signed with the file; a role bootstrap with it runs
-- only after 0185 is applied (before, its grant stops the bootstrap with
-- 42883, the function missing).
-- One other booked file also changes commercial.bills and replaces
-- commercial.bill_json: ADT-1's admission charges (the inpatient sprint's
-- 0172_inpatient_admission_charges.sql, numbered at integration), which adds
-- admission_id and credit_kobo and restates the whole of bill_json, pinned
-- at an earlier BILL-1 body. Whichever of the two ships second re-reads the
-- other and re-pins: if ADT-1 ships first, 0185 stops at precondition d,
-- nothing applied, and its insertion and pins are checked against ADT-1's
-- body; if 0185 ships first, ADT-1's bill_json keeps 0185's "payer" (or the
-- bill answers lose it) and its CHECK list keeps bills_payer_ck.
--
-- RENUMBERING (one pass, every place the number appears; no number is in any
-- body this file makes, replaces or pins, so every md5 stays; the file's
-- sha256 changes): the file name; in this file "0185: " at the start of
-- every message (both busy refusals included), the transaction marks
-- (hid.m0185_*), the two helpers' names, the comments on the new functions
-- and the undo's names (its copy of the payers too, commercial.
-- bill_payers_before_undo_0185, here, in the suite and in the runbook); release/config/components.json,
-- scripts/verify-migration-ledger.mjs and
-- release/test/staging-migration-ledger.test.mjs;
-- services/ehr-api/scripts/dry-run-attempts.test.mjs and
-- billing-payer-one-transaction.test.mjs (both find the file by its name's
-- ending and read the number from it); the suite
-- services/ehr-api/database/tests/billing-payer.integration.sql (its \ir path
-- and every expected text naming 0185); 0184's suite
-- lab-bill-create.integration.sql (the comments and message of its
-- before_0184, which puts 0185's bodies back); runtime-grants.sql's and
-- runtime-roles.integration.sql's comments; ehr-api's comments; and the docs
-- (INTERFACE_CONTRACT.md BILL-1, EHR_PLANNED_CONTRACT.md BILL-1,
-- MIGRATION_RUNBOOK.md "Before 0185").
--
-- 0. The locks (above), and three marks for this transaction only: that it
--    holds them (hid.m0185_locked), commercial.bills' file
--    (hid.m0185_bills_file, pg_relation_filenode) and the bill rows it has
--    written so far (hid.m0185_bills_writes, pg_stat_xact_user_tables).
-- 1. Preconditions (55000, or 42501 for the applier; nothing applied):
--    a. inside one transaction (the mark; under plain psql -f each statement
--       commits on its own and the mark is gone: "0185: runs only inside one
--       transaction ..."; with ON_ERROR_STOP psql stops there; without it
--       psql goes on, steps 2, 3 and 4 check the mark again and refuse with
--       the same words, and step 5 finds the columns missing, so either way
--       nothing outside the session's pg_temp is made or changed);
--    b. 0086, 0158, 0159 and 0160 applied;
--    c. not applied yet: "0185: already applied" only when every comparison
--       of the helper below holds (the columns, the CHECK and keys, the four
--       bodies with their owner, language, volatility, SECURITY DEFINER,
--       search_path and grants); any other state with a part of 0185: "not
--       in the reviewed state";
--    d. by md5 of pg_proc.prosrc: the two bodies replaced (0159's bill_json
--       46b9c6cb4f4bb67c4cfdae60ac6b0786 and bill_create
--       665dc20070909425d73c65a2825e46b2), and the nine the payer and its
--       answers rely on, each as 0158-0160 made it: commercial.caller
--       (the code at the session facility), commercial.bill_lock (this
--       facility's bill, FOR UPDATE, the version), commercial.command_replay
--       and commercial.command_record (the key), commercial.audit and
--       commercial.staff_source (the audit row), and commercial.bill_get,
--       commercial.bill_list and commercial.receipt (they answer bill_json,
--       so the read, the list and the receipt name the payer);
--    e. the two replaced bodies owned by the owner of schema commercial and
--       set as 0159 made them, bill_json executable by its owner alone and
--       bill_create by its owner, hid_ehr_runtime and hid_schema_test_runtime
--       alone (EXECUTE only, no grant option, no PUBLIC);
--    f. the columns the keys and the payer use, by name and type
--       (commercial.bills id and facility_id; commercial.facility_hmos id,
--       facility_id, name and active, and its unique (id, facility_id);
--       identity.facilities id and name; ehr.order_routes kind,
--       ordering_facility_id, receiving_facility_id and lab_work_item_id),
--       and the owner of schema commercial may read identity.facilities and
--       ehr.order_routes and reference identity.facilities;
--    g. the applier is the owner of schema commercial and of
--       commercial.bills (42501).
-- Step 5's comparisons are two helpers, made after step 0 for this
-- transaction (pg_temp, dropped at the end, as 0165 and 0183 make theirs):
-- pg_temp.billing_payer_0185_differs() names what differs from what 0185
-- leaves, or answers null (1c asks it too); pg_temp.billing_payer_0185_rest()
-- is a digest of the rest of schema commercial (1 keeps it). Both read the
-- system catalogue only (stored expression trees as text, never printed).
-- 2. P1, the one ALTER TABLE, in a block that checks the mark first.
-- 3. P2 and P3, their grants and comments, in one block that checks the mark
--    first (the statements run by EXECUTE as written).
-- 4. P4 and P5, in one block that checks the mark first. No row.
-- 5. Post-checks (55000): every comparison of the first helper;
--    commercial.bills keeps its file and no bill row was written; both
--    replaced functions' ACLs exactly as before the file; and the rest of
--    schema commercial as before (the second helper).

-- 0. The locks, NOWAIT, at most 5 s; one attempt when this transaction already holds an earlier migration's locks.
do $locks$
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
  -- The eight tables must be there before they are locked (a lock on a missing table is not this file's refusal).
  if to_regclass('commercial.bills') is null or to_regclass('commercial.facility_hmos') is null
     or to_regclass('commercial.bill_lines') is null or to_regclass('commercial.payments') is null
     or to_regclass('commercial.hmo_covers') is null or to_regclass('identity.facilities') is null
     or to_regclass('identity.patients') is null or to_regclass('ehr.visit_queue') is null then
    raise exception using errcode = '55000', message = '0185: 0158 and 0159 must be applied first; nothing applied';
  end if;
  loop
    attempt := attempt + 1;
    begin
      lock table commercial.bills
        in access exclusive mode nowait;
      lock table identity.facilities, commercial.facility_hmos
        in share row exclusive mode nowait;
      lock table commercial.bill_lines, commercial.payments, commercial.hmo_covers, identity.patients, ehr.visit_queue
        in access share mode nowait;
      exit;
    exception when lock_not_available then
      -- Both endings are the runner's busy refusal (dry-run-attempts.mjs), so a dry run tries again.
      if holding then
        raise exception using errcode = '55P03',
          message = '0185: commercial.bills, a table its new keys reference (identity.facilities, '
            || 'commercial.facility_hmos) or a table the bill answer reads (bill lines, payments, HMO covers, patients, '
            || 'the waiting list) is busy, and this transaction already holds an earlier migration''s locks, so it does '
            || 'not wait; nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0185: commercial.bills, a table its new keys reference (identity.facilities, '
            || 'commercial.facility_hmos) or a table the bill answer reads (bill lines, payments, HMO covers, patients, '
            || 'the waiting list) stayed busy for 5 seconds; nothing applied; run the release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
  -- For this transaction only: the locks are held; the bills' file and the bill rows written so far (step 5 compares).
  perform set_config('hid.m0185_locked', 'held', true);
  perform set_config('hid.m0185_bills_file', pg_relation_filenode('commercial.bills'::regclass)::text, true);
  perform set_config('hid.m0185_bills_writes',
    coalesce((select (stats.n_tup_ins + stats.n_tup_upd + stats.n_tup_del)::text from pg_stat_xact_user_tables stats
               where stats.relid = 'commercial.bills'::regclass), '0'), true);
end
$locks$;

-- What differs from the state 0185 leaves, or null (precondition c answers "already applied" only when it answers null,
-- and step 5 asks it again after the file). It finds every part by name, so it answers for a state with a part
-- missing, and reads the system catalogue only.
create or replace function pg_temp.billing_payer_0185_differs()
returns text
language plpgsql
set search_path = pg_catalog, pg_temp
as $differs$
declare
  owner_oid constant oid := (select namespace.nspowner from pg_namespace namespace
                              where namespace.nspname = 'commercial');
  differs text[] := '{}';
  mismatch text;
begin
  -- B1. The four columns, in this order after the table's others: payer_kind text not null default 'patient' (a
  -- constant, so no row is rewritten), and three columns with no default.
  if (select string_agg(format('%s %s %s %s', attribute.attname, format_type(attribute.atttypid, attribute.atttypmod),
                               attribute.attnotnull, coalesce(pg_get_expr(default_row.adbin, default_row.adrelid), '-')),
                        ', ' order by attribute.attnum)
        from pg_attribute attribute
        left join pg_attrdef default_row on default_row.adrelid = attribute.attrelid
         and default_row.adnum = attribute.attnum
       where attribute.attrelid = 'commercial.bills'::regclass and not attribute.attisdropped
         and attribute.attname in ('payer_kind', 'payer_facility_id', 'payer_hmo_id', 'payer_hmo_reference'))
     is distinct from 'payer_kind text t ''patient''::text, payer_facility_id uuid f -, '
                      || 'payer_hmo_id uuid f -, payer_hmo_reference text f -' then
    differs := differs || 'the payer columns of commercial.bills'::text;
  end if;
  -- B2. The CHECK that ties the columns to the kind, and the two foreign keys, validated.
  select string_agg(expected.name, ', ' order by expected.name) into mismatch
    from (values
      ('bills_payer_ck', 'CHECK ((((payer_kind = ''patient''::text) AND (payer_facility_id IS NULL) AND (payer_hmo_id IS NULL) AND (payer_hmo_reference IS NULL)) OR ((payer_kind = ''referring_facility''::text) AND (payer_facility_id IS NOT NULL) AND (payer_facility_id <> facility_id) AND (payer_hmo_id IS NULL) AND (payer_hmo_reference IS NULL)) OR ((payer_kind = ''hmo''::text) AND (payer_facility_id IS NULL) AND (payer_hmo_id IS NOT NULL) AND (payer_hmo_reference IS NOT NULL) AND (payer_hmo_reference = btrim(payer_hmo_reference)) AND ((length(payer_hmo_reference) >= 3) AND (length(payer_hmo_reference) <= 60)))))'),
      ('bills_payer_facility_fk', 'FOREIGN KEY (payer_facility_id) REFERENCES identity.facilities(id) ON DELETE RESTRICT'),
      ('bills_payer_hmo_fk',
       'FOREIGN KEY (payer_hmo_id, facility_id) REFERENCES commercial.facility_hmos(id, facility_id) ON DELETE RESTRICT')
    ) expected(name, definition)
   where not exists (select 1 from pg_constraint constraint_row
                      where constraint_row.conrelid = 'commercial.bills'::regclass
                        and constraint_row.conname = expected.name and constraint_row.convalidated
                        and pg_get_constraintdef(constraint_row.oid) = expected.definition);
  if mismatch is not null then
    differs := differs || ('the constraints (' || mismatch || ')');
  end if;
  -- B3. The four bodies exactly, with their owner, language, volatility, SECURITY DEFINER and search_path.
  select string_agg(expected.signature, ', ' order by expected.signature) into mismatch
    from (values
      ('commercial.bill_payer_put(uuid,jsonb,uuid,boolean)', '9c15dc6410ea9a6beea4986a4ee41df7', 'plpgsql', 'v', false),
      ('commercial.bill_payer_set(uuid,jsonb,bigint,text,text)', '4cdf441b1b5804da1faec4d9c54bb59d', 'plpgsql', 'v', true),
      ('commercial.bill_json(uuid)', '6928d6d97b4ab265adc493077226ec53', 'sql', 's', false),
      ('commercial.bill_create(jsonb,text,text)', '3182ca30ad2b806073d02d360222f3c6', 'plpgsql', 'v', true)
    ) expected(signature, body_md5, language_name, volatility, definer)
   where not exists (select 1 from pg_proc proc
                      where proc.oid = to_regprocedure(expected.signature)
                        and md5(proc.prosrc) = expected.body_md5 and proc.proowner = owner_oid
                        and proc.prolang = (select language_row.oid from pg_language language_row
                                             where language_row.lanname = expected.language_name)
                        and proc.provolatile = expected.volatility and proc.prosecdef = expected.definer
                        and proc.proconfig = array['search_path=pg_catalog, pg_temp']);
  if mismatch is not null then
    differs := differs || ('the functions (' || mismatch || ')');
  end if;
  -- B4. The two new functions' signatures as made.
  if not exists (select 1 from pg_proc proc
                  where proc.oid = to_regprocedure('commercial.bill_payer_put(uuid,jsonb,uuid,boolean)')
                    and proc.prorettype = 'void'::regtype and not proc.proretset and proc.prokind = 'f'
                    and proc.proargnames = array['requested_bill', 'requested_payer', 'member_value', 'merging'])
     or not exists (select 1 from pg_proc proc
                     where proc.oid = to_regprocedure('commercial.bill_payer_set(uuid,jsonb,bigint,text,text)')
                       and proc.prorettype = 'jsonb'::regtype and not proc.proretset and proc.prokind = 'f'
                       and proc.proargnames = array['requested_bill', 'requested', 'expected_version', 'requested_key',
                                                    'requested_sha256']) then
    differs := differs || 'the new functions'' signatures'::text;
  end if;
  -- B5. The grants: bill_payer_put and bill_json executed by their owner alone; bill_payer_set and bill_create by
  -- their owner, hid_ehr_runtime and hid_schema_test_runtime alone (EXECUTE, no grant option), each of the two runtimes
  -- where it exists; never PUBLIC.
  select string_agg(distinct listed.signature, ', ') into mismatch
    from (select proc.oid::regprocedure::text as signature
            from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
           where proc.oid in (to_regprocedure('commercial.bill_payer_put(uuid,jsonb,uuid,boolean)'),
                              to_regprocedure('commercial.bill_payer_set(uuid,jsonb,bigint,text,text)'),
                              to_regprocedure('commercial.bill_json(uuid)'),
                              to_regprocedure('commercial.bill_create(jsonb,text,text)'))
             and acl.grantee <> proc.proowner
             and (acl.grantee = 0 or acl.is_grantable or acl.privilege_type <> 'EXECUTE'
                  or proc.oid not in (to_regprocedure('commercial.bill_payer_set(uuid,jsonb,bigint,text,text)'),
                                      to_regprocedure('commercial.bill_create(jsonb,text,text)'))
                  or pg_get_userbyid(acl.grantee) not in ('hid_ehr_runtime', 'hid_schema_test_runtime'))
          union all
          select signature
            from unnest(array['commercial.bill_payer_set(uuid,jsonb,bigint,text,text)',
                              'commercial.bill_create(jsonb,text,text)']) signature,
                 unnest(array['hid_ehr_runtime', 'hid_schema_test_runtime']) runtime_name
           where to_regprocedure(signature) is not null
             and exists (select 1 from pg_roles role_row where role_row.rolname = runtime_name)
             and not exists (select 1 from pg_proc proc,
                                    lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                              where proc.oid = to_regprocedure(signature) and acl.privilege_type = 'EXECUTE'
                                and pg_get_userbyid(acl.grantee) = runtime_name)) listed;
  if mismatch is not null then
    differs := differs || ('the grants (' || mismatch || ')');
  end if;
  return case when cardinality(differs) = 0 then null else array_to_string(differs, '; ') end;
end
$differs$;

-- The schema commercial as it is, but for what 0185 adds or replaces: every relation (kind, owner, ACL, row security),
-- column, default, constraint, index, trigger and policy, every function (body md5, language, volatility, SECURITY
-- DEFINER, search_path, owner, ACL) and the schema's ACL. Step 1 keeps it; step 5 compares. Catalogue reads only
-- (stored expression trees as text, never printed, so no table is opened).
create or replace function pg_temp.billing_payer_0185_rest()
returns text
language sql
set search_path = pg_catalog, pg_temp
as $rest$
  select md5(concat_ws(E'\n',
    (select namespace.nspacl::text || ' ' || namespace.nspowner::regrole::text
       from pg_namespace namespace where namespace.nspname = 'commercial'),
    (select string_agg(format('%s %s %s %s %s %s', relation.relname, relation.relkind, relation.relowner::regrole,
              relation.relacl, relation.relrowsecurity, relation.relforcerowsecurity), E'\n' order by relation.relname)
       from pg_class relation where relation.relnamespace = 'commercial'::regnamespace),
    (select string_agg(format('%s.%s %s %s %s %s %s %s %s', attribute.attrelid::regclass, attribute.attname,
              attribute.attnum, attribute.atttypid::regtype, attribute.atttypmod, attribute.attnotnull,
              attribute.attisdropped, attribute.attidentity::text || attribute.attgenerated::text, default_row.adbin::text),
              E'\n' order by attribute.attrelid::regclass::text, attribute.attnum)
       from pg_attribute attribute
       join pg_class relation on relation.oid = attribute.attrelid
       left join pg_attrdef default_row on default_row.adrelid = attribute.attrelid and default_row.adnum = attribute.attnum
      where relation.relnamespace = 'commercial'::regnamespace and attribute.attnum > 0
        and not (attribute.attrelid = 'commercial.bills'::regclass
                 and attribute.attname in ('payer_kind', 'payer_facility_id', 'payer_hmo_id', 'payer_hmo_reference'))),
    (select string_agg(format('%s.%s %s %s %s %s %s %s %s %s %s %s %s', constraint_row.conrelid::regclass,
              constraint_row.conname, constraint_row.contype, constraint_row.condeferrable, constraint_row.condeferred,
              constraint_row.convalidated, constraint_row.conkey, constraint_row.confrelid::regclass,
              constraint_row.confkey, constraint_row.confupdtype, constraint_row.confdeltype,
              constraint_row.confmatchtype, constraint_row.conbin::text),
              E'\n' order by constraint_row.conrelid::regclass::text, constraint_row.conname)
       from pg_constraint constraint_row
      where constraint_row.connamespace = 'commercial'::regnamespace
        and constraint_row.conname not in ('bills_payer_ck', 'bills_payer_facility_fk', 'bills_payer_hmo_fk')),
    (select string_agg(format('%s %s %s %s %s %s %s', index_row.indexrelid::regclass, index_row.indrelid::regclass,
              index_row.indkey, index_row.indclass, index_row.indisunique, index_row.indexprs::text,
              index_row.indpred::text), E'\n' order by index_row.indexrelid::regclass::text)
       from pg_index index_row join pg_class relation on relation.oid = index_row.indrelid
      where relation.relnamespace = 'commercial'::regnamespace),
    (select string_agg(format('%s %s %s %s %s %s %s', trigger_row.tgrelid::regclass, trigger_row.tgname,
              trigger_row.tgfoid::regprocedure, trigger_row.tgtype, trigger_row.tgenabled, trigger_row.tgattr,
              trigger_row.tgqual::text), E'\n' order by trigger_row.tgrelid::regclass::text, trigger_row.tgname)
       from pg_trigger trigger_row join pg_class relation on relation.oid = trigger_row.tgrelid
      where relation.relnamespace = 'commercial'::regnamespace and not trigger_row.tgisinternal),
    (select string_agg(format('%s %s %s %s %s %s %s', policy_row.polrelid::regclass, policy_row.polname,
              policy_row.polcmd, policy_row.polpermissive, policy_row.polroles, policy_row.polqual::text,
              policy_row.polwithcheck::text), E'\n' order by policy_row.polrelid::regclass::text, policy_row.polname)
       from pg_policy policy_row join pg_class relation on relation.oid = policy_row.polrelid
      where relation.relnamespace = 'commercial'::regnamespace),
    (select string_agg(format('%s %s %s %s %s %s %s %s', proc.oid::regprocedure, md5(proc.prosrc), proc.prolang,
              proc.provolatile, proc.prosecdef, proc.proconfig, proc.proowner::regrole, proc.proacl),
              E'\n' order by proc.oid::regprocedure::text)
       from pg_proc proc
      where proc.pronamespace = 'commercial'::regnamespace
        and proc.oid::regprocedure::text not in ('commercial.bill_json(uuid)',
          'commercial.bill_create(jsonb,text,text)', 'commercial.bill_payer_put(uuid,jsonb,uuid,boolean)',
          'commercial.bill_payer_set(uuid,jsonb,bigint,text,text)'))))
$rest$;

-- 1. Preconditions (under the locks).
do $$
declare
  owner_oid oid;
  mismatch text;
begin
  -- a. One transaction: step 0's mark is set for its transaction alone.
  if coalesce(current_setting('hid.m0185_locked', true), '') <> 'held' then
    raise exception using errcode = '55000',
      message = '0185: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  -- b. 0086's order routes, 0158's HMOs and 0159's bills and functions.
  if to_regclass('ehr.order_routes') is null
     or to_regprocedure('commercial.bill_json(uuid)') is null
     or to_regprocedure('commercial.bill_create(jsonb,text,text)') is null
     or to_regprocedure('commercial.bill_lock(uuid,uuid,bigint)') is null
     or to_regprocedure('commercial.receipt(uuid,uuid)') is null then
    raise exception using errcode = '55000',
      message = '0185: 0086, 0158, 0159 and 0160 must be applied first; nothing applied';
  end if;
  -- c. Not applied yet.
  if exists (select 1 from pg_attribute attribute
              where attribute.attrelid = 'commercial.bills'::regclass and not attribute.attisdropped
                and attribute.attname in ('payer_kind', 'payer_facility_id', 'payer_hmo_id', 'payer_hmo_reference'))
     or exists (select 1 from pg_constraint constraint_row
                 where constraint_row.conrelid = 'commercial.bills'::regclass
                   and constraint_row.conname in ('bills_payer_ck', 'bills_payer_facility_fk', 'bills_payer_hmo_fk'))
     or to_regprocedure('commercial.bill_payer_put(uuid,jsonb,uuid,boolean)') is not null
     or to_regprocedure('commercial.bill_payer_set(uuid,jsonb,bigint,text,text)') is not null
     or (select md5(proc.prosrc) from pg_proc proc where proc.oid = 'commercial.bill_json(uuid)'::regprocedure)
        = '6928d6d97b4ab265adc493077226ec53'
     or (select md5(proc.prosrc) from pg_proc proc where proc.oid = 'commercial.bill_create(jsonb,text,text)'::regprocedure)
        = '3182ca30ad2b806073d02d360222f3c6' then
    mismatch := pg_temp.billing_payer_0185_differs();
    if mismatch is null then
      raise exception using errcode = '55000', message = '0185: already applied';
    end if;
    raise exception using errcode = '55000',
      message = '0185: a payer column, constraint or function, or a body as 0185 leaves it, is there, but not all of '
        || '0185 (' || mismatch || '); not in the reviewed state; nothing applied';
  end if;
  -- d. What the file replaces, and what the payer and its answers rely on, by md5 (each as 0159 and 0160 made it).
  select string_agg(expected.signature, ', ' order by expected.signature) into mismatch
    from (values
      ('commercial.bill_json(uuid)', '46b9c6cb4f4bb67c4cfdae60ac6b0786'),
      ('commercial.bill_create(jsonb,text,text)', '665dc20070909425d73c65a2825e46b2'),
      ('commercial.caller(text)', '16752b295365f4e33ed9119f55c2175f'),
      ('commercial.bill_lock(uuid,uuid,bigint)', '10056a5864f81b6310e3acd35dfad566'),
      ('commercial.command_replay(text,text,text)', 'e7c1ff69e15ec0ca75b1c624355d163a'),
      ('commercial.command_record(text,text,text,uuid)', '84e04cc81ba491a39773741ce8e26274'),
      ('commercial.audit(text,text,text,text,uuid,jsonb,text)', 'b24a13358027789773a38c7ff2ffc278'),
      ('commercial.staff_source(uuid)', 'df47a040ca9124981981cccb083bb8f1'),
      ('commercial.bill_get(uuid)', '1cb53c93da1ed4f63599298cccdade93'),
      ('commercial.bill_list(text,text,text,date,integer)', 'b552b51876dad0b20a039e711aed66e7'),
      ('commercial.receipt(uuid,uuid)', 'c8966d9f317b4a4771af010ae42dd76d')
    ) expected(signature, body_md5)
   where to_regprocedure(expected.signature) is null
      or (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(expected.signature))
         is distinct from expected.body_md5;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = '0185: these functions are not the ones this file replaces or relies on: ' || mismatch
        || '; nothing applied';
  end if;
  -- e. The two replaced bodies' owner, settings and grants as 0159 (and runtime-grants.sql) leave them.
  owner_oid := (select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'commercial');
  if (select count(*) from pg_proc proc
       where (proc.oid = 'commercial.bill_json(uuid)'::regprocedure
              and proc.prolang = (select oid from pg_language where lanname = 'sql')
              and proc.provolatile = 's' and not proc.prosecdef)
          or (proc.oid = 'commercial.bill_create(jsonb,text,text)'::regprocedure
              and proc.prolang = (select oid from pg_language where lanname = 'plpgsql')
              and proc.provolatile = 'v' and proc.prosecdef)) <> 2
     or exists (select 1 from pg_proc proc
                 where proc.oid in ('commercial.bill_json(uuid)'::regprocedure,
                                    'commercial.bill_create(jsonb,text,text)'::regprocedure)
                   and (proc.proowner <> owner_oid
                        or proc.proconfig is distinct from array['search_path=pg_catalog, pg_temp'])) then
    raise exception using errcode = '55000',
      message = '0185: commercial.bill_json or commercial.bill_create is not owned or set as 0159 made them; nothing '
        || 'applied';
  end if;
  if exists (select 1 from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
              where proc.oid in ('commercial.bill_json(uuid)'::regprocedure,
                                 'commercial.bill_create(jsonb,text,text)'::regprocedure)
                and acl.grantee <> proc.proowner
                and (acl.grantee = 0 or acl.is_grantable or acl.privilege_type <> 'EXECUTE'
                     or proc.oid = 'commercial.bill_json(uuid)'::regprocedure
                     or pg_get_userbyid(acl.grantee) not in ('hid_ehr_runtime', 'hid_schema_test_runtime'))) then
    raise exception using errcode = '55000',
      message = '0185: commercial.bill_json or commercial.bill_create is granted to another role than 0159 and '
        || 'runtime-grants.sql grant it; nothing applied';
  end if;
  -- f. The tables and columns the new keys and the payer read, and the owner's right to read and reference them (the
  -- payer functions run as that owner; a foreign key needs REFERENCES).
  if (select count(*) from pg_attribute attribute
       where not attribute.attisdropped
         and (attribute.attrelid, attribute.attname, attribute.atttypid) in (
           ('commercial.bills'::regclass, 'id', 'uuid'::regtype),
           ('commercial.bills'::regclass, 'facility_id', 'uuid'::regtype),
           ('commercial.facility_hmos'::regclass, 'id', 'uuid'::regtype),
           ('commercial.facility_hmos'::regclass, 'facility_id', 'uuid'::regtype),
           ('commercial.facility_hmos'::regclass, 'name', 'text'::regtype),
           ('commercial.facility_hmos'::regclass, 'active', 'boolean'::regtype),
           ('identity.facilities'::regclass, 'id', 'uuid'::regtype),
           ('identity.facilities'::regclass, 'name', 'text'::regtype),
           ('ehr.order_routes'::regclass, 'kind', 'text'::regtype),
           ('ehr.order_routes'::regclass, 'ordering_facility_id', 'uuid'::regtype),
           ('ehr.order_routes'::regclass, 'receiving_facility_id', 'uuid'::regtype),
           ('ehr.order_routes'::regclass, 'lab_work_item_id', 'uuid'::regtype))) <> 12
     or not exists (select 1 from pg_constraint constraint_row
                     where constraint_row.conrelid = 'commercial.facility_hmos'::regclass
                       and constraint_row.contype in ('p', 'u')
                       and constraint_row.conkey = array[
                         (select attnum from pg_attribute where attrelid = 'commercial.facility_hmos'::regclass
                           and attname = 'id'),
                         (select attnum from pg_attribute where attrelid = 'commercial.facility_hmos'::regclass
                           and attname = 'facility_id')]::smallint[])
     or not has_table_privilege(owner_oid, 'identity.facilities', 'SELECT, REFERENCES')
     or not has_table_privilege(owner_oid, 'ehr.order_routes', 'SELECT') then
    raise exception using errcode = '55000',
      message = format('0185: the bills, HMOs, facilities or order routes are not as 0086, 0158 and 0159 made them, or '
        || '%s (the owner of schema commercial) may not read the facilities and order routes or reference the '
        || 'facilities; nothing applied', pg_get_userbyid(owner_oid));
  end if;
  -- g. The applier owns schema commercial and commercial.bills, so the new functions have the same owner and the
  -- table can be altered.
  if owner_oid is distinct from (select role_row.oid from pg_roles role_row where role_row.rolname = current_user)
     or owner_oid is distinct from (select relation.relowner from pg_class relation
                                     where relation.oid = 'commercial.bills'::regclass) then
    raise exception using errcode = '42501',
      message = format('0185: apply 0185 as %s, the owner of schema commercial and of commercial.bills (the role that '
        || 'applied 0157-0162), not %s; nothing applied', pg_get_userbyid(owner_oid), current_user);
  end if;
  -- For step 5: the replaced functions' ACLs and the rest of schema commercial as they are now.
  perform set_config('hid.m0185_acls',
    (select string_agg(proc.oid::regprocedure::text || '=' || coalesce(proc.proacl::text, '-'), ' '
                       order by proc.oid::regprocedure::text)
       from pg_proc proc
      where proc.oid in ('commercial.bill_json(uuid)'::regprocedure,
                         'commercial.bill_create(jsonb,text,text)'::regprocedure)), true);
  perform set_config('hid.m0185_rest', pg_temp.billing_payer_0185_rest(), true);
end
$$;

-- 2. P1: the payer columns, their CHECK and two foreign keys, in one ALTER TABLE on commercial.bills (step 0 holds
-- its ACCESS EXCLUSIVE lock). The default is a constant, so PostgreSQL stores it once and rewrites no row (every bill
-- reads 'patient'); the CHECK and the keys are validated by reading the table. One block that checks step 0's mark
-- first, so a run outside one transaction changes nothing here.
do $p1$
begin
  if coalesce(current_setting('hid.m0185_locked', true), '') <> 'held' then
    raise exception using errcode = '55000',
      message = '0185: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  execute $alter$
alter table commercial.bills
  add column payer_kind text not null default 'patient',
  add column payer_facility_id uuid,
  add column payer_hmo_id uuid,
  add column payer_hmo_reference text,
  add constraint bills_payer_ck check (
    (payer_kind = 'patient' and payer_facility_id is null and payer_hmo_id is null and payer_hmo_reference is null)
    or (payer_kind = 'referring_facility' and payer_facility_id is not null and payer_facility_id <> facility_id
        and payer_hmo_id is null and payer_hmo_reference is null)
    or (payer_kind = 'hmo' and payer_facility_id is null and payer_hmo_id is not null
        and payer_hmo_reference is not null and payer_hmo_reference = btrim(payer_hmo_reference)
        and length(payer_hmo_reference) between 3 and 60)),
  add constraint bills_payer_facility_fk foreign key (payer_facility_id)
    references identity.facilities (id) on delete restrict,
  add constraint bills_payer_hmo_fk foreign key (payer_hmo_id, facility_id)
    references commercial.facility_hmos (id, facility_id) on delete restrict
$alter$;
end
$p1$;

-- 3. P2 and P3: the payer helper and the payer command, their grants and comments, in one block that checks the mark
-- first. The statements are the plain ones, run by EXECUTE, so each function's text is what a plain CREATE gives.
-- Neither declares a %ROWTYPE, %TYPE or table-typed variable, so making them opens no table.
do $p2$
declare
  runtime_role text;
begin
  if coalesce(current_setting('hid.m0185_locked', true), '') <> 'held' then
    raise exception using errcode = '55000',
      message = '0185: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  execute $create$
create function commercial.bill_payer_put(requested_bill uuid, requested_payer jsonb, member_value uuid,
  merging boolean)
returns void
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  bill record;
  kind_value text;
  facility_value uuid;
  hmo_value uuid;
  reference_value text;
  referrers uuid[];
begin
  -- The bill as its caller holds it (locked FOR UPDATE, or made in this transaction).
  select bill_row.id, bill_row.facility_id, bill_row.patient_id, bill_row.voided_at, bill_row.status,
         bill_row.payer_kind, bill_row.payer_facility_id, bill_row.payer_hmo_id, bill_row.payer_hmo_reference
    into bill from commercial.bills bill_row where bill_row.id = requested_bill;
  if not found then
    raise exception using errcode = 'HB404', message = 'BILL_NOT_FOUND';
  end if;
  -- The payer as the request names it: {"kind": "patient"}, {"kind": "referring_facility"} (facilityId optional: the
  -- route names the facility), or {"kind": "hmo", "hmoId": ..., "reference": ...}; nothing else.
  if jsonb_typeof(requested_payer) is distinct from 'object'
     or exists (select 1 from jsonb_object_keys(requested_payer) field
                 where field not in ('kind', 'facilityId', 'hmoId', 'reference'))
     or jsonb_typeof(requested_payer->'kind') is distinct from 'string'
     or requested_payer->>'kind' not in ('patient', 'referring_facility', 'hmo') then
    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "payer"}';
  end if;
  kind_value := requested_payer->>'kind';
  if (kind_value = 'patient' and requested_payer ?| array['facilityId', 'hmoId', 'reference'])
     or (kind_value = 'referring_facility'
         and (requested_payer ?| array['hmoId', 'reference']
              or (requested_payer ? 'facilityId'
                  and (jsonb_typeof(requested_payer->'facilityId') is distinct from 'string'
                       or requested_payer->>'facilityId'
                          !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'))))
     or (kind_value = 'hmo'
         and (requested_payer ? 'facilityId'
              or jsonb_typeof(requested_payer->'hmoId') is distinct from 'string'
              or requested_payer->>'hmoId' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
              or jsonb_typeof(requested_payer->'reference') is distinct from 'string'
              or char_length(btrim(requested_payer->>'reference')) not between 3 and 60
              or requested_payer->>'reference' !~ '([0-9A-Za-z].*){3}')) then
    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "payer"}';
  end if;
  -- Voided, or void because every line was taken off (then with no voided_at).
  if bill.voided_at is not null or bill.status = 'void' then
    raise exception using errcode = 'HB409', message = 'BILL_VOID';
  end if;
  if kind_value = 'referring_facility' then
    -- The facility that referred the bill's tests: the ordering facility of the route of each live lab line here.
    select array_agg(distinct route.ordering_facility_id) into referrers
      from commercial.bill_lines line
      join ehr.order_routes route on route.lab_work_item_id = line.work_item_id and route.kind = 'lab_request'
       and route.receiving_facility_id = bill.facility_id
     where line.bill_id = bill.id and line.work_item_kind = 'lab' and not line.cancelled;
    if coalesce(cardinality(referrers), 0) <> 1
       or (requested_payer ? 'facilityId' and (requested_payer->>'facilityId')::uuid <> referrers[1]) then
      raise exception using errcode = 'HB409', message = 'PAYER_NOT_REFERRED';
    end if;
    facility_value := referrers[1];
  elsif kind_value = 'hmo' then
    -- One of this facility's active HMOs (Payment setup's list, 0158).
    select hmo.id into hmo_value from commercial.facility_hmos hmo
     where hmo.id = (requested_payer->>'hmoId')::uuid and hmo.facility_id = bill.facility_id and hmo.active;
    if hmo_value is null then
      raise exception using errcode = 'HB404', message = 'HMO_NOT_FOUND';
    end if;
    reference_value := btrim(requested_payer->>'reference');
  end if;
  -- The same payer again changes nothing and writes nothing.
  if (bill.payer_kind, bill.payer_facility_id, bill.payer_hmo_id, bill.payer_hmo_reference)
     is not distinct from (kind_value, facility_value, hmo_value, reference_value) then
    return;
  end if;
  -- Lines that join a visit's open bill (bill_create, merging) never change its payer: another payer is refused, and
  -- the caller's whole request with it (POST .../payer is the one way to change it).
  if merging then
    raise exception using errcode = 'HB409', message = 'PAYER_DIFFERS';
  end if;
  -- Only while nothing is paid: no payment of any method or status (a waiver and a voided one too) on the bill. An HMO
  -- cover is not money paid and prints no receipt, so it does not lock it. Every payment is written with the bill's
  -- row locked and updated in its transaction, so under the caller's lock none can be in flight.
  if exists (select 1 from commercial.payments payment where payment.bill_id = bill.id) then
    raise exception using errcode = 'HB409', message = 'PAYER_LOCKED';
  end if;
  update commercial.bills bill_row
     set payer_kind = kind_value, payer_facility_id = facility_value, payer_hmo_id = hmo_value,
         payer_hmo_reference = reference_value, row_version = bill_row.row_version + 1, updated_at = clock_timestamp()
   where bill_row.id = bill.id;
  perform commercial.audit('commercial.bill.payer-set', 'success', 'bill', bill.id::text, bill.patient_id,
    jsonb_build_object('from', bill.payer_kind, 'to', kind_value, 'payerFacilityId', facility_value,
      'hmoId', hmo_value), commercial.staff_source(member_value));
end
$$
$create$;
  execute $create$
create function commercial.bill_payer_set(requested_bill uuid, requested jsonb, expected_version bigint,
  requested_key text, requested_sha256 text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  actor record;
  replay record;
begin
  select * into actor from commercial.caller('billing.bill.create');
  select * into replay from commercial.command_replay(requested_key, requested_sha256, 'bill.payer-set');
  if replay.replayed then
    return commercial.bill_json(replay.resource_id) || jsonb_build_object('replayed', true);
  end if;
  perform commercial.bill_lock(requested_bill, actor.facility_id, expected_version);
  perform commercial.bill_payer_put(requested_bill, requested, actor.membership_id, false);
  perform commercial.command_record(requested_key, requested_sha256, 'bill.payer-set', requested_bill);
  return commercial.bill_json(requested_bill);
end
$$
$create$;
  execute 'revoke all on function commercial.bill_payer_put(uuid, jsonb, uuid, boolean), '
    || 'commercial.bill_payer_set(uuid, jsonb, bigint, text, text) from public';
  foreach runtime_role in array array['hid_ehr_runtime', 'hid_schema_test_runtime'] loop
    if exists (select 1 from pg_roles where rolname = runtime_role) then
      execute format('grant execute on function commercial.bill_payer_set(uuid, jsonb, bigint, text, text) to %I',
        runtime_role);
    end if;
  end loop;
  execute $comment$comment on function commercial.bill_payer_put(uuid, jsonb, uuid, boolean) is
  '0185 (billing 2c, the payer; owner answer 1 of 4 December 2026): sets a locked bill''s payer: the patient, the referring facility (the ordering facility of the route of the bill''s referred lab test) or one of the facility''s active HMOs with the member''s reference. Refused once any payment (a waiver or a voided one too) is on the bill; an HMO cover does not lock it. With merging (bill_create adding lines to a visit''s open bill), any other payer is refused PAYER_DIFFERS. Audited as commercial.bill.payer-set. Owner only.'$comment$;
  execute $comment$comment on function commercial.bill_payer_set(uuid, jsonb, bigint, text, text) is
  '0185 (billing 2c, the payer): POST /commercial/bills/:billId/payer for a member with billing.bill.create at the bill''s facility; answers the bill.'$comment$;
end
$p2$;

-- 4. P4 and P5: commercial.bill_json names the payer, and commercial.bill_create takes one. Each body is recreated
-- from its current definition with one insertion and nothing else (as 0157 makes its role functions and 0183 its two
-- bodies), so its owner, ACL, language, volatility, SECURITY DEFINER and search_path stay as they are.
do $$
declare
  json_fragment constant text := $fragment$'payer', jsonb_build_object('kind', bill.payer_kind,
      'facility', (select jsonb_build_object('id', payer_facility.id, 'name', payer_facility.name)
                     from identity.facilities payer_facility where payer_facility.id = bill.payer_facility_id),
      'hmo', (select jsonb_build_object('id', payer_hmo.id, 'name', payer_hmo.name, 'reference', bill.payer_hmo_reference)
                from commercial.facility_hmos payer_hmo where payer_hmo.id = bill.payer_hmo_id)),
    $fragment$;
  create_fragment constant text := $fragment$  -- The payer, when the request names one: a new bill takes it (else the patient, the column's default);
  -- a visit's open bill keeps its own, and another payer is refused (PAYER_DIFFERS), nothing added.
  if coalesce(requested->'payer', 'null'::jsonb) <> 'null'::jsonb then
    perform commercial.bill_payer_put(bill_id, requested->'payer', actor.membership_id, merged);
  end if;
$fragment$;
  entries constant text[][] := array[
    array['commercial.bill_json(uuid)', '''handedOverAt'', bill.handed_over_at,'],
    array['commercial.bill_create(jsonb,text,text)',
          '  perform commercial.command_record(requested_key, requested_sha256, ''bill.create'', bill_id);']];
  entry integer;
  source text;
  anchor text;
begin
  if coalesce(current_setting('hid.m0185_locked', true), '') <> 'held' then
    raise exception using errcode = '55000',
      message = '0185: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  for entry in 1..2 loop
    source := pg_get_functiondef(to_regprocedure(entries[entry][1]));
    anchor := entries[entry][2];
    if (length(source) - length(replace(source, anchor, ''))) / length(anchor) <> 1 then
      raise exception using errcode = '55000',
        message = '0185: ' || entries[entry][1] || ' does not read as 0159 made it; nothing applied';
    end if;
    execute replace(source, anchor,
      case when entry = 1 then json_fragment else create_fragment end || anchor);
  end loop;
end
$$;

-- 5. Post-checks (55000): every comparison of the helper; no row rewritten (commercial.bills keeps its file) or
-- written; the replaced functions' ACLs as before; and the rest of schema commercial as before.
do $$
declare
  mismatch text := pg_temp.billing_payer_0185_differs();
begin
  if mismatch is not null then
    raise exception using errcode = '55000', message = '0185: not as this file makes them: ' || mismatch;
  end if;
  if pg_relation_filenode('commercial.bills'::regclass)::text is distinct from current_setting('hid.m0185_bills_file', true)
     or coalesce((select (stats.n_tup_ins + stats.n_tup_upd + stats.n_tup_del)::text from pg_stat_xact_user_tables stats
                   where stats.relid = 'commercial.bills'::regclass), '0')
        is distinct from current_setting('hid.m0185_bills_writes', true) then
    raise exception using errcode = '55000', message = '0185: commercial.bills was rewritten or a bill written; it must '
      || 'be neither';
  end if;
  if (select string_agg(proc.oid::regprocedure::text || '=' || coalesce(proc.proacl::text, '-'), ' '
                        order by proc.oid::regprocedure::text)
        from pg_proc proc
       where proc.oid in ('commercial.bill_json(uuid)'::regprocedure,
                          'commercial.bill_create(jsonb,text,text)'::regprocedure))
     is distinct from current_setting('hid.m0185_acls', true) then
    raise exception using errcode = '55000', message = '0185: the grants of a replaced function changed';
  end if;
  if pg_temp.billing_payer_0185_rest() is distinct from current_setting('hid.m0185_rest', true) then
    raise exception using errcode = '55000', message = '0185: something else in schema commercial changed';
  end if;
  raise notice using message = '0185: every bill''s payer is the patient, as before; a member with billing.bill.create '
    || 'may name the referring facility or an HMO while nothing is paid, and the bill and its receipt name the payer.';
end
$$;
drop function pg_temp.billing_payer_0185_differs();
drop function pg_temp.billing_payer_0185_rest();
