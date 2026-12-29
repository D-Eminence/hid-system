-- 0184 Billing 2c, the referred-test functions: the performing laboratory
-- bills a test another facility referred to it, per test; a referred test
-- marked other than routine never waits for payment; a lab work item may be
-- a manual bill's basis; and a referred patient's bill shows the name and
-- Health ID only while the referral is open (lane D, Ola). Built on the
-- owner's answers of 4 December 2026 (#258 7425928204: answer 1, "Yes cause
-- its mostly likely to be bill separate, we must make room for both"; answer
-- 2, "Per test"; answer 6, the patient's name and Health ID "show only while
-- the referral is open; after that, the bill number and the last 4 digits
-- only"), the coordinator's notes there ("Referred tests (2c): drop your
-- day-bill join, since bills stay per test ... Privacy: add the
-- referral-open rule to 2c"), Ola's sizing (7416009646, item 2c, and her
-- clinical call: "A referred test marked stat or urgent never waits for
-- payment. Its bill is deferred as triage deferral is, and pay-before, when
-- a facility switches it on, applies to routine referred tests only"), her
-- re-sizing (7426134847, item 4, "0189, the referred-test functions"), the
-- coordinator's go of 7 December 2026 (7480712086: "Billing 0186-0192: go,
-- in your order") and Ola's calls on what 0183 left open (7494827894: item 2,
-- pay-before and the payer; item 3, the deferral's reason). Written on
-- staging-novu-ci-20261005 at d4879bb9 (0001-0169 live after release J-3's
-- deploy) with 0181, 0182 and 0183 (#419, #420 and feature/billing-payer,
-- which carries both) applied before it: 0183's payer is what lets a
-- referring facility pay. It was booked as 0189 (#258); in the one
-- billing release 0186-0189 became 0181-0184 (quotes keep the old numbers).
-- No body this file makes, replaces or pins names a migration number, so
-- renumbering leaves every md5. The declaration is signed separately.
--
-- THE GAP. 0162's hook_lab_work_item returns at once for a work item that
-- came by an order route (0162's H4: "an own lab work item (no order
-- route)"), so the performing laboratory never bills a referred test, and its
-- work list shows it "Not billed" (#403's badge). A manual bill takes only a
-- waiting-list entry or an anonymous patient (0159's bill_create), so the lab
-- cannot bill a referred patient by hand either. And a lab bill names its
-- patient to anyone with billing.bill.read at the lab for as long as the bill
-- exists, after the referral that let the lab see the patient has closed.
--
-- THE CALLS THIS FILE BUILDS (Ola's, as the clinical owner; the "Left for
-- 0184" list of 0183's planned contract):
-- - Per test, as today (answer 2): a referred test goes the way an own test
--   goes (0162's commercial.work_item_line and 0159's bill_for_work): with no
--   visit of the patient at the laboratory (the usual case), a bill of its own
--   per test; with a visit open there (or closed there today), the visit's
--   bill, as an own test. No day bill. A request group of several referred
--   tests (0169) is several routes and several work items (a routed work item
--   carries no group), so several bills.
-- - The deferral of a stat or urgent referred test reuses 'emergency' (Ola's
--   call 3), by the system, as triage defers a visit's bill (0159's bill_new
--   and 0162's H2), with the note "Referred test marked stat" (or urgent,
--   asap). No reason of its own, so no change to commercial.bills' CHECK and
--   no table lock. "Stat or urgent" is every priority but routine: asap ranks
--   between urgent and stat (0004's priorities: routine, urgent, asap, stat).
--   Only the test's own bill is deferred: on a visit's bill here (the patient
--   checked in here) the visit's other charges (a fee, a medicine) are not
--   deferred with it, and the gate lets the test itself go ahead by its
--   priority (below).
-- - Pay-before (0162's gate, off everywhere until BILL-3 is signed) never
--   holds a referred test the referrer marked other than routine: it goes
--   ahead even on a bill that is not deferred (a visit's bill, or a deferral
--   cancelled by hand), read from the route's priority, whoever pays. Ola's
--   "Stat, urgent and asap never wait in any case" (call 2, below) is read
--   with her earlier call (7416009646, about referred tests) as this: whoever
--   pays, a referred test. Her call on the review's F4 (#425, 7 December
--   2026) keeps it: "as built for 0189 [now 0184], for referred tests whoever pays". A
--   facility's own stat test is held or not as 0162 holds it: it goes ahead
--   on a deferred bill (its visit's triage deferral) and is held on one that
--   is not, whoever pays. Clinically an own test marked stat, urgent or asap
--   should not wait for payment either (her same call), but that changes
--   0162's rule for own tests, so it is a follow-up of its own, with its
--   cases, for the coordinator to number; 0184 does not read an own test's
--   priority.
-- - Pay-before and the payer (Ola's call 2, on 0183's open item 1: "Pay-before
--   does not hold a test whose bill's payer is the referring facility (that
--   payer is read from the route, never typed, so it cannot be used as a way
--   round). For an HMO payer, pay-before is lifted only once an HMO cover is
--   recorded on the bill: a typed member reference alone never lifts it. In
--   every other case it applies as today. Stat, urgent and asap never wait in
--   any case."), and her call 4 on medicines (#425, 7 December 2026, on the
--   review's F5: "Medicines: yes. My call wasn't limited to tests. A medicine
--   goes ahead once a cover of the payer HMO stands on its own live line, by
--   the same line rule. The referring-facility rule stays for tests, because a
--   referral is for a test."). The gate is shared: 0162's collection gate asks
--   it for a specimen (kind lab, the lab work item), its dispensing hook for a
--   medicine (kind pharmacy, the pharmacy work item, whose live line is a
--   pharmacy line). So:
--   - The referring facility, for lab tests only (a referral is for a test): a
--     lab test referred here whose bill names as payer the facility that
--     referred it (the ordering facility of the test's own route) is not held.
--     0183's bill_payer_put names that payer only from the route of a live
--     referred lab line, never typed. A test the payer did not refer is held as
--     before: an own test, or another facility's referral, on a visit's bill
--     that facility pays (the cashier names the payer of the whole bill, so a
--     payer read from one test's route lifts that test alone, never the visit's
--     own tests; that is what keeps it from being a way round).
--   - An HMO, for a lab test or a medicine alike: a work item whose bill an HMO
--     pays is held until a cover of that HMO stands on its own line (the work
--     item's live line, of its kind). BILL-1 records each HMO cover against its
--     bill line (0159's T4, the owner's call of 26 November 2026), so "an HMO
--     cover recorded on the bill" is read as a cover of that test or medicine:
--     a cover of another line of the bill (a fee, another test or medicine, or
--     a line taken off since, its cover left over the bill, as a reversed
--     dispensing leaves one) never lifts it, so one approval for another
--     service cannot release every test and medicine on a visit's bill, those
--     added later included. A cover stands at status pending_claim (the status
--     every cover is recorded with and keeps until it is cancelled), or claimed
--     or accepted (the statuses 0159's T4 says claims add, which no cover can
--     have until they ship); never cancelled (the facility withdrew it; today's
--     way to record an HMO's refusal) or rejected (the HMO declined it, once
--     claims ship), and no other status a later file adds until it is named
--     here. A cover is recorded with billing.payment.record, the right that
--     takes money (the front desk, cashiers, pharmacists, billing officers and
--     lab staff hold it): POST .../payments, method hmo, at a facility whose
--     payment methods include it, from its HMO list, with the HMO's approval
--     code and an amount on a line of the bill; audited, listed in HMO
--     receivables for the claim, and cancelled only by another member with
--     billing.payment.void. Where payment is taken at the cashier (wherePaid
--     cashier: a saved setting, or with none the default for a facility that is
--     not a standalone pharmacy or laboratory, 0181), a member whose only roles
--     there are pharmacist or lab is refused PAYMENT_AT_CASHIER_ONLY (0160's
--     payment_record) and records no cover. Where it is taken at the counter (a
--     standalone laboratory's or pharmacy's default), the lab scientist (or,
--     for a medicine, the pharmacist) alone can name the HMO payer and record
--     its cover, with any approval code and any amount from 1 kobo, and so lift
--     pay-before for that work item; the cover is then the trail. That stays
--     as built (Ola's call on the review's F2, #425, 7 December 2026: "Who may
--     record the cover (F2): as built. Any member with billing.payment.record
--     can record it, as with any cover"): pay-before protects the facility's
--     takings, so a hold lifted wrongly costs money, never the patient's
--     safety; the cover is audited, listed in HMO receivables with its
--     approval code for the claim and cancelled only by another member with
--     billing.payment.void, so a 1-kobo cover with a made-up code shows up at
--     the claim. A narrower rule (the cover from another member than the one
--     who named the payer, or one that leaves nothing of the line for the
--     patient to pay) can follow as a replacement if the owner wants one. The
--     suites pin today's answer: 0184's for the lab scientist, and
--     patient-billing's for the pharmacist, through 0162's dispensing hook. A
--     cover of another HMO than the payer does not count. The member
--     reference that naming an HMO payer types (0183, billing.bill.create)
--     never lifts it.
--   - Any other payer (the patient), and a medicine on a bill the referring
--     facility pays: as 0162's gate holds them. A medicine with no cover of the
--     payer HMO on its own line is held as before too, and its clinical way out
--     is unchanged (a deferral, which clinical staff hold).
-- - "While the referral is open" is the route's read window (0086's H6/H7):
--   accepted, completed or cancelled, before its access_ends_at, the window in
--   which lab-api's own cards show the patient (less the member's own receive
--   permission and the route-access control, which decide who reads, not
--   whether the referral is open). After it, a bill of a referred patient
--   shows the bill number and the Health ID's last 4 only, in every read and
--   list; a visit's bill here keeps the name (the patient was checked in
--   here). The HMO payer's reference (the patient's member or authorisation
--   number) is withheld with the name (0183's F8), and so is the approval
--   code of an HMO cover on the bill (the HMO's authorisation number for this
--   patient's care) in every bill answer. HMO receivables (R7, read with
--   billing.report.read, which the front desk, the cashier and the lab do not
--   hold) keep the approval code beside "Referred patient": the HMO pays a
--   claim against it, and without it the facility could not claim a cover
--   recorded before the referral closed.
-- - A payer change in the bill's history (0183's open item 3) is not built:
--   the audit row stays its trail.
--
-- WHAT IT DOES (nothing else)
-- R1 commercial.bill_referral(requested_bill uuid) returns jsonb: null when no
--    lab line of the bill (cancelled ones too) bills a test referred here
--    (ehr.order_routes of kind lab_request whose lab_work_item_id is the
--    line's work item and whose receiving facility is the bill's); else
--    {"open": whether any such route is in its read window now,
--    "patientWithheld": none open, the bill has a patient and is not a
--    visit's}. language sql, STABLE, not SECURITY DEFINER (the definers below
--    run it as the owner of schema commercial), search_path pg_catalog,
--    pg_temp, owned by that owner, EXECUTE for no role but its owner.
-- R2 commercial.work_item_bill_new(requested_facility uuid, source_value
--    text, patient_input jsonb, first_line jsonb, member_value uuid,
--    key_value text, sha_value text, out bill_id uuid, out merged boolean),
--    bill_create's basis {"labWorkItemId": ...} (R4): on a lab bill only (else HB400
--    VALIDATION_FAILED, field source), that one key and a uuid (else field
--    patient); the first line a lab test of the price list, quantity 1 (it
--    bills the test once; else field lines; which lab test is the lab's
--    choice, as the test's code may be one it does not price). Then, under an advisory lock on the work item (one bill per
--    test): a work item referred here (its route) only while its referral is
--    open (else HB409 REFERRAL_CLOSED), or this facility's own (0133's
--    identity.own_work_patients, one row per own work item, read as its
--    owner; else HB404 PATIENT_NOT_FOUND, as for an entry that is not this
--    facility's), with no live line yet (else HB409 WORK_ITEM_ALREADY_BILLED:
--    the hook's, or a bill made this way before). A live line on a bill that
--    was voided does not count: it is cancelled first ("Bill void; the test is
--    billed again", by the member, with bill_line_cancel's history and audit
--    row), so a test whose bill was voided can be billed again, with another
--    payer, while its referral is open. The locks: the work item's, the
--    visit's (bill_for_work's advisory lock), the void bill, the visit's bill;
--    the visit's before any bill, as bill_for_work takes them, so the two
--    never stop each other. The bill is the one the
--    hook would choose (0159's bill_for_work, written out here so the bill is
--    the member's, with the request's key): the bill of the patient's
--    waiting-list entry at this facility, open or closed today (Lagos), under
--    bill_for_work's advisory lock, so the visit's triage deferral covers the
--    test as it covers the hook's own tests (merged true when that bill was
--    there; the visit's bill made now, by 0159's bill_new, when it has none);
--    else a new lab bill of its own for the work item's patient (bill_new, so
--    its audit row and event). Its line is the request's first, origin lab,
--    naming the work item (0159's bill_line_put); and for a referred test
--    marked other than routine, on its own bill (not a visit's), the deferral
--    (0159's bill_defer_put: emergency, by the system). plpgsql, VOLATILE, not
--    SECURITY DEFINER, search_path pg_catalog, pg_temp, owned by that owner,
--    EXECUTE for no role but its owner.
-- R3 commercial.bill_json(uuid) (0183's body) answers "referral" (R1's, null
--    for a bill with no referred test) before "handedOverAt"; and while R1
--    says patientWithheld: "displayName" "Referred patient", "patient"
--    {"patientId": null, "displayName": "Referred patient", "healthIdLast4":
--    the last 4}, "payer"."hmo"."reference" null and each of "hmoCovers"
--    "approvalCode" null. Every bill answer is bill_json: the read, the list's
--    items, every bill and payment command, a counter sale and the receipt
--    (0160's commercial.receipt answers "bill": bill_json), so each follows the
--    rule with no change of its own.
-- R4 commercial.bill_create(jsonb, text, text) (0183's body) takes "patient":
--    {"labWorkItemId": ...} as its basis: R2 chooses or makes the bill and
--    puts the first line on it, and the request's other lines follow as manual
--    lines; merged is R2's (true when the test joined a visit's open bill, as
--    for {"visitQueueEntryId"}), and the payer (0183's P5) applies with it: a
--    new bill takes the payer, so a referred test's own bill can name the
--    referring facility at once, and a visit's open bill keeps its own
--    (another is refused PAYER_DIFFERS, nothing added).
-- R5 commercial.bill_list(...) (0159's body): a bill that withholds its
--    patient is not found by the patient's name (q); by its bill or receipt
--    number as before.
-- R6 commercial.outstanding(integer, integer) (0159's body): an open bill
--    that withholds its patient is listed by its bill number in the group with
--    no patient (with the anonymous sales), never under the patient's card.
--    The withheld bills are found once per call (open lab bills with a
--    patient and no visit, R1 for each), and every read of a bill's patient
--    there reads null for them. Each bill in the answer also gets "payer"
--    (0183's shape without the HMO reference: kind, facility {id, name} or
--    null, hmo {id, name} or null), as a referring facility or an HMO may owe
--    it, and "patientWithheld", which tells a closed referral's bill from a
--    counter sale in the group with no patient. Nothing else in the answer
--    changes.
-- R7 commercial.hmo_receivables(uuid, integer) (0159's body): a cover's bill
--    that withholds its patient is named "Referred patient" (its approval
--    code stays: the claim needs it).
-- R8 commercial.hook_lab_work_item() (0162's body) no longer returns for a
--    work item with an order route: the line is made as for an own test
--    (0162's work_item_line: the facility's settings, the price by the code
--    pair, else the code counted for "Not on the price list"), and when the
--    work item came by a route and its priority is not routine, its bill is
--    deferred (emergency, by the system, "Referred test marked <priority>")
--    when it is the test's own; a visit's bill is not.
-- R9 commercial.pay_before_refusal(uuid, text, uuid) (0162's body): null
--    (goes ahead) for a lab work item referred here whose route's priority is
--    not routine, before the bill is read; and, for a work item whose bill
--    would hold it, null when the bill's payer is the referring facility of a
--    lab work item's own route (its ordering facility), or an HMO with a cover
--    of that HMO, at status pending_claim, claimed or accepted, on the work
--    item's own live line (a lab test's lab line, a medicine's pharmacy line).
--    Every other case as 0162 made it. Two edits: the priority before the bill
--    is read, the payer just before the amount due is.
-- R3-R9 are made as 0157 makes its role functions and 0181 and 0183 their
-- bodies: each is recreated from its current definition (pg_get_functiondef)
-- with the edits in step 3 and nothing else, each md5 pinned before and after.
-- CREATE OR REPLACE keeps each function's owner and ACL (bill_create,
-- bill_list, outstanding and hmo_receivables EXECUTE for hid_ehr_runtime and
-- hid_schema_test_runtime; the other three their owner's alone), and the
-- definition restates its language, volatility, SECURITY DEFINER and
-- search_path, so no grant changes and runtime-grants.sql has no block for
-- this file. No table, column, row, policy, trigger, role or code changes,
-- and no row is written (step 4 reads pg_stat_xact_user_tables for schema
-- commercial; no audit row at apply, as 0181). A referred test accepted before
-- 0184 stays "Not billed": the hook acts on new work items only; the lab bills
-- such a test by hand with R4 while its referral is open.
--
-- 0168 and 0169: the order notices (0168) are written by triggers on result
-- releases, invalidations, dispensings, reversals and route result reports,
-- none of which this file touches; billing a referred test writes no notice
-- (the suite counts them). A request group (0169) reaches the laboratory as
-- one route per test, and 0169's validator gives a routed work item no group,
-- so each test is billed on its own (the suite bills a group of two as two
-- bills). lab-api's bill badge (#403, commercial.work_item_bills, unchanged
-- and pinned) shows on a referred test once it has a line, as on an own one;
-- it names no patient.
--
-- Locks, taken first (step 0), NOWAIT, in one attempt: ACCESS SHARE on
-- commercial.bills, commercial.bill_lines, commercial.payments,
-- commercial.hmo_covers, commercial.facility_hmos, commercial.payment_settings,
-- identity.patients, identity.facilities, ehr.visit_queue and
-- ehr.order_routes, the tables the new and replaced bodies open when they are
-- made (bill_referral and bill_json are language sql, so making them parses
-- their bodies; pay_before_refusal declares commercial.payment_settings%ROWTYPE
-- and commercial.bills%ROWTYPE, and bill_create ehr.visit_queue%ROWTYPE, which
-- open their tables when they are compiled), and no other. The other five are
-- plpgsql with no such declaration and open nothing. A missing table is refused
-- before the attempt ("0184: 0086, 0158 and 0159 must be applied first"). A
-- busy table fails the attempt at once and its subtransaction gives back what
-- it took. The attempt is made 50 times, 100 ms apart (about 5 seconds), then
-- 55P03 "0184: ... stayed busy for 5 seconds; nothing applied; run the
-- release again at a quieter time". When this transaction already holds an
-- earlier migration's locks that stop other sessions (the runner's dry run of
-- every pending file), one attempt and no sleep: 55P03 "0184: ... so it does
-- not wait; nothing applied; ...". Both are the runner's busy refusal, so a
-- dry run rolls back and tries again (dry-run-attempts.mjs). ACCESS SHARE
-- conflicts only with ACCESS EXCLUSIVE, so the ten are busy only while another
-- session holds or waits for ACCESS EXCLUSIVE on one of them (DDL, VACUUM
-- FULL). Replacing a function takes no table lock of its own: a call in flight
-- finishes with the body it started with (a lab work item accepted in that
-- moment with 0162's hook, so not billed), and the next call uses the new one.
-- What waits while 0184 holds its locks: ACCESS EXCLUSIVE on the ten tables,
-- and DDL on the seven replaced functions (ALTER FUNCTION, CREATE OR REPLACE:
-- their catalogue rows are being rewritten). Every read and write of every
-- table, every billing command, every call of the replaced functions, the lab
-- and pharmacy hooks and every other table go on.
-- Measured on throwaway PostgreSQL 16 with 0001-0169, 0181, 0182 and 0183
-- applied (the state it ships on; fictional data), ten runs with a superuser
-- applier and ten with a NOSUPERUSER NOBYPASSRLS applier, each on a fresh
-- copy: the whole file, from its first statement to commit (the hold is that
-- less the moment before the lock attempt), took 32.0-37.0 ms and
-- 33.4-36.9 ms (measured again with the payer rule for medicines too, Ola's
-- call 4; with it for lab tests only, 34.1-36.9 ms and 30.8-40.2 ms). The
-- gate's payer rule adds no lock: its reads of the HMO covers, the bill lines
-- and the order routes run when it is called, not when it is made. outstanding,
-- on copies with 5,000 open lab bills of closed referrals at one facility
-- (statistics fresh), seven calls on one connection (from the sixth PostgreSQL
-- may keep one plan): 243-283 ms with a superuser owner and 371-390 ms with a
-- NOSUPERUSER NOBYPASSRLS one, and 234-240 and 323-355 ms when no bill has a
-- referral; finding the withheld bills is 79-89 ms of it either way. With
-- 14,000 such bills, 699-763 ms (superuser owner). The payer and
-- patientWithheld add about 120 bytes a bill, and the group with no patient
-- comes whole on page 1: 4,643 such bills answered 1.3 MB (0.7 MB without the
-- two). A bill read adds one such lookup. Behind another
-- session's ACCESS EXCLUSIVE on commercial.payment_settings the file stopped
-- with the 5-second refusal after 4.96 s (both kinds), and with an earlier
-- lock held in its own transaction and another session's ACCESS EXCLUSIVE on
-- ehr.order_routes at once (1 ms), nothing applied (the suite's A1 and A2).
-- With 0184's transaction open, under a 200 ms lock_timeout: reads of
-- commercial.bills, ROW EXCLUSIVE (every write) on all ten tables, EXCLUSIVE
-- on commercial.bills, SHARE ROW EXCLUSIVE on ehr.order_routes, ACCESS
-- EXCLUSIVE on lab.work_items, lab.specimens, identity.own_work_patients and
-- commercial.tills, and a call of commercial.bill_json and
-- commercial.pay_before_refusal were granted at once; ACCESS EXCLUSIVE on
-- commercial.bills, ehr.order_routes and commercial.payment_settings waited,
-- and so did ALTER FUNCTION commercial.bill_json(uuid) OWNER TO another role.
-- pg_locks before commit (both applier kinds alike), on tables: ACCESS SHARE
-- on the ten, and nothing else outside the system catalogue (pg_proc's TOAST
-- table and its index, for the long bodies, at ROW EXCLUSIVE). On other
-- objects: ACCESS SHARE on schema commercial and on plpgsql, SHARE UPDATE
-- EXCLUSIVE on the two new functions (their comments), ACCESS EXCLUSIVE on
-- the two comparison helpers (dropped at the end) and a lock on this session's
-- own temporary schema, and with the NOSUPERUSER applier ACCESS SHARE on that
-- role; none on the seven replaced functions, so their calls go on.
--
-- Old services on this schema: every service calls the same functions with
-- the same signatures. Bill answers gain "referral" (null for every bill
-- with no referred test); once a referral closes, its bills answer "Referred
-- patient" and a null patientId, which ehr-api passes through and the
-- website shows as it shows "Walk-in". pharmacy-api passes its counter sale's
-- bill through (a counter sale has no referred test). lab-api reads only
-- commercial.work_item_bills (#403's badge, unchanged). An old ehr-api image
-- passes a labWorkItemId on as well, but answers 503 to the two new refusals
-- (REFERRAL_CLOSED, WORK_ITEM_ALREADY_BILLED), so the website's "Take payment"
-- on a referred test goes back before that image does; the new image's POST /commercial/bills with one on a
-- schema without 0184 answers 503 BILLING_UNAVAILABLE before anything runs (it
-- checks for commercial.work_item_bill_new in the same transaction), where the
-- old bill_create would answer 400 (the patient). The gate's refusals are
-- the same two (PAYMENT_REQUIRED, PAYMENT_PENDING_CHECK), so lab-api's and
-- pharmacy-api's handling of them does not change; they come for fewer lab
-- tests and medicines (a medicine whose bill an HMO pays dispenses once that
-- HMO's cover is on its line). With pay-before off
-- (COMMERCIAL_PAY_BEFORE_ENABLED, until BILL-3 is signed) the gate changes
-- nothing today.
--
-- Undo (owner-signed, one transaction, as the owner of schema commercial; no
-- row to undo). Every lock first, NOWAIT, as step 0 takes them; the edits are
-- step 3's, applied backwards. A bill list or a payment running at that moment
-- may fail once; it can be sent again:
--   begin;
--   lock table commercial.bills, commercial.bill_lines, commercial.payments, commercial.hmo_covers, commercial.facility_hmos,
--     commercial.payment_settings, identity.patients, identity.facilities, ehr.visit_queue, ehr.order_routes
--     in access share mode nowait;
--   do $undo0184$
--   declare
--     edits constant text[][] := array[
--       -- R3 bill_json: the bill's referral, and the referral-open rule on the patient, the name, the HMO reference and the
--       -- HMO cover's approval code.
--       array['commercial.bill_json(uuid)',
--         $was$    from commercial.bills bill where bill.id = requested_bill$was$,
--         $now$    from commercial.bills bill
--       cross join lateral (select commercial.bill_referral(bill.id) as referral) referred
--      where bill.id = requested_bill$now$, '1'],
--       array['commercial.bill_json(uuid)',
--         $was$    'handedOverAt', bill.handed_over_at,$was$,
--         $now$    'referral', referred.referral,
--       'handedOverAt', bill.handed_over_at,$now$, '1'],
--       array['commercial.bill_json(uuid)',
--         $was$    'patient', case when bill.patient_id is null then null else commercial.patient_card(bill.patient_id) end,$was$,
--         $now$    'patient', case when bill.patient_id is null then null
--                       when referred.referral->>'patientWithheld' = 'true'
--                       then jsonb_build_object('patientId', null, 'displayName', 'Referred patient',
--                              'healthIdLast4', commercial.patient_card(bill.patient_id)->'healthIdLast4')
--                       else commercial.patient_card(bill.patient_id) end,$now$, '1'],
--       array['commercial.bill_json(uuid)',
--         $was$                        else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$was$,
--         $now$                        when referred.referral->>'patientWithheld' = 'true' then 'Referred patient'
--                           else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$now$, '1'],
--       array['commercial.bill_json(uuid)',
--         $was$'reference', bill.payer_hmo_reference)$was$,
--         $now$'reference',
--                   case when referred.referral->>'patientWithheld' = 'true' then null else bill.payer_hmo_reference end)$now$, '1'],
--       array['commercial.bill_json(uuid)',
--         $was$'amountKobo', cover.amount_kobo, 'approvalCode', cover.approval_code,$was$,
--         $now$'amountKobo', cover.amount_kobo,
--                   'approvalCode', case when referred.referral->>'patientWithheld' = 'true' then null else cover.approval_code end,$now$, '1'],
--       -- R4 bill_create: a lab work item as the basis.
--       array['commercial.bill_create(jsonb,text,text)',
--         $was$  if patient_input ? 'visitQueueEntryId' then$was$,
--         $now$  -- A lab work item of this facility as the basis: the bill the billing hook would put the test on (the patient's
--     -- visit bill here, merged when it was there; else the test's own lab bill, one per test), with its first line, which
--     -- bills the test; the request's other lines follow.
--     if patient_input ? 'labWorkItemId' then
--       select made.bill_id, made.merged into bill_id, merged
--         from commercial.work_item_bill_new(actor.facility_id, source_value, patient_input, requested->'lines'->0,
--                actor.membership_id, requested_key, requested_sha256) made;
--       requested := jsonb_set(requested, '{lines}', (requested->'lines') - 0);
--     elsif patient_input ? 'visitQueueEntryId' then$now$, '1'],
--       -- R5 bill_list: a bill that withholds its patient is not found by the patient's name.
--       array['commercial.bill_list(text,text,text,date,integer)',
--         $was$                 else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end, q))$was$,
--         $now$                 else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end, q)
--                    and coalesce(commercial.bill_referral(bill.id)->>'patientWithheld', 'false') <> 'true')$now$, '1'],
--       -- R6 outstanding: a bill that withholds its patient is listed in the group with no patient; and each bill names its
--       -- payer (never the HMO reference) and says whether it withholds its patient.
--       array['commercial.outstanding(integer,integer)',
--         $was$bill.patient_id$was$,
--         $now$(case when bill.id in (select withheld.id from unnest(withheld_ids) withheld(id)) then null else bill.patient_id end)$now$, '6'],
--       array['commercial.outstanding(integer,integer)',
--         $was$select (case when bill.id in (select withheld.id from unnest(withheld_ids) withheld(id)) then null else bill.patient_id end), min(bill.created_at) as oldest$was$,
--         $now$select (case when bill.id in (select withheld.id from unnest(withheld_ids) withheld(id)) then null else bill.patient_id end) as patient_id,
--                      min(bill.created_at) as oldest$now$, '1'],
--       array['commercial.outstanding(integer,integer)',
--         $was$  more boolean;
--   $was$,
--         $now$  more boolean;
--     withheld_ids uuid[];
--   $now$, '1'],
--       array['commercial.outstanding(integer,integer)',
--         $was$    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "olderThanDays"}';
--     end if;
--   $was$,
--         $now$    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "olderThanDays"}';
--     end if;
--     -- The open bills of referred tests whose referral has closed withhold their patient (owner answer 6): they are
--     -- listed by bill number in the group with no patient.
--     select coalesce(array_agg(bill.id), '{}'::uuid[]) into withheld_ids
--       from commercial.bills bill
--      where bill.facility_id = actor.facility_id and bill.due_kobo > 0 and bill.status <> 'void' and bill.source = 'lab'
--        and bill.patient_id is not null and bill.visit_queue_entry_id is null
--        and commercial.bill_referral(bill.id)->>'patientWithheld' = 'true';
--   $now$, '1'],
--       array['commercial.outstanding(integer,integer)',
--         $was$'dueKobo', bill.due_kobo, 'deferred', bill.deferred_reason is not null) order by$was$,
--         $now$'dueKobo', bill.due_kobo, 'deferred', bill.deferred_reason is not null,
--                     'payer', jsonb_build_object('kind', bill.payer_kind,
--                       'facility', (select jsonb_build_object('id', payer_facility.id, 'name', payer_facility.name)
--                                      from identity.facilities payer_facility where payer_facility.id = bill.payer_facility_id),
--                       'hmo', (select jsonb_build_object('id', payer_hmo.id, 'name', payer_hmo.name)
--                                 from commercial.facility_hmos payer_hmo where payer_hmo.id = bill.payer_hmo_id)),
--                     'patientWithheld', bill.id in (select withheld.id from unnest(withheld_ids) withheld(id))) order by$now$, '1'],
--       -- R7 hmo_receivables: a bill that withholds its patient is named "Referred patient".
--       array['commercial.hmo_receivables(uuid,integer)',
--         $was$                            else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$was$,
--         $now$                            when commercial.bill_referral(bill.id)->>'patientWithheld' = 'true' then 'Referred patient'
--                               else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$now$, '1'],
--       -- R8 hook_lab_work_item: a referred test is billed, and one marked other than routine is deferred.
--       array['commercial.hook_lab_work_item()',
--         $was$
--   begin
--     if not commercial.hook_facility(new.facility_id) or new.order_route_id is not null then
--   $was$,
--         $now$
--   declare
--     line_value uuid;
--   begin
--     if not commercial.hook_facility(new.facility_id) then
--   $now$, '1'],
--       array['commercial.hook_lab_work_item()',
--         $was$  perform commercial.work_item_line(new.facility_id, new.patient_id, 'lab', new.id, new.test_code_system,
--       new.test_code, new.test_name, 1, null);
--   $was$,
--         $now$  -- A test another facility referred here is billed as this facility's own are, one bill per test where the
--     -- patient has no visit here. One the referrer marked other than routine (urgent, asap or stat) never waits for
--     -- payment: its own bill is deferred, as triage defers a visit's; on a visit's bill here the gate lets the test go
--     -- ahead by its priority, and the visit's other charges are not deferred with it.
--     line_value := commercial.work_item_line(new.facility_id, new.patient_id, 'lab', new.id, new.test_code_system,
--       new.test_code, new.test_name, 1, null);
--     if line_value is not null and new.order_route_id is not null and new.priority is distinct from 'routine' then
--       perform commercial.bill_defer_put(line.bill_id, 'emergency', 'system', 'Referred test marked ' || new.priority, null)
--          from commercial.bill_lines line join commercial.bills bill on bill.id = line.bill_id
--         where line.id = line_value and bill.visit_queue_entry_id is null;
--     end if;
--   $now$, '1'],
--       -- R9 pay_before_refusal: never for a referred test marked other than routine.
--       array['commercial.pay_before_refusal(uuid,text,uuid)',
--         $was$    return null;
--     end if;
--     select bill_row.* into bill from commercial.bill_lines line
--   $was$,
--         $now$    return null;
--     end if;
--     -- A test referred here that the referrer marked other than routine (urgent, asap or stat) never waits for payment:
--     -- pay-before holds routine referred tests only.
--     if requested_kind = 'lab'
--        and exists (select 1 from ehr.order_routes route
--                     where route.lab_work_item_id = requested_work and route.kind = 'lab_request'
--                       and route.receiving_facility_id = requested_facility
--                       and route.priority is distinct from 'routine') then
--       return null;
--     end if;
--     select bill_row.* into bill from commercial.bill_lines line
--   $now$, '1'],
--       -- R9 pay_before_refusal: who pays: the referring facility, for a test it referred; an HMO, for a test or a
--       -- medicine, once its cover stands on that work item's own line.
--       array['commercial.pay_before_refusal(uuid,text,uuid)',
--         $was$  if bill.due_kobo > 0 then
--       return 'PAYMENT_REQUIRED';
--     end if;
--   $was$,
--         $now$  -- Who pays (Ola's calls on pay-before and the payer): a test whose bill the facility that referred it
--     -- pays is not held (that payer is read from the test's route, never typed; a referral is for a test, so lab work
--     -- only); a test or a medicine whose bill an HMO pays is held until a cover of that HMO stands on the work item's
--     -- own live line, of its kind (pending claim, or claimed or accepted once claims ship; never cancelled or
--     -- rejected): a typed member reference alone never lifts it, nor a cover of another line (BILL-1 records each
--     -- cover against its line). Any other payer as before.
--     if (requested_kind = 'lab'
--         and bill.payer_kind = 'referring_facility'
--         and exists (select 1 from ehr.order_routes route
--                      where route.lab_work_item_id = requested_work and route.kind = 'lab_request'
--                        and route.receiving_facility_id = requested_facility
--                        and route.ordering_facility_id = bill.payer_facility_id))
--        or (bill.payer_kind = 'hmo'
--            and exists (select 1 from commercial.hmo_covers cover
--                          join commercial.bill_lines covered on covered.id = cover.bill_line_id
--                         where cover.bill_id = bill.id and cover.hmo_id = bill.payer_hmo_id
--                           and cover.status in ('pending_claim', 'claimed', 'accepted')
--                           and covered.work_item_kind = requested_kind and covered.work_item_id = requested_work
--                           and not covered.cancelled)) then
--       return null;
--     end if;
--     if bill.due_kobo > 0 then
--       return 'PAYMENT_REQUIRED';
--     end if;
--   $now$, '1']];
--     edit integer;
--     signature text;
--     source text;
--   begin
--     for edit in reverse array_length(edits, 1)..1 loop
--       if signature is distinct from edits[edit][1] then
--         if signature is not null then
--           execute source;
--         end if;
--         signature := edits[edit][1];
--         source := pg_get_functiondef(to_regprocedure(signature));
--       end if;
--       source := replace(source, edits[edit][3], edits[edit][2]);
--     end loop;
--     execute source;
--     if exists (select 1 from (values ('commercial.bill_json(uuid)', '6928d6d97b4ab265adc493077226ec53'),
--                                      ('commercial.bill_create(jsonb,text,text)', '3182ca30ad2b806073d02d360222f3c6'),
--                                      ('commercial.bill_list(text,text,text,date,integer)', 'b552b51876dad0b20a039e711aed66e7'),
--                                      ('commercial.outstanding(integer,integer)', 'ef8cc7adf8f88bcecef4f4119885896f'),
--                                      ('commercial.hmo_receivables(uuid,integer)', 'c9f81bf8b21dd0ac3e4ab3d5f0732ae3'),
--                                      ('commercial.hook_lab_work_item()', '903edbb2d3a10fc4a91610cec007349a'),
--                                      ('commercial.pay_before_refusal(uuid,text,uuid)', '221e77c9fa06bab796189469f4e38c99'))
--                      made(signature, body_md5)
--                 where (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(made.signature))
--                       is distinct from made.body_md5) then
--       raise exception using errcode = '55000', message = 'undo 0184: a body is not as 0159, 0162 and 0183 made it; nothing changed';
--     end if;
--     drop function commercial.work_item_bill_new(uuid, text, jsonb, jsonb, uuid, text, text);
--     drop function commercial.bill_referral(uuid);
--   end
--   $undo0184$;
--   commit;
-- The seven bodies are then as 0159, 0162 and 0183 made them byte for byte
-- (owner and grants kept), the two functions are gone, and every bill answers
-- as before 0184: no "referral", the patient named after the referral closes,
-- a referred test no longer billed, pay-before as 0162 made it. Bills made
-- since stay, with their lines (a referred test's line and a bill made on a
-- work item's basis are ordinary bills); their audit rows stay. A new ehr-api
-- image's POST /commercial/bills with a labWorkItemId then answers 503
-- BILLING_UNAVAILABLE. The ledger row stays, as 0181's undo leaves its own;
-- to apply 0184 again, remove the ledger row in the same transaction (delete
-- from migration.schema_migrations where version =
-- '0184_billing_referred_tests.sql'), and the runner lists it pending. If a
-- later file replaced one of the seven bodies after 0184, its undo runs first:
-- this undo then refuses, nothing changed. 0183's undo, if wanted too, runs
-- after this one.
--
-- Release: 0184 after 0181, 0182 and 0183 (Ola's order), on its own or in one
-- release with 0183. ehr-api's image with the labWorkItemId basis and its two
-- refusals rides with it or after it; the website's "Take payment" for a
-- referred test and the "Referred patient" label after both. Nothing else
-- needs it in a given order. No role bootstrap is needed (no grant changes).
-- One other booked file also replaces commercial.bill_json: ADT-1's admission
-- charges (the inpatient sprint's 0172_inpatient_admission_charges.sql,
-- numbered at integration), which restates the whole of bill_json, pinned at
-- an earlier BILL-1 body. Whichever ships second re-reads the other and
-- re-pins: if ADT-1 ships first, 0184 stops at precondition d, nothing
-- applied, and its edits and pins are checked against ADT-1's body; if 0184
-- ships first, ADT-1's bill_json keeps 0184's "referral" and the
-- referral-open rule (or a referred patient's bill names the patient again).
--
-- RENUMBERING (one pass, every place the number appears; no number is in any
-- body this file makes, replaces or pins, so every md5 stays; the file's
-- sha256 changes): the file name; in this file "0184: " at the start of every
-- message (both busy refusals included), the transaction marks
-- (hid.m0184_*), the two helpers' names, the comments on the new functions
-- and the undo's name and message; release/config/components.json,
-- scripts/verify-migration-ledger.mjs and
-- release/test/staging-migration-ledger.test.mjs;
-- services/ehr-api/scripts/dry-run-attempts.test.mjs and
-- billing-referred-tests-one-transaction.test.mjs (both find the file by its
-- name's ending and read the number from it); the suite
-- services/ehr-api/database/tests/billing-referred-tests.integration.sql (its
-- \ir path and every expected text naming 0184); 0183's and 0182's suites
-- (billing-payer and lab-bill-create: the comments and messages of the blocks
-- that take 0184 out first); the patient-billing suite
-- (services/ehr-api/test/database/patient-billing.integration.sql: the
-- comment and case names of section 10's medicine an HMO pays); ehr-api's
-- comments; and the docs
-- (INTERFACE_CONTRACT.md BILL-1, EHR_PLANNED_CONTRACT.md BILL-1,
-- MIGRATION_RUNBOOK.md "Before 0184").
--
-- 0. The locks (above), and two marks for this transaction only: that it
--    holds them (hid.m0184_locked) and the rows of schema commercial written
--    so far (hid.m0184_writes, pg_stat_xact_user_tables).
-- 1. Preconditions (55000, or 42501 for the applier; nothing applied):
--    a. inside one transaction (the mark; under plain psql -f each statement
--       commits on its own and the mark is gone: "0184: runs only inside one
--       transaction ..."; with ON_ERROR_STOP psql stops there; without it
--       psql goes on, steps 2 and 3 check the mark again and refuse with the
--       same words, and step 4 finds the functions missing, so either way
--       nothing outside the session's pg_temp is made or changed);
--    b. 0086, 0133, 0157-0162 and 0183 applied;
--    c. not applied yet: "0184: already applied" only when every comparison
--       of the helper below holds (the nine bodies with their owner,
--       language, volatility, SECURITY DEFINER and search_path, the two new
--       signatures, the grants); any other state with a part of 0184: "not in
--       the reviewed state";
--    d. by md5 of pg_proc.prosrc: the seven bodies replaced (0183's bill_json
--       6928d6d97b4ab265adc493077226ec53 and bill_create
--       3182ca30ad2b806073d02d360222f3c6; 0159's bill_list
--       b552b51876dad0b20a039e711aed66e7, outstanding
--       ef8cc7adf8f88bcecef4f4119885896f and hmo_receivables
--       c9f81bf8b21dd0ac3e4ab3d5f0732ae3; 0162's hook_lab_work_item
--       903edbb2d3a10fc4a91610cec007349a and pay_before_refusal
--       221e77c9fa06bab796189469f4e38c99), and the thirteen the referred tests'
--       billing relies on, each as 0158, 0159, 0160, 0162 and 0183 made it:
--       commercial.work_item_line and bill_for_work (the hook's line and
--       bill, whose choice the basis writes out), bill_new, bill_line_put,
--       bill_defer_put and lagos_day (the basis's bill, line, deferral and the
--       visit closed today), hook_facility and hook_specimen_collected (the
--       hook's facility, and the collection gate that asks R9),
--       bill_payer_put (0183: the referring facility from the route),
--       patient_card, bill_get and receipt (the read and the receipt answer
--       bill_json), and work_item_bills (#403's badge);
--    e. the seven replaced bodies owned by the owner of schema commercial and
--       set as made, and executable by their owner alone or, for bill_create,
--       bill_list, outstanding and hmo_receivables, by their owner,
--       hid_ehr_runtime and hid_schema_test_runtime alone (EXECUTE only, no
--       grant option, no PUBLIC);
--    f. the columns read, by name and type (ehr.order_routes kind,
--       lab_work_item_id, receiving_facility_id, ordering_facility_id,
--       patient_id, priority, state and access_ends_at;
--       identity.own_work_patients kind, facility_id, patient_id and
--       work_item_id; lab.work_items order_route_id and priority;
--       commercial.bills payer_kind, payer_facility_id, payer_hmo_id,
--       visit_queue_entry_id and source; commercial.hmo_covers bill_id,
--       hmo_id, bill_line_id and status); 0162's zz_billing_lab_work_item
--       (AFTER INSERT on lab.work_items) and zz_billing_collect_gate (BEFORE
--       UPDATE OF status on lab.specimens) enabled and calling the hook and
--       the gate; and the owner of schema commercial may read
--       ehr.order_routes and identity.own_work_patients, whose row security
--       (on, not forced, no policy) only its owner, a role with the owner's
--       rights, a superuser or a BYPASSRLS role passes;
--    g. the applier is the owner of schema commercial (42501).
-- Step 4's comparisons are two helpers, made after step 0 for this
-- transaction (pg_temp, dropped at the end, as 0165, 0181 and 0183 make
-- theirs): pg_temp.billing_referred_0184_differs() names what differs from
-- what 0184 leaves, or answers null (1c asks it too);
-- pg_temp.billing_referred_0184_rest() is a digest of the rest of schema
-- commercial and of 0162's two lab triggers (1 keeps it). Both read the system
-- catalogue only (stored expression trees as text, never printed).
-- 2. R1 and R2, their grants (revoked from PUBLIC) and comments, in one block
--    that checks the mark first (the statements run by EXECUTE as written).
-- 3. R3-R9, in one block that checks the mark first. No row.
-- 4. Post-checks (55000): every comparison of the first helper; no row of
--    schema commercial written; the seven replaced functions' ACLs exactly as
--    before the file; and the rest of schema commercial as before (the
--    second helper).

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
  -- The ten tables must be there before they are locked (a lock on a missing table is not this file's refusal).
  if to_regclass('commercial.bills') is null or to_regclass('commercial.bill_lines') is null
     or to_regclass('commercial.payments') is null or to_regclass('commercial.hmo_covers') is null
     or to_regclass('commercial.facility_hmos') is null or to_regclass('commercial.payment_settings') is null
     or to_regclass('identity.patients') is null or to_regclass('identity.facilities') is null
     or to_regclass('ehr.visit_queue') is null or to_regclass('ehr.order_routes') is null then
    raise exception using errcode = '55000', message = '0184: 0086, 0158 and 0159 must be applied first; nothing applied';
  end if;
  loop
    attempt := attempt + 1;
    begin
      lock table commercial.bills, commercial.bill_lines, commercial.payments, commercial.hmo_covers,
        commercial.facility_hmos, commercial.payment_settings, identity.patients, identity.facilities, ehr.visit_queue,
        ehr.order_routes
        in access share mode nowait;
      exit;
    exception when lock_not_available then
      -- Both endings are the runner's busy refusal (dry-run-attempts.mjs), so a dry run tries again.
      if holding then
        raise exception using errcode = '55P03',
          message = '0184: a table the replaced bodies open when they are made (bills, bill lines, payments, HMO '
            || 'covers, HMOs, payment settings, patients, facilities, the waiting list, order routes) is busy, and this '
            || 'transaction already holds an earlier migration''s locks, so it does not wait; nothing applied; run the '
            || 'release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0184: a table the replaced bodies open when they are made (bills, bill lines, payments, HMO '
            || 'covers, HMOs, payment settings, patients, facilities, the waiting list, order routes) stayed busy for 5 '
            || 'seconds; nothing applied; run the release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
  -- For this transaction only: the locks are held; the rows written so far in schema commercial (step 5 compares).
  perform set_config('hid.m0184_locked', 'held', true);
  perform set_config('hid.m0184_writes',
    coalesce((select sum(stats.n_tup_ins + stats.n_tup_upd + stats.n_tup_del)::text from pg_stat_xact_user_tables stats
               where stats.schemaname = 'commercial'), '0'), true);
end
$locks$;

-- What differs from the state 0184 leaves, or null (precondition c answers "already applied" only when it answers null,
-- and step 5 asks it again after the file). It finds every part by name, so it answers for a state with a part
-- missing, and reads the system catalogue only.
create or replace function pg_temp.billing_referred_0184_differs()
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
  -- B1. The nine bodies exactly (the two new, the seven replaced), with their owner, language, volatility, SECURITY
  -- DEFINER and search_path.
  select string_agg(expected.signature, ', ' order by expected.signature) into mismatch
    from (values
      ('commercial.bill_referral(uuid)', '8f63b5f82ef8e2e056f95a9057256645', 'sql', 's', false),
      ('commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)', '5db2a6d1e4633aa550fdf7a1d24e4b7a', 'plpgsql', 'v', false),
      ('commercial.bill_json(uuid)', 'a14e17164d3ff180391d7acc49d6b406', 'sql', 's', false),
      ('commercial.bill_create(jsonb,text,text)', '88e9aff1791047436481d5e14e30f149', 'plpgsql', 'v', true),
      ('commercial.bill_list(text,text,text,date,integer)', '4728f72f486ccf24e4816991dfdf181e', 'plpgsql', 'v', true),
      ('commercial.outstanding(integer,integer)', '94ffb610638b58665876edc738264003', 'plpgsql', 'v', true),
      ('commercial.hmo_receivables(uuid,integer)', '248fd35993391c41787cba6e6aaafb66', 'plpgsql', 'v', true),
      ('commercial.hook_lab_work_item()', '1ef7fc74a525b9283f670bda5496f42e', 'plpgsql', 'v', true),
      ('commercial.pay_before_refusal(uuid,text,uuid)', 'd8aeaf1c5dab40f4d55f734bb2773865', 'plpgsql', 'v', false)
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
  -- B2. The two new functions' signatures as made.
  if not exists (select 1 from pg_proc proc
                  where proc.oid = to_regprocedure('commercial.bill_referral(uuid)')
                    and proc.prorettype = 'jsonb'::regtype and not proc.proretset and proc.prokind = 'f'
                    and proc.proargnames = array['requested_bill'])
     or not exists (select 1 from pg_proc proc
                     where proc.oid = to_regprocedure('commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)')
                       and proc.prorettype = 'record'::regtype and not proc.proretset and proc.prokind = 'f'
                       and proc.proargnames = array['requested_facility', 'source_value', 'patient_input', 'first_line',
                                                    'member_value', 'key_value', 'sha_value', 'bill_id', 'merged']
                       and proc.proargmodes = array['i', 'i', 'i', 'i', 'i', 'i', 'i', 'o', 'o']::"char"[]
                       and proc.proallargtypes = array['uuid', 'text', 'jsonb', 'jsonb', 'uuid', 'text', 'text', 'uuid',
                                                       'bool']::regtype[]::oid[]) then
    differs := differs || 'the new functions'' signatures'::text;
  end if;
  -- B3. The grants: the two new functions, bill_json, the lab hook and the pay-before gate executed by their owner
  -- alone; bill_create, bill_list, outstanding and hmo_receivables by their owner, hid_ehr_runtime and
  -- hid_schema_test_runtime alone (EXECUTE, no grant option), each of the two runtimes where it exists; never PUBLIC.
  select string_agg(distinct listed.signature, ', ') into mismatch
    from (select proc.oid::regprocedure::text as signature
            from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
           where proc.oid in (to_regprocedure('commercial.bill_referral(uuid)'),
                              to_regprocedure('commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)'),
                              to_regprocedure('commercial.bill_json(uuid)'),
                              to_regprocedure('commercial.bill_create(jsonb,text,text)'),
                              to_regprocedure('commercial.bill_list(text,text,text,date,integer)'),
                              to_regprocedure('commercial.outstanding(integer,integer)'),
                              to_regprocedure('commercial.hmo_receivables(uuid,integer)'),
                              to_regprocedure('commercial.hook_lab_work_item()'),
                              to_regprocedure('commercial.pay_before_refusal(uuid,text,uuid)'))
             and acl.grantee <> proc.proowner
             and (acl.grantee = 0 or acl.is_grantable or acl.privilege_type <> 'EXECUTE'
                  or proc.oid not in (to_regprocedure('commercial.bill_create(jsonb,text,text)'),
                                      to_regprocedure('commercial.bill_list(text,text,text,date,integer)'),
                                      to_regprocedure('commercial.outstanding(integer,integer)'),
                                      to_regprocedure('commercial.hmo_receivables(uuid,integer)'))
                  or pg_get_userbyid(acl.grantee) not in ('hid_ehr_runtime', 'hid_schema_test_runtime'))
          union all
          select signature
            from unnest(array['commercial.bill_create(jsonb,text,text)',
                              'commercial.bill_list(text,text,text,date,integer)',
                              'commercial.outstanding(integer,integer)',
                              'commercial.hmo_receivables(uuid,integer)']) signature,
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

-- The schema commercial as it is, but for the nine functions 0184 makes or replaces: every relation (kind, owner, ACL,
-- row security), column, default, constraint, index, trigger and policy, every other function (body md5, language,
-- volatility, SECURITY DEFINER, search_path, owner, ACL) and the schema's ACL; and the two lab triggers that call the
-- replaced hook and gate. Step 1 keeps it; step 5 compares. Catalogue reads only (stored expression trees as text,
-- never printed, so no table is opened).
create or replace function pg_temp.billing_referred_0184_rest()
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
      where relation.relnamespace = 'commercial'::regnamespace and attribute.attnum > 0),
    (select string_agg(format('%s.%s %s %s %s %s %s %s %s %s %s %s %s', constraint_row.conrelid::regclass,
              constraint_row.conname, constraint_row.contype, constraint_row.condeferrable, constraint_row.condeferred,
              constraint_row.convalidated, constraint_row.conkey, constraint_row.confrelid::regclass,
              constraint_row.confkey, constraint_row.confupdtype, constraint_row.confdeltype,
              constraint_row.confmatchtype, constraint_row.conbin::text),
              E'\n' order by constraint_row.conrelid::regclass::text, constraint_row.conname)
       from pg_constraint constraint_row
      where constraint_row.connamespace = 'commercial'::regnamespace),
    (select string_agg(format('%s %s %s %s %s %s %s', index_row.indexrelid::regclass, index_row.indrelid::regclass,
              index_row.indkey, index_row.indclass, index_row.indisunique, index_row.indexprs::text,
              index_row.indpred::text), E'\n' order by index_row.indexrelid::regclass::text)
       from pg_index index_row join pg_class relation on relation.oid = index_row.indrelid
      where relation.relnamespace = 'commercial'::regnamespace),
    (select string_agg(format('%s %s %s %s %s %s %s', trigger_row.tgrelid::regclass, trigger_row.tgname,
              trigger_row.tgfoid::regprocedure, trigger_row.tgtype, trigger_row.tgenabled, trigger_row.tgattr,
              trigger_row.tgqual::text), E'\n' order by trigger_row.tgrelid::regclass::text, trigger_row.tgname)
       from pg_trigger trigger_row join pg_class relation on relation.oid = trigger_row.tgrelid
      where (relation.relnamespace = 'commercial'::regnamespace
             or trigger_row.tgname in ('zz_billing_lab_work_item', 'zz_billing_collect_gate'))
        and not trigger_row.tgisinternal),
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
        and proc.oid::regprocedure::text not in ('commercial.bill_referral(uuid)',
          'commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)', 'commercial.bill_json(uuid)',
          'commercial.bill_create(jsonb,text,text)', 'commercial.bill_list(text,text,text,date,integer)',
          'commercial.outstanding(integer,integer)', 'commercial.hmo_receivables(uuid,integer)',
          'commercial.hook_lab_work_item()', 'commercial.pay_before_refusal(uuid,text,uuid)'))))
$rest$;

-- 1. Preconditions (under the locks).
do $$
declare
  owner_oid oid;
  mismatch text;
begin
  -- a. One transaction: step 0's mark is set for its transaction alone.
  if coalesce(current_setting('hid.m0184_locked', true), '') <> 'held' then
    raise exception using errcode = '55000',
      message = '0184: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  -- b. 0133's own work list, 0162's hooks and 0183's payer (this file's pins name their bodies).
  if to_regclass('identity.own_work_patients') is null or to_regclass('lab.work_items') is null
     or to_regprocedure('commercial.hook_lab_work_item()') is null
     or to_regprocedure('commercial.pay_before_refusal(uuid,text,uuid)') is null
     or to_regprocedure('commercial.bill_payer_put(uuid,jsonb,uuid,boolean)') is null then
    raise exception using errcode = '55000',
      message = '0184: 0086, 0133, 0157-0162 and 0183 must be applied first; nothing applied';
  end if;
  -- c. Not applied yet.
  if to_regprocedure('commercial.bill_referral(uuid)') is not null
     or to_regprocedure('commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)') is not null
     or exists (select 1 from (values
                  ('commercial.bill_json(uuid)', 'a14e17164d3ff180391d7acc49d6b406'),
                  ('commercial.bill_create(jsonb,text,text)', '88e9aff1791047436481d5e14e30f149'),
                  ('commercial.bill_list(text,text,text,date,integer)', '4728f72f486ccf24e4816991dfdf181e'),
                  ('commercial.outstanding(integer,integer)', '94ffb610638b58665876edc738264003'),
                  ('commercial.hmo_receivables(uuid,integer)', '248fd35993391c41787cba6e6aaafb66'),
                  ('commercial.hook_lab_work_item()', '1ef7fc74a525b9283f670bda5496f42e'),
                  ('commercial.pay_before_refusal(uuid,text,uuid)', 'd8aeaf1c5dab40f4d55f734bb2773865')) made(signature, body_md5)
                 where (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(made.signature))
                       = made.body_md5) then
    mismatch := pg_temp.billing_referred_0184_differs();
    if mismatch is null then
      raise exception using errcode = '55000', message = '0184: already applied';
    end if;
    raise exception using errcode = '55000',
      message = '0184: a function 0184 makes, or a body as 0184 leaves it, is there, but not all of 0184 (' || mismatch
        || '); not in the reviewed state; nothing applied';
  end if;
  -- d. What the file replaces, and what the referred tests' billing relies on, by md5 (each as 0159, 0160, 0162 and
  -- 0183 made it).
  select string_agg(expected.signature, ', ' order by expected.signature) into mismatch
    from (values
      ('commercial.bill_json(uuid)', '6928d6d97b4ab265adc493077226ec53'),
      ('commercial.bill_create(jsonb,text,text)', '3182ca30ad2b806073d02d360222f3c6'),
      ('commercial.bill_list(text,text,text,date,integer)', 'b552b51876dad0b20a039e711aed66e7'),
      ('commercial.outstanding(integer,integer)', 'ef8cc7adf8f88bcecef4f4119885896f'),
      ('commercial.hmo_receivables(uuid,integer)', 'c9f81bf8b21dd0ac3e4ab3d5f0732ae3'),
      ('commercial.hook_lab_work_item()', '903edbb2d3a10fc4a91610cec007349a'),
      ('commercial.pay_before_refusal(uuid,text,uuid)', '221e77c9fa06bab796189469f4e38c99'),
      ('commercial.work_item_line(uuid,uuid,text,uuid,text,text,text,numeric,text)', '1581e7e1a65cfed432a050b654fe9c15'),
      ('commercial.bill_for_work(uuid,uuid,text)', 'ef364a4d5104462ccbdca575302b55a4'),
      ('commercial.bill_new(uuid,text,uuid,uuid,text,boolean,uuid,text,text)', '1339a9c111a6fa972c9c87397750660c'),
      ('commercial.bill_line_put(uuid,uuid,integer,text,text,uuid,boolean,text,uuid,text,text)',
       '3bd0607d682ebe97f3921303ed5bd8fc'),
      ('commercial.bill_defer_put(uuid,text,text,text,uuid)', '78022498b23e3b609c5518b87b72b77f'),
      ('commercial.hook_facility(uuid)', '4efd0ae0c3c4ad8ce694a74b223cafa5'),
      ('commercial.lagos_day(timestamp with time zone)', '08620d6c3114df8123f496d76238763f'),
      ('commercial.hook_specimen_collected()', '2a1a70525c2c308fbc6017243a0c8529'),
      ('commercial.bill_payer_put(uuid,jsonb,uuid,boolean)', '9c15dc6410ea9a6beea4986a4ee41df7'),
      ('commercial.patient_card(uuid)', 'b51e6a898739b4219696ccedca1877ec'),
      ('commercial.bill_get(uuid)', '1cb53c93da1ed4f63599298cccdade93'),
      ('commercial.receipt(uuid,uuid)', 'c8966d9f317b4a4771af010ae42dd76d'),
      ('commercial.work_item_bills(text,uuid[])', '7ca3d58ca7674012c51818d6703febd5')
    ) expected(signature, body_md5)
   where to_regprocedure(expected.signature) is null
      or (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(expected.signature))
         is distinct from expected.body_md5;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = '0184: these functions are not the ones this file replaces or relies on: ' || mismatch
        || '; nothing applied';
  end if;
  -- e. The seven replaced bodies' owner, settings and grants as 0159, 0162 and 0183 (and runtime-grants.sql) leave them.
  owner_oid := (select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'commercial');
  if (select count(*) from pg_proc proc
       join (values ('commercial.bill_json(uuid)', 'sql', 's', false),
                    ('commercial.bill_create(jsonb,text,text)', 'plpgsql', 'v', true),
                    ('commercial.bill_list(text,text,text,date,integer)', 'plpgsql', 'v', true),
                    ('commercial.outstanding(integer,integer)', 'plpgsql', 'v', true),
                    ('commercial.hmo_receivables(uuid,integer)', 'plpgsql', 'v', true),
                    ('commercial.hook_lab_work_item()', 'plpgsql', 'v', true),
                    ('commercial.pay_before_refusal(uuid,text,uuid)', 'plpgsql', 'v', false))
              made(signature, language_name, volatility, definer)
         on proc.oid = to_regprocedure(made.signature)
      where proc.proowner = owner_oid and proc.provolatile = made.volatility and proc.prosecdef = made.definer
        and proc.prolang = (select language_row.oid from pg_language language_row
                             where language_row.lanname = made.language_name)
        and proc.proconfig = array['search_path=pg_catalog, pg_temp']) <> 7 then
    raise exception using errcode = '55000',
      message = '0184: a function this file replaces is not owned or set as 0159, 0162 and 0183 made it; nothing applied';
  end if;
  if exists (select 1 from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
              where proc.oid in ('commercial.bill_json(uuid)'::regprocedure,
                                 'commercial.bill_create(jsonb,text,text)'::regprocedure,
                                 'commercial.bill_list(text,text,text,date,integer)'::regprocedure,
                                 'commercial.outstanding(integer,integer)'::regprocedure,
                                 'commercial.hmo_receivables(uuid,integer)'::regprocedure,
                                 'commercial.hook_lab_work_item()'::regprocedure,
                                 'commercial.pay_before_refusal(uuid,text,uuid)'::regprocedure)
                and acl.grantee <> proc.proowner
                and (acl.grantee = 0 or acl.is_grantable or acl.privilege_type <> 'EXECUTE'
                     or proc.oid in ('commercial.bill_json(uuid)'::regprocedure,
                                     'commercial.hook_lab_work_item()'::regprocedure,
                                     'commercial.pay_before_refusal(uuid,text,uuid)'::regprocedure)
                     or pg_get_userbyid(acl.grantee) not in ('hid_ehr_runtime', 'hid_schema_test_runtime'))) then
    raise exception using errcode = '55000',
      message = '0184: a function this file replaces is granted to another role than 0159, 0162 and runtime-grants.sql '
        || 'grant it; nothing applied';
  end if;
  -- f. The columns the referred tests' billing and the gate's payer rule read, by name and type; the lab hook and the
  -- collection gate still called by 0162's two triggers; and the owner's right to read the order routes and 0133's own
  -- work list (whose row security, on and not forced, has no policy, so only its owner, or a role with the owner's
  -- rights, reads it).
  if (select count(*) from pg_attribute attribute
       where not attribute.attisdropped
         and (attribute.attrelid, attribute.attname, attribute.atttypid) in (
           ('ehr.order_routes'::regclass, 'kind', 'text'::regtype),
           ('ehr.order_routes'::regclass, 'lab_work_item_id', 'uuid'::regtype),
           ('ehr.order_routes'::regclass, 'receiving_facility_id', 'uuid'::regtype),
           ('ehr.order_routes'::regclass, 'ordering_facility_id', 'uuid'::regtype),
           ('ehr.order_routes'::regclass, 'patient_id', 'uuid'::regtype),
           ('ehr.order_routes'::regclass, 'priority', 'text'::regtype),
           ('ehr.order_routes'::regclass, 'state', 'text'::regtype),
           ('ehr.order_routes'::regclass, 'access_ends_at', 'timestamptz'::regtype),
           ('identity.own_work_patients'::regclass, 'kind', 'text'::regtype),
           ('identity.own_work_patients'::regclass, 'facility_id', 'uuid'::regtype),
           ('identity.own_work_patients'::regclass, 'patient_id', 'uuid'::regtype),
           ('identity.own_work_patients'::regclass, 'work_item_id', 'uuid'::regtype),
           ('lab.work_items'::regclass, 'order_route_id', 'uuid'::regtype),
           ('lab.work_items'::regclass, 'priority', 'text'::regtype),
           ('commercial.bills'::regclass, 'payer_kind', 'text'::regtype),
           ('commercial.bills'::regclass, 'payer_facility_id', 'uuid'::regtype),
           ('commercial.bills'::regclass, 'payer_hmo_id', 'uuid'::regtype),
           ('commercial.bills'::regclass, 'visit_queue_entry_id', 'uuid'::regtype),
           ('commercial.bills'::regclass, 'source', 'text'::regtype),
           ('commercial.hmo_covers'::regclass, 'bill_id', 'uuid'::regtype),
           ('commercial.hmo_covers'::regclass, 'hmo_id', 'uuid'::regtype),
           ('commercial.hmo_covers'::regclass, 'bill_line_id', 'uuid'::regtype),
           ('commercial.hmo_covers'::regclass, 'status', 'text'::regtype))) <> 23
     or (select count(*) from pg_trigger trigger_row
          where not trigger_row.tgisinternal and trigger_row.tgenabled = 'O'
            and ((trigger_row.tgrelid = 'lab.work_items'::regclass and trigger_row.tgname = 'zz_billing_lab_work_item'
                  and trigger_row.tgtype = 5 and trigger_row.tgfoid = 'commercial.hook_lab_work_item()'::regprocedure)
              or (trigger_row.tgrelid = to_regclass('lab.specimens') and trigger_row.tgname = 'zz_billing_collect_gate'
                  and trigger_row.tgtype = 19
                  and trigger_row.tgfoid = 'commercial.hook_specimen_collected()'::regprocedure))) <> 2
     or not has_table_privilege(owner_oid, 'ehr.order_routes', 'SELECT')
     or not has_table_privilege(owner_oid, 'identity.own_work_patients', 'SELECT')
     or not (pg_has_role(owner_oid, (select relation.relowner from pg_class relation
                                      where relation.oid = 'identity.own_work_patients'::regclass), 'USAGE')
             or exists (select 1 from pg_roles role_row where role_row.oid = owner_oid
                         and (role_row.rolsuper or role_row.rolbypassrls)))
     or (select relation.relforcerowsecurity from pg_class relation
          where relation.oid = 'identity.own_work_patients'::regclass) then
    raise exception using errcode = '55000',
      message = format('0184: the order routes, the own work list, the lab work items, the bills or the HMO covers are '
        || 'not as 0086, 0133, 0159 and 0183 made them, 0162''s lab triggers do not call its hook and gate, or %s (the '
        || 'owner of schema '
        || 'commercial) may not read the order routes and the own work list; nothing applied',
        pg_get_userbyid(owner_oid));
  end if;
  -- g. The applier owns schema commercial, so the new functions have the same owner.
  if owner_oid is distinct from (select role_row.oid from pg_roles role_row where role_row.rolname = current_user) then
    raise exception using errcode = '42501',
      message = format('0184: apply 0184 as %s, the owner of schema commercial (the role that applied 0157-0162 and '
        || '0183), not %s; nothing applied', pg_get_userbyid(owner_oid), current_user);
  end if;
  -- For step 5: the replaced functions' ACLs and the rest of schema commercial as they are now.
  perform set_config('hid.m0184_acls',
    (select string_agg(proc.oid::regprocedure::text || '=' || coalesce(proc.proacl::text, '-'), ' '
                       order by proc.oid::regprocedure::text)
       from pg_proc proc
      where proc.oid in ('commercial.bill_json(uuid)'::regprocedure,
                         'commercial.bill_create(jsonb,text,text)'::regprocedure,
                         'commercial.bill_list(text,text,text,date,integer)'::regprocedure,
                         'commercial.outstanding(integer,integer)'::regprocedure,
                         'commercial.hmo_receivables(uuid,integer)'::regprocedure,
                         'commercial.hook_lab_work_item()'::regprocedure,
                         'commercial.pay_before_refusal(uuid,text,uuid)'::regprocedure)), true);
  perform set_config('hid.m0184_rest', pg_temp.billing_referred_0184_rest(), true);
end
$$;

-- 2. R1 and R2: the referral of a bill and a lab work item's own bill, owner-only helpers, in one block that checks
-- the mark first. The statements are the plain ones, run by EXECUTE as written. Neither declares a %ROWTYPE, %TYPE or
-- table-typed variable; R1 is language sql, so making it parses its body and opens the three tables it reads (locked
-- in step 0).
do $r1$
begin
  if coalesce(current_setting('hid.m0184_locked', true), '') <> 'held' then
    raise exception using errcode = '55000',
      message = '0184: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  execute $create$
create function commercial.bill_referral(requested_bill uuid)
returns jsonb
language sql
stable
set search_path = pg_catalog, pg_temp
as $$
  -- The referral of a bill: null when no lab line of it bills a test another facility referred here; else whether a
  -- referral of its tests is open (the route's read window: accepted, completed or cancelled, before its access ends,
  -- as the lab's own cards read it), and whether the bill withholds its patient (owner answer 6: a bill of a referred
  -- patient with no referral open, not a visit's bill here, shows the bill number and the Health ID's last 4 only).
  select case when referred.routes = 0 then null
              else jsonb_build_object('open', referred.open_routes > 0,
                     'patientWithheld', referred.open_routes = 0 and bill.patient_id is not null
                                        and bill.visit_queue_entry_id is null) end
    from commercial.bills bill
    cross join lateral (
      select count(*) as routes,
             count(*) filter (where route.state in ('accepted', 'completed', 'cancelled')
                                and clock_timestamp() < route.access_ends_at) as open_routes
        from commercial.bill_lines line
        join ehr.order_routes route on route.lab_work_item_id = line.work_item_id and route.kind = 'lab_request'
         and route.receiving_facility_id = bill.facility_id
       where line.bill_id = bill.id and line.work_item_kind = 'lab') referred
   where bill.id = requested_bill
$$
$create$;
  execute $create$
create function commercial.work_item_bill_new(requested_facility uuid, source_value text, patient_input jsonb,
  first_line jsonb, member_value uuid, key_value text, sha_value text, out bill_id uuid, out merged boolean)
returns record
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  work_value uuid;
  route_id uuid;
  route_patient uuid;
  route_priority text;
  route_open boolean;
  patient_value uuid;
  item_kind text;
  entry_value uuid;
  old_line record;
begin
  -- The basis as the request names it: {"labWorkItemId": ...} on a lab bill, nothing else.
  if source_value is distinct from 'lab' then
    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "source"}';
  end if;
  if jsonb_typeof(patient_input->'labWorkItemId') is distinct from 'string'
     or patient_input->>'labWorkItemId' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     or exists (select 1 from jsonb_object_keys(patient_input) field where field <> 'labWorkItemId') then
    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "patient"}';
  end if;
  work_value := (patient_input->>'labWorkItemId')::uuid;
  -- The first line bills the test once, so it is a lab test, quantity 1 (bill_line_put refuses an item that is not
  -- this facility's active one). Which lab test is the lab's choice: the test's code may be one it does not price.
  select item.kind into item_kind from commercial.catalogue_items item
   where item.id = (first_line->>'catalogueItemId')::uuid and item.facility_id = requested_facility;
  if (item_kind is not null and item_kind <> 'lab_test') or (first_line->>'quantity')::numeric is distinct from 1 then
    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "lines"}';
  end if;
  -- One bill per test: two requests for the same work item take turns here.
  perform pg_advisory_xact_lock(hashtextextended('commercial-work-item-bill:lab:' || work_value::text, 0));
  -- A test referred here: the route that sent it, only while the referral is open (accepted, completed or cancelled,
  -- before its access ends: the window in which the lab's own cards show the patient). Else this facility's own test,
  -- from the own work list (own work items only, one row each).
  select route.id, route.patient_id, route.priority,
         route.state in ('accepted', 'completed', 'cancelled') and clock_timestamp() < route.access_ends_at
    into route_id, route_patient, route_priority, route_open
    from ehr.order_routes route
   where route.lab_work_item_id = work_value and route.kind = 'lab_request'
     and route.receiving_facility_id = requested_facility;
  if route_id is not null then
    if not route_open then
      raise exception using errcode = 'HB409', message = 'REFERRAL_CLOSED';
    end if;
    patient_value := route_patient;
  else
    select own.patient_id into patient_value from identity.own_work_patients own
     where own.kind = 'lab' and own.facility_id = requested_facility and own.work_item_id = work_value;
    if patient_value is null then
      raise exception using errcode = 'HB404', message = 'PATIENT_NOT_FOUND';
    end if;
  end if;
  -- The patient's visit here: the waiting-list entry open now or closed today (Lagos). Its bill's lock comes before any
  -- bill is locked, as in bill_for_work: that one may hold it and still wait for the bill just voided.
  select entry.id into entry_value from ehr.visit_queue entry
   where entry.facility_id = requested_facility and entry.patient_id = patient_value and entry.closed_at is null;
  if entry_value is null then
    select entry.id into entry_value from ehr.visit_queue entry
     where entry.facility_id = requested_facility and entry.patient_id = patient_value and entry.closed_at is not null
       and commercial.lagos_day(entry.closed_at) = commercial.lagos_day(clock_timestamp())
     order by entry.closed_at desc, entry.id desc limit 1;
  end if;
  if entry_value is not null then
    perform pg_advisory_xact_lock(hashtextextended('commercial-visit-bill:' || entry_value::text, 0));
  end if;
  -- A void bill gives its test back: bill_void leaves the test's line live, and a test is on one live line at most. The
  -- bill is locked first, then its line, as every line command does; the bill stays void, with this line off its sums.
  for old_line in
    select line.id, line.bill_id, line.total_kobo, old_bill.patient_id
      from commercial.bill_lines line join commercial.bills old_bill on old_bill.id = line.bill_id
     where line.work_item_kind = 'lab' and line.work_item_id = work_value and not line.cancelled
       and old_bill.voided_at is not null
       for update of old_bill
  loop
    update commercial.bill_lines line
       set cancelled = true, cancel_reason = 'Bill void; the test is billed again',
           cancelled_by_membership_id = member_value, cancelled_at = clock_timestamp()
     where line.id = old_line.id and not line.cancelled;
    perform commercial.bill_recompute(old_line.bill_id);
    perform commercial.bill_event(old_line.bill_id, requested_facility, 'line-cancel', member_value,
      jsonb_build_object('lineId', old_line.id, 'totalKobo', old_line.total_kobo));
    perform commercial.audit('commercial.bill.line-cancel', 'success', 'bill', old_line.bill_id::text,
      old_line.patient_id, jsonb_build_object('lineId', old_line.id, 'totalKobo', old_line.total_kobo, 'origin', 'lab'),
      'ehr-api');
  end loop;
  -- A test is on one live line at most (the hook's, or a bill made this way before).
  if exists (select 1 from commercial.bill_lines line
              where line.work_item_kind = 'lab' and line.work_item_id = work_value and not line.cancelled) then
    raise exception using errcode = 'HB409', message = 'WORK_ITEM_ALREADY_BILLED';
  end if;
  -- The bill the hook would put the test on (0159's bill_for_work): the visit's, which the test joins as an own test
  -- does, so the visit's triage deferral covers it (merged: the visit's bill was there); the visit's bill made now if it
  -- has none (deferred by triage, as bill_new defers it); else the test's own lab bill, one per test.
  merged := false;
  if entry_value is not null then
    select bill.id into bill_id from commercial.bills bill
     where bill.visit_queue_entry_id = entry_value and bill.status <> 'void' for update;
    merged := bill_id is not null;
  end if;
  if bill_id is null then
    bill_id := commercial.bill_new(requested_facility, case when entry_value is null then 'lab' else 'visit' end,
      patient_value, entry_value, null, false, member_value, key_value, sha_value);
  end if;
  perform commercial.bill_line_put(bill_id, (first_line->>'catalogueItemId')::uuid, 1, 'lab', 'lab', work_value, false,
    null, member_value, key_value, sha_value);
  -- A referred test the referrer marked other than routine (urgent, asap or stat) never waits for payment: its own bill
  -- is deferred, as triage defers a visit's; on a visit's bill the gate lets the test go ahead by its priority (R9),
  -- and the visit's other charges are not deferred with it.
  if route_id is not null and route_priority is distinct from 'routine' and entry_value is null then
    perform commercial.bill_defer_put(bill_id, 'emergency', 'system', 'Referred test marked ' || route_priority, null);
  end if;
end
$$
$create$;
  execute 'revoke all on function commercial.bill_referral(uuid), '
    || 'commercial.work_item_bill_new(uuid, text, jsonb, jsonb, uuid, text, text) from public';
  execute $comment$comment on function commercial.bill_referral(uuid) is
  '0184 (billing 2c, referred tests; owner answer 6 of 4 December 2026): a bill''s referral, null when no lab line of it bills a test referred here; else {open, patientWithheld}: open while a referral of its tests lets the lab read the patient (accepted, completed or cancelled, before access_ends_at); patientWithheld once none is open, for a bill with a patient that is not a visit''s. Owner only.'$comment$;
  execute $comment$comment on function commercial.work_item_bill_new(uuid, text, jsonb, jsonb, uuid, text, text) is
  '0184 (billing 2c, referred tests): POST /commercial/bills with {"labWorkItemId"} as its basis: this facility''s own lab work item, or one referred here while its referral is open (else REFERRAL_CLOSED); the bill the billing hook would choose (the patient''s visit bill here, open or closed today, merged when it was there; else the test''s own lab bill, one per test), whose first line, a lab test, bills it; a referred test marked other than routine is deferred emergency by the system. Answers the bill and merged. Owner only.'$comment$;
end
$r1$;

-- 3. R3-R9: the seven bodies, each recreated from its current definition (pg_get_functiondef) with the edits below and
-- nothing else, in one block that checks the mark first. Each edit is [function, text as made, text as 0184 leaves
-- it, how many times the first is there]; a function's edits are applied in this order, and the header's undo applies
-- them backwards. CREATE OR REPLACE keeps each function's owner, ACL, language, volatility, SECURITY DEFINER and
-- search_path.
do $edit$
declare
  edits constant text[][] := array[
    -- R3 bill_json: the bill's referral, and the referral-open rule on the patient, the name, the HMO reference and the
    -- HMO cover's approval code.
    array['commercial.bill_json(uuid)',
      $was$    from commercial.bills bill where bill.id = requested_bill$was$,
      $now$    from commercial.bills bill
    cross join lateral (select commercial.bill_referral(bill.id) as referral) referred
   where bill.id = requested_bill$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$    'handedOverAt', bill.handed_over_at,$was$,
      $now$    'referral', referred.referral,
    'handedOverAt', bill.handed_over_at,$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$    'patient', case when bill.patient_id is null then null else commercial.patient_card(bill.patient_id) end,$was$,
      $now$    'patient', case when bill.patient_id is null then null
                    when referred.referral->>'patientWithheld' = 'true'
                    then jsonb_build_object('patientId', null, 'displayName', 'Referred patient',
                           'healthIdLast4', commercial.patient_card(bill.patient_id)->'healthIdLast4')
                    else commercial.patient_card(bill.patient_id) end,$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$                        else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$was$,
      $now$                        when referred.referral->>'patientWithheld' = 'true' then 'Referred patient'
                        else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$'reference', bill.payer_hmo_reference)$was$,
      $now$'reference',
                case when referred.referral->>'patientWithheld' = 'true' then null else bill.payer_hmo_reference end)$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$'amountKobo', cover.amount_kobo, 'approvalCode', cover.approval_code,$was$,
      $now$'amountKobo', cover.amount_kobo,
                'approvalCode', case when referred.referral->>'patientWithheld' = 'true' then null else cover.approval_code end,$now$, '1'],
    -- R4 bill_create: a lab work item as the basis.
    array['commercial.bill_create(jsonb,text,text)',
      $was$  if patient_input ? 'visitQueueEntryId' then$was$,
      $now$  -- A lab work item of this facility as the basis: the bill the billing hook would put the test on (the patient's
  -- visit bill here, merged when it was there; else the test's own lab bill, one per test), with its first line, which
  -- bills the test; the request's other lines follow.
  if patient_input ? 'labWorkItemId' then
    select made.bill_id, made.merged into bill_id, merged
      from commercial.work_item_bill_new(actor.facility_id, source_value, patient_input, requested->'lines'->0,
             actor.membership_id, requested_key, requested_sha256) made;
    requested := jsonb_set(requested, '{lines}', (requested->'lines') - 0);
  elsif patient_input ? 'visitQueueEntryId' then$now$, '1'],
    -- R5 bill_list: a bill that withholds its patient is not found by the patient's name.
    array['commercial.bill_list(text,text,text,date,integer)',
      $was$                 else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end, q))$was$,
      $now$                 else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end, q)
                 and coalesce(commercial.bill_referral(bill.id)->>'patientWithheld', 'false') <> 'true')$now$, '1'],
    -- R6 outstanding: a bill that withholds its patient is listed in the group with no patient; and each bill names its
    -- payer (never the HMO reference) and says whether it withholds its patient.
    array['commercial.outstanding(integer,integer)',
      $was$bill.patient_id$was$,
      $now$(case when bill.id in (select withheld.id from unnest(withheld_ids) withheld(id)) then null else bill.patient_id end)$now$, '6'],
    array['commercial.outstanding(integer,integer)',
      $was$select (case when bill.id in (select withheld.id from unnest(withheld_ids) withheld(id)) then null else bill.patient_id end), min(bill.created_at) as oldest$was$,
      $now$select (case when bill.id in (select withheld.id from unnest(withheld_ids) withheld(id)) then null else bill.patient_id end) as patient_id,
                   min(bill.created_at) as oldest$now$, '1'],
    array['commercial.outstanding(integer,integer)',
      $was$  more boolean;
$was$,
      $now$  more boolean;
  withheld_ids uuid[];
$now$, '1'],
    array['commercial.outstanding(integer,integer)',
      $was$    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "olderThanDays"}';
  end if;
$was$,
      $now$    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "olderThanDays"}';
  end if;
  -- The open bills of referred tests whose referral has closed withhold their patient (owner answer 6): they are
  -- listed by bill number in the group with no patient.
  select coalesce(array_agg(bill.id), '{}'::uuid[]) into withheld_ids
    from commercial.bills bill
   where bill.facility_id = actor.facility_id and bill.due_kobo > 0 and bill.status <> 'void' and bill.source = 'lab'
     and bill.patient_id is not null and bill.visit_queue_entry_id is null
     and commercial.bill_referral(bill.id)->>'patientWithheld' = 'true';
$now$, '1'],
    array['commercial.outstanding(integer,integer)',
      $was$'dueKobo', bill.due_kobo, 'deferred', bill.deferred_reason is not null) order by$was$,
      $now$'dueKobo', bill.due_kobo, 'deferred', bill.deferred_reason is not null,
                  'payer', jsonb_build_object('kind', bill.payer_kind,
                    'facility', (select jsonb_build_object('id', payer_facility.id, 'name', payer_facility.name)
                                   from identity.facilities payer_facility where payer_facility.id = bill.payer_facility_id),
                    'hmo', (select jsonb_build_object('id', payer_hmo.id, 'name', payer_hmo.name)
                              from commercial.facility_hmos payer_hmo where payer_hmo.id = bill.payer_hmo_id)),
                  'patientWithheld', bill.id in (select withheld.id from unnest(withheld_ids) withheld(id))) order by$now$, '1'],
    -- R7 hmo_receivables: a bill that withholds its patient is named "Referred patient".
    array['commercial.hmo_receivables(uuid,integer)',
      $was$                            else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$was$,
      $now$                            when commercial.bill_referral(bill.id)->>'patientWithheld' = 'true' then 'Referred patient'
                            else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$now$, '1'],
    -- R8 hook_lab_work_item: a referred test is billed, and one marked other than routine is deferred.
    array['commercial.hook_lab_work_item()',
      $was$
begin
  if not commercial.hook_facility(new.facility_id) or new.order_route_id is not null then
$was$,
      $now$
declare
  line_value uuid;
begin
  if not commercial.hook_facility(new.facility_id) then
$now$, '1'],
    array['commercial.hook_lab_work_item()',
      $was$  perform commercial.work_item_line(new.facility_id, new.patient_id, 'lab', new.id, new.test_code_system,
    new.test_code, new.test_name, 1, null);
$was$,
      $now$  -- A test another facility referred here is billed as this facility's own are, one bill per test where the
  -- patient has no visit here. One the referrer marked other than routine (urgent, asap or stat) never waits for
  -- payment: its own bill is deferred, as triage defers a visit's; on a visit's bill here the gate lets the test go
  -- ahead by its priority, and the visit's other charges are not deferred with it.
  line_value := commercial.work_item_line(new.facility_id, new.patient_id, 'lab', new.id, new.test_code_system,
    new.test_code, new.test_name, 1, null);
  if line_value is not null and new.order_route_id is not null and new.priority is distinct from 'routine' then
    perform commercial.bill_defer_put(line.bill_id, 'emergency', 'system', 'Referred test marked ' || new.priority, null)
       from commercial.bill_lines line join commercial.bills bill on bill.id = line.bill_id
      where line.id = line_value and bill.visit_queue_entry_id is null;
  end if;
$now$, '1'],
    -- R9 pay_before_refusal: never for a referred test marked other than routine.
    array['commercial.pay_before_refusal(uuid,text,uuid)',
      $was$    return null;
  end if;
  select bill_row.* into bill from commercial.bill_lines line
$was$,
      $now$    return null;
  end if;
  -- A test referred here that the referrer marked other than routine (urgent, asap or stat) never waits for payment:
  -- pay-before holds routine referred tests only.
  if requested_kind = 'lab'
     and exists (select 1 from ehr.order_routes route
                  where route.lab_work_item_id = requested_work and route.kind = 'lab_request'
                    and route.receiving_facility_id = requested_facility
                    and route.priority is distinct from 'routine') then
    return null;
  end if;
  select bill_row.* into bill from commercial.bill_lines line
$now$, '1'],
    -- R9 pay_before_refusal: who pays: the referring facility, for a test it referred; an HMO, for a test or a
    -- medicine, once its cover stands on that work item's own line.
    array['commercial.pay_before_refusal(uuid,text,uuid)',
      $was$  if bill.due_kobo > 0 then
    return 'PAYMENT_REQUIRED';
  end if;
$was$,
      $now$  -- Who pays (Ola's calls on pay-before and the payer): a test whose bill the facility that referred it
  -- pays is not held (that payer is read from the test's route, never typed; a referral is for a test, so lab work
  -- only); a test or a medicine whose bill an HMO pays is held until a cover of that HMO stands on the work item's
  -- own live line, of its kind (pending claim, or claimed or accepted once claims ship; never cancelled or
  -- rejected): a typed member reference alone never lifts it, nor a cover of another line (BILL-1 records each
  -- cover against its line). Any other payer as before.
  if (requested_kind = 'lab'
      and bill.payer_kind = 'referring_facility'
      and exists (select 1 from ehr.order_routes route
                   where route.lab_work_item_id = requested_work and route.kind = 'lab_request'
                     and route.receiving_facility_id = requested_facility
                     and route.ordering_facility_id = bill.payer_facility_id))
     or (bill.payer_kind = 'hmo'
         and exists (select 1 from commercial.hmo_covers cover
                       join commercial.bill_lines covered on covered.id = cover.bill_line_id
                      where cover.bill_id = bill.id and cover.hmo_id = bill.payer_hmo_id
                        and cover.status in ('pending_claim', 'claimed', 'accepted')
                        and covered.work_item_kind = requested_kind and covered.work_item_id = requested_work
                        and not covered.cancelled)) then
    return null;
  end if;
  if bill.due_kobo > 0 then
    return 'PAYMENT_REQUIRED';
  end if;
$now$, '1']];
  edit integer;
  signature text;
  source text;
begin
  if coalesce(current_setting('hid.m0184_locked', true), '') <> 'held' then
    raise exception using errcode = '55000',
      message = '0184: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  for edit in 1..array_length(edits, 1) loop
    if signature is distinct from edits[edit][1] then
      if signature is not null then
        execute source;
      end if;
      signature := edits[edit][1];
      source := pg_get_functiondef(to_regprocedure(signature));
    end if;
    if (length(source) - length(replace(source, edits[edit][2], ''))) / length(edits[edit][2])
       <> edits[edit][4]::integer then
      raise exception using errcode = '55000',
        message = '0184: ' || signature || ' does not read as it was made; nothing applied';
    end if;
    source := replace(source, edits[edit][2], edits[edit][3]);
  end loop;
  execute source;
end
$edit$;

-- 4. Post-checks (55000): every comparison of the helper; no row written in schema commercial; the replaced
-- functions' ACLs as before; and the rest of schema commercial (and the two lab triggers) as before.
do $$
declare
  mismatch text := pg_temp.billing_referred_0184_differs();
begin
  if mismatch is not null then
    raise exception using errcode = '55000', message = '0184: not as this file makes them: ' || mismatch;
  end if;
  if coalesce((select sum(stats.n_tup_ins + stats.n_tup_upd + stats.n_tup_del)::text from pg_stat_xact_user_tables stats
                where stats.schemaname = 'commercial'), '0') is distinct from current_setting('hid.m0184_writes', true) then
    raise exception using errcode = '55000', message = '0184: a row of schema commercial was written; none may be';
  end if;
  if (select string_agg(proc.oid::regprocedure::text || '=' || coalesce(proc.proacl::text, '-'), ' '
                        order by proc.oid::regprocedure::text)
        from pg_proc proc
       where proc.oid in ('commercial.bill_json(uuid)'::regprocedure,
                          'commercial.bill_create(jsonb,text,text)'::regprocedure,
                          'commercial.bill_list(text,text,text,date,integer)'::regprocedure,
                          'commercial.outstanding(integer,integer)'::regprocedure,
                          'commercial.hmo_receivables(uuid,integer)'::regprocedure,
                          'commercial.hook_lab_work_item()'::regprocedure,
                          'commercial.pay_before_refusal(uuid,text,uuid)'::regprocedure))
     is distinct from current_setting('hid.m0184_acls', true) then
    raise exception using errcode = '55000', message = '0184: the grants of a replaced function changed';
  end if;
  if pg_temp.billing_referred_0184_rest() is distinct from current_setting('hid.m0184_rest', true) then
    raise exception using errcode = '55000', message = '0184: something else in schema commercial changed';
  end if;
  raise notice using message = '0184: a test referred here is billed per test at a facility that uses billing; one '
    || 'marked other than routine is deferred and never waits for payment; pay-before does not hold a lab test the '
    || 'facility that referred it pays, nor a test or a medicine an HMO pays once that HMO''s cover is recorded on its '
    || 'own line; a lab work item may be a bill''s basis; and a referred patient''s bill shows the name and Health ID '
    || 'only while the referral is open.';
end
$$;
drop function pg_temp.billing_referred_0184_differs();
drop function pg_temp.billing_referred_0184_rest();
